#include <Jolt/Jolt.h> // must be first

#include <doctest/doctest.h>

#include "core/building/drive_plan.h"

#include <algorithm>
#include <cmath>

using namespace unp::building;

namespace {
int shape_of(const char *name) {
	const int shape = find_shape(name);
	REQUIRE(shape >= 0);
	return shape;
}
void put(Build &build, const char *name, const Cell &at, int turn = 0, const Make &made = {}) {
	Part part;
	part.shape = std::uint16_t(shape_of(name));
	part.turn = std::uint8_t(turn);
	part.size = made.size;
	part.setup = made.setup;
	CAPTURE(name);
	REQUIRE(build.why_not(at, part.shape, turn, made) == Build::Refusal::kNone);
	build.begin();
	REQUIRE(build.place(at, part));
	build.end(0);
}
// A section of a small engine with one cylinder on top, its low corner (the crankcase) at `at`.
void put_engine(Build &build, const Cell &at) { put(build, "crankshaft_small", at, 0, Make{ {}, 1u }); }
int turn_that(const Point &from, const Point &to, const Point &from2, const Point &to2) {
	for (int t = 0; t < kTurns; ++t) {
		if (turn_point(t, from).dot(to) > 0.9f && turn_point(t, from2).dot(to2) > 0.9f) {
			return t;
		}
	}
	return -1;
}
// Two axles, an inline six, a gearbox and a shaft to the hind one; it looks toward -z.
// `gap`: between the engine and the front axle; without one its shaft turns that too.
Build truck(int gearbox = 3, bool seat = true, int gap = 1) {
	Build build;
	for (const int z : { 0, 20 }) {
		put(build, "leaf_axle", { 0, 0, z });
		put(build, "wheel", { -1, -2, z });
		put(build, "wheel", { 7, -2, z });
	}
	for (int i = 0; i < 6; ++i) {
		put_engine(build, { 3, 0, 5 + gap + i });
	}
	put(build, "gearbox_small", { 3, 0, 11 + gap }, 0, Cell{ 1, 1, gearbox });
	for (int z = 11 + gap + gearbox; z < 20; ++z) {
		put(build, "shaft", { 3, 0, z });
	}
	if (seat) {
		put(build, "driver_seat", { 0, 3, 8 });
	}
	return build;
}
int troubles(const DrivePlan &plan, DrivePlan::Trouble what) {
	return int(std::count_if(plan.problems.begin(), plan.problems.end(), [&](const DrivePlan::Problem &one) { return one.what == what; }));
}
} // namespace

TEST_CASE("drive plan: a truck's parts become one drivetrain") {
	const Build build = truck();
	const DrivePlan plan = plan_drive(build, build.bodies());
	CHECK(plan.problems.empty());
	REQUIRE(plan.engines.size() == 1);
	CHECK(plan.engines[0].made.cylinders == 6);
	CHECK(plan.engines[0].made.litres == doctest::Approx(4.5));
	REQUIRE(plan.gearboxes.size() == 1);
	CHECK(plan.gearboxes[0].gears == 5);
	CHECK(plan.gearboxes[0].in == plan.engines[0].node);
	REQUIRE(plan.wheels.size() == 4);
	REQUIRE(plan.axles.size() == 2);
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		CHECK(wheel.held);
		CHECK(wheel.axle >= 0);
		CHECK(wheel.size == doctest::Approx(1.0));
		CHECK(wheel.width == doctest::Approx(0.2));
		CHECK(wheel.middle.y == doctest::Approx(0.1));
		CHECK(wheel.forward.z == doctest::Approx(-1));
		CHECK(wheel.side == (wheel.middle.x > 0.5f ? 1 : 0));
		CHECK((wheel.across > -0.6f) == (wheel.middle.x < 0.5f));
	}
	CHECK(plan.forward.z == doctest::Approx(-1));
	const DriveSummary sum = summarize(plan);
	CHECK(sum.driven == 2);
	CHECK(sum.steered == 2);
	CHECK(sum.gears == 5);
	CHECK(sum.power / 745.7f == doctest::Approx(100).epsilon(0.08));
	CHECK(sum.top_speed * 3.6f == doctest::Approx(76).epsilon(0.03));
	// And the drivetrain it makes goes.
	unp::vehicles::Drivetrain drive(make_spec(plan));
	drive.set_engine(0, 1.0f, true);
	for (int i = 0; i < 300; ++i) {
		drive.begin(1.0f / 60.0f);
		drive.finish();
	}
	int turning = 0;
	for (int i = 0; i < 4; ++i) {
		turning += drive.wheel_speed(i) > 5.0 ? 1 : 0;
	}
	CHECK(turning == 2);
	const Build all = truck(3, true, 0);
	CHECK(summarize(plan_drive(all, all.bodies())).driven == 4);
	for (const auto &[length, gears] : { std::pair{ 2, 3 }, std::pair{ 4, 8 } }) {
		const Build other = truck(length);
		CHECK(summarize(plan_drive(other, other.bodies())).gears == gears);
	}
}

TEST_CASE("drive plan: the front wheels steer around one point, and settings change which do") {
	const Build build = truck();
	DrivePlan plan = plan_drive(build, build.bodies());
	const std::vector<float> left = steering(plan, 0.4f), right = steering(plan, -0.4f), none = steering(plan, 0.0f);
	for (std::size_t i = 0; i < 4; ++i) {
		const DrivePlan::Wheel &wheel = plan.wheels[i];
		const bool front = wheel.middle.z < 1.0f;
		CHECK((left[i] > 0.1f) == front);
		CHECK((right[i] < -0.1f) == front);
		CHECK(none[i] == 0.0f);
		if (front) { // the inner one more
			CHECK((left[i] > 0.4f) == (wheel.side == 0));
			CHECK((right[i] < -0.4f) == (wheel.side == 1));
			// All axles point at the same place: 4 m behind it, as far to the left as the steering says.
			const float far = 4.0f / std::tan(left[i]) + (wheel.middle.x < 0.7f ? 1 : -1) * 0.8f;
			CHECK(far == doctest::Approx(4.0f / std::tan(0.4f)).epsilon(0.02));
		}
	}
	for (DrivePlan::Wheel &wheel : plan.wheels) {
		wheel.steer = wheel.middle.z < 1.0f ? DrivePlan::Steer::kNormal : DrivePlan::Steer::kReversed;
	}
	const std::vector<float> all = steering(plan, 0.3f);
	for (std::size_t i = 0; i < 4; ++i) {
		CHECK((all[i] > 0) == (plan.wheels[i].middle.z < 1.0f));
		CHECK(std::fabs(all[i]) > 0.2f);
	}
	for (DrivePlan::Wheel &wheel : plan.wheels) {
		wheel.steer = DrivePlan::Steer::kOff;
	}
	for (const float angle : steering(plan, 0.3f)) {
		CHECK(angle == 0.0f);
	}
}

TEST_CASE("drive plan: turned any way on the ground, a truck is the same truck") {
	const Build build = truck();
	for (int quarter = 1; quarter < 4; ++quarter) {
		const int turn = turn_that({ 0, 1, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, quarter == 1 ? Point{ 1, 0, 0 } : quarter == 2 ? Point{ 0, 0, 1 } : Point{ -1, 0, 0 });
		REQUIRE(turn >= 0);
		Build turned;
		for (const auto &[spot, part] : build.parts()) {
			Part other = part;
			other.turn = std::uint8_t(turn_after(turn, part.turn));
			const Point a = turn_point(turn, { float(spot.at.x), float(spot.at.y), float(spot.at.z) });
			const Cell size = part.turned().size;
			const Point b = turn_point(turn, { float(spot.at.x + size.x), float(spot.at.y + size.y), float(spot.at.z + size.z) });
			if (part.stretched()) {
				const Point s = b - a;
				other.size = { int(std::lround(std::fabs(s.x))), int(std::lround(std::fabs(s.y))), int(std::lround(std::fabs(s.z))) };
			}
			turned.begin();
			REQUIRE(turned.place({ int(std::lround(std::min(a.x, b.x))), int(std::lround(std::min(a.y, b.y))), int(std::lround(std::min(a.z, b.z))) }, other));
			turned.end(0);
		}
		const DrivePlan plan = plan_drive(turned, turned.bodies());
		CHECK(plan.problems.empty());
		const DriveSummary sum = summarize(plan);
		CHECK(sum.driven == 2);
		CHECK(sum.steered == 2);
		CHECK(plan.forward.dot(turn_point(turn, { 0, 0, -1 })) > 0.9f);
		const std::vector<float> left = steering(plan, 0.4f);
		for (std::size_t i = 0; i < 4; ++i) {
			CHECK(plan.wheels[i].forward.dot(plan.forward) > 0.9f);
			CHECK((left[i] > 0.1f) == (plan.wheels[i].along > plan.wheels[(i + 2) % 4].along || plan.wheels[i].along > plan.wheels[(i + 1) % 4].along + 1.0f || plan.wheels[i].along > plan.wheels[(i + 3) % 4].along + 1.0f));
		}
	}
}

TEST_CASE("drive plan: what doesn't work is said, once and where it is") {
	Build build = truck(3, false);
	DrivePlan plan = plan_drive(build, build.bodies());
	CHECK(troubles(plan, DrivePlan::Trouble::kNoSeat) == 1);
	CHECK(plan.problems.size() == 1);
	const Build uneven = truck(3, true, 0); // its engine turns the front axle too, but without the gearbox
	plan = plan_drive(uneven, uneven.bodies());
	CHECK(summarize(plan).driven == 4);
	CHECK(troubles(plan, DrivePlan::Trouble::kUnevenGears) == 1);
	CHECK(plan.problems.size() == 1);
	build.remove(Cell{ 3, 0, 16 }); // a gap in the shaft
	plan = plan_drive(build, build.bodies());
	CHECK(troubles(plan, DrivePlan::Trouble::kNoWheels) == 1);
	CHECK(summarize(plan).driven == 0);
	CHECK(summarize(plan).top_speed == 0);
	build.remove(Cell{ 3, 0, 12 }); // and no gearbox
	plan = plan_drive(build, build.bodies());
	CHECK(troubles(plan, DrivePlan::Trouble::kLooseEngine) == 1);
	CHECK(make_spec(plan).engines.size() == 1);
	Build flat;
	put(flat, "wheel", { 0, 0, 0 }, turn_that({ 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 0, 0, 1 }));
	plan = plan_drive(flat, flat.bodies());
	CHECK(plan.wheels.empty());
	CHECK(troubles(plan, DrivePlan::Trouble::kFlatWheel) == 1);
	Build over;
	put(over, "leaf_axle", { 0, 0, 0 }, turn_that({ 0, 1, 0 }, { 0, -1, 0 }, { 1, 0, 0 }, { 1, 0, 0 }));
	put(over, "wheel", { -1, -1, 0 });
	plan = plan_drive(over, over.bodies());
	CHECK(troubles(plan, DrivePlan::Trouble::kTiltedAxle) == 1);
	REQUIRE(plan.wheels.size() == 1);
	CHECK(plan.wheels[0].axle == -1);
	CHECK(plan.wheels[0].held);
	const Build nothing;
	CHECK(plan_drive(nothing, nothing.bodies()).empty());
	CHECK(plan_drive(nothing, nothing.bodies()).problems.empty());
}

TEST_CASE("drive plan: hubs, twin wheels, free wheels, corners and a differential between two axles") {
	// Four driven wheels: a tee under the engine's end to both axles through a differential in the middle.
	Build build;
	for (const int z : { 0, 20 }) {
		put(build, "leaf_axle", { 0, 0, z });
		put(build, "wheel", { -1, -2, z });
		put(build, "wheel", { -2, -2, z }); // twins
		put(build, "wheel", { 7, -2, z });
	}
	// The middle one's sides are its x faces: from them corners lead forward and back.
	put(build, "differential", { 3, 0, 12 });
	const int forward_to_left = turn_that({ 0, 0, -1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 1, 0, 0 });
	const int back_to_right = turn_that({ 0, 0, -1 }, { 0, 0, 1 }, { 0, 1, 0 }, { -1, 0, 0 });
	REQUIRE(forward_to_left >= 0);
	REQUIRE(back_to_right >= 0);
	put(build, "shaft_corner", { 2, 0, 12 }, forward_to_left); // from its left side forward
	put(build, "shaft_corner", { 4, 0, 12 }, back_to_right);
	DrivePlan plan = plan_drive(build, build.bodies());
	REQUIRE(plan.differentials.size() == 3);
	REQUIRE(plan.wheels.size() == 6);
	int twins = 0;
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		CHECK(wheel.axle >= 0);
		twins += wheel.middle.x < -0.2f && wheel.side == 0 ? 1 : 0;
	}
	CHECK(twins == 2);
	CHECK(plan.axles[0].wheels[0].size() == 2);
	CHECK(plan.axles[0].wheels[1].size() == 1);
	// A hub with a shaft into it, and wheels on nothing but a block.
	Build cart;
	put_engine(cart, { 0, 0, 0 });
	put(cart, "gearbox_small", { 0, 0, 1 });
	put(cart, "shaft_corner", { 0, 0, 3 }, turn_that({ 0, 0, -1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 1, 0, 0 }));
	put(cart, "hub", { 1, 0, 3 });
	put(cart, "wheel", { 2, -2, 1 });
	put(cart, "wheel", { 2, -2, 10 });
	plan = plan_drive(cart, cart.bodies());
	REQUIRE(plan.wheels.size() == 2);
	CHECK(plan.wheels[0].held);
	CHECK(plan.wheels[0].node == plan.gearboxes[0].out);
	CHECK_FALSE(plan.wheels[1].held);
	CHECK(plan.wheels[1].node == -1);
	CHECK(summarize(plan).driven == 1);
	CHECK(summarize(plan).top_speed * 3.6f > 200.0f); // no differential: straight from the gearbox
}

TEST_CASE("drive plan: a gearbox is as strong as it is thick, and says when it is too weak") {
	// Nine cylinders in a star, sections in a row: 405 N m each.
	Crank nine;
	nine.count = 3;
	const auto rig = [&](int sections, int thick) {
		Build build;
		const int off = (5 - thick) / 2;
		for (int i = 0; i < sections; ++i) {
			put(build, "radial_small", { -1, -1, i }, 0, Make{ {}, nine.setup() });
		}
		put(build, "gearbox_small", { off, off, sections }, 0, Cell{ thick, thick, 3 });
		put(build, "shaft", { 2, 2, sections + 3 });
		put(build, "shaft", { 2, 2, sections + 4 });
		put(build, "differential", { 2, 2, sections + 5 });
		return build;
	};
	const auto strained = [&](int sections, int thick, unp::vehicles::Shift kind) {
		const Build build = rig(sections, thick);
		DrivePlan plan = plan_drive(build, build.bodies());
		REQUIRE(plan.gearboxes.size() == 1);
		plan.gearboxes[0].kind = kind;
		CHECK(plan.gearboxes[0].most == 5);
		return strain(plan)[0];
	};
	using unp::vehicles::Shift;
	CHECK(strained(1, 1, Shift::kAutomatic) < 1.0f);
	CHECK(strained(2, 1, Shift::kAutomatic) > 1.0f);
	CHECK(strained(1, 1, Shift::kContinuous) > 1.0f); // takes half
	CHECK(strained(4, 3, Shift::kManual) < 0.5f);
	CHECK(strained(4, 3, Shift::kManual) == doctest::Approx(5 * strained(4, 5, Shift::kManual)));

	const Build build = truck();
	DrivePlan plan = plan_drive(build, build.bodies());
	CHECK(make_spec(plan).engines[0].clutch == doctest::Approx(1.7));
	plan.gearboxes[0].takes = 200;
	check(plan);
	CHECK(troubles(plan, DrivePlan::Trouble::kWeakGearbox) == 1);
	CHECK(make_spec(plan).engines[0].clutch == doctest::Approx(200.0 / 268.6).epsilon(0.01));
	plan.gearboxes[0].takes = 600;
	check(plan);
	CHECK(plan.problems.empty());
	// Its gears: as many as are set, each its own ratio if that is set, never slower than the one below.
	plan.gearboxes[0].gears = 4;
	plan.gearboxes[0].own[1] = 3.5f;
	plan.gearboxes[0].own[2] = 9.0f;
	const std::vector<float> ratios = make_spec(plan).gearboxes[0].ratios;
	REQUIRE(ratios.size() == 4);
	CHECK(ratios[0] == doctest::Approx(5));
	CHECK(ratios[1] == doctest::Approx(3.5));
	CHECK(ratios[2] == doctest::Approx(3.5));
	CHECK(ratios[3] == doctest::Approx(1));
	CHECK(summarize(plan).gears == 4);
	plan.gearboxes[0].kind = Shift::kContinuous;
	CHECK(make_spec(plan).gearboxes[0].ratios.size() == 2);
	CHECK(summarize(plan).stepless);
}

TEST_CASE("drive plan: a transfer case drives both axles, and its low range pulls harder") {
	// The engine and gearbox a row above the axles; the shaft to the front one goes under them.
	Build build;
	for (const int z : { 0, 20 }) {
		put(build, "leaf_axle", { 0, 0, z });
		put(build, "wheel", { -1, -2, z });
		put(build, "wheel", { 7, -2, z });
	}
	for (int i = 0; i < 6; ++i) {
		put_engine(build, { 3, 1, 6 + i });
	}
	put(build, "gearbox_small", { 3, 1, 12 }, 0, Cell{ 1, 1, 3 });
	put(build, "transfer_case", { 3, 0, 15 });
	for (int z = 5; z < 15; ++z) {
		put(build, "shaft", { 3, 0, z });
	}
	for (int z = 17; z < 20; ++z) {
		put(build, "shaft", { 3, 0, z });
	}
	put(build, "driver_seat", { 0, 4, 8 });
	DrivePlan plan = plan_drive(build, build.bodies());
	CHECK(plan.problems.empty());
	REQUIRE(plan.transfers.size() == 1);
	CHECK_FALSE(plan.transfers[0].blind);
	CHECK(plan.transfers[0].engine == 0);
	const DriveSummary sum = summarize(plan);
	CHECK(sum.driven == 4);
	CHECK(sum.top_speed * 3.6f == doctest::Approx(76).epsilon(0.03)); // in its high range
	const auto after = [&](bool low, double seconds) {
		unp::vehicles::Drivetrain drive(make_spec(plan));
		drive.set_gear(1, low ? 1 : 2);
		drive.set_engine(0, 1.0f, true);
		for (int i = 0; i < int(seconds * 60); ++i) {
			drive.begin(1.0f / 60.0f);
			drive.finish();
		}
		for (int i = 1; i < 4; ++i) {
			CHECK(drive.wheel_speed(i) == doctest::Approx(drive.wheel_speed(0)).epsilon(0.01));
		}
		return drive.wheel_speed(0);
	};
	CHECK(after(false, 20) == doctest::Approx(2 * after(true, 20)).epsilon(0.03));
	// With only one axle that is driven it turns that one alone; both sides of the other roll free.
	for (DrivePlan::Wheel &wheel : plan.wheels) {
		wheel.node = wheel.middle.z < 1.0f ? -1 : wheel.node;
	}
	check(plan);
	CHECK(plan.transfers[0].blind);
	CHECK(plan.problems.empty());
	CHECK(summarize(plan).driven == 2);
	unp::vehicles::Drivetrain drive(make_spec(plan));
	drive.set_engine(0, 1.0f, true);
	drive.set_brake(2, 50), drive.set_brake(3, 50);
	for (int i = 0; i < 300; ++i) {
		drive.begin(1.0f / 60.0f);
		drive.finish();
	}
	int turning = 0;
	for (int i = 0; i < 4; ++i) {
		turning += drive.wheel_speed(i) > 5.0 ? 1 : 0;
	}
	CHECK(turning == 2);
}

TEST_CASE("drive plan: wheels on suspension arms, each with the one across from it") {
	// A car: at each end a differential with an arm at each side, the front pair without a shaft.
	const int mirrored = turn_that({ 0, 1, 0 }, { 0, 1, 0 }, { 1, 0, 0 }, { -1, 0, 0 });
	Build build;
	const auto arms = [&](int z) {
		put(build, "wishbone", { 4, 0, z });
		put(build, "wheel", { 7, -1, z - 1 });
		put(build, "wishbone", { 0, 0, z }, mirrored);
		put(build, "wheel", { -1, -1, z - 1 });
	};
	for (int i = 0; i < 4; ++i) {
		put_engine(build, { 3, 1, 8 + i });
	}
	put(build, "gearbox_small", { 3, 1, 12 }, 0, Cell{ 1, 1, 3 });
	put(build, "differential", { 3, 1, 15 });
	arms(14);
	put(build, "block", { 3, 1, 1 });
	arms(0);
	put(build, "driver_seat", { 2, 5, 5 });
	DrivePlan plan = plan_drive(build, build.bodies());
	CHECK(plan.problems.empty());
	CHECK(plan.arms.size() == 4);
	REQUIRE(plan.wheels.size() == 4);
	for (std::size_t i = 0; i < 4; ++i) {
		const DrivePlan::Wheel &wheel = plan.wheels[i];
		CHECK(wheel.held);
		REQUIRE(wheel.arm >= 0);
		const DrivePlan::Arm &arm = plan.arms[std::size_t(wheel.arm)];
		CHECK((arm.to - arm.from).length() == doctest::Approx(0.6));
		CHECK(std::fabs(arm.to.y - wheel.middle.y) < 0.01f);
		CHECK(std::fabs(arm.to.x - wheel.middle.x) == doctest::Approx(0.1));
		REQUIRE(wheel.partner >= 0);
		const DrivePlan::Wheel &other = plan.wheels[std::size_t(wheel.partner)];
		CHECK(other.partner == int(i));
		CHECK(other.along == doctest::Approx(wheel.along));
		CHECK(other.across == doctest::Approx(-wheel.across + 2 * 0.5f * (wheel.across + other.across)));
		CHECK(other.across != doctest::Approx(wheel.across));
	}
	CHECK(summarize(plan).driven == 2);
	CHECK(summarize(plan).steered == 2);
	// How far it steers: of the whole vehicle, so that its wheels still roll around one point.
	const std::vector<float> all = steering(plan, 0.7f), own = steering(plan, 0.5236f);
	CHECK(all == own);
	for (DrivePlan::Wheel &wheel : plan.wheels) {
		wheel.most_steer = 0.78f;
	}
	CHECK(steering(plan, 0.7f) != own);
	// On its side it is no suspension.
	Build tilted;
	put(tilted, "wishbone", { 0, 0, 0 }, turn_that({ 0, 1, 0 }, { 0, 0, 1 }, { 1, 0, 0 }, { 1, 0, 0 }));
	CHECK(troubles(plan_drive(tilted, tilted.bodies()), DrivePlan::Trouble::kTiltedAxle) == 1);
}

TEST_CASE("drive plan: the room a wheel needs as it steers and its springs give") {
	const auto in_the_way = [](const char *what, const Cell &at, bool steers) {
		Build build;
		put(build, "leaf_axle", { 0, 2, 0 });
		put(build, "wheel", { 7, 0, 0 });
		put(build, "leaf_axle", { 0, 2, 20 });
		put(build, "wheel", { 7, 0, 20 });
		put(build, what, at);
		DrivePlan plan = plan_drive(build, build.bodies());
		REQUIRE(plan.wheels.size() == 2);
		for (DrivePlan::Wheel &wheel : plan.wheels) {
			wheel.steer = steers ? DrivePlan::Steer::kAutomatic : DrivePlan::Steer::kOff;
		}
		const int front = plan.wheels[0].at.z == 0 ? 0 : 1;
		const WheelRoom room = wheel_room(build, plan, front);
		CHECK(room.tires.size() == (steers ? 10 : 2));
		for (const Spot &spot : room.in_the_way) {
			CHECK(spot.at == at);
		}
		return int(room.in_the_way.size());
	};
	CHECK(in_the_way("block", { 8, 9, 2 }, true) == 0); // well above it
	CHECK(in_the_way("block", { 7, 5, 2 }, false) == 1); // just above: its springs
	CHECK(in_the_way("block", { 6, 1, 4 }, false) == 0); // beside it, free as long as it goes straight
	CHECK(in_the_way("block", { 6, 1, 4 }, true) == 1);
	CHECK(in_the_way("block", { 7, 2, 8 }, true) == 0); // in front, too far to reach
}

TEST_CASE("drive plan: a machine put against a shaft or a hub is joined to it, whatever way it is turned") {
	const auto fit = [](const Build &build, const Spot &on, int side, const Point &at, const char *name, const Make &size, int turn, bool keep, ShaftFit &out) {
		return fit_shaft(build, on, side, at, shape_of(name), size, turn, keep, out);
	};
	Build build;
	put(build, "leaf_axle", { 0, 0, 0 });
	ShaftFit out;
	// A wheel as wide as two cells and seven across on the axle's -x end, pointed at anywhere there.
	REQUIRE(fit(build, { { 0, 0, 0 }, 0 }, 0, { 0, 0.2f, 2.3f }, "wheel", Cell{ 2, 7, 7 }, 0, false, out));
	CHECK(out.at == Cell{ -2, -3, -1 });
	CHECK(build.why_not(out.at, shape_of("wheel"), out.turn, Cell{ 2, 7, 7 }) == Build::Refusal::kNone);
	put(build, "wheel", out.at, out.turn, Cell{ 2, 7, 7 });
	// The next outside it, however far from its middle it is pointed at.
	REQUIRE(fit(build, { out.at, out.turn }, 0, { -2, 3.5f, 5.5f }, "wheel", Cell{ 1, 7, 7 }, 0, false, out));
	CHECK(out.at == Cell{ -3, -3, -1 });
	// A shaft into its differential, only near its end; an engine on that, its cylinders up, though it was turned on its side.
	CHECK_FALSE(fit(build, { { 0, 0, 0 }, 0 }, 5, { 0.5f, 1.7f, 5 }, "shaft", {}, 0, false, out));
	const int across = turn_that({ 0, 0, 1 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 1, 0 });
	REQUIRE(fit(build, { { 0, 0, 0 }, 0 }, 5, { 3.4f, 0.6f, 5 }, "shaft", {}, across, false, out));
	CHECK(out.at == Cell{ 3, 0, 5 });
	put(build, "shaft", out.at, out.turn);
	Crank two; // at 30 degrees to both sides
	two.mask = 0b100001u;
	two.roll = 1;
	const Make v{ {}, two.setup() };
	const Spot shaft{ out.at, out.turn };
	REQUIRE(fit(build, shaft, 3, { 3.5f, 0.7f, 5.8f }, "crankshaft_small", v, across, false, out)); // on top of it: its nearer end
	CHECK(out.at == Cell{ 1, 0, 6 });
	CHECK(turn_point(out.turn, { 0, 1, 0 }).y > 0.9f);
	CHECK_FALSE(fit(build, shaft, 3, { 3.5f, 0.7f, 5.8f }, "crankshaft_small", v, across, true, out)); // held across: it can't
	CHECK_FALSE(fit(build, shaft, 5, { 3.5f, 0.5f, 6 }, "block", {}, 0, false, out));
	CHECK_FALSE(fit(build, shaft, 5, { 3.5f, 0.5f, 6 }, "wheel", {}, 0, false, out)); // a wheel goes on a hub
}
