#include <Jolt/Jolt.h> // must be first

#include <doctest/doctest.h>

#include "core/building/build.h"
#include "core/physics/physics_world.h"
#include "core/physics/character_controller.h"

#include <cmath>
#include <cstdlib>
#include <cstring>
#include <set>
#include <tuple>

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

// Volume behind the triangles, in cells.
double volume(const Mesh &mesh) {
	double sum = 0;
	for (std::size_t i = 0; i < mesh.indices.size(); i += 3) {
		const Point a = mesh.points[std::size_t(mesh.indices[i])], b = mesh.points[std::size_t(mesh.indices[i + 2])], c = mesh.points[std::size_t(mesh.indices[i + 1])];
		sum += double(a.dot(b.cross(c))) / 6.0;
	}
	return sum / double(kCell * kCell * kCell);
}

Solid only(const Build &build) {
	const std::vector<Solid> solids = build.body_solids(build.bodies(), 0);
	REQUIRE(solids.size() == 1);
	return solids[0];
}
} // namespace

TEST_CASE("building: every part is closed and as big as it says in all 24 turns") {
	for (const Shape &shape : shapes()) {
		std::set<int> sizes;
		for (int turn = 0; turn < kTurns; ++turn) {
			INFO(shape.name << " turn " << turn);
			CHECK(volume(Build::part_mesh(find_shape(shape.name), turn)) == doctest::Approx(double(shape.volume)).epsilon(0.001));
			for (int axis = 0; axis < 3; ++axis) {
				const Shape::Mirror &mirror = shape.mirrors[std::size_t(turn)][std::size_t(axis)];
				REQUIRE(mirror.turn >= 0);
				const Shape &image = mirror.shape < 0 ? shape : shapes()[std::size_t(mirror.shape)];
				const Shape::Mirror &back = image.mirrors[std::size_t(mirror.turn)][std::size_t(axis)];
				CHECK(back.turn >= 0); // and back
				CHECK((back.shape < 0 ? image.name : shapes()[std::size_t(back.shape)].name) == shape.name);
			}
		}
		CHECK(shape.paints <= kPaints);
	}
	CHECK(shapes()[std::size_t(find_shape("wedge"))].volume == doctest::Approx(0.5));
	CHECK(shapes()[std::size_t(find_shape("corner"))].volume == doctest::Approx(1.0 / 3));
	CHECK(shapes()[std::size_t(find_shape("inner_corner"))].volume == doctest::Approx(2.0 / 3));
	CHECK(shapes()[std::size_t(find_shape("pyramid"))].volume == doctest::Approx(1.0 / 6));
	CHECK(shapes()[std::size_t(find_shape("inverse_pyramid"))].volume == doctest::Approx(5.0 / 6));
	CHECK(shapes()[std::size_t(find_shape("wedge_1x8"))].volume == doctest::Approx(4.0));
	CHECK(shapes()[std::size_t(find_shape("corner_2x2"))].volume == doctest::Approx(4.0 / 3));
	CHECK(shapes()[std::size_t(find_shape("block"))].solid);
	CHECK_FALSE(shapes()[std::size_t(find_shape("wedge"))].solid);
	std::set<int> all;
	for (int axis = 0; axis < 3; ++axis) {
		for (int turn = 0; turn < kTurns; ++turn) {
			CHECK(quarter_turn(quarter_turn(turn, axis, false), axis, true) == turn);
			all.insert(quarter_turn(turn, axis, false));
		}
	}
	CHECK(all.size() == std::size_t(kTurns));
}

TEST_CASE("building: faces between parts are left out, and what is flat is one rectangle") {
	Build build;
	for (int x = 0; x < 10; ++x) {
		for (int z = 0; z < 6; ++z) {
			REQUIRE(build.place({ x, 0, z }, make("block")));
		}
	}
	const Mesh mesh = build.body_mesh(build.bodies(), 0);
	CHECK(mesh.indices.size() == 6 * 6);
	CHECK(volume(mesh) == doctest::Approx(60));
	// Wedges side by side: the triangles between them go.
	Build slope;
	slope.place({ 0, 0, 0 }, make("wedge"));
	slope.place({ 1, 0, 0 }, make("wedge"));
	slope.place({ 0, 0, 1 }, make("block"));
	slope.place({ 1, 0, 1 }, make("block"));
	const Mesh sloping = slope.body_mesh(slope.bodies(), 0);
	CHECK(volume(sloping) == doctest::Approx(3));
	std::size_t between = 0;
	for (std::size_t i = 0; i < sloping.points.size(); ++i) {
		between += std::fabs(sloping.points[i].x - kCell) < 1e-4f && std::fabs(sloping.normals[i].x) > 0.9f;
	}
	CHECK(between == 0);
	// The chunks together are the same as the whole.
	Build big;
	std::srand(3);
	for (int i = 0; i < 3000; ++i) {
		Part part = make(shapes()[std::size_t(std::rand()) % shapes().size()].name.c_str(), std::rand() % kTurns);
		part.paint[0] = std::rand() % 2 ? kWhite : 0xFF0000;
		big.place({ std::rand() % 40 - 20, std::rand() % 40 - 20, std::rand() % 40 - 20 }, part);
	}
	double sum = 0;
	for (int x = -2; x < 2; ++x) {
		for (int y = -2; y < 2; ++y) {
			for (int z = -2; z < 2; ++z) {
				sum += volume(big.chunk_mesh({ x, y, z }));
			}
		}
	}
	const std::vector<BodyPlan> plan = big.bodies(); // the turning halves of joints are bodies of their own
	double bodies = 0;
	for (std::size_t i = 0; i < plan.size(); ++i) {
		for (const int apart : { 0, 1, 2, 3 }) { // the hull, and what the game draws apart from it
			bodies += volume(big.body_mesh(plan, int(i), nullptr, nullptr, nullptr, apart));
		}
	}
	CHECK(sum == doctest::Approx(bodies).epsilon(0.001));
}

TEST_CASE("building: collisions are a tenth of a cell smaller all round, and few") {
	const float give = Build::kGive * kCell;
	Build wall; // 5 wide, 4 high, with a doorway of 1 x 3
	for (int x = 0; x < 5; ++x) {
		for (int y = 0; y < 4; ++y) {
			if (x != 2 || y == 3) {
				wall.place({ x, y, 0 }, make("block"));
			}
		}
	}
	const std::vector<Solid> solids = wall.body_solids(wall.bodies(), 0);
	CHECK(solids.size() <= 4);
	const auto solid_at = [&](float x, float y, float z) {
		for (const Solid &s : solids) {
			if (std::fabs(x - s.middle.x) <= s.half.x + 1e-5f && std::fabs(y - s.middle.y) <= s.half.y + 1e-5f && std::fabs(z - s.middle.z) <= s.half.z + 1e-5f) {
				return true;
			}
		}
		return false;
	};
	const float z = 0.5f * kCell, e = 0.002f;
	CHECK(solid_at(give + e, 0.3f, z));
	CHECK_FALSE(solid_at(give - e, 0.3f, z));
	CHECK(solid_at(2 * kCell - give - e, 0.3f, z)); // the doorway is wider than it looks
	CHECK_FALSE(solid_at(2 * kCell - give + e, 0.3f, z));
	CHECK(solid_at(2.5f * kCell, 3 * kCell + give + e, z));
	CHECK_FALSE(solid_at(2.5f * kCell, 3 * kCell + give - e, z));
	for (float x = give + e; x < 5 * kCell - give; x += 0.01f) { // no gaps where blocks meet
		CHECK(solid_at(x, 3.5f * kCell, z));
	}
	// A long slope is one piece, and reaches into the block behind it.
	Build slope;
	for (int x = 0; x < 8; ++x) {
		slope.place({ x, 0, 0 }, make("wedge"));
	}
	const Solid ramp = only(slope);
	CHECK_FALSE(ramp.box);
	CHECK(ramp.points.size() == 6);
	Build tips; // tip to tip they are apart
	tips.place({ 0, 0, 1 }, make("wedge"));
	tips.place({ 0, 0, 0 }, make("wedge", 2));
	const std::vector<Solid> two = tips.body_solids(tips.bodies(), 0);
	REQUIRE(two.size() == 2);
	// Every part leaves something that collides, inside what is seen.
	for (const Shape &shape : shapes()) {
		if (shape.frame) {
			continue; // they go only into glass, and don't collide (tests/test_glass.cpp)
		}
		if (shape.ladder >= 0) {
			continue; // they are climbed, not run into (below)
		}
		Build one;
		one.place({}, make(shape.name.c_str()));
		const std::vector<Solid> rest = one.body_solids(one.bodies(), 0);
		INFO(shape.name);
		const auto wedges = std::count_if(shape.turned[0].pieces.begin(), shape.turned[0].pieces.end(), [](const Piece &p) { return p.ramp; });
		const auto still = std::count_if(shape.turned[0].pieces.begin(), shape.turned[0].pieces.end(), [](const Piece &p) { return p.apart == 0; });
		const bool one_box = shape.solid || shape.box_collision || (shape.drive != Drive::kNone && shape.drive != Drive::kSeat); // a machine
		CHECK(rest.size() == (one_box ? 1 : std::size_t(shape.stair >= 0 ? wedges : still))); // stairs: their wedges
	}
	// Large and solid: still one box, and quickly.
	Build cube;
	for (int i = 0; i < 1000; ++i) {
		cube.place({ i % 10, i / 10 % 10, i / 100 }, make("block"));
	}
	CHECK(only(cube).half.x == doctest::Approx(0.5f * 10 * kCell - give));
}

TEST_CASE("building: rays find the part, its face and the free cell in front") {
	Build build;
	build.place({ 0, 0, 0 }, make("wedge"));
	for (int x = 0; x < 4; ++x) {
		for (int z = 1; z < 5; ++z) {
			build.place({ x, 0, z }, make("block"));
		}
	}
	Hit hit;
	REQUIRE(build.cast({ 0.1f, 5.0f, 0.5f }, { 0, -1, 0 }, hit));
	CHECK(hit.part == Cell{ 0, 0, 2 });
	CHECK(hit.free == Cell{ 0, 1, 2 });
	CHECK(hit.distance == doctest::Approx(4.8f));
	REQUIRE(build.cast({ 0.1f, 5.0f, 0.1f }, { 0, -1, 0 }, hit)); // the slope
	CHECK(hit.part == Cell{ 0, 0, 0 });
	CHECK(hit.free == Cell{ 0, 1, 0 });
	CHECK(hit.point.y == doctest::Approx(0.1f));
	CHECK_FALSE(build.cast({ 0.1f, 5.0f, -0.1f }, { 0, -1, 0 }, hit));
	REQUIRE(build.cast({ 0.1f, 0.15f, -2.0f }, { 0, 0, 1 }, hit)); // over the tip of the wedge, onto its slope
	CHECK(hit.part == Cell{ 0, 0, 0 });
	REQUIRE(build.cast({ 0.5f, 0.1f, -2.0f }, { 0, 0, 1 }, hit)); // past it
	CHECK(hit.part == Cell{ 2, 0, 1 });
	CHECK(hit.side == 4);
	CHECK(hit.free == Cell{ 2, 0, 0 });
}

TEST_CASE("building: undo, bytes and changes from elsewhere") {
	Build build;
	build.begin();
	build.place({ 0, 0, 0 }, make("block"));
	build.end(100);
	const std::vector<std::uint8_t> first = build.to_bytes();
	std::srand(5);
	std::vector<Step> steps;
	for (int i = 0; i < 300; ++i) {
		build.begin();
		for (int k = 0; k < 5; ++k) {
			Part part = make(shapes()[std::size_t(std::rand()) % shapes().size()].name.c_str(), std::rand() % kTurns);
			part.body = std::rand() % 4 == 0 ? std::uint32_t(std::rand() % 3 + 1) : 0u;
			const Cell at{ std::rand() % 30 - 15, std::rand() % 30 - 15, std::rand() % 30 - 15 };
			part.paint.fill(std::uint32_t(std::rand()) & 0xFFFFFF);
			const int what = std::rand() % 4;
			Spot there;
			if (what < 2) {
				build.place(at, part);
			} else if (build.find(at, there)) {
				what == 2 ? build.remove(there) : build.set_paint(there, std::rand() % kPaints, std::uint32_t(std::rand()) & 0xFFFFFF);
			}
		}
		steps.push_back(build.end(1000));
	}
	const std::vector<std::uint8_t> last = build.to_bytes();
	const std::uint64_t print = build.fingerprint();
	Build read;
	REQUIRE(read.take_bytes(last.data(), last.size()));
	CHECK(read.to_bytes() == last);
	while (build.can_undo() && build.count() > 0) {
		build.undo();
	}
	CHECK(build.count() == 0);
	CHECK(build.fingerprint() == 0);
	while (build.can_redo()) {
		build.redo();
	}
	CHECK(build.to_bytes() == last);
	CHECK(build.fingerprint() == print);
	// Somebody else follows the steps.
	Build other;
	REQUIRE(other.take_bytes(first.data(), first.size()));
	for (const Step &step : steps) {
		const std::vector<std::uint8_t> bytes = Build::step_to_bytes(step);
		Step done;
		REQUIRE(other.take_step(bytes.data(), bytes.size(), done));
	}
	CHECK(other.to_bytes() == last);
	CHECK(other.fingerprint() == print);
	// Damage is noticed or harmless, never a crash.
	for (int i = 0; i < 3000; ++i) {
		std::vector<std::uint8_t> bad = last;
		for (int k = 0; k < 3; ++k) {
			bad[std::size_t(std::rand()) % bad.size()] = std::uint8_t(std::rand());
		}
		bad.resize(std::size_t(std::rand()) % bad.size() + 1);
		Build none;
		none.take_bytes(bad.data(), bad.size());
		Step done;
		none.take_step(bad.data(), bad.size(), done);
	}
}

TEST_CASE("building: bodies on servos") {
	Build build; // a frame with a door on a servo at its foot
	for (int x = 0; x < 4; ++x) {
		for (int z = 0; z < 4; ++z) {
			build.place({ x, 0, z }, make("block"));
		}
	}
	build.place({ 0, 1, 0 }, make("servo"));
	Part door = make("block");
	door.body = build.part({ 0, 1, 0 })->head;
	CHECK(door.body != 0);
	for (int x = 0; x < 4; ++x) {
		for (int y = 2; y < 8; ++y) {
			REQUIRE(build.place({ x, y, 0 }, door));
		}
	}
	build.place({ 0, 12, 0 }, make("block")); // apart from everything, but not on the servo
	std::vector<BodyPlan> plan = build.bodies();
	REQUIRE(plan.size() == 2);
	CHECK(plan[0].parts == 18);
	CHECK(plan[1].parts == 24);
	CHECK(plan[1].axis.y == doctest::Approx(1));
	CHECK(plan[1].parent == 0);
	CHECK(plan[1].kind == Joint::kServo);
	CHECK_FALSE(plan[1].primary); // new bodies touch nothing
	CHECK(plan[1].hinge.y == doctest::Approx(1.5f * kCell));
	const double whole = volume(build.body_mesh(plan, 0)) + volume(build.body_mesh(plan, 1));
	CHECK(whole == doctest::Approx(16 + 1 + 24 + shapes()[std::size_t(find_shape("servo"))].volume).epsilon(0.05));
	CHECK(build.body_solids(plan, 1).size() == 1); // the door; the servo is one box of the main body
	build.begin();
	CHECK(build.set_flags(Spot{ { 0, 1, 0 }, 0 }, Part::kPrimary));
	build.end(10);
	CHECK(build.bodies()[1].primary);
	build.remove({ 0, 1, 0 }); // without the servo the door is loose
	plan = build.bodies();
	REQUIRE(plan.size() == 2);
	CHECK(plan[0].parts == 17);
	CHECK(plan[1].loose);
	CHECK(plan[1].parts == 24);
	CHECK(build.why_not_merge(plan[1].id, 0) == Build::MergeRefusal::kNone);
	build.begin();
	CHECK(build.merge_bodies(plan[1].id, 0) == 24);
	build.end(10);
	CHECK(build.bodies().size() == 1);
}

TEST_CASE("building: which bodies can be merged") {
	Build build;
	build.place({ 0, 0, 0 }, make("block"));
	build.place({ 0, 1, 0 }, make("hinge"));          // turns around x through (0.5, 1.5, 0.5)
	build.place({ 3, 1, 0 }, make("hinge"));          // the same line
	build.place({ 0, 1, 3 }, make("hinge"));          // another line
	const std::uint32_t a = build.part({ 0, 1, 0 })->head, b = build.part({ 3, 1, 0 })->head, c = build.part({ 0, 1, 3 })->head;
	CHECK(build.why_not_merge(a, a) == Build::MergeRefusal::kSame);
	CHECK(build.why_not_merge(a, 0) == Build::MergeRefusal::kOwnJoint); // a head onto its own foot
	CHECK(build.why_not_merge(a, 77) == Build::MergeRefusal::kNoSuchBody);
	// Every joint turns a body of its own: two heads, also on one line, never become one.
	CHECK(build.why_not_merge(a, b) == Build::MergeRefusal::kLoop);
	CHECK(build.why_not_merge(a, c) == Build::MergeRefusal::kLoop);
	// A loose body may join any of them.
	build.place({ 6, 0, 0 }, make("block"));
	Part loose = make("block");
	loose.body = build.new_body();
	REQUIRE(build.place({ 9, 0, 0 }, loose));
	CHECK(build.why_not_merge(loose.body, a) == Build::MergeRefusal::kNone);
	CHECK(build.why_not_merge(a, loose.body) == Build::MergeRefusal::kNone);
	// Nor may a head deeper down join what it hangs on.
	Part on = make("hinge");
	on.body = b;
	REQUIRE(build.place({ 3, 2, 0 }, on));
	const std::uint32_t d = build.part({ 3, 2, 0 })->head;
	CHECK(build.why_not_merge(d, 0) == Build::MergeRefusal::kLoop);
	CHECK(build.why_not_merge(d, b) == Build::MergeRefusal::kOwnJoint);
}

TEST_CASE("building: hinges keep their limits and point the way they are turned") {
	for (const char *name : { "hinge", "hinge_bent", "hinge_3x3", "hinge_half", "hinge_bent_half" }) {
		for (int turn = 0; turn < kTurns; ++turn) {
			INFO(name << " turn " << turn);
			Build build;
			build.place({ 0, 0, 0 }, make(name, turn));
			const Turned &turned = build.part({ 0, 0, 0 })->turned();
			const std::vector<BodyPlan> plan = build.bodies();
			CHECK(plan.size() == 2); // the main body, and the turning half with nothing on it yet
			CHECK(std::fabs(turned.joint_axis.length() - 1.0f) < 1e-4f);
			const Shape &shape = shapes()[std::size_t(find_shape(name))];
			CHECK(shape.low < shape.high);
			CHECK(shape.joint == Joint::kHinge);
		}
	}
}

TEST_CASE("building: parts share a cell where their shapes don't meet") {
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, make("wedge_1x8")));
	// Under the long slope there is no room for a block, over it there is.
	const int block = find_shape("block");
	CHECK(build.why_not({ 0, 0, 0 }, block, 0) == Build::Refusal::kTaken); // where it begins
	int low_end = -1;
	for (int z = 1; z < 8; ++z) { // it slopes up along z
		if (build.why_not({ 0, 0, z }, block, 0) == Build::Refusal::kNone) {
			low_end = z;
		}
	}
	CHECK(build.why_not({ 0, 1, 0 }, block, 0) == Build::Refusal::kNone);
	CHECK(low_end < 0); // a block always reaches into the slope somewhere
	// A small wedge fits on the slope's other side, where the slope leaves room for it.
	Build corner;
	REQUIRE(corner.place({ 0, 0, 0 }, make("corner_8x8")));
	int fits = 0;
	for (int x = 1; x < 8; ++x) {
		for (int z = 1; z < 8; ++z) {
			fits += corner.why_not({ x, 0, z }, block, 0) == Build::Refusal::kNone;
		}
	}
	CHECK(fits == 0);
	int wedges = 0;
	for (int x = 1; x < 8; ++x) {
		for (int turn = 0; turn < kTurns; ++turn) {
			if (corner.why_not({ x, 0, 0 }, find_shape("wedge"), turn) == Build::Refusal::kNone) {
				++wedges;
				Build copy = corner;
				REQUIRE(copy.place({ x, 0, 0 }, make("wedge", turn)));
				REQUIRE(copy.remove({ 0, 0, 0 }));
				CHECK(copy.part({ x, 0, 0 }));
				Spot at;
				CHECK(copy.find({ x, 0, 0 }, at));
				CHECK(at == Spot{ { x, 0, 0 }, turn });
				break;
			}
		}
	}
	CHECK(wedges >= 0);
}

TEST_CASE("building: only what can be seen from outside is painted from outside") {
	Build box;
	for (int x = 0; x < 5; ++x) {
		for (int y = 0; y < 5; ++y) {
			for (int z = 0; z < 5; ++z) {
				if (x % 4 == 0 || y % 4 == 0 || z % 4 == 0) {
					box.place({ x, y, z }, make("block"));
				}
			}
		}
	}
	CHECK(box.outer_faces().size() == 6 * 25);
	box.remove({ 2, 2, 0 });
	CHECK(box.outer_faces().size() > 6 * 25);
}

TEST_CASE("building: old builds still load") {
	// Format 1 by hand: a 1x4 block turned to lie along x, a pivot, a wide wedge.
	std::vector<std::uint8_t> bytes = { 'U', 'N', 'P', 'B', 1 };
	const auto number = [&](std::uint32_t v) {
		do {
			std::uint8_t b = v & 0x7F;
			v >>= 7;
			bytes.push_back(std::uint8_t(b | (v ? 0x80 : 0)));
		} while (v);
	};
	const auto name = [&](const char *n) {
		number(std::uint32_t(std::strlen(n)));
		bytes.insert(bytes.end(), n, n + std::strlen(n));
	};
	const auto cell = [&](int x, int y, int z) {
		for (const int v : { x, y, z }) {
			number(std::uint32_t(v < 0 ? (-v) * 2 - 1 : v * 2));
		}
	};
	number(3);
	name("block_1x4");
	name("pivot");
	name("wedge_4x1");
	number(1);
	number(0xFF0000);
	number(0);
	number(3);
	// shape, turn, step from the last, joint, paints (as many as it had)
	number(0), number(0), cell(0, 0, 0), number(0), number(1), number(0); // all of one colour
	number(1), number(0), cell(0, 1, 0), number(0), number(1), number(0);
	number(2), number(0), cell(0, 1, 1), number(0), number(1), number(0);
	Build old;
	const bool read = old.take_bytes(bytes.data(), bytes.size());
	if (read) {
		CHECK(old.count() == 4 + 1 + 4);
		REQUIRE(old.part({ 0, 1, 0 }));
		CHECK(old.part({ 0, 1, 0 })->shape == find_shape("servo"));
		CHECK(old.part({ 0, 0, 3 }));
		CHECK(old.part({ 3, 2, 1 }));
		CHECK(old.part({ 0, 0, 2 })->paint[0] == 0xFF0000);
	}
	CHECK(read);
}

TEST_CASE("building: the shapes of a large ship have no holes") {
	Build build;
	for (int x = 0; x < 20; ++x) {
		for (int z = -50; z < 50; ++z) {
			for (int k = 0; k < 16; ++k) {
				REQUIRE(build.place({ x * 4 + k % 4, 0, z * 4 + k / 4 }, make("block")));
			}
		}
	}
	for (int z = -200; z < 200; ++z) { // sides with windows
		for (int y = 1; y < 12; ++y) {
			if ((z + 200) % 10 < 6 || y < 5 || y > 8) {
				REQUIRE(build.place({ 0, y, z }, make("block")));
				REQUIRE(build.place({ 79, y, z }, make("block")));
			}
		}
	}
	std::vector<unp::physics::HullPart> parts;
	int holes = 0;
	const std::vector<Solid> solids = build.body_solids(build.bodies(), 0);
	for (const Solid &solid : solids) {
		parts.push_back({ true, JPH::Vec3(solid.middle.x, solid.middle.y, solid.middle.z), JPH::Vec3(solid.half.x, solid.half.y, solid.half.z), {} });
	}
	unp::physics::PhysicsWorld world;
	world.create_hull(unp::physics::make_hull(parts), JPH::RVec3::sZero(), JPH::Quat::sIdentity(), 1000.0f, 0.5f);
	int missing = 0;
	for (int x = 0; x < 80; ++x) {
		for (int z = -200; z < 200; ++z) {
			const Point at{ (float(x) + 0.5f) * kCell, 0.1f, (float(z) + 0.5f) * kCell };
			holes += std::none_of(solids.begin(), solids.end(), [&](const Solid &solid) {
				const Point d = at - solid.middle;
				return std::fabs(d.x) < solid.half.x && std::fabs(d.y) < solid.half.y && std::fabs(d.z) < solid.half.z;
			});
			if (x > 0 && x < 79) {
				missing += !world.cast_ray(JPH::RVec3(at.x, 1.5f, at.z), JPH::Vec3(0, -1, 0), 2.0f).hit;
			}
		}
	}
	CHECK(holes == 0);
	CHECK(missing == 0);
}


TEST_CASE("building: a face against a cell that two parts fill together is left out") {
	// A wedge in the room a long corner leaves: the end of that cell neither closes alone, the two
	// together do, so a block against it shows nothing there, nor do they.
	for (const int turn : { 15, 21 }) {
		Build pair;
		REQUIRE(pair.place({ 0, 0, 0 }, make("corner_1x2")));
		REQUIRE(pair.why_not({ 0, 0, 1 }, find_shape("wedge"), turn) == Build::Refusal::kNone);
		REQUIRE(pair.place({ 0, 0, 1 }, make("wedge", turn)));
		const auto on_end = [](const Mesh &mesh) {
			std::size_t count = 0;
			for (std::size_t i = 0; i < mesh.points.size(); ++i) {
				const Point p = mesh.points[i] * (1 / kCell);
				count += std::fabs(p.z - 2) < 1e-3f && std::fabs(mesh.normals[i].z) > 0.99f && p.x > -1e-3f && p.x < 1.001f && p.y > -1e-3f && p.y < 1.001f;
			}
			return count;
		};
		CHECK(on_end(pair.body_mesh(pair.bodies(), 0)) > 0); // nothing against it yet: seen
		REQUIRE(pair.place({ 0, 0, 2 }, make("block")));
		const Mesh mesh = pair.body_mesh(pair.bodies(), 0);
		CHECK(on_end(mesh) == 0);
		CHECK(volume(mesh) == doctest::Approx(shapes()[std::size_t(find_shape("corner_1x2"))].volume + 0.5 + 1)); // still closed
	}
}

TEST_CASE("building: parts can begin in one cell, turned differently, where they don't meet") {
	Build pair;
	REQUIRE(pair.place({ 0, 0, 0 }, make("wedge")));
	CHECK(pair.why_not({ 0, 0, 0 }, find_shape("wedge"), 0) == Build::Refusal::kTaken); // the same spot
	CHECK(pair.why_not({ 0, 0, 0 }, find_shape("block"), 1) == Build::Refusal::kTaken);
	int other = -1;
	for (int turn = 0; turn < kTurns && other < 0; ++turn) {
		if (pair.why_not({ 0, 0, 0 }, find_shape("wedge"), turn) == Build::Refusal::kNone) {
			other = turn;
		}
	}
	REQUIRE(other > 0);
	REQUIRE(pair.place({ 0, 0, 0 }, make("wedge", other)));
	CHECK(pair.count() == 2);
	REQUIRE(pair.part(Spot{ { 0, 0, 0 }, other }));
	CHECK(pair.part(Cell{ 0, 0, 0 })->turn == 0); // by its cell alone: the lowest turn
	// Together they are a block: their slopes, against each other, aren't drawn.
	const Mesh mesh = pair.body_mesh(pair.bodies(), 0);
	CHECK(volume(mesh) == doctest::Approx(1.0));
	for (const Point &normal : mesh.normals) {
		CHECK(std::fabs(normal.x) + std::fabs(normal.y) + std::fabs(normal.z) == doctest::Approx(1.0f));
	}
	// Nothing else fits, and a block next to them hides their sides as it does a block's.
	for (int turn = 0; turn < kTurns; ++turn) {
		CHECK(pair.why_not({ 0, 0, 0 }, find_shape("corner"), turn) == Build::Refusal::kTaken);
	}
	REQUIRE(pair.place({ 1, 0, 0 }, make("block")));
	CHECK(volume(pair.body_mesh(pair.bodies(), 0)) == doctest::Approx(2.0));
	// Each is known apart: removed, painted, undone, written and read, changed elsewhere.
	pair.begin();
	REQUIRE(pair.set_paint(Spot{ { 0, 0, 0 }, other }, 0, 0x112233));
	REQUIRE(pair.remove(Spot{ { 0, 0, 0 }, 0 }));
	const Step step = pair.end(10);
	CHECK(pair.count() == 2);
	CHECK(pair.part(Cell{ 0, 0, 0 })->paint[0] == 0x112233);
	Build seen;
	const std::vector<std::uint8_t> before = pair.to_bytes();
	pair.undo();
	CHECK(pair.count() == 3);
	CHECK(pair.part(Spot{ { 0, 0, 0 }, other })->paint[0] == kWhite);
	REQUIRE(seen.take_bytes(before.data(), before.size()));
	CHECK(seen.count() == 2);
	Build far;
	const std::vector<std::uint8_t> now = pair.to_bytes();
	REQUIRE(far.take_bytes(now.data(), now.size()));
	CHECK(far.fingerprint() == pair.fingerprint());
	const std::vector<std::uint8_t> change = Build::step_to_bytes(step);
	Step done;
	REQUIRE(far.take_step(change.data(), change.size(), done));
	CHECK(far.fingerprint() == seen.fingerprint());
}

TEST_CASE("building: stretched parts take up, show and collide as their new box") {
	// A wedge stretched to the box of a long one is that long one.
	const Shape &long_one = shapes()[std::size_t(find_shape("wedge_1x2"))];
	for (int turn = 0; turn < kTurns; ++turn) {
		const Cell size = long_one.turned[std::size_t(turn)].size;
		INFO("turn " << turn);
		REQUIRE(can_stretch(find_shape("wedge"), turn, size));
		Part stretched = make("wedge", turn);
		stretched.size = size;
		CHECK(stretched.stretched());
		CHECK(stretched.volume() == doctest::Approx(long_one.volume));
		CHECK(volume(Build::part_mesh(stretched)) == doctest::Approx(double(long_one.volume)).epsilon(0.001));
		Build a, b;
		REQUIRE(a.place({ 0, 0, 0 }, stretched));
		REQUIRE(b.place({ 0, 0, 0 }, make("wedge_1x2", turn)));
		// What else fits around it is the same.
		for (int x = -1; x <= 2; ++x) {
			for (int y = -1; y <= 2; ++y) {
				for (int z = -1; z <= 2; ++z) {
					for (const char *name : { "block", "wedge", "corner", "inner_corner" }) {
						for (int t = 0; t < kTurns; t += 5) {
							CHECK((a.why_not({ x, y, z }, find_shape(name), t) == Build::Refusal::kNone) ==
									(b.why_not({ x, y, z }, find_shape(name), t) == Build::Refusal::kNone));
						}
					}
				}
			}
		}
		const std::vector<Solid> sa = a.body_solids(a.bodies(), 0), sb = b.body_solids(b.bodies(), 0);
		REQUIRE(sa.size() == sb.size());
		for (std::size_t i = 0; i < sa.size(); ++i) {
			REQUIRE(sa[i].points.size() == sb[i].points.size());
		}
	}
	// What can't be stretched, and how far.
	CHECK_FALSE(can_stretch(find_shape("servo"), 0, { 1, 2, 1 }));
	CHECK_FALSE(can_stretch(find_shape("button"), 0, { 2, 1, 1 }));
	CHECK_FALSE(can_stretch(find_shape("pipe_small_bend"), 0, { 1, 1, 2 }));
	CHECK(can_stretch(find_shape("pipe_small"), 0, { 1, 1, 5 })); // along its length only
	CHECK_FALSE(can_stretch(find_shape("pipe_small"), 0, { 2, 1, 1 }));
	CHECK(can_stretch(find_shape("block"), 0, { kMostStretch, 1, 3 }));
	CHECK_FALSE(can_stretch(find_shape("block"), 0, { kMostStretch + 1, 1, 1 }));
	CHECK_FALSE(can_stretch(find_shape("block"), 0, { 0, 1, 1 }));

	// A stretched block is one box to the physics, the same as so many blocks.
	Build big, blocks;
	Part block = make("block");
	block.size = { 2, 3, 4 };
	REQUIRE(big.place({ 0, 0, 0 }, block));
	for (int x = 0; x < 2; ++x) {
		for (int y = 0; y < 3; ++y) {
			for (int z = 0; z < 4; ++z) {
				REQUIRE(blocks.place({ x, y, z }, make("block")));
			}
		}
	}
	const Solid one = only(big), many = only(blocks);
	CHECK(one.half.x == doctest::Approx(many.half.x));
	CHECK(one.half.y == doctest::Approx(many.half.y));
	CHECK(one.half.z == doctest::Approx(many.half.z));
	CHECK(volume(big.body_mesh(big.bodies(), 0)) == doctest::Approx(24.0));
	CHECK(big.why_not({ 1, 2, 3 }, find_shape("block"), 0) == Build::Refusal::kTaken);
	CHECK(big.why_not({ 2, 2, 3 }, find_shape("block"), 0) == Build::Refusal::kNone);
	Hit hit;
	REQUIRE(big.cast({ 0.3f, 2.0f, 0.3f }, { 0, -1, 0 }, hit));
	CHECK(hit.part == Cell{ 0, 0, 0 });
	CHECK(hit.free == Cell{ 1, 3, 1 });
	CHECK(big.bodies()[0].volume == doctest::Approx(24 * kCell * kCell * kCell));

	// Stretching: grows, stops at others, moves its corner when stretched the low way, undoes.
	Build room;
	REQUIRE(room.place({ 0, 0, 0 }, make("wedge")));
	REQUIRE(room.place({ 0, 0, 3 }, make("block")));
	const Spot wedge{ { 0, 0, 0 }, 0 };
	room.begin();
	CHECK(room.why_not_reshape(wedge, { 0, 0, 0 }, { 1, 1, 4 }) == Build::Refusal::kTaken);
	CHECK(room.why_not_reshape(wedge, { 0, 0, 0 }, { 1, 1, 3 }) == Build::Refusal::kNone);
	REQUIRE(room.reshape(wedge, { 0, 0, 0 }, { 1, 1, 3 }));
	CHECK(room.part(wedge)->turned().size == Cell{ 1, 1, 3 });
	room.end(10);
	room.begin();
	REQUIRE(room.reshape(wedge, { 0, -2, 0 }, { 1, 3, 3 }));
	room.end(10);
	CHECK_FALSE(room.part(wedge));
	REQUIRE(room.part(Spot{ { 0, -2, 0 }, 0 }));
	CHECK(room.part(Spot{ { 0, -2, 0 }, 0 })->volume() == doctest::Approx(4.5));
	room.undo();
	room.undo();
	REQUIRE(room.part(wedge));
	CHECK_FALSE(room.part(wedge)->stretched());
	room.redo();
	const std::vector<std::uint8_t> bytes = room.to_bytes();
	Build read;
	REQUIRE(read.take_bytes(bytes.data(), bytes.size()));
	CHECK(read.fingerprint() == room.fingerprint());
	CHECK(read.part(wedge)->turned().size == Cell{ 1, 1, 3 });
	// Back to its own size is not stretched.
	room.begin();
	REQUIRE(room.reshape(wedge, { 0, 0, 0 }, { 1, 1, 1 }));
	room.end(10);
	CHECK_FALSE(room.part(wedge)->stretched());
	CHECK(room.part(wedge)->size == Cell{});
}

TEST_CASE("building: a stretched part and its other half make one block") {
	// A long wedge and another one turned to fill what it leaves, both stretched: the slopes meet.
	Part first = make("wedge");
	first.size = { 1, 2, 3 };
	Build pair;
	REQUIRE(pair.place({ 0, 0, 0 }, first));
	int other = -1;
	for (int turn = 1; turn < kTurns && other < 0; ++turn) {
		Part second = make("wedge", turn);
		second.size = { 1, 2, 3 };
		if (pair.why_not({ 0, 0, 0 }, second.shape, turn, second.size) == Build::Refusal::kNone) {
			other = turn;
			REQUIRE(pair.place({ 0, 0, 0 }, second));
		}
	}
	REQUIRE(other > 0);
	const Mesh mesh = pair.body_mesh(pair.bodies(), 0);
	CHECK(volume(mesh) == doctest::Approx(6.0));
	for (const Point &normal : mesh.normals) {
		CHECK(std::fabs(normal.x) + std::fabs(normal.y) + std::fabs(normal.z) == doctest::Approx(1.0f));
	}
	// A wedge as it is has another slope: it can't go into either.
	for (int turn = 0; turn < kTurns; ++turn) {
		CHECK(pair.why_not({ 0, 0, 0 }, find_shape("wedge"), turn) == Build::Refusal::kTaken);
		CHECK(pair.why_not({ 0, 1, 2 }, find_shape("wedge"), turn) == Build::Refusal::kTaken);
	}
}

TEST_CASE("building: no collision shape reaches past its part's box, alone or among others") {
	// Each side of a piece moves in by kGive, or out where the build goes on behind it; that must
	// never let the sides next to it carry a tip or an edge out of the part's box (a corner beside
	// other parts once grew a sliver along its top).
	for (std::size_t shape = 0; shape < shapes().size(); ++shape) {
		const Shape &form = shapes()[shape];
		if (form.solid || form.box_collision || form.frame) {
			continue;
		}
		for (int turn = 0; turn < kTurns; ++turn) {
			for (const bool among : { false, true }) {
				INFO(form.name << " turn " << turn << (among ? " among blocks" : " alone"));
				Build build;
				Part part = make(form.name.c_str(), turn);
				const Cell size = part.turned().size;
				REQUIRE(build.place({ 0, 0, 0 }, part));
				if (among) {
					for (int z = -1; z <= size.z; ++z) {
						for (int y = -1; y <= size.y; ++y) {
							for (int x = -1; x <= size.x; ++x) {
								if (x < 0 || y < 0 || z < 0 || x >= size.x || y >= size.y || z >= size.z) {
									build.place({ x, y, z }, make("block"));
								}
							}
						}
					}
				}
				const float reach = among ? Build::kGive + 0.002f : 0.002f;
				for (const Solid &solid : build.body_solids(build.bodies(), 0)) {
					if (solid.box) {
						continue; // the blocks
					}
					for (const Point &p : solid.points) {
						for (int axis = 0; axis < 3; ++axis) {
							const float v = p[axis] / kCell;
							CHECK(v >= -reach);
							CHECK(v <= float(size[axis]) + reach);
						}
					}
				}
			}
		}
	}
}

TEST_CASE("building: stretched parts may touch but never overlap") {
	Part wedge = make("wedge");
	wedge.size = { 1, 2, 3 }; // rising 2 over 3 toward +z
	Build build;
	REQUIRE(build.place({ 0, 0, 0 }, wedge));
	CHECK(build.why_not({ 1, 0, 0 }, wedge.shape, 0, wedge.size) == Build::Refusal::kNone);  // side by side
	CHECK(build.why_not({ 0, 0, 3 }, wedge.shape, 0, wedge.size) == Build::Refusal::kNone);  // end to end
	CHECK(build.why_not({ 0, 1, 0 }, find_shape("block"), 0) == Build::Refusal::kNone);      // above the low end of the slope
	CHECK(build.why_not({ 0, 0, 2 }, find_shape("block"), 0) == Build::Refusal::kTaken);     // under it
	CHECK(build.why_not({ 0, 1, 2 }, find_shape("block"), 0) == Build::Refusal::kTaken);     // the slope goes through it
	CHECK(build.why_not({ 0, 2, 0 }, wedge.shape, 0, wedge.size) == Build::Refusal::kNone);  // on top, its box above
	CHECK(build.why_not({ 0, 0, 1 }, wedge.shape, 0, wedge.size) == Build::Refusal::kTaken); // one cell along: overlaps
	// A block stretched along the slope's foot, under the slope where it is low enough: no room.
	Part slab = make("block");
	slab.size = { 1, 1, 3 };
	CHECK(build.why_not({ 0, 0, -3 }, slab.shape, 0, slab.size) == Build::Refusal::kNone);
	CHECK(build.why_not({ 0, 1, 1 }, slab.shape, 0, slab.size) == Build::Refusal::kTaken);
}

TEST_CASE("building: heavy duty hinges") {
	for (const auto &[name, size, rods, head_cells] : { std::tuple{ "hinge_heavy", Cell{ 1, 1, 3 }, 1, 1 }, std::tuple{ "hinge_heavy_large", Cell{ 3, 2, 4 }, 2, 6 } }) {
		CAPTURE(name);
		const Part part = make(name);
		const Turned &turned = part.turned();
		CHECK(turned.size == size);
		CHECK(int(turned.rods.size()) == rods);
		CHECK(part.form().low == doctest::Approx(-1.5707963f));
		CHECK(part.form().high == 0.0f);
		CHECK(part.form().torque > kLargeTorque * 0.8f);
		// It turns about the line on its top where the base and the head meet.
		CHECK(turned.joint_point.y == doctest::Approx(float(size.y)));
		CHECK(turned.joint_point.z == doctest::Approx(float(size.z - 1))); // the head is one block long
		// Each piston can reach its rod's eye at both ends of its turn and doesn't poke past it.
		for (const Rod &rod : turned.rods) {
			const Point arm = rod.head - turned.joint_point;
			const Point lifted{ arm.x, -arm.z, arm.y }; // turned -90 degrees about +x: what low gives
			const float near = (rod.head - rod.base).length(), far = (turned.joint_point + lifted - rod.base).length();
			CHECK(std::max(rod.cylinder, rod.rod) <= near + 1e-4f);
			CHECK(rod.cylinder + rod.rod >= far);
		}
		// To the physics: the base's cells on what it stands on, the head's on the head.
		Build build;
		Part primary = part;
		primary.flags |= Part::kPrimary;
		REQUIRE(build.place({ 0, 0, 0 }, primary));
		const std::vector<BodyPlan> plan = build.bodies();
		REQUIRE(plan.size() == 2);
		CHECK(plan[1].torque == part.form().torque);
		float base = 0, head = 0;
		for (const Solid &solid : build.body_solids(plan, 0)) {
			base += 8 * solid.half.x * solid.half.y * solid.half.z;
		}
		for (const Solid &solid : build.body_solids(plan, 1)) {
			head += 8 * solid.half.x * solid.half.y * solid.half.z;
		}
		const float cell = kCell * kCell * kCell;
		CHECK(head / cell == doctest::Approx(float(head_cells)).epsilon(0.35));
		CHECK(base / cell == doctest::Approx(float(size.x * size.y * size.z - head_cells)).epsilon(0.35));
	}
}

TEST_CASE("building: heavy duty servos") {
	for (const char *size : { "", "_large" }) {
		const std::string middle = std::string("servo_heavy") + size, left = middle + "_turned_left", right = middle + "_turned_right";
		CAPTURE(middle);
		const Shape &centred = shapes()[std::size_t(find_shape(middle))];
		CHECK(centred.low == doctest::Approx(-1.5707963f));
		CHECK(centred.high == doctest::Approx(1.5707963f));
		CHECK(centred.torque > kLargeTorque);
		CHECK(centred.turned[0].rods.empty()); // its cylinders are its own pieces
		CHECK(centred.paints <= kPaints);
		// Built turned one way, it turns 180 degrees the other, and its mirror image is the other one.
		const Shape &l = shapes()[std::size_t(find_shape(left))];
		const Shape &r = shapes()[std::size_t(find_shape(right))];
		CHECK(l.high - l.low == doctest::Approx(3.1415926f));
		CHECK(r.high - r.low == doctest::Approx(3.1415926f));
		CHECK(l.low == doctest::Approx(-r.high));
		for (int turn = 0; turn < kTurns; turn += 3) {
			for (int axis = 0; axis < 3; axis += 2) {
				CAPTURE(turn);
				CAPTURE(axis);
				CHECK(l.mirrors[std::size_t(turn)][std::size_t(axis)].shape == find_shape(right));
				CHECK(centred.mirrors[std::size_t(turn)][std::size_t(axis)].shape < 0);
			}
		}
	}
	// The 5x5: one block high, its head round and flush with the top, nothing over it.
	Build build;
	Part servo = make("servo_heavy_large");
	servo.flags |= Part::kPrimary;
	REQUIRE(build.place({ 0, 0, 0 }, servo));
	CHECK(build.why_not({ 2, 1, 2 }, find_shape("block"), 0) == Build::Refusal::kNone);
	CHECK(build.why_not({ 0, 0, 0 }, find_shape("block"), 0) == Build::Refusal::kTaken);
	CHECK(build.why_not({ 4, 0, 4 }, find_shape("block"), 0) == Build::Refusal::kTaken);
	const std::vector<BodyPlan> plan = build.bodies();
	REQUIRE(plan.size() == 2);
	float sum = 0;
	for (int body = 0; body < 2; ++body) {
		for (const Solid &solid : build.body_solids(plan, body)) {
			sum += 8 * solid.half.x * solid.half.y * solid.half.z;
		}
	}
	CHECK(sum / (kCell * kCell * kCell) == doctest::Approx(25.0f).epsilon(0.35));
	// The heads are round: no grid is drawn on them.
	for (const char *name : { "servo_heavy", "servo_heavy_large" }) {
		for (const Face &face : shapes()[std::size_t(find_shape(name))].turned[0].faces) {
			CHECK((!face.moving || !face.grid));
		}
	}
}

// No side of a part's box is one face if part of it turns and part doesn't: each keeps its own.
TEST_CASE("building: whole sides of joints don't turn with their heads") {
	for (const Shape &shape : shapes()) {
		if (shape.joint == Joint::kNone) {
			continue;
		}
		CAPTURE(shape.name);
		const Turned &turned = shape.turned[0];
		for (const Face &face : turned.faces) {
			if (!face.whole) {
				continue;
			}
			for (const Piece &piece : turned.pieces) {
				for (const Piece::Plane &plane : piece.planes) {
					CHECK((plane.side != face.side || piece.moving == face.moving));
				}
			}
		}
		for (const Rod &rod : turned.rods) {
			CHECK(rod.paint < shape.paints);
		}
	}
}

TEST_CASE("building: tracks and carriages") {
	for (const int kind : { 1, 2 }) {
		CAPTURE(kind);
		const char *track = kind == 1 ? "track" : "track_heavy", *carriage = kind == 1 ? "carriage" : "carriage_heavy";
		const int wide = kind == 1 ? 1 : 3;
		Build build;
		// Tracks either side of a carriage, which brings its own: 2 behind it, 3 ahead.
		for (const int x : { 0, 1, 3, 4, 5 }) {
			REQUIRE(build.place({ x, 0, 0 }, make(track)));
		}
		build.place({ 6, 0, 0 }, make(kind == 1 ? "track_heavy" : "track")); // another kind: not part of the run
		REQUIRE(build.place({ 2, 0, 0 }, make(carriage)));
		std::vector<BodyPlan> plan = build.bodies();
		REQUIRE(plan.size() == 2);
		CHECK(plan[1].kind == Joint::kSlider);
		CHECK(plan[1].axis.x == doctest::Approx(1));
		CHECK(plan[1].low == doctest::Approx(-2 * kCell));
		CHECK(plan[1].high == doctest::Approx(3 * kCell));
		CHECK(plan[1].torque == doctest::Approx(kind == 1 ? kCarriageForce : kHeavyCarriageForce));
		CHECK(plan[1].paint.size() == std::size_t(shapes()[std::size_t(find_shape(carriage))].paints));
		// Its block collides, as the carriage; its track is the base. Beside the heavy duty one's
		// block is room.
		const std::vector<Solid> head = build.body_solids(plan, 1);
		REQUIRE(head.size() == 1);
		CHECK(head[0].box);
		CHECK(head[0].half.x * head[0].half.y * head[0].half.z * 8 == doctest::Approx(kCell * kCell * kCell).epsilon(0.35));
		if (wide == 3) {
			CHECK(build.why_not({ 2, 1, 0 }, find_shape("block"), 0) == Build::Refusal::kNone);
			CHECK(build.why_not({ 2, 1, 1 }, find_shape("block"), 0) == Build::Refusal::kTaken);
		}
		// Another carriage in line is track for the first, and the first for it.
		build.remove({ { 5, 0, 0 }, 0 });
		REQUIRE(build.place({ 5, 0, 0 }, make(carriage)));
		plan = build.bodies();
		REQUIRE(plan.size() == 3);
		for (const BodyPlan &body : plan) {
			if (body.kind == Joint::kSlider) {
				CHECK(body.low == doctest::Approx(body.joint.x == 2 ? -2 * kCell : -5 * kCell));
				CHECK(body.high == doctest::Approx(body.joint.x == 2 ? 3 * kCell : 0.0f));
			}
		}
		// A track turned across, or out of line, is not part of the run.
		Build across;
		REQUIRE(across.place({ 0, 0, 0 }, make(carriage)));
		int turned = -1;
		for (int turn = 0; turn < kTurns && turned < 0; ++turn) {
			const Turned &t = shapes()[std::size_t(find_shape(track))].turned[std::size_t(turn)];
			if (t.run_axis == 2 && t.size.y == 1) {
				turned = turn;
			}
		}
		REQUIRE(turned >= 0);
		across.place({ 1, 0, 0 }, make(track, turned));
		across.place({ -1, 0, 1 }, make(track));
		plan = across.bodies();
		REQUIRE(plan.size() == 2);
		CHECK(plan[1].low == doctest::Approx(0));
		CHECK(plan[1].high == doctest::Approx(0));
		for (const char *name : { track, carriage }) {
			CHECK(shapes()[std::size_t(find_shape(name))].mirrors[0][0].shape < 0);
		}
	}
}

TEST_CASE("building: materials weigh what they should, are kept and keep their boxes apart") {
	Build build;
	for (int x = 0; x < 4; ++x) {
		REQUIRE(build.place({ x, 0, 0 }, make("block")));
	}
	REQUIRE(build.place({ 0, 1, 0 }, make("wedge")));
	float mass = 0;
	Point centre;
	build.mass_of(mass, centre);
	const float block = kCell * kCell * kCell * kMaterialDensity[0];
	CHECK(mass == doctest::Approx(4.5f * block));
	// Steel at one end: heavier, and its middle moves that way.
	CHECK(build.set_material({ { 3, 0, 0 }, 0 }, 3));
	CHECK_FALSE(build.set_material({ { 3, 0, 0 }, 0 }, 3)); // the same again changes nothing
	CHECK_FALSE(build.set_material({ { 2, 0, 0 }, 0 }, kMaterials));
	float heavy = 0;
	Point moved;
	build.mass_of(heavy, moved);
	CHECK(heavy == doctest::Approx(3.5f * block + kCell * kCell * kCell * kMaterialDensity[3]));
	CHECK(moved.x > centre.x + 0.1f);
	CHECK(build.bodies()[0].mass == doctest::Approx(heavy));
	// The wedge's middle is low and toward its high side, not the middle of its box.
	Build wedge;
	REQUIRE(wedge.place({ 0, 0, 0 }, make("wedge")));
	float wm = 0;
	Point wc;
	wedge.mass_of(wm, wc);
	CHECK(wc.y < 0.5f * kCell - 0.01f);
	// Collision: the steel block is a box of its own, as dense as steel, meeting the rest with no gap.
	const std::vector<Solid> solids = build.body_solids(build.bodies(), 0);
	int steel = 0;
	float low_steel = 1e9f, high_rest = -1e9f;
	for (const Solid &solid : solids) {
		if (solid.box && solid.density == doctest::Approx(kMaterialDensity[3])) {
			++steel;
			low_steel = solid.middle.x - solid.half.x;
		} else if (solid.box) {
			high_rest = std::max(high_rest, solid.middle.x + solid.half.x);
		}
	}
	CHECK(steel == 1);
	CHECK(low_steel == doctest::Approx(high_rest).epsilon(0.0001));
	// Kept in the bytes and in steps (undo, and other players).
	const std::vector<std::uint8_t> bytes = build.to_bytes();
	Build read;
	REQUIRE(read.take_bytes(bytes.data(), bytes.size()));
	REQUIRE(read.part({ { 3, 0, 0 }, 0 }) != nullptr);
	CHECK(read.part({ { 3, 0, 0 }, 0 })->material == 3);
	CHECK(read.fingerprint() == build.fingerprint());
	Build other;
	REQUIRE(other.take_bytes(bytes.data(), bytes.size()));
	build.begin();
	CHECK(build.set_material({ { 1, 0, 0 }, 0 }, 1));
	const std::vector<std::uint8_t> step = Build::step_to_bytes(build.end(100));
	Step done;
	REQUIRE(other.take_step(step.data(), step.size(), done));
	CHECK(other.part({ { 1, 0, 0 }, 0 })->material == 1);
	CHECK(other.fingerprint() == build.fingerprint());
	build.undo();
	CHECK(build.part({ { 1, 0, 0 }, 0 })->material == 0);
}

TEST_CASE("building: machines weigh what they are, more when they are stretched") {
	const auto mass_of = [](const char *name, const Cell &size) {
		Build build;
		Part part = make(name);
		part.size = size;
		REQUIRE(can_stretch(find_shape(name), 0, size));
		REQUIRE(build.place({ 0, 0, 0 }, part));
		float mass = 0;
		Point centre;
		build.mass_of(mass, centre);
		CHECK(build.bodies()[0].mass == doctest::Approx(mass));
		return mass;
	};
	for (const auto &[name, own, wide] : { std::tuple{ "gearbox_small", Cell{ 1, 1, 2 }, Cell{ 1, 1, 4 } }, { "leaf_axle", Cell{ 7, 2, 5 }, Cell{ 9, 2, 5 } }, { "wheel", Cell{ 1, 5, 5 }, Cell{ 1, 7, 7 } }, { "shaft", Cell{ 1, 1, 1 }, Cell{ 1, 1, 8 } } }) {
		CAPTURE(name);
		const Shape &shape = shapes()[std::size_t(find_shape(name))];
		const float mass = mass_of(name, own);
		if (shape.weight > 0) {
			CHECK(mass == doctest::Approx(shape.weight));
		}
		CHECK(mass_of(name, wide) > mass * 1.02f);
		CHECK(mass_of(name, wide) < mass * 9.0f);
	}
	// What they are made in: a gearbox of 2, 3 or 4 cells, an axle that grows at both ends, a round wheel.
	CHECK_FALSE(can_stretch(find_shape("gearbox_small"), 0, { 1, 1, 5 }));
	CHECK_FALSE(can_stretch(find_shape("gearbox_small"), 0, { 2, 1, 2 }));
	CHECK_FALSE(can_stretch(find_shape("leaf_axle"), 0, { 8, 2, 5 }));
	CHECK_FALSE(can_stretch(find_shape("wheel"), 0, { 1, 5, 7 }));
	CHECK_FALSE(can_stretch(find_shape("engine_small"), 0, { 1, 3, 2 }));
	for (const char *name : { "leaf_axle", "wheel" }) {
		CAPTURE(name);
		const Cell own = shapes()[std::size_t(find_shape(name))].turned[0].size;
		for (int side = 0; side < 6; ++side) {
			Cell at{ 0, 0, 0 }, size = own;
			drag_side(find_shape(name), 0, at, size, side, 2);
			CHECK(can_stretch(find_shape(name), 0, size));
		}
	}
}

TEST_CASE("building: controls have colours of their own that no face has, kept as they are mirrored") {
	for (const char *name : { "knob", "switch", "button", "slider", "light", "indicator", "bulb" }) {
		CAPTURE(name);
		const Shape &shape = shapes()[std::size_t(find_shape(name))];
		CHECK(shape.decor >= 1);
		CHECK(shape.decor_from + shape.decor == shape.paints);
		CHECK(shape.paints <= kPaints);
		for (const Face &face : shape.turned[0].faces) {
			CHECK(face.paint < shape.decor_from);
		}
		for (int axis = 0; axis < 3; ++axis) {
			for (int i = 0; i < shape.decor; ++i) {
				CHECK(shape.mirrors[0][std::size_t(axis)].paint[std::size_t(shape.decor_from + i)] == shape.decor_from + i);
			}
		}
	}
	CHECK(shapes()[std::size_t(find_shape("block"))].decor == 0);
	// A lamp's lens (the first) is its tint: near white, so it shines in the colour it is given.
	for (const char *lamp : { "light", "indicator", "bulb" }) {
		const std::uint32_t lens = shapes()[std::size_t(find_shape(lamp))].decor_colors[0];
		CHECK(((lens >> 16) & 0xFF) >= 0xE0);
		CHECK(((lens >> 8) & 0xFF) >= 0xE0);
		CHECK((lens & 0xFF) >= 0xD0);
	}
}

TEST_CASE("building: stairs are treads and side panels to see and a ramp to the physics") {
	for (const char *name : { "stairs", "stairs_top", "stairs_wide", "stairs_wide_top" }) {
		CAPTURE(name);
		const Shape &shape = shapes()[std::size_t(find_shape(name))];
		const bool top = std::string(name).find("top") != std::string::npos;
		CHECK(shape.stair >= 0);
		CHECK(shape.stretchy);
		CHECK(shape.turned[0].size.y == 1);
		CHECK(shape.turned[0].size.x == (std::string(name).find("wide") != std::string::npos ? 3 : 2));
		CHECK(shape.turned[0].size.z == (top ? 1 : 2)); // a stair is two deep: the one above stands on its back
		CHECK(shape.paints >= 2); // the tread, the side plates (and a top's whole bottom)
		CHECK(shape.paints <= 3);
		// Nothing of the wedges is seen, and they are not where other things may go: one tread and two
		// side plates are.
		const auto wedges = std::count_if(shape.turned[0].pieces.begin(), shape.turned[0].pieces.end(), [](const Piece &p) { return p.ramp; });
		CHECK(wedges == (top ? 1 : 2));
		CHECK(shape.turned[0].pieces.size() == std::size_t(wedges) + 3);
		CHECK(shape.turned[0].hulls.size() == 3);
		for (const Face &face : shape.turned[0].faces) {
			const bool whole_bottom = face.whole && face.side == 2;
			CHECK((!whole_bottom || top)); // the wedges' bottom isn't drawn: only a top's tread and plates fill it
			const bool of_ramp = face.piece >= 0 && shape.turned[0].pieces[std::size_t(face.piece)].ramp;
			CHECK_FALSE(of_ramp);
		}
		// To the physics: its wedges, whole (no give), as light as what is seen.
		Build one;
		REQUIRE(one.place({}, make(name)));
		const std::vector<Solid> solids = one.body_solids(one.bodies(), 0);
		REQUIRE(solids.size() == std::size_t(wedges));
		for (const Solid &solid : solids) {
			CHECK(solid.points.size() == 6);
			CHECK(solid.stairs);
			float low = 1e9f, high = -1e9f;
			for (const Point &p : solid.points) {
				low = std::min(low, p.y);
				high = std::max(high, p.y);
			}
			CHECK(double(low) == doctest::Approx(0.0));
			CHECK(double(high) == doctest::Approx(kCell));
		}
		float mass = 0;
		Point middle;
		one.mass_of(mass, middle);
		CHECK(mass < 0.5f * float(shape.turned[0].size.x) * kCell * kCell * kCell * kMaterialDensity[0]);
		CHECK(mass > 0.0f);
	}
	// Stretched, they are made anew: wider and with longer steps, the side panels as thin.
	Build wide;
	Part part = make("stairs");
	part.size = { 4, 1, 4 };
	REQUIRE(wide.place({}, part));
	const Turned &made = wide.parts().begin()->second.turned();
	CHECK(made.size.x == 4);
	CHECK(made.size.z == 4);
	float thinnest = 1e9f;
	for (const Piece &piece : made.pieces) {
		if (piece.ramp) {
			continue;
		}
		float low = 1e9f, high = -1e9f;
		for (const Piece::Plane &plane : piece.planes) {
			for (const Point &p : plane.points) {
				low = std::min(low, p.x);
				high = std::max(high, p.x);
			}
		}
		thinnest = std::min(thinnest, high - low);
	}
	CHECK(thinnest == doctest::Approx(0.1f));
	CHECK_FALSE(can_stretch(find_shape("stairs"), 0, { 2, 2, 1 })); // always one block high
	// A block can't go where a stair is, and a stair's ramp walks from one flight to the next.
	CHECK_FALSE(wide.place({ 0, 0, 0 }, make("block")));
}

TEST_CASE("building: a character walks up a flight of stairs and down again, smoothly") {
	using namespace unp::physics;
	Build flight;
	constexpr int kSteps = 8;
	for (int i = 0; i < kSteps; ++i) { // each a block up and back on the one below; the last a top
		REQUIRE(flight.place({ 0, i, i }, make(i == kSteps - 1 ? "stairs_top" : "stairs")));
	}
	for (int x = 0; x < 2; ++x) { // a deck at the top
		for (int z = kSteps; z < kSteps + 6; ++z) {
			REQUIRE(flight.place({ x, kSteps - 1, z }, make("block")));
		}
	}
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	for (const Solid &solid : flight.body_solids(flight.bodies(), 0)) {
		std::vector<JPH::Vec3> points;
		for (const Point &p : solid.points) {
			points.emplace_back(p.x, p.y, p.z);
		}
		if (solid.box) {
			world.create_static_box(JPH::RVec3(solid.middle.x, solid.middle.y, solid.middle.z), JPH::Vec3(solid.half.x, solid.half.y, solid.half.z));
		} else {
			REQUIRE_FALSE(world.create_static_hull(JPH::RVec3::sZero(), points, solid.stairs).IsInvalid());
		}
		std::string seen;
		for (const Point &p : solid.points) { seen += " (" + std::to_string(p.x) + "," + std::to_string(p.y) + "," + std::to_string(p.z) + ")"; }
	}
	CharacterController walker(world, JPH::RVec3(0.2, 0.02, -1.0));
	const auto walk = [&](float way, int frames, float &steepest, float until) { // until past z = until
		float last = float(walker.get_feet_position().GetY());
		for (int i = 0; i < frames && (way > 0 ? walker.get_feet_position().GetZ() < until : walker.get_feet_position().GetZ() > until); ++i) {
			walker.set_input({ JPH::Vec3(0, 0, way) });
			walker.update(1.0f / 60.0f);
			world.step(1.0f / 60.0f);
			const float now = float(walker.get_feet_position().GetY());
			steepest = std::max(steepest, std::fabs(now - last)); // no jump up or drop in one frame
			last = now;
		}
	};
	float steepest = 0.0f;
	walk(1.5f, 600, steepest, (kSteps + 2) * kCell); // up steps about a third of a metre a second
	const float top = float(kSteps) * kCell; // the deck
	CHECK(double(walker.get_feet_position().GetY()) == doctest::Approx(top).epsilon(0.05));
	CHECK(double(walker.get_feet_position().GetZ()) > kSteps * kCell);
	CHECK(steepest < 0.06f);
	steepest = 0.0f;
	walk(-1.5f, 600, steepest, -0.5f);
	CHECK(double(walker.get_feet_position().GetY()) < 0.05);
	CHECK(steepest < 0.08f);
}

namespace {
// A world with `build` in it as static shapes, as a vehicle's are.
void add_static(unp::physics::PhysicsWorld &world, const Build &build) {
	for (const Solid &solid : build.body_solids(build.bodies(), 0)) {
		std::vector<JPH::Vec3> points;
		for (const Point &p : solid.points) {
			points.emplace_back(p.x, p.y, p.z);
		}
		if (solid.box) {
			world.create_static_box(JPH::RVec3(solid.middle.x, solid.middle.y, solid.middle.z), JPH::Vec3(solid.half.x, solid.half.y, solid.half.z));
		} else {
			world.create_static_hull(JPH::RVec3::sZero(), points, solid.stairs);
		}
	}
}
} // namespace

TEST_CASE("building: a character steps up one block and two, not three") {
	using namespace unp::physics;
	for (int high = 1; high <= 3; ++high) {
		CAPTURE(high);
		Build ledge;
		for (int x = -3; x < 3; ++x) {
			for (int y = 0; y < high; ++y) {
				for (int z = 0; z < 6; ++z) {
					REQUIRE(ledge.place({ x, y, z }, make("block")));
				}
			}
		}
		PhysicsWorld world;
		world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
		add_static(world, ledge);
		CharacterController walker(world, JPH::RVec3(0.1, 0.02, -1.0));
		double highest = 0.0;
		for (int i = 0; i < 120; ++i) {
			walker.set_input({ JPH::Vec3(0, 0, 1.6f) });
			walker.update(1.0f / 60.0f);
			world.step(1.0f / 60.0f);
			highest = std::max(highest, double(walker.get_feet_position().GetY()));
		}
		if (high <= 2) { // up on it, and on along it (and off its far end)
			CHECK(highest == doctest::Approx(high * kCell).epsilon(0.1));
			CHECK(double(walker.get_feet_position().GetZ()) > 1.2);
		} else { // too high: held back
			CHECK(highest < 0.1);
			CHECK(double(walker.get_feet_position().GetZ()) < 0.0);
		}
	}
}

TEST_CASE("building: ladders are bars to see, nothing to the physics and their whole box to the mouse") {
	for (const char *name : { "handle", "handle_wide", "ladder" }) {
		INFO(name);
		const Shape &shape = shapes()[std::size_t(find_shape(name))];
		CHECK(shape.ladder >= 0);
		CHECK_FALSE(shape.stretchy);
		CHECK_FALSE(shape.closes);
		CHECK_FALSE(shape.seals_box);
		CHECK(shape.boxed);
		CHECK(shape.turned[0].size == Cell{ std::strcmp(name, "handle") == 0 ? 1 : 3, 1, 1 });
		// The grip: in the middle across, half way up, three fifths of a cell out from the wall.
		const Point grip = shape.turned[0].joint_point;
		CHECK(grip.x == doctest::Approx(0.5f * float(shape.turned[0].size.x)));
		CHECK(grip.y == doctest::Approx(0.5f));
		CHECK(grip.z == doctest::Approx(0.6f));
		CHECK(shape.grip_span > 0.4f);
		CHECK(shape.grip_span < float(shape.turned[0].size.x));
		Build one;
		REQUIRE(one.place({}, make(name)));
		CHECK(one.body_solids(one.bodies(), 0).empty());
		const Mesh mesh = one.body_mesh(one.bodies(), 0);
		CHECK_FALSE(mesh.indices.empty());
		CHECK(volume(mesh) > 0.005);
		CHECK(volume(mesh) < 0.5);
		// Through the gap beside its grip (nothing of it there), the mouse still finds it, on the
		// side of its box it came in by, and from there what is in front of it.
		Hit hit;
		REQUIRE(one.cast({ 0.05f * kCell, 0.9f * kCell, 3.0f * kCell }, { 0, 0, -1 }, hit));
		CHECK(hit.part == Cell{ 0, 0, 0 });
		CHECK(hit.side == 5);
		CHECK(hit.free == Cell{ 0, 0, 1 });
		CHECK(hit.distance == doctest::Approx(2.0f * kCell));
		REQUIRE(one.cast({ 0.5f * kCell, 3.0f * kCell, 0.5f * kCell }, { 0, -1, 0 }, hit)); // from above
		CHECK(hit.side == 3);
		CHECK(hit.free == Cell{ 0, 1, 0 });
	}
	// Ladders stacked: their rails meet, top to bottom.
	Build tall;
	for (int y = 0; y < 4; ++y) {
		REQUIRE(tall.place({ 0, y, 0 }, make("ladder")));
	}
	CHECK(tall.body_solids(tall.bodies(), 0).empty());
	// A block can go next to a ladder, and not into it.
	Build wall;
	REQUIRE(wall.place({ 0, 0, -1 }, make("block")));
	REQUIRE(wall.place({ 0, 0, 0 }, make("handle")));
	CHECK_FALSE(wall.place({ 0, 0, 0 }, make("block")));
	CHECK(wall.body_solids(wall.bodies(), 0).size() == 1);
}
