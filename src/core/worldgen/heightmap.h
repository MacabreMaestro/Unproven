#pragma once
// A square grid of terrain heights (metres), centred on the origin. Shared by physics (height
// field), rendering (mesh) and generation (local_terrain.h fills it from the world map).

#include <cstddef>
#include <vector>

namespace unp::worldgen {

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

} // namespace unp::worldgen
