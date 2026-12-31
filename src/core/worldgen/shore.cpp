#include "core/worldgen/shore.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

std::vector<ShorePoint> measure_shore(const WorldSurface &surface, double x, double z, double step, int side) {
	std::vector<ShorePoint> out(std::size_t(side) * side);
	const auto at = [&](int i, int j) -> ShorePoint & { return out[std::size_t(j) * side + i]; };
	for (int j = 0; j < side; ++j) {
		for (int i = 0; i < side; ++i) {
			const SurfacePoint p = surface.sample(x + (i + 0.5 - side * 0.5) * step, z + (j + 0.5 - side * 0.5) * step);
			at(i, j) = { p.water > 0.5f ? std::max(p.height, p.water) : p.height, kNoShore };
		}
	}
	// Right at the shore it follows from the slope there; from point to point it only grows.
	for (int j = 0; j < side; ++j) {
		for (int i = 0; i < side; ++i) {
			ShorePoint &p = at(i, j);
			const int i0 = std::max(i - 1, 0), i1 = std::min(i + 1, side - 1), j0 = std::max(j - 1, 0), j1 = std::min(j + 1, side - 1);
			const bool land = p.height >= 0.0f;
			if ((at(i0, j).height >= 0.0f) == land && (at(i1, j).height >= 0.0f) == land && (at(i, j0).height >= 0.0f) == land && (at(i, j1).height >= 0.0f) == land) {
				continue;
			}
			const float rise = std::hypot((at(i1, j).height - at(i0, j).height) / float(i1 - i0), (at(i, j1).height - at(i, j0).height) / float(j1 - j0));
			p.out = float(step) * std::min(std::fabs(p.height) / std::max(rise, 1e-3f), 1.0f);
		}
	}
	const float straight = float(step), across = float(step) * 1.41421356f;
	const auto from = [&](ShorePoint &p, int i, int j, float far) {
		if (i >= 0 && j >= 0 && i < side && j < side) {
			p.out = std::min(p.out, at(i, j).out + far);
		}
	};
	for (int j = 0; j < side; ++j) {
		for (int i = 0; i < side; ++i) {
			ShorePoint &p = at(i, j);
			from(p, i - 1, j, straight);
			from(p, i - 1, j - 1, across);
			from(p, i, j - 1, straight);
			from(p, i + 1, j - 1, across);
		}
	}
	for (int j = side - 1; j >= 0; --j) {
		for (int i = side - 1; i >= 0; --i) {
			ShorePoint &p = at(i, j);
			from(p, i + 1, j, straight);
			from(p, i + 1, j + 1, across);
			from(p, i, j + 1, straight);
			from(p, i - 1, j + 1, across);
		}
	}
	for (ShorePoint &p : out) {
		p.out = p.height >= 0.0f ? -p.out : p.out;
	}
	return out;
}

} // namespace unp::worldgen
