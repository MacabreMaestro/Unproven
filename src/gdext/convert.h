#pragma once
// Include only from .cpp files that already included <Jolt/Jolt.h> first.
#include <Jolt/Jolt.h>

#include <godot_cpp/variant/quaternion.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace bg::gdext {

inline godot::Vector3 to_godot(JPH::RVec3Arg v) {
	return godot::Vector3((real_t)v.GetX(), (real_t)v.GetY(), (real_t)v.GetZ());
}
inline godot::Quaternion to_godot(JPH::QuatArg q) {
	return godot::Quaternion(q.GetX(), q.GetY(), q.GetZ(), q.GetW());
}
inline JPH::Vec3 to_jolt_vec3(const godot::Vector3 &v) { return JPH::Vec3(v.x, v.y, v.z); }
inline JPH::RVec3 to_jolt_rvec3(const godot::Vector3 &v) { return JPH::RVec3(v.x, v.y, v.z); }

} // namespace bg::gdext
