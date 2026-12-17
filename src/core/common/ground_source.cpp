#include "core/common/ground_source.h"

#include <cmath>

namespace unp {

float GroundSource::height(double x, double z) const {
	const double fx = std::floor(x);
	const double fz = std::floor(z);
	float h[4]; // (0,0) (1,0) (0,1) (1,1)
	heights(std::int64_t(fx), std::int64_t(fz), 2, h);
	const float tx = float(x - fx);
	const float tz = float(z - fz);
	return tx >= tz ? h[0] + (h[1] - h[0]) * tx + (h[3] - h[1]) * tz : h[0] + (h[3] - h[2]) * tx + (h[2] - h[0]) * tz;
}

} // namespace unp
