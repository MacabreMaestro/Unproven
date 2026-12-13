#pragma once
// No Jolt here on purpose: Godot-facing headers stay light (pimpl).
#include <godot_cpp/classes/node3d.hpp>

#include <memory>

namespace bg::physics {
class PhysicsWorld;
}

namespace bg::gdext {
using namespace godot;

// Scene node that owns one C++ Jolt world and steps it on Godot's physics tick.
class BGPhysicsWorld : public Node3D {
	GDCLASS(BGPhysicsWorld, Node3D)

public:
	BGPhysicsWorld();
	~BGPhysicsWorld() override;

	void _ready() override;
	void _physics_process(double delta) override;

	// --- API bound to GDScript (test/bootstrap level; real game API comes later) ---
	void create_ground(const Vector3 &half_extents);
	int64_t spawn_box(const Vector3 &position, const Vector3 &half_extents);
	Transform3D get_body_transform(int64_t body_id) const;
	int get_body_count() const;

protected:
	static void _bind_methods();

private:
	void ensure_world();
	std::unique_ptr<bg::physics::PhysicsWorld> m_world;
};

} // namespace bg::gdext
