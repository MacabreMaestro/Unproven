#pragma once
// One square tile of the ground mesh. Tiles form a quadtree: a tile of level L is 2^L times as
// wide as a level 0 tile but has just as many triangles, so detail halves with every level.
// The ground has no tiles below TerrainStreamer::kFinest; the waves of the sea do.
//
// Every vertex also carries the height it has in the next coarser level. Sliding toward it with
// distance (in the vertex shader) turns one level into the next without a visible jump, and tiles
// of neighbouring levels meet exactly.

#include "core/common/waves.h"
#include "core/worldgen/world_surface.h"

#include <cstdint>
#include <vector>

namespace unp::worldgen {

struct ChunkKey {
	int level = 0;
	std::int32_t x = 0; // in tiles of this level; tile 0 starts at the centre of the map
	std::int32_t z = 0;

	bool operator==(const ChunkKey &o) const { return level == o.level && x == o.x && z == o.z; }
	ChunkKey child(int i) const { return { level - 1, x * 2 + (i & 1), z * 2 + (i >> 1) }; }
	// Triangles of level 0 would be 1 m wide, so a level 0 tile is `cells` metres wide.
	std::int64_t side(int cells) const { return std::int64_t(cells) << level; }
};
struct ChunkKeyHash {
	std::size_t operator()(const ChunkKey &k) const {
		std::uint64_t h = (std::uint64_t(std::uint32_t(k.x)) << 32) | std::uint32_t(k.z);
		h = (h ^ std::uint64_t(k.level) * 0x9E3779B97F4A7C15ull) * 0xBF58476D1CE4E5B9ull;
		return std::size_t(h ^ (h >> 31));
	}
};

struct ChunkMesh {
	ChunkKey key;
	float lowest = 0.0f;
	float highest = 0.0f;
	float detail = 0.0f; // metres at most between this level and the next
	// 8 x 8 bits, row by row: whether the sea may show in that part of the tile.
	std::uint64_t wet = 0;
	std::vector<float> positions;        // xyz; x and z from the tile's corner, y = height
	std::vector<float> morph;            // per vertex: height in the next level, cell width (m), forest_cover(), crest
	std::vector<std::uint8_t> materials; // per vertex: rock, desert, arctic, cliff
	std::vector<std::uint8_t> more;      // per vertex: rainforest, built, then two unused
};

// `cells` (even) squares of two triangles per side.
ChunkMesh build_chunk(const WorldSurface &surface, const ChunkKey &key, int cells);
// Shared by all tiles with this many cells. Clockwise seen from above (Godot's front faces).
std::vector<std::int32_t> chunk_indices(int cells);

} // namespace unp::worldgen
