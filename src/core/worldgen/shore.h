#pragma once
// How far it is to the shore, around a place: waves roll in along it (project/assets/shaders/surf.gdshaderinc).

#include "core/common/shore_distance.h"
#include "core/worldgen/world_surface.h"

#include <vector>

namespace unp::worldgen {

using unp::ShorePoint;
using unp::kNoShore;

// `side` x `side` points `step` metres apart around (x, z), row by row.
std::vector<ShorePoint> measure_shore(const WorldSurface &surface, double x, double z, double step, int side);

} // namespace unp::worldgen
