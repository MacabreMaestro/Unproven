#pragma once
// A body of smooth shapes for GDScript (see core/shape/body_shape.h): HumanBody adds its shapes,
// build() gives the arrays of one closed, skinned, low-poly mesh.
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "core/shape/body_shape.h"

namespace unp::gdext {
using namespace godot;

class UnpBodyShape : public RefCounted {
	GDCLASS(UnpBodyShape, RefCounted)

public:
	// Round cones: from `a` (radius `ra`) to `b` (radius `rb`). Ellipsoids: `axes` holds the three
	// half axes as its columns (they should be square to each other). `blend`: metres over which a
	// shape melts into what is already there (or is cut out of it). Joined shapes move with `bone`;
	// paint shapes mark `paint` on what is inside them (the last one counts).
	void join_cone(const Vector3 &a, const Vector3 &b, double ra, double rb, int bone, double blend);
	void join_ellipsoid(const Vector3 &centre, const Basis &axes, int bone, double blend);
	void cut_cone(const Vector3 &a, const Vector3 &b, double ra, double rb, double blend);
	void cut_ellipsoid(const Vector3 &centre, const Basis &axes, double blend);
	void paint_cone(const Vector3 &a, const Vector3 &b, double ra, double rb, int paint);
	void paint_ellipsoid(const Vector3 &centre, const Basis &axes, int paint);
	int get_shape_count() const { return int(m_shape.size()); }
	double get_distance(const Vector3 &at) const;

	// Mesh arrays (Mesh.ARRAY_MAX long) for ArrayMesh.add_surface_from_arrays: flat triangles, front
	// faces as Godot wants them, the paint in the colour's red (0..255 / 255), bones and weights
	// (four each). A grid of `cell` metres, simplified to about `triangles`.
	Array build(double cell, int triangles) const;

protected:
	static void _bind_methods();

private:
	unp::shape::BodyShape m_shape;
};

} // namespace unp::gdext
