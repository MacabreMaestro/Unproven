#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/Shape/Shape.h>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include "core/building/build.h"
#include "core/building/drive_plan.h"

#include <memory>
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
		unp::building::Mesh mesh, glass, dark; // glass: its panes, drawn apart (see-through); dark: those of hidden spaces' walls
		JPH::RefConst<JPH::Shape> shape; // null: nothing solid
		int solids = 0;
		float mass = 0.0f;
		// Turns on its joint but touches nothing: a secondary body, or one with nothing solid. Its
		// weight is spread over the box of its parts (metres, in the build's frame). Not computed are
		// its collision shapes: it has none. A loose body with nothing solid instead goes with the
		// body it is on, which carries its weight.
		bool ghost = false;
		JPH::Vec3 middle = JPH::Vec3::sZero(), half = JPH::Vec3::sZero();
	};
	// `filling` (may be null): what its spaces become (Filling, build.h).
	void bake(const unp::building::Build &build, const unp::building::Filling *filling);
	const std::vector<Body> &bodies() const { return m_bodies; }

	int get_body_count() const { return int(m_bodies.size()); }
	// {kind: &"main", &"servo" or &"hinge", parent, hinge, axis, low, high, large, primary, key, mass,
	//  solids (0: nothing solid, no collision shape), ghost, parts}
	Dictionary get_body(int body) const;
	// What its machines make together (drive_info.h), with the settings of its parts; {} if it has none.
	Dictionary get_drive(const Dictionary &settings) const;
	const unp::building::DrivePlan &drive() const { return m_drive; }
	// What the game draws apart from the hull, since it moves on it (Piece::apart): [{at, turn, shape, body,
	// low (metres: where its meshes begin), mesh (what turns or goes up and down with the wheels), springs
	// (an axle's, at its -x end and its +x end), middle and axis (what it turns about: of an axle along it,
	// toward its +x end)}], one for each wheel, axle and driver's seat.
	Array get_apart() const;
	Array get_mesh(int body) const;          // for ArrayMesh
	PackedInt32Array get_far_indices(int body) const; // of get_mesh() as seen from far away, without small details; empty: the same
	Array get_glass_mesh(int body) const;    // the same for its glass ([] if it has none)
	Array get_dark_glass_mesh(int body) const; // its glass that isn't seen through: in the walls of hidden spaces
	Array get_collider_mesh(int body) const; // the same for what the physics has
	AABB get_bounds() const { return m_bounds; } // of all of it
	// The low corners of parts that stand in hidden spaces: not drawn, nor what they show besides.
	TypedArray<Vector3i> get_hidden() const;
	int get_filled() const { return m_filled; } // spaces made solid
	// Its closed spaces, where no water gets to (DrySpaces).
	void set_dry(unp::DrySpaces spaces) { m_dry = std::make_shared<const unp::DrySpaces>(std::move(spaces)); }
	const std::shared_ptr<const unp::DrySpaces> &dry() const { return m_dry; }
	// {low, size (metres), images (one for each layer along z, for an ImageTexture3D)}, {} if it has none.
	Dictionary get_dry_spaces() const;

protected:
	static void _bind_methods();

private:
	std::vector<Body> m_bodies;
	AABB m_bounds;
	std::vector<unp::building::Cell> m_hidden;
	int m_filled = 0;
	std::shared_ptr<const unp::DrySpaces> m_dry;
	unp::building::DrivePlan m_drive;
	struct Apart {
		unp::building::Spot spot;
		int shape = 0, body = 0;
		unp::building::Cell key; // Build::key_of()
		unp::building::Mesh mesh, springs[2];
		unp::building::Point middle, axis; // metres
	};
	std::vector<Apart> m_apart;
};

} // namespace unp::gdext
