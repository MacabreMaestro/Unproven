#include "core/common/ground_source.h"

#include <cmath>

namespace unp {

float GroundSource::height(double x, double z) const {
	const double fx = std::floor(x / kGroundCell) * kGroundCell;
	const double fz = std::floor(z / kGroundCell) * kGroundCell;
	float h[4];
	heights(std::int64_t(fx), std::int64_t(fz), 2, h);
	return on_triangles(h, float(x - fx) / kGroundCell, float(z - fz) / kGroundCell);
}

} // namespace unp
