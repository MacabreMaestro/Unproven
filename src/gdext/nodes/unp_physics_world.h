#pragma once
// No Jolt here on purpose: Godot-facing headers stay light (pimpl).
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>

#include <godot_cpp/variant/dictionary.hpp>

#include <memory>
#include <vector>

namespace unp::physics {
class PhysicsWorld;
class CharacterController;
}

namespace unp::gdext {
using namespace godot;

class UnpTerrain;

// Scene node that owns one C++ Jolt world and steps it on Godot's physics tick.
class UnpPhysicsWorld : public Node3D {
	GDCLASS(UnpPhysicsWorld, Node3D)

public:
	UnpPhysicsWorld();
	~UnpPhysicsWorld() override;

	void _ready() override;
	void _physics_process(double delta) override;

	// --- Bodies (bootstrap-level API; structures/parts come later) ---
	void create_ground(const Vector3 &half_extents);
	// Fixed, invisible box (e.g. the boundary of the playable area). Returns the body id.
	int64_t add_static_box(const Vector3 &position, const Vector3 &half_extents);
	int64_t spawn_box(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation);
	Transform3D get_body_transform(int64_t body_id) const;
	// Dynamic box with a physical material (density kg/m^3, friction, restitution).
	int64_t spawn_block(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation,
			float density, float friction, float restitution);
	void remove_body(int64_t body_id);
	bool is_body_valid(int64_t body_id) const;
	// Static terrain collision from generated heights. Returns the body id (-1 on failure).
	int64_t add_terrain(const Ref<UnpTerrain> &terrain);

	// --- Queries ---
	// { hit: bool, body_id: int, position: Vector3, normal: Vector3, distance: float }
	Dictionary raycast(const Vector3 &from, const Vector3 &to, int64_t ignore_body_id) const;

	// --- Forces ---
	void apply_wind(const Vector3 &wind_velocity, float ground_height, float drag_scale);
	void apply_impulse(int64_t body_id, const Vector3 &impulse);

	// --- Characters (player movement; stepped with the world) ---
	int64_t create_character(const Vector3 &feet_position, float radius, float height);
	void set_character_input(int64_t handle, const Vector3 &horizontal_velocity, bool jump);
	Vector3 get_character_position(int64_t handle) const;
	void set_character_position(int64_t handle, const Vector3 &feet_position);
	Vector3 get_character_velocity(int64_t handle) const;
	bool is_character_on_ground(int64_t handle) const;

	// --- Rendering sync: writes every body's transform into a MultiMesh buffer in one call.
	// The MultiMesh must use TRANSFORM_3D; instance_count is resized to ids.size().
	void sync_multimesh(const Ref<MultiMesh> &multimesh, const PackedInt64Array &body_ids) const;

	// --- Stats ---
	int get_body_count() const;
	int get_active_body_count() const;
	double get_last_step_ms() const;

	// Pauses stepping without destroying the world.
	void set_simulating(bool simulating) { m_simulating = simulating; }
	bool is_simulating() const { return m_simulating; }

protected:
	static void _bind_methods();

private:
	void ensure_world();
	unp::physics::CharacterController *character(int64_t handle) const;
	std::unique_ptr<unp::physics::PhysicsWorld> m_world;
	// Declared after m_world so they are destroyed first (they reference it).
	std::vector<std::unique_ptr<unp::physics::CharacterController>> m_characters;
	bool m_simulating = true;
};

} // namespace unp::gdext
