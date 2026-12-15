#pragma once
// Builds a render mesh from a Heightmap (same samples as the physics height field, so what
// you see is what you collide with). Engine-agnostic flat arrays; the glue layer copies them
// into a Godot ArrayMesh.

#include "core/worldgen/heightmap.h"

#include <cstdint>
#include <vector>

namespace unp::worldgen {

struct TerrainMesh {
	std::vector<float> positions;    // xyz per vertex
	std::vector<float> normals;      // xyz per vertex
	std::vector<float> uvs;          // uv per vertex (world metres / 4)
	std::vector<float> weights;      // rgba per vertex: r = rock (slope), g = sand (shore), b = grass, a = 0
	std::vector<std::int32_t> indices; // triangles, clockwise when seen from above (Godot front faces)

	std::size_t vertex_count() const { return positions.size() / 3; }
};

TerrainMesh build_terrain_mesh(const Heightmap &map, float water_level);

} // namespace unp::worldgen
