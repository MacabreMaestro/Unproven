#include "core/worldgen/terrain_streamer.h"

#include "core/common/planet.h"
#include "core/common/waves.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr double kAhead = 1.15;       // load a little further than is drawn
constexpr int kKeepRounds = 240;      // updates a tile stays loaded after it was last needed
constexpr float kDeepFloor = -30.0f;  // deeper ground can't be seen through the water
constexpr double kDeepReach = 600.0;  // except from this close
constexpr double kDeepDiving = 150.0; // and only with the camera this near the floor (diving): from a ship it is out of sight
constexpr int kFlatFrom = 4;           // level from which flat ground stays coarse
constexpr double kFlat = 0.0006;       // metres of detail per metre of distance nobody sees
constexpr int kCoastCuts = 2;          // times a square of sea is cut to fit the coast
} // namespace

TerrainStreamer::TerrainStreamer(std::shared_ptr<const WorldSurface> surface, int cells, int threads) :
		m_surface(std::move(surface)), m_cells(std::max(8, cells & ~3)),
		m_queue(threads, [this](const ChunkKey &key) { return build_chunk(*m_surface, key, m_cells); }) {}

// Top tiles around the camera, as far as anything can show above the horizon.
template <typename Fn>
void TerrainStreamer::for_roots(int cells, const Fn &fn) const {
	const double side = double(ChunkKey{ kTopLevel, 0, 0 }.side(cells));
	const double seen = (horizon_angle(m_view.eye) + horizon_angle(WorldMap::kMaxLandMeters * 1.3)) * kPlanetRadius;
	const double reach = std::min(seen, m_view.view_distance);
	const auto tile = [side](double meters) { return std::int32_t(std::floor(meters / side)); };
	for (std::int32_t z = tile(m_view.z - reach); z <= tile(m_view.z + reach); ++z) {
		for (std::int32_t x = tile(m_view.x - reach); x <= tile(m_view.x + reach); ++x) {
			fn(ChunkKey{ kTopLevel, x, z });
		}
	}
}

// The same measure the vertex shader blends levels by. `flat`: along the ground.
double TerrainStreamer::distance_to(const ChunkKey &key, int cells, double &flat) const {
	const double side = double(key.side(cells));
	const double x0 = key.x * side;
	const double z0 = key.z * side;
	const double dx = std::max({ x0 - m_view.x, m_view.x - x0 - side, 0.0 });
	const double dz = std::max({ z0 - m_view.z, m_view.z - z0 - side, 0.0 });
	flat = std::sqrt(dx * dx + dz * dz);
	return std::sqrt(flat * flat + m_view.above_ground * m_view.above_ground);
}

// False if nothing of the tile can be seen from the camera, wherever it looks.
bool TerrainStreamer::relevant(const ChunkKey &key, double &distance) const {
	double flat = 0.0;
	distance = distance_to(key, m_cells, flat);
	if (flat > m_view.view_distance) {
		return false;
	}
	const double side = double(key.side(m_cells));
	const float top = m_surface->highest(key.x * side, key.z * side, side);
	if (top < kDeepFloor && (flat > kDeepReach || m_view.above_ground > kDeepDiving)) {
		return false;
	}
	return double(top) >= hidden_height(flat, m_view.eye) || flat < kDeepReach;
}

bool TerrainStreamer::in_view(const ChunkKey &key, int cells, double margin) const {
	const double side = double(key.side(cells));
	const double cx = (key.x + 0.5) * side - m_view.x;
	const double cz = (key.z + 0.5) * side - m_view.z;
	const double length = std::sqrt(cx * cx + cz * cz);
	const double radius = side * 0.7072;
	if (m_view.half_angle >= 3.1 || length <= radius) {
		return true;
	}
	const double angle = std::acos(std::clamp((cx * m_view.forward_x + cz * m_view.forward_z) / length, -1.0, 1.0));
	return angle < m_view.half_angle + margin + std::asin(radius / length);
}

bool TerrainStreamer::refine(const ChunkKey &key, int cells, double distance, double reach, int finest) const {
	if (key.level <= finest) {
		return false;
	}
	const double range = reach * kRange * double(key.side(cells)) * 0.5; // of the level below
	if (distance < range) {
		return true;
	}
	// Zoomed in: more detail, but only where the camera looks.
	return m_view.zoom > 1.0 && distance < range * m_view.zoom && in_view(key, cells, 0.0);
}

bool TerrainStreamer::flat_enough(const Tile &tile, const ChunkKey &key, double distance) const {
	return tile.loaded && key.level >= kFlatFrom && double(tile.detail) * m_view.zoom < distance * kFlat;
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
		// What the camera looks at comes before what is behind it.
		m_wanted.push_back({ key, distance / double(key.side(m_cells)) * (in_view(key, m_cells, 0.2) ? 1.0 : 2.5) });
	}
	if (!flat_enough(tile, key, distance) && refine(key, m_cells, distance, kAhead, kFinest)) {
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
	for_roots(m_cells, [this](const ChunkKey &key) { need(key); });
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
	tile.detail = out.detail;
	tile.wet = out.wet;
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
	if (!(loaded && flat_enough(found->second, key, distance)) && refine(key, m_cells, distance, 1.0, kFinest)) {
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
		for_roots(m_cells, [this](const ChunkKey &key) { draw(key); });
	}
	return m_drawn;
}

const std::vector<ChunkKey> &TerrainStreamer::sea(int sea_cells) {
	m_sea.clear();
	for_roots(sea_cells, [&](const ChunkKey &key) { add_sea(key, sea_cells, 0); });
	return m_sea;
}

// How much of the square the sea covers, going by the ground that is loaded there.
TerrainStreamer::Water TerrainStreamer::water_in(const ChunkKey &key, int cells) const {
	const std::int64_t side = key.side(cells);
	ChunkKey ground{ kFinest, 0, 0 };
	while (ground.side(m_cells) < side) {
		++ground.level;
	}
	for (int tries = 0; tries < 2; ++tries, ++ground.level) {
		const std::int64_t wide = ground.side(m_cells);
		const auto tile = [wide](std::int64_t metres) { return std::int32_t(metres >= 0 ? metres / wide : -((wide - 1 - metres) / wide)); };
		ground.x = tile(key.x * side);
		ground.z = tile(key.z * side);
		const auto found = m_tiles.find(ground);
		if (found == m_tiles.end() || !found->second.loaded) {
			continue;
		}
		const auto part = [wide](std::int64_t metres) { return int(metres * 8 / wide); };
		const int x0 = part(key.x * side - ground.x * wide);
		const int z0 = part(key.z * side - ground.z * wide);
		const int x1 = std::max(x0, part(key.x * side - ground.x * wide + side) - 1);
		const int z1 = std::max(z0, part(key.z * side - ground.z * wide + side) - 1);
		int wet = 0;
		for (int z = z0; z <= z1; ++z) {
			for (int x = x0; x <= x1; ++x) {
				wet += int(found->second.wet >> (z * 8 + x) & 1);
			}
		}
		return wet == 0 ? Water::None : wet == (x1 - x0 + 1) * (z1 - z0 + 1) ? Water::All : Water::Some;
	}
	return Water::All;
}

void TerrainStreamer::add_sea(const ChunkKey &key, int cells, int cuts) {
	double flat = 0.0;
	distance_to(key, cells, flat);
	// The sea's detail goes by the height above the sea, not above the ground: over deep water the
	// floor is hundreds of metres down, and the waves around a ship would be left out.
	const double distance = std::sqrt(flat * flat + m_view.eye * m_view.eye);
	const double side = double(key.side(cells));
	if (flat > m_view.view_distance || hidden_height(flat, m_view.eye) > double(kHighestWave) || !m_surface->has_sea(key.x * side, key.z * side, side)) {
		return;
	}
	const bool finer = refine(key, cells, distance, 1.0, kSeaFinest);
	const Water water = finer ? Water::All : water_in(key, cells);
	if (water == Water::None) {
		return;
	}
	const bool cut = !finer && water == Water::Some && key.level > kSeaFinest && cuts < kCoastCuts;
	if (finer || cut) {
		for (int i = 0; i < 4; ++i) {
			add_sea(key.child(i), cells, cuts + (cut ? 1 : 0));
		}
		return;
	}
	m_sea.push_back(key);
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
