#include <algorithm>
#include <Jolt/Jolt.h> // must be first

#include <doctest/doctest.h>

#include "core/building/build.h"

using namespace unp::building;

namespace {
Part make(const char *name, int turn = 0) {
	Part part;
	const int shape = find_shape(name);
	REQUIRE(shape >= 0);
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	return part;
}

const Shape &shape_of(const char *name) { return shapes()[std::size_t(find_shape(name))]; }

// Faces of a mesh whose normal is `normal`: points / 4 for quads, but counted by triangles here.
int triangles_facing(const Mesh &mesh, const Point &normal) {
	int out = 0;
	for (std::size_t i = 0; i + 2 < mesh.indices.size(); i += 3) {
		out += mesh.normals[std::size_t(mesh.indices[i])].dot(normal) > 0.999f ? 1 : 0;
	}
	return out;
}

const char *const kGlass[] = { "glass", "glass_triangle", "glass_slope", "glass_slope_1x2", "glass_slope_1x4", "glass_slope_1x8",
	"glass_corner", "glass_pyramid", "glass_frame_edge", "glass_frame_sides", "glass_frame_corner", "glass_frame_end", "glass_frame_all" };
} // namespace

TEST_CASE("glass: panes are glass, frames aren't, and each has one colour for its glass") {
	for (const char *name : kGlass) {
		CAPTURE(name);
		const Shape &shape = shape_of(name);
		CHECK(shape.glass);
		CHECK(shape.stretchy);
		const bool framed = std::string(name).rfind("glass_frame", 0) == 0;
		CHECK(shape.paints == (framed ? 2 : 1));
		int glass_paint = -1;
		bool some_glass = false, some_frame = false;
		for (const Face &face : shape.turned[0].faces) {
			some_glass |= face.glass;
			some_frame |= !face.glass;
			if (face.glass) {
				CHECK((glass_paint < 0 || glass_paint == face.paint));
				glass_paint = face.paint;
			}
		}
		CHECK(some_glass);
		CHECK(some_frame == framed);
	}
}

TEST_CASE("glass: a slope pane is flush with the wedge it takes the place of, inside it") {
	for (const auto &[pane, wedge] : { std::pair{ "glass_slope", "wedge" }, std::pair{ "glass_slope_1x2", "wedge_1x2" }, std::pair{ "glass_slope_1x8", "wedge_1x8" },
				 std::pair{ "glass_corner", "corner" }, std::pair{ "glass_pyramid", "pyramid" } }) {
		CAPTURE(pane);
		const Turned &glass = shape_of(pane).turned[0], &solid = shape_of(wedge).turned[0];
		CHECK(glass.size == solid.size);
		int flush = 0, slopes = 0;
		for (const Face &face : solid.faces) {
			if (face.side >= 0) {
				continue;
			}
			++slopes;
			for (const Face &own : glass.faces) {
				flush += own.side < 0 && own.normal.dot(face.normal) > 0.9999f && std::fabs(own.normal.dot(own.points[0]) - face.normal.dot(face.points[0])) < 1e-4f ? 1 : 0;
			}
		}
		CHECK(slopes > 0);
		CHECK(flush == slopes);
		// Every corner of the pane is inside the solid.
		for (const Piece &piece : glass.pieces) {
			for (const Piece::Plane &plane : piece.planes) {
				for (const Point &p : plane.points) {
					for (const Piece &whole : solid.pieces) {
						for (const Piece::Plane &bound : whole.planes) {
							CHECK(bound.normal.dot(p) <= bound.offset + 1e-3f);
						}
					}
				}
			}
		}
	}
}

TEST_CASE("glass: what is behind glass is drawn; panes side by side show no seam") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("block")));
	Mesh glass_alone;
	const Mesh block_alone = build.chunk_mesh({ 0, 0, 0 }, &glass_alone);
	CHECK(glass_alone.indices.empty());
	REQUIRE(build.place({ 0, 0, 1 }, make("glass"))); // its -z face on the block's +z face
	Mesh glass;
	const Mesh with_glass = build.chunk_mesh({ 0, 0, 0 }, &glass);
	CHECK(with_glass.indices.size() == block_alone.indices.size()); // the block's face is still there
	CHECK(triangles_facing(glass, { 0, 0, -1 }) == 0);               // the pane's against the block isn't
	CHECK(triangles_facing(glass, { 0, 0, 1 }) > 0);
	// Without a glass mesh glass isn't drawn at all.
	CHECK(build.chunk_mesh({ 0, 0, 0 }).indices.size() == block_alone.indices.size());

	Build row;
	for (int x = 0; x < 3; ++x) {
		REQUIRE(row.place({ x, 0, 0 }, make("glass")));
	}
	Mesh panes;
	row.chunk_mesh({ 0, 0, 0 }, &panes);
	CHECK(triangles_facing(panes, { 1, 0, 0 }) == 2); // only the ends of the row
	CHECK(triangles_facing(panes, { -1, 0, 0 }) == 2);
}

TEST_CASE("glass: a pane collides where it is seen, and closes a space") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("glass")));
	const std::vector<BodyPlan> plan = build.bodies();
	const std::vector<Solid> solids = build.body_solids(plan, 0);
	REQUIRE(!solids.empty());
	float low = 1e9f, high = -1e9f;
	for (const Solid &solid : solids) {
		for (const Point &p : solid.points) {
			low = std::min(low, p.z);
			high = std::max(high, p.z);
		}
	}
	CHECK(low == doctest::Approx(0.0f).epsilon(0.001));
	CHECK(high == doctest::Approx(0.125f * kCell).epsilon(0.001));

	// A box of blocks with a window of three panes on one side: a closed room.
	Build room;
	for (int z = -1; z <= 1; ++z) {
		for (int y = -1; y <= 1; ++y) {
			for (int x = -1; x <= 3; ++x) {
				if (z == 1 && y == 0 && x >= 0 && x <= 2) {
					REQUIRE(room.place({ x, y, z }, make("glass")));
				} else if (!(z == 0 && y == 0 && x >= 0 && x <= 2)) {
					REQUIRE(room.place({ x, y, z }, make("block")));
				}
			}
		}
	}
	CHECK(room.volumes().list.size() == 1);
}
