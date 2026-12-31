#pragma once
// How far it is to the shore of the sea, around a place: waves roll in along it (surf.h).

#include <functional>
#include <vector>

namespace unp {

inline constexpr float kNoShore = 1000.0f; // metres: none in the picture

struct ShorePoint {
	float height; // of the ground above the sea; the level of a lake or river that covers it
	float out;    // metres from the shore of the sea, to within a tenth; below 0 on land
};

// `side` x `side` points `step` metres apart around (x, z), row by row. `height_at`: as in ShorePoint.
std::vector<ShorePoint> measure_shore(const std::function<float(double, double)> &height_at, double x, double z, double step, int side);

} // namespace unp
