#pragma once
// No Jolt here on purpose: Godot-facing headers stay light (pimpl).
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>

#include <godot_cpp/variant/dictionary.hpp>

#include <memory>
#include <vector>

namespace unp {
class GroundSource;
}
namespace unp::physics {
class PhysicsWorld;
class CharacterController;
}

namespace unp::gdext {
using namespace godot;

class UnpWorldSurface;

// Scene node that owns one C++ Jolt world and steps it on Godot's physics tick.
//
// Two kinds of position. The simulation works in world metres (64-bit, from the centre of the
// map), so everything is exact anywhere on a 1,000 km world and the same for every player.
// Godot draws with 32-bit numbers, which are only exact near zero, so the scene is the world seen
// from a movable origin: scene position = world position - origin. Every method here takes and
// returns scene positions. Use to_world() / from_world() for anything stored or sent.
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

	// --- Ground and origin ---
	// The world's ground; with `sea`, water at height 0. Collision exists only around things.
	void set_ground(const Ref<UnpWorldSurface> &surface, bool sea);
	// Height of the ground below or above a scene position.
	double get_ground_height(const Vector3 &position) const;
	// Whole metres. Moves the scene, not the world: nodes placed by hand must be shifted along.
	void set_origin(int64_t x, int64_t z);
	int64_t get_origin_x() const { return m_origin_x; }
	int64_t get_origin_z() const { return m_origin_z; }
	// [x, y, z] in world metres.
	PackedFloat64Array to_world(const Vector3 &position) const;
	Vector3 from_world(double x, double y, double z) const;

	// --- Queries ---
	// { hit: bool, body_id: int, position: Vector3, normal: Vector3, distance: float }
	Dictionary raycast(const Vector3 &from, const Vector3 &to, int64_t ignore_body_id) const;

	// --- Forces ---
	void apply_wind(const Vector3 &wind_velocity, float drag_scale);
	void apply_impulse(int64_t body_id, const Vector3 &impulse);

	// --- Characters (player movement; stepped with the world) ---
	int64_t create_character(const Vector3 &feet_position, float radius, float height);
	void set_character_input(int64_t handle, const Vector3 &horizontal_velocity, bool jump, bool rise);
	Vector3 get_character_position(int64_t handle) const;
	void set_character_position(int64_t handle, const Vector3 &feet_position);
	Vector3 get_character_velocity(int64_t handle) const;
	bool is_character_on_ground(int64_t handle) const;
	bool is_character_swimming(int64_t handle) const;

	// --- Rendering sync: writes every body's transform into a MultiMesh buffer in one call.
	// The MultiMesh must use TRANSFORM_3D; its instance_count grows as needed. With
	// max_distance > 0, bodies further than that from `camera` are left out and the rest sink
	// with the curvature of the world, like the ground does.
	void sync_multimesh(const Ref<MultiMesh> &multimesh, const PackedInt64Array &body_ids, const Vector3 &camera,
			float max_distance) const;

	// --- Stats ---
	int get_body_count() const;
	int get_active_body_count() const;
	int get_ground_tile_count() const;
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
	std::shared_ptr<const unp::GroundSource> m_ground;
	int64_t m_origin_x = 0;
	int64_t m_origin_z = 0;
	bool m_simulating = true;
};

} // namespace unp::gdext
