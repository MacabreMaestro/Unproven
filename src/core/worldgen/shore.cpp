#include "core/worldgen/shore.h"

#include <algorithm>

namespace unp::worldgen {

std::vector<ShorePoint> measure_shore(const WorldSurface &surface, double x, double z, double step, int side) {
	return unp::measure_shore([&surface](double at_x, double at_z) {
		const SurfacePoint p = surface.sample(at_x, at_z);
		return p.water > 0.5f ? std::max(p.height, p.water) : p.height;
	}, x, z, step, side);
}

} // namespace unp::worldgen
