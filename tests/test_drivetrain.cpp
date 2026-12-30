#include <doctest/doctest.h>

#include "core/vehicles/drivetrain.h"

#include <cmath>
#include <limits>
#include <random>

using namespace unp::vehicles;

namespace {
// The reference truck: 5 t, an inline six of 4.5 L, five gears from 5 to 1, 6.6 in the axle.
DriveSpec truck(int gears = 5) {
	DriveSpec spec;
	spec.nodes = 4; // engine side, gearbox out, left, right
	spec.engines.push_back({ 0, 4.5f });
	spec.gearboxes.push_back({ 0, 1, spread_ratios(gears, 5.0f, 1.0f), 5.0f, 0 });
	spec.differentials.push_back({ 1, 2, 3, 6.6f, false });
	spec.wheels.push_back({ 2, 0.45f, 8.0f });
	spec.wheels.push_back({ 3, 0.45f, 8.0f });
	spec.wheels.push_back({ -1, 0.45f, 8.0f });
	spec.wheels.push_back({ -1, 0.45f, 8.0f });
	return spec;
}

// A vehicle that only goes forward and back, on wheels that each hold `grip` N.
struct Track {
	Drivetrain drive;
	double mass, speed = 0, pull = 0; // kg, m/s, N against it
	std::vector<double> grip;
	int shifts = 0;
	Track(const DriveSpec &spec, double mass_, double grip_) :
			drive(spec), mass(mass_), grip(spec.wheels.size(), grip_) {}
	void run(double seconds, float throttle, float brake = 0.0f) {
		constexpr float dt = 1.0f / 60.0f;
		const std::size_t n = grip.size();
		std::vector<int> own;
		for (std::size_t i = 0; i < n; ++i) {
			own.push_back(int(i));
		}
		for (int k = 0; k < int(seconds * 60.0); ++k) {
			for (std::size_t e = 0; e < drive.spec().engines.size(); ++e) {
				drive.set_engine(int(e), throttle, true);
			}
			for (const int i : own) {
				drive.set_brake(i, brake);
			}
			const int before = drive.spec().gearboxes.empty() ? 1 : drive.gear(0);
			drive.begin(dt);
			speed -= pull / mass * double(dt);
			for (int iteration = 0; iteration < 10; ++iteration) {
				std::vector<Drivetrain::Contact> contacts;
				for (const int i : own) {
					contacts.push_back({ i, float(speed), float(grip[std::size_t(i)] * double(dt)) });
				}
				drive.solve(contacts, std::vector<double>(n * n, 1.0 / mass), own);
				for (const Drivetrain::Contact &contact : contacts) {
					speed += double(contact.push) / mass;
				}
			}
			drive.finish();
			shifts += before != 0 && !drive.spec().gearboxes.empty() && drive.gear(0) == 0 ? 1 : 0;
			REQUIRE(std::isfinite(speed));
		}
	}
	double slip(int wheel) const { return drive.wheel_speed(wheel) * double(drive.spec().wheels[std::size_t(wheel)].radius) - speed; }
};
} // namespace

TEST_CASE("drivetrain: what is bounded is solved exactly") {
	std::mt19937 random(5);
	std::uniform_real_distribution<double> any(-1.0, 1.0);
	for (int round = 0; round < 400; ++round) {
		const std::size_t n = 1 + std::size_t(round % 14);
		std::vector<double> root(n * n), h(n * n, 0.0), q(n), low(n), high(n), z;
		for (double &v : root) {
			v = any(random);
		}
		for (std::size_t i = 0; i < n; ++i) {
			q[i] = any(random);
			low[i] = -std::fabs(any(random));
			high[i] = round % 3 ? std::fabs(any(random)) : 100.0;
			for (std::size_t k = 0; k < n; ++k) {
				for (std::size_t m = 0; m < n; ++m) {
					h[i * n + k] += root[i * n + m] * root[k * n + m];
				}
				h[i * n + k] += i == k ? 0.05 : 0.0;
			}
		}
		solve_bounded(h, q, low, high, z);
		for (std::size_t i = 0; i < n; ++i) {
			double rest = q[i];
			for (std::size_t k = 0; k < n; ++k) {
				rest += h[i * n + k] * z[k];
			}
			REQUIRE(z[i] >= low[i]);
			REQUIRE(z[i] <= high[i]);
			if (z[i] > low[i] + 1e-9) {
				CHECK(rest < 1e-6);
			}
			if (z[i] < high[i] - 1e-9) {
				CHECK(rest > -1e-6);
			}
		}
	}
}

TEST_CASE("drivetrain: the reference truck pulls, shifts and goes as fast as its numbers say") {
	EngineSpec engine{ 0, 4.5f };
	CHECK(engine.peak_torque() == doctest::Approx(269).epsilon(0.01));
	CHECK(engine.power() == doctest::Approx(77000).epsilon(0.06));
	Track truck_(truck(), 5000, 11000);
	truck_.run(2.0, 0.0f); // the engine runs and the truck stands
	CHECK(truck_.drive.engine_rpm(0) == doctest::Approx(600).epsilon(0.05));
	CHECK(std::fabs(truck_.speed) < 0.01);
	truck_.run(1.0, 1.0f);
	const double early = truck_.speed;
	CHECK(early > 1.0); // about 3 m/s^2 in first
	CHECK(early < 4.0);
	truck_.run(60.0, 1.0f);
	CHECK(truck_.drive.gear(0) == 5);
	CHECK(truck_.shifts == 4);
	CHECK(truck_.speed * 3.6 == doctest::Approx(72).epsilon(0.05)); // 2,800 rpm in top gear
	CHECK(std::fabs(truck_.slip(0)) < 0.1);
	const double fast = truck_.speed;
	truck_.run(5.0, 0.0f); // the engine holds it back
	CHECK(truck_.speed < fast - 0.5);
	CHECK(truck_.speed > 5.0);
	truck_.run(10.0, 0.0f, 3000.0f);
	CHECK(std::fabs(truck_.speed) < 1e-3);
	CHECK(truck_.drive.engine_rpm(0) == doctest::Approx(600).epsilon(0.1)); // it didn't stall
	CHECK(truck_.drive.gear(0) == 1);
	truck_.drive.set_forward(false);
	truck_.run(4.0, 1.0f);
	CHECK(truck_.drive.gear(0) == -1);
	CHECK(truck_.speed < -2.0);
	CHECK(truck_.drive.wheel_speed(0) < 0);
}

TEST_CASE("drivetrain: brakes hold it on a slope, first gear climbs, and it doesn't hunt between gears") {
	for (const int gears : { 3, 5, 8 }) {
		CAPTURE(gears);
		Track one(truck(gears), 5000, 11000);
		one.pull = 5000 * 9.81 * 0.2;
		one.run(5.0, 0.0f, 3000.0f);
		CHECK(std::fabs(one.speed) < 1e-3);
		one.run(30.0, 1.0f); // one in five
		CHECK(one.speed > 1.5);
		const int before = one.shifts;
		one.run(60.0, 1.0f);
		CHECK(one.shifts - before <= 10);
		CHECK(one.speed > 1.5);
	}
}

TEST_CASE("drivetrain: a wheel off the ground spins, unless the differential is locked") {
	Track one(truck(), 5000, 11000);
	one.grip[0] = 0;
	one.run(3.0, 0.6f);
	CHECK(std::fabs(one.speed) < 0.3);
	CHECK(one.drive.wheel_speed(0) > 5.0);
	Track locked(truck(), 5000, 11000);
	locked.grip[0] = 0;
	locked.drive.set_locked(0, true);
	locked.run(3.0, 0.6f);
	CHECK(locked.speed > 1.5);
	CHECK(locked.drive.wheel_speed(0) == doctest::Approx(locked.drive.wheel_speed(1)).epsilon(0.001));
}

TEST_CASE("drivetrain: with little grip the wheels spin and the push is what the tires hold") {
	Track one(truck(), 5000, 1000);
	one.run(2.0, 1.0f);
	CHECK(one.speed == doctest::Approx(0.8 * 2.0 * 2000.0 / 5000.0).epsilon(0.25)); // both driven ones
	CHECK(one.slip(0) > 0.5);
	Track braked(truck(), 5000, 1000);
	braked.speed = 15;
	for (int i = 0; i < 4; ++i) {
		braked.drive.set_wheel_speed(i, 15 / 0.45);
	}
	braked.run(1.0, 0.0f, 5000.0f); // locked: all four slide
	CHECK(braked.drive.wheel_speed(2) == doctest::Approx(0));
	CHECK(braked.speed == doctest::Approx(15.0 - 4000.0 / 5000.0).epsilon(0.03));
}

TEST_CASE("drivetrain: while its wheels spin it doesn't go up a gear") {
	for (const bool told : { false, true }) {
		Track track(truck(), 5000.0, 0.0);
		track.grip[0] = 9000.0; // one driven wheel on ice: the other gets no more
		for (int step = 0; step < 240; ++step) {
			for (int i = 0; told && i < 4; ++i) {
				track.drive.set_rolling(i, float(track.speed) / 0.45f);
			}
			track.run(1.0 / 60.0 + 1e-6, 1.0f);
		}
		CHECK(track.slip(1) > 1.0);
		CHECK((track.drive.gear(0) == 1) == told);
		track.grip[1] = 9000.0; // off the ice
		for (int i = 0; i < 4; ++i) {
			track.drive.set_rolling(i, std::numeric_limits<float>::quiet_NaN());
		}
		track.run(20.0, 1.0f);
		CHECK(track.drive.gear(0) > 1);
	}
}

TEST_CASE("drivetrain: engines joined on one shaft share the work, and one without a gearbox still pulls away") {
	DriveSpec two = truck();
	two.engines.push_back({ 0, 4.5f });
	Track one(truck(), 20000, 60000), both(two, 20000, 60000);
	one.run(8.0, 1.0f);
	both.run(8.0, 1.0f);
	CHECK(both.speed > 1.4 * one.speed);
	CHECK(both.drive.engine_rpm(0) == doctest::Approx(both.drive.engine_rpm(1)).epsilon(0.02));
	DriveSpec direct;
	direct.nodes = 3;
	direct.engines.push_back({ 0, 4.5f });
	direct.differentials.push_back({ 0, 1, 2, 6.6f, false });
	direct.wheels.push_back({ 1, 0.45f, 8.0f });
	direct.wheels.push_back({ 2, 0.45f, 8.0f });
	Track plain(direct, 1500, 7000);
	plain.run(10.0, 1.0f);
	CHECK(plain.speed > 5.0);
	plain.run(10.0, 0.0f, 3000.0f);
	CHECK(std::fabs(plain.speed) < 1e-3);
	CHECK(plain.drive.engine_rpm(0) == doctest::Approx(600).epsilon(0.1));
}

TEST_CASE("drivetrain: shafts joined in a ring, engines with nothing to turn and no engine at all") {
	DriveSpec ring = truck();
	ring.differentials.push_back({ 1, 2, 3, 6.6f, false }); // the same axle twice
	Track one(ring, 5000, 11000);
	one.run(5.0, 1.0f);
	CHECK(one.speed > 5.0);
	DriveSpec alone;
	alone.nodes = 1;
	alone.engines.push_back({ 0, 0.75f });
	Drivetrain idle(alone);
	idle.set_engine(0, 1.0f, true);
	for (int i = 0; i < 300; ++i) {
		idle.begin(1.0f / 60.0f);
		idle.finish();
	}
	CHECK(idle.engine_rpm(0) == doctest::Approx(2800).epsilon(0.05));
	idle.set_engine(0, 1.0f, false);
	for (int i = 0; i < 900; ++i) {
		idle.begin(1.0f / 60.0f);
		idle.finish();
	}
	CHECK(idle.engine_rpm(0) == 0.0f);
	DriveSpec cart;
	cart.wheels.push_back({ -1, 0.45f, 8.0f });
	Track rolls(cart, 500, 5000);
	rolls.speed = 3;
	rolls.drive.set_wheel_speed(0, 3.0 / 0.45);
	rolls.run(2.0, 1.0f);
	CHECK(rolls.speed == doctest::Approx(3.0).epsilon(0.02));
	CHECK(rolls.drive.wheel_speed(0) == doctest::Approx(3.0 / 0.45).epsilon(0.02));
}
