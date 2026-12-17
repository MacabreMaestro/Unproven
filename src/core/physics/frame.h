#pragma once
// Between the planet (core/common/planet.h) and Jolt. A physics world is a Chart: Jolt's
// coordinates are positions around its anchor, with the planet's centre straight below it.
#include <Jolt/Jolt.h>

#include <Jolt/Math/Quat.h>
#include <Jolt/Math/Real.h>

#include "core/common/planet.h"

namespace unp::physics {

inline Vec3d to_planet(JPH::RVec3Arg v) { return { double(v.GetX()), double(v.GetY()), double(v.GetZ()) }; }
inline JPH::RVec3 to_jolt(const Vec3d &v) { return JPH::RVec3(JPH::Real(v.x), JPH::Real(v.y), JPH::Real(v.z)); }
inline JPH::Vec3 to_jolt_direction(const Vec3d &v) { return JPH::Vec3(float(v.x), float(v.y), float(v.z)); }

inline JPH::Vec3 up_at(JPH::RVec3Arg v) { return to_jolt_direction(Chart::up(to_planet(v))); }
// Turns directions at the anchor into the same directions at `v`: +y becomes up there.
inline JPH::Quat upright_at(JPH::RVec3Arg v) {
	const Upright q(Chart::up(to_planet(v)));
	return JPH::Quat(float(q.x), float(q.y), float(q.z), float(q.w)).Normalized();
}
// Pull of the planet, 9.81 m/s^2 at sea level.
inline JPH::Vec3 gravity_at(JPH::RVec3Arg v) {
	const Vec3d from_centre{ double(v.GetX()), double(v.GetY()) + kPlanetRadius, double(v.GetZ()) };
	const double r = from_centre.length();
	return to_jolt_direction(from_centre * (-9.81 * kPlanetRadius * kPlanetRadius / (r * r * r)));
}

// The same place and direction seen from another chart. `turned`: the target is a copy of the
// place on the other side of the map's edge, where directions are reversed (worldgen/net.h).
struct Move {
	JPH::RVec3 position;
	JPH::Quat turn; // apply to rotations and velocities
};
inline Move move_between(const Chart &from, const Chart &to, JPH::RVec3Arg v) {
	const JPH::RVec3 there = to_jolt(to.position(from.place(to_planet(v))));
	return { there, (upright_at(there) * upright_at(v).Conjugated()).Normalized() };
}

} // namespace unp::physics
