#pragma once
// Include only from .cpp files that already included <Jolt/Jolt.h> first.
#include <Jolt/Jolt.h>

#include <godot_cpp/variant/quaternion.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace unp::gdext {

// Positions are converted by UnpPhysicsWorld, which knows the scene's origin.

inline godot::Quaternion to_godot(JPH::QuatArg q) {
	return godot::Quaternion(q.GetX(), q.GetY(), q.GetZ(), q.GetW());
}
inline JPH::Vec3 to_jolt_vec3(const godot::Vector3 &v) { return JPH::Vec3(v.x, v.y, v.z); }
// Normalized; a zero quaternion (Godot's Quaternion() default is identity, but guard anyway) maps to identity.
inline JPH::Quat to_jolt_quat(const godot::Quaternion &q) {
	const JPH::Quat j((float)q.x, (float)q.y, (float)q.z, (float)q.w);
	return j.LengthSq() > 1.0e-12f ? j.Normalized() : JPH::Quat::sIdentity();
}

} // namespace unp::gdext
