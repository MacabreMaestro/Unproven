#include <algorithm>
#include <Jolt/Jolt.h> // must be first

#include <doctest/doctest.h>

#include "core/building/build.h"

using namespace unp::building;

namespace {
Part make(const char *name, int turn = 0, const Cell &size = {}) {
	Part part;
	const int shape = find_shape(name);
	REQUIRE(shape >= 0);
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	part.size = size;
	return part;
}

const Shape &shape_of(const char *name) {
	const int shape = find_shape(name);
	REQUIRE(shape >= 0);
	return shapes()[std::size_t(shape)];
}

// The area (cells) of a mesh's triangles that face `normal`.
float area_facing(const Mesh &mesh, const Point &normal) {
	float out = 0;
	for (std::size_t i = 0; i + 2 < mesh.indices.size(); i += 3) {
		const Point a = mesh.points[std::size_t(mesh.indices[i])], b = mesh.points[std::size_t(mesh.indices[i + 1])], c = mesh.points[std::size_t(mesh.indices[i + 2])];
		if (mesh.normals[std::size_t(mesh.indices[i])].dot(normal) > 0.999f) {
			out += 0.5f * (b - a).cross(c - a).length() / (kCell * kCell);
		}
	}
	return out;
}

// A frame put on the glass where `hit` is (cells), as the editor does.
bool put_frame(Build &build, const Point &hit) {
	Build::FrameSpot spot;
	if (!build.frame_for(hit, spot)) {
		return false;
	}
	Part frame;
	frame.shape = std::uint16_t(spot.shape);
	frame.turn = std::uint8_t(spot.turn);
	frame.size = spot.size;
	return build.place(spot.at, frame);
}

int frames_in(const Build &build) {
	int out = 0;
	for (const Spot &spot : build.parts_in({ -20, -20, -20 }, { 20, 20, 20 })) {
		out += build.part(spot)->form().frame ? 1 : 0;
	}
	return out;
}

const char *const kGlass[] = { "glass", "glass_triangle", "glass_slope", "glass_slope_1x2", "glass_slope_1x4", "glass_slope_1x8", "glass_corner", "glass_pyramid" };
} // namespace

TEST_CASE("glass: panes are a quarter of a cell thick, of one colour, and each has its frames") {
	for (const char *name : kGlass) {
		CAPTURE(name);
		const Shape &shape = shape_of(name);
		CHECK(shape.glass);
		CHECK_FALSE(shape.frame);
		CHECK(shape.paints == 1);
		for (const Face &face : shape.turned[0].faces) {
			CHECK(face.glass);
		}
		CHECK(shape.frames.size() >= 3);
		for (const int frame : shape.frames) {
			const Shape &bar = shapes()[std::size_t(frame)];
			CHECK(bar.frame);
			CHECK_FALSE(bar.glass);
			CHECK_FALSE(bar.closes);
			CHECK(bar.frame_of == find_shape(name));
		}
	}
	// A flat pane: its inside a quarter of a cell from its outside.
	float deepest = 0;
	for (const Piece &piece : shape_of("glass").turned[0].pieces) {
		for (const Piece::Plane &plane : piece.planes) {
			for (const Point &p : plane.points) {
				deepest = std::max(deepest, p.z);
			}
		}
	}
	CHECK(deepest == doctest::Approx(0.25f));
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

TEST_CASE("glass: what is behind it is drawn, and its edges only where nothing covers them") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("block")));
	Mesh none;
	const Mesh block_alone = build.chunk_mesh({ 0, 0, 0 }, &none);
	CHECK(none.indices.empty());
	REQUIRE(build.place({ 0, 0, 1 }, make("glass"))); // its outside on the block's +z face
	Mesh glass;
	const Mesh with_glass = build.chunk_mesh({ 0, 0, 0 }, &glass);
	CHECK(with_glass.indices.size() == block_alone.indices.size()); // the block's face is still there
	CHECK(area_facing(glass, { 0, 0, -1 }) == doctest::Approx(0.0f));
	CHECK(area_facing(glass, { 0, 0, 1 }) == doctest::Approx(1.0f));
	CHECK(build.chunk_mesh({ 0, 0, 0 }).indices.size() == block_alone.indices.size()); // and no glass without a mesh for it

	// On a block's side: its edge against the block isn't drawn, the other three are.
	Build side;
	REQUIRE(side.place({ 0, 0, 0 }, make("block")));
	REQUIRE(side.place({ 1, 0, 0 }, make("glass")));
	Mesh pane;
	side.chunk_mesh({ 0, 0, 0 }, &pane);
	CHECK(area_facing(pane, { -1, 0, 0 }) == doctest::Approx(0.0f));
	CHECK(area_facing(pane, { 1, 0, 0 }) == doctest::Approx(0.25f));
	CHECK(area_facing(pane, { 0, 1, 0 }) == doctest::Approx(0.25f));

	// In a row: only the ends.
	Build row;
	for (int x = 0; x < 3; ++x) {
		REQUIRE(row.place({ x, 0, 0 }, make("glass")));
	}
	Mesh panes;
	row.chunk_mesh({ 0, 0, 0 }, &panes);
	CHECK(area_facing(panes, { 1, 0, 0 }) == doctest::Approx(0.25f));
	CHECK(area_facing(panes, { -1, 0, 0 }) == doctest::Approx(0.25f));

	// A flat pane under a sloped one: the flat one's top edge is under the slope's foot, so it goes;
	// of the slope's foot only what the flat one doesn't cover is left.
	const Shape &slope = shape_of("glass_slope");
	int turn = -1; // the slope's outside facing -z and up, its foot on the cell below's top
	for (int t = 0; t < kTurns && turn < 0; ++t) {
		for (const Face &face : slope.turned[std::size_t(t)].faces) {
			turn = face.side < 0 && face.normal.z < -0.5f && face.normal.y > 0.5f ? t : turn;
		}
	}
	REQUIRE(turn >= 0);
	Build canopy;
	REQUIRE(canopy.place({ 0, 0, 0 }, make("glass")));
	REQUIRE(canopy.place({ 0, 1, 0 }, make("glass_slope", turn)));
	Mesh both;
	canopy.chunk_mesh({ 0, 0, 0 }, &both);
	const float foot = 0.25f * std::sqrt(2.0f);
	CHECK(area_facing(both, { 0, 1, 0 }) == doctest::Approx(0.0f));
	CHECK(area_facing(both, { 0, -1, 0 }) == doctest::Approx(0.25f + (foot - 0.25f))); // the flat one's foot, and what is left of the slope's
}

TEST_CASE("glass: a pane collides a quarter of a cell deep from kGive in, and closes a space") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("glass")));
	const std::vector<Solid> solids = build.body_solids(build.bodies(), 0);
	REQUIRE(!solids.empty());
	float low = 1e9f, high = -1e9f;
	for (const Solid &solid : solids) {
		for (const Point &p : solid.points) {
			low = std::min(low, p.z);
			high = std::max(high, p.z);
		}
	}
	CHECK(low == doctest::Approx(Build::kGive * kCell).epsilon(0.001));
	CHECK(high == doctest::Approx(0.25f * kCell).epsilon(0.001));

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

TEST_CASE("glass: frames go only on glass, along its edges, and with it") {
	for (const char *name : kGlass) {
		CAPTURE(name);
		// Each frame of a pane fits on it in some turn; none fits where there is no glass.
		const Shape &glass = shape_of(name);
		for (const int frame : glass.frames) {
			CAPTURE(shapes()[std::size_t(frame)].name);
			Build alone;
			CHECK(alone.why_not({ 0, 0, 0 }, frame, 0) == Build::Refusal::kNotOnGlass);
			bool fits = false;
			for (int turn = 0; turn < kTurns && !fits; ++turn) {
				Build on;
				REQUIRE(on.place({ 0, 0, 0 }, make(name, turn)));
				for (int t = 0; t < kTurns && !fits; ++t) {
					fits = on.why_not({ 0, 0, 0 }, frame, t) == Build::Refusal::kNone;
				}
			}
			CHECK(fits);
		}
	}
	// Every edge of every pane framed at once, however it is turned: their frames begin where it does,
	// each with a turn of its own.
	for (const char *name : kGlass) {
		for (int turn = 0; turn < kTurns; ++turn) {
			CAPTURE(name);
			CAPTURE(turn);
			Build all;
			REQUIRE(all.place({ 0, 0, 0 }, make(name, turn)));
			int framed = 0;
			for (const int frame : shape_of(name).frames) {
				const int frame_turn = turn_after(turn, turn_back(shapes()[std::size_t(frame)].frame_turn));
				Part bar;
				bar.shape = std::uint16_t(frame);
				bar.turn = std::uint8_t(frame_turn);
				framed += all.place({ 0, 0, 0 }, bar) ? 1 : 0;
			}
			CHECK(framed == int(shape_of(name).frames.size()));
		}
	}
	// A stretched triangle: frames along its two straight sides; and nowhere near glass, none.
	Build triangle;
	REQUIRE(triangle.place({ 0, 0, 0 }, make("glass_triangle", 0, { 3, 2, 1 })));
	CHECK(put_frame(triangle, { 1.5f, 0.05f, 0.0f }));
	CHECK(put_frame(triangle, { 0.05f, 1.0f, 0.0f }));
	CHECK_FALSE(put_frame(triangle, { 8.0f, 8.0f, 8.0f }));
	// A stretched pane: a frame along its foot, as long as it is, from a point near that edge.
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("glass", 0, { 4, 2, 1 })));
	REQUIRE(put_frame(build, { 1.5f, 0.1f, 0.0f }));
	REQUIRE(frames_in(build) == 1);
	CHECK_FALSE(put_frame(build, { 1.5f, 0.1f, 0.0f })); // the same frame twice: no
	REQUIRE(put_frame(build, { 0.1f, 1.5f, 0.0f }));      // up the side, meeting it at the corner
	CHECK(frames_in(build) == 2);
	for (const Spot &spot : build.parts_in({ 0, 0, 0 }, { 4, 2, 1 })) {
		const Part &part = *build.part(spot);
		if (part.form().frame) {
			const Cell size = part.turned().size;
			CHECK((size == Cell{ 4, 1, 1 } || size == Cell{ 1, 2, 1 }));
		}
	}
	// They don't collide: the same as the glass alone.
	Build plain;
	REQUIRE(plain.place({ 0, 0, 0 }, make("glass", 0, { 4, 2, 1 })));
	CHECK(build.body_solids(build.bodies(), 0).size() == plain.body_solids(plain.bodies(), 0).size());

	// Seen from outside: the glass less the frames, the frames once each where they meet.
	Mesh glass;
	const Mesh frames = build.chunk_mesh({ 0, 0, 0 }, &glass);
	const float bars = 4 * 0.25f + 2 * 0.25f - 0.25f * 0.25f;
	CHECK(area_facing(glass, { 0, 0, -1 }) == doctest::Approx(8.0f - bars));
	CHECK(area_facing(frames, { 0, 0, -1 }) == doctest::Approx(bars));
	CHECK(area_facing(glass, { 0, 0, 1 }) == doctest::Approx(8.0f - bars)); // inside, the same
	CHECK(area_facing(frames, { 0, 0, 1 }) == doctest::Approx(bars));
	CHECK(area_facing(glass, { -1, 0, 0 }) == doctest::Approx(0.0f)); // its edge under the frame up the side
	CHECK(area_facing(frames, { 1, 0, 0 }) == doctest::Approx(0.25f * (2.0f - 0.25f) + 0.25f * 0.25f)); // the inside of the one up the side, the end of the other

	// Taken away with the glass, in one step; back with it.
	build.begin();
	REQUIRE(build.remove(Spot{ { 0, 0, 0 }, 0 }));
	build.end(100);
	CHECK(frames_in(build) == 0);
	CHECK(build.count() == 0);
	build.undo();
	CHECK(frames_in(build) == 2);
	// Stretched shorter: the frame along its foot no longer fits and goes; the one up the side stays.
	build.begin();
	REQUIRE(build.reshape(Spot{ { 0, 0, 0 }, 0 }, { 0, 0, 0 }, { 3, 2, 1 }));
	build.end(100);
	CHECK(frames_in(build) == 1);
}

TEST_CASE("glass: in the wall of a hidden space it isn't seen through") {
	Build room;
	for (int z = -1; z <= 1; ++z) {
		for (int y = -1; y <= 1; ++y) {
			for (int x = -1; x <= 1; ++x) {
				if (z == 1 && x == 0 && y == 0) {
					REQUIRE(room.place({ x, y, z }, make("glass")));
				} else if (!(x == 0 && y == 0 && z == 0)) {
					REQUIRE(room.place({ x, y, z }, make("block")));
				}
			}
		}
	}
	const Volumes v = room.volumes();
	REQUIRE(v.list.size() == 1);
	const std::vector<BodyPlan> plan = room.bodies();
	Mesh clear, dark;
	const Filling as_room = room.filling({});
	room.body_mesh(plan, 0, &as_room, &clear, &dark);
	CHECK(!clear.indices.empty());
	CHECK(dark.indices.empty());
	const Filling hidden = room.filling({ { v.list[0].first, Fill::kHidden } });
	room.body_mesh(room.bodies(&hidden), 0, &hidden, &clear, &dark);
	CHECK(clear.indices.empty());
	CHECK(area_facing(dark, { 0, 0, 1 }) == doctest::Approx(1.0f)); // its outside; its inside is in the space
	CHECK(area_facing(dark, { 0, 0, -1 }) == doctest::Approx(0.0f));
}
