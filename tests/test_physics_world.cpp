#include <Jolt/Jolt.h>

#include <doctest/doctest.h>

#include "core/physics/physics_world.h"

#include <cmath>
#include <vector>

TEST_CASE("a dynamic box falls and comes to rest on the ground") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50)); // top surface at y = 0
	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(0, 5, 0), JPH::Vec3(0.5f, 0.5f, 0.5f));
	world.optimize_broad_phase();

	for (int i = 0; i < 300; ++i) {
		world.step(1.0f / 60.0f);
	}

	const double y = (double)world.get_position(box).GetY();
	CHECK(y > 0.4);
	CHECK(y < 0.6);
	CHECK(world.get_body_count() == 2);
}

TEST_CASE("1000-box pile settles without bodies escaping the ground") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(60, 1, 60));
	std::vector<JPH::BodyID> ids;
	for (int y = 0; y < 10; ++y) {
		for (int z = 0; z < 10; ++z) {
			for (int x = 0; x < 10; ++x) {
				const JPH::Quat rot = JPH::Quat::sRotation(JPH::Vec3(0.3f, 1.0f, 0.2f).Normalized(), 0.37f * (x + y + z));
				ids.push_back(world.create_dynamic_box(
						JPH::RVec3(x * 1.3f - 6.0f, 2.0f + y * 1.4f, z * 1.3f - 6.0f), JPH::Vec3(0.5f, 0.5f, 0.5f), rot));
			}
		}
	}
	world.optimize_broad_phase();
	CHECK(world.get_body_count() == 1001);

	for (int i = 0; i < 600; ++i) {
		world.step(1.0f / 60.0f);
	}
	for (const JPH::BodyID &id : ids) {
		REQUIRE((double)world.get_position(id).GetY() > -0.1); // nothing tunneled through the ground
	}
	CHECK(world.get_last_step_ms() >= 0.0);
}

#include "core/physics/character_controller.h"

namespace {
// Gentle rolling ground, or a steady slope into the sea.
class TestGround final : public unp::GroundSource {
public:
	explicit TestGround(bool shore = false, bool rock = false) : m_shore(shore), m_rock(rock) {}
	void heights(std::int64_t x0, std::int64_t z0, int count, float *out) const override {
		for (int j = 0; j < count; ++j) {
			for (int i = 0; i < count; ++i) {
				const double x = double(x0 + i * unp::kGroundCell), z = double(z0 + j * unp::kGroundCell);
				*out++ = m_shore ? float(-0.1 * x) : float(2.0 + 0.5 * std::sin(x * 0.2) * std::cos(z * 0.15));
			}
		}
	}

	// One: 4 m wide, 2 m high, its middle at (10, 10).
	void rocks(std::int64_t cell_x, std::int64_t cell_z, std::vector<unp::GroundRock> &out) const override {
		if (!m_rock || cell_x != 0 || cell_z != 0) {
			return;
		}
		unp::GroundRock rock;
		rock.x = rock.z = 10.0;
		rock.altitude = height(10.0, 10.0);
		for (int i = 0; i < 8; ++i) {
			for (const float p : { i & 1 ? 2.0f : -2.0f, i & 2 ? 2.0f : -1.0f, i & 4 ? 2.0f : -2.0f }) {
				rock.points.push_back(p);
			}
		}
		rock.triangles = { 0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, 2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5 };
		out.push_back(rock);
	}

private:
	bool m_shore, m_rock;
};

std::shared_ptr<const TestGround> make_ground(unp::physics::PhysicsWorld &world, bool shore = false, bool rock = false) {
	auto ground = std::make_shared<const TestGround>(shore, rock);
	world.set_ground(ground, shore);
	return ground;
}
} // namespace

TEST_CASE("ground: solid around moving things only, boxes land on it, rays hit it") {
	unp::physics::PhysicsWorld world;
	const auto ground = make_ground(world);
	REQUIRE(world.get_body_count() == 0);
	world.ground()->require(0, 0, 4);

	const unp::physics::RayHit hit = world.cast_ray(JPH::RVec3(0.5, 50, 0.5), JPH::Vec3(0, -1, 0), 100.0f);
	REQUIRE(hit.hit);
	CHECK(double(hit.position.GetY()) == doctest::Approx(ground->height(0.5, 0.5)).epsilon(0.01));
	CHECK(hit.normal.GetY() > 0.9f);
	CHECK_FALSE(world.cast_ray(JPH::RVec3(0, 50, 0), JPH::Vec3(0, 1, 0), 100.0f).hit);

	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(1, 6, 1), JPH::Vec3(0.5f, 0.5f, 0.5f),
			JPH::Quat::sIdentity(), unp::physics::BodyMaterial{ 600.0f, 0.7f, 0.0f });
	for (int i = 0; i < 180; ++i) {
		world.step(1.0f / 60.0f);
	}
	CHECK(double(world.get_position(box).GetY()) == doctest::Approx(ground->height(1, 1) + 0.5).epsilon(0.05));

	// The ray now hits the box first; ignoring it reaches the ground again.
	const unp::physics::RayHit on_box = world.cast_ray(JPH::RVec3(1, 50, 1), JPH::Vec3(0, -1, 0), 100.0f);
	CHECK(on_box.body == box);
	CHECK(world.cast_ray(JPH::RVec3(1, 50, 1), JPH::Vec3(0, -1, 0), 100.0f, box).body != box);

	world.remove_body(box);
	CHECK_FALSE(world.is_valid(box));
	world.remove_body(box); // removing twice is harmless
	for (int i = 0; i < 360; ++i) { // nothing moves: the ground goes away again
		world.step(1.0f / 60.0f);
	}
	CHECK(world.get_body_count() == 0);
}

TEST_CASE("ground: works the same hundreds of kilometres from the centre") {
	unp::physics::PhysicsWorld world;
	const auto ground = make_ground(world);
	const double x = 412345.25, z = -398765.5;
	world.set_chart({ x + 500.0, z - 700.0 });
	const auto place_of = [&](const JPH::BodyID &id) { return world.chart().place(unp::physics::to_planet(world.get_position(id))); };
	const JPH::BodyID box = world.create_dynamic_box(unp::physics::to_jolt(world.chart().position({ x, ground->height(x, z) + 3.0, z })),
			JPH::Vec3(0.5f, 0.5f, 0.5f));
	for (int i = 0; i < 240; ++i) {
		world.step(1.0f / 60.0f);
	}
	CHECK(place_of(box).x == doctest::Approx(x).epsilon(1e-6));
	CHECK(place_of(box).altitude == doctest::Approx(ground->height(x, z) + 0.5).epsilon(0.04));
	CHECK(world.ground()->tile_count() <= 4);
}

TEST_CASE("physics: solid ground only near what moves and ahead of it, and nothing moves where nobody is") {
	unp::physics::PhysicsWorld world;
	const auto ground = make_ground(world);
	const double side = unp::physics::GroundCollision::kTileMeters;
	// Along the ground at 200 m/s: solid for the next tenths of a second, not behind or beside.
	world.require_ground(JPH::RVec3(2, ground->height(2, 2) + 1, 2), JPH::Vec3(200, 0, 0), 0.5);
	double least_x = 1e9, most_x = -1e9, least_z = 1e9, most_z = -1e9;
	for (const auto &[x, z] : world.ground()->tile_corners()) {
		least_x = std::min(least_x, x);
		most_x = std::max(most_x, x + side);
		least_z = std::min(least_z, z);
		most_z = std::max(most_z, z + side);
	}
	CHECK(most_x >= 62.0);
	CHECK(least_x >= -side);
	CHECK(most_z - least_z <= 2.0 * side);
	// High up: none at all.
	const std::size_t before = world.ground()->tile_count();
	world.require_ground(JPH::RVec3(500, 900, 500), JPH::Vec3(0, -50, 0), 0.5);
	CHECK(world.ground()->tile_count() == before);

	// A box falls while somebody is near, hangs still while nobody is, and goes on after.
	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(0, 200, 0), JPH::Vec3(0.5f, 0.5f, 0.5f));
	const auto run = [&](double watcher, int ticks) {
		world.set_watchers({ JPH::RVec3(watcher, 200, 0) });
		for (int i = 0; i < ticks; ++i) {
			world.step(1.0f / 60.0f);
		}
		return double(world.get_position(box).GetY());
	};
	const double first = run(0.0, 60);
	CHECK(first < 197.0);
	run(5000.0, 2);
	const double still = run(5000.0, 60);
	CHECK(still > first - 1.0);
	CHECK(run(5000.0, 60) == doctest::Approx(still));
	CHECK(run(0.0, 60) < still - 12.0);

	// Somebody who falls from high up finds solid ground.
	unp::physics::CharacterController player(world, JPH::RVec3(300, 600, 300));
	world.set_watchers({ player.get_feet_position() });
	for (int i = 0; i < 60 * 20; ++i) {
		player.set_input({});
		player.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	CHECK(player.is_on_ground());
	CHECK(player.ground_repairs() == 0);
	CHECK(double(player.get_feet_position().GetY()) == doctest::Approx(ground->height(300, 300)).epsilon(0.05));
}

TEST_CASE("planet: things fall toward its centre, wherever they are and whatever the anchor") {
	unp::physics::PhysicsWorld world;
	const unp::Chart start{ 0.0, 0.0 };
	// A quarter of the way round: straight down is sideways there.
	const JPH::RVec3 side = unp::physics::to_jolt(start.position({ unp::kPlanetCircumference / 4, 1000.0, 0.0 }));
	const JPH::BodyID far = world.create_dynamic_box(side, JPH::Vec3(0.5f, 0.5f, 0.5f));
	for (int i = 0; i < 60; ++i) {
		world.step(1.0f / 60.0f);
	}
	CHECK(start.place(unp::physics::to_planet(world.get_position(far))).altitude == doctest::Approx(995.0).epsilon(0.001));

	// Walking for kilometres keeps the player upright on the ground; moving the anchor along
	// changes nothing on the planet, and a stack survives it.
	unp::physics::PhysicsWorld walk;
	const auto ground = make_ground(walk);
	const double h = ground->height(20, 0);
	std::vector<JPH::BodyID> stack;
	for (int i = 0; i < 4; ++i) {
		stack.push_back(walk.create_dynamic_box(JPH::RVec3(20, JPH::Real(h + 0.6 + i), 0), JPH::Vec3(0.5f, 0.5f, 0.5f)));
	}
	unp::physics::CharacterController player(walk, JPH::RVec3(0, 4, 0));
	for (int i = 0; i < 400; ++i) {
		player.update(1.0f / 60.0f);
		walk.step(1.0f / 60.0f);
	}
	const auto place_of = [&](JPH::RVec3 v) { return walk.chart().place(unp::physics::to_planet(v)); };
	const unp::Place top = place_of(walk.get_position(stack.back()));
	const unp::Place feet = place_of(player.get_feet_position());
	for (const unp::Chart next : { unp::Chart{ 4096, 0 }, unp::Chart{ 4096, 8192 }, unp::Chart{ 0, 0 } }) {
		player.change_chart(walk.chart(), next);
		walk.set_chart(next);
		for (int i = 0; i < 60; ++i) {
			player.update(1.0f / 60.0f);
			walk.step(1.0f / 60.0f);
		}
	}
	const unp::Place top_after = place_of(walk.get_position(stack.back()));
	CHECK(std::fabs(top_after.x - top.x) < 0.01);
	CHECK(std::fabs(top_after.altitude - top.altitude) < 0.01);
	CHECK(std::fabs(place_of(player.get_feet_position()).x - feet.x) < 0.01);
	CHECK(player.is_on_ground());

	// Having gone round the world, the same things are there again, turned half way.
	const double side_m = 64000.0;
	walk.set_chart({ side_m, 0 }, side_m);
	const unp::Place again = place_of(walk.get_position(stack.back()));
	CHECK(again.x == doctest::Approx(side_m - top.x).epsilon(1e-6));
	CHECK(again.altitude == doctest::Approx(top.altitude).epsilon(0.01));
}

TEST_CASE("ground: whatever gets under it comes back up, smoothly") {
	unp::physics::PhysicsWorld world;
	const auto ground = make_ground(world);
	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(3, -6, 3), JPH::Vec3(0.5f, 0.5f, 0.5f));
	unp::physics::CharacterController player(world, JPH::RVec3(-8, -5, 0));
	double last = -6.0;
	double biggest_jump = 0.0;
	for (int i = 0; i < 240; ++i) {
		player.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
		const double y = world.get_position(box).GetY();
		biggest_jump = std::max(biggest_jump, y - last);
		last = y;
	}
	CHECK(biggest_jump < 1.2);
	CHECK(last == doctest::Approx(ground->height(3, 3) + 0.5).epsilon(0.06));
	CHECK(double(player.get_feet_position().GetY()) == doctest::Approx(ground->height(-8, 0)).epsilon(0.05));
}

TEST_CASE("sea: timber floats, stone sinks, the player swims and walks out again") {
	unp::physics::PhysicsWorld world;
	make_ground(world, true); // ground at -0.1 x: 4 m deep at x = 40
	const JPH::Vec3 half(0.5f, 0.5f, 0.5f);
	const JPH::BodyID wood = world.create_dynamic_box(JPH::RVec3(40, 1, 0), half, JPH::Quat::sIdentity(), { 600.0f, 0.6f, 0.0f });
	const JPH::BodyID stone = world.create_dynamic_box(JPH::RVec3(40, 1, 6), half, JPH::Quat::sIdentity(), { 2400.0f, 0.6f, 0.0f });
	unp::physics::CharacterController player(world, JPH::RVec3(40, -3, -6));
	for (int i = 0; i < 600; ++i) {
		player.set_input({ JPH::Vec3::sZero() });
		player.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	CHECK(std::fabs(double(world.get_position(wood).GetY())) < 0.4);
	CHECK(double(world.get_position(stone).GetY()) < -2.5);
	CHECK(player.is_swimming());
	CHECK(double(player.get_feet_position().GetY()) == doctest::Approx(-1.4).epsilon(0.1)); // head above water
	for (int i = 0; i < 1200; ++i) {
		player.set_input({ JPH::Vec3(-5, 0, 0) });
		player.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	CHECK_FALSE(player.is_swimming());
	CHECK(double(player.get_feet_position().GetX()) < 0.0);
}

TEST_CASE("sea: it is dry in a closed space, and everything in the water is seen the same way") {
	using namespace unp::physics;
	PhysicsWorld world;
	make_ground(world, true); // 4 m deep at x = 40
	// A hull 3 x 2 x 5 m, its closed space a little smaller, held 1.5 m under water by its weight.
	const JPH::BodyID hull = world.create_dynamic_box(JPH::RVec3(40, -0.2, 0), JPH::Vec3(1.5f, 1.0f, 2.5f), JPH::Quat::sIdentity(), { 700.0f, 0.6f, 0.0f });
	auto spaces = std::make_shared<unp::DrySpaces>();
	spaces->low[0] = -1.4f, spaces->low[1] = -0.9f, spaces->low[2] = -2.4f;
	spaces->step = 0.2f;
	spaces->size[0] = 14, spaces->size[1] = 9, spaces->size[2] = 24;
	spaces->dry.assign(14 * 9 * 24, 255);
	world.set_dry_spaces(hull, spaces);
	for (int i = 0; i < 30; ++i) {
		world.step(1.0f / 60.0f);
	}
	const JPH::RVec3 middle = world.get_position(hull);
	PhysicsWorld::Water water;
	const auto place = [&](JPH::RVec3 at) { return world.chart().place(to_planet(at)); };
	const JPH::RVec3 in = middle + JPH::Vec3(0.5f, -0.6f, 1.0f), out = middle + JPH::Vec3(3.0f, -0.6f, 1.0f);
	CHECK(world.water_at(place(in), water));
	CHECK_FALSE(world.wet_at(in, place(in), water));
	CHECK(world.wet_at(in, place(in), water, hull)); // it floats itself, all the same
	CHECK(world.wet_at(out, place(out), water));

	const JPH::BodyID crate = world.create_dynamic_box(JPH::RVec3(40, 0.1, -8), JPH::Vec3(0.2f, 0.2f, 0.6f));
	world.step(1.0f / 60.0f);
	std::vector<WaterMover> movers = world.water_movers(middle, 500.0);
	REQUIRE(movers.size() == 2);
	for (const WaterMover &m : movers) {
		const bool is_hull = m.id == hull.GetIndexAndSequenceNumber();
		CHECK(m.half_along == doctest::Approx(is_hull ? 2.5f : 0.6f).epsilon(0.02));
		CHECK(m.half_across == doctest::Approx(is_hull ? 1.5f : 0.2f).epsilon(0.05));
		CHECK(std::fabs(m.along.GetZ()) > 0.99f);
		CHECK(m.touches());
	}
	WaterMover body; // as a person's is
	body.middle = JPH::RVec3(40, -0.4, 8);
	body.set_box({ JPH::Vec3::sAxisY(), JPH::Vec3::sAxisX(), JPH::Vec3::sAxisZ() }, { 0.9f, 0.2f, 0.2f }, JPH::Vec3::sAxisY());
	CHECK(body.half_high == doctest::Approx(0.9f));
	CHECK(world.find_water(body));
	CHECK(body.touches());
	CHECK(world.water_movers(JPH::RVec3(40, 0, 3000), 5000.0).empty()); // too small to be seen from there
	world.remove_body(hull);
	CHECK(world.wet_at(in, place(in), water));
	world.remove_body(crate);
}

TEST_CASE("wind pushes light, exposed blocks more than heavy ones") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(100, 1, 100));
	const JPH::BodyID wood = world.create_dynamic_box(JPH::RVec3(-5, 0.5, 0), JPH::Vec3(0.5f, 0.5f, 0.5f),
			JPH::Quat::sIdentity(), unp::physics::BodyMaterial{ 150.0f, 0.3f, 0.0f });
	const JPH::BodyID stone = world.create_dynamic_box(JPH::RVec3(5, 0.5, 0), JPH::Vec3(0.5f, 0.5f, 0.5f),
			JPH::Quat::sIdentity(), unp::physics::BodyMaterial{ 2600.0f, 0.3f, 0.0f });
	for (int i = 0; i < 30; ++i) {
		world.step(1.0f / 60.0f);
	}
	const double wood_x0 = world.get_position(wood).GetX();
	const double stone_x0 = world.get_position(stone).GetX();
	for (int i = 0; i < 120; ++i) {
		world.apply_wind(JPH::Vec3(35, 0, 0), 4.0f); // storm gust, gameplay-amplified
		world.step(1.0f / 60.0f);
	}
	const double wood_moved = world.get_position(wood).GetX() - wood_x0;
	const double stone_moved = world.get_position(stone).GetX() - stone_x0;
	CHECK(wood_moved > 0.5);
	CHECK(stone_moved < 0.05); // heavy stone holds its ground
	world.apply_wind(JPH::Vec3::sZero()); // no wind = no-op

	const double stone_y = world.get_position(stone).GetY();
	world.apply_impulse(stone, JPH::Vec3(0, 2600.0f * 6.0f, 0)); // 6 m/s upward kick
	world.step(1.0f / 60.0f);
	CHECK(double(world.get_position(stone).GetY()) > stone_y + 0.05);
}

TEST_CASE("character walks, lands, jumps and stays on the terrain") {
	unp::physics::PhysicsWorld world;
	const auto ground = make_ground(world);
	unp::physics::CharacterController player(world, JPH::RVec3(0, ground->height(0, 0) + 2.0f, 0));

	auto tick = [&](int frames, JPH::Vec3 input, bool jump) {
		for (int i = 0; i < frames; ++i) {
			player.set_input({ input, jump && i == 0 });
			player.update(1.0f / 60.0f);
			world.step(1.0f / 60.0f);
		}
	};
	tick(90, JPH::Vec3::sZero(), false); // fall and land
	CHECK(player.is_on_ground());
	CHECK(double(player.get_feet_position().GetY()) == doctest::Approx(ground->height(0, 0)).epsilon(0.05));

	tick(60, JPH::Vec3(4, 0, 0), false); // walk 1 s at 4 m/s
	CHECK(double(player.get_feet_position().GetX()) == doctest::Approx(4.0).epsilon(0.15));

	const double ground_y = player.get_feet_position().GetY();
	tick(15, JPH::Vec3::sZero(), true); // jump
	CHECK(double(player.get_feet_position().GetY()) > ground_y + 0.4); // a jump of about half a metre
	tick(90, JPH::Vec3::sZero(), false);
	CHECK(player.is_on_ground());

	player.set_feet_position(JPH::RVec3(2.0f, ground->height(2, 2) + 0.05f, 2.0f));
	CHECK(player.get_velocity().Length() == doctest::Approx(0.0f));
}

TEST_CASE("character crouches under a roof, dives in the sea, and its ground never needs repair") {
	unp::physics::PhysicsWorld world;
	const auto ground = make_ground(world);
	unp::physics::CharacterController player(world, JPH::RVec3(0, ground->height(0, 0) + 0.1f, 0));
	auto tick = [&](int frames, const unp::physics::CharacterInput &input) {
		for (int i = 0; i < frames; ++i) {
			player.set_input(input);
			player.update(1.0f / 60.0f);
			world.step(1.0f / 60.0f);
		}
	};
	tick(30, {});
	unp::physics::CharacterInput low;
	low.crouch = true;
	tick(10, low);
	CHECK(player.is_crouched());
	CHECK(player.height() == doctest::Approx(0.88f));
	// A roof 1.3 m over the feet: crouched, it can't stand up; once out from under it, it can.
	const double floor = ground->height(0, 0);
	world.create_static_box(JPH::RVec3(0, floor + 1.3 + 0.1, 0), JPH::Vec3(1.5f, 0.1f, 1.5f));
	tick(10, {});
	CHECK(player.is_crouched());
	tick(90, { JPH::Vec3(4, 0, 0) });
	CHECK_FALSE(player.is_crouched());
	CHECK(player.ground_repairs() == 0);

	unp::physics::PhysicsWorld sea;
	make_ground(sea, true); // 4 m deep at x = 40
	unp::physics::CharacterController swimmer(sea, JPH::RVec3(40, -1.4, 0));
	unp::physics::CharacterInput dive;
	dive.dive = true;
	for (int i = 0; i < 120; ++i) {
		swimmer.set_input(dive);
		swimmer.update(1.0f / 60.0f);
		sea.step(1.0f / 60.0f);
	}
	CHECK(swimmer.is_swimming());
	CHECK(double(swimmer.get_feet_position().GetY()) < -2.8); // well under; it floats back up when let go
}

TEST_CASE("a body the wind can't move falls asleep in it; wind that could move it wakes it") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(20, 1, 20));
	const JPH::BodyID heavy = world.create_dynamic_box(JPH::RVec3(0, 0.5, 0), JPH::Vec3(1.0f, 0.5f, 1.0f),
			JPH::Quat::sIdentity(), unp::physics::BodyMaterial{ 2600.0f, 0.8f, 0.0f });
	// A breeze every step, as the world gives it: the box doesn't move, so it must still sleep.
	for (int i = 0; i < 300; ++i) {
		world.apply_wind(JPH::Vec3(12, 0, 0));
		world.step(1.0f / 60.0f);
	}
	CHECK(world.awake_bodies().empty());
	// A storm strong enough to shift it wakes it.
	world.apply_wind(JPH::Vec3(60, 0, 0), 40.0f);
	world.step(1.0f / 60.0f);
	CHECK(world.awake_bodies().size() == 1);
	(void)heavy;
}

TEST_CASE("taking away a block wakes what stands on it, and a body can be put somewhere at rest") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(20, 1, 20));
	const JPH::BodyID low = world.create_dynamic_box(JPH::RVec3(0, 0.5, 0), JPH::Vec3::sReplicate(0.5f));
	const JPH::BodyID high = world.create_dynamic_box(JPH::RVec3(0, 1.5, 0), JPH::Vec3::sReplicate(0.5f));
	for (int i = 0; i < 300; ++i) {
		world.step(1.0f / 60.0f);
	}
	REQUIRE(world.awake_bodies().empty());
	world.remove_body(low);
	for (int i = 0; i < 120; ++i) {
		world.step(1.0f / 60.0f);
	}
	CHECK(double(world.get_position(high).GetY()) < 0.6);

	world.set_body_state(high, JPH::RVec3(5, 8, 0), JPH::Quat::sIdentity(), JPH::Vec3(1, 0, 0), JPH::Vec3::sZero(), false);
	world.step(1.0f / 60.0f);
	CHECK(world.awake_bodies().empty());
	CHECK(double(world.get_position(high).GetY()) == doctest::Approx(8.0)); // at rest until something touches it
	world.set_body_state(high, JPH::RVec3(5, 8, 0), JPH::Quat::sIdentity(), JPH::Vec3(2, 0, 0), JPH::Vec3::sZero(), true);
	for (int i = 0; i < 30; ++i) {
		world.step(1.0f / 60.0f);
	}
	CHECK(world.awake_bodies().size() == 1);
	CHECK(double(world.get_position(high).GetX()) > 5.8);
	CHECK(double(world.get_position(high).GetY()) < 7.5);
}

TEST_CASE("character: falls at a person's terminal speed, keeps its momentum, steers the more the faster it falls") {
	using unp::physics::CharacterInput;
	constexpr float kTick = 1.0f / 60.0f;
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	unp::physics::CharacterController player(world, JPH::RVec3(0, 2500, 0));
	for (int i = 0; i < 60 * 25; ++i) {
		player.set_input({});
		player.update(kTick);
	}
	const float falling = -player.get_velocity().GetY();
	CHECK(falling > 52.0f);
	CHECK(falling < 62.0f); // the air is thinner up there
	// Falling that fast, they can go sideways; having jumped, hardly.
	for (int i = 0; i < 60; ++i) {
		player.set_input({ JPH::Vec3(5, 0, 0) });
		player.update(kTick);
	}
	CHECK(player.get_velocity().GetX() > 8.0f);

	unp::physics::CharacterController jumper(world, JPH::RVec3(0, 0.05f, 0));
	int jumps = 0;
	bool up = false;
	for (int i = 0; i < 60 * 6; ++i) { // the key held for six seconds
		jumper.set_input({ JPH::Vec3::sZero(), true });
		jumper.update(kTick);
		const bool rising = jumper.get_velocity().GetY() > 2.0f;
		jumps += rising && !up ? 1 : 0;
		up = rising;
	}
	CHECK(jumps >= 6);
	CHECK(jumps <= 9);

	unp::physics::CharacterController runner(world, JPH::RVec3(0, 0.05f, 0));
	for (int i = 0; i < 30; ++i) {
		runner.set_input({ JPH::Vec3(7, 0, 0) });
		runner.update(kTick);
	}
	runner.set_input({ JPH::Vec3(7, 0, 0), true });
	runner.update(kTick);
	for (int i = 0; i < 34; ++i) { // lets go of the keys, then pushes back (in the air 0.65 s)
		runner.set_input(i < 17 ? CharacterInput{} : CharacterInput{ JPH::Vec3(-7, 0, 0) });
		runner.update(kTick);
	}
	CHECK(runner.get_velocity().GetX() > 6.0f);
}

namespace {
unp::physics::HullPart plank(JPH::Vec3Arg low, JPH::Vec3Arg high) {
	return { true, (low + high) * 0.5f, (high - low) * 0.5f, {} };
}
// A box 3 x 2.4 x 6 m to walk in, with an opening 1 m wide at one end.
std::vector<unp::physics::HullPart> cabin() {
	using JPH::Vec3;
	return { plank(Vec3(0, 0, 0), Vec3(3, 0.2f, 6)), plank(Vec3(0, 2.2f, 0), Vec3(3, 2.4f, 6)), plank(Vec3(0, 0.2f, 0), Vec3(0.2f, 2.2f, 6)),
		plank(Vec3(2.8f, 0.2f, 0), Vec3(3, 2.2f, 6)), plank(Vec3(0.2f, 0.2f, 0), Vec3(2.8f, 2.2f, 0.2f)),
		plank(Vec3(0.2f, 0.2f, 5.8f), Vec3(1, 2.2f, 6)), plank(Vec3(2, 0.2f, 5.8f), Vec3(2.8f, 2.2f, 6)) };
}
} // namespace

TEST_CASE("character: goes through a doorway two blocks (0.4 m) wide, not through one block (0.2 m)") {
	for (const float gap : { 0.4f, 0.2f }) {
		unp::physics::PhysicsWorld world;
		world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(20, 1, 20));
		// A wall across x = 0 with a doorway of `gap` around z = 0.
		const float wing = 5.0f;
		world.create_static_box(JPH::RVec3(0, 1.5, -(0.5 * gap + 0.5 * wing)), JPH::Vec3(0.1f, 1.5f, 0.5f * wing));
		world.create_static_box(JPH::RVec3(0, 1.5, 0.5 * gap + 0.5 * wing), JPH::Vec3(0.1f, 1.5f, 0.5f * wing));
		unp::physics::CharacterController walker(world, JPH::RVec3(-2, 0.05, 0));
		for (int i = 0; i < 180; ++i) {
			walker.set_input({ JPH::Vec3(2, 0, 0) });
			walker.update(1.0f / 60.0f);
			world.step(1.0f / 60.0f);
		}
		const double x = double(walker.get_feet_position().GetX());
		if (gap > 0.3f) {
			CHECK(x > 1.0);
		} else {
			CHECK(x < 0.0);
		}
	}
}

namespace {
// Walks (+x) into a wall this high from 1.5 m away for `seconds`; where the feet are then.
JPH::RVec3 into_wall(float high, float thick, float speed, bool sprint, float leap, float start, float &held_back, float seconds = 2.0f) {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(20, 1, 20));
	world.create_static_box(JPH::RVec3(0.5 * thick, 0.5 * high, 0), JPH::Vec3(0.5f * thick, 0.5f * high, 5.0f));
	unp::physics::CharacterController one(world, JPH::RVec3(-start, 0.02, 0));
	const JPH::Vec3 way(speed, 0, 0);
	for (int i = 0; i < int(seconds * 60.0f); ++i) {
		unp::physics::CharacterInput input{ way };
		input.sprint = sprint;
		if (leap > 0.0f && i == 10) {
			one.leap(leap, JPH::Vec3(std::max(speed, 2.5f), 0, 0));
			input.jump = true;
		}
		one.set_input(input);
		one.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	held_back = one.held_back();
	return one.get_feet_position();
}
} // namespace

TEST_CASE("character: steps up a block at any pace, two only sprinting, and jumps over up to four") {
	float held = 0.0f;
	for (const float speed : { 1.6f, 4.5f, 7.5f }) {
		CHECK(double(into_wall(0.2f, 30.0f, speed, false, 0.0f, 1.0f, held).GetY()) == doctest::Approx(0.2).epsilon(0.2));
		CHECK(held < 0.05f);
		const JPH::RVec3 two = into_wall(0.4f, 30.0f, speed, false, 0.0f, 1.0f, held);
		CHECK(double(two.GetY()) < 0.1);
		CHECK(double(two.GetX()) < 0.0);
		CHECK(held > 0.9f); // walking on the spot
	}
	CHECK(double(into_wall(0.4f, 30.0f, 7.5f, true, 0.0f, 1.0f, held).GetY()) == doctest::Approx(0.4).epsilon(0.1));
	CHECK(double(into_wall(0.6f, 30.0f, 7.5f, true, 0.0f, 1.0f, held).GetY()) < 0.1);
	// Right up against it or on the way, onto it and over a thin one.
	for (const float high : { 0.4f, 0.6f, 0.8f }) {
		for (const float start : { 0.2f, 0.6f }) {
			CHECK(double(into_wall(high, 30.0f, 1.6f, false, high + 0.12f, start, held).GetY()) == doctest::Approx(double(high)).epsilon(0.05));
			const JPH::RVec3 past = into_wall(high, 0.2f, 4.5f, false, high + 0.12f, start, held);
			CHECK(double(past.GetX()) > 1.0);
			CHECK(double(past.GetY()) < 0.1);
		}
	}
}

TEST_CASE("character: swims through a hole a crouched person fits through, and stops in it") {
	for (const float high : { 0.8f, 0.3f }) {
		unp::physics::PhysicsWorld sea;
		make_ground(sea, true); // 4 m deep at x = 40
		// A tunnel along z, 3 m long, its floor at -3 m.
		sea.create_static_box(JPH::RVec3(40, -3.5, 0), JPH::Vec3(5, 0.5f, 1.5f));
		sea.create_static_box(JPH::RVec3(40, -3.0 + high + 1.0, 0), JPH::Vec3(5, 1.0f, 1.5f));
		unp::physics::CharacterController one(sea, JPH::RVec3(40, -3.0 + 0.4 - 1.15, -4));
		auto swim = [&](int frames, float speed, JPH::Vec3 up) {
			for (int i = 0; i < frames; ++i) {
				const float dip = double(one.get_feet_position().GetY()) > -3.0 + 0.4 - 1.15 ? -0.3f : 0.0f;
				one.set_input({ JPH::Vec3(0, dip * speed, speed) });
				one.set_body_up(up);
				one.update(1.0f / 60.0f);
				sea.step(1.0f / 60.0f);
			}
		};
		const JPH::Vec3 lying = JPH::Vec3(0, 0.45f, 1).Normalized(); // as the breaststroke at its steepest
		swim(110, 4.5f, lying);
		if (high < 0.5f) {
			CHECK(double(one.get_feet_position().GetZ()) < -1.0);
			continue;
		}
		const double inside = double(one.get_feet_position().GetZ());
		CHECK(std::fabs(inside) < 1.4);
		CHECK(one.is_cramped()); // so the body stays lying
		swim(120, 0.0f, lying);
		CHECK(std::fabs(double(one.get_feet_position().GetZ()) - inside) < 0.6);
		swim(240, 4.5f, lying);
		CHECK(double(one.get_feet_position().GetZ()) > 2.0);
	}
}

TEST_CASE("hull: one walks about in it while it drives and turns, and steps off with its speed") {
	using namespace unp::physics;
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(400, 1, 400));
	const JPH::BodyID car = world.create_hull(make_hull(cabin()), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 4000.0f, 0.0f);
	REQUIRE(world.is_valid(car));
	CharacterController walker(world, JPH::RVec3(1.5, 0.25, 3.0));
	JPH::BodyInterface &bodies = world.system().GetBodyInterface();
	const auto in_car = [&]() { return JPH::Vec3(world.get_world_transform(car).InversedRotationTranslation() * walker.get_feet_position()); };
	for (int i = 0; i < 60; ++i) {
		walker.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	const JPH::Vec3 before = in_car();
	float jolt = 0.0f; // the hardest jerk
	JPH::Vec3 speed = walker.get_velocity();
	for (int i = 0; i < 300; ++i) { // speeds up to 12 m/s, turning
		const float t = std::min(1.0f, float(i) / 120.0f);
		bodies.SetLinearAndAngularVelocity(car, JPH::Quat(world.get_rotation(car)) * JPH::Vec3(0, 0, 12.0f * t), JPH::Vec3(0, 0.3f * t, 0));
		walker.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
		jolt = std::max(jolt, (walker.get_velocity() - speed).Length());
		speed = walker.get_velocity();
	}
	CHECK((in_car() - before).Length() < 0.25f); // stands where they stood
	CHECK(jolt < 0.6f);
	CHECK(walker.get_velocity().Length() == doctest::Approx(12.0f).epsilon(0.1));
	// Walking in it goes by the car, not by the ground below.
	const JPH::Vec3 from = in_car();
	for (int i = 0; i < 60; ++i) {
		bodies.SetLinearAndAngularVelocity(car, JPH::Quat(world.get_rotation(car)) * JPH::Vec3(0, 0, 12), JPH::Vec3::sZero());
		CharacterInput input;
		input.horizontal = JPH::Quat(world.get_rotation(car)) * JPH::Vec3(0, 0, -1.5f);
		walker.set_input(input);
		walker.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	CHECK(in_car().GetZ() - from.GetZ() == doctest::Approx(-1.5f).epsilon(0.1));
	// Out of the back door in a jump: in the air they keep nearly all its speed.
	walker.set_feet_position(world.get_world_transform(car) * JPH::Vec3(1.5f, 0.3f, 5.0f));
	for (int i = 0; i < 10; ++i) {
		walker.set_input({});
		walker.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	CharacterInput jump;
	jump.jump = true;
	walker.set_input(jump);
	walker.update(1.0f / 60.0f);
	CHECK(JPH::Vec3(walker.get_velocity().GetX(), 0, walker.get_velocity().GetZ()).Length() > 11.0f);
}

TEST_CASE("hull: in the air inside a moving one, they come along with it; on the ground beside it, not") {
	using namespace unp::physics;
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(400, 1, 400));
	const JPH::BodyID car = world.create_hull(make_hull(cabin()), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 4000.0f, 0.0f);
	JPH::BodyInterface &bodies = world.system().GetBodyInterface();
	// Put in it a metre up, standing still, while it goes at 12 m/s: in a third of a second they go
	// most of its speed along, before its back wall (4.5 m behind) reaches them.
	CharacterController flier(world, world.get_world_transform(car) * JPH::Vec3(1.5f, 1.0f, 5.0f));
	float fastest = 0.0f;
	for (int i = 0; i < 20; ++i) {
		bodies.SetLinearAndAngularVelocity(car, JPH::Vec3(0, 0, 12), JPH::Vec3::sZero());
		flier.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
		fastest = std::max(fastest, flier.get_velocity().GetZ());
	}
	const JPH::Vec3 in_car(world.get_world_transform(car).InversedRotationTranslation() * flier.get_feet_position());
	CHECK(fastest > 6.5f);
	CHECK(fastest < 12.5f);
	CHECK(in_car.GetZ() > 1.8f); // (left in the air, they would be at 1.0, about to be hit)
	// On the ground half a metre beside it, nothing pulls them along.
	PhysicsWorld other;
	other.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(400, 1, 400));
	const JPH::BodyID passing = other.create_hull(make_hull(cabin()), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 4000.0f, 0.0f);
	CharacterController stander(other, JPH::RVec3(-0.6, 0.05, 3.0));
	for (int i = 0; i < 30; ++i) {
		stander.update(1.0f / 60.0f);
		other.step(1.0f / 60.0f);
	}
	const JPH::RVec3 stood = stander.get_feet_position();
	for (int i = 0; i < 60; ++i) {
		other.system().GetBodyInterface().SetLinearAndAngularVelocity(passing, JPH::Vec3(0, 0, 5), JPH::Vec3::sZero());
		stander.update(1.0f / 60.0f);
		other.step(1.0f / 60.0f);
	}
	CHECK(JPH::Vec3(stander.get_feet_position() - stood).Length() < 0.1f);
}

TEST_CASE("hull: a door on a hinge opens, holds and closes; taking the car away takes the hinge") {
	using namespace unp::physics;
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	const JPH::BodyID car = world.create_hull(make_hull(cabin()), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 4000.0f, 0.6f);
	const JPH::BodyID door = world.create_hull(make_hull({ plank(JPH::Vec3(1.04f, 0.24f, 5.8f), JPH::Vec3(1.96f, 2.16f, 5.96f)) }), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 60.0f, 0.6f);
	const int hinge = world.create_hinge(car, door, JPH::RVec3(1.1, 0.02, 5.9), JPH::Vec3(0, 1, 0));
	REQUIRE(hinge >= 0);
	const auto run = [&](int steps) {
		for (int i = 0; i < steps; ++i) {
			world.step(1.0f / 60.0f);
		}
	};
	world.set_hinge_drive(hinge, false, 0.0f, 3.0f, 4000.0f);
	run(120);
	CHECK(std::fabs(world.hinge_angle(hinge)) < 0.03f);
	world.set_hinge_drive(hinge, false, -1.5f, 3.0f, 4000.0f);
	run(150);
	CHECK(world.hinge_angle(hinge) == doctest::Approx(-1.5f).epsilon(0.05));
	run(120);
	CHECK(world.get_active_body_count() == 0); // an open door lets everything sleep
	world.set_hinge_drive(hinge, false, 0.0f, 3.0f, 4000.0f);
	run(150);
	CHECK(std::fabs(world.hinge_angle(hinge)) < 0.05f);
	CHECK(world.is_free(JPH::RVec3(1.5, 1.2, 3), JPH::Quat::sIdentity(), JPH::Vec3(0.5f, 0.5f, 0.5f)));
	CHECK_FALSE(world.is_free(JPH::RVec3(1.5, 1.2, 5.9), JPH::Quat::sIdentity(), JPH::Vec3(0.2f, 0.2f, 0.2f)));
	world.remove_body(car);
	run(10);
	CHECK(world.hinge_angle(hinge) == 0.0f);
	CHECK(world.is_valid(door));
}

TEST_CASE("character: walking into them pushes a free door open and a light crate along, not a car") {
	using namespace unp::physics;
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	const JPH::BodyID car = world.create_hull(make_hull(cabin()), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 4000.0f, 0.6f);
	const JPH::BodyID door = world.create_hull(make_hull({ plank(JPH::Vec3(1.04f, 0.24f, 5.8f), JPH::Vec3(1.96f, 2.16f, 5.96f)) }), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 60.0f, 0.6f);
	const int hinge = world.create_hinge(car, door, JPH::RVec3(1.1, 0.02, 5.9), JPH::Vec3(0, 1, 0));
	REQUIRE(hinge >= 0);
	world.set_hinge_drive(hinge, false, 0.0f, 3.0f, 0.0f); // no strength: it swings free
	const JPH::BodyID crate = world.create_hull(make_hull({ plank(JPH::Vec3(-0.25f, 0, -0.25f), JPH::Vec3(0.25f, 0.5f, 0.25f)) }), JPH::RVec3(-6, 0.01, 0), JPH::Quat::sIdentity(), 30.0f, 0.6f);
	const JPH::RVec3 car_at = world.get_world_transform(car).GetTranslation();
	CharacterController inside(world, JPH::RVec3(1.5, 0.25, 4.0));  // walks out through the door (+z)
	CharacterController pusher(world, JPH::RVec3(-8, 0.05, 0));     // walks into the crate (+x)
	CharacterController leaner(world, JPH::RVec3(-1.0, 0.05, 3.0)); // walks into the car's side (+x)
	float widest = 0.0f;
	for (int i = 0; i < 180; ++i) {
		inside.set_input({ JPH::Vec3(0, 0, 1.5f) });
		pusher.set_input({ JPH::Vec3(1.5f, 0, 0) });
		leaner.set_input({ JPH::Vec3(1.5f, 0, 0) });
		for (CharacterController *one : { &inside, &pusher, &leaner }) {
			one->update(1.0f / 60.0f);
		}
		world.step(1.0f / 60.0f);
		widest = std::max(widest, std::fabs(world.hinge_angle(hinge)));
	}
	CHECK(widest > 1.0f);                                                                 // the door swung open (and back: it is free)
	CHECK(double(inside.get_feet_position().GetZ()) > 5.6);                               // and they went through
	CHECK(double(world.get_world_transform(crate).GetTranslation().GetX()) > -5.5);       // the crate went along (how far, 0.8 to 1.1 m, hangs on 0.1 mm)
	CHECK(double((world.get_world_transform(car).GetTranslation() - car_at).Length()) < 0.05); // the car didn't
}

TEST_CASE("hinge: a servo turns round more than once, spins, and a hinge stops at its limits") {
	using namespace unp::physics;
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	const auto run = [&](int steps) {
		for (int i = 0; i < steps; ++i) {
			world.step(1.0f / 60.0f);
		}
	};
	const JPH::BodyID base = world.create_hull(make_hull({ plank(JPH::Vec3(-1, 0, -1), JPH::Vec3(1, 0.4f, 1)) }), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 2000.0f, 0.6f);
	const JPH::BodyID arm = world.create_hull(make_hull({ plank(JPH::Vec3(-0.1f, 0.45f, -0.1f), JPH::Vec3(0.9f, 0.6f, 0.1f)) }), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 20.0f, 0.6f);
	const int servo = world.create_hinge(base, arm, JPH::RVec3(0, 0.5, 0), JPH::Vec3(0, 1, 0));
	REQUIRE(servo >= 0);
	const float target = 2.0f * 6.2831853f + 1.0f;
	world.set_hinge_drive(servo, false, target, 6.0f, 2000.0f);
	run(300);
	CHECK(world.hinge_angle(servo) == doctest::Approx(target).epsilon(0.02));
	world.set_hinge_drive(servo, true, -4.0f, 6.0f, 2000.0f);
	run(60);
	const float before = world.hinge_angle(servo);
	run(60);
	CHECK(world.hinge_angle(servo) - before == doctest::Approx(-4.0f).epsilon(0.05));
	// Without strength it holds nothing.
	world.set_hinge_drive(servo, false, 0.0f, 6.0f, 0.0f);
	run(5);

	const JPH::BodyID flap = world.create_hull(make_hull({ plank(JPH::Vec3(-0.9f, 0.45f, 1.0f), JPH::Vec3(0.9f, 0.55f, 2.0f)) }), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 20.0f, 0.6f);
	const int hinge = world.create_hinge(base, flap, JPH::RVec3(0, 0.52, 1.0), JPH::Vec3(1, 0, 0), -1.0f, 1.0f);
	REQUIRE(hinge >= 0);
	world.set_hinge_drive(hinge, false, -3.0f, 4.0f, 3000.0f);
	run(180);
	CHECK(world.hinge_angle(hinge) == doctest::Approx(-1.0f).epsilon(0.08));
}

TEST_CASE("ghost: it touches nothing, no ray finds it, and it turns on a hinge with its weight") {
	using namespace unp::physics;
	PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	const JPH::BodyID base = world.create_hull(make_hull({ plank(JPH::Vec3(-1, 0, -1), JPH::Vec3(1, 0.4f, 1)) }), JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 2000.0f, 0.6f);
	// An arm out to the side, on a hinge about z at the top of the base: it falls down past the ground.
	const JPH::BodyID arm = world.create_ghost(JPH::RVec3(0, 0.02, 0), JPH::Quat::sIdentity(), 20.0f, JPH::Vec3(2.0f, 0.5f, 0.0f), JPH::Vec3(1.0f, 0.1f, 0.1f));
	REQUIRE_FALSE(arm.IsInvalid());
	REQUIRE(world.create_hinge(base, arm, JPH::RVec3(1.0, 0.52, 0), JPH::Vec3(0, 0, 1), 0.0f, 0.0f) >= 0);
	const JPH::BodyID free = world.create_ghost(JPH::RVec3(5, 2.0, 5), JPH::Quat::sIdentity(), 5.0f, JPH::Vec3::sZero(), JPH::Vec3::sReplicate(0.2f));
	for (int i = 0; i < 240; ++i) {
		world.step(1.0f / 60.0f);
	}
	CHECK(world.get_position(free).GetY() < -1.0); // through the ground
	CHECK_FALSE(world.cast_ray(JPH::RVec3(5, 10, 5), JPH::Vec3(0, -1, 0), 30.0f).body == free);
	CHECK(world.is_free(JPH::RVec3(2.0, 0.52, 0), JPH::Quat::sIdentity(), JPH::Vec3(0.3f, 0.3f, 0.3f))); // where the arm was
	CHECK(world.is_valid(base));
}

TEST_CASE("hull: made in a hillside, it rises to the surface and stays there") {
	using namespace unp::physics;
	PhysicsWorld world;
	const auto ground = make_ground(world);
	for (const double deep : { 0.5, 3.0, 12.0 }) {
		const JPH::BodyID car = world.create_hull(make_hull(cabin()), JPH::RVec3(20, 2.0 - deep, 20), JPH::Quat::sIdentity(), 4000.0f, 0.6f);
		float fastest = 0.0f;
		for (int i = 0; i < 360; ++i) {
			world.step(1.0f / 60.0f);
			fastest = std::max(fastest, i > 60 ? world.system().GetBodyInterface().GetLinearVelocity(car).Length() : 0.0f);
		}
		const JPH::RVec3 floor = world.get_world_transform(car) * JPH::Vec3(1.5f, 0.0f, 3.0f);
		CHECK(double(floor.GetY()) == doctest::Approx(ground->height(double(floor.GetX()), double(floor.GetZ()))).epsilon(0.15));
		CHECK(world.get_rotation(car).RotateAxisY().GetY() > 0.9f);
		CHECK(world.system().GetBodyInterface().GetLinearVelocity(car).Length() < 0.2f);
		CHECK(fastest < 20.0f);
		world.remove_body(car);
	}
}

TEST_CASE("ground: a rock is as solid as the ground, for people, blocks and vehicles, until it is cleared away") {
	using namespace unp::physics;
	PhysicsWorld world;
	const auto ground = make_ground(world, false, true);
	const double top = ground->height(10, 10) + 2.0;
	CHECK(world.ground()->top_at(10.5, 9.5, 0.0) == doctest::Approx(top));
	CHECK(world.ground()->top_at(13.0, 9.5, 0.7) == doctest::Approx(0.7));
	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(11, top + 2.0, 11), JPH::Vec3(0.5f, 0.5f, 0.5f));
	CharacterController walker(world, JPH::RVec3(4, ground->height(4, 10) + 0.1, 11.5));
	CharacterController above(world, JPH::RVec3(8.3, top + 1.0, 11.7));
	const auto tick = [&](int frames, float speed) {
		for (int i = 0; i < frames; ++i) {
			walker.set_input({ JPH::Vec3(speed, 0, 0) });
			walker.update(1.0f / 60.0f);
			above.update(1.0f / 60.0f);
			world.step(1.0f / 60.0f);
		}
	};
	tick(240, 4.0f);
	CHECK(double(world.get_position(box).GetY()) == doctest::Approx(top + 0.5).epsilon(0.02));
	CHECK(double(above.get_feet_position().GetY()) == doctest::Approx(top).epsilon(0.03));
	CHECK(double(walker.get_feet_position().GetX()) < 8.0); // stopped by its side
	CHECK(double(walker.get_feet_position().GetX()) > 7.3);
	CHECK(world.ground()->solid_rocks().size() == 1);

	world.ground()->set_taken([](double x, double z) { return std::hypot(x - 10.0, z - 10.0) < 1.0; });
	CHECK(world.ground()->solid_rocks().empty());
	CHECK(world.ground()->top_at(10.5, 9.5, 0.7) == doctest::Approx(0.7));
	tick(60, 4.0f);
	CHECK(double(walker.get_feet_position().GetX()) > 8.5);

	PhysicsWorld other; // a vehicle put down over it stands on it, level
	make_ground(other, false, true);
	const JPH::BodyID car = other.create_hull(make_hull(cabin()), JPH::RVec3(8.5, top + 0.5, 7.0), JPH::Quat::sIdentity(), 4000.0f, 0.6f);
	for (int i = 0; i < 240; ++i) {
		other.step(1.0f / 60.0f);
	}
	const JPH::RVec3 floor = other.get_world_transform(car) * JPH::Vec3(1.5f, 0.0f, 3.0f);
	CHECK(double(floor.GetY()) == doctest::Approx(top).epsilon(0.02));
	CHECK(other.get_rotation(car).RotateAxisY().GetY() > 0.99f);
}

TEST_CASE("hull: one stands on the deck of a long ship") {
	using namespace unp::physics;
	for (const float side : { 4.0f, 16.0f }) {
		for (const float length : { 10.0f, 40.0f, 80.0f }) {
			PhysicsWorld world;
			world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(400, 1, 400));
			std::vector<HullPart> parts;
			for (int deck = 0; deck < 4; ++deck) {
				const float y = 2.4f * float(deck);
				parts.push_back(plank(JPH::Vec3(0.02f, y + 0.02f, 0.02f), JPH::Vec3(side, y + 0.18f, length)));
			}
			const JPH::BodyID ship = world.create_hull(make_hull(parts), JPH::RVec3(0, 0.5, 0), JPH::Quat::sIdentity(), 200000.0f, 0.6f);
			CharacterController walker(world, JPH::RVec3(side * 0.5, 0.9, length * 0.75));
			for (int i = 0; i < 120; ++i) {
				walker.update(1.0f / 60.0f);
				world.step(1.0f / 60.0f);
			}
			CAPTURE(side);
			CAPTURE(length);
			const JPH::Vec3 at(world.get_world_transform(ship).InversedRotationTranslation() * walker.get_feet_position());
			CHECK(at.GetY() == doctest::Approx(0.18f).epsilon(0.15));
			CHECK(walker.is_on_ground());
		}
	}
}

TEST_CASE("character: held on a moving, turning body it stays where it is put on it, and lets go at its speed") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(200, 1, 200));
	// A tall slab tumbling through the air: what a ladder is on, however it goes.
	const JPH::BodyID slab = world.create_dynamic_box(JPH::RVec3(0, 30, 0), JPH::Vec3(1.0f, 2.0f, 0.2f));
	JPH::BodyInterface &bodies = world.system().GetBodyInterface();
	bodies.SetLinearVelocity(slab, JPH::Vec3(20, 0, 0));
	bodies.SetAngularVelocity(slab, JPH::Vec3(0.3f, 0.5f, 0.2f));
	unp::physics::CharacterController climber(world, JPH::RVec3(5, 0.05, 0));
	const JPH::Vec3 feet(0.0f, -1.0f, 0.6f); // in front of the slab, in its frame
	climber.hold(slab, JPH::RVec3(feet), JPH::Vec3::sAxisY(), false);
	REQUIRE(climber.is_held());
	CHECK_FALSE(climber.is_on_ground());
	for (int i = 0; i < 40; ++i) {
		climber.update(1.0f / 60.0f);
		world.step((1.0f / 60.0f));
		climber.after_step();
		const JPH::RMat44 frame = bodies.GetWorldTransform(slab);
		const JPH::RVec3 wanted = frame * feet;
		CHECK(double((climber.get_feet_position() - wanted).Length()) < 1e-3);
	}
	const JPH::Vec3 going = bodies.GetPointVelocity(slab, climber.get_feet_position());
	CHECK(double((climber.get_velocity() - going).Length()) < 1e-3);
	CHECK(climber.get_carrier() == slab);
	climber.let_go();
	CHECK_FALSE(climber.is_held());
	CHECK(climber.get_carrier().IsInvalid()); // in the air
	CHECK(double((climber.get_velocity() - going).Length()) < 1e-3); // keeps going as it did
	climber.update(1.0f / 60.0f); // and falls freely
	CHECK(climber.get_velocity().GetY() < going.GetY());
}

TEST_CASE("character: fits says whether its capsule, upright or turned, is clear of everything") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	world.create_static_box(JPH::RVec3(0, 1, 2), JPH::Vec3(2, 1, 0.1f)); // a wall at z = 2
	world.create_static_box(JPH::RVec3(0, 1.0, -3), JPH::Vec3(2, 0.05f, 2)); // a low roof, 1 m up
	unp::physics::CharacterController body(world, JPH::RVec3(10, 0.05, 10));
	CHECK(body.fits(JPH::RVec3(0, 0.02, 0), JPH::Vec3::sAxisY(), false));
	CHECK_FALSE(body.fits(JPH::RVec3(0, 0.02, 1.95), JPH::Vec3::sAxisY(), false)); // in the wall
	CHECK_FALSE(body.fits(JPH::RVec3(0, -0.3, 0), JPH::Vec3::sAxisY(), false));    // in the ground
	CHECK_FALSE(body.fits(JPH::RVec3(0, 0.02, -3), JPH::Vec3::sAxisY(), false));   // under the roof, standing
	CHECK(body.fits(JPH::RVec3(0, 0.02, -3), JPH::Vec3::sAxisY(), true));          // crouched (0.88 m) it goes under 0.95
	CHECK_FALSE(body.fits(JPH::RVec3(0, 0.02, -3.0), JPH::Vec3(0, 0, 1), true));   // lying from the feet: in the ground
	// Lying along the wall, a body's length from it: clear. Leaning into it: not.
	CHECK(body.fits(JPH::RVec3(0, 0.5, 1.0), JPH::Vec3(1, 0, 0), false));
	CHECK_FALSE(body.fits(JPH::RVec3(0, 0.5, 1.0), JPH::Vec3(0, 0.3f, 1).Normalized(), false));
}

TEST_CASE("character: put somewhere else, a held character lets go") {
	unp::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(50, 1, 50));
	unp::physics::CharacterController body(world, JPH::RVec3(0, 0.05, 0));
	body.hold(JPH::BodyID(), JPH::RVec3(0, 3, 0), JPH::Vec3::sAxisY(), false);
	body.update(1.0f / 60.0f);
	CHECK(double(body.get_feet_position().GetY()) == doctest::Approx(3.0));
	body.set_feet_position(JPH::RVec3(5, 0.05, 5));
	CHECK_FALSE(body.is_held());
	body.update(1.0f / 60.0f);
	CHECK(double(body.get_feet_position().GetX()) == doctest::Approx(5.0).epsilon(0.01));
}

TEST_CASE("waves roll in to a shore and push what is in them toward it, and nothing further out") {
	unp::physics::PhysicsWorld world;
	world.set_ground(std::make_shared<TestGround>(true), true); // the shore at x = 0, the sea at x > 0
	double highest = 0.0, push_near = 0.0, push_far = 0.0, beach = 0.0;
	unp::physics::PhysicsWorld::Water water;
	for (const double x : { -3.0, 25.0, 300.0 }) { // makes the shore known
		world.water_at({ x, 0.0, 0.0 }, water);
		world.finish_shores();
	}
	int along = 0;
	for (int i = 0; i < 300; ++i) {
		world.set_sea_state(i * 0.1, 0.9f);
		REQUIRE(world.water_at({ 25.0, 0.0, 0.0 }, water));
		highest = std::max(highest, water.level);
		push_near = std::max(push_near, double(-water.flow.GetX()));
		along += water.flow.GetX() > 1e-3f || std::fabs(water.flow.GetZ()) > 0.1f;
		REQUIRE(world.water_at({ 300.0, 0.0, 0.0 }, water));
		push_far = std::max(push_far, double(water.flow.Length()));
		REQUIRE(world.water_at({ -3.0, 0.0, 0.0 }, water));
		beach = std::max(beach, water.level);
	}
	MESSAGE("crest " << highest << " m, push " << push_near << " m/s, up the beach " << beach << " m");
	CHECK(highest > 1.2);
	CHECK(push_near > 1.5);
	CHECK(push_near <= 5.0);
	CHECK(along == 0); // straight at the shore, never back out
	CHECK(push_far == 0.0);
	CHECK(beach > 0.5);
	CHECK(world.surf_reach({ -3.0, 0.3, 0.0 }) > 1.0);
	CHECK(world.surf_reach({ -300.0, 30.0, 0.0 }) < 0.0);

	// Still air: a gentle nudge at most.
	double calm = 0.0;
	for (int i = 0; i < 300; ++i) {
		world.set_sea_state(i * 0.1, 0.0f);
		REQUIRE(world.water_at({ 12.0, 0.0, 0.0 }, water));
		calm = std::max(calm, double(water.flow.Length()));
	}
	CHECK(calm < 0.5);

	// A box that floats and a swimmer end up nearer the shore.
	world.set_sea_state(0.0, 0.8f);
	const JPH::BodyID box = world.create_dynamic_box(JPH::RVec3(35, 0, 0), JPH::Vec3(1.0f, 0.4f, 1.0f), JPH::Quat::sIdentity(), unp::physics::BodyMaterial{ 400.0f });
	unp::physics::CharacterController swimmer(world, JPH::RVec3(35, -1.4, 6));
	for (int i = 0; i < 60 * 25; ++i) {
		world.set_sea_state(i / 60.0, 0.8f);
		swimmer.update(1.0f / 60.0f);
		world.step(1.0f / 60.0f);
	}
	const double box_at = double(world.system().GetBodyInterface().GetPosition(box).GetX());
	MESSAGE("box at " << box_at << ", swimmer at " << double(swimmer.get_feet_position().GetX()));
	CHECK(box_at < 25.0);
	CHECK(double(swimmer.get_feet_position().GetX()) < 25.0);
}
