#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Body/BodyFilter.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Vehicle/VehicleConstraint.h>

#include "core/vehicles/drivetrain.h"
#include "core/vehicles/tires.h"

#include <functional>
#include <memory>
#include <vector>

namespace unp::physics {

// One wheel as it is built, in the frame of the body that carries it (metres).
struct WheelSetup {
	JPH::BodyID body;
	JPH::Vec3 middle = JPH::Vec3::sZero();
	JPH::Vec3 up = JPH::Vec3::sAxisY(), forward = JPH::Vec3(0, 0, -1); // unit long, at right angles
	float radius = 0.5f, width = 0.2f;
	float travel = 0.0f;   // m up and down from there on its springs; 0: held fast, only the tire gives
	float stiffness = 1.0f; // of its springs: 1 as it should be for the weight on it, 0.5 half as fast a swing, 2 twice
	float damping = 1.0f;  // of its springs: 1 as it should be
	float height = 0.0f;   // m it stands lower than it was built, which lifts the vehicle
	float roll = 1.0f;     // against leaning: 1 as usual, 0 not at all
	int partner = -1;      // the wheel across from it
	vehicles::Tire tire = vehicles::Tire::kAllTerrain;
	float inflated = 1.0f; // 1 as usual, 0.5 half the pressure, 2 twice
};

// The wheels of a vehicle on the ground, and the drivetrain that turns them. They are no bodies: a
// cylinder is cast down from each (Jolt's VehicleConstraint, one for each body with wheels), springs
// hold the body up on what it finds, and the Drivetrain and the brakes push it along there.
//
// Springs are worked out from the weight on each wheel as it is made, so that it stands as it was
// built.
class Drive {
public:
	// `bodies`: all of the vehicle's, which its own wheels don't stand on.
	Drive(JPH::PhysicsSystem &system, vehicles::DriveSpec spec, const std::vector<WheelSetup> &wheels, std::vector<JPH::BodyID> bodies, float gravity);
	~Drive();
	Drive(const Drive &) = delete;
	Drive &operator=(const Drive &) = delete;

	vehicles::Drivetrain &train() { return m_train; }
	const vehicles::Drivetrain &train() const { return m_train; }
	int wheel_count() const { return int(m_wheels.size()); }

	void wake(); // it was told something new: at rest, the physics no longer looks at it
	void set_steering(int wheel, float angle); // radians, to the left
	// 0 to 1 of what stops it with its share of the vehicle's weight. `hold`: may lock the wheel (a
	// handbrake); else it stays just short of that, so that the vehicle can be steered.
	void set_brake(int wheel, float share, bool hold);

	struct WheelState {
		float drop = 0;     // m down from where it was built (up: less than 0)
		float steering = 0, angle = 0, speed = 0; // radians, radians per second
		float slip = 0;     // m/s its tire slides over the ground
		float load = 0;     // N on it
		bool on_ground = false;
		float grip = 0;     // of the weight on it: what its tire holds there
		GroundMix ground;   // what it stands on
	};
	WheelState state(int wheel) const;
	void set_angle(int wheel, float angle);

	// Around PhysicsSystem::Update(). `ground_at`: what the ground is made of at a place, asked where a
	// wheel stands on it; `wet`: by rain, 0 to 1.
	using GroundAt = std::function<GroundMix(JPH::RVec3Arg)>;
	void begin(float dt);
	void finish(float dt, const GroundAt &ground_at, float wet);
	// False once none of its wheels are on anything any more.
	bool remove_body(const JPH::BodyID &id);
	bool has(const JPH::BodyID &id) const;

private:
	class Controller;
	class Tester;
	friend class Controller;
	class NotItself final : public JPH::BodyFilter {
	public:
		std::vector<JPH::BodyID> own;
		bool ShouldCollide(const JPH::BodyID &id) const override;
	};
	struct Wheel {
		WheelSetup setup;
		float up = 0, down = 0;    // m it goes from where it was built
		float share = 0;           // N on it at rest
		float steering = 0, brake = 0, angle = 0;
		bool hold = false;
		int constraint = -1, index = -1; // and its number there
		float slip = 0, load = 0, drop = 0;
		bool on_ground = false;
		vehicles::Traction traction; // where it stands
		GroundMix ground;
		JPH::RVec3 looked = JPH::RVec3::sZero(); // where `ground` was asked for
		bool on_tile = false;        // it was the ground itself
	};
	struct Part { // the wheels of one body
		JPH::BodyID body;
		JPH::Ref<JPH::VehicleConstraint> constraint; // null: gone
		std::vector<int> wheels;
		struct Bar { // against leaning
			float stiffness = 0, spring = 0, damping = 0; // N/m of itself, and of the springs beside it
		};
		std::vector<Bar> bars;
	};
	JPH::PhysicsSystem &m_system;
	vehicles::Drivetrain m_train;
	std::vector<Wheel> m_wheels;
	std::vector<Part> m_parts;
	std::vector<JPH::BodyID> m_bodies;
	NotItself m_filter;
	JPH::Ref<JPH::VehicleCollisionTester> m_tester;
};

} // namespace unp::physics
