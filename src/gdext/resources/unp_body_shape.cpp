#include "gdext/resources/unp_body_shape.h"

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

namespace unp::gdext {

namespace {

unp::shape::Vec3 in(const Vector3 &v) { return { v.x, v.y, v.z }; }
Vector3 out(const unp::shape::Vec3 &v) { return Vector3(real_t(v.x), real_t(v.y), real_t(v.z)); }

unp::shape::Shape cone(const Vector3 &a, const Vector3 &b, double ra, double rb) {
	unp::shape::Shape s;
	s.kind = unp::shape::Shape::Kind::RoundCone;
	s.a = in(a);
	s.b = in(b);
	s.ra = ra;
	s.rb = rb;
	return s;
}

unp::shape::Shape ellipsoid(const Vector3 &centre, const Basis &axes) {
	unp::shape::Shape s;
	s.kind = unp::shape::Shape::Kind::Ellipsoid;
	s.a = in(centre);
	for (int i = 0; i < 3; ++i) {
		s.axes[i] = in(axes.get_column(i));
	}
	return s;
}

} // namespace

void UnpBodyShape::_bind_methods() {
	ClassDB::bind_method(D_METHOD("join_cone", "a", "b", "ra", "rb", "bone", "blend"), &UnpBodyShape::join_cone);
	ClassDB::bind_method(D_METHOD("join_ellipsoid", "centre", "axes", "bone", "blend"), &UnpBodyShape::join_ellipsoid);
	ClassDB::bind_method(D_METHOD("cut_cone", "a", "b", "ra", "rb", "blend"), &UnpBodyShape::cut_cone);
	ClassDB::bind_method(D_METHOD("cut_ellipsoid", "centre", "axes", "blend"), &UnpBodyShape::cut_ellipsoid);
	ClassDB::bind_method(D_METHOD("paint_cone", "a", "b", "ra", "rb", "paint"), &UnpBodyShape::paint_cone);
	ClassDB::bind_method(D_METHOD("paint_ellipsoid", "centre", "axes", "paint"), &UnpBodyShape::paint_ellipsoid);
	ClassDB::bind_method(D_METHOD("get_shape_count"), &UnpBodyShape::get_shape_count);
	ClassDB::bind_method(D_METHOD("get_distance", "at"), &UnpBodyShape::get_distance);
	ClassDB::bind_method(D_METHOD("build", "cell", "triangles"), &UnpBodyShape::build);
}

void UnpBodyShape::join_cone(const Vector3 &a, const Vector3 &b, double ra, double rb, int bone, double blend) {
	unp::shape::Shape s = cone(a, b, ra, rb);
	s.bone = bone;
	s.blend = blend;
	m_shape.add(s);
}

void UnpBodyShape::join_ellipsoid(const Vector3 &centre, const Basis &axes, int bone, double blend) {
	unp::shape::Shape s = ellipsoid(centre, axes);
	s.bone = bone;
	s.blend = blend;
	m_shape.add(s);
}

void UnpBodyShape::cut_cone(const Vector3 &a, const Vector3 &b, double ra, double rb, double blend) {
	unp::shape::Shape s = cone(a, b, ra, rb);
	s.op = unp::shape::ShapeOp::Cut;
	s.blend = blend;
	m_shape.add(s);
}

void UnpBodyShape::cut_ellipsoid(const Vector3 &centre, const Basis &axes, double blend) {
	unp::shape::Shape s = ellipsoid(centre, axes);
	s.op = unp::shape::ShapeOp::Cut;
	s.blend = blend;
	m_shape.add(s);
}

void UnpBodyShape::paint_cone(const Vector3 &a, const Vector3 &b, double ra, double rb, int paint) {
	unp::shape::Shape s = cone(a, b, ra, rb);
	s.op = unp::shape::ShapeOp::Paint;
	s.paint = paint;
	m_shape.add(s);
}

void UnpBodyShape::paint_ellipsoid(const Vector3 &centre, const Basis &axes, int paint) {
	unp::shape::Shape s = ellipsoid(centre, axes);
	s.op = unp::shape::ShapeOp::Paint;
	s.paint = paint;
	m_shape.add(s);
}

double UnpBodyShape::get_distance(const Vector3 &at) const {
	return m_shape.distance(in(at));
}

Array UnpBodyShape::build(double cell, int triangles) const {
	const unp::shape::BodyMesh mesh = m_shape.build(cell, std::size_t(std::max(triangles, 0)));
	const int64_t count = int64_t(mesh.corners.size());
	PackedVector3Array vertices, normals;
	PackedColorArray colors;
	PackedInt32Array bones;
	PackedFloat32Array weights;
	vertices.resize(count);
	normals.resize(count);
	colors.resize(count);
	bones.resize(count * 4);
	weights.resize(count * 4);
	for (int64_t t = 0; t < count / 3; ++t) {
		const float paint = float(mesh.paint[t]) / 255.0f;
		for (int j = 0; j < 3; ++j) {
			const int64_t from = t * 3 + j;
			const int64_t to = t * 3 + (j == 0 ? 0 : 3 - j);   // Godot's front faces go round the other way
			vertices[to] = out(mesh.corners[from]);
			normals[to] = out(mesh.normals[from]);
			colors[to] = Color(paint, 0.0f, 0.0f, 1.0f);
			for (int k = 0; k < 4; ++k) {
				bones[to * 4 + k] = mesh.bones[from * 4 + k];
				weights[to * 4 + k] = mesh.weights[from * 4 + k];
			}
		}
	}
	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_NORMAL] = normals;
	arrays[Mesh::ARRAY_COLOR] = colors;
	arrays[Mesh::ARRAY_BONES] = bones;
	arrays[Mesh::ARRAY_WEIGHTS] = weights;
	return arrays;
}

} // namespace unp::gdext
