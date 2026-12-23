#pragma once
// The bottom of the sea. It falls away from every coast the way the Earth's does: a shelf some
// 100 to 150 m deep, after about five kilometres a slope down to 3,500 m, and plains about
// 4,000 m deep. The rate is the same on every world, so on small ones, where no place is far from land,
// the sea is only a few hundred metres deep, and what belongs to the deep is missing there.
//
// On it: steps where harder layers of rock come out, canyons cut into the shelf and its edge,
// trenches in the deep, hills, and reefs of bare rock with caves through them.
// Everything follows from the seed and the place.

#include "core/worldgen/noise.h"

#include <cstdint>
#include <vector>

namespace unp::worldgen {

// Depth (negative, metres) this far out from a coast, without any detail.
float sea_floor(float metres_out);

// A reef with a cave through it: a hill of rock on the sea floor, cut by a winding passage, with
// a roof of rock over it. The ground is only a height at every place, so the passage is a cut in
// it and the roof a body of its own (roof()).
struct SeaCave {
	double x, z;            // the middle
	float way_x, way_z;     // along the passage, a unit vector
	float radius;           // of the reef, metres
	float tall;             // how high it stands over the sea floor
	float half;             // half the passage's width in the middle
	float room;             // height of the passage in the middle
	float bend;             // metres it swings to the sides
	float base;             // height of the sea floor there
	bool through;           // open at both ends, or ending in a chamber
};

class SeaFloor {
public:
	SeaFloor() = default;
	SeaFloor(std::uint64_t world_seed, double side_metres);

	struct Shaped {
		float height;
		float rock; // 0..1, bare rock
	};
	// The floor at a place on the net (-0.5..0.5), `out` metres from the coast, given its plain
	// height there.
	Shaped shape(double u, double v, float out, float height) const;

	// The reef whose hill covers a place, if any. `floor` gives the height of the sea floor without
	// reefs; it is asked only where a reef may stand.
	template <typename Floor>
	bool cave_near(double x, double z, const Floor &floor, SeaCave &cave) const {
		return place(x, z, cave) && settle(floor, cave);
	}
	// The reef of one square of kCaveCell metres, before it is known what it stands on (settle()).
	bool cave_in(int cx, int cz, SeaCave &cave) const;
	// Fits a reef to the depth there. False if none can stand there.
	template <typename Floor>
	bool settle(const Floor &floor, SeaCave &cave) const {
		cave.base = floor(cave.x, cave.z);
		// Where the sea is shallow enough for some light and deep enough to hold a reef.
		if (cave.base > -18.0f || cave.base < -110.0f) {
			return false;
		}
		cave.tall = cave.tall < -cave.base - 8.0f ? cave.tall : -cave.base - 8.0f;
		cave.room = cave.room < 0.55f * cave.tall ? cave.room : 0.55f * cave.tall;
		return true;
	}
	// The ground with a reef on it.
	static float with_reef(const SeaCave &cave, double x, double z, float ground, float &rock);

	// The roof of a cave: a closed, low-poly body. Places from the cave's middle (x, height above
	// the sea, z). `hulls`: the same in convex pieces of 8 points each, for collision.
	struct Roof {
		std::vector<float> triangles; // x, y, z for each corner
		std::vector<float> hulls;     // x, y, z for each of 8 points
	};
	static Roof roof(const SeaCave &cave);

	static constexpr double kCaveCell = 1500.0; // metres: at most one reef in each such square
	static constexpr float kLargestReef = 150.0f;

private:
	bool place(double x, double z, SeaCave &cave) const;
	std::uint32_t m_seed = 0;
	double m_size = 1.0;
	int m_edge = 2, m_step_kind = 2, m_step_wave = 2, m_canyon = 2, m_canyon_there = 2, m_gully = 2, m_hill = 2, m_swell = 2, m_trench = 2, m_trench_there = 2;
};

} // namespace unp::worldgen
