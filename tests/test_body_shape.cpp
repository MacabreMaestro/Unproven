#include "core/shape/body_shape.h"

#include <doctest/doctest.h>

#include <cmath>
#include <map>
#include <set>
#include <utility>

using namespace unp::shape;

namespace {

Shape sphere(double x, double y, double z, double r, int bone, double blend = 0.0) {
	Shape s;
	s.a = s.b = { x, y, z };
	s.ra = s.rb = r;
	s.bone = bone;
	s.blend = blend;
	return s;
}

// Every edge is gone along as often one way as the other: closed, and all facing one way. (Mostly
// two triangles to an edge; where the grid had inside and outside corners crosswise on one face,
// four.)
bool closed(const BodyMesh &mesh) {
	std::map<std::pair<long long, long long>, int> edges;
	auto id = [](const Vec3 &p) {
		return (long long)std::llround(p.x * 1e6) * 1000003LL * 1000003LL + (long long)std::llround(p.y * 1e6) * 1000003LL + (long long)std::llround(p.z * 1e6);
	};
	for (std::size_t t = 0; t < mesh.triangles(); ++t) {
		for (int j = 0; j < 3; ++j) {
			++edges[{ id(mesh.corners[t * 3 + j]), id(mesh.corners[t * 3 + (j + 1) % 3]) }];
		}
	}
	for (const auto &[edge, count] : edges) {
		const auto back = edges.find({ edge.second, edge.first });
		if (back == edges.end() || back->second != count) {
			return false;
		}
	}
	return !edges.empty();
}

} // namespace

TEST_CASE("body shape: distances of the shapes") {
	BodyShape body;
	body.add(sphere(0, 0, 0, 0.1, 0));
	CHECK(body.distance({ 0, 0, 0 }) == doctest::Approx(-0.1));
	CHECK(body.distance({ 0.3, 0, 0 }) == doctest::Approx(0.2));
	Shape cone;
	cone.a = { 0, 0, 0 };
	cone.b = { 0, 1, 0 };
	cone.ra = 0.2;
	cone.rb = 0.1;
	BodyShape limb;
	limb.add(cone);
	CHECK(limb.distance({ 0, -0.5, 0 }) == doctest::Approx(0.3));
	CHECK(limb.distance({ 0, 1.3, 0 }) == doctest::Approx(0.2));
	CHECK(limb.distance({ 0, 0.5, 0 }) < 0.0);
	CHECK(limb.distance({ 0.5, 0.5, 0 }) > 0.0);
	Shape egg;
	egg.kind = Shape::Kind::Ellipsoid;
	egg.a = { 0, 0, 0 };
	egg.axes = { Vec3{ 0.3, 0, 0 }, Vec3{ 0, 0.1, 0 }, Vec3{ 0, 0, 0.1 } };
	BodyShape oval;
	oval.add(egg);
	CHECK(oval.distance({ 0.25, 0, 0 }) < 0.0);
	CHECK(oval.distance({ 0, 0.15, 0 }) > 0.0);
	CHECK(oval.distance({ 0.35, 0, 0 }) == doctest::Approx(0.05).epsilon(0.05));
	// A cut takes away from what is there.
	Shape hole = sphere(0.3, 0, 0, 0.1, 0);
	hole.op = ShapeOp::Cut;
	oval.add(hole);
	CHECK(oval.distance({ 0.25, 0, 0 }) > 0.0);
	CHECK(oval.distance({ 0.0, 0, 0 }) < 0.0);
}

TEST_CASE("body shape: one closed mesh where shapes touch, simplified, with bones") {
	BodyShape body;
	body.add(sphere(0, 0, 0, 0.1, 0));
	body.add(sphere(0.15, 0, 0, 0.08, 1, 0.03));   // overlapping, blended: one piece
	Shape cloth = sphere(0, 0, 0, 0.12, 0);
	cloth.op = ShapeOp::Paint;
	cloth.paint = 1;
	body.add(cloth);
	const BodyMesh full = body.build(0.01, 0);
	REQUIRE(full.triangles() > 500);
	CHECK(closed(full));
	const BodyMesh low = body.build(0.01, 300);
	CHECK(low.triangles() <= 400);   // and a few more where the paint's edge cuts them
	CHECK(low.triangles() > 150);
	CHECK(closed(low));
	// Facing out: the normal points away from the middle of its sphere.
	int out = 0;
	for (std::size_t t = 0; t < low.triangles(); ++t) {
		const Vec3 &p = low.corners[t * 3];
		const Vec3 &n = low.normals[t * 3];
		const Vec3 centre = p.x < 0.075 ? Vec3{ 0, 0, 0 } : Vec3{ 0.15, 0, 0 };
		out += (p.x - centre.x) * n.x + (p.y - centre.y) * n.y + (p.z - centre.z) * n.z > 0.0;
	}
	CHECK(out > int(low.triangles()) * 95 / 100);
	// Weights add up to 1; the far side of each sphere goes with its own bone; the cloth is on the first.
	bool sums = true;
	int painted_first = 0, painted_second = 0;
	for (std::size_t c = 0; c < low.corners.size(); ++c) {
		float sum = 0.0f;
		for (int k = 0; k < 4; ++k) {
			sum += low.weights[c * 4 + k];
		}
		sums = sums && std::fabs(sum - 1.0f) < 1e-4f;
		if (low.corners[c].x < -0.08) {
			CHECK(low.bones[c * 4] == 0);
			CHECK(low.weights[c * 4] > 0.95f);
		}
		if (low.corners[c].x > 0.2) {
			CHECK(low.bones[c * 4] == 1);
		}
	}
	for (std::size_t t = 0; t < low.triangles(); ++t) {
		const double x = low.corners[t * 3].x;
		painted_first += x < -0.05 && low.paint[t] == 1;
		painted_second += x > 0.18 && low.paint[t] == 1;
	}
	CHECK(sums);
	CHECK(painted_first > 10);
	CHECK(painted_second == 0);
}

TEST_CASE("body shape: shapes apart stay apart") {
	BodyShape body;
	body.add(sphere(0, 0, 0, 0.05, 0));
	body.add(sphere(0.2, 0, 0, 0.05, 1));
	const BodyMesh mesh = body.build(0.01, 0);
	std::set<int> sides;
	for (const Vec3 &p : mesh.corners) {
		CHECK((p.x < 0.07 || p.x > 0.13));
		sides.insert(p.x < 0.1 ? 0 : 1);
	}
	CHECK(sides.size() == 2);
	CHECK(closed(mesh));
}
