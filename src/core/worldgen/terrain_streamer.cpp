#include "core/worldgen/terrain_streamer.h"

#include "core/worldgen/horizon.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr double kAhead = 1.15;       // load a little further than is drawn
constexpr int kKeepRounds = 240;      // updates a tile stays loaded after it was last needed
constexpr float kDeepFloor = -30.0f;  // deeper ground can't be seen through the water
constexpr double kDeepReach = 600.0;  // except from this close
} // namespace

TerrainStreamer::TerrainStreamer(std::shared_ptr<const WorldSurface> surface, int cells, int threads) :
		m_surface(std::move(surface)), m_cells(std::max(8, cells & ~3)),
		m_queue(threads, [this](const ChunkKey &key) { return build_chunk(*m_surface, key, m_cells); }) {
	while (double(ChunkKey{ m_top_level, 0, 0 }.side(m_cells)) < m_surface->size() * 0.5) {
		++m_top_level;
	}
}

// Four top tiles meet at the centre and cover the world.
template <typename Fn>
void TerrainStreamer::for_roots(const Fn &fn) const {
	for (std::int32_t z : { -1, 0 }) {
		for (std::int32_t x : { -1, 0 }) {
			fn(ChunkKey{ m_top_level, x, z });
		}
	}
}

// False if nothing of the tile can be seen from the camera, wherever it looks.
bool TerrainStreamer::relevant(const ChunkKey &key, double &distance) const {
	const double side = double(key.side(m_cells));
	const double x0 = key.x * side;
	const double z0 = key.z * side;
	const double half = m_surface->size() * 0.5;
	if (x0 >= half || z0 >= half || x0 + side <= -half || z0 + side <= -half) {
		return false;
	}
	const double dx = std::max({ x0 - m_view.x, m_view.x - x0 - side, 0.0 });
	const double dz = std::max({ z0 - m_view.z, m_view.z - z0 - side, 0.0 });
	const double flat = std::sqrt(dx * dx + dz * dz);
	// The same measure the vertex shader blends levels by.
	distance = std::sqrt(flat * flat + m_view.above_ground * m_view.above_ground);
	const float top = m_surface->highest(x0, z0, side);
	if (top < kDeepFloor && flat > kDeepReach) {
		return false;
	}
	// Past the view distance: only what clears the horizon by more than a hair.
	return flat <= m_view.view_distance || double(top) > hidden_height(flat, m_view.eye) + 0.0015 * flat;
}

bool TerrainStreamer::refine(const ChunkKey &key, double distance, double reach) const {
	if (key.level == 0) {
		return false;
	}
	const double range = reach * kRange * double(key.side(m_cells)) * 0.5; // of the level below
	if (distance < range) {
		return true;
	}
	if (m_view.zoom <= 1.0 || distance >= range * m_view.zoom) {
		return false;
	}
	// Zoomed in: more detail, but only where the camera looks.
	const double side = double(key.side(m_cells));
	const double cx = (key.x + 0.5) * side - m_view.x;
	const double cz = (key.z + 0.5) * side - m_view.z;
	const double length = std::sqrt(cx * cx + cz * cz);
	const double radius = side * 0.7072;
	if (m_view.half_angle >= 3.1 || length <= radius) {
		return true;
	}
	const double angle = std::acos(std::clamp((cx * m_view.forward_x + cz * m_view.forward_z) / length, -1.0, 1.0));
	return angle < m_view.half_angle + std::asin(radius / length);
}

void TerrainStreamer::need(const ChunkKey &key) {
	double distance = 0.0;
	if (!relevant(key, distance)) {
		return;
	}
	Tile &tile = m_tiles[key];
	tile.last_needed = m_round;
	if (!tile.loaded) {
		++m_missing;
		// How large it looks: big tiles first, so there is always something to draw.
		m_wanted.push_back({ key, distance / double(key.side(m_cells)) });
	}
	if (refine(key, distance, kAhead)) {
		for (int i = 0; i < 4; ++i) {
			need(key.child(i));
		}
	}
}

void TerrainStreamer::update(const TerrainView &view) {
	m_view = view;
	++m_round;
	m_missing = 0;
	m_wanted.clear();
	for_roots([this](const ChunkKey &key) { need(key); });
	std::sort(m_wanted.begin(), m_wanted.end(), [](const Wanted &a, const Wanted &b) { return a.urgency > b.urgency; });
	std::vector<ChunkKey> keys;
	keys.reserve(m_wanted.size());
	for (const Wanted &wanted : m_wanted) {
		keys.push_back(wanted.key);
	}
	m_queue.request(std::move(keys));
	m_drawn_stale = true;
}

bool TerrainStreamer::take(ChunkMesh &out) {
	if (!m_queue.take(out)) {
		return false;
	}
	Tile &tile = m_tiles[out.key];
	if (tile.last_needed == 0) {
		tile.last_needed = m_round; // wasn't needed any more: kept for a while anyway
	} else if (tile.last_needed == m_round && !tile.loaded) {
		--m_missing;
	}
	tile.loaded = true;
	m_drawn_stale = true;
	return true;
}

// Draws the tile, or everything below it if that is complete. False if there is a hole.
bool TerrainStreamer::draw(const ChunkKey &key) {
	double distance = 0.0;
	if (!relevant(key, distance)) {
		return true;
	}
	const auto found = m_tiles.find(key);
	const bool loaded = found != m_tiles.end() && found->second.loaded;
	if (refine(key, distance, 1.0)) {
		const std::size_t before = m_drawn.size();
		bool complete = true;
		for (int i = 0; i < 4 && (complete || !loaded); ++i) {
			complete = draw(key.child(i)) && complete;
		}
		if (complete || !loaded) {
			return complete;
		}
		m_drawn.resize(before);
	}
	if (loaded) {
		m_drawn.push_back(key);
	}
	return loaded;
}

const std::vector<ChunkKey> &TerrainStreamer::drawn() {
	if (m_drawn_stale) {
		m_drawn_stale = false;
		m_drawn.clear();
		for_roots([this](const ChunkKey &key) { draw(key); });
	}
	return m_drawn;
}

std::vector<ChunkKey> TerrainStreamer::expired() {
	std::vector<ChunkKey> out;
	for (auto it = m_tiles.begin(); it != m_tiles.end();) {
		if (m_round - it->second.last_needed > kKeepRounds) {
			if (it->second.loaded) {
				out.push_back(it->first);
			}
			it = m_tiles.erase(it);
		} else {
			++it;
		}
	}
	return out;
}

} // namespace unp::worldgen
