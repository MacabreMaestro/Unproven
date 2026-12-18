// As in world_surface.cpp: only + - * / and sqrt decide anything, so every player has the same rivers.

#include "core/worldgen/waters.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <queue>
#include <thread>

namespace unp::worldgen {

namespace {
constexpr float kStep = 350.0f;        // metres between the levels kept of a river
constexpr float kSinkDeep = 140.0f;    // hollows deeper than this keep their water: a lake without a way out
constexpr float kLeastBasin = 45.0f;   // km2 that make a river ...
constexpr float kLeastPixels = 14.0f;  // ... but at least this many pixels of the map
constexpr float kNever = 1e6f;
constexpr int kAround[8][2] = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } };

template <typename Fn>
void in_parallel(std::size_t count, const Fn &fn) {
	const unsigned threads = std::clamp(std::thread::hardware_concurrency(), 1u, 16u);
	std::atomic<std::size_t> next{ 0 };
	const auto work = [&]() {
		for (std::size_t from = next.fetch_add(64); from < count; from = next.fetch_add(64)) {
			for (std::size_t i = from; i < std::min(count, from + 64); ++i) {
				fn(i);
			}
		}
	};
	std::vector<std::thread> workers;
	for (unsigned i = 1; i < threads && count > 64; ++i) {
		workers.emplace_back(work);
	}
	work();
	for (std::thread &t : workers) {
		t.join();
	}
}

// Roughly the cube root, from + - * / only.
float cube_root(float a) {
	float r = std::sqrt(std::sqrt(a)) + 0.1f;
	for (int i = 0; i < 12; ++i) {
		r = (2.0f * r + a / (r * r)) / 3.0f;
	}
	return r;
}

float bed_depth(float half) { return std::min(0.45f + 0.11f * half, 14.0f); }
} // namespace

void Waters::bend(double x, double z, double &qx, double &qz) const {
	const double u = x / m_size;
	const double v = z / m_size;
	qx = x;
	qz = z;
	for (std::size_t i = 0; i < m_bends.size(); ++i) {
		const auto salt = std::uint32_t(2 * i);
		qx += double(m_bend_reach[i]) * double(net_shift(m_seed + 10u + salt, u, v, m_bends[i]));
		qz += double(m_bend_reach[i]) * double(net_shift(m_seed + 11u + salt, u, v, m_bends[i]));
	}
}

void Waters::unbend(double qx, double qz, double &x, double &z) const {
	x = qx;
	z = qz;
	const double edge = 0.4999 * m_size;
	for (int i = 0; i < 10; ++i) { // bends are gentle: this closes in fast
		double bx = 0.0, bz = 0.0;
		bend(x, z, bx, bz);
		const double dx = qx - bx;
		const double dz = qz - bz;
		x = std::clamp(x + dx, -edge, edge);
		z = std::clamp(z + dz, -edge, edge);
		if (dx * dx + dz * dz < 1e-4) {
			break;
		}
	}
}

Waters::Waters(const WorldMap &map, const std::vector<Volcano> &volcanoes, const Ground &ground) :
		m_resolution(map.resolution()), m_size(map.side()), m_pixel(map.side() / map.resolution()) {
	Rng rng(map.settings().seed ^ 0xD1B54A32D192ED03ull);
	m_seed = rng.next_u32();
	m_side_noise = net_cells(m_size / 190.0);
	for (double wave = std::max(1.5 * m_pixel, 1100.0); wave > 110.0; wave /= 2.3) {
		m_bends.push_back(net_cells(m_size / wave));
		m_bend_reach.push_back(float(0.085 * wave));
	}

	const int res = m_resolution;
	const std::size_t count = std::size_t(res) * res;
	const float pixel_km2 = float(m_pixel * m_pixel / 1e6);
	std::vector<float> high(count);
	std::vector<std::uint8_t> blocked(count, 0);
	const int rim = std::min(res / 8, int(2.0 * double(kValley) / m_pixel) + 3); // nothing crosses the edge of the map
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			high[i] = map.elevation()[i] * WorldMap::kMaxLandMeters;
			blocked[i] = map.desert()[i] > 0.4f || x < rim || y < rim || x >= res - rim || y >= res - rim;
		}
	}
	const auto centre = [&](int p) { return (double(p) + 0.5) * m_pixel - 0.5 * m_size; };
	for (const Volcano &v : volcanoes) {
		const double far = 0.9 * double(v.radius) + m_pixel;
		const int reach = int(far / m_pixel) + 1;
		const int cx = int((v.x / m_size + 0.5) * res);
		const int cz = int((v.z / m_size + 0.5) * res);
		for (int y = std::max(0, cz - reach); y <= std::min(res - 1, cz + reach); ++y) {
			for (int x = std::max(0, cx - reach); x <= std::min(res - 1, cx + reach); ++x) {
				const double dx = centre(x) - v.x;
				const double dz = centre(y) - v.z;
				blocked[std::size_t(y) * res + x] |= dx * dx + dz * dz < far * far ? 1 : 0;
			}
		}
	}

	// Where water goes: from the sea up, always on from the lowest place reached so far. Each
	// pixel drains to the one it was reached from, so water finds its way out of every hollow.
	std::vector<std::int32_t> down(count, -1);
	std::vector<std::int32_t> order;
	std::vector<std::int32_t> sinks;
	const auto flood = [&](std::vector<float> &level) {
		using Entry = std::pair<float, std::int32_t>;
		std::priority_queue<Entry, std::vector<Entry>, std::greater<Entry>> open;
		std::vector<std::uint8_t> seen(count, 0);
		std::fill(down.begin(), down.end(), -1);
		order.clear();
		level.assign(count, 0.0f);
		for (std::size_t i = 0; i < count; ++i) {
			if (high[i] <= 0.0f) {
				seen[i] = 1;
			}
		}
		for (const std::int32_t s : sinks) {
			seen[s] = 1;
			level[s] = high[s];
			open.push({ high[s], s });
		}
		const auto spread = [&](std::int32_t from, float at) {
			const int x = from % res;
			const int y = from / res;
			for (const auto &step : kAround) {
				const int nx = x + step[0];
				const int ny = y + step[1];
				if (nx < 0 || ny < 0 || nx >= res || ny >= res) {
					continue;
				}
				const std::int32_t n = ny * res + nx;
				if (!seen[n]) {
					seen[n] = 1;
					down[n] = from;
					level[n] = std::max(at, high[n]);
					open.push({ level[n], n });
				}
			}
		};
		for (std::size_t i = 0; i < count; ++i) {
			if (high[i] <= 0.0f) {
				spread(std::int32_t(i), 0.0f);
			}
		}
		while (!open.empty()) {
			const Entry e = open.top();
			open.pop();
			order.push_back(e.second);
			spread(e.second, e.first);
		}
	};
	std::vector<float> filled;
	flood(filled);
	{
		// The lowest pixel of each deep hollow.
		std::vector<std::uint8_t> done(count, 0);
		std::vector<std::int32_t> hollow;
		for (const std::int32_t start : order) {
			if (done[start] || filled[start] - high[start] < kSinkDeep || blocked[start]) {
				continue;
			}
			hollow.assign(1, start);
			done[start] = 1;
			std::int32_t lowest = start;
			for (std::size_t k = 0; k < hollow.size(); ++k) {
				const std::int32_t i = hollow[k];
				lowest = high[i] < high[lowest] ? i : lowest;
				for (const auto &step : kAround) {
					const int nx = i % res + step[0];
					const int ny = i / res + step[1];
					if (nx < 0 || ny < 0 || nx >= res || ny >= res) {
						continue;
					}
					const std::int32_t n = ny * res + nx;
					if (!done[n] && high[n] > 0.0f && filled[n] - high[n] > 1.0f) {
						done[n] = 1;
						hollow.push_back(n);
					}
				}
			}
			if (!blocked[lowest]) {
				sinks.push_back(lowest);
			}
		}
		if (!sinks.empty()) {
			flood(filled);
		}
	}
	std::vector<float> basin(count, 0.0f); // km2 that drain through each pixel
	for (std::size_t k = order.size(); k-- > 0;) {
		const std::int32_t i = order[k];
		basin[i] += pixel_km2 * std::max(0.0f, 1.0f - 2.0f * map.desert()[i]) * (1.0f - 0.5f * map.arctic()[i]);
		if (down[i] >= 0) {
			basin[down[i]] += basin[i];
		}
	}

	// Lakes. Tried smaller and smaller until the land around is level enough.
	const auto add_lake = [&](double x, double z, float radius, float least, float uneven, Lake::Kind kind) {
		for (; radius >= least; radius *= 0.6f) {
			Lake lake{ x, z, radius, 0.0f, 0.0f, kind };
			bool apart = true;
			for (const Lake &o : m_lakes) {
				const double dx = o.x - x;
				const double dz = o.z - z;
				const double least_away = 1.5 * double(o.radius + radius) + 2.0 * double(kind == Lake::kOasis ? 60.0f : kValley);
				apart = apart && dx * dx + dz * dz > least_away * least_away;
			}
			if (!apart) {
				continue;
			}
			constexpr int kRim = 24;
			float around[kRim];
			bool fits = true;
			float arctic = 0.0f;
			for (int i = 0; i < kRim && fits; ++i) {
				// The corners of a 24-sided figure, without sin(): points of a square, pulled in.
				const float side = float(i % 6) / 3.0f - 1.0f;
				const float px = i < 6 ? side : i < 12 ? 1.0f : i < 18 ? -side : -1.0f;
				const float pz = i < 6 ? -1.0f : i < 12 ? side : i < 18 ? 1.0f : -side;
				const float length = std::sqrt(px * px + pz * pz);
				const SurfacePoint p = ground(x + double(px / length * radius), z + double(pz / length * radius));
				around[i] = p.height;
				arctic += p.arctic / float(kRim);
				fits = p.height > 4.0f && p.ice < 0.1f && (kind == Lake::kOasis ? p.desert > 0.6f : p.desert < 0.45f);
			}
			if (!fits) {
				continue;
			}
			std::sort(around, around + kRim);
			if (around[kRim - 3] - around[2] > uneven + (kind == Lake::kOasis ? 0.0f : 0.02f * radius)) {
				continue;
			}
			lake.level = around[4] - (kind == Lake::kOasis ? 0.7f : 1.5f);
			lake.depth = kind == Lake::kOasis ? 0.9f : std::min(6.0f + 0.016f * radius, 160.0f);
			if (kind == Lake::kClear && arctic > 0.5f) {
				lake.kind = Lake::kFrozen;
			}
			m_lakes.push_back(lake);
			return true;
		}
		return false;
	};
	const auto chance = [this](std::int32_t i, std::int32_t salt) { return hash01(m_seed, i, salt); };
	const float least_basin = std::max(kLeastBasin, kLeastPixels * pixel_km2);
	const auto lake_size = [&](std::int32_t i) {
		// Larger where more water comes together, and never too large for the land it lies in.
		const float by_water = 420.0f * std::sqrt(cube_root(basin[i] / 45.0f)) * cube_root(basin[i] / 45.0f) * (0.7f + 1.5f * chance(i, 1));
		const float coast = map.shape()[i] * WorldMap::kShapeRange * float(m_size);
		return std::min({ by_water, 0.3f * coast, 70000.0f });
	};
	const auto node = [&](std::int32_t i, double &x, double &z) { // off the pixel's middle, so rivers don't run in rows
		x = centre(i % res) + (double(chance(i, 2)) - 0.5) * 0.6 * m_pixel;
		z = centre(i / res) + (double(chance(i, 3)) - 0.5) * 0.6 * m_pixel;
	};
	const auto lake_at = [&](std::int32_t i) {
		double qx = 0.0, qz = 0.0, x = 0.0, z = 0.0;
		node(i, qx, qz);
		unbend(qx, qz, x, z);
		return add_lake(x, z, std::max(lake_size(i), 500.0f), 450.0f, 45.0f, Lake::kClear);
	};
	for (const std::int32_t s : sinks) {
		if (basin[s] < 0.2f * least_basin || !lake_at(s)) {
			blocked[s] = 1; // nowhere for its rivers to end
		}
	}

	// Rivers: enough water, and an open way all down to the sea or a lake.
	std::vector<std::uint8_t> river(count, 0); // 1: the way down is open, 2: a river
	std::vector<std::uint8_t> feeders(count, 0);
	for (const std::int32_t i : order) {
		const std::int32_t d = down[i];
		const bool open = !blocked[i] && (d < 0 || high[d] <= 0.0f || river[d] > 0);
		river[i] = !open ? 0 : basin[i] >= least_basin && d >= 0 ? 2 : 1;
		if (river[i] == 2 && feeders[d] < 8) {
			++feeders[d];
		}
	}
	const float often = std::clamp(float(m_pixel) / 4000.0f, 0.02f, 0.25f);
	for (const std::int32_t i : order) {
		if (river[i] != 2 || high[down[i]] <= 0.0f) {
			continue;
		}
		const float wanted = feeders[i] >= 2 ? std::max(0.3f, often) : feeders[i] == 0 ? 0.14f : often;
		if (chance(i, 4) < wanted) {
			lake_at(i);
		}
	}

	// Links, and how high the ground is along them.
	for (std::size_t k = order.size(); k-- > 0;) { // from the springs down
		const std::int32_t i = order[k];
		if (river[i] != 2) {
			continue;
		}
		RiverLink link{};
		node(i, link.ax, link.az);
		node(down[i], link.bx, link.bz);
		const auto half = [](float km2) { return std::min(0.28f * std::sqrt(km2), 420.0f); };
		link.from = feeders[i] == 0 ? 1.4f : half(basin[i]);
		link.to = half(high[down[i]] > 0.0f ? std::max(basin[i], basin[down[i]]) : 1.8f * basin[i]);
		const double dx = link.bx - link.ax;
		const double dz = link.bz - link.az;
		link.steps = std::uint16_t(std::clamp(int(std::sqrt(dx * dx + dz * dz) / double(kStep) + 0.5), 1, 200));
		link.first = std::uint32_t(m_levels.size());
		link.arctic = map.arctic()[i] > 0.5f;
		m_levels.resize(m_levels.size() + link.steps + 1);
		m_links.push_back(link);
	}
	std::vector<float> dry(m_levels.size());
	std::vector<std::int32_t> lake_of(m_levels.size(), -1);
	const auto lakes = std::int32_t(m_lakes.size());
	// Lakes by coarse squares, to find them quickly.
	constexpr int kSquares = 128;
	std::vector<std::vector<std::int32_t>> squares(kSquares * kSquares);
	const auto square = [&](double m) { return std::clamp(int((m / m_size + 0.5) * kSquares), 0, kSquares - 1); };
	for (std::int32_t l = 0; l < lakes; ++l) {
		const double reach = 1.5 * double(m_lakes[l].radius);
		for (int y = square(m_lakes[l].z - reach); y <= square(m_lakes[l].z + reach); ++y) {
			for (int x = square(m_lakes[l].x - reach); x <= square(m_lakes[l].x + reach); ++x) {
				squares[std::size_t(y) * kSquares + x].push_back(l);
			}
		}
	}
	in_parallel(m_links.size(), [&](std::size_t n) {
		const RiverLink &link = m_links[n];
		for (int s = 0; s <= link.steps; ++s) {
			const double t = double(s) / link.steps;
			double x = 0.0, z = 0.0;
			unbend(link.ax + (link.bx - link.ax) * t, link.az + (link.bz - link.az) * t, x, z);
			dry[link.first + s] = ground(x, z).height;
			for (const std::int32_t l : squares[std::size_t(square(z)) * kSquares + square(x)]) {
				if (outside(m_lakes[l], x, z) < 0.0f) {
					lake_of[link.first + s] = l;
				}
			}
		}
	});

	// Levels: never up on the way down, a little under the ground, and level across lakes.
	std::vector<float> arriving(count, kNever);
	for (int round = 0; round < 60; ++round) {
		bool changed = false;
		std::fill(arriving.begin(), arriving.end(), kNever);
		std::size_t n = 0;
		for (std::size_t k = order.size(); k-- > 0;) {
			const std::int32_t i = order[k];
			if (river[i] != 2) {
				continue;
			}
			const RiverLink &link = m_links[n++];
			float w = arriving[i];
			for (int s = 0; s <= link.steps; ++s) {
				const std::size_t at = link.first + s;
				const float half = link.from + (link.to - link.from) * float(s) / float(link.steps);
				w = std::min(w, std::max(0.0f, dry[at] - std::min(0.9f + 0.03f * half, 4.0f)));
				if (lake_of[at] >= 0) {
					float &level = m_lakes[lake_of[at]].level;
					if (w < level - 0.01f) {
						level = w;
						changed = true;
					}
					w = std::min(w, level);
				}
				m_levels[at] = w;
			}
			arriving[down[i]] = std::min(arriving[down[i]], w);
		}
		if (!changed) {
			break;
		}
	}

	// Oases: now and then a puddle between the dunes, where the ground is level.
	const double desert_km2 = [&]() {
		double sum = 0.0;
		for (std::size_t i = 0; i < count; ++i) {
			sum += high[i] > 0.0f && map.desert()[i] > 0.7f ? double(pixel_km2) : 0.0;
		}
		return sum;
	}();
	const int oases = std::min(2500, int(desert_km2 / 700.0 + 0.5));
	const std::size_t before = m_lakes.size();
	for (int tries = 0; tries < 60 * oases && int(m_lakes.size() - before) < oases; ++tries) {
		const std::int32_t i = std::int32_t(rng.next() % count);
		const float size = rng.range(22.0f, 60.0f);
		const double ox = double(rng.uniform()) - 0.5;
		const double oz = double(rng.uniform()) - 0.5;
		const int x = i % res;
		const int y = i / res;
		if (high[i] <= 8.0f || map.desert()[i] < 0.75f || x < rim || y < rim || x >= res - rim || y >= res - rim) {
			continue;
		}
		add_lake(centre(x) + ox * m_pixel, centre(y) + oz * m_pixel, size, 18.0f, 5.0f, Lake::kOasis);
	}
	list_near();
}

// Which links and lakes each pixel of the map has to look at.
void Waters::list_near() {
	const int res = m_resolution;
	std::vector<std::pair<std::uint32_t, std::uint32_t>> entries; // pixel, link (or lake, marked)
	constexpr std::uint32_t kLake = 1u << 31;
	double shift = 0.0;
	for (const float reach : m_bend_reach) {
		shift += double(reach);
	}
	const auto pixel = [&](double m) { return std::clamp(int(std::floor((m / m_size + 0.5) * res)), 0, res - 1); };
	const double radius = 0.7072 * m_pixel;
	for (std::size_t n = 0; n < m_links.size(); ++n) {
		const RiverLink &l = m_links[n];
		const double reach = double(kValley) + double(std::max(l.from, l.to)) + shift;
		const double dx = l.bx - l.ax;
		const double dz = l.bz - l.az;
		const double length2 = std::max(dx * dx + dz * dz, 1.0);
		for (int y = pixel(std::min(l.az, l.bz) - reach); y <= pixel(std::max(l.az, l.bz) + reach); ++y) {
			for (int x = pixel(std::min(l.ax, l.bx) - reach); x <= pixel(std::max(l.ax, l.bx) + reach); ++x) {
				const double px = (x + 0.5) * m_pixel - 0.5 * m_size - l.ax;
				const double pz = (y + 0.5) * m_pixel - 0.5 * m_size - l.az;
				const double t = std::clamp((px * dx + pz * dz) / length2, 0.0, 1.0);
				const double ex = px - t * dx;
				const double ez = pz - t * dz;
				if (ex * ex + ez * ez <= (reach + radius) * (reach + radius)) {
					entries.push_back({ std::uint32_t(y) * res + x, std::uint32_t(n) });
				}
			}
		}
	}
	for (std::size_t n = 0; n < m_lakes.size(); ++n) {
		const Lake &l = m_lakes[n];
		const double reach = 1.5 * double(l.radius) + (l.kind == Lake::kOasis ? 250.0 : double(kValley));
		for (int y = pixel(l.z - reach); y <= pixel(l.z + reach); ++y) {
			for (int x = pixel(l.x - reach); x <= pixel(l.x + reach); ++x) {
				entries.push_back({ std::uint32_t(y) * res + x, std::uint32_t(n) | kLake });
			}
		}
	}
	std::sort(entries.begin(), entries.end());
	m_span_of.assign(std::size_t(res) * res, 0);
	m_spans.assign(1, {});
	m_near.reserve(entries.size());
	for (const auto &[at, what] : entries) {
		if (m_span_of[at] == 0) {
			m_span_of[at] = std::uint32_t(m_spans.size());
			m_spans.push_back({ std::uint32_t(m_near.size()), 0, 0 });
		}
		Span &span = m_spans[m_span_of[at]];
		what & kLake ? ++span.lakes : ++span.links;
		m_near.push_back(what & ~kLake);
	}
}

const Waters::Span *Waters::span_at(double x, double z) const {
	const int px = std::clamp(int((x / m_size + 0.5) * m_resolution), 0, m_resolution - 1);
	const int pz = std::clamp(int((z / m_size + 0.5) * m_resolution), 0, m_resolution - 1);
	const std::uint32_t at = m_span_of[std::size_t(pz) * m_resolution + px];
	return at == 0 ? nullptr : &m_spans[at];
}

Waters::Nearest Waters::nearest(const RiverLink &l, double qx, double qz) const {
	const double dx = l.bx - l.ax;
	const double dz = l.bz - l.az;
	const double t = std::clamp(((qx - l.ax) * dx + (qz - l.az) * dz) / std::max(dx * dx + dz * dz, 1.0), 0.0, 1.0);
	const double ex = qx - l.ax - t * dx;
	const double ez = qz - l.az - t * dz;
	const float half = l.from + (l.to - l.from) * float(t);
	return { float(t), float(std::sqrt(ex * ex + ez * ez)) - half, half };
}

float Waters::outside(const Lake &lake, double x, double z) const {
	const double dx = x - lake.x;
	const double dz = z - lake.z;
	const float from = float(std::sqrt(dx * dx + dz * dz));
	if (from > 1.5f * lake.radius + 200.0f || from < 0.5f * lake.radius) {
		return from - lake.radius;   // far from the shore either way: near enough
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

float Waters::level(const RiverLink &link, float t, float *drop) const {
	const float along = std::clamp(t, 0.0f, 1.0f) * float(link.steps);
	const int step = std::min(int(along), int(link.steps) - 1);
	const float a = m_levels[link.first + step];
	const float b = m_levels[link.first + step + 1];
	const double dx = link.bx - link.ax;
	const double dz = link.bz - link.az;
	const float length = float(std::sqrt(dx * dx + dz * dz)) / float(link.steps);
	const float fall = a - b;
	float f = along - float(step);
	float steep = fall / length;
	// Most steep stretches come down in one waterfall, the rest in rapids. The fall is at the top:
	// below it the river runs in a gorge (anywhere lower, it would run on a dam above the fall).
	if (fall > 3.0f && steep > 0.02f && hash01(m_seed + 5u, std::int32_t(link.first + step), 0) < 0.65f) {
		const float wide = std::min((0.45f * std::min(fall, 50.0f) + 2.0f * std::max(fall - 50.0f, 0.0f)) / length, 1.0f);
		const float in = f / wide;
		steep = in > 0.0f && in < 1.0f ? fall / (wide * length) : 0.0f;
		f = std::clamp(in, 0.0f, 1.0f);
	}
	if (drop) {
		*drop = steep;
	}
	return a - fall * f;
}

void Waters::carve(double x, double z, float uneven, SurfacePoint &p) const {
	const Span *span = span_at(x, z);
	if (span == nullptr) {
		return;
	}
	// Every river and lake says how high the ground may be here at most (its bed, its valley) and
	// at least (its banks). Most and least are each continuous, so the ground is too.
	float most = kNever;
	float least = -kNever;
	float wet = 0.0f;
	float held = 0.0f, held_by = 0.0f, hold = 0.0f;
	float on_lake = 0.0f; // rivers end at the shore of a lake
	const std::uint32_t *near = &m_near[span->first];
	const float sides = span->links + span->lakes > 0 ? net_noise(m_seed + 3u, x / m_size, z / m_size, m_side_noise) : 0.0f;
	const auto valley = [&](float off, float bank, float slope, float reach) {
		const float far = smoothstep(0.5f * reach, reach, off);
		return bank * smoothstep(0.0f, 3.0f, off) + slope * (1.0f + 0.5f * sides) * std::max(off - 2.0f, 0.0f) +
				uneven * smoothstep(3.0f, 45.0f, off) + 4000.0f * far * far;
	};
	float lake_most = kNever;
	float lake_least = -kNever;
	bool ice = false;
	for (int i = 0; i < span->lakes; ++i) {
		const Lake &lake = m_lakes[near[span->links + i]];
		const float off = outside(lake, x, z);
		const bool oasis = lake.kind == Lake::kOasis;
		const float reach = oasis ? 200.0f : kValley;
		if (off >= reach) {
			continue;
		}
		if (off <= 0.0f) {
			const float in = -off * (oasis ? 0.08f : 0.1f) / lake.depth;
			const float bed = lake.kind == Lake::kFrozen ? lake.level : lake.level - lake.depth * in / (1.0f + in);
			lake_most = std::min(lake_most, bed);
			lake_least = std::max(lake_least, bed);
			ice = lake.kind == Lake::kFrozen;
			p.water = lake.level;
		} else {
			lake_most = std::min(lake_most, lake.level + valley(off, oasis ? 0.4f : 0.9f, oasis ? 0.1f : 0.16f, reach));
			lake_least = std::max(lake_least, lake.level + 0.5f * smoothstep(0.0f, 4.0f, off) - 0.12f * std::max(off - 12.0f, 0.0f));
		}
		on_lake = std::max(on_lake, smoothstep(0.0f, 25.0f, -off));
		wet = std::max(wet, 1.0f - smoothstep(0.0f, oasis ? 5.0f : 14.0f, off));
		if (oasis) {
			// Green all round the puddle.
			p.oasis = std::max(p.oasis, 1.0f - smoothstep(25.0f, 110.0f, off + 14.0f * sides));
		}
	}
	if (span->links > 0 && on_lake < 1.0f) {
		double qx = 0.0, qz = 0.0;
		bend(x, z, qx, qz);
		for (int i = 0; i < span->links; ++i) {
			const RiverLink &link = m_links[near[i]];
			const Nearest at = nearest(link, qx, qz);
			if (at.off >= kValley) {
				continue;
			}
			const float step = level(link, at.t);
			const float shut = 2000.0f * on_lake;
			// Past its ends the next links take over: it digs no valley there, which would cut the
			// ground from under the water above a fall.
			const double ldx = link.bx - link.ax;
			const double ldz = link.bz - link.az;
			const double length = std::max(std::sqrt(ldx * ldx + ldz * ldz), 1.0);
			const double along_it = ((qx - link.ax) * ldx + (qz - link.az) * ldz) / length;
			const float past = 1.2f * float(std::max({ -along_it - double(at.half), along_it - length - double(at.half), 0.0 }));
			float own_most = kNever;
			float own_least = -kNever;
			// Where the river has come down to the sea there are no banks to keep up.
			const float banks = 1500.0f * (1.0f - smoothstep(0.05f, 0.6f, step)) + shut;
			if (at.off <= 0.0f) {
				const float q = 1.0f + at.off / at.half; // 0 in the middle, 1 at the bank
				const float bed = step - bed_depth(at.half) * (1.0f - q * q);
				own_most = bed + shut;
				own_least = bed - banks;
				if (on_lake <= 0.0f && step > 0.05f) {
					p.water = std::max(p.water, step);
				}
				wet = std::max(wet, (1.0f - on_lake) * smoothstep(0.1f, 2.5f, step));   // sand by the sea
			} else {
				// Falls are steps in the bed, not across the whole valley.
				const float along = std::clamp(at.t, 0.0f, 1.0f) * float(link.steps);
				const int k = std::min(int(along), int(link.steps) - 1);
				const float even = m_levels[link.first + k] + (m_levels[link.first + k + 1] - m_levels[link.first + k]) * (along - float(k));
				const float base = step + (even - step) * smoothstep(0.0f, 45.0f, at.off);
				own_most = base + valley(at.off, 0.8f, 0.2f + 0.14f * p.rugged, kValley) + shut + past;
				own_least = std::max(own_least, base + 0.5f * smoothstep(0.0f, 3.0f, at.off) - 0.22f * std::max(at.off - 8.0f, 0.0f) - banks);
				wet = std::max(wet, (1.0f - smoothstep(0.0f, 3.0f + 0.1f * at.half, at.off)) * (1.0f - on_lake) * smoothstep(0.1f, 2.5f, step));
			}
			most = std::min(most, own_most);
			least = std::max(least, own_least);
			const float holds = (1.0f - smoothstep(0.0f, 14.0f, at.off)) * (1.0f - on_lake);
			if (holds > 0.0f) {
				held += holds * holds * std::min(std::max(p.height, own_least), own_most);
				held_by += holds * holds;
				hold = std::max(hold, holds);
			}
		}
	}
	most = std::min(most, lake_most);
	least = std::max(least, lake_least);
	const float was = p.height;
	p.height = std::min(std::max(p.height, least), most);
	if (held_by > 0.0f) {
		// A river keeps its bed and banks even where a lower river close by digs its valley.
		const float lost = held / held_by - p.height;
		p.height += lost * hold * smoothstep(1.0f, 4.0f, lost);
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
	for (int i = 0; i < span->lakes; ++i) {
		const Lake &lake = m_lakes[near[span->links + i]];
		if (outside(lake, x, z) < 0.0f) {
			out = { double(lake.level), 0.0f, 0.0f, false };
			return lake.kind != Lake::kFrozen;
		}
	}
	if (span->links == 0) {
		return false;
	}
	double qx = 0.0, qz = 0.0;
	bend(x, z, qx, qz);
	bool found = false;
	for (int i = 0; i < span->links; ++i) {
		const RiverLink &link = m_links[near[i]];
		const Nearest at = nearest(link, qx, qz);
		if (at.off >= 1.0f) {
			continue;
		}
		float drop = 0.0f;
		const float height = level(link, at.t, &drop);
		if (height <= 0.05f || (found && double(height) <= out.level)) {
			continue;
		}
		const double dx = link.bx - link.ax;
		const double dz = link.bz - link.az;
		const double length = std::max(std::sqrt(dx * dx + dz * dz), 1.0);
		const double speed = double(river_speed(drop) * (0.35f + 0.65f * smoothstep(0.0f, -0.5f * at.half, at.off)));
		out = { double(height), float(dx / length * speed), float(dz / length * speed), link.arctic };
		found = true;
	}
	return found;
}

float river_speed(float drop) {
	return std::min(0.5f + 9.0f * std::sqrt(std::max(drop, 0.0f)), 6.0f);
}

WaterMesh Waters::mesh(double x0, double z0, double side, double step, float narrowest) const {
	WaterMesh out;
	// Which links and lakes may reach in. The square may lie across the map's edge: places are
	// taken as they are, so the caller asks on the map (no water lies near its edge).
	std::vector<std::uint32_t> links, lakes;
	const auto pixel = [&](double m) { return std::clamp(int(std::floor((m / m_size + 0.5) * m_resolution)), 0, m_resolution - 1); };
	for (int y = pixel(z0); y <= pixel(z0 + side); ++y) {
		for (int x = pixel(x0); x <= pixel(x0 + side); ++x) {
			const Span &span = m_spans[m_span_of[std::size_t(y) * m_resolution + x]];
			links.insert(links.end(), m_near.begin() + span.first, m_near.begin() + span.first + span.links);
			lakes.insert(lakes.end(), m_near.begin() + span.first + span.links, m_near.begin() + span.first + span.links + span.lakes);
		}
	}
	for (auto *list : { &links, &lakes }) {
		std::sort(list->begin(), list->end());
		list->erase(std::unique(list->begin(), list->end()), list->end());
	}
	const auto add = [&out, x0, z0](double x, float y, double z, const float (&flow)[4], const float (&kind)[4]) {
		const std::int32_t index = std::int32_t(out.positions.size() / 3);
		out.lowest = index == 0 ? y : std::min(out.lowest, y);
		out.highest = index == 0 ? y : std::max(out.highest, y);
		out.positions.insert(out.positions.end(), { float(x - x0), y, float(z - z0) });
		out.flow.insert(out.flow.end(), flow, flow + 4);
		out.kind.insert(out.kind.end(), kind, kind + 4);
		return index;
	};
	const auto inside = [&](double x, double z) { return x >= x0 && z >= z0 && x < x0 + side && z < z0 + side; };

	for (const std::uint32_t l : lakes) {
		const Lake &lake = m_lakes[l];
		if (lake.kind == Lake::kFrozen || (lake.radius < 3.0f * narrowest)) {
			continue;
		}
		const double reach = 1.45 * double(lake.radius) + 10.0;
		const int cells = lake.kind == Lake::kOasis ? 256 : 32;
		const double cell = side / cells;
		const auto index = [&](double m, double from) { return std::clamp(int(std::floor((m - from) / cell)), 0, cells); };
		const int i0 = index(lake.x - reach, x0);
		const int i1 = index(lake.x + reach, x0) + 1;
		const int j0 = index(lake.z - reach, z0);
		const int j1 = index(lake.z + reach, z0) + 1;
		if (lake.x + reach < x0 || lake.z + reach < z0 || i0 >= cells || j0 >= cells) {
			continue;
		}
		const int wide = std::min(i1, cells) - i0 + 1;
		const int deep = std::min(j1, cells) - j0 + 1;
		std::vector<float> off(std::size_t(wide) * deep);
		std::vector<std::int32_t> made(off.size(), -1);
		for (int j = 0; j < deep; ++j) {
			for (int i = 0; i < wide; ++i) {
				off[std::size_t(j) * wide + i] = outside(lake, x0 + (i0 + i) * cell, z0 + (j0 + j) * cell);
			}
		}
		const float margin = 3.0f;
		const auto corner = [&](int i, int j) {
			std::int32_t &m = made[std::size_t(j) * wide + i];
			if (m < 0) {
				const double x = x0 + (i0 + i) * cell;
				const double z = z0 + (j0 + j) * cell;
				m = add(x, lake.level, z, { float(x - lake.x), float(z - lake.z), 0.0f, off[std::size_t(j) * wide + i] },
						{ 1.0f, 0.0f, lake.kind == Lake::kOasis ? 1.0f : 0.0f, 0.0f });
			}
			return m;
		};
		for (int j = 0; j + 1 < deep; ++j) {
			for (int i = 0; i + 1 < wide; ++i) {
				const std::size_t at = std::size_t(j) * wide + i;
				if (std::min({ off[at], off[at + 1], off[at + wide], off[at + wide + 1] }) > margin) {
					continue;
				}
				const std::int32_t a = corner(i, j), b = corner(i + 1, j), c = corner(i, j + 1), d = corner(i + 1, j + 1);
				out.indices.insert(out.indices.end(), { a, b, d, a, d, c });
			}
		}
	}

	for (const std::uint32_t l : links) {
		const RiverLink &link = m_links[l];
		if (std::max(link.from, link.to) < narrowest) {
			continue;
		}
		const double dx = link.bx - link.ax;
		const double dz = link.bz - link.az;
		const double length = std::max(std::sqrt(dx * dx + dz * dz), 1.0);
		// Rows of the strip: more of them down a waterfall.
		const int count = std::clamp(int(length / step + 0.5), 1, 4000);
		std::vector<double> rows;
		for (int k = 0; k < count; ++k) {
			float most = 0.0f;
			for (int s = 0; s <= 8 && step < 20.0; ++s) {
				float drop = 0.0f;
				level(link, float((k + s / 8.0) / count), &drop);
				most = std::max(most, drop);
			}
			for (int s = 0, parts = most > 0.3f ? 8 : 1; s < parts; ++s) {
				rows.push_back((k + double(s) / parts) / count);
			}
		}
		rows.push_back(1.0);
		const int across = step < 20.0 ? 4 : 2;
		std::vector<std::int32_t> last;
		// Only the part that may be in the square (straight in the bent plane, so a little more).
		const double shift = 2.0 * step + 0.2 * std::max(1.5 * m_pixel, 1100.0);
		for (const double t : rows) {
			const double qx = link.ax + dx * t;
			const double qz = link.az + dz * t;
			if (qx < x0 - shift || qz < z0 - shift || qx > x0 + side + shift || qz > z0 + side + shift) {
				last.clear();
				continue;
			}
			float drop = 0.0f;
			const float height = level(link, float(t), &drop);
			double mx = 0.0, mz = 0.0;
			unbend(qx, qz, mx, mz);
			bool shown = height > 0.03f;
			for (const std::uint32_t k2 : lakes) {
				shown = shown && outside(m_lakes[k2], mx, mz) > -30.0f;
			}
			const bool here = inside(mx, mz);
			if (!shown || (!here && last.empty())) {
				// The row before the square's edge begins the strip in the square it lies in.
				last.clear();
				continue;
			}
			const float half = link.from + (link.to - link.from) * float(t);
			const double wide = double(half) + 1.5;
			std::vector<std::int32_t> row;
			for (int a = 0; a <= across; ++a) {
				const double s = (2.0 * a / across - 1.0) * wide;
				double x = 0.0, z = 0.0;
				unbend(qx - dz / length * s, qz + dx / length * s, x, z);
				row.push_back(add(x, height - 0.04f, z, { float(t * length), float(s), river_speed(drop), float(std::fabs(s)) - half },
						{ 0.0f, link.arctic ? 1.0f : 0.0f, 0.0f, std::min(drop, 2.0f) }));
			}
			if (!last.empty()) {
				for (int a = 0; a < across; ++a) {
					out.indices.insert(out.indices.end(), { last[a], row[a + 1], last[a + 1], last[a], row[a], row[a + 1] });
				}
			}
			last = here ? std::move(row) : std::vector<std::int32_t>(); // past the edge: one row over, then the next square's
		}
	}
	return out;
}

} // namespace unp::worldgen
