#pragma once
// Something that moves in water, as the water notices it: how long and wide it is from above, how
// deep it is in, and how it moves. The same for people, animals, blocks, vehicles and ships: what the
// water does about it (WaterMotion) goes by these numbers alone.
#include <Jolt/Jolt.h>

#include <algorithm>
#include <cmath>

namespace unp::physics {

struct WaterMover {
	JPH::uint32 id = 0;                         // the same from step to step
	JPH::RVec3 middle = JPH::RVec3::sZero();
	JPH::Vec3 along = JPH::Vec3::sAxisX();      // level, the way it is longest
	float half_along = 0, half_across = 0, half_high = 0; // metres
	JPH::Vec3 velocity = JPH::Vec3::sZero();
	double x = 0, z = 0;                        // its middle on the map
	double level = 0;                           // of the water there
	double above = 0;                           // metres its middle is above it
	JPH::Vec3 flow = JPH::Vec3::sZero();        // of the water, east and south, m/s

	// From a box around it: its axes (unit vectors) and half its size along each.
	void set_box(const JPH::Vec3 (&axes)[3], const float (&half)[3], JPH::Vec3Arg up) {
		float longest = -1.0f;
		for (int i = 0; i < 3; ++i) {
			const JPH::Vec3 level_axis = axes[i] - up * axes[i].Dot(up);
			const float length = level_axis.Length();
			if (length * half[i] > longest && length > 1e-3f) {
				longest = length * half[i];
				along = level_axis / length;
			}
		}
		const JPH::Vec3 across = up.Cross(along);
		half_along = half_across = half_high = 0.0f;
		for (int i = 0; i < 3; ++i) {
			half_along += std::fabs(axes[i].Dot(along)) * half[i];
			half_across += std::fabs(axes[i].Dot(across)) * half[i];
			half_high += std::fabs(axes[i].Dot(up)) * half[i];
		}
	}
	bool touches() const { return above < half_high && above > -half_high - 3.0 * double(std::max(half_across, 1.0f)); }
};

} // namespace unp::physics
