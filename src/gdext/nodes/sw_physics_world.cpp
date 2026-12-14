#include <Jolt/Jolt.h> // must be first

#include "gdext/nodes/sw_physics_world.h"

#include "core/physics/physics_world.h"
#include "gdext/convert.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

namespace sw::gdext {

SWPhysicsWorld::SWPhysicsWorld() = default;
SWPhysicsWorld::~SWPhysicsWorld() = default; // defined here: PhysicsWorld is complete

void SWPhysicsWorld::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create_ground", "half_extents"), &SWPhysicsWorld::create_ground);
	ClassDB::bind_method(D_METHOD("spawn_box", "position", "half_extents", "rotation"), &SWPhysicsWorld::spawn_box,
			DEFVAL(Quaternion()));
	ClassDB::bind_method(D_METHOD("get_body_transform", "body_id"), &SWPhysicsWorld::get_body_transform);
	ClassDB::bind_method(D_METHOD("sync_multimesh", "multimesh", "body_ids"), &SWPhysicsWorld::sync_multimesh);
	ClassDB::bind_method(D_METHOD("get_body_count"), &SWPhysicsWorld::get_body_count);
	ClassDB::bind_method(D_METHOD("get_active_body_count"), &SWPhysicsWorld::get_active_body_count);
	ClassDB::bind_method(D_METHOD("get_last_step_ms"), &SWPhysicsWorld::get_last_step_ms);
	ClassDB::bind_method(D_METHOD("set_simulating", "simulating"), &SWPhysicsWorld::set_simulating);
	ClassDB::bind_method(D_METHOD("is_simulating"), &SWPhysicsWorld::is_simulating);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "simulating"), "set_simulating", "is_simulating");
}

void SWPhysicsWorld::ensure_world() {
	if (!m_world) {
		m_world = std::make_unique<sw::physics::PhysicsWorld>();
	}
}

void SWPhysicsWorld::_ready() {
	if (Engine::get_singleton()->is_editor_hint()) {
		return; // never simulate inside the editor
	}
	ensure_world();
}

void SWPhysicsWorld::_physics_process(double delta) {
	if (m_world && m_simulating) {
		m_world->step((float)delta);
	}
}

void SWPhysicsWorld::create_ground(const Vector3 &half_extents) {
	ensure_world();
	m_world->create_static_box(JPH::RVec3(0, -half_extents.y, 0), to_jolt_vec3(half_extents));
	m_world->optimize_broad_phase();
}

int64_t SWPhysicsWorld::spawn_box(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation) {
	ensure_world();
	const JPH::BodyID id = m_world->create_dynamic_box(
			to_jolt_rvec3(position), to_jolt_vec3(half_extents), to_jolt_quat(rotation));
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}

Transform3D SWPhysicsWorld::get_body_transform(int64_t body_id) const {
	if (!m_world || body_id < 0) {
		return Transform3D();
	}
	const JPH::BodyID id((JPH::uint32)body_id);
	return Transform3D(Basis(to_godot(m_world->get_rotation(id))), to_godot(m_world->get_position(id)));
}

void SWPhysicsWorld::sync_multimesh(const Ref<MultiMesh> &multimesh, const PackedInt64Array &body_ids) const {
	if (!m_world || multimesh.is_null()) {
		return;
	}
	const int64_t count = body_ids.size();
	if (multimesh->get_instance_count() != count) {
		multimesh->set_instance_count((int32_t)count);
	}
	// Godot's TRANSFORM_3D buffer layout: 12 floats per instance, the 3x4 matrix row by row
	// (basis.x.r, basis.y.r, basis.z.r, origin.r) for r = x, y, z.
	PackedFloat32Array buffer;
	buffer.resize(count * 12);
	float *out = buffer.ptrw();
	const int64_t *ids = body_ids.ptr();
	for (int64_t i = 0; i < count; ++i) {
		const JPH::RMat44 m = m_world->get_world_transform(JPH::BodyID((JPH::uint32)ids[i]));
		const JPH::RVec3 t = m.GetTranslation();
		const JPH::Vec3 axes[3] = { m.GetColumn3(0), m.GetColumn3(1), m.GetColumn3(2) };
		float *row = out + i * 12;
		for (int r = 0; r < 3; ++r) {
			row[r * 4 + 0] = axes[0][r];
			row[r * 4 + 1] = axes[1][r];
			row[r * 4 + 2] = axes[2][r];
			row[r * 4 + 3] = (float)t[r];
		}
	}
	multimesh->set_buffer(buffer);
}

int SWPhysicsWorld::get_body_count() const {
	return m_world ? (int)m_world->get_body_count() : 0;
}

int SWPhysicsWorld::get_active_body_count() const {
	return m_world ? (int)m_world->get_active_body_count() : 0;
}

double SWPhysicsWorld::get_last_step_ms() const {
	return m_world ? m_world->get_last_step_ms() : 0.0;
}

} // namespace sw::gdext
