#pragma once
// The world is flat underneath, but looks as if it curved like the Earth: everything sinks by the
// drop below with its distance from the camera. Plains vanish after a few kilometres, mountains
// stay in sight for hundreds. Shaders do the same (assets/shaders/world_common.gdshaderinc).

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

inline constexpr double kEarthRadius = 6371000.0; // metres

inline double curvature_drop(double distance) { return distance * distance / (2.0 * kEarthRadius); }

// Height an object at `distance` must have to show above the horizon, seen from `eye` metres up.
inline double hidden_height(double distance, double eye) {
	return curvature_drop(std::max(0.0, distance - std::sqrt(2.0 * kEarthRadius * std::max(0.0, eye))));
}

} // namespace unp::worldgen
