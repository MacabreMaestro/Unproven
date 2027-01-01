#pragma once
// The four shapes of stone, for the picture (ScatterMeshes.stone) and for what big ones collide
// with (WorldSurface::rocks): one and the same, so what is seen is what is touched.

#include "core/worldgen/scatter.h"

#include <vector>

namespace unp::worldgen {

struct StoneShape {
	struct Point {
		float x, y, z;
	};
	struct Triangle {
		int a, b, c; // anticlockwise seen from outside
	};
	std::vector<Point> points; // for a stone of `scale` 1 and `stretch` 1, y up from the ground
	std::vector<Triangle> triangles;
};
const StoneShape &stone_shape(ScatterKind kind);

} // namespace unp::worldgen
