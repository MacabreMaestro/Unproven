#include <Jolt/Jolt.h>

#include <doctest/doctest.h>

#include "core/physics/physics_world.h"

TEST_CASE("a dynamic box falls and comes to rest on the ground") {
	bg::physics::PhysicsWorld world;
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
