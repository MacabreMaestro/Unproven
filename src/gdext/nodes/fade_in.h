#pragma once
// What the world puts around the camera (trees, plants, stones) fades in one by one when it is made. Each
// carries the moment it begins to in a number the shaders get anyway, so this costs nothing: the
// whole part counts sixteenths of a second since the engine started, the rest is `damp` in 32 steps.
// Read by item_damp() and item_shown() of world_common.gdshaderinc.
#include <algorithm>
#include <cmath>

namespace unp::gdext {

inline float with_start(float damp, double seconds) {
	constexpr double kMost = 524287.0; // more would leave no room for damp; after nine hours nothing fades in any more
	return float(std::floor(std::clamp(seconds * 16.0, 0.0, kMost)) + std::round(std::clamp(double(damp), 0.0, 1.0) * 31.0) / 32.0);
}

} // namespace unp::gdext
