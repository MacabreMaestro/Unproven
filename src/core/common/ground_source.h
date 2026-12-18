#pragma once
// The ground as physics and gameplay need it: solid, seamless, with a height at every point.
// Coordinates are metres from the centre of the world (doubles: worlds are up to 1,000 km wide).
// Between whole metres the ground is flat triangles, split from (x, z) to (x + 1, z + 1), the same
// way for collision, height queries and the mesh, so what you see is what you stand on.

#include <cstdint>

namespace unp {

class GroundSource {
public:
	virtual ~GroundSource() = default;
	// Heights at whole metres: out[j * count + i] is the point (x0 + i, z0 + j).
	virtual void heights(std::int64_t x0, std::int64_t z0, int count, float *out) const = 0;
	// Height anywhere, on the triangles between whole metres.
	float height(double x, double z) const;
	// False where there is certainly no sea, even below sea level (nothing is drawn there, so
	// nothing should swim there either).
	virtual bool sea_possible(double x, double z) const { return true; }
};

} // namespace unp
