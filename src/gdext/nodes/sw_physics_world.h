#pragma once
// No Jolt here on purpose: Godot-facing headers stay light (pimpl).
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>

#include <memory>

namespace sw::physics {
class PhysicsWorld;
}

namespace sw::gdext {
using namespace godot;

// Scene node that owns one C++ Jolt world and steps it on Godot's physics tick.
class SWPhysicsWorld : public Node3D {
	GDCLASS(SWPhysicsWorld, Node3D)

public:
	SWPhysicsWorld();
	~SWPhysicsWorld() override;

	void _ready() override;
	void _physics_process(double delta) override;

	// --- Bodies (bootstrap-level API; structures/parts come later) ---
	void create_ground(const Vector3 &half_extents);
	int64_t spawn_box(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation);
	Transform3D get_body_transform(int64_t body_id) const;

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
	std::unique_ptr<sw::physics::PhysicsWorld> m_world;
	bool m_simulating = true;
};

} // namespace sw::gdext
