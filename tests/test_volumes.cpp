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

// A shell of blocks around the cells from `low` to `high` (inside it): one block thick.
Build shell(const Cell &low, const Cell &high) {
	Build build;
	for (int z = low.z - 1; z <= high.z + 1; ++z) {
		for (int y = low.y - 1; y <= high.y + 1; ++y) {
			for (int x = low.x - 1; x <= high.x + 1; ++x) {
				const bool in = x >= low.x && x <= high.x && y >= low.y && y <= high.y && z >= low.z && z <= high.z;
				if (!in) {
					REQUIRE(build.place({ x, y, z }, make("block")));
				}
			}
		}
	}
	return build;
}

// The turns of a shape whose box is `size` and which have a whole face on `side`, or none there.
std::vector<int> turns_with(const char *name, const Cell &size, int side, bool whole) {
	std::vector<int> out;
	const Shape &shape = shapes()[std::size_t(find_shape(name))];
	for (int turn = 0; turn < kTurns; ++turn) {
		const Turned &t = shape.turned[std::size_t(turn)];
		if (t.size != size) {
			continue;
		}
		bool has = false;
		for (const Face &face : t.faces) {
			has = has || (face.side == side && face.whole);
		}
		if (has == whole) {
			out.push_back(turn);
		}
	}
	return out;
}
} // namespace

TEST_CASE("volumes: no water gets into closed spaces, whatever their walls are like") {
	const auto dry_at = [](const unp::DrySpaces &dry, float x, float y, float z) { return dry.at(x * kCell, y * kCell, z * kCell); };
	Build box = shell({ 0, 0, 0 }, { 2, 2, 2 });
	const unp::DrySpaces dry = box.dry_spaces(box.volumes());
	CHECK(dry_at(dry, 1.5f, 1.5f, 1.5f));
	CHECK(dry_at(dry, 0.05f, 2.95f, 0.05f));
	CHECK_FALSE(dry_at(dry, -0.5f, 1.5f, 1.5f)); // its wall
	CHECK_FALSE(dry_at(dry, -1.5f, 1.5f, 1.5f)); // outside
	CHECK_FALSE(dry_at(dry, 100.0f, 1.5f, 1.5f));
	REQUIRE(box.remove({ { -1, 1, 1 }, 0 }));
	CHECK(box.dry_spaces(box.volumes()).empty()); // it has a hole
	CHECK(Build().dry_spaces(Build().volumes()).empty());
}

TEST_CASE("volumes: a closed shell holds one space; an opening lets it out") {
	Build box = shell({ 0, 0, 0 }, { 2, 2, 2 });
	Volumes v = box.volumes();
	REQUIRE(v.list.size() == 1);
	CHECK(v.list[0].cells == 27);
	CHECK(v.list[0].space == doctest::Approx(27 * kCell * kCell * kCell));
	CHECK(v.list[0].first == Cell{ 0, 0, 0 });
	CHECK(v.at({ 1, 1, 1 }) == 0);
	CHECK(v.at({ -1, 1, 1 }) == Volumes::kWall);
	CHECK(v.at({ -2, 1, 1 }) == Volumes::kOutside);
	// A ray from outside through the wall finds it.
	CHECK(v.along({ -1.0f, 0.3f, 0.3f }, { 1, 0, 0 }) == 0);
	CHECK(v.along({ -1.0f, 3.0f, 0.3f }, { 1, 0, 0 }) == -1);
	REQUIRE(box.remove(Cell{ -1, 1, 1 }));
	CHECK(box.volumes().list.empty());
	// Its walls from inside: six sides of three by three squares.
	Build again = shell({ 0, 0, 0 }, { 2, 2, 2 });
	const Volumes w = again.volumes();
	const Mesh mesh = again.volume_mesh(w, 0);
	CHECK(mesh.indices.size() == 6 * 9 * 6);
}

TEST_CASE("volumes: a wedge in a hole seals it only where no outside can be seen") {
	// A wall across x at x = -1; the hole is the two cells (-1, 1, 1) and (-1, 1, 2).
	const Cell low{ 0, 0, 0 }, high{ 2, 2, 3 };
	const Cell hole{ -1, 1, 1 };
	const auto with_hole = [&]() {
		Build b = shell(low, high);
		REQUIRE(b.remove(hole));
		REQUIRE(b.remove(hole + Cell{ 0, 0, 1 }));
		return b;
	};
	CHECK(with_hole().volumes().list.empty());
	// Turned as it is, the wedge shows its triangles to both sides of the wall: still open.
	{
		Build b = with_hole();
		REQUIRE(b.place(hole, make("wedge_1x2", 0)));
		CHECK(b.volumes().list.empty());
		// Another wedge in the same two cells makes them a block: closed.
		int plugged = 0;
		for (int turn = 0; turn < kTurns; ++turn) {
			Build c = b;
			const bool along = shapes()[std::size_t(find_shape("wedge_1x2"))].turned[std::size_t(turn)].size == Cell{ 1, 1, 2 }; // in the hole
			if (along && c.why_not(hole, find_shape("wedge_1x2"), turn) == Build::Refusal::kNone && c.place(hole, make("wedge_1x2", turn))) {
				INFO("second wedge turned " << turn);
				CHECK(c.volumes().list.size() == 1);
				++plugged;
			}
		}
		CHECK(plugged >= 1);
		// The same wedge outside, pressed flat against the hole: closed. One the same way round
		// as the first: open, its triangles over the same open halves.
		for (const int turn : turns_with("wedge_1x2", { 1, 1, 2 }, 1, true)) {
			Build c = b;
			REQUIRE(c.place(hole - Cell{ 1, 0, 0 }, make("wedge_1x2", turn)));
			CHECK(c.volumes().list.size() == 1);
		}
		Build same = b;
		REQUIRE(same.place(hole - Cell{ 1, 0, 0 }, make("wedge_1x2", 0)));
		CHECK(same.volumes().list.empty());
		// One outside whose triangle covers what the first one leaves open: closed too.
		int covering = 0;
		for (const int turn : turns_with("wedge_1x2", { 1, 1, 2 }, 1, false)) {
			Build c = b;
			REQUIRE(c.place(hole - Cell{ 1, 0, 0 }, make("wedge_1x2", turn)));
			covering += c.volumes().list.size() == 1 ? 1 : 0;
		}
		CHECK(covering >= 1);
	}
	// Turned so that its long flat side lies in the wall: closed.
	for (const int turn : turns_with("wedge_1x2", { 1, 1, 2 }, 0, true)) {
		Build b = with_hole();
		REQUIRE(b.place(hole, make("wedge_1x2", turn)));
		CHECK(b.volumes().list.size() == 1);
	}
}

TEST_CASE("volumes: servos, controls and parts of other bodies close what their faces cover; pipes do not") {
	const Cell low{ 0, 1, 0 }, high{ 4, 3, 4 };
	// The large servo in the floor at its edge: its sides are closed.
	{
		Build b = shell(low, high);
		for (int z = 1; z <= 3; ++z) {
			for (int x = -1; x <= 1; ++x) {
				REQUIRE(b.remove(Cell{ x, 0, z }));
			}
		}
		REQUIRE(b.place({ -1, 0, 1 }, make("servo_3x3", 0)));
		CHECK(b.volumes().list.size() == 1);
	}
	// A small servo: its foot closes the floor under it, but beside it only half: open.
	{
		Build b = shell(low, high);
		REQUIRE(b.remove(Cell{ 2, 0, 2 }));
		REQUIRE(b.place({ 2, 0, 2 }, make("servo", 0)));
		CHECK(b.volumes().list.size() == 1);
		// In a wall: the foot covers half of the side to the outside, and the head turns.
		Build edge = shell(low, high);
		REQUIRE(edge.remove(Cell{ -1, 2, 2 }));
		REQUIRE(edge.place({ -1, 2, 2 }, make("servo", 0)));
		CHECK(edge.volumes().list.empty());
	}
	// A pipe is a box to the physics, but round: it doesn't close its cell. A control does.
	{
		Build b = shell(low, high);
		REQUIRE(b.remove(Cell{ -1, 2, 2 }));
		REQUIRE(b.place({ -1, 2, 2 }, make("pipe_small", 0)));
		CHECK(b.volumes().list.empty());
		REQUIRE(b.remove(Cell{ -1, 2, 2 }));
		REQUIRE(b.place({ -1, 2, 2 }, make("knob", 0)));
		CHECK(b.volumes().list.size() == 1);
	}
	// A door: a part of another body closes the opening as built.
	{
		Build b = shell(low, high);
		REQUIRE(b.remove(Cell{ -1, 2, 2 }));
		Part door = make("block");
		door.body = 7;
		REQUIRE(b.place({ -1, 2, 2 }, door));
		const Volumes v = b.volumes();
		REQUIRE(v.list.size() == 1);
		CHECK(v.list[0].body == 0);
	}
}

TEST_CASE("volumes: stretched walls, two rooms, and what stands inside") {
	// Six stretched slabs make a closed box.
	{
		Build b;
		Part slab = make("block");
		slab.size = { 5, 1, 5 };
		REQUIRE(b.place({ 0, 0, 0 }, slab));
		REQUIRE(b.place({ 0, 4, 0 }, slab));
		Part side = make("block");
		side.size = { 1, 3, 5 };
		REQUIRE(b.place({ 0, 1, 0 }, side));
		REQUIRE(b.place({ 4, 1, 0 }, side));
		Part end = make("block");
		end.size = { 3, 3, 1 };
		REQUIRE(b.place({ 1, 1, 0 }, end));
		REQUIRE(b.place({ 1, 1, 4 }, end));
		const Volumes v = b.volumes();
		REQUIRE(v.list.size() == 1);
		CHECK(v.list[0].cells == 27);
	}
	// A wall across the middle makes two rooms.
	{
		Build b = shell({ 0, 0, 0 }, { 4, 2, 2 });
		for (int y = 0; y <= 2; ++y) {
			for (int z = 0; z <= 2; ++z) {
				REQUIRE(b.place({ 2, y, z }, make("block")));
			}
		}
		const Volumes v = b.volumes();
		CHECK(v.list.size() == 2);
		CHECK(v.at({ 2, 1, 1 }) == Volumes::kWall); // it touches both: a wall
	}
	// A block on the floor and one in the air stand in the room: they are of it.
	{
		Build b = shell({ 0, 0, 0 }, { 3, 3, 3 });
		REQUIRE(b.place({ 1, 0, 1 }, make("block")));
		REQUIRE(b.place({ 2, 2, 2 }, make("block")));
		const Volumes v = b.volumes();
		REQUIRE(v.list.size() == 1);
		CHECK(v.list[0].parts.size() == 2);
		CHECK(v.list[0].cells == 64);
		CHECK(v.at({ 1, 0, 1 }) == 0);
		CHECK(v.standing.count(Spot{ { 2, 2, 2 }, 0 }) == 1);
	}
	// A wall two blocks thick: its inner layer is of the room, its outer one is the wall.
	{
		Build b = shell({ 0, 0, 0 }, { 3, 3, 3 });
		for (int y = 0; y <= 3; ++y) {
			for (int z = 0; z <= 3; ++z) {
				REQUIRE(b.place({ 0, y, z }, make("block")));
			}
		}
		const Volumes v = b.volumes();
		REQUIRE(v.list.size() == 1);
		CHECK(v.list[0].cells == 64);
	}
}

TEST_CASE("volumes: a solid space is one body, a hidden one isn't drawn inside") {
	Build b = shell({ 0, 0, 0 }, { 3, 3, 3 });
	REQUIRE(b.place({ 1, 0, 1 }, make("block"))); // stands in it
	const std::vector<BodyPlan> plan = b.bodies();
	const std::size_t room = b.body_solids(plan, 0).size();
	const Filling solid = b.filling({ { Cell{ 2, 2, 2 }, Fill::kSolid } });
	REQUIRE(solid.kinds.size() == 1);
	CHECK(solid.kinds[0] == Fill::kSolid);
	const std::vector<Solid> filled = b.body_solids(plan, 0, &solid);
	CHECK(filled.size() == 1); // the walls and what is inside them: one box
	CHECK(filled.size() <= room);
	const Mesh drawn = b.body_mesh(plan, 0);
	CHECK(b.body_mesh(plan, 0, &solid).indices.size() == drawn.indices.size());
	const Filling hidden = b.filling({ { Cell{ 2, 2, 2 }, Fill::kSolid }, { Cell{ 0, 3, 0 }, Fill::kHidden } });
	CHECK(hidden.kinds[0] == Fill::kHidden);
	const Mesh outside = b.body_mesh(plan, 0, &hidden);
	// Only the outside of the shell: six sides of six by six cells, two triangles each, merged.
	CHECK(outside.indices.size() == 6 * 6);
	CHECK(b.body_solids(plan, 0, &hidden).size() == 1);
	// A mark outside every space changes nothing.
	CHECK(b.filling({ { Cell{ 20, 0, 0 }, Fill::kHidden } }).kinds[0] == Fill::kRoom);
}

TEST_CASE("volumes: thin panels close a side with their whole face, stretched or not, and triangles in pairs") {
	const std::vector<int> out_x = turns_with("panel", { 1, 1, 1 }, 1, true);
	REQUIRE(!out_x.empty());
	const int panel = find_shape("panel");
	// The wall at x = 3 made of panels, their whole faces outward: the room reaches into their cells.
	Build walls = shell({ 0, 0, 0 }, { 2, 2, 2 });
	for (int y = 0; y < 3; ++y) {
		for (int z = 0; z < 3; ++z) {
			walls.remove(Cell{ 3, y, z });
			REQUIRE(walls.place({ 3, y, z }, make("panel", out_x[0])));
		}
	}
	Volumes v = walls.volumes();
	REQUIRE(v.list.size() == 1);
	CHECK(v.list[0].cells == 36);
	walls.remove(Cell{ 3, 1, 1 });
	CHECK(walls.volumes().list.empty());
	// One panel stretched over the whole opening; it can't be made thicker.
	CHECK(can_stretch(panel, out_x[0], { 1, 3, 3 }));
	CHECK(!can_stretch(panel, out_x[0], { 2, 3, 3 }));
	Build big = shell({ 0, 0, 0 }, { 2, 2, 2 });
	for (int y = 0; y < 3; ++y) {
		for (int z = 0; z < 3; ++z) {
			big.remove(Cell{ 3, y, z });
		}
	}
	Part stretched = make("panel", out_x[0]);
	stretched.size = { 1, 3, 3 };
	REQUIRE(big.place({ 3, 0, 0 }, stretched));
	REQUIRE(big.volumes().list.size() == 1);
	// Two triangle panels in one cell close it together; one alone doesn't.
	std::vector<int> out_z; // a half of side +z (no face is whole)
	const Shape &triangle = shapes()[std::size_t(find_shape("panel_triangle"))];
	for (int turn = 0; turn < kTurns; ++turn) {
		const Turned &t = triangle.turned[std::size_t(turn)];
		if (std::any_of(t.faces.begin(), t.faces.end(), [](const Face &face) { return face.side == 5; })) {
			out_z.push_back(turn);
		}
	}
	REQUIRE(out_z.size() >= 2);
	Build tri = shell({ 0, 0, 0 }, { 2, 2, 2 });
	tri.remove(Cell{ 1, 1, 3 });
	REQUIRE(tri.place({ 1, 1, 3 }, make("panel_triangle", out_z[0])));
	CHECK(tri.volumes().list.empty());
	bool closed = false;
	for (const int turn : out_z) {
		if (turn != out_z[0] && tri.place({ 1, 1, 3 }, make("panel_triangle", turn))) {
			closed = true;
			break;
		}
	}
	REQUIRE(closed);
	CHECK(tri.volumes().list.size() == 1);
}

TEST_CASE("volumes: pipes don't close a side; a hidden space reaches out to its own walls' outside, not past a partition") {
	Build piped = shell({ 0, 0, 0 }, { 2, 2, 2 });
	REQUIRE(piped.remove(Cell{ 3, 1, 1 }));
	REQUIRE(piped.place({ 3, 1, 1 }, make("pipe_large")));
	CHECK(piped.volumes().list.empty());

	const auto farthest_x = [](const Mesh &mesh) {
		float most = -1e9f;
		for (const Point &p : mesh.points) {
			most = std::max(most, p.x / kCell);
		}
		return most;
	};
	Build one = shell({ 0, 0, 0 }, { 2, 2, 2 });
	const Volumes v = one.volumes();
	REQUIRE(v.list.size() == 1);
	CHECK(farthest_x(one.volume_mesh(v, 0)) < 3.1f);                  // inside its walls
	CHECK(farthest_x(one.volume_mesh(v, 0, true)) == doctest::Approx(4.03f)); // out to their outside
	// Two rooms with a wall between (x = 3): the first's hidden shape stops at that wall.
	Build two = shell({ 0, 0, 0 }, { 6, 2, 2 });
	for (int y = 0; y < 3; ++y) {
		for (int z = 0; z < 3; ++z) {
			REQUIRE(two.place({ 3, y, z }, make("block")));
		}
	}
	const Volumes w = two.volumes();
	REQUIRE(w.list.size() == 2);
	CHECK(farthest_x(two.volume_mesh(w, 0, true)) < 3.1f);
	CHECK(w.touches(Spot{ Cell{ 3, 1, 1 }, 0 }, 0));
}

TEST_CASE("volumes: bodies inside filled spaces are secondary, doors stay; hidden ones fix what they hold") {
	Build b = shell({ 0, 0, 0 }, { 2, 2, 2 });
	Part servo = make("servo");
	servo.head = 1;
	servo.flags = Part::kPrimary;
	REQUIRE(b.place({ 1, 0, 1 }, servo));
	Part on_head = make("block");
	on_head.body = 1;
	REQUIRE(b.place({ 1, 1, 1 }, on_head));
	// A door: a block of the wall on a hinge outside, sticking in a little.
	REQUIRE(b.remove(Cell{ 3, 1, 1 }));
	Part door = make("block");
	door.body = 2;
	REQUIRE(b.place({ 3, 1, 1 }, door));
	REQUIRE(b.place({ 2, 2, 2 }, door));
	Part hinge = make("hinge");
	hinge.head = 2;
	hinge.flags = Part::kPrimary;
	REQUIRE(b.place({ 4, 1, 1 }, hinge));
	const Volumes v = b.volumes();
	REQUIRE(v.list.size() == 1);
	const auto body = [](const std::vector<BodyPlan> &plan, std::uint32_t id) -> const BodyPlan * {
		for (const BodyPlan &p : plan) {
			if (p.id == id) {
				return &p;
			}
		}
		return nullptr;
	};
	const Filling room = b.filling({});
	const std::vector<BodyPlan> as_built = b.bodies(&room);
	REQUIRE(as_built.size() == 3);
	CHECK(body(as_built, 1)->primary);
	const Filling solid = b.filling({ { v.list[0].first, Fill::kSolid } });
	const std::vector<BodyPlan> filled = b.bodies(&solid);
	REQUIRE(filled.size() == 3);
	CHECK(!body(filled, 1)->primary); // inside: secondary
	CHECK(body(filled, 2)->primary);  // the door is a wall
	const Filling hidden = b.filling({ { v.list[0].first, Fill::kHidden } });
	const std::vector<BodyPlan> fixed = b.bodies(&hidden);
	REQUIRE(fixed.size() == 1);
	CHECK(fixed[0].has(1));
	CHECK(fixed[0].has(2));
	CHECK(b.body_mesh(fixed, 0, &hidden).indices.size() > 0);

	// A servo inside turning an arm outside: it still turns it.
	Build arm = shell({ 0, 0, 0 }, { 2, 2, 2 });
	Part inner = make("servo");
	inner.head = 3;
	REQUIRE(arm.place({ 1, 0, 1 }, inner));
	Part far = make("block");
	far.body = 3;
	REQUIRE(arm.place({ 6, 0, 1 }, far));
	const Volumes a = arm.volumes();
	REQUIRE(a.list.size() == 1);
	const Filling arm_hidden = arm.filling({ { a.list[0].first, Fill::kHidden } });
	CHECK(arm.bodies(&arm_hidden).size() == 2);
}

TEST_CASE("volumes: panel walls meet at a corner with two mitred panels or one at 45 degrees") {
	const std::vector<int> on_x = turns_with("panel", { 1, 1, 1 }, 0, true), on_z = turns_with("panel", { 1, 1, 1 }, 4, true);
	REQUIRE(!on_x.empty());
	REQUIRE(!on_z.empty());
	// Walls of panels on -x and -z, the corner where they meet left empty.
	const auto walls = [&]() {
		Build b = shell({ 0, 0, 0 }, { 2, 2, 2 });
		for (int y = 0; y < 3; ++y) {
			for (int i = 0; i < 3; ++i) {
				REQUIRE(b.remove(Cell{ -1, y, i }));
				REQUIRE(b.place({ -1, y, i }, make("panel", on_x[0])));
				REQUIRE(b.remove(Cell{ i, y, -1 }));
				REQUIRE(b.place({ i, y, -1 }, make("panel", on_z[0])));
			}
			REQUIRE(b.remove(Cell{ -1, y, -1 }));
		}
		return b;
	};
	CHECK(walls().volumes().list.empty());
	// The ways a part can go in the corner cells so that the room is closed (each tried in all of them).
	const auto closing = [&](const char *name, const std::vector<int> &with, const std::vector<int> *only = nullptr) {
		std::vector<int> out;
		for (int turn = 0; turn < kTurns; ++turn) {
			if (only != nullptr && std::find(only->begin(), only->end(), turn) == only->end()) {
				continue;
			}
			Build b = walls();
			bool placed = true;
			for (int y = 0; y < 3; ++y) {
				placed = placed && b.place({ -1, y, -1 }, make(name, turn));
				for (const int other : with) {
					placed = placed && b.place({ -1, y, -1 }, make(name, other));
				}
			}
			if (placed && b.volumes().list.size() == 1) {
				out.push_back(turn);
			}
		}
		return out;
	};
	// One mitre going on from a wall, flush with its outside, is half a corner: the room leaks by
	// its bevel. (On the inside of the corner cell it touches the other wall's end, which closes it.)
	const std::vector<int> flush = turns_with("panel_mitre", { 1, 1, 1 }, 4, true);
	REQUIRE(!flush.empty());
	CHECK(closing("panel_mitre", {}, &flush).empty());
	bool pair = false;
	for (int first = 0; first < kTurns && !pair; ++first) {
		pair = !closing("panel_mitre", { first }).empty();
	}
	CHECK(pair);
	CHECK(!closing("panel_slope", {}).empty()); // across the corner, the room on one side of it
	CHECK(!closing("panel_tip", {}).empty()); // in the inside of the corner, against both walls' ends
}

TEST_CASE("volumes: the edges of a space are where its walls fold, not between triangles of a wall") {
	Mesh square; // two triangles, and a third along one side of them in two halves of it
	square.points = { { 0, 0, 0 }, { 1, 0, 0 }, { 1, 1, 0 }, { 0, 1, 0 }, { 0, 2, 0 }, { 0.5f, 1, 0 } };
	square.indices = { 0, 1, 2, 0, 2, 3, 3, 5, 4, 5, 2, 4 };
	const std::vector<Point> flat = Build::edges_of(square);
	float length = 0;
	for (std::size_t i = 0; i + 1 < flat.size(); i += 2) {
		length += (flat[i + 1] - flat[i]).length();
	}
	CHECK(length == doctest::Approx(1 + 1 + 2 + std::sqrt(2.0f))); // round the outside only
	Build b;
	for (int z = -1; z <= 1; ++z) {
		for (int y = -1; y <= 1; ++y) {
			for (int x = -1; x <= 1; ++x) {
				if (x != 0 || y != 0 || z != 0) {
					REQUIRE(b.place({ x, y, z }, make("block")));
				}
			}
		}
	}
	const Volumes v = b.volumes();
	REQUIRE(v.list.size() == 1);
	CHECK(b.volume_edges(v, 0).size() == 24); // a cube's twelve
}

TEST_CASE("volumes: thin panels, a quarter of a cell thick, close a side and collide") {
	const std::vector<int> out_x = turns_with("panel_thin", { 1, 1, 1 }, 1, true);
	REQUIRE(!out_x.empty());
	CHECK(shapes()[std::size_t(find_shape("panel_thin"))].volume == doctest::Approx(0.25));
	CHECK(shapes()[std::size_t(find_shape("panel_thin_triangle"))].volume == doctest::Approx(0.125));
	Build walls = shell({ 0, 0, 0 }, { 2, 2, 2 });
	for (int y = 0; y < 3; ++y) {
		for (int z = 0; z < 3; ++z) {
			walls.remove(Cell{ 3, y, z });
			REQUIRE(walls.place({ 3, y, z }, make("panel_thin", out_x[0])));
		}
	}
	Volumes v = walls.volumes();
	REQUIRE(v.list.size() == 1);
	CHECK(v.list[0].cells == 36);
	// Alone, it still has a collision shape, thinner than a half panel's.
	Build one;
	REQUIRE(one.place({ 0, 0, 0 }, make("panel_thin", out_x[0])));
	const std::vector<Solid> solids = one.body_solids(one.bodies(), 0);
	REQUIRE(solids.size() == 1);
	CHECK(solids[0].half.x > 0.001f);
	CHECK(solids[0].half.x < 0.25f * kCell * 0.5f);
}
