// As in world_surface.cpp: only + - * / and sqrt decide anything, so every player has the same rivers.

#include "core/worldgen/waters.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <cmath>
#include <queue>
#include <thread>

namespace unp::worldgen {

namespace {
constexpr float kLeastLand = 500.0f;   // km2: smaller islands have no rivers or lakes
constexpr float kLeastBasin = 14.0f;   // km2 that make a stream ...
constexpr float kLeastPixels = 9.0f;   // ... but at least this many pixels of the map
constexpr float kHollow = 2.8f;        // metres: shallower hollows are simply run through
constexpr float kDeepestCut = 14.0f;   // metres a river may cut into a rise in its way
// Metres: half the width of a river where it springs. Narrower ones would slip between the corners of
// the ground's triangles (kGroundCell) and fall into puddles.
constexpr float kSpring = 4.5f;
// Half the width further down: from a brook to what a river boat needs, however much land it drains.
constexpr float kNarrowest = 7.5f;
constexpr float kWidest = 30.0f;
constexpr float kHilly = 0.22f;        // ruggedness of the map from which on there are springs
constexpr float kHighland = 85.0f;    // metres: or this high
constexpr float kNever = 1e6f;
constexpr float kDrawnPull = 22.0f;    // metres: ground under a drawn river counts as this much lower
constexpr float kDrawnSpring = 40.0f;  // km2 of land a drawn river's spring stands for ...
constexpr float kDrawnGrowth = 25.0f;  // ... and every kilometre of it
constexpr int kAround[8][2] = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } };

template <typename Fn>
void in_parallel(std::size_t count, std::size_t each, const Fn &fn) {
	const unsigned threads = std::clamp(std::thread::hardware_concurrency(), 1u, unsigned(parallel_threads));
	std::atomic<std::size_t> next{ 0 };
	const auto work = [&]() {
		for (std::size_t from = next.fetch_add(each); from < count; from = next.fetch_add(each)) {
			for (std::size_t i = from; i < std::min(count, from + each); ++i) {
				fn(i);
			}
		}
	};
	std::vector<std::thread> workers;
	for (unsigned i = 1; i < threads && count > each; ++i) {
		workers.emplace_back(work);
	}
	work();
	for (std::thread &t : workers) {
		t.join();
	}
}

// `times`: how much more land it drains than the smallest river of this world.
float half_width(float times) {
	const float much = 0.25f * std::sqrt(times);
	return kNarrowest + (kWidest - kNarrowest) * much / (1.0f + much);
}
float bed_depth(float half) { return 1.2f + 0.12f * half; }
// How far the bank has risen this many metres from the water: gently at first, then one even slope.
float bank_rise(float out) { return out < 10.0f ? 0.2f * out + 0.02f * out * out : 4.0f + 0.6f * (out - 10.0f); }
// How far a river's surface lies below the land beside it.
float below_land(float half) { return std::min(0.15f + 0.03f * half, 1.6f); }
} // namespace

Waters::~Waters() {
	for (std::size_t i = 0; i < m_rivers.size(); ++i) {
		delete m_courses[i].load();
	}
}

Waters::Waters(const WorldMap &map, const std::vector<Volcano> &volcanoes, const Basins *basins, Ground ground) :
		m_resolution(map.resolution()), m_size(map.side()), m_pixel(map.side() / map.resolution()), m_basins(basins), m_ground(std::move(ground)) {
	Rng rng(map.settings().seed ^ 0xD1B54A32D192ED03ull);
	m_seed = rng.next_u32();
	m_side_noise = net_cells(m_size / 190.0);

	const int res = m_resolution;
	const std::size_t count = std::size_t(res) * res;
	const float pixel_km2 = float(m_pixel * m_pixel / 1e6);
	const int rim = std::min(res / 8, int(3.0 * double(kReach) / m_pixel) + 4); // nothing crosses the edge of the map
	const auto centre = [&](int p) { return (double(p) + 0.5) * m_pixel - 0.5 * m_size; };
	const auto chance = [this](std::int32_t i, std::int32_t salt) { return hash01(m_seed, i, salt); };

	// The lowest place in every pixel: there a river would run through it.
	std::vector<float> high(count);
	std::vector<float> at_x(count), at_z(count); // pixels from its middle
	std::vector<std::uint8_t> blocked(count, 0); // 1: never, 2: only for rivers that were drawn
	const int looks = m_pixel < 700.0 ? 2 : 3;
	const float coast_to_metres = WorldMap::kShapeRange * float(m_size);
	in_parallel(std::size_t(res), 4, [&](std::size_t row) {
		const int y = int(row);
		for (int x = 0; x < res; ++x) {
			const std::size_t i = row * res + x;
			blocked[i] = x < rim || y < rim || x >= res - rim || y >= res - rim || map.feature(i) == Feature::Bare ? 1 : map.desert()[i] > 0.45f ? 2 : 0;
			if (map.shape()[i] * coast_to_metres < -2.0f * float(m_pixel)) {
				high[i] = -50.0f;
				continue;
			}
			high[i] = kNever;
			float top = -kNever;
			float land = kNever, land_x = 0.0f, land_z = 0.0f; // the lowest of those above the sea
			for (int s = 0; s < looks * looks; ++s) {
				const float ox = (float(s % looks) + 0.2f + 0.6f * chance(std::int32_t(i), 10 + 2 * s)) / float(looks) - 0.5f;
				const float oz = (float(s / looks) + 0.2f + 0.6f * chance(std::int32_t(i), 11 + 2 * s)) / float(looks) - 0.5f;
				const SurfacePoint p = m_ground(centre(x) + double(ox) * m_pixel, centre(y) + double(oz) * m_pixel, nullptr);
				blocked[i] = p.ice > 0.2f ? 1 : blocked[i];
				if (p.height < high[i]) {
					high[i] = p.height;
					at_x[i] = ox;
					at_z[i] = oz;
				}
				top = std::max(top, p.height);
				if (p.height > 0.0f && p.height < land) {
					land = p.height;
					land_x = ox;
					land_z = oz;
				}
			}
			if (high[i] <= 0.0f && top > 30.0f) { // a cliff stands in the sea here: rivers run up to its edge
				high[i] = land;
				at_x[i] = land_x;
				at_z[i] = land_z;
			}
		}
	});
	for (const Volcano &v : volcanoes) {
		const double far = 0.9 * double(v.radius) + m_pixel;
		const int reach = int(far / m_pixel) + 1;
		const int cx = int((v.x / m_size + 0.5) * res);
		const int cz = int((v.z / m_size + 0.5) * res);
		for (int y = std::max(0, cz - reach); y <= std::min(res - 1, cz + reach); ++y) {
			for (int x = std::max(0, cx - reach); x <= std::min(res - 1, cx + reach); ++x) {
				const double dx = centre(x) - v.x;
				const double dz = centre(y) - v.z;
				if (dx * dx + dz * dz < far * far) {
					blocked[std::size_t(y) * res + x] = 1;
				}
			}
		}
	}
	const auto near_pixels = [res](std::int32_t i, const auto &fn) {
		for (const auto &step : kAround) {
			const int nx = i % res + step[0];
			const int ny = i / res + step[1];
			if (nx >= 0 && ny >= 0 && nx < res && ny < res) {
				fn(ny * res + nx);
			}
		}
	};

	const auto drawn = [&map](std::int32_t i) { return map.feature(std::size_t(i)) == Feature::River; };

	// Where water goes: from the sea up, always on from the lowest place reached so far. Each
	// pixel drains to the one it was reached from, so water finds its way out of every hollow.
	// `filled`: how high it must stand there to do so.
	std::vector<std::int32_t> down(count, -1);
	std::vector<std::int32_t> order;
	std::vector<float> filled(count, 0.0f);
	{
		// On level land a rise or dip of a few metres, wide as a valley, decides which way it goes:
		// otherwise all rivers of a plain would run straight to the coast, side by side.
		const int valleys = net_cells(m_size / std::max(9000.0, 12.0 * m_pixel));
		const auto valley = [&](std::int32_t i) { return 5.0f * net_fbm(m_seed + 8u, centre(i % res) / m_size, centre(i / res) / m_size, valleys, 2); };
		using Entry = std::pair<float, std::int32_t>;
		std::priority_queue<Entry, std::vector<Entry>, std::greater<Entry>> open;
		std::vector<std::uint8_t> seen(count, 0);
		for (std::size_t i = 0; i < count; ++i) {
			seen[i] = high[i] <= 0.0f ? 1 : 0;
		}
		const auto spread = [&](std::int32_t from, float at, float key) {
			near_pixels(from, [&](std::int32_t n) {
				if (!seen[n]) {
					seen[n] = 1;
					down[n] = from;
					filled[n] = std::max(at, high[n]);
					open.push({ std::max(key, high[n] + (drawn(n) ? -kDrawnPull : valley(n))), n });
				}
			});
		};
		for (std::size_t i = 0; i < count; ++i) {
			if (high[i] <= 0.0f) {
				spread(std::int32_t(i), 0.0f, -10.0f);
			}
		}
		while (!open.empty()) {
			const Entry e = open.top();
			open.pop();
			order.push_back(e.second);
			spread(e.second, filled[e.second], e.first);
		}
	}
	// How large the land each pixel belongs to is.
	std::vector<float> land_km2(count, 0.0f);
	{
		std::vector<std::int32_t> land;
		for (const std::int32_t start : order) {
			if (land_km2[start] > 0.0f) {
				continue;
			}
			land.assign(1, start);
			land_km2[start] = 1.0f;
			for (std::size_t k = 0; k < land.size(); ++k) {
				near_pixels(land[k], [&](std::int32_t n) {
					if (high[n] > 0.0f && land_km2[n] <= 0.0f) {
						land_km2[n] = 1.0f;
						land.push_back(n);
					}
				});
			}
			const float size = std::max(pixel_km2 * float(land.size()), 1e-6f);
			for (const std::int32_t i : land) {
				land_km2[i] = size;
			}
		}
	}
	std::vector<float> basin(count, 0.0f); // km2 that drain through each pixel
	std::vector<std::uint8_t> wanted(count, 0); // a drawn river runs here, or on from here
	for (std::size_t k = order.size(); k-- > 0;) {
		const std::int32_t i = order[k];
		if (drawn(i)) {
			basin[i] += (wanted[i] ? 0.0f : kDrawnSpring) + kDrawnGrowth * float(m_pixel / 1000.0);
			wanted[i] = 1;
		}
		if (wanted[i] && down[i] >= 0) {
			wanted[down[i]] = 1;
		}
		basin[i] += pixel_km2 * std::max(0.0f, 1.0f - 2.0f * map.desert()[i]) * (1.0f - 0.5f * map.arctic()[i]);
		if (down[i] >= 0) {
			basin[down[i]] += basin[i];
		}
	}
	const float least_basin = std::max(kLeastBasin, kLeastPixels * pixel_km2);
	const auto hilly = [&](std::int32_t i) { return map.rugged()[i] > kHilly || high[i] > kHighland; };

	// Lakes: hollows that enough water runs into.
	std::vector<std::int32_t> lake_of(count, -1);
	{
		struct Hollow {
			int x0, y0, x1, y1;
			std::int32_t lowest;
			std::vector<std::uint8_t> mask;
			Lake lake{};
			bool holds = false;
		};
		std::vector<Hollow> hollows;
		std::vector<std::uint8_t> done(count, 0);
		std::vector<std::int32_t> in;
		for (const std::int32_t start : order) {
			if (done[start] || filled[start] - high[start] < kHollow) {
				continue;
			}
			in.assign(1, start);
			done[start] = 1;
			Hollow h{ res, res, -1, -1, start, {} };
			float water = 0.0f;
			bool fits = land_km2[start] >= kLeastLand;
			for (std::size_t k = 0; k < in.size(); ++k) {
				const std::int32_t i = in[k];
				h.lowest = high[i] < high[h.lowest] ? i : h.lowest;
				h.x0 = std::min(h.x0, i % res);
				h.x1 = std::max(h.x1, i % res);
				h.y0 = std::min(h.y0, i / res);
				h.y1 = std::max(h.y1, i / res);
				water = std::max(water, basin[i]);
				fits = fits && !blocked[i] && map.feature(std::size_t(i)) != Feature::Lake; // those are known already
				near_pixels(i, [&](std::int32_t n) {
					if (!done[n] && high[n] > 0.0f && filled[n] - high[n] > 0.5f) {
						done[n] = 1;
						in.push_back(n);
					}
				});
			}
			if (fits && (water >= least_basin || (water > 0.25f * least_basin && chance(start, 1) < 0.5f))) {
				hollows.push_back(std::move(h));
			}
		}
		in_parallel(hollows.size(), 1, [&](std::size_t n) {
			Hollow &h = hollows[n];
			h.lake.x = centre(h.lowest % res) + double(at_x[h.lowest]) * m_pixel;
			h.lake.z = centre(h.lowest / res) + double(at_z[h.lowest]) * m_pixel;
			h.lake.kind = map.arctic()[h.lowest] > 0.5f ? Lake::kFrozen : Lake::kClear;
			const double side = (std::max(h.x1 - h.x0, h.y1 - h.y0) + 3) * m_pixel;
			h.holds = fill_hollow(h.lake, centre(h.x0) + (h.x1 - h.x0) * 0.5 * m_pixel - 0.5 * side, centre(h.y0) + (h.y1 - h.y0) * 0.5 * m_pixel - 0.5 * side, side, h.mask);
		});
		for (int b = 0; basins != nullptr && b < int(basins->basins().size()); ++b) {
			const Basins::Basin &drawn_there = basins->basins()[std::size_t(b)];
			if (drawn_there.depth > 0.0f) {
				Hollow h{ drawn_there.x0, drawn_there.y0, drawn_there.x1, drawn_there.y1, std::int32_t(drawn_there.pixel), {} };
				h.lake = drawn_lake(b, h.mask);
				h.lake.kind = map.arctic()[drawn_there.pixel] > 0.5f ? Lake::kFrozen : Lake::kClear;
				h.holds = h.lake.radius > 0.0f;
				hollows.push_back(std::move(h));
			}
		}
		for (Hollow &h : hollows) {
			if (!h.holds) {
				continue;
			}
			h.lake.mask = std::uint32_t(m_masks.size());
			m_masks.insert(m_masks.end(), h.mask.begin(), h.mask.end());
			m_lakes.push_back(h.lake);
			for (int y = h.y0 - 1; y <= h.y1 + 1; ++y) {
				for (int x = h.x0 - 1; x <= h.x1 + 1; ++x) {
					const std::size_t i = std::size_t(y) * res + x;
					if (high[i] < h.lake.level && in_hollow(h.lake, centre(x) + double(at_x[i]) * m_pixel, centre(y) + double(at_z[i]) * m_pixel) > 0.5f) {
						lake_of[i] = std::int32_t(m_lakes.size()) - 1;
					}
				}
			}
		}
	}

	// Rivers: enough water, an open way all down to the sea, and never a deep cut on it.
	std::vector<std::uint8_t> river(count, 0); // 1: the way down is open, 2: a river
	std::vector<std::uint8_t> feeders(count, 0);
	std::vector<std::uint8_t> sourced(count, 0); // something feeds it: a lake, or water from the hills
	std::vector<float> level(count, 0.0f);
	std::vector<float> full; // levels the lakes would have
	for (const Lake &lake : m_lakes) {
		full.push_back(lake.level);
	}
	bool cut = true;
	for (int round = 0; round < 24 && cut; ++round) {
		cut = false;
		std::fill(feeders.begin(), feeders.end(), std::uint8_t(0));
		for (const std::int32_t i : order) {
			const std::int32_t d = down[i];
			const bool may = wanted[i] ? blocked[i] != 1 : !blocked[i] && land_km2[i] >= kLeastLand;
			const bool open = may && d >= 0 && (high[d] <= 0.0f || river[d] > 0);
			river[i] = !open ? 0 : basin[i] >= least_basin || wanted[i] ? 2 : 1;
		}
		// Water that only gathers on a plain makes no river, until one from a lake or the hills joins it.
		std::fill(sourced.begin(), sourced.end(), std::uint8_t(0));
		for (std::size_t k = order.size(); k-- > 0;) {
			const std::int32_t i = order[k];
			if (river[i] != 2) {
				continue;
			}
			if (!sourced[i] && !wanted[i] && lake_of[i] < 0 && !hilly(i)) {
				river[i] = 1;
				continue;
			}
			sourced[down[i]] = 1;
			++feeders[down[i]];
		}
		// Levels: never up on the way down, a little under the ground, and level across lakes.
		for (int settle = 0; settle < 40; ++settle) {
			bool changed = false;
			std::fill(level.begin(), level.end(), kNever);
			for (std::size_t k = order.size(); k-- > 0;) {
				const std::int32_t i = order[k];
				if (river[i] != 2) {
					continue;
				}
				level[i] = std::min(level[i], std::max(0.0f, high[i] - below_land(half_width(basin[i] / least_basin))));
				if (lake_of[i] >= 0) {
					level[i] = m_lakes[lake_of[i]].level;
				}
				const std::int32_t d = down[i];
				if (lake_of[d] >= 0 && lake_of[i] != lake_of[d] && level[i] < m_lakes[lake_of[d]].level - 0.01f) {
					Lake &lake = m_lakes[lake_of[d]];
					const float least = full[lake_of[d]] - 0.3f * lake.depth;
					if (lake.basin >= 0 && level[i] < least) {
						blocked[i] = 1; // a drawn lake stays; what runs in too low for it doesn't
						cut = true;
						changed = changed || lake.level > least;
						lake.level = std::min(lake.level, std::max(level[i], least));
					} else {
						lake.level = level[i]; // the lake may not stand higher than what runs into it
						changed = true;
					}
				}
				level[d] = std::min(level[d], level[i]);
			}
			if (!changed) {
				break;
			}
		}
		for (const std::int32_t i : order) {
			// What runs into a lake lies too low for it: no lake, then.
			if (lake_of[i] >= 0 && (m_lakes[lake_of[i]].level < full[lake_of[i]] - 0.4f * m_lakes[lake_of[i]].depth)) {
				lake_of[i] = -1;
				cut = true;
			}
			if (river[i] == 2 && lake_of[i] < 0 && high[i] - level[i] > (wanted[i] ? 3.0f : 1.0f) * kDeepestCut) {
				blocked[i] = 1;
				cut = true;
			}
		}
	}
	for (std::size_t n = full.size(); n-- > 0;) {
		Lake &lake = m_lakes[n];
		if (lake.level < full[n] - 0.4f * lake.depth) {
			m_lakes.erase(m_lakes.begin() + std::ptrdiff_t(n)); // (its mask stays, unused)
		} else {
			lake.depth -= full[n] - lake.level;
		}
	}

	// From confluence to confluence, with nodes far enough apart to leave it some freedom.
	const int skip = std::clamp(int(800.0 / m_pixel + 0.5), 1, 8);
	const int longest = std::max(2, 4 * skip);
	std::vector<std::uint8_t> starts(count, 0);
	std::vector<std::uint16_t> run(count, 0);
	for (std::size_t k = order.size(); k-- > 0;) { // from the springs down
		const std::int32_t i = order[k];
		if (river[i] != 2) {
			continue;
		}
		if (feeders[i] != 1 || run[i] >= longest) {
			starts[i] = 1;
			run[i] = 0;
		}
		run[down[i]] = std::uint16_t(run[i] + 1);
	}
	const auto node = [&](std::int32_t i, float at) {
		return RiverNode{ centre(i % res) + double(at_x[i]) * m_pixel, centre(i / res) + double(at_z[i]) * m_pixel, at };
	};
	for (std::size_t k = order.size(); k-- > 0;) {
		std::int32_t i = order[k];
		if (!starts[i]) {
			continue;
		}
		River r{};
		r.first = std::uint32_t(m_nodes.size());
		r.arctic = map.arctic()[i] > 0.5f;
		r.drawn = wanted[i] != 0;
		r.spring = feeders[i] == 0 && lake_of[i] < 0;
		r.from = r.spring ? kSpring : half_width(basin[i] / least_basin);
		m_nodes.push_back(node(i, level[i]));
		r.trace = std::uint32_t(m_trace.size() / 2);
		const auto mark = [&](std::int32_t at) {
			m_trace.push_back(float(centre(at % res) + double(at_x[at]) * m_pixel));
			m_trace.push_back(float(centre(at / res) + double(at_z[at]) * m_pixel));
			++r.traced;
		};
		mark(i);
		int since = 0;
		for (;;) {
			const std::int32_t d = down[i];
			r.to = half_width(basin[i] / least_basin);
			++since;
			mark(d);
			if (river[d] != 2) { // the sea
				r.mouth = true;
				r.joins = 0.0f;
				m_nodes.push_back(node(d, 0.0f));
				break;
			}
			if (starts[d]) {
				m_nodes.push_back(node(d, level[d]));
				r.joins = half_width(basin[d] / least_basin);
				if (feeders[d] == 1) {
					r.to = r.joins;
					r.joins = 0.0f; // it simply goes on
				}
				break;
			}
			if (since >= skip) {
				since = 0;
				m_nodes.push_back(node(d, level[d]));
			}
			i = d;
		}
		r.nodes = std::uint16_t(m_nodes.size() - r.first);
		m_rivers.push_back(r);
	}

	// Oases: now and then a puddle between the dunes, where the ground is level.
	const double desert_km2 = [&]() {
		double sum = 0.0;
		for (std::size_t i = 0; i < count; ++i) {
			sum += high[i] > 0.0f && map.desert()[i] > 0.7f ? double(pixel_km2) : 0.0;
		}
		return sum;
	}();
	const int oases = std::min(2500, int(desert_km2 / 636.0 + 0.5));
	std::vector<Lake> puddles;
	for (int tries = 0; tries < 60 * oases && int(puddles.size()) < oases; ++tries) {
		const std::int32_t i = std::int32_t(rng.next() % count);
		Lake lake{};
		lake.kind = Lake::kOasis;
		lake.radius = rng.range(22.0f, 60.0f);
		lake.depth = 0.9f;
		lake.x = centre(i % res) + (double(rng.uniform()) - 0.5) * m_pixel;
		lake.z = centre(i / res) + (double(rng.uniform()) - 0.5) * m_pixel;
		const int x = i % res;
		const int y = i / res;
		if (high[i] <= 8.0f || map.desert()[i] < 0.75f || map.feature(std::size_t(i)) == Feature::Bare || x < rim || y < rim || x >= res - rim || y >= res - rim) {
			continue;
		}
		constexpr int kRim = 24;
		float around[kRim];
		bool fits = true;
		for (int s = 0; s < kRim && fits; ++s) {
			// The corners of a 24-sided figure, without sin(): points of a square, pulled in.
			const float side = float(s % 6) / 3.0f - 1.0f;
			const float px = s < 6 ? side : s < 12 ? 1.0f : s < 18 ? -side : -1.0f;
			const float pz = s < 6 ? -1.0f : s < 12 ? side : s < 18 ? 1.0f : -side;
			const float length = std::sqrt(px * px + pz * pz);
			const SurfacePoint p = m_ground(lake.x + double(px / length * lake.radius), lake.z + double(pz / length * lake.radius), nullptr);
			around[s] = p.height;
			fits = p.height > 4.0f && p.ice < 0.1f && p.desert > 0.6f;
		}
		if (!fits) {
			continue;
		}
		std::sort(around, around + kRim);
		if (around[kRim - 3] - around[2] > 5.0f) {
			continue;
		}
		lake.level = around[4] - 0.7f;
		puddles.push_back(lake);
	}
	m_lakes.insert(m_lakes.end(), puddles.begin(), puddles.end());
	m_courses = std::make_unique<std::atomic<const Course *>[]>(m_rivers.size());
	list_near();
}

// Pours water into a hollow from its deepest place until it would run over: that is the lake.
bool Waters::fill_hollow(Lake &lake, double x0, double z0, double side, std::vector<std::uint8_t> &mask) const {
	const int cells = std::clamp(int(side / 30.0), 32, 64);
	if (side > 64.0 * 40.0) {
		// Much wider than its water may be: find out roughly where that is first.
		if (!fill_hollow(lake, x0, z0, side, 24, mask, true)) {
			return false;
		}
		const int wide = 25;
		const double cell = side / 24.0;
		int low_x = wide, high_x = 0, low_z = wide, high_z = 0;
		for (int i = 0; i < wide * wide; ++i) {
			if (mask[std::size_t(i)] > 0) {
				low_x = std::min(low_x, i % wide);
				high_x = std::max(high_x, i % wide);
				low_z = std::min(low_z, i / wide);
				high_z = std::max(high_z, i / wide);
			}
		}
		const double smaller = std::min((std::max(high_x - low_x, high_z - low_z) + 3) * cell, side);
		x0 = std::clamp(x0 + 0.5 * (low_x + high_x) * cell - 0.5 * smaller, x0, x0 + side - smaller);
		z0 = std::clamp(z0 + 0.5 * (low_z + high_z) * cell - 0.5 * smaller, z0, z0 + side - smaller);
		return fill_hollow(lake, x0, z0, smaller, std::clamp(int(smaller / 30.0), 32, 64), mask);
	}
	return fill_hollow(lake, x0, z0, side, cells, mask);
}

bool Waters::fill_hollow(Lake &lake, double x0, double z0, double side, int cells, std::vector<std::uint8_t> &mask, bool roughly) const {
	const int wide = cells + 1;
	const double cell = side / cells;
	// Only looked up where it is needed: the land around the water never is.
	constexpr float kUnknown = -1e9f;
	std::vector<float> ground(std::size_t(wide) * wide, kUnknown);
	const auto at_cell = [&](std::int32_t i) {
		float &g = ground[i];
		if (g == kUnknown) {
			g = m_ground(x0 + (i % wide) * cell, z0 + (i / wide) * cell, nullptr).height;
		}
		return g;
	};
	// Its deepest place: the lowest of some around the one known so far, then on downhill.
	std::int32_t lowest = -1;
	const auto look = [&](int i, int j) {
		if (i > 1 && j > 1 && i < cells - 1 && j < cells - 1 && (lowest < 0 || at_cell(j * wide + i) < at_cell(lowest))) {
			lowest = j * wide + i;
		}
	};
	const int from_i = int(std::lround((lake.x - x0) / cell));
	const int from_j = int(std::lround((lake.z - z0) / cell));
	const int reach = std::clamp(int(1.5 * m_pixel / cell), 1, cells / 4);
	for (int k = 0; k < 49; ++k) {
		look(from_i + (k % 7 - 3) * reach / 3, from_j + (k / 7 - 3) * reach / 3);
	}
	if (lowest < 0) {
		return false;
	}
	for (std::int32_t last = -1; last != lowest;) {
		last = lowest;
		for (const auto &step : kAround) {
			look(last % wide + step[0], last / wide + step[1]);
		}
	}
	using Entry = std::pair<float, std::int32_t>;
	std::priority_queue<Entry, std::vector<Entry>, std::greater<Entry>> open;
	std::vector<std::uint8_t> seen(ground.size(), 0);
	std::vector<std::int32_t> in;
	open.push({ ground[lowest], lowest });
	seen[lowest] = 1;
	float level = ground[lowest];
	while (!open.empty()) {
		const Entry e = open.top();
		open.pop();
		const int i = e.second % wide;
		const int j = e.second / wide;
		if (i == 0 || j == 0 || i == cells || j == cells || e.first < level - 2.5f) {
			level = std::max(level, i == 0 || j == 0 || i == cells || j == cells ? e.first : level); // over the rim, and down
			break;
		}
		level = std::max(level, e.first);
		in.push_back(e.second);
		for (const auto &step : kAround) {
			const std::int32_t n = (j + step[1]) * wide + i + step[0];
			if (!seen[n]) {
				seen[n] = 1;
				open.push({ at_cell(n), n });
			}
		}
	}
	level -= 0.8f;
	std::vector<std::uint8_t> wet(ground.size(), 0);
	std::size_t size = 0;
	for (const std::int32_t i : in) {
		wet[i] = ground[i] < level ? 1 : 0;
		size += wet[i];
	}
	if (roughly ? size < 2 : level - ground[lowest] < 3.0f || double(size) * cell * cell < 9000.0 || size < 12 || level < 4.0f) {
		return false;
	}
	// One cell more all round (where the shore runs between its corners), then soft edges.
	const auto wider = [&](const std::vector<std::uint8_t> &from) {
		std::vector<std::uint8_t> to = from;
		for (int j = 1; j < cells; ++j) {
			for (int i = 1; i < cells; ++i) {
				for (const auto &step : kAround) {
					to[j * wide + i] |= from[(j + step[1]) * wide + i + step[0]];
				}
			}
		}
		return to;
	};
	wet = wider(wider(wet));
	mask.assign(ground.size(), 0);
	for (int j = 1; j < cells; ++j) {
		for (int i = 1; i < cells; ++i) {
			int sum = 4 * wet[j * wide + i];
			for (int k = 0; k < 8; ++k) {
				sum += (k < 4 ? 2 : 1) * wet[(j + kAround[k][1]) * wide + i + kAround[k][0]];
			}
			mask[j * wide + i] = std::uint8_t(sum * 255 / 16);
		}
	}
	lake.x = x0 + (lowest % wide) * cell;
	lake.z = z0 + (lowest / wide) * cell;
	lake.level = level;
	lake.depth = level - ground[lowest];
	lake.radius = float(std::sqrt(double(size) * cell * cell / 3.14159265));
	lake.x0 = x0;
	lake.z0 = z0;
	lake.cell = float(cell);
	lake.wide = wide;
	return true;
}

Lake Waters::drawn_lake(int which, std::vector<std::uint8_t> &mask) const {
	const Basins::Basin &basin = m_basins->basins()[std::size_t(which)];
	constexpr int kCells = 128; // fine enough that its outline on maps isn't steps
	Lake lake{};
	lake.basin = which;
	lake.wide = kCells + 1;
	lake.level = basin.level;
	const double side = (std::max(basin.x1 - basin.x0, basin.y1 - basin.y0) + 3) * m_pixel;
	lake.cell = float(side / kCells);
	lake.x0 = (0.5 * (basin.x0 + basin.x1) + 0.5) * m_pixel - 0.5 * m_size - 0.5 * side;
	lake.z0 = (0.5 * (basin.y0 + basin.y1) + 0.5) * m_pixel - 0.5 * m_size - 0.5 * side;
	mask.assign(std::size_t(lake.wide) * lake.wide, 0);
	int wet = 0;
	float lowest = basin.level;
	for (int j = 1; j < kCells; ++j) {
		for (int i = 1; i < kCells; ++i) {
			const double x = lake.x0 + i * double(lake.cell);
			const double z = lake.z0 + j * double(lake.cell);
			const float ground = m_basins->within(which, x, z) > 0.5f ? m_ground(x, z, nullptr).height : basin.level;
			if (ground >= basin.level) {
				continue;
			}
			mask[std::size_t(j) * lake.wide + i] = 255;
			++wet;
			if (ground < lowest) {
				lowest = ground;
				lake.x = x;
				lake.z = z;
			}
		}
	}
	lake.depth = basin.level - lowest;
	lake.radius = float(std::sqrt(wet / 3.14159265) * double(lake.cell));
	return lake;
}

float Waters::in_hollow(const Lake &lake, double x, double z) const {
	if (lake.basin >= 0) {
		return m_basins->within(lake.basin, x, z);
	}
	const double gx = (x - lake.x0) / double(lake.cell);
	const double gz = (z - lake.z0) / double(lake.cell);
	if (gx <= 0.0 || gz <= 0.0 || gx >= lake.wide - 1 || gz >= lake.wide - 1) {
		return 0.0f;
	}
	const int i = int(gx);
	const int j = int(gz);
	const float tx = float(gx - i);
	const float tz = float(gz - j);
	const std::uint8_t *m = &m_masks[lake.mask + std::size_t(j) * lake.wide + i];
	const float a = float(m[0]) + (float(m[1]) - float(m[0])) * tx;
	const float b = float(m[lake.wide]) + (float(m[lake.wide + 1]) - float(m[lake.wide])) * tx;
	return (a + (b - a) * tz) / 255.0f;
}

float Waters::outside(const Lake &lake, double x, double z) const {
	const double dx = x - lake.x;
	const double dz = z - lake.z;
	const float from = float(std::sqrt(dx * dx + dz * dz));
	if (from > 1.5f * lake.radius + 200.0f || from < 0.5f * lake.radius) {
		return from - lake.radius; // far from the shore either way: near enough
	}
	const double u = x / m_size;
	const double v = z / m_size;
	const float n = 0.27f * net_noise(m_seed + 1u, u, v, net_cells(m_size / (1.1 * double(lake.radius)))) +
			0.11f * net_noise(m_seed + 2u, u, v, net_cells(m_size / (0.36 * double(lake.radius))));
	// Blended out toward where it is left out above, so the shore's distance never jumps.
	const float q = from / lake.radius;
	const float here = smoothstep(0.5f, 0.7f, q) * (1.0f - smoothstep(1.35f, 1.5f, q));
	return from - lake.radius * (1.0f + n * here);
}

// ------------------------------------------------------------------ the way a river takes

// From a to b along low ground, without climbing more than it must. Adds every place but the first.
void Waters::route(const RiverNode &a, const RiverNode &b, float half, std::vector<Way> &out) const {
	constexpr int kCells = 28;
	constexpr int kWide = kCells + 1;
	const double dx = b.x - a.x;
	const double dz = b.z - a.z;
	const double length = std::sqrt(dx * dx + dz * dz);
	const double cell = std::max(1.5 * length / kCells, 6.0);
	if (length < 3.0 * cell) {
		out.push_back({ b.x, b.z });
		return;
	}
	// `a` lies on a corner of the squares.
	const double mid = 0.5 * kCells * cell;
	const int ai = std::clamp(int((a.x - (0.5 * (a.x + b.x) - mid)) / cell + 0.5), 0, kCells);
	const int aj = std::clamp(int((a.z - (0.5 * (a.z + b.z) - mid)) / cell + 0.5), 0, kCells);
	const double x0 = a.x - ai * cell;
	const double z0 = a.z - aj * cell;
	const int bi = std::clamp(int((b.x - x0) / cell + 0.5), 0, kCells);
	const int bj = std::clamp(int((b.z - z0) / cell + 0.5), 0, kCells);
	float ground[kWide * kWide];
	float dear[kWide * kWide];
	const int wander = net_cells(m_size / std::max(6.0 * cell, double(24.0f * half)));
	for (int j = 0; j < kWide; ++j) {
		for (int i = 0; i < kWide; ++i) {
			const double x = x0 + i * cell;
			const double z = z0 + j * cell;
			const int at = j * kWide + i;
			ground[at] = m_ground(x, z, nullptr).height;
			double u = x / m_size;
			double v = z / m_size;
			wrap_place(u, v, 1.0);
			dear[at] = 1.0f + 0.9f * std::max(0.0f, net_noise(m_seed + 7u, u, v, wander) + 0.2f) + 0.12f * std::max(0.0f, ground[at] - a.level) + 0.05f * std::max(0.0f, b.level - ground[at]);
		}
	}
	float cost[kWide * kWide];
	std::int16_t from[kWide * kWide];
	std::fill(cost, cost + kWide * kWide, 1e12f);
	using Entry = std::pair<float, std::int32_t>;
	std::priority_queue<Entry, std::vector<Entry>, std::greater<Entry>> open;
	const int start = aj * kWide + ai;
	const int end = bj * kWide + bi;
	cost[start] = 0.0f;
	from[start] = -1;
	open.push({ 0.0f, start });
	while (!open.empty()) {
		const Entry e = open.top();
		open.pop();
		if (e.second == end) {
			break;
		}
		if (e.first > cost[e.second]) {
			continue;
		}
		const int i = e.second % kWide;
		const int j = e.second / kWide;
		for (int k = 0; k < 8; ++k) {
			const int ni = i + kAround[k][0];
			const int nj = j + kAround[k][1];
			if (ni < 0 || nj < 0 || ni >= kWide || nj >= kWide) {
				continue;
			}
			const int n = nj * kWide + ni;
			const float step = float(cell) * (k < 4 ? 1.0f : 1.41421356f);
			const float c = e.first + step * 0.5f * (dear[e.second] + dear[n]) + 22.0f * std::max(0.0f, ground[n] - ground[e.second]);
			if (c < cost[n]) {
				cost[n] = c;
				from[n] = std::int16_t(e.second);
				open.push({ c, n });
			}
		}
	}
	std::vector<std::int32_t> way;
	for (int at = end; at >= 0; at = from[at]) {
		way.push_back(at);
	}
	std::reverse(way.begin(), way.end());
	if (cell < 110.0) {
		for (std::size_t k = 1; k + 1 < way.size(); ++k) {
			out.push_back({ x0 + (way[k] % kWide) * cell, z0 + (way[k] / kWide) * cell });
		}
		out.push_back({ b.x, b.z });
		return;
	}
	// Still coarse: every few steps of it again, finer.
	RiverNode last = a;
	for (std::size_t k = 4; k + 2 < way.size(); k += 4) {
		const float lower = std::clamp(ground[way[k]] - below_land(half), b.level, last.level);
		const RiverNode next{ x0 + (way[k] % kWide) * cell, z0 + (way[k] / kWide) * cell, lower };
		route(last, next, half, out);
		last = next;
	}
	route(last, b, half, out);
}

std::unique_ptr<Course> Waters::make_course(const River &river) const {
	auto made = std::make_unique<Course>();
	const RiverNode *nodes = &m_nodes[river.first];
	const float half = 0.5f * (river.from + river.to);
	// A river that comes out of a lake, or runs into one, may have its end where the map's pixels
	// had the lake but its water doesn't reach: then it is led on to the water (and cut off at the
	// shore below), so it never begins or ends in a field.
	// The water is looked for on the way from the end toward the lake's middle, no further than a
	// couple of the map's pixels (a big lake's middle may lie across land), and the river is led a
	// little way into it.
	struct Reach {
		const Lake *lake = nullptr;
		RiverNode at{};
	};
	const auto lake_by = [&](const RiverNode &n) -> Reach {
		const Span *span = span_at(n.x, n.z);
		if (span == nullptr) {
			return {};
		}
		Reach best;
		for (int k = 0; k < span->lakes; ++k) {
			const Lake &lake = m_lakes[m_near[span->first + span->rivers + k]];
			if (lake.kind == Lake::kOasis || (in_hollow(lake, n.x, n.z) > 0.5f && m_ground(n.x, n.z, nullptr).height < lake.level - 0.3f)) {
				continue; // in its water already
			}
			const double far = std::sqrt((lake.x - n.x) * (lake.x - n.x) + (lake.z - n.z) * (lake.z - n.z));
			if (!(in_hollow(lake, n.x, n.z) > 0.05f || far < double(lake.radius) + 2.0 * m_pixel) || std::fabs(lake.level - n.level) >= 6.0f || far < 1.0) {
				continue;
			}
			const double dx = (lake.x - n.x) / far;
			const double dz = (lake.z - n.z) / far;
			const double longest = std::min(far, 2.0 * m_pixel + 100.0);
			for (double t = 25.0; t <= longest; t += 25.0) {
				const double x = n.x + dx * t;
				const double z = n.z + dz * t;
				if (in_hollow(lake, x, z) > 0.5f && m_ground(x, z, nullptr).height < lake.level - 0.3f) {
					const double in = std::min(t + 40.0, far);
					best = { &lake, RiverNode{ n.x + dx * in, n.z + dz * in, lake.level } };
					break;
				}
			}
		}
		return best;
	};
	const Reach from_lake = river.spring ? Reach{} : lake_by(nodes[0]);
	const Reach to_lake = river.mouth || river.joins > 0.0f ? Reach{} : lake_by(nodes[river.nodes - 1]);
	const Lake *source = from_lake.lake;
	const Lake *outlet = to_lake.lake;
	std::vector<Way> way;
	if (source != nullptr) {
		const RiverNode &from = from_lake.at;
		way.push_back({ from.x, from.z });
		route(from, nodes[0], half, way);
	} else {
		way.push_back({ nodes[0].x, nodes[0].z });
	}
	for (int n = 0; n + 1 < river.nodes; ++n) {
		route(nodes[n], nodes[n + 1], half, way);
	}
	if (outlet != nullptr) {
		route(nodes[river.nodes - 1], to_lake.at, half, way);
	}
	// Rounder: the corners of the squares it was found on are worn off ...
	for (int pass = 0; pass < 4; ++pass) {
		std::vector<Way> smooth = way;
		for (std::size_t i = 1; i + 1 < way.size(); ++i) {
			smooth[i] = { 0.25 * (way[i - 1].x + 2.0 * way[i].x + way[i + 1].x), 0.25 * (way[i - 1].z + 2.0 * way[i].z + way[i + 1].z) };
		}
		way = std::move(smooth);
	}
	// ... on level ground it winds (both ends stay where they are) ...
	{
		double before = 0.0, all = 0.0;
		for (std::size_t i = 1; i < way.size(); ++i) {
			all += std::sqrt((way[i].x - way[i - 1].x) * (way[i].x - way[i - 1].x) + (way[i].z - way[i - 1].z) * (way[i].z - way[i - 1].z));
		}
		const float fall = std::max(nodes[0].level - nodes[river.nodes - 1].level, 0.0f) / float(std::max(all, 1.0));
		const double wave = std::max(26.0 * double(half), 230.0);
		const double swing = 0.3 * wave * double(1.0f - smoothstep(0.012f, 0.06f, fall));
		const int cells = net_cells(m_size / wave);
		const std::vector<Way> straight = way;
		for (std::size_t i = 1; i + 1 < way.size() && swing > 1.0; ++i) {
			before += std::sqrt((straight[i].x - straight[i - 1].x) * (straight[i].x - straight[i - 1].x) + (straight[i].z - straight[i - 1].z) * (straight[i].z - straight[i - 1].z));
			const double from_end = std::min(before, all - before);
			const double amount = swing * double(smoothstep(0.0f, float(1.2 * wave), float(from_end)));
			const double u = straight[i].x / m_size;
			const double v = straight[i].z / m_size;
			way[i].x += amount * double(net_shift(m_seed + 20u, u, v, cells) + 0.4f * net_shift(m_seed + 22u, u, v, 2 * cells));
			way[i].z += amount * double(net_shift(m_seed + 21u, u, v, cells) + 0.4f * net_shift(m_seed + 23u, u, v, 2 * cells));
		}
	}
	// ... and the places between lie on curves through them.
	const double gap = std::clamp(1.2 * double(half), 9.0, 70.0);
	std::vector<Way> fine{ way[0] };
	for (std::size_t i = 0; i + 1 < way.size(); ++i) {
		const Way &p = way[i > 0 ? i - 1 : 0], &q = way[i], &r = way[i + 1], &s = way[std::min(i + 2, way.size() - 1)];
		const double dx = r.x - q.x;
		const double dz = r.z - q.z;
		const int parts = std::clamp(int(std::sqrt(dx * dx + dz * dz) / gap + 0.5), 1, 24);
		for (int k = 1; k <= parts; ++k) {
			const double t = double(k) / parts;
			const double t2 = t * t;
			const double t3 = t2 * t;
			const auto curve = [&](double a, double b, double c, double d) {
				return 0.5 * (2.0 * b + (c - a) * t + (2.0 * a - 5.0 * b + 4.0 * c - d) * t2 + (3.0 * b - a - 3.0 * c + d) * t3);
			};
			fine.push_back({ curve(p.x, q.x, r.x, s.x), curve(p.z, q.z, r.z, s.z) });
		}
	}
	double total = 0.0;
	std::vector<float> along(fine.size(), 0.0f);
	for (std::size_t i = 1; i < fine.size(); ++i) {
		const double dx = fine[i].x - fine[i - 1].x;
		const double dz = fine[i].z - fine[i - 1].z;
		total += std::sqrt(dx * dx + dz * dz);
		along[i] = float(total);
	}
	// Levels: under the ground, never up.
	const float spring = m_ground(fine[0].x, fine[0].z, nullptr).height - below_land(river.from);
	const float first = river.spring ? std::max(nodes[0].level, spring) : source != nullptr ? std::max(nodes[0].level, source->level) : nodes[0].level;
	const float last = outlet != nullptr ? std::min(nodes[river.nodes - 1].level, outlet->level) : nodes[river.nodes - 1].level;
	std::vector<Course::Point> &points = made->points;
	// The surface of the lake a place lies in, if any: there the river runs at the lake's level, not
	// down on its bed (it is left out across the lake below, but goes on from there at that level).
	const auto lake_top = [&](double x, double z, float ground) {
		float top = -kNever;
		if (const Span *span = span_at(x, z)) {
			for (int k = 0; k < span->lakes; ++k) {
				const Lake &lake = m_lakes[m_near[span->first + span->rivers + k]];
				if (lake.kind != Lake::kOasis && ground < lake.level - 0.3f && in_hollow(lake, x, z) > 0.5f) {
					top = std::max(top, lake.level);
				}
			}
		}
		return top;
	};
	std::vector<float> in_lake(fine.size());
	for (std::size_t i = 0; i < fine.size(); ++i) {
		in_lake[i] = lake_top(fine[i].x, fine[i].z, m_ground(fine[i].x, fine[i].z, nullptr).height);
	}
	// Where a river comes out between its banks into a bay: the land on both sides of it is under
	// the sea. There it ends (or where it reaches the sea itself, whichever comes first), and the
	// sea, whatever shape the bay has, takes over.
	const auto opens = [&](const Way &before, const Way &here, float half) {
		const double dx = here.x - before.x;
		const double dz = here.z - before.z;
		const double length = std::max(std::sqrt(dx * dx + dz * dz), 0.01);
		const double out = 1.6 * double(half) + 6.0;
		for (int side = -1; side <= 1; side += 2) {
			if (m_ground(here.x - dz / length * out * side, here.z + dx / length * out * side, nullptr).height > -0.3f) {
				return false;
			}
		}
		return true;
	};
	for (std::size_t i = 0; i < fine.size(); ++i) {
		const float ground = m_ground(fine[i].x, fine[i].z, nullptr).height;
		float h = river.from + (river.to - river.from) * float(double(along[i]) / std::max(total, 1.0));
		const float before = i == 0 ? first : points.back().level;
		const float shown_ground = in_lake[i] > -kNever ? std::max(ground, in_lake[i] + below_land(h)) : ground;
		const float level = i == 0 ? first : std::clamp(shown_ground - below_land(h), last, before);
		// A spring seeps out of the ground: narrow and shallow at first, a brook after some 300 m.
		const float grown = river.spring ? smoothstep(0.0f, 300.0f, along[i]) : 1.0f;
		h *= 0.3f + 0.7f * grown;
		points.push_back({ fine[i].x, fine[i].z, level, ground, h, along[i], bed_depth(h) * (0.15f + 0.85f * grown) });
		if (river.mouth && i > 0 && (ground < -0.1f || opens(fine[i - 1], fine[i], h))) {
			points.back().level = 0.0f;
			break; // the sea, or the bay it runs out into
		}
	}
	if (!river.mouth) {
		points.back().level = last;
	}
	// It runs down evenly, also where the land drops steeply: rapids there, never a fall.
	for (int pass = 0; pass < 12; ++pass) {
		float before = points[0].level;
		for (std::size_t i = 1; i + 1 < points.size(); ++i) {
			const float own = points[i].level;
			points[i].level = std::min(own, 0.5f * (before + points[i + 1].level));
			before = own;
		}
	}
	// Across a lake there is no river: it ends a little way into the lake's water and begins again a
	// little before it leaves it, so that the two waters meet (mesh() lets one give way to the other).
	{
		constexpr std::size_t kInto = 2; // points
		std::vector<std::uint8_t> in(points.size());
		for (std::size_t i = 0; i < points.size(); ++i) {
			in[i] = lake_top(points[i].x, points[i].z, points[i].ground) > -kNever ? 1 : 0;
		}
		std::vector<Course::Point> kept;
		std::size_t last_kept = 0;
		for (std::size_t i = 0; i < points.size(); ++i) {
			bool keep = false;
			for (std::size_t k = i > kInto ? i - kInto : 0; k <= std::min(i + kInto, points.size() - 1); ++k) {
				keep = keep || !in[k];
			}
			if (keep) {
				if (!kept.empty() && last_kept + 1 < i) {
					kept.back().last = true;
				}
				kept.push_back(points[i]);
				last_kept = i;
			}
		}
		if (kept.size() >= 2) {
			points = std::move(kept);
		}
	}
	// Off a high coast it runs down to the sea as rapids, without a bay.
	float shore = 0.0f;
	for (const Course::Point &p : points) {
		if (points.back().along - p.along < 80.0f) {
			shore = std::max(shore, p.ground);
		}
	}
	made->bay_x = points.back().x;
	made->bay_z = points.back().z;
	if (river.mouth && shore < 16.0f) {
		// As wide as it is down to its end; over its last stretch its water comes down to the
		// sea's, so its surface fades out (inland_water.gdshader) while it is still between its
		// banks, and the sea is all there is in the bay beyond.
		const float fade = std::clamp(5.0f * points.back().half, 40.0f, std::max(0.5f * points.back().along, 1.0f));
		const float from = points.back().along - fade;
		for (Course::Point &p : points) {
			p.level *= 1.0f - smoothstep(0.0f, 1.0f, std::clamp((p.along - from) / fade, 0.0f, 1.0f));
		}
	}
	points.back().last = true;
	made->main = points.size();
	add_arms(river, *made);
	for (std::size_t i = 0; i + 1 < points.size();) {
		if (points[i].last) {
			++i;
			continue;
		}
		Course::Part part{ kNever, kNever, -kNever, -kNever, 0.0f, std::uint32_t(i), std::uint32_t(i) };
		const Course::Point &o = points[0];
		while (part.end < i + 8 && !points[part.end].last) {
			++part.end;
		}
		for (std::size_t k = i; k <= part.end; ++k) {
			const Course::Point &p = points[k];
			part.x0 = std::min(part.x0, float(p.x - o.x));
			part.x1 = std::max(part.x1, float(p.x - o.x));
			part.z0 = std::min(part.z0, float(p.z - o.z));
			part.z1 = std::max(part.z1, float(p.z - o.z));
			const float cut = std::max(p.ground - p.level, 0.0f);
			part.reach = std::max(part.reach, p.half + std::min(45.0f + 10.0f * cut + 1.5f * p.half, kReach));
		}
		made->main_parts += i < made->main ? 1 : 0;
		i = part.end;
		made->parts.push_back(part);
	}
	return made;
}

// Rivulets that run together at a spring. They only ever cut into the land as it is: their level
// follows it down, and where it rises or has cliffs there are none.
void Waters::add_arms(const River &river, Course &course) const {
	std::vector<Course::Point> &points = course.points;
	const std::size_t main = course.main;
	const auto at_along = [&](float along) {
		std::size_t i = 0;
		while (i + 2 < main && points[i + 1].along < along) {
			++i;
		}
		return i;
	};
	const std::int32_t own = std::int32_t(river.first);
	// From p to q, bent toward the way (bend_x, bend_z) at p; levels from the ground, never up.
	const auto arm = [&](Way p, Way bend, Way q, float half_from, float half_to, float deep_from, float deep_to, float top, float bottom, float along) {
		const double dx = q.x - p.x;
		const double dz = q.z - p.z;
		const double length = std::sqrt(dx * dx + dz * dz);
		const int steps = std::clamp(int(length / 9.0), 4, 60);
		std::vector<Course::Point> made;
		float level = top;
		for (int k = 0; k <= steps; ++k) {
			const double t = double(k) / steps;
			const double a = (1.0 - t) * (1.0 - t), b = 2.0 * t * (1.0 - t), c = t * t;
			const double x = a * p.x + b * bend.x + c * q.x;
			const double z = a * p.z + b * bend.z + c * q.z;
			const float ground = m_ground(x, z, nullptr).height;
			level = std::min(level, std::max(ground - 0.25f, bottom));
			if (ground - level > 5.0f) {
				return;
			}
			made.push_back({ x, z, level, ground, half_from + (half_to - half_from) * float(t), along + float(t * length), deep_from + (deep_to - deep_from) * float(t) });
		}
		if (made.back().level > bottom + 1.0f) {
			return; // it would end in a step
		}
		made.back().level = bottom;
		made.back().last = true;
		points.insert(points.end(), made.begin(), made.end());
	};
	const float length = points[main - 1].along;
	if (river.spring && length > 400.0f) {
		for (int side = -1; side <= 1; side += 2) {
			const std::size_t j = at_along(70.0f + 110.0f * hash01(m_seed, own, 40 + side));
			const Course::Point to = points[j];
			const double ux = points[0].x - to.x;
			const double uz = points[0].z - to.z;
			const double far = std::sqrt(ux * ux + uz * uz);
			if (far < 30.0) {
				continue;
			}
			// Up the valley, 40 to 55 degrees to the side.
			const double size = (0.8 + 0.7 * double(hash01(m_seed, own, 50 + side))) * std::max(far, 70.0) / far;
			const double c = 0.7 * size, s = 0.72 * size * side;
			const Way from{ to.x + c * ux - s * uz, to.z + s * ux + c * uz };
			const float top = m_ground(from.x, from.z, nullptr).height - 0.2f;
			if (top < to.level + 0.2f) {
				continue; // no water comes from there
			}
			const Way bend{ to.x + 0.55 * ux * size, to.z + 0.55 * uz * size };
			arm(from, bend, { to.x, to.z }, 0.7f * kSpring, 0.9f * kSpring, 0.3f, 0.5f, top, to.level, 0.0f);
		}
	}
}

const Course &Waters::course(std::size_t river) const {
	std::atomic<const Course *> &kept = m_courses[river];
	const Course *c = kept.load(std::memory_order_acquire);
	if (c == nullptr) {
		// Two threads may both make it; they get the same one, and one is kept.
		std::unique_ptr<Course> made = make_course(m_rivers[river]);
		if (kept.compare_exchange_strong(c, made.get(), std::memory_order_acq_rel)) {
			c = made.release();
		}
	}
	return *c;
}

// Which rivers and lakes each pixel of the map has to look at.
void Waters::list_near() {
	const int res = m_resolution;
	std::vector<std::pair<std::uint32_t, std::uint32_t>> entries; // pixel, river (or lake, marked)
	constexpr std::uint32_t kLake = 1u << 31;
	const auto pixel = [&](double m) { return std::clamp(int(std::floor((m / m_size + 0.5) * res)), 0, res - 1); };
	const auto box = [&](double x0, double z0, double x1, double z1, std::uint32_t what) {
		for (int y = pixel(z0); y <= pixel(z1); ++y) {
			for (int x = pixel(x0); x <= pixel(x1); ++x) {
				entries.push_back({ std::uint32_t(y) * res + x, what });
			}
		}
	};
	for (std::size_t n = 0; n < m_rivers.size(); ++n) {
		const River &r = m_rivers[n];
		const double widest = double(std::max(r.from, r.to));
		const double reach = widest + std::min(250.0 + 1.5 * widest, double(kReach));
		const double bend = 0.3 * std::max(13.0 * double(r.from + r.to), 230.0);
		for (int k = 0; k + 1 < r.nodes; ++k) {
			const RiverNode &a = m_nodes[r.first + k];
			const RiverNode &b = m_nodes[r.first + k + 1];
			const double dx = b.x - a.x;
			const double dz = b.z - a.z;
			// The square route() looks for a way in, and what the way reaches beyond it.
			const double side = 0.8 * std::sqrt(dx * dx + dz * dz) + reach;
			const double mx = 0.5 * (a.x + b.x);
			const double mz = 0.5 * (a.z + b.z);
			box(mx - side - bend, mz - side - bend, mx + side + bend, mz + side + bend, std::uint32_t(n));
		}
		// On to a lake's water from either end (make_course()): the way there too.
		for (const RiverNode *end : { &m_nodes[r.first], &m_nodes[r.first + r.nodes - 1] }) {
			for (const Lake &l : m_lakes) {
				const double dx = l.x - end->x;
				const double dz = l.z - end->z;
				const double far = double(l.radius) + 2.0 * m_pixel;
				if (l.kind != Lake::kOasis && dx * dx + dz * dz < far * far) {
					const double lead = 2.0 * m_pixel + 140.0 + reach + bend; // as far as make_course() looks, and a way's bends
					box(end->x - lead, end->z - lead, end->x + lead, end->z + lead, std::uint32_t(n));
					break;
				}
			}
		}
	}
	for (std::size_t n = 0; n < m_lakes.size(); ++n) {
		const Lake &l = m_lakes[n];
		if (l.kind == Lake::kOasis) {
			const double reach = 1.5 * double(l.radius) + 250.0;
			box(l.x - reach, l.z - reach, l.x + reach, l.z + reach, std::uint32_t(n) | kLake);
		} else {
			const double side = double(l.cell) * (l.wide - 1);
			box(l.x0, l.z0, l.x0 + side, l.z0 + side, std::uint32_t(n) | kLake);
		}
	}
	std::sort(entries.begin(), entries.end());
	entries.erase(std::unique(entries.begin(), entries.end()), entries.end());
	m_span_of.assign(std::size_t(res) * res, 0);
	m_spans.assign(1, {});
	m_near.reserve(entries.size());
	for (const auto &[at, what] : entries) {
		if (m_span_of[at] == 0) {
			m_span_of[at] = std::uint32_t(m_spans.size());
			m_spans.push_back({ std::uint32_t(m_near.size()), 0, 0 });
		}
		Span &span = m_spans[m_span_of[at]];
		what & kLake ? ++span.lakes : ++span.rivers;
		m_near.push_back(what & ~kLake);
	}
}

const Waters::Span *Waters::span_at(double x, double z) const {
	const int px = std::clamp(int((x / m_size + 0.5) * m_resolution), 0, m_resolution - 1);
	const int pz = std::clamp(int((z / m_size + 0.5) * m_resolution), 0, m_resolution - 1);
	const std::uint32_t at = m_span_of[std::size_t(pz) * m_resolution + px];
	return at == 0 ? nullptr : &m_spans[at];
}

namespace {
// The nearest place on a stretch of river.
struct Nearest {
	float t;   // 0..1 along it
	float off; // metres outside the bank, < 0 in the river
	float end; // metres beyond either end
	float half, level, ground, depth;
};

Nearest nearest(const Course::Point &a, const Course::Point &b, double x, double z) {
	const float dx = float(b.x - a.x);
	const float dz = float(b.z - a.z);
	const float px = float(x - a.x);
	const float pz = float(z - a.z);
	const float length2 = std::max(dx * dx + dz * dz, 1e-4f);
	const float s = (px * dx + pz * dz) / length2;
	Nearest n;
	n.t = std::clamp(s, 0.0f, 1.0f);
	const float ex = px - n.t * dx;
	const float ez = pz - n.t * dz;
	n.half = a.half + (b.half - a.half) * n.t;
	n.off = std::sqrt(ex * ex + ez * ez) - n.half;
	n.end = std::fabs(s - n.t) * std::sqrt(length2);
	n.level = a.level + (b.level - a.level) * n.t;
	n.ground = a.ground + (b.ground - a.ground) * n.t;
	n.depth = a.depth + (b.depth - a.depth) * n.t;
	return n;
}

// `from`, `to`: which of its parts.
// Calls fn(stretch's first point, second point) for all that may matter at (x, z).
template <typename Fn>
void for_near(const Course &course, std::size_t from, std::size_t to, double x, double z, float at_most, const Fn &fn) {
	const std::vector<Course::Point> &points = course.points;
	const float px = float(x - points[0].x);
	const float pz = float(z - points[0].z);
	for (std::size_t k = from; k < to; ++k) {
		const Course::Part &part = course.parts[k];
		const float dx = std::max({ part.x0 - px, px - part.x1, 0.0f });
		const float dz = std::max({ part.z0 - pz, pz - part.z1, 0.0f });
		const float reach = std::min(part.reach, at_most);
		if (dx * dx + dz * dz >= reach * reach) {
			continue;
		}
		for (std::size_t i = part.first; i < part.end; ++i) {
			fn(points[i], points[i + 1]);
		}
	}
}
} // namespace

void Waters::carve(double x, double z, float uneven, float finest, SurfacePoint &p) const {
	const Span *span = span_at(x, z);
	if (span == nullptr) {
		return;
	}
	const std::uint32_t *near = &m_near[span->first];
	float wet = 0.0f;
	float on_lake = 0.0f;
	bool ice = false;
	// Along a lake's shore the land that holds its water stays as high as it is: a river cutting
	// through it would leave the lake standing in the air (all but where the river is as high).
	float rim = -kNever, rim_level = kNever;
	float drawn = kNoWater; // the highest lake whose water is drawn here, where the ground is lower (kShownFrom)
	for (int i = 0; i < span->lakes; ++i) {
		const Lake &lake = m_lakes[near[span->rivers + i]];
		if (lake.kind == Lake::kOasis) {
			const float off = outside(lake, x, z);
			if (off >= 200.0f) {
				continue;
			}
			const float sides = net_noise(m_seed + 3u, x / m_size, z / m_size, m_side_noise);
			float most, least;
			if (off <= 0.0f) {
				const float in = -off * 0.08f / lake.depth;
				most = least = lake.level - lake.depth * in / (1.0f + in);
				p.water = lake.level;
			} else {
				const float far = smoothstep(100.0f, 200.0f, off);
				// A shallow bowl: the sand rises from the water without a step or a flat ring, and a
				// low rim holds the water only as far out as it must.
				most = lake.level + 0.06f * off + 0.1f * (1.0f + 0.5f * sides) * std::max(off - 3.0f, 0.0f) +
						uneven * smoothstep(3.0f, 45.0f, off) + 4000.0f * far * far;
				least = lake.level + 0.3f * smoothstep(0.0f, 6.0f, off) - 0.08f * std::max(off - 8.0f, 0.0f);
			}
			p.height = std::min(std::max(p.height, least), most);
			wet = std::max(wet, 1.0f - smoothstep(0.0f, 3.0f, off));
			p.oasis = std::max(p.oasis, 1.0f - smoothstep(25.0f, 110.0f, off + 14.0f * sides)); // green all round the puddle
			continue;
		}
		const float in = in_hollow(lake, x, z);
		if (in <= 0.3f) {
			continue;
		}
		// Along the shore the small bumps are worn off, so it runs in smooth curves.
		const float calm = 1.0f - smoothstep(0.7f, 4.5f, std::fabs(p.height - lake.level));
		p.height -= 0.9f * uneven * calm * smoothstep(0.35f, 0.5f, in);
		// Where the hollow ends low (at its way out), a low bank holds the water: a rounded crest by
		// the shore that runs out gently on both sides, in metres (how quickly `in` changes depends
		// on the size of the lake's cells). Only where the hollow fades out does it fall more steeply.
		const float in_x = in_hollow(lake, x + 1.0, z);
		const float in_z = in_hollow(lake, x, z + 1.0);
		const float per_metre = std::max(std::sqrt((in_x - in) * (in_x - in) + (in_z - in) * (in_z - in)), 0.002f);
		const float crest = (0.41f - in) / per_metre; // metres outside the crest, < 0 toward the water
		const float slope = crest > 0.0f ? 0.2f + 3.0f * (1.0f - smoothstep(0.3f, 0.37f, in)) : 0.25f;
		p.height = std::max(p.height, lake.level + 0.5f - 0.5f * smoothstep(0.0f, 4.0f, std::fabs(crest)) - slope * std::max(std::fabs(crest) - 2.0f, 0.0f));
		const float deep = lake.level - p.height;
		const float there = smoothstep(0.4f, 0.5f, in);
		if (deep > 0.0f && there > 0.0f) {
			on_lake = std::max(on_lake, there * smoothstep(0.0f, 1.2f, deep));
			if (lake.kind == Lake::kFrozen) {
				ice = ice || in > 0.45f;
				p.height += deep * there;
			} else {
				p.height -= there * 0.6f * deep * smoothstep(0.0f, 9.0f, deep);
				if (in > 0.45f) {
					p.water = std::max(p.water, lake.level);
				}
			}
		}
		if (lake.kind != Lake::kFrozen && in > kShownFrom) {
			drawn = std::max(drawn, lake.level);
		}
		wet = std::max(wet, there * (1.0f - smoothstep(0.0f, 0.9f, -deep)));
		if (in > 0.3f && in < 0.5f) {
			rim = std::max(rim, std::min(p.height, lake.level + 0.15f));
			rim_level = std::min(rim_level, lake.level);
		}
	}
	// Rivers: the land comes down to them as a whole, as far out as it has to; then bed and banks.
	float shift = 0.0f;
	float most = kNever;
	float least = -kNever;
	float hold = -kNever;
	float calm = 0.0f; // by a river the small bumps are worn off
	for (int i = 0; i < span->rivers; ++i) {
		const River &river = m_rivers[near[i]];
		if (2.0f * std::max(river.from, river.to) < finest) {
			continue;
		}
		const Course &c = course(near[i]);
		const float shut = 1500.0f * on_lake;
		// In the bed of the river it joins it has none of its own.
		const Course::Point &end = c.points[c.main - 1];
		float joined = 0.0f;
		if (river.joins > 0.0f) {
			const double dx = x - end.x;
			const double dz = z - end.z;
			joined = 1.0f - smoothstep(1.0f, 1.3f, float(std::sqrt(dx * dx + dz * dz)) / river.joins);
		}
		// Where a stream begins (a spring, a rivulet) the land beyond it is left as it is: it seeps
		// out of the ground, no hollow is dug behind it.
		const auto head = [&](const Course::Point &a, const Nearest &n) {
			const std::size_t at = std::size_t(&a - c.points.data());
			const bool begins = at == 0 ? river.spring : c.points[at - 1].last;
			return begins && n.t <= 0.0f ? smoothstep(0.0f, 2.0f + n.half, n.end) : 0.0f;
		};
		// The rivulets at its spring cut into the land, and through its banks; they have none to keep up.
		float through = 0.0f;
		for_near(c, c.main_parts, c.parts.size(), x, z, 60.0f, [&](const Course::Point &a, const Course::Point &b) {
			const Nearest n = nearest(a, b, x, z);
			if (n.off >= 14.0f || head(a, n) >= 1.0f) {
				return;
			}
			const float beyond = head(a, n);
			const float out = std::max(n.off, 0.0f);
			const float q = std::clamp(1.0f + n.off / n.half, 0.0f, 1.0f);
			const float in = 1.0f - q * q;
			most = std::min(most, n.level - n.depth * in * (0.35f + 0.65f * in) + bank_rise(out) + 300.0f * std::max(smoothstep(8.0f, 14.0f, out), beyond) + shut);
			through = std::max(through, 1.0f - smoothstep(-0.3f * n.half, 3.0f, n.off));
			calm = std::max(calm, 1.0f - smoothstep(0.0f, 10.0f, out));
			wet = std::max(wet, (1.0f - smoothstep(0.0f, 2.0f, out)) * (1.0f - on_lake) * smoothstep(0.4f, 2.5f, n.level));
			if (n.off <= 0.0f && n.level > 0.05f && on_lake <= 0.0f) {
				p.water = std::max(p.water, n.level);
			}
		});
		for_near(c, 0, c.main_parts, x, z, 2000.0f, [&](const Course::Point &a, const Course::Point &b) {
			const Nearest n = nearest(a, b, x, z);
			const float cut = std::max(n.ground - n.level, 0.0f);
			const float wide = std::min(40.0f + 10.0f * cut + 1.5f * n.half, kReach);
			const float beyond = head(a, n);
			if (n.off >= wide || beyond >= 1.0f) {
				return;
			}
			const float out = std::max(n.off, 0.0f);
			const float share = (1.0f - smoothstep(0.0f, wide, out)) * (1.0f - beyond);
			// What lies lower than the water already stays as it is; elsewhere a gentle rise is left.
			shift = std::max(shift, std::min(cut * share * (1.0f - on_lake), 0.88f * std::max(p.height - n.level, 0.0f)));
			const float q = std::clamp(1.0f + n.off / n.half, 0.0f, 1.0f); // 0 in the middle, 1 at the bank
			const float in = 1.0f - q * q;
			// A round bed whose sides run out into a gentle beach, and on into the bank without an edge.
			const float bed = n.level - n.depth * in * (0.35f + 0.65f * in);
			const float bank = std::min(bank_rise(out), 0.5f);
			calm = std::max(calm, 1.0f - smoothstep(2.0f, 16.0f, out));
			most = std::min(most, bed + bank_rise(out) + 300.0f * std::max(smoothstep(0.6f * wide, wide, out), beyond) + shut);
			const float low = 600.0f * (1.0f - smoothstep(0.05f, 0.7f, n.level)) + shut + 600.0f * std::max({ joined, through, beyond }); // by the sea, in lakes, behind a spring: no banks to keep up
			least = std::max(least, bed + bank - 0.3f * std::max(out - 4.0f, 0.0f) - 300.0f * smoothstep(0.5f * wide, wide, out) - low);
			// The bank that keeps a river up where the land beside it is lower: it runs out like a
			// low dyke, not a wall.
			hold = std::max(hold, bed + bank - 0.08f * std::min(std::max(out - 2.0f, 0.0f), 3.0f) * std::max(out - 2.0f, 0.0f) -
					0.9f * std::max(out - 5.0f, 0.0f) - 4.0f * std::max(n.end - 0.1f, 0.0f) - low);
			const float by_sea = smoothstep(0.4f, 2.5f, n.level);
			wet = std::max(wet, (1.0f - smoothstep(0.0f, 1.2f + 0.12f * n.half, out)) * (1.0f - on_lake) * by_sea);
			if (n.off <= 0.0f && n.level > 0.05f && on_lake <= 0.0f) {
				p.water = std::max(p.water, n.level);
			}
		});
	}
	const float was = p.height;
	p.height = std::max(std::min(std::max(p.height - shift - 0.85f * uneven * calm * (1.0f - on_lake), least), most), hold);
	if (p.height < rim && !(p.water != kNoWater && p.water >= rim_level - 0.35f)) {
		p.height = rim; // the lake's bank; a river as high as the lake may run through it
	}
	// Ground a river or the smoothing of its banks brought down below a lake's level lies in the
	// lake's water too: it is drawn there, so nothing may grow there.
	if (drawn > p.height) {
		p.water = std::max(p.water, drawn);
	}
	p.wet = wet;
	if (p.water < p.height - 0.02f && !ice) {
		p.water = kNoWater;
	}
	p.rock *= 1.0f - 0.5f * wet;
	p.cliff *= 1.0f - wet;
	if (ice) {
		p.frozen = 1.0f;
		p.arctic = 1.0f;
		p.desert = 0.0f;
		p.rainforest = 0.0f;
		p.rock = 0.0f;
		p.cliff = 1.0f; // flat, without rock: the shader shows lake ice
		p.ice = 1.0f;   // nothing grows there
		p.wet = 0.0f;
	} else if (was - p.height > 2.0f) {
		p.ice *= 1.0f - 0.5f * wet;
	}
	if (p.oasis > 0.0f) {
		p.desert *= 1.0f - 0.85f * p.oasis;
	}
}

bool Waters::at(double x, double z, InlandWater &out) const {
	const Span *span = span_at(x, z);
	if (span == nullptr) {
		return false;
	}
	const std::uint32_t *near = &m_near[span->first];
	bool found = false;
	bool ice = false;
	for (int i = 0; i < span->lakes; ++i) {
		const Lake &lake = m_lakes[near[span->rivers + i]];
		if (lake.kind == Lake::kOasis ? outside(lake, x, z) < 0.0f : in_hollow(lake, x, z) > 0.45f) {
			out = { double(lake.level), 0.0f, 0.0f, false, false, lake.kind == Lake::kOasis };
			ice = lake.kind == Lake::kFrozen;
			found = true;
		}
	}
	// A river beside it may still stand higher.
	for (int i = 0; i < span->rivers; ++i) {
		const River &river = m_rivers[near[i]];
		const float widest = std::max(river.from, river.to);
		const Course &c = course(near[i]);
		for_near(c, 0, c.parts.size(), x, z, widest + 1.0f, [&](const Course::Point &a, const Course::Point &b) {
			const Nearest n = nearest(a, b, x, z);
			if (n.off >= 1.0f || n.level <= 0.05f || (found && (double(n.level) < out.level || (!ice && double(n.level) == out.level)))) {
				return;
			}
			const double dx = b.x - a.x;
			const double dz = b.z - a.z;
			const double length = std::max(std::sqrt(dx * dx + dz * dz), 0.1);
			const double speed = double(river_speed((a.level - b.level) / float(length))); // alike everywhere across it
			out = { double(n.level), float(dx / length * speed), float(dz / length * speed), true, river.arctic };
			found = true;
			ice = false;
		});
	}
	return found && !ice;
}

float river_speed(float drop) {
	return std::min(1.0f + 7.0f * std::sqrt(std::max(drop, 0.0f)), 6.0f);
}

// ------------------------------------------------------------------ meshes

WaterMesh Waters::mesh(double x0, double z0, double side, double step, float narrowest, const GroundHeight &ground, float cell) const {
	WaterMesh out;
	// Which rivers and lakes may reach in. The square may lie across the map's edge: places are
	// taken as they are, so the caller asks on the map (no water lies near its edge).
	std::vector<std::uint32_t> rivers, lakes;
	const auto pixel = [&](double m) { return std::clamp(int(std::floor((m / m_size + 0.5) * m_resolution)), 0, m_resolution - 1); };
	for (int y = pixel(z0); y <= pixel(z0 + side); ++y) {
		for (int x = pixel(x0); x <= pixel(x0 + side); ++x) {
			const Span &span = m_spans[m_span_of[std::size_t(y) * m_resolution + x]];
			rivers.insert(rivers.end(), m_near.begin() + span.first, m_near.begin() + span.first + span.rivers);
			lakes.insert(lakes.end(), m_near.begin() + span.first + span.rivers, m_near.begin() + span.first + span.rivers + span.lakes);
		}
	}
	for (auto *list : { &rivers, &lakes }) {
		std::sort(list->begin(), list->end());
		list->erase(std::unique(list->begin(), list->end()), list->end());
	}
	const auto add = [&out, x0, z0](double x, float y, double z, const float (&flow)[4], const float (&kind)[4], const float (&way)[4]) {
		const std::int32_t index = std::int32_t(out.positions.size() / 3);
		out.lowest = index == 0 ? y : std::min(out.lowest, y);
		out.highest = index == 0 ? y : std::max(out.highest, y);
		out.positions.insert(out.positions.end(), { float(x - x0), y, float(z - z0) });
		out.flow.insert(out.flow.end(), flow, flow + 4);
		out.kind.insert(out.kind.end(), kind, kind + 4);
		out.way.insert(out.way.end(), way, way + 4);
		return index;
	};
	const auto inside = [&](double x, double z) { return x >= x0 && z >= z0 && x < x0 + side && z < z0 + side; };

	for (const std::uint32_t l : lakes) {
		const Lake &lake = m_lakes[l];
		if (lake.kind == Lake::kFrozen || lake.radius < 3.0f * narrowest) {
			continue;
		}
		const bool oasis = lake.kind == Lake::kOasis;
		const double reach = 1.45 * double(lake.radius) + 10.0;
		const double lx0 = oasis ? lake.x - reach : lake.x0;
		const double lz0 = oasis ? lake.z - reach : lake.z0;
		const double across = oasis ? 2.0 * reach : double(lake.cell) * (lake.wide - 1);
		const int cells = oasis ? 256 : 64;
		const double cell_side = side / cells;
		if (lx0 + across < x0 || lz0 + across < z0 || lx0 > x0 + side || lz0 > z0 + side) {
			continue;
		}
		const auto index = [&](double m, double from) { return std::clamp(int(std::floor((m - from) / cell_side)), 0, cells); };
		const int i0 = index(lx0, x0);
		const int j0 = index(lz0, z0);
		const int wide = std::min(index(lx0 + across, x0) + 1, cells) - i0 + 1;
		const int deep = std::min(index(lz0 + across, z0) + 1, cells) - j0 + 1;
		std::vector<float> off(std::size_t(wide) * deep);
		std::vector<std::int32_t> made(off.size(), -1);
		for (int j = 0; j < deep; ++j) {
			for (int i = 0; i < wide; ++i) {
				const double x = x0 + (i0 + i) * cell_side;
				const double z = z0 + (j0 + j) * cell_side;
				off[std::size_t(j) * wide + i] = oasis ? outside(lake, x, z) : 60.0f * (0.43f - in_hollow(lake, x, z));
			}
		}
		const auto corner = [&](int i, int j) {
			std::int32_t &m = made[std::size_t(j) * wide + i];
			if (m < 0) {
				const double x = x0 + (i0 + i) * cell_side;
				const double z = z0 + (j0 + j) * cell_side;
				m = add(x, lake.level, z, { float(x - lake.x), float(z - lake.z), 0.0f, off[std::size_t(j) * wide + i] }, { 1.0f, 0.0f, oasis ? 1.0f : 0.0f, 0.0f }, { 0.0f, 0.0f, float(cell_side), 0.0f });
			}
			return m;
		};
		for (int j = 0; j + 1 < deep; ++j) {
			for (int i = 0; i + 1 < wide; ++i) {
				const std::size_t at = std::size_t(j) * wide + i;
				if (std::min({ off[at], off[at + 1], off[at + wide], off[at + wide + 1] }) > 3.0f) {
					continue;
				}
				const std::int32_t a = corner(i, j), b = corner(i + 1, j), c = corner(i, j + 1), d = corner(i + 1, j + 1);
				out.indices.insert(out.indices.end(), { a, b, d, a, d, c });
			}
		}
	}

	for (const std::uint32_t r : rivers) {
		const River &river = m_rivers[r];
		if (std::max(river.from, river.to) < narrowest) {
			continue;
		}
		const Course &c = course(r);
		const std::vector<Course::Point> &points = c.points;
		const bool fine = step < 20.0;
		const int across = fine ? 6 : 2;
		// How much of the river shows at a place: it gives way to the lakes it comes from or runs into.
		// `top`: the level of such a lake, whose water the river's is laid over until it is gone.
		const auto share_at = [&](double x, double z, float level, float &top) {
			float share = 1.0f;
			for (const std::uint32_t l : lakes) {
				const Lake &lake = m_lakes[l];
				if (lake.kind == Lake::kOasis || std::fabs(lake.level - level) > 1.5f) {
					continue;
				}
				const float in = in_hollow(lake, x, z);
				if (in > kShownFrom - 0.05f) {
					top = std::max(top, lake.level);
					share = std::min(share, 1.0f - smoothstep(0.42f, 0.62f, in));
				}
			}
			return share;
		};
		std::vector<std::int32_t> last;
		float before = -kNever;
		// Height of its water at a place `o` metres off its middle, over what stands out of the bed,
		// thinner toward the bank; `edge`: it ends there, on the ground, not in the air.
		const auto height_at = [&](const Course::Point &p, double x, double z, double o, bool edge, float top) {
			float y = p.level - 0.04f;
			if (fine && ground) {
				const float g = ground(x, z);
				const float q = float(std::fabs(o)) / p.half;
				y = edge ? std::min(y, g + 0.02f) : std::max(y, std::min(g + 0.16f * std::max(1.0f - q * q, 0.0f), p.level + 0.8f));
			}
			return top > -kNever ? std::max(y, top + 0.03f) : y;
		};
		// Where it goes on from rivers that come another way, the bend's outer corner: beyond their ends
		// and behind its own beginning. Round, as the bed is.
		const auto corner_at = [&](const Course::Point &p, double dir_x, double dir_z, float steep) {
			std::vector<std::pair<double, double>> coming; // the ways they come
			for (const std::uint32_t other : rivers) {
				const River &from = m_rivers[other];
				if (other == r || from.nodes < 2 || from.to < 0.5f * p.half) {
					continue;
				}
				const Course &its = course(other);
				if (its.main < 2 || std::hypot(its.points[its.main - 1].x - p.x, its.points[its.main - 1].z - p.z) > 1.0) {
					continue;
				}
				const Course::Point &a = its.points[its.main - 2], &b = its.points[its.main - 1];
				const double length = std::max(std::hypot(b.x - a.x, b.z - a.z), 0.01);
				coming.push_back({ (b.x - a.x) / length, (b.z - a.z) / length });
			}
			if (coming.empty()) {
				return; // from a lake
			}
			constexpr int kSpokes = 48, kRings = 3;
			const double wide = double(p.half) + 2.0;
			const double first = std::atan2(dir_z, dir_x) + 1.5707963267948966; // along its first row, then round behind it
			const auto open = [&](double angle) {
				const double x = std::cos(angle), z = std::sin(angle);
				return std::all_of(coming.begin(), coming.end(), [x, z](const std::pair<double, double> &c) { return x * c.first + z * c.second > -0.08; });
			};
			std::vector<std::int32_t> spoke;
			for (int s = 0; s <= kSpokes; ++s) {
				const double angle = first + 3.141592653589793 * s / kSpokes;
				if (!open(angle)) {
					spoke.clear();
					continue;
				}
				std::vector<std::int32_t> next;
				for (int k = 0; k <= kRings; ++k) {
					const double o = wide * k / kRings;
					const double x = p.x + std::cos(angle) * o, z = p.z + std::sin(angle) * o;
					float top = -kNever;
					const float share = share_at(x, z, p.level, top);
					next.push_back(add(x, height_at(p, x, z, o, k == kRings, top), z, { p.along, float(s * 2 < kSpokes ? o : -o), river_speed(steep), float(o) - p.half },
							{ 0.0f, river.arctic ? 1.0f : 0.0f, share, steep }, { float(dir_x), float(dir_z), 8.0f, 0.0f }));
				}
				for (int k = 0; k < kRings && !spoke.empty(); ++k) {
					out.indices.insert(out.indices.end(), { spoke[k], spoke[k + 1], next[k + 1], spoke[k], next[k + 1], next[k] });
				}
				spoke = std::move(next);
			}
		};
		// One row of points across it.
		const auto row_at = [&](const Course::Point &p, double dir_x, double dir_z, float steep, float end_share) {
			std::vector<std::int32_t> row;
			// A little on into the bank, where the ground comes out of it; the shader cuts it off
			// where the bank is (inland_water.gdshader), so it never shows as puddles beside it.
			const double wide = double(p.half) + 2.0;
			for (int k = 0; k <= across; ++k) {
				const double o = (2.0 * k / across - 1.0) * wide;
				const double x = p.x - dir_z * o;
				const double z = p.z + dir_x * o;
				float top = -kNever;
				const float share = share_at(x, z, p.level, top) * end_share;
				const float y = height_at(p, x, z, o, k == 0 || k == across, top);
				row.push_back(add(x, y, z, { p.along, float(o), river_speed(steep), float(std::fabs(o)) - p.half }, { 0.0f, river.arctic ? 1.0f : 0.0f, share, steep }, { float(dir_x), float(dir_z), cell > 0.0f ? cell : 8.0f, 0.0f }));
			}
			return row;
		};
		// (As many pieces across all along the river, so that no corner lies on another's edge.)
		const int pieces = cell > 0.0f ? std::max(int(std::ceil(2.0f * (std::max(river.from, river.to) + 2.0f) / float(across) / cell)), 1) : 1;
		const auto strip = [&](const std::vector<std::int32_t> &from, const std::vector<std::int32_t> &to) {
			if (cell > 0.0f) {
				const auto place = [&](std::int32_t i) { return &out.positions[std::size_t(i) * 3]; };
				const float *a = place(from[std::size_t(across / 2)]), *b = place(to[std::size_t(across / 2)]);
				const int rows = std::clamp(int(std::ceil(std::hypot(b[0] - a[0], b[2] - a[2]) / cell)), 1, 64), wide = across * pieces;
				const std::int32_t first = std::int32_t(out.positions.size() / 3);
				for (int j = 0; j <= rows; ++j) {
					for (int i = 0; i <= wide; ++i) {
						const int k = std::min(i / pieces, across - 1);
						const float s = float(i - k * pieces) / float(pieces), t = float(j) / float(rows);
						const std::size_t corners[4] = { std::size_t(from[k]), std::size_t(from[k + 1]), std::size_t(to[k]), std::size_t(to[k + 1]) };
						const float shares[4] = { (1.0f - s) * (1.0f - t), s * (1.0f - t), (1.0f - s) * t, s * t };
						const auto mix_in = [&](std::vector<float> &values, std::size_t each) {
							for (std::size_t n = 0; n < each; ++n) {
								float sum = 0.0f;
								for (int c = 0; c < 4; ++c) {
									sum += shares[c] * values[corners[c] * each + n];
								}
								values.push_back(sum);
							}
						};
						mix_in(out.positions, 3);
						mix_in(out.flow, 4);
						mix_in(out.kind, 4);
						mix_in(out.way, 4);
					}
				}
				for (int j = 0; j < rows; ++j) {
					for (int i = 0; i < wide; ++i) {
						const std::int32_t at = first + j * (wide + 1) + i, next = at + wide + 1;
						out.indices.insert(out.indices.end(), { at, next + 1, at + 1, at, next, next + 1 });
					}
				}
				return;
			}
			for (int k = 0; k < across; ++k) {
				out.indices.insert(out.indices.end(), { from[k], to[k + 1], from[k + 1], from[k], to[k], to[k + 1] });
			}
		};
		Course::Point previous{};
		double previous_x = 0.0, previous_z = 0.0;
		float previous_steep = 0.0f;
		float head = 0.0f; // where the stretch it is on begins, metres along
		for (std::size_t i = 0; i < points.size(); ++i) {
			const Course::Point &p = points[i];
			if (i >= c.main && !fine) {
				break; // arms are only seen from close by
			}
			const bool begins = i == 0 || points[i - 1].last;
			const bool ends = begins || p.last;
			if (begins) {
				last.clear();
				before = -kNever;
				head = p.along;
			}
			if (!ends && p.along - before < float(step)) {
				continue; // too close together for this view
			}
			const bool here = inside(p.x, p.z);
			bool shown = p.level > 0.03f && (here || !last.empty());
			for (std::size_t k = 0; k < lakes.size() && shown; ++k) {
				const Lake &lake = m_lakes[lakes[k]];
				shown = lake.kind == Lake::kOasis || in_hollow(lake, p.x, p.z) < 0.75f || p.ground > lake.level - 1.0f;
			}
			if (!shown) {
				last.clear(); // the row before the square's edge begins the strip in the square it lies in
				continue;
			}
			before = p.along;
			// Across the river: halfway between the stretches before and after.
			const Course::Point &a = points[begins ? i : i - 1];
			const Course::Point &b = points[p.last ? i : i + 1];
			const double dx = b.x - a.x;
			const double dz = b.z - a.z;
			const double length = std::max(std::sqrt(dx * dx + dz * dz), 0.01);
			const std::size_t s = p.last ? i - 1 : i;
			const float drop = (points[s].level - points[s + 1].level) / std::max(points[s + 1].along - points[s].along, 0.2f);
			const float steep = std::min(drop, 2.0f);
			// A spring or a rivulet seeps out of the ground: there is no edge where it begins.
			const bool seeps = i >= c.main || (river.spring && head <= 0.0f);
			const float share = seeps ? smoothstep(0.0f, 14.0f, p.along - head) : 1.0f;
			// On a slope the ground changes from one of its triangles to the next: rows as close as those.
			if (fine && ground && !last.empty()) {
				const float gap = p.along - previous.along;
				const bool close = previous.half < 12.0f || (previous.level - p.level) > 0.04f * gap;
				const int parts = close ? std::clamp(int(gap / float(kGroundCell) + 0.5f), 1, 16) : 1;
				for (int part = 1; part < parts; ++part) {
					const float t = float(part) / float(parts);
					const auto mixed = [t](auto from, auto to) { return from + (to - from) * decltype(from)(t); };
					Course::Point q = p;
					q.x = mixed(previous.x, p.x);
					q.z = mixed(previous.z, p.z);
					q.level = mixed(previous.level, p.level);
					q.half = mixed(previous.half, p.half);
					q.along = mixed(previous.along, p.along);
					double qx = mixed(previous_x, dx / length);
					double qz = mixed(previous_z, dz / length);
					const double size = std::max(std::sqrt(qx * qx + qz * qz), 0.01);
					std::vector<std::int32_t> row = row_at(q, qx / size, qz / size, mixed(previous_steep, steep), seeps ? smoothstep(0.0f, 14.0f, q.along - head) : 1.0f);
					strip(last, row);
					last = std::move(row);
				}
			}
			std::vector<std::int32_t> row = row_at(p, dx / length, dz / length, steep, share);
			if (!last.empty()) {
				strip(last, row);
			}
			if (i == 0 && !river.spring && here) {
				corner_at(p, dx / length, dz / length, steep);
			}
			previous = p;
			previous_x = dx / length;
			previous_z = dz / length;
			previous_steep = steep;
			last = here ? std::move(row) : std::vector<std::int32_t>(); // past the edge: one row over, then the next square's
		}
	}
	return out;
}

} // namespace unp::worldgen
