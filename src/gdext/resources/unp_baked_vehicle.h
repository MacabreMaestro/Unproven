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
// shape for each of its bodies, all in the build's frame. Body 0 is the vehicle itself; the others
// are what turns on its servos and hinges, each on the one it is built on.
class UnpBakedVehicle : public RefCounted {
	GDCLASS(UnpBakedVehicle, RefCounted)

public:
	struct Body {
		unp::building::BodyPlan plan;
		unp::building::Mesh mesh;
		JPH::RefConst<JPH::Shape> shape; // null: nothing solid, its weight is on the body it is on
		int solids = 0;
		float mass = 0.0f;
	};
	void bake(const unp::building::Build &build, double density);
	const std::vector<Body> &bodies() const { return m_bodies; }

	int get_body_count() const { return int(m_bodies.size()); }
	// {kind: &"main", &"servo" or &"hinge", parent, hinge, axis, low, high, large, primary, key, mass,
	//  solids (0: nothing solid), parts}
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
