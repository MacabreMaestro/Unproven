#include "core/worldgen/heightmap.h"

#include <algorithm>

namespace unp::worldgen {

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

} // namespace unp::worldgen
