#include <Jolt/Jolt.h> // must be first

#include "gdext/nodes/unp_physics_world.h"

#include "core/physics/character_controller.h"
#include "core/physics/physics_world.h"
#include "gdext/convert.h"
#include "gdext/resources/unp_terrain.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

namespace unp::gdext {

UnpPhysicsWorld::UnpPhysicsWorld() {
	// Step after game logic (players, storm) has set this tick's inputs and forces.
	set_physics_process_priority(100);
}
UnpPhysicsWorld::~UnpPhysicsWorld() = default; // defined here: PhysicsWorld is complete

void UnpPhysicsWorld::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create_ground", "half_extents"), &UnpPhysicsWorld::create_ground);
	ClassDB::bind_method(D_METHOD("spawn_box", "position", "half_extents", "rotation"), &UnpPhysicsWorld::spawn_box,
			DEFVAL(Quaternion()));
	ClassDB::bind_method(D_METHOD("get_body_transform", "body_id"), &UnpPhysicsWorld::get_body_transform);
	ClassDB::bind_method(D_METHOD("sync_multimesh", "multimesh", "body_ids"), &UnpPhysicsWorld::sync_multimesh);
	ClassDB::bind_method(D_METHOD("get_body_count"), &UnpPhysicsWorld::get_body_count);
	ClassDB::bind_method(D_METHOD("get_active_body_count"), &UnpPhysicsWorld::get_active_body_count);
	ClassDB::bind_method(D_METHOD("get_last_step_ms"), &UnpPhysicsWorld::get_last_step_ms);
	ClassDB::bind_method(D_METHOD("spawn_block", "position", "half_extents", "rotation", "density", "friction", "restitution"),
			&UnpPhysicsWorld::spawn_block);
	ClassDB::bind_method(D_METHOD("remove_body", "body_id"), &UnpPhysicsWorld::remove_body);
	ClassDB::bind_method(D_METHOD("is_body_valid", "body_id"), &UnpPhysicsWorld::is_body_valid);
	ClassDB::bind_method(D_METHOD("add_terrain", "terrain"), &UnpPhysicsWorld::add_terrain);
	ClassDB::bind_method(D_METHOD("add_static_box", "position", "half_extents"), &UnpPhysicsWorld::add_static_box);
	ClassDB::bind_method(D_METHOD("raycast", "from", "to", "ignore_body_id"), &UnpPhysicsWorld::raycast, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("apply_wind", "wind_velocity", "ground_height", "drag_scale"), &UnpPhysicsWorld::apply_wind,
			DEFVAL(0.0f), DEFVAL(1.0f));
	ClassDB::bind_method(D_METHOD("apply_impulse", "body_id", "impulse"), &UnpPhysicsWorld::apply_impulse);
	ClassDB::bind_method(D_METHOD("create_character", "feet_position", "radius", "height"), &UnpPhysicsWorld::create_character,
			DEFVAL(0.35f), DEFVAL(1.8f));
	ClassDB::bind_method(D_METHOD("set_character_input", "handle", "horizontal_velocity", "jump"), &UnpPhysicsWorld::set_character_input);
	ClassDB::bind_method(D_METHOD("get_character_position", "handle"), &UnpPhysicsWorld::get_character_position);
	ClassDB::bind_method(D_METHOD("set_character_position", "handle", "feet_position"), &UnpPhysicsWorld::set_character_position);
	ClassDB::bind_method(D_METHOD("get_character_velocity", "handle"), &UnpPhysicsWorld::get_character_velocity);
	ClassDB::bind_method(D_METHOD("is_character_on_ground", "handle"), &UnpPhysicsWorld::is_character_on_ground);
	ClassDB::bind_method(D_METHOD("set_simulating", "simulating"), &UnpPhysicsWorld::set_simulating);
	ClassDB::bind_method(D_METHOD("is_simulating"), &UnpPhysicsWorld::is_simulating);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "simulating"), "set_simulating", "is_simulating");
}

void UnpPhysicsWorld::ensure_world() {
	if (!m_world) {
		m_world = std::make_unique<unp::physics::PhysicsWorld>();
	}
}

void UnpPhysicsWorld::_ready() {
	if (Engine::get_singleton()->is_editor_hint()) {
		return; // never simulate inside the editor
	}
	ensure_world();
}

void UnpPhysicsWorld::_physics_process(double delta) {
	if (m_world && m_simulating) {
		for (const auto &c : m_characters) {
			c->update((float)delta);
		}
		m_world->step((float)delta);
	}
}

void UnpPhysicsWorld::create_ground(const Vector3 &half_extents) {
	ensure_world();
	m_world->create_static_box(JPH::RVec3(0, -half_extents.y, 0), to_jolt_vec3(half_extents));
	m_world->optimize_broad_phase();
}

int64_t UnpPhysicsWorld::spawn_box(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation) {
	ensure_world();
	const JPH::BodyID id = m_world->create_dynamic_box(
			to_jolt_rvec3(position), to_jolt_vec3(half_extents), to_jolt_quat(rotation));
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}

Transform3D UnpPhysicsWorld::get_body_transform(int64_t body_id) const {
	if (!m_world || body_id < 0) {
		return Transform3D();
	}
	const JPH::BodyID id((JPH::uint32)body_id);
	return Transform3D(Basis(to_godot(m_world->get_rotation(id))), to_godot(m_world->get_position(id)));
}

void UnpPhysicsWorld::sync_multimesh(const Ref<MultiMesh> &multimesh, const PackedInt64Array &body_ids) const {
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

namespace {
JPH::BodyID to_body_id(int64_t id) {
	return id < 0 ? JPH::BodyID() : JPH::BodyID((JPH::uint32)id);
}
int64_t from_body_id(const JPH::BodyID &id) {
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}
} // namespace

int64_t UnpPhysicsWorld::spawn_block(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation,
		float density, float friction, float restitution) {
	ensure_world();
	const unp::physics::BodyMaterial material{ density, friction, restitution };
	return from_body_id(m_world->create_dynamic_box(to_jolt_rvec3(position), to_jolt_vec3(half_extents),
			to_jolt_quat(rotation), material));
}

void UnpPhysicsWorld::remove_body(int64_t body_id) {
	if (m_world && body_id >= 0) {
		m_world->remove_body(to_body_id(body_id));
	}
}

bool UnpPhysicsWorld::is_body_valid(int64_t body_id) const {
	return m_world && body_id >= 0 && m_world->is_valid(to_body_id(body_id));
}

int64_t UnpPhysicsWorld::add_static_box(const Vector3 &position, const Vector3 &half_extents) {
	ensure_world();
	const JPH::BodyID id = m_world->create_static_box(to_jolt_rvec3(position), to_jolt_vec3(half_extents));
	ERR_FAIL_COND_V_MSG(id.IsInvalid(), -1, "add_static_box: Jolt rejected the box.");
	return from_body_id(id);
}

int64_t UnpPhysicsWorld::add_terrain(const Ref<UnpTerrain> &terrain) {
	ERR_FAIL_COND_V_MSG(terrain.is_null() || !terrain->is_generated(), -1, "add_terrain: terrain not generated.");
	ensure_world();
	const unp::worldgen::Heightmap &map = terrain->heightmap();
	const JPH::BodyID id = m_world->create_height_field(map.heights().data(), JPH::uint(map.sample_count()),
			map.cell_size(), JPH::RVec3(map.origin(), 0.0f, map.origin()));
	m_world->optimize_broad_phase();
	ERR_FAIL_COND_V_MSG(id.IsInvalid(), -1, "add_terrain: Jolt rejected the height field.");
	return from_body_id(id);
}

Dictionary UnpPhysicsWorld::raycast(const Vector3 &from, const Vector3 &to, int64_t ignore_body_id) const {
	Dictionary out;
	out["hit"] = false;
	if (!m_world) {
		return out;
	}
	const Vector3 delta = to - from;
	const unp::physics::RayHit hit = m_world->cast_ray(to_jolt_rvec3(from), to_jolt_vec3(delta),
			(float)delta.length(), to_body_id(ignore_body_id));
	if (!hit.hit) {
		return out;
	}
	out["hit"] = true;
	out["body_id"] = from_body_id(hit.body);
	out["position"] = to_godot(hit.position);
	out["normal"] = Vector3(hit.normal.GetX(), hit.normal.GetY(), hit.normal.GetZ());
	out["distance"] = hit.distance;
	return out;
}

void UnpPhysicsWorld::apply_wind(const Vector3 &wind_velocity, float ground_height, float drag_scale) {
	if (m_world) {
		m_world->apply_wind(to_jolt_vec3(wind_velocity), ground_height, drag_scale);
	}
}

void UnpPhysicsWorld::apply_impulse(int64_t body_id, const Vector3 &impulse) {
	if (m_world && body_id >= 0) {
		m_world->apply_impulse(to_body_id(body_id), to_jolt_vec3(impulse));
	}
}

unp::physics::CharacterController *UnpPhysicsWorld::character(int64_t handle) const {
	if (handle < 0 || handle >= (int64_t)m_characters.size()) {
		return nullptr;
	}
	return m_characters[(size_t)handle].get();
}

int64_t UnpPhysicsWorld::create_character(const Vector3 &feet_position, float radius, float height) {
	ensure_world();
	unp::physics::CharacterSettings settings;
	settings.radius = radius;
	settings.height = height;
	m_characters.push_back(std::make_unique<unp::physics::CharacterController>(*m_world, to_jolt_rvec3(feet_position), settings));
	return (int64_t)m_characters.size() - 1;
}

void UnpPhysicsWorld::set_character_input(int64_t handle, const Vector3 &horizontal_velocity, bool jump) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "set_character_input: invalid character handle.");
	c->set_input(to_jolt_vec3(horizontal_velocity), jump);
}

Vector3 UnpPhysicsWorld::get_character_position(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, Vector3(), "get_character_position: invalid character handle.");
	return to_godot(c->get_feet_position());
}

void UnpPhysicsWorld::set_character_position(int64_t handle, const Vector3 &feet_position) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "set_character_position: invalid character handle.");
	c->set_feet_position(to_jolt_rvec3(feet_position));
}

Vector3 UnpPhysicsWorld::get_character_velocity(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, Vector3(), "get_character_velocity: invalid character handle.");
	const JPH::Vec3 v = c->get_velocity();
	return Vector3(v.GetX(), v.GetY(), v.GetZ());
}

bool UnpPhysicsWorld::is_character_on_ground(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_on_ground: invalid character handle.");
	return c->is_on_ground();
}

int UnpPhysicsWorld::get_body_count() const {
	return m_world ? (int)m_world->get_body_count() : 0;
}

int UnpPhysicsWorld::get_active_body_count() const {
	return m_world ? (int)m_world->get_active_body_count() : 0;
}

double UnpPhysicsWorld::get_last_step_ms() const {
	return m_world ? m_world->get_last_step_ms() : 0.0;
}

} // namespace unp::gdext
