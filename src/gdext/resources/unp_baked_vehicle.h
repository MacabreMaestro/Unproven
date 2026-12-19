#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/Shape/Shape.h>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>

#include "core/building/build.h"

#include <vector>

namespace unp::gdext {
using namespace godot;

// What a build becomes in the world (UnpBuild.bake(), on any thread): one mesh and one collision
// shape for each of its bodies, all in the build's frame. Body 0 is the vehicle itself. The others
// are what turns on its pivots (bodies of their own), and what turns on rotors, which is only seen:
// it has no collision shape and its weight is on the body it sits on.
class UnpBakedVehicle : public RefCounted {
	GDCLASS(UnpBakedVehicle, RefCounted)

public:
	struct Body {
		unp::building::BodyPlan plan;
		unp::building::Mesh mesh;
		JPH::RefConst<JPH::Shape> shape; // null: only seen
		int solids = 0;
		float mass = 0.0f;
	};
	void bake(const unp::building::Build &build, double density);
	const std::vector<Body> &bodies() const { return m_bodies; }

	int get_body_count() const { return int(m_bodies.size()); }
	// {kind: &"main", &"pivot" or &"rotor", parent, hinge, axis, mass, solids (0: only seen), parts}
	Dictionary get_body(int body) const;
	Array get_mesh(int body) const;          // for ArrayMesh
	Array get_collider_mesh(int body) const; // the same for what the physics has
	AABB get_bounds() const { return m_bounds; } // of all of it

protected:
	static void _bind_methods();

private:
	std::vector<Body> m_bodies;
	AABB m_bounds;
};

} // namespace unp::gdext
