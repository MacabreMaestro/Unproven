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

	// A flat pane under a sloped one: the flat one's top edge is under the slope's foot, so it goes,
	// and the slope's foot is a quarter of a cell deep along it too, so it goes as well.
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
	CHECK(area_facing(both, { 0, 1, 0 }) == doctest::Approx(0.0f));
	CHECK(area_facing(both, { 0, -1, 0 }) == doctest::Approx(0.25f)); // the flat one's foot; the slope's is as deep, all on it
}

TEST_CASE("glass: a pane collides a quarter of a cell deep from kGive in, and closes a space") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("glass")));
	const std::vector<Solid> solids = build.body_solids(build.bodies(), 0);
	REQUIRE(!solids.empty());
	float low = 1e9f, high = -1e9f;
	for (const Solid &solid : solids) {
		if (solid.box) {
			low = std::min(low, solid.middle.z - solid.half.z);
			high = std::max(high, solid.middle.z + solid.half.z);
		}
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



TEST_CASE("glass: sloped panes are a quarter of a cell deep where they meet a side, however long") {
	// Its foot on the floor and its top under a roof: kPane along the floor and down from the top.
	for (const int length : { 1, 2, 3, 4, 8, 16 }) {
		CAPTURE(length);
		Build build;
		const Cell size{ 1, 1, length };
		const Part pane = make("glass_slope", 0, size);
		REQUIRE(can_stretch(pane.shape, 0, size));
		REQUIRE(build.place({ 0, 0, 0 }, pane));
		Mesh glass;
		build.chunk_mesh({ 0, 0, 0 }, &glass);
		CHECK(area_facing(glass, { 0, -1, 0 }) == doctest::Approx(0.25f).epsilon(0.01));
		CHECK(area_facing(glass, { 0, 0, 1 }) == doctest::Approx(0.25f).epsilon(0.01));
	}
	// Stretched corners and pyramids are made anew, not scaled: as deep at their ends.
	for (const auto &[name, size] : { std::pair{ "glass_corner", Cell{ 2, 1, 3 } }, std::pair{ "glass_pyramid", Cell{ 1, 1, 4 } }, std::pair{ "glass_pyramid", Cell{ 3, 2, 1 } } }) {
		CAPTURE(name);
		const Part pane = make(name, 0, size);
		REQUIRE(can_stretch(pane.shape, 0, size));
		const Turned &turned = pane.turned();
		CHECK(turned.size == size);
		CHECK(pane.volume() > 0.1f);
		CHECK(pane.volume() < float(size.x * size.y * size.z) * 0.5f);
	}
	// A pane on the floor meets the foot of a slope on it flush: the slope's foot is all on it.
	Build build;
	REQUIRE(build.place({ 0, 0, -1 }, make("glass", 0)));
	const Shape &slope = shape_of("glass_slope");
	CHECK(slope.turned[0].fixed_axes == 0); // every way
}

TEST_CASE("glass: a sloped pane closes a space as a wall does, stretched too") {
	for (const int length : { 1, 3 }) {
		CAPTURE(length);
		// A tunnel along z, closed at one end; the slope across it closes the other.
		Build room;
		for (int z = -2; z <= length; ++z) {
			for (int y = -1; y <= 1; ++y) {
				for (int x = -1; x <= 1; ++x) {
					if (x != 0 || y != 0 || z == -2) {
						REQUIRE(room.place({ x, y, z }, make("block")));
					}
				}
			}
		}
		REQUIRE(room.volumes().list.empty());
		REQUIRE(room.place({ 0, 0, 0 }, make("glass_slope", 0, { 1, 1, length })));
		CHECK(room.volumes().list.size() == 1);
	}
}

TEST_CASE("glass: frames that meet make a block of their own colour where they do") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("glass")));
	REQUIRE(put_frame(build, { 0.5f, 0.1f, 0.0f })); // along the foot
	// Alone, its ends are the colour of the rest of it.
	Hit hit;
	REQUIRE(build.cast(Point{ 0.1f, 0.1f, -1.0f } * kCell, { 0, 0, 1 }, hit));
	CHECK(build.part(Spot{ hit.part, hit.turn })->form().frame); // a frame before the glass it is in
	CHECK(hit.paint == 0);
	REQUIRE(put_frame(build, { 0.1f, 0.5f, 0.0f })); // up the side: they meet in the corner
	REQUIRE(build.cast(Point{ 0.1f, 0.1f, -1.0f } * kCell, { 0, 0, 1 }, hit));
	CHECK(build.part(Spot{ hit.part, hit.turn })->form().frame);
	const int corner = hit.paint;
	CHECK(corner != 0);
	const Spot owner{ hit.part, hit.turn };
	REQUIRE(build.cast(Point{ 0.5f, 0.1f, -1.0f } * kCell, { 0, 0, 1 }, hit));
	CHECK(hit.paint == 0); // the middle of the one along the foot
	// Painted, the corner alone changes: drawn once, in its own colour.
	build.begin();
	REQUIRE(build.set_paint(owner, corner, 0xFF0000));
	build.end(100);
	Mesh glass;
	const Mesh frames = build.chunk_mesh({ 0, 0, 0 }, &glass);
	float red = 0;
	for (std::size_t i = 0; i + 2 < frames.indices.size(); i += 3) {
		const std::size_t a = std::size_t(frames.indices[i]);
		if (frames.colors[a] == 0xFF0000 && frames.normals[a].z < -0.999f) {
			const Point p = frames.points[a], q = frames.points[std::size_t(frames.indices[i + 1])], r = frames.points[std::size_t(frames.indices[i + 2])];
			red += 0.5f * (q - p).cross(r - p).length() / (kCell * kCell);
		}
	}
	CHECK(red == doctest::Approx(0.0625f)); // a quarter of a cell each way
	CHECK(area_facing(frames, { 0, 0, -1 }) == doctest::Approx(0.25f + 0.25f - 0.0625f));
}

TEST_CASE("glass: frames go on stretched slopes and triangles, and their mirror images on the mirror image") {
	// Every edge of a long slope, a stretched triangle's long side and a stretched corner.
	for (const auto &[name, size] : { std::pair{ "glass_slope", Cell{ 2, 1, 5 } }, std::pair{ "glass_triangle", Cell{ 3, 2, 1 } }, std::pair{ "glass_corner", Cell{ 2, 2, 2 } } }) {
		CAPTURE(name);
		Build build;
		REQUIRE(build.place({ 0, 0, 0 }, make(name, 0, size)));
		int framed = 0;
		for (const int frame : shape_of(name).frames) {
			CAPTURE(shapes()[std::size_t(frame)].name);
			const Shape &bar = shapes()[std::size_t(frame)];
			const int turn = turn_after(0, turn_back(bar.frame_turn));
			Cell want = bar.turned[std::size_t(turn)].size;
			for (int axis = 0; axis < 3; ++axis) {
				if (!(bar.turned[std::size_t(turn)].fixed_axes & (1 << axis))) {
					want[axis] = size[axis];
				}
			}
			Part part;
			part.shape = std::uint16_t(frame);
			part.turn = std::uint8_t(turn);
			part.size = want;
			framed += build.place({ 0, 0, 0 }, part) ? 1 : 0;
		}
		CHECK(framed == int(shape_of(name).frames.size()));
	}
	// Mirrored: the glass and its frames across each axis, as the editor's mirror does.
	for (const char *name : kGlass) {
		for (int turn = 0; turn < kTurns; turn += 5) {
			CAPTURE(name);
			CAPTURE(turn);
			const Part glass = make(name, turn);
			for (int axis = 0; axis < 3; ++axis) {
				Build build;
				REQUIRE(build.place({ 0, 0, 0 }, glass));
				const Shape::Mirror &image = glass.form().mirrors[std::size_t(turn)][std::size_t(axis)];
				Part other = glass;
				other.shape = std::uint16_t(image.shape < 0 ? glass.shape : image.shape);
				other.turn = std::uint8_t(image.turn);
				Cell at;
				at[axis] = -glass.turned().size[axis] - 4;
				REQUIRE(build.place(at, other));
				for (const int frame : glass.form().frames) {
					Part bar;
					bar.shape = std::uint16_t(frame);
					bar.turn = std::uint8_t(turn_after(turn, turn_back(shapes()[std::size_t(frame)].frame_turn)));
					REQUIRE(build.place({ 0, 0, 0 }, bar));
					const Shape::Mirror &mirrored = bar.form().mirrors[bar.turn][std::size_t(axis)];
					Part copy = bar;
					copy.shape = std::uint16_t(mirrored.shape < 0 ? bar.shape : mirrored.shape);
					copy.turn = std::uint8_t(mirrored.turn);
					Cell there;
					there[axis] = -bar.turned().size[axis] - 4;
					CHECK(build.why_not(there, copy.shape, copy.turn) == Build::Refusal::kNone);
					CHECK(build.place(there, copy));
				}
			}
		}
	}
}

TEST_CASE("glass: a sheet of flat panes is one shape to the physics") {
	Build build;
	for (int y = 0; y < 3; ++y) {
		for (int x = 0; x < 4; ++x) {
			REQUIRE(build.place({ x, y, 0 }, make("glass")));
		}
	}
	const std::vector<Solid> solids = build.body_solids(build.bodies(), 0);
	REQUIRE(solids.size() == 1);
	CHECK(solids[0].box);
	CHECK(solids[0].half.x * 2 == doctest::Approx((4 - 2 * Build::kGive) * kCell));
	CHECK(solids[0].half.z * 2 == doctest::Approx((0.25f - Build::kGive) * kCell));
}

TEST_CASE("glass: the outline of each glass part, for the editor") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("glass")));
	REQUIRE(build.place({ 1, 0, 0 }, make("glass")));
	std::vector<Point> lines;
	Mesh glass;
	build.chunk_mesh({ 0, 0, 0 }, &glass, &lines);
	REQUIRE(lines.size() % 2 == 0);
	float length = 0;
	for (std::size_t i = 0; i < lines.size(); i += 2) {
		length += (lines[i + 1] - lines[i]).length() / kCell;
	}
	// Each a box 1 by 1 by a quarter, its face against the other's not drawn: 12 edges less what
	// that face had alone (its 4 edges are those of the faces round it, still drawn).
	CHECK(length == doctest::Approx(2 * (4 * 1 + 4 * 1 + 4 * 0.25f)));
}
