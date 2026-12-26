#pragma once
// A body made of smooth shapes, turned into one closed, low-poly mesh skinned to bones.
//
// The shapes are round cones (two spheres joined: limbs, fingers, a jaw) and ellipsoids (skull,
// chest, palm), each joined to what came before it with a smooth blend of its own width, or cut
// out of it (eye sockets, the mouth). From them comes a signed distance; a grid of it is turned
// into a surface (surface nets: one point in each cell the surface crosses), which is closed and
// in one piece wherever the shapes touch, then simplified (collapsing the edges that change its
// shape least, as measured by quadrics) to as many triangles as asked. Triangles the edge of the
// paint crosses are then cut along it.
//
// Each point gets up to four bones, from the shapes nearest it: a knee is shared between the thigh
// and the shin, as far as their shapes blend. "Paint" shapes only mark where the cloth is.
//
// Pure C++, no Godot (HumanBody builds the shapes, UnpBodyShape hands them over).

#include <array>
#include <cstdint>
#include <vector>

namespace unp::shape {

struct Vec3 {
	double x = 0.0, y = 0.0, z = 0.0;
};

enum class ShapeOp : std::uint8_t { Join, Cut, Paint };

struct Shape {
	enum class Kind : std::uint8_t { RoundCone, Ellipsoid } kind = Kind::RoundCone;
	ShapeOp op = ShapeOp::Join;
	// Round cone: a, b and their radii. Ellipsoid: centre a, and its three half axes (each the
	// axis' direction times its length).
	Vec3 a, b;
	double ra = 0.0, rb = 0.0;
	std::array<Vec3, 3> axes{};
	double blend = 0.0;   // metres over which it blends into (or out of) what is there
	int bone = 0;         // which bone moves it (Join only)
	int paint = 0;        // the material it marks (Paint only; one kind of paint for now: the last given)
};

struct BodyMesh {
	// Triangles, three corners each, outward-facing anticlockwise (seen from outside).
	std::vector<Vec3> corners;
	std::vector<Vec3> normals;          // one per corner: the surface's, smooth
	std::vector<int> bones;             // four per corner
	std::vector<float> weights;         // four per corner, adding up to 1
	std::vector<std::uint8_t> paint;    // one per triangle
	std::size_t triangles() const { return corners.size() / 3; }
};

class BodyShape {
public:
	void add(const Shape &shape) { m_shapes.push_back(shape); }
	std::size_t size() const { return m_shapes.size(); }

	// The signed distance at a point (negative inside): approximate, but its sign is right.
	double distance(const Vec3 &p) const;

	// The mesh: a grid of `cell` metres, simplified to about `triangles` (0: not simplified).
	BodyMesh build(double cell, std::size_t triangles) const;

private:
	std::vector<Shape> m_shapes;
};

// --- the parts on their own, for tests and for whoever needs them

struct IndexedMesh {
	std::vector<Vec3> points;
	std::vector<std::array<int, 3>> triangles;
};

// Simplifies a closed mesh to about `target` triangles.
void simplify(IndexedMesh &mesh, std::size_t target);

} // namespace unp::shape
