#pragma once
// The ground as physics and gameplay need it: solid, seamless, with a height at every point.
// Coordinates are metres from the centre of the world (doubles: worlds are up to 1,000 km wide).
// The ground is flat triangles on a grid of kGroundCell metres, each square split from (x, z) to
// (x + 1, z + 1), the same way for collision, height queries and the mesh, so what you see is what
// you stand on.

#include <cstdint>

namespace unp {

// Metres between the corners of the ground's triangles: a power of two (TerrainStreamer::kFinest).
// Large on purpose: the world is made of facets one can see.
constexpr int kGroundCell = 4;

// Water that isn't the sea: a lake or a river.
struct InlandWater {
	double level = 0.0;                  // altitude of its surface
	float flow_x = 0.0f, flow_z = 0.0f;  // m/s
	bool river = false;                  // else a lake
	bool arctic_river = false;           // these only run in summer
	bool oasis = false;                  // a muddy puddle in the desert
};

// What the ground is made of, as shares of it.
struct GroundMix {
	float hard = 1.0f; // rock, and whatever isn't ground at all
	float soil = 0.0f, sand = 0.0f, snow = 0.0f, mud = 0.0f, ice = 0.0f;
};

class GroundSource {
public:
	virtual ~GroundSource() = default;
	// Heights of the corners: out[j * count + i] is the point (x0 + i * kGroundCell, z0 + j * kGroundCell).
	// x0 and z0 are multiples of kGroundCell.
	virtual void heights(std::int64_t x0, std::int64_t z0, int count, float *out) const = 0;
	// Height anywhere, on the triangles.
	float height(double x, double z) const;
	// The same within one square: its corners (0,0) (1,0) (0,1) (1,1), and the place in it, 0..1.
	static float on_triangles(const float (&h)[4], float tx, float tz) {
		return tx >= tz ? h[0] + (h[1] - h[0]) * tx + (h[3] - h[1]) * tz : h[0] + (h[3] - h[2]) * tx + (h[2] - h[0]) * tz;
	}
	// False where there is certainly no sea, even below sea level (nothing is drawn there, so
	// nothing should swim there either).
	virtual bool sea_possible(double x, double z) const { return true; }
	// Lakes and rivers: false if there is none here. The ground may still stand above its surface.
	virtual GroundMix mix(double x, double z) const { return {}; }
	virtual bool inland_water(double x, double z, InlandWater &out) const { return false; }
};

} // namespace unp
