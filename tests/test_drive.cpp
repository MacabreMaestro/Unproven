#include <Jolt/Jolt.h> // must be first

#include <doctest/doctest.h>

#include "core/physics/physics_world.h"

#include <chrono>
#include <cmath>
#include <functional>

using namespace unp::physics;
using unp::vehicles::DriveSpec;

namespace {
class Shaped final : public unp::GroundSource {
public:
	explicit Shaped(std::function<double(double, double)> height) : m_height(std::move(height)) {}
	void heights(std::int64_t x0, std::int64_t z0, int count, float *out) const override {
		for (int j = 0; j < count; ++j) {
			for (int i = 0; i < count; ++i) {
				*out++ = float(m_height(double(x0 + i * unp::kGroundCell), double(z0 + j * unp::kGroundCell)));
			}
		}
	}

private:
	std::function<double(double, double)> m_height;
};

// The reference truck: 5 t, 5 m long, wheels of 0.9 m, the hind ones driven; it looks toward -z. Its
// body begins 0.2 m over the wheels' middles.
struct Truck {
	PhysicsWorld world;
	JPH::BodyID body;
	int drive_id = -1;
	static constexpr float kR = 0.45f;
	explicit Truck(std::function<double(double, double)> height, float travel = 0.15f, float mass = 5000, double lift = 0.02, double z = 0, double x = 0) {
		world.set_ground(std::make_shared<const Shaped>(height), false);
		HullPart hull;
		hull.middle = JPH::Vec3(0, 0.5f, 0);
		hull.half = JPH::Vec3(0.9f, 0.4f, 2.5f);
		const JPH::RVec3 at = to_jolt(world.chart().position({ x, height(x, z) + double(kR) + lift, z }));
		body = world.create_hull(make_hull({ hull }), at, upright_at(at), mass, 0.6f);
		DriveSpec spec;
		spec.nodes = 4;
		spec.engines.push_back({ 0, 4.5f });
		spec.gearboxes.push_back({ 0, 1, unp::vehicles::spread_ratios(5, 5.0f, 1.0f), 5.0f, 0 });
		spec.differentials.push_back({ 1, 2, 3, 6.6f, false });
		std::vector<WheelSetup> wheels;
		for (int i = 0; i < 4; ++i) {
			WheelSetup wheel;
			wheel.body = body;
			wheel.middle = JPH::Vec3(i % 2 ? 0.85f : -0.85f, 0, i < 2 ? -1.6f : 1.6f);
			wheel.radius = kR;
			wheel.width = 0.25f;
			wheel.travel = travel;
			wheel.partner = i ^ 1;
			wheels.push_back(wheel);
			spec.wheels.push_back({ i < 2 ? -1 : i, kR, 8.0f });
		}
		drive_id = world.create_drive(spec, wheels, { body });
		REQUIRE(drive_id >= 0);
	}
	Drive &drive() { return *world.drive(drive_id); }
	// Positive to the left.
	void run(double seconds, float throttle, float brake, float steering = 0, bool hold = false, const std::function<void()> &each = {}) {
		for (int k = 0; k < int(seconds * 60.0); ++k) {
			drive().train().set_engine(0, throttle, true);
			for (int i = 0; i < 4; ++i) {
				drive().set_brake(i, brake, hold);
			}
			drive().set_steering(0, steering);
			drive().set_steering(1, steering);
			world.step(1.0f / 60.0f);
			if (each) {
				each();
			}
		}
	}
	JPH::Vec3 local(JPH::Vec3Arg v) const { return world.get_rotation(body).Conjugated() * v; }
	JPH::Vec3 velocity() { return world.system().GetBodyInterface().GetLinearVelocity(body); }
	float forward() { return -local(velocity()).GetZ(); }
	unp::Place place() const { return world.chart().place(to_planet(world.get_position(body))); }
	float lean() const { return (world.get_rotation(body) * JPH::Vec3::sAxisY()).Dot(up_at(world.get_position(body))); }
};
double flat(double, double) { return 10.0; }
} // namespace

TEST_CASE("drive: a truck stands as it was built, still, and falls asleep") {
	for (const float travel : { 0.15f, 0.0f }) {
		CAPTURE(travel);
		Truck truck(flat, travel);
		truck.run(4.0, 0, 1.0f, 0, true);
		for (int i = 0; i < 4; ++i) {
			const Drive::WheelState wheel = truck.drive().state(i);
			CHECK(wheel.on_ground);
			CHECK(std::fabs(wheel.drop) < 0.012);
			CHECK(wheel.load == doctest::Approx(5000 * 9.81 / 4).epsilon(0.06));
		}
		CHECK(truck.lean() > 0.9999f);
		CHECK(truck.velocity().Length() < 0.005f);
		CHECK(truck.place().altitude == doctest::Approx(10.0 + Truck::kR).epsilon(0.002));
		truck.drive().train().set_engine(0, 0, false);
		for (int k = 0; k < 240; ++k) {
			truck.world.step(1.0f / 60.0f);
		}
		CHECK_FALSE(truck.world.system().GetBodyInterface().IsActive(truck.body));
	}
}

TEST_CASE("drive: it pulls away, reaches the speed its numbers say, brakes and reverses") {
	Truck truck(flat);
	truck.run(1.5, 0, 0);
	CHECK(std::fabs(truck.forward()) < 0.05f);
	truck.run(5.0, 1.0f, 0);
	CHECK(truck.forward() > 5.0f);
	CHECK(std::fabs(truck.place().x) < 0.2); // straight on
	CHECK(truck.lean() > 0.995f);
	truck.run(50.0, 1.0f, 0);
	CHECK(truck.drive().train().gear(0) == 5);
	CHECK(truck.forward() * 3.6f == doctest::Approx(71).epsilon(0.07));
	const float fast = truck.forward();
	double seconds = 0;
	while (truck.forward() > 0.1f && seconds < 10) {
		truck.run(1.0 / 60.0, 0, 1.0f);
		seconds += 1.0 / 60.0;
	}
	CHECK(seconds < double(fast) / (0.65 * 9.81)); // and doesn't lock its wheels
	CHECK(seconds > double(fast) / (1.0 * 9.81));
	truck.run(1.0, 0, 1.0f);
	CHECK(truck.velocity().Length() < 0.02f);
	truck.drive().train().set_forward(false);
	truck.run(4.0, 0.7f, 0);
	CHECK(truck.forward() < -1.5f);
}

TEST_CASE("drive: it steers where its wheels point, and stays on them") {
	Truck truck(flat);
	truck.run(5.0, 0.6f, 0);
	const auto heading = [&] { const JPH::Vec3 f = upright_at(truck.world.get_position(truck.body)).Conjugated() * (truck.world.get_rotation(truck.body) * JPH::Vec3(0, 0, -1)); return std::atan2(-f.GetX(), -f.GetZ()); };
	truck.run(1.0, 0.1f, 0.0f, 0.3f);
	const float before = heading(), speed = truck.forward();
	truck.run(1.0, 0.1f, 0.0f, 0.3f);
	const float turned = std::remainder(heading() - before, 6.2831853f);
	CHECK(turned > 0.1f); // to the left
	const float radius = 0.5f * (speed + truck.forward()) / turned;
	CHECK(radius == doctest::Approx(3.2 / std::tan(0.3)).epsilon(0.25)); // its wheelbase over the tangent
	CHECK(truck.lean() > 0.97f);
	truck.run(8.0, 0.3f, 0, -0.3f);
	CHECK(truck.lean() > 0.95f);
	CHECK(truck.drive().state(0).on_ground);
}

TEST_CASE("drive: a handbrake holds it on a steep slope, and first gear climbs one in four") {
	Truck truck([](double, double z) { return 200.0 - 0.25 * z; }, 0.15f, 5000, 0.08);
	truck.run(3.0, 0, 1.0f, 0, true);
	const double at = truck.place().z;
	truck.run(5.0, 0, 1.0f, 0, true);
	CHECK(std::fabs(truck.place().z - at) < 0.01);
	truck.run(8.0, 1.0f, 0);
	CHECK(truck.place().z < at - 8.0); // uphill is toward -z
	CHECK(truck.drive().train().gear(0) <= 2);
	// Across the slope it doesn't slide down either.
	Truck across([](double x, double) { return 200.0 + 0.25 * x; }, 0.15f, 5000, 0.35);
	across.run(3.0, 0, 1.0f, 0, true);
	const double x = across.place().x;
	across.run(5.0, 0, 1.0f, 0, true);
	CHECK(std::fabs(across.place().x - x) < 0.02);
}

TEST_CASE("drive: fast over the edges of the ground's tiles, flat and rough, nothing jolts it") {
	// Flat: whatever it does up and down comes from the edges between triangles and tiles.
	Truck truck(flat);
	truck.run(1.0, 0, 0);
	truck.world.system().GetBodyInterface().SetLinearVelocity(truck.body, truck.world.get_rotation(truck.body) * JPH::Vec3(0, 0, -40));
	for (int i = 0; i < 4; ++i) {
		truck.drive().train().set_wheel_speed(i, 40.0 / Truck::kR);
	}
	truck.drive().train().set_clutch(0);
	float jolt = 0, spin = 0;
	bool all = true;
	int steps = 0;
	truck.run(12.0, 0, 0, 0, false, [&] {
		if (++steps < 240) { // it goes up through its gears first
			return;
		}
		jolt = std::max(jolt, std::fabs(truck.velocity().Dot(up_at(truck.world.get_position(truck.body)))));
		spin = std::max(spin, truck.world.system().GetBodyInterface().GetAngularVelocity(truck.body).Length());
		for (int i = 0; i < 4; ++i) {
			all = all && truck.drive().state(i).on_ground;
		}
	});
	CHECK(truck.place().z < -300.0);
	CHECK(jolt < 0.02f);
	CHECK(spin < 0.02f); // (a hundredth of a radian per second, for one step, at some edges)
	CHECK(all);
	// Rough: open land at 15 m/s, over hundreds of edges.
	Truck rough([](double x, double z) { return 10.0 + 0.12 * std::sin(x * 0.9 + z * 0.7) + 1.5 * std::sin(z * 0.05) + 0.05 * std::sin(z * 2.1 + x); }, 0.15f, 5000, 0.25);
	rough.run(1.0, 0, 0);
	float leaned = 1;
	rough.run(25.0, 1.0f, 0, 0, false, [&] { leaned = std::min(leaned, rough.lean()); });
	CHECK(leaned > 0.85f);
	CHECK(rough.forward() > 8.0f);
	CHECK(rough.place().altitude > 7.5);
	CHECK(rough.place().altitude < 13.5);
}

TEST_CASE("drive: on another vehicle's deck both move as they should") {
	Truck truck(flat, 0.15f, 5000, 1.52);
	HullPart deck;
	deck.half = JPH::Vec3(3, 0.5f, 8);
	// (Not with an edge right on the ground's grid lines: there it stands against the next triangle.)
	const JPH::RVec3 at = to_jolt(truck.world.chart().position({ 0.4, 11.0, 0.7 }));
	const JPH::BodyID ship = truck.world.create_hull(make_hull({ deck }), at, upright_at(at), 10000, 0.0f);
	truck.run(2.0, 0, 1.0f, 0, true);
	CHECK(truck.drive().state(0).on_ground);
	truck.run(1.2, 1.0f, 0);
	JPH::BodyInterface &bodies = truck.world.system().GetBodyInterface();
	const JPH::Vec3 pushed = bodies.GetLinearVelocity(ship);
	CHECK(truck.forward() > 0.4f);
	CHECK(pushed.GetZ() > 0.15f); // back from under it: the deck slides
	truck.world.remove_body(ship); // while it stands on it
	truck.run(2.0, 0, 1.0f, 0, true);
	CHECK(truck.place().altitude > 9.5);
	truck.world.remove_body(truck.body);
	CHECK(truck.world.drive(truck.drive_id) == nullptr);
	truck.world.step(1.0f / 60.0f);
}

TEST_CASE("drive: a crash, a fall and a roll leave everything finite, and a truck is cheap") {
	Truck truck(flat, 0.15f, 5000, 30.0);
	truck.world.create_static_box(to_jolt(truck.world.chart().position({ 0, 11, -40 })), JPH::Vec3(20, 3, 1));
	truck.run(5.0, 1.0f, 0, 0.2f);
	truck.world.system().GetBodyInterface().SetAngularVelocity(truck.body, truck.world.get_rotation(truck.body) * JPH::Vec3(0, 0, 6));
	truck.world.system().GetBodyInterface().SetLinearVelocity(truck.body, truck.world.get_rotation(truck.body) * JPH::Vec3(3, 3, -30));
	truck.run(10.0, 1.0f, 0, -0.5f);
	CHECK(std::isfinite(truck.velocity().Length()));
	CHECK(truck.velocity().Length() < 40.0f);
	CHECK(truck.place().altitude > 9.0);
	CHECK(truck.place().altitude < 20.0);
	const auto start = std::chrono::steady_clock::now();
	Truck timed(flat);
	timed.run(10.0, 1.0f, 0);
	const double each = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / 600.0;
	MESSAGE("a step with one truck: " << each << " ms");
}
