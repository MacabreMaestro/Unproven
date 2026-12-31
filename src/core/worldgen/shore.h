#pragma once
// How far it is to the shore, around a place: waves roll in along it (project/assets/shaders/surf.gdshaderinc).

#include "core/worldgen/world_surface.h"

#include <vector>

namespace unp::worldgen {

inline constexpr float kNoShore = 1000.0f; // metres: none in the picture

struct ShorePoint {
	float height; // of the ground above the sea; the level of a lake or river that covers it
	float out;    // metres from the shore of the sea, to within a tenth; below 0 on land
};

// `side` x `side` points `step` metres apart around (x, z), row by row.
std::vector<ShorePoint> measure_shore(const WorldSurface &surface, double x, double z, double step, int side);

} // namespace unp::worldgen
