#include "core/worldgen/terrain_mesh.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
float smoothstep(float edge0, float edge1, float x) {
	const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}
} // namespace

TerrainMesh build_terrain_mesh(const Heightmap &map, float water_level) {
	TerrainMesh mesh;
	const int n = map.sample_count();
	if (n < 2) {
		return mesh;
	}
	const float cell = map.cell_size();
	const std::size_t vertex_count = std::size_t(n) * n;
	mesh.positions.reserve(vertex_count * 3);
	mesh.normals.reserve(vertex_count * 3);
	mesh.uvs.reserve(vertex_count * 2);
	mesh.weights.reserve(vertex_count * 4);

	for (int z = 0; z < n; ++z) {
		for (int x = 0; x < n; ++x) {
			const float wx = map.origin() + float(x) * cell;
			const float wz = map.origin() + float(z) * cell;
			const float h = map.at(x, z);
			mesh.positions.insert(mesh.positions.end(), { wx, h, wz });

			// Central differences (one-sided at the borders).
			const float hl = map.at(std::max(x - 1, 0), z);
			const float hr = map.at(std::min(x + 1, n - 1), z);
			const float hd = map.at(x, std::max(z - 1, 0));
			const float hu = map.at(x, std::min(z + 1, n - 1));
			const float sx = float(std::min(x + 1, n - 1) - std::max(x - 1, 0)) * cell;
			const float sz = float(std::min(z + 1, n - 1) - std::max(z - 1, 0)) * cell;
			float nx = -(hr - hl) / sx;
			float ny = 1.0f;
			float nz = -(hu - hd) / sz;
			const float len = std::sqrt(nx * nx + ny * ny + nz * nz);
			nx /= len;
			ny /= len;
			nz /= len;
			mesh.normals.insert(mesh.normals.end(), { nx, ny, nz });
			mesh.uvs.insert(mesh.uvs.end(), { wx * 0.25f, wz * 0.25f });

			const float rock = smoothstep(0.16f, 0.34f, 1.0f - ny);
			const float sand = (1.0f - smoothstep(water_level + 0.25f, water_level + 1.1f, h)) * (1.0f - rock);
			const float grass = std::max(0.0f, 1.0f - rock - sand);
			mesh.weights.insert(mesh.weights.end(), { rock, sand, grass, 0.0f });
		}
	}

	mesh.indices.reserve(std::size_t(n - 1) * (n - 1) * 6);
	for (int z = 0; z < n - 1; ++z) {
		for (int x = 0; x < n - 1; ++x) {
			const std::int32_t a = z * n + x;
			const std::int32_t b = a + 1;
			const std::int32_t c = a + n;
			const std::int32_t d = c + 1;
			mesh.indices.insert(mesh.indices.end(), { a, b, c, b, d, c });
		}
	}
	return mesh;
}

} // namespace unp::worldgen
