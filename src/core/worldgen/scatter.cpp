#include "core/worldgen/scatter.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr int kKeepRounds = 600;

// How one sort of thing is spread. Places are picked freely, so some land close together and some
// leave gaps; then only part of them is kept: few in the open, many inside patches.
struct Spread {
	int tries;      // places tried in each cell of 32 x 32 m
	float open;     // share kept outside patches
	double patch;   // metres, how large patches are
	float rarity;   // patches are where noise is above this
};
constexpr Spread kGrass{ 1240, 0.16f, 24.0, 0.06f };
constexpr Spread kShrub{ 380, 0.12f, 30.0, 0.14f };
constexpr Spread kUndergrowth{ 420, 0.4f, 22.0, 0.0f }; // shrubs of rainforest, on top of those
constexpr Spread kSmallFern{ 1500, 0.45f, 18.0, -0.05f };
constexpr Spread kStone{ 60, 0.17f, 12.0, 0.45f };
constexpr Spread kSeagrass{ 900, 0.03f, 26.0, 0.02f };
constexpr Spread kLongGrass{ 420, 0.06f, 21.0, 0.08f };
constexpr Spread kWeed{ 150, 0.05f, 17.0, 0.2f };
constexpr float kDeepestPlant = 40.0f; // metres of water that still let enough light through
} // namespace

std::vector<BigRock> big_rocks(const WorldSurface &surface, const ScatterKey &key) {
	constexpr int kSide = ScatterCell::kSide;
	std::vector<BigRock> out;
	const std::int64_t cells = std::int64_t(surface.size()) / kSide;
	std::int64_t kx = key.x + cells / 2;
	std::int64_t kz = key.z + cells / 2;
	const bool turned = wrap_cell(kx, kz, cells);
	Rng rng((std::uint64_t(std::uint32_t(kx)) << 32 | std::uint32_t(kz)) ^ surface.scatter_seed() ^ 0xB16B0C2ull);
	const float keep = rng.uniform();
	if (keep > 0.12f) {
		return out; // without looking at the ground: most cells
	}
	ScatterItem item{};
	item.x = (0.1f + 0.8f * rng.uniform()) * float(kSide);
	item.z = (0.1f + 0.8f * rng.uniform()) * float(kSide);
	const float size = rng.uniform();
	const float shape = rng.uniform();
	item.stretch = 0.8f + 0.45f * rng.uniform();
	item.yaw = rng.uniform() * 6.2831853f;
	item.chance = rng.uniform();
	const double x = double((kx - cells / 2) * kSide) + double(item.x);
	const double z = double((kz - cells / 2) * kSide) + double(item.z);
	const SurfacePoint p = surface.sample(x, z);
	const float slope = float(std::max(std::fabs(surface.height(x + 2.0, z) - surface.height(x - 2.0, z)), std::fabs(surface.height(x, z + 2.0) - surface.height(x, z - 2.0)))) * 0.25f;
	const float density = (0.024f + 0.03f * p.arctic + 0.06f * p.rock + 0.012f * p.desert) * (1.0f - smoothstep(0.45f, 0.75f, slope)) * (1.0f - p.volcanic) * (1.0f - p.frozen) * (1.0f - p.ice) *
			(1.0f - p.cliff) * smoothstep(1.5f, 4.0f, p.height);
	if (keep >= density || p.water > p.height - 0.3f || p.built > 0.0f) {
		return out;
	}
	item.scale = kBigRock + 2.4f * size * size;
	// Sunk in, further on a slope, so no side of it hangs in the air.
	item.y = surface.height(x, z) - item.scale * (0.08f + 0.6f * slope);
	item.arctic = p.arctic;
	item.desert = p.desert;
	item.rock = p.rock;
	item.damp = p.rainforest;
	if (turned) {
		item.x = float(kSide) - item.x;
		item.z = float(kSide) - item.z;
		item.yaw += 3.14159265f;
	}
	out.push_back({ shape < 0.45f ? ScatterKind::RoundStone : shape < 0.6f ? ScatterKind::FlatStone : shape < 0.82f ? ScatterKind::TallStone : ScatterKind::PointedStone, item });
	return out;
}

ScatterCell build_scatter(const WorldSurface &surface, const ScatterKey &key) {
	constexpr int kSide = ScatterCell::kSide;
	constexpr int kCount = kSide + 1;
	ScatterCell cell;
	cell.key = key;
	if (surface.highest(double(key.x) * kSide, double(key.z) * kSide, kSide) < -kDeepestPlant) {
		return cell; // deep sea
	}
	// Past the edge of the map it is the same cell as on it, perhaps turned half way round.
	const std::int64_t cells = std::int64_t(surface.size()) / kSide; // even, see net_side()
	std::int64_t kx = key.x + cells / 2;
	std::int64_t kz = key.z + cells / 2;
	const bool turned = wrap_cell(kx, kz, cells);
	const std::int64_t x0 = (kx - cells / 2) * kSide;
	const std::int64_t z0 = (kz - cells / 2) * kSide;
	std::vector<SurfacePoint> ground(std::size_t(kCount) * kCount);
	surface.lattice(x0, z0, 1, kCount, kCount, ground.data());
	bool dry = false;   // somewhere in the cell
	bool flooded = false;
	for (const SurfacePoint &p : ground) {
		dry = dry || (p.height > 0.3f && p.water < p.height);
		flooded = flooded || p.height < -1.0f || p.water > p.height + 0.8f;
	}

	const auto seed = std::uint32_t(surface.scatter_seed());
	Rng rng((std::uint64_t(std::uint32_t(kx)) << 32 | std::uint32_t(kz)) ^ surface.scatter_seed());
	const auto noise = [&](std::uint32_t salt, float x, float z, double meters) {
		return net_noise(seed + salt, (double(x0) + double(x)) / surface.size(), (double(z0) + double(z)) / surface.size(), net_cells(surface.size() / meters));
	};
	const auto spread = [&](int which, const Spread &how, bool undergrowth = false) {
		for (int i = 0; i < how.tries; ++i) {
			ScatterItem item;
			item.x = rng.uniform() * float(kSide);
			item.z = rng.uniform() * float(kSide);
			item.yaw = rng.uniform() * 6.2831853f;
			item.scale = rng.uniform();
			item.stretch = rng.uniform();
			item.chance = rng.uniform();
			const float keep = rng.uniform();
			const float shape = rng.uniform();
			const int cx = std::min(int(item.x), kSide - 1);
			const int cz = std::min(int(item.z), kSide - 1);
			const SurfacePoint &a = ground[std::size_t(cz) * kCount + cx];
			const float b = ground[std::size_t(cz) * kCount + cx + 1].height;
			const float c = ground[std::size_t(cz + 1) * kCount + cx].height;
			const float d = ground[std::size_t(cz + 1) * kCount + cx + 1].height;
			const float tx = item.x - float(cx);
			const float tz = item.z - float(cz);
			item.y = tx >= tz ? a.height + (b - a.height) * tx + (d - b) * tz : a.height + (d - c) * tx + (c - a.height) * tz;
			item.arctic = a.arctic;
			item.desert = a.desert;
			item.rock = a.rock;
			item.damp = a.rainforest;
			item.slope_x = tx >= tz ? b - a.height : d - c;
			item.slope_z = tx >= tz ? d - b : c - a.height;
			const float slope = std::max(std::fabs(b - a.height), std::fabs(c - a.height));
			const float green = std::max(0.0f, 1.0f - a.desert - a.arctic) * (1.0f - a.rock);
			float density = 0.0f;
			switch (which) {
				case 0: // off the beach, not on steep ground, sparse in deserts and more so in the cold
					density = std::max(green, (0.006f * a.desert + 0.0125f * a.arctic) * (1.0f - a.rock)) * smoothstep(3.0f, 5.0f, item.y) * (1.0f - smoothstep(0.5f, 0.9f, slope));
					break;
				case int(ScatterKind::SmallFern):
				case 1: // shrubs: none in deserts, the most in rainforest
					density = (green * (1.0f + 1.2f * a.rainforest) + 0.055f * a.arctic * (1.0f - a.rock)) * (1.0f - smoothstep(0.3f, 0.45f, a.desert)) * smoothstep(3.0f, 4.5f, item.y) * (1.0f - smoothstep(0.3f, 0.6f, slope));
					break;
				default:
					// Not on cliff faces (they would roll off), but at their feet; not on a volcano's
					// black rock.
					density = (0.6f + 0.7f * a.arctic + 1.5f * a.rock - 0.1f * a.desert) * (1.0f - smoothstep(0.6f, 0.9f, slope)) * (1.0f - a.volcanic);
					break;
			}
			density *= which < 2 || which == int(ScatterKind::SmallFern) ? 1.0f - smoothstep(0.1f, 0.6f, a.wet) : 1.0f;
			density *= undergrowth || which == int(ScatterKind::SmallFern) ? smoothstep(0.2f, 0.8f, a.rainforest) : 1.0f;
			density *= 1.0f - a.frozen;
			density *= which == 0 ? 1.0f - smoothstep(0.45f, 0.85f, a.built) : 1.0f - smoothstep(0.1f, 0.5f, a.built);
			const bool under = grows_under_water(ScatterKind(which));
			if (under) {
				// Under water: meadows on sand where light gets down to, weeds rather among rocks.
				const float deep = std::max(a.water, 0.0f) - item.y;
				const bool grass = which != int(ScatterKind::Weed);
				density = (1.0f - smoothstep(0.45f, 0.9f, slope)) * (1.0f - smoothstep(0.3f, 0.7f, a.arctic)) * (1.0f - a.frozen);
				density *= grass ? smoothstep(1.0f, 2.2f, deep) * (1.0f - smoothstep(14.0f, 30.0f, deep)) * (1.0f - a.rock) : smoothstep(2.5f, 5.0f, deep) * (1.0f - smoothstep(20.0f, kDeepestPlant, deep)) * (0.45f + 0.55f * a.rock);
				item.deep = deep;
			}
			if (density <= 0.0f || (!under && (item.y < 0.3f || a.water > item.y - 0.1f)) || keep >= density) {
				continue;
			}
			// Whole stretches have more or less of everything; inside them lie the patches.
			const float region = 0.5f + 0.5f * smoothstep(-0.45f, 0.4f, noise(3u * which + 1u, item.x, item.z, 90.0));
			const float patch = smoothstep(how.rarity, how.rarity + 0.22f, noise(3u * which + 2u, item.x, item.z, how.patch));
			if (keep >= density * region * (how.open + (1.0f - how.open) * patch)) {
				continue;
			}
			int kind = which;
			switch (which) {
				case 0:
					item.scale = (0.55f + 0.6f * item.scale) * (0.85f + 0.3f * patch);
					item.stretch = 0.75f + 0.5f * item.stretch;
					break;
				case int(ScatterKind::Seagrass):
					item.scale = (0.5f + 0.6f * item.scale) * (0.8f + 0.4f * patch);
					item.stretch = 0.8f + 0.5f * item.stretch;
					break;
				case int(ScatterKind::LongGrass): // twice as long as the rest, where there is water enough
					item.scale = 0.7f + 0.5f * item.scale;
					item.stretch = std::min(1.7f + 1.0f * item.stretch, 0.75f * item.deep / item.scale);
					break;
				case int(ScatterKind::Weed): // as tall as the water lets it
					item.scale = 0.6f + 0.6f * item.scale;
					item.stretch = std::min(1.2f + 3.6f * item.stretch, 0.7f * item.deep) / item.scale;
					break;
				case int(ScatterKind::SmallFern):
					item.scale = 0.35f + 0.6f * item.scale * item.scale;
					item.stretch = 0.8f + 0.5f * item.stretch;
					break;
				case 1:
					item.scale = (undergrowth ? 0.3f : 0.45f) + 0.85f * item.scale * item.scale;
					item.stretch = 0.8f + 0.4f * item.stretch;
					break;
				default:
					item.scale = 0.1f + 0.62f * item.scale * item.scale;
					item.stretch = 0.5f + 0.4f * item.stretch;   // lower than wide: at most about 0.8 m high
					kind = int(shape < 0.4f ? ScatterKind::RoundStone : shape < 0.7f ? ScatterKind::FlatStone : shape < 0.87f ? ScatterKind::TallStone : ScatterKind::PointedStone);
					break;
			}
			if (turned) {
				item.x = float(kSide) - item.x;
				item.z = float(kSide) - item.z;
				item.yaw += 3.14159265f;
				item.slope_x = -item.slope_x;
				item.slope_z = -item.slope_z;
			}
			cell.items[kind].push_back(item);
		}
	};
	for (const BigRock &rock : big_rocks(surface, key)) { // first: seen from the furthest
		cell.items[int(rock.kind)].push_back(rock.item);
	}
	// Places are tried in random order, so drawing only the first part thins a cell out evenly.
	if (dry) {
		spread(int(ScatterKind::Grass), kGrass);
		spread(int(ScatterKind::Shrub), kShrub);
		spread(int(ScatterKind::RoundStone), kStone);
	}
	if (dry && std::any_of(ground.begin(), ground.end(), [](const SurfacePoint &p) { return p.rainforest > 0.2f; })) {
		rng = Rng((std::uint64_t(std::uint32_t(kx)) << 32 | std::uint32_t(kz)) ^ surface.scatter_seed() ^ 0x7D1C93Bull);
		spread(int(ScatterKind::Shrub), kUndergrowth, true);
		spread(int(ScatterKind::SmallFern), kSmallFern);
	}
	if (flooded) {
		rng = Rng((std::uint64_t(std::uint32_t(kx)) << 32 | std::uint32_t(kz)) ^ surface.scatter_seed() ^ 0x5EA6A55ull);
		spread(int(ScatterKind::Seagrass), kSeagrass);
		spread(int(ScatterKind::Weed), kWeed);
		spread(int(ScatterKind::LongGrass), kLongGrass);
	}
	return cell;
}

ScatterStreamer::ScatterStreamer(std::shared_ptr<const WorldSurface> surface, int threads) :
		m_surface(std::move(surface)), m_queue(threads, [this](const ScatterKey &key) { return build_scatter(*m_surface, key); }) {}

void ScatterStreamer::update(const TerrainView &view, double reach) {
	constexpr double kSide = ScatterCell::kSide;
	constexpr double kHalfDiagonal = kSide * 0.7072;
	++m_round;
	m_missing = 0;
	struct Wanted {
		ScatterKey key;
		double distance;
	};
	std::vector<Wanted> wanted;
	const int cells = int(std::ceil(reach / kSide));
	const int mx = int(std::floor(view.x / kSide));
	const int mz = int(std::floor(view.z / kSide));
	for (int z = mz - cells; z <= mz + cells; ++z) {
		for (int x = mx - cells; x <= mx + cells; ++x) {
			const double dx = (x + 0.5) * kSide - view.x;
			const double dz = (z + 0.5) * kSide - view.z;
			const double flat = std::sqrt(dx * dx + dz * dz);
			const double distance = std::sqrt(flat * flat + view.above_ground * view.above_ground);
			if (distance - kHalfDiagonal > reach) {
				continue;
			}
			if (distance > kAllAround && view.half_angle < 3.1) {
				const double angle = std::acos(std::clamp((dx * view.forward_x + dz * view.forward_z) / std::max(flat, 1e-6), -1.0, 1.0));
				if (angle > view.half_angle + kMargin + std::asin(std::min(1.0, kHalfDiagonal / std::max(flat, 1e-6)))) {
					continue;
				}
			}
			Cell &cell = m_cells[{ x, z }];
			cell.last_needed = m_round;
			if (!cell.loaded) {
				++m_missing;
				wanted.push_back({ { x, z }, distance });
			}
		}
	}
	std::sort(wanted.begin(), wanted.end(), [](const Wanted &a, const Wanted &b) { return a.distance > b.distance; });
	std::vector<ScatterKey> keys;
	keys.reserve(wanted.size());
	for (const Wanted &w : wanted) {
		keys.push_back(w.key);
	}
	m_queue.request(std::move(keys));
}

bool ScatterStreamer::take(ScatterCell &out) {
	if (!m_queue.take(out)) {
		return false;
	}
	Cell &cell = m_cells[out.key];
	if (cell.last_needed == 0) {
		cell.last_needed = m_round;
	} else if (cell.last_needed == m_round && !cell.loaded) {
		--m_missing;
	}
	cell.loaded = true;
	return true;
}

std::vector<ScatterKey> ScatterStreamer::expired() {
	std::vector<ScatterKey> out;
	for (auto it = m_cells.begin(); it != m_cells.end();) {
		if (m_round - it->second.last_needed > kKeepRounds) {
			if (it->second.loaded) {
				out.push_back(it->first);
			}
			it = m_cells.erase(it);
		} else {
			++it;
		}
	}
	return out;
}

} // namespace unp::worldgen
