#include <Jolt/Jolt.h> // must be first

#include "gdext/nodes/bg_physics_world.h"

#include "core/physics/physics_world.h"
#include "gdext/convert.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/class_db.hpp>

namespace bg::gdext {

BGPhysicsWorld::BGPhysicsWorld() = default;
BGPhysicsWorld::~BGPhysicsWorld() = default; // defined here: PhysicsWorld is complete

void BGPhysicsWorld::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create_ground", "half_extents"), &BGPhysicsWorld::create_ground);
	ClassDB::bind_method(D_METHOD("spawn_box", "position", "half_extents"), &BGPhysicsWorld::spawn_box);
	ClassDB::bind_method(D_METHOD("get_body_transform", "body_id"), &BGPhysicsWorld::get_body_transform);
	ClassDB::bind_method(D_METHOD("get_body_count"), &BGPhysicsWorld::get_body_count);
}

void BGPhysicsWorld::ensure_world() {
	if (!m_world) {
		m_world = std::make_unique<bg::physics::PhysicsWorld>();
	}
}

void BGPhysicsWorld::_ready() {
	if (Engine::get_singleton()->is_editor_hint()) {
		return; // never simulate inside the editor
	}
	ensure_world();
}

void BGPhysicsWorld::_physics_process(double delta) {
	if (m_world) {
		m_world->step((float)delta);
	}
}

void BGPhysicsWorld::create_ground(const Vector3 &half_extents) {
	ensure_world();
	m_world->create_static_box(JPH::RVec3(0, -half_extents.y, 0), to_jolt_vec3(half_extents));
	m_world->optimize_broad_phase();
}

int64_t BGPhysicsWorld::spawn_box(const Vector3 &position, const Vector3 &half_extents) {
	ensure_world();
	const JPH::BodyID id = m_world->create_dynamic_box(to_jolt_rvec3(position), to_jolt_vec3(half_extents));
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}

Transform3D BGPhysicsWorld::get_body_transform(int64_t body_id) const {
	if (!m_world || body_id < 0) {
		return Transform3D();
	}
	const JPH::BodyID id((JPH::uint32)body_id);
	return Transform3D(Basis(to_godot(m_world->get_rotation(id))), to_godot(m_world->get_position(id)));
}

int BGPhysicsWorld::get_body_count() const {
	return m_world ? (int)m_world->get_body_count() : 0;
}

} // namespace bg::gdext
