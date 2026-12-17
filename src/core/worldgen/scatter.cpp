#include "core/worldgen/scatter.h"

#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr int kKeepRounds = 600;
constexpr float kSpacing[kScatterKinds] = { 1.5f, 5.0f, 9.0f }; // metres, at full density
} // namespace

ScatterCell build_scatter(const WorldSurface &surface, const ScatterKey &key) {
	constexpr int kSide = ScatterCell::kSide;
	constexpr int kCount = kSide + 1;
	ScatterCell cell;
	cell.key = key;
	const std::int64_t x0 = std::int64_t(key.x) * kSide;
	const std::int64_t z0 = std::int64_t(key.z) * kSide;
	if (surface.highest(double(x0), double(z0), kSide) < 0.5f) {
		return cell; // open sea
	}
	std::vector<SurfacePoint> ground(std::size_t(kCount) * kCount);
	surface.lattice(x0, z0, 1, kCount, kCount, ground.data());

	Rng rng((std::uint64_t(std::uint32_t(key.x)) << 32 | std::uint32_t(key.z)) ^ surface.scatter_seed());
	for (int kind = 0; kind < kScatterKinds; ++kind) {
		const int rows = int(float(kSide) / kSpacing[kind]);
		const float step = float(kSide) / float(rows);
		for (int j = 0; j < rows; ++j) {
			for (int i = 0; i < rows; ++i) {
				ScatterItem item;
				item.x = (float(i) + rng.uniform()) * step;
				item.z = (float(j) + rng.uniform()) * step;
				item.yaw = rng.uniform() * 6.2831853f;
				item.scale = rng.uniform();
				const float chance = rng.uniform();
				const int cx = std::min(int(item.x), kSide - 1);
				const int cz = std::min(int(item.z), kSide - 1);
				const SurfacePoint &a = ground[std::size_t(cz) * kCount + cx];
				const float b = ground[std::size_t(cz) * kCount + cx + 1].height;
				const float c = ground[std::size_t(cz + 1) * kCount + cx].height;
				const float d = ground[std::size_t(cz + 1) * kCount + cx + 1].height;
				const float tx = item.x - float(cx);
				const float tz = item.z - float(cz);
				item.y = tx >= tz ? a.height + (b - a.height) * tx + (d - b) * tz : a.height + (d - c) * tx + (c - a.height) * tz;
				const float slope = std::max(std::fabs(b - a.height), std::fabs(c - a.height));
				const float green = std::max(0.0f, 1.0f - a.desert - a.arctic) * (1.0f - a.rock);
				float density = 0.0f;
				switch (ScatterKind(kind)) {
					case ScatterKind::Grass:
						// In patches, off the beach, not on steep ground.
						density = green * smoothstep(3.0f, 5.0f, item.y) * (1.0f - smoothstep(0.5f, 0.9f, slope)) *
								smoothstep(-0.5f, 0.35f, gradient_noise(std::uint32_t(surface.scatter_seed()), double(x0 + cx) / 60.0, double(z0 + cz) / 60.0));
						item.scale = 0.6f + 0.7f * item.scale;
						break;
					case ScatterKind::Stone:
						density = 0.05f + 0.1f * a.arctic + 0.3f * a.rock - 0.03f * a.desert;
						item.scale = 0.12f + 0.5f * item.scale * item.scale * item.scale;
						break;
					default:
						density = item.y > 3.0f ? (0.35f * a.desert + 0.1f * green) * (1.0f - a.rock) * (1.0f - smoothstep(0.3f, 0.6f, slope)) : 0.0f;
						item.scale = 0.5f + 0.8f * item.scale;
						break;
				}
				if (chance < density && item.y > 0.3f) {
					cell.items[kind].push_back(item);
				}
			}
		}
		std::vector<ScatterItem> &items = cell.items[kind];
		for (std::size_t i = items.size(); i > 1; --i) {
			std::swap(items[i - 1], items[std::size_t(rng.range_int(0, int(i) - 1))]);
		}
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
