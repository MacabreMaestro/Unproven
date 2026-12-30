#pragma once
// Where the water's edge is around a place: for the sounds of waves, rivers and lakes, which come
// from there (project/scenes/world/nature_sounds.gd).

#include <vector>

namespace unp {
class GroundSource;
}

namespace unp::worldgen {

struct Waterside {
	enum Kind { kSea, kLake, kRiver };
	Kind kind;
	double x, z;        // world metres: the edge itself
	float level;        // altitude of the water there (the sea at rest)
	float out_x, out_z; // the way from the land to the water, 1 long
	float speed;        // of a river, m/s
	bool arctic;        // a river that only runs in summer
};

// Looks along `ways` directions, as far as `reach` metres: the nearest edge of each kind of water in
// each. The steps grow with the distance, so a narrow river far off may be missed. A place in the
// water finds its own edges too. Takes a few milliseconds; may be called from any thread.
std::vector<Waterside> find_waterside(const GroundSource &ground, double x, double z, float reach, int ways);

} // namespace unp::worldgen
