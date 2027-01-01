#pragma once
#include "core/building/parts.h"

#include <cstdint>
#include <vector>

// How sections of engines and manifolds look (engines.h): the geometry alone, made into parts by parts.cpp.
namespace unp::building {

// The colours a section has, in order, and those of a manifold.
enum EnginePaint { kCasePaint, kBarrelPaint, kHeadPaint, kCoverPaint, kFittingPaint, kOpeningPaint, kEnginePaints };
enum ManifoldPaint { kTubePaint, kFlangePaint, kManifoldPaints };

struct EngineDrawing {
	struct Side { // a flat side of it, seen from `normal`
		std::vector<Point> points;
		Point normal;
		int paint = 0;
		Seen seen = Seen::kAlways;
	};
	Cell size;
	Point middle;                            // of its crankcase, in its box: what its setup doesn't move
	std::vector<std::vector<Point>> solids;  // corners of what is in the way of other parts, the crankcase first
	std::vector<Side> sides;                 // what is seen
	std::vector<Shaft> shafts;
	std::vector<Port> ports;
	std::vector<std::uint32_t> colors;       // as it is placed
};
// `form`: what it says of its drive, its engine_size, radial and service.
EngineDrawing draw_engine(const Shape &form, std::uint32_t setup);
EngineDrawing draw_manifold(const Shape &form, std::uint32_t setup);

} // namespace unp::building
