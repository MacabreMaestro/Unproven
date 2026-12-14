#include <Jolt/Jolt.h>

#include <doctest/doctest.h>

#include "core/physics/physics_world.h"

#include <vector>

TEST_CASE("a dynamic box falls and comes to rest on the ground") {
	sw::physics::PhysicsWorld world;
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
	sw::physics::PhysicsWorld world;
	world.create_static_box(JPH::RVec3(0, -1, 0), JPH::Vec3(60, 1, 60));
	std::vector<JPH::BodyID> ids;
	for (int y = 0; y < 10; ++y) {
		for (int z = 0; z < 10; ++z) {
			for (int x = 0; x < 10; ++x) {
				const JPH::Quat rot = JPH::Quat::sRotation(JPH::Vec3(0.3f, 1.0f, 0.2f).Normalized(), 0.37f * (x + y + z));
				ids.push_back(world.create_dynamic_box(
						JPH::RVec3(x * 1.3 - 6.0, 2.0 + y * 1.4, z * 1.3 - 6.0), JPH::Vec3(0.5f, 0.5f, 0.5f), rot));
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
