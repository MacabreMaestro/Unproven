#include "core/worldgen/local_terrain.h"

#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

float half_extent(const LocalTerrainSettings &s) {
	return 0.5f * float(s.sample_count - 1) * s.cell_size;
}

} // namespace

float local_height(const WorldMap &map, const LocalTerrainSettings &s, float world_x, float world_z) {
	const float base = map.elevation_m(s.center_x_km + world_x * 0.001f, s.center_y_km + world_z * 0.001f);
	// Square distance from the centre: the playable area is a square.
	const float d = std::max(std::fabs(world_x), std::fabs(world_z));
	const float h = half_extent(s);
	// Relief fades to zero at the playable edge (inside and out), so the edge is just the
	// smooth map height on both meshes and they meet without a seam.
	const float weight = d <= h ? 1.0f - smoothstep(h - s.edge_fade, h, d) : smoothstep(h, h + 2.0f * s.edge_fade, d);
	if (weight <= 0.0f) {
		return base;
	}
	const float wavelength = std::max(s.detail_wavelength, 1.0f);
	const float relief = fractal_noise(s.seed, world_x / wavelength, world_z / wavelength, 4, 0.5f, 2.0f) * s.detail_height +
			fractal_noise(s.seed ^ 0x9E3779B9u, world_x / 9.0f, world_z / 9.0f, 2, 0.5f, 2.0f) * 0.15f;
	return base + relief * weight;
}

Heightmap generate_local_terrain(const WorldMap &map, const LocalTerrainSettings &s) {
	Heightmap out(s.sample_count, s.cell_size);
	for (int z = 0; z < s.sample_count; ++z) {
		for (int x = 0; x < s.sample_count; ++x) {
			out.at(x, z) = local_height(map, s, out.origin() + float(x) * s.cell_size, out.origin() + float(z) * s.cell_size);
		}
	}
	return out;
}

Heightmap generate_surroundings(const WorldMap &map, const LocalTerrainSettings &s, int sample_count, float cell_size) {
	Heightmap out(sample_count, cell_size);
	const float h = half_extent(s);
	for (int z = 0; z < sample_count; ++z) {
		for (int x = 0; x < sample_count; ++x) {
			const float wx = out.origin() + float(x) * cell_size;
			const float wz = out.origin() + float(z) * cell_size;
			float height = local_height(map, s, wx, wz);
			if (std::max(std::fabs(wx), std::fabs(wz)) < h) {
				height -= 4.0f; // hidden under the playable terrain
			}
			out.at(x, z) = height;
		}
	}
	return out;
}

} // namespace unp::worldgen
