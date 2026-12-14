#include "core/worldgen/heightmap.h"

#include <algorithm>
#include <cmath>

namespace sw::worldgen {

namespace {

// 2D integer hash (PCG-style mixing) -> [0, 1).
float hash01(std::uint32_t seed, std::int32_t x, std::int32_t z) {
	std::uint32_t h = seed * 0x9E3779B9u;
	h ^= std::uint32_t(x) * 0x85EBCA6Bu;
	h = (h ^ (h >> 13)) * 0xC2B2AE35u;
	h ^= std::uint32_t(z) * 0x27D4EB2Fu;
	h = (h ^ (h >> 15)) * 0x165667B1u;
	h ^= h >> 16;
	return float(h & 0x00FFFFFFu) / float(0x01000000u);
}

float quintic(float t) { return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f); }

float smoothstep(float edge0, float edge1, float x) {
	const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

} // namespace

Heightmap::Heightmap(int sample_count, float cell_size) :
		m_sample_count(sample_count), m_cell_size(cell_size), m_heights(std::size_t(sample_count) * sample_count, 0.0f) {}

float Heightmap::sample(float world_x, float world_z) const {
	if (m_sample_count < 2) {
		return 0.0f;
	}
	const float max_index = float(m_sample_count - 1);
	const float fx = std::clamp((world_x - origin()) / m_cell_size, 0.0f, max_index);
	const float fz = std::clamp((world_z - origin()) / m_cell_size, 0.0f, max_index);
	const int x0 = std::min(int(fx), m_sample_count - 2);
	const int z0 = std::min(int(fz), m_sample_count - 2);
	const float tx = fx - float(x0);
	const float tz = fz - float(z0);
	const float a = at(x0, z0) + (at(x0 + 1, z0) - at(x0, z0)) * tx;
	const float b = at(x0, z0 + 1) + (at(x0 + 1, z0 + 1) - at(x0, z0 + 1)) * tx;
	return a + (b - a) * tz;
}

float value_noise(std::uint32_t seed, float x, float z) {
	const float fx = std::floor(x);
	const float fz = std::floor(z);
	const auto ix = std::int32_t(fx);
	const auto iz = std::int32_t(fz);
	const float tx = quintic(x - fx);
	const float tz = quintic(z - fz);
	const float a = hash01(seed, ix, iz);
	const float b = hash01(seed, ix + 1, iz);
	const float c = hash01(seed, ix, iz + 1);
	const float d = hash01(seed, ix + 1, iz + 1);
	const float top = a + (b - a) * tx;
	const float bottom = c + (d - c) * tx;
	return (top + (bottom - top) * tz) * 2.0f - 1.0f;
}

float fractal_noise(std::uint32_t seed, float x, float z, int octaves, float persistence, float lacunarity) {
	float sum = 0.0f;
	float amplitude = 1.0f;
	float frequency = 1.0f;
	float norm = 0.0f;
	for (int i = 0; i < octaves; ++i) {
		sum += value_noise(seed + std::uint32_t(i) * 1013u, x * frequency, z * frequency) * amplitude;
		norm += amplitude;
		amplitude *= persistence;
		frequency *= lacunarity;
	}
	return norm > 0.0f ? sum / norm : 0.0f;
}

Heightmap generate_heightmap(const TerrainSettings &s) {
	Heightmap map(s.sample_count, s.cell_size);
	const float half_extent = 0.5f * map.extent();
	for (int z = 0; z < s.sample_count; ++z) {
		for (int x = 0; x < s.sample_count; ++x) {
			const float wx = map.origin() + float(x) * s.cell_size;
			const float wz = map.origin() + float(z) * s.cell_size;
			const float distance = std::sqrt(wx * wx + wz * wz);

			// Rolling hills everywhere; ridged mountains that rise toward the edge.
			const float hills = fractal_noise(s.seed, wx * s.base_frequency, wz * s.base_frequency,
										s.octaves, s.persistence, s.lacunarity) * s.hill_height;
			const float ridge = 1.0f - std::fabs(fractal_noise(s.seed ^ 0xA511E9B3u, wx * s.base_frequency * 1.7f,
											   wz * s.base_frequency * 1.7f, 4, 0.5f, 2.0f));
			const float edge = smoothstep(half_extent * 0.45f, half_extent * 0.95f, distance);
			float height = s.plateau_height + hills + edge * edge * s.mountain_height * (0.55f + 0.45f * ridge);

			// Flatten the central build area.
			const float plateau = 1.0f - smoothstep(s.plateau_radius, s.plateau_radius + s.plateau_blend, distance);
			height += (s.plateau_height - height) * plateau;
			map.at(x, z) = height;
		}
	}
	return map;
}

} // namespace sw::worldgen
