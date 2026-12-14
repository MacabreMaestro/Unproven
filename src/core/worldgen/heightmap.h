#pragma once
// Terrain height generation. Pure C++, deterministic for a given seed (same seed = same world
// on every machine), no Jolt or Godot. Consumed by physics (height field) and rendering (mesh).

#include <cstdint>
#include <vector>

namespace sw::worldgen {

struct TerrainSettings {
	std::uint32_t seed = 1;
	int sample_count = 256;          // samples per side (physics needs a multiple of 2)
	float cell_size = 1.0f;          // metres between samples
	float hill_height = 7.0f;        // amplitude of the rolling hills
	float mountain_height = 38.0f;   // extra height rising toward the map edge (natural boundary)
	float base_frequency = 1.0f / 90.0f;
	int octaves = 5;
	float persistence = 0.5f;
	float lacunarity = 2.0f;
	float plateau_height = 2.0f;     // flat build area in the middle...
	float plateau_radius = 22.0f;    // ...this wide (metres)...
	float plateau_blend = 26.0f;     // ...blending into the hills over this distance
};

class Heightmap {
public:
	Heightmap() = default;
	Heightmap(int sample_count, float cell_size);

	int sample_count() const { return m_sample_count; }
	float cell_size() const { return m_cell_size; }
	// World x/z of sample 0 (the map is centred on the origin).
	float origin() const { return -0.5f * float(m_sample_count - 1) * m_cell_size; }
	float extent() const { return float(m_sample_count - 1) * m_cell_size; }

	float at(int x, int z) const { return m_heights[std::size_t(z) * m_sample_count + x]; }
	float &at(int x, int z) { return m_heights[std::size_t(z) * m_sample_count + x]; }
	// Bilinear height at a world position (clamped to the map).
	float sample(float world_x, float world_z) const;

	const std::vector<float> &heights() const { return m_heights; }

private:
	int m_sample_count = 0;
	float m_cell_size = 1.0f;
	std::vector<float> m_heights; // row-major: index = z * sample_count + x
};

// Smooth value noise in [-1, 1].
float value_noise(std::uint32_t seed, float x, float z);
// Fractal (fBm) value noise, roughly in [-1, 1].
float fractal_noise(std::uint32_t seed, float x, float z, int octaves, float persistence, float lacunarity);

Heightmap generate_heightmap(const TerrainSettings &settings);

} // namespace sw::worldgen
