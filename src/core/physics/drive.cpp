#include <Jolt/Jolt.h>

#include "core/physics/drive.h"

#include "core/physics/ground_collision.h"
#include "core/physics/layers.h"

#include <Jolt/Core/StreamIn.h>
#include <Jolt/Core/StreamOut.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/StateRecorder.h>
#include <Jolt/Physics/Vehicle/VehicleCollisionTester.h>
#include <Jolt/Physics/Vehicle/VehicleController.h>

#include <algorithm>
#include <cmath>

namespace unp::physics {

namespace {
constexpr float kSpringHertz = 1.7f, kSpringDamping = 0.4f; // of an axle's springs at stiffness 1
constexpr float kTireHertz = 4.5f, kTireDamping = 0.5f;     // of the tire alone, where nothing else gives
constexpr float kTireTravel = 0.02f;                        // m up, of the same
constexpr float kGrip = 0.9f;       // of the weight on a wheel: what its brakes are made for
constexpr float kBrakes = 1.15f;    // of what the tire holds at rest, a brake at full
constexpr float kLookAgain = 1.0f;  // m a wheel goes until it is asked again what the ground is made of
constexpr float kNoLock = 0.92f;    // of what the tire holds now: as far as a brake goes that doesn't lock it
constexpr float kSlipAngle = 0.12f; // sideways slip (of the speed) at which a tire holds all it can
constexpr float kDrag = 0.8f;       // of its cross-section: a truck's, not a brick's
constexpr float kAir = 1.225f;      // kg/m^3
constexpr float kRollCenter = 0.6f; // an axle's springs against leaning: this much of their stiffness more
constexpr float kLoose = 0.2f;      // of that, up to a walk: held stiff, the axles would lift wheels off uneven ground
constexpr float kWalk = 2.0f, kBends = 7.0f; // m/s: from here it holds more, and from here all it can

// The weight on each wheel of a body at rest: the flattest spread that holds it up without turning it.
std::vector<float> weights(const std::vector<JPH::Vec3> &at, JPH::Vec3Arg up, JPH::Vec3Arg middle, float weight) {
	const std::size_t n = at.size();
	const JPH::Vec3 u = up.GetNormalizedPerpendicular(), v = up.Cross(u);
	// a + b x + c y at each: three equations (sum, and turning about both ways).
	double k[3][4] = {};
	for (const JPH::Vec3 &p : at) {
		const JPH::Vec3 from = p - middle;
		const double row[3] = { 1.0, double(from.Dot(u)), double(from.Dot(v)) };
		for (int i = 0; i < 3; ++i) {
			for (int j = 0; j < 3; ++j) {
				k[i][j] += row[i] * row[j];
			}
		}
	}
	k[0][3] = double(weight);
	k[1][1] += 1e-3, k[2][2] += 1e-3; // all on one line
	for (int i = 0; i < 3; ++i) {
		for (int j = 0; j < 3; ++j) {
			if (j != i) {
				const double share = k[j][i] / k[i][i];
				for (int m = 0; m < 4; ++m) {
					k[j][m] -= share * k[i][m];
				}
			}
		}
	}
	std::vector<float> out;
	for (const JPH::Vec3 &p : at) {
		const JPH::Vec3 from = p - middle;
		const double load = k[0][3] / k[0][0] + k[1][3] / k[1][1] * double(from.Dot(u)) + k[2][3] / k[2][2] * double(from.Dot(v));
		out.push_back(std::max(float(load), 0.25f * weight / float(n)));
	}
	return out;
}
} // namespace

// Pushes one body along on its wheels. Jolt asks it for settings and saved states only where a game
// uses those, which this one doesn't.
class Drive::Controller final : public JPH::VehicleController {
public:
	class Settings final : public JPH::VehicleControllerSettings {
	public:
		Drive *drive = nullptr;
		int part = 0;
		void SaveBinaryState(JPH::StreamOut &) const override {}
		void RestoreBinaryState(JPH::StreamIn &) override {}
		JPH::VehicleController *ConstructController(JPH::VehicleConstraint &constraint) const override { return new Controller(constraint, *drive, part); }
	};
	Controller(JPH::VehicleConstraint &constraint, Drive &drive, int part) :
			VehicleController(constraint), m_drive(drive), m_part(part) {}
	JPH::Ref<JPH::VehicleControllerSettings> GetSettings() const override { return nullptr; }

protected:
	class OwnWheel final : public JPH::Wheel {
	public:
		using JPH::Wheel::Wheel;
		JPH::Body *ground() { return mContactBody; } // null in the air; only during a step
	};
	JPH::Wheel *ConstructWheel(const JPH::WheelSettings &settings) const override { return new OwnWheel(settings); }
	OwnWheel &wheel_at(int index) { return *static_cast<OwnWheel *>(mConstraint.GetWheel(JPH::uint(index))); }
	bool AllowSleep() const override { return !m_drive.m_train.is_running(); }
	void SaveState(JPH::StateRecorder &) const override {}
	void RestoreState(JPH::StateRecorder &) override {}
#ifdef JPH_DEBUG_RENDERER
	void Draw(JPH::DebugRenderer *) const override {}
#endif

	void PreCollide(float, JPH::PhysicsSystem &) override {
		const std::vector<int> &own = m_drive.m_parts[std::size_t(m_part)].wheels;
		for (std::size_t i = 0; i < own.size(); ++i) {
			mConstraint.GetWheel(JPH::uint(i))->SetSteerAngle(m_drive.m_wheels[std::size_t(own[i])].steering);
		}
	}

	// What stays the same through the step: how the vehicle answers a push at each wheel, and how
	// much each tire holds it sideways.
	void PostCollide(float, JPH::PhysicsSystem &) override {
		const std::vector<int> &own = m_drive.m_parts[std::size_t(m_part)].wheels;
		const JPH::Body &body = *mConstraint.GetVehicleBody();
		m_touching.clear();
		for (std::size_t i = 0; i < own.size(); ++i) {
			OwnWheel &wheel = wheel_at(int(i));
			if (wheel.ground() == nullptr) {
				continue;
			}
			Touch touch;
			touch.index = int(i);
			touch.wheel = own[i];
			touch.along = wheel.GetContactLongitudinal();
			touch.arm = JPH::Vec3(wheel.GetContactPosition() - body.GetCenterOfMassPosition());
			touch.ground = wheel.ground();
			touch.ground_arm = JPH::Vec3(wheel.GetContactPosition() - touch.ground->GetCenterOfMassPosition());
			const JPH::Vec3 over = touch.over(body);
			const float along = std::fabs(over.Dot(touch.along)), across = std::fabs(over.Dot(wheel.GetContactLateral()));
			// A tire holds sideways the more the further it is turned from the way it goes; nearly
			// still, it simply stands.
			const float still = std::clamp(1.0f - along / 4.0f, 0.0f, 1.0f);
			touch.across = std::max(still, std::min(1.0f, across / (kSlipAngle * std::max(along, 1.5f))));
			m_touching.push_back(touch);
		}
		const std::size_t n = m_touching.size();
		m_mobility.assign(n * n, 0.0);
		const auto answers = [](const JPH::Body &one, JPH::Vec3Arg pushed_at, JPH::Vec3Arg pushed, JPH::Vec3Arg at, JPH::Vec3Arg along) {
			return !one.IsDynamic() ? 0.0
									: double(one.GetMotionProperties()->GetInverseMass() * pushed.Dot(along) + at.Cross(along).Dot(one.GetInverseInertia().Multiply3x3(pushed_at.Cross(pushed))));
		};
		for (std::size_t i = 0; i < n; ++i) {
			for (std::size_t k = 0; k < n; ++k) {
				const Touch &a = m_touching[i], &b = m_touching[k];
				m_mobility[k * n + i] = answers(body, a.arm, a.along, b.arm, b.along) + (a.ground == b.ground ? answers(*a.ground, a.ground_arm, a.along, b.ground_arm, b.along) : 0.0);
			}
		}
	}

	bool SolveLongitudinalAndLateralConstraints(float) override {
		JPH::Body &body = *mConstraint.GetVehicleBody();
		std::vector<Wheel> &wheels = m_drive.m_wheels;
		const std::vector<int> &own = m_drive.m_parts[std::size_t(m_part)].wheels;
		m_contacts.clear();
		for (const Touch &touch : m_touching) {
			const OwnWheel &wheel = wheel_at(touch.index);
			const JPH::Vec3 over = touch.over(body);
			// Along and across share what the tire holds.
			const float most = wheels[std::size_t(touch.wheel)].traction.grip * wheel.GetSuspensionLambda(), sideways = wheel.GetLateralLambda();
			m_contacts.push_back({ touch.wheel, over.Dot(touch.along), std::sqrt(std::max(0.05f * most * most, most * most - 0.9f * sideways * sideways)) });
		}
		m_drive.m_train.solve(m_contacts, m_mobility, own);
		bool any = false;
		for (std::size_t i = 0; i < m_touching.size(); ++i) {
			Touch &touch = m_touching[i];
			const float push = m_contacts[i].push;
			touch.pushed += push;
			if (push != 0.0f) {
				any = true;
				apply(body, touch.arm, touch.along * push);
				apply(*touch.ground, touch.ground_arm, touch.along * -push);
			}
		}
		for (const Touch &touch : m_touching) {
			OwnWheel &wheel = wheel_at(touch.index);
			const float most = wheels[std::size_t(touch.wheel)].traction.grip * wheel.GetSuspensionLambda();
			const float left = touch.across * std::sqrt(std::max(0.1f * most * most, most * most - 0.9f * touch.pushed * touch.pushed));
			any |= wheel.SolveLateralConstraintPart(mConstraint, -left, left);
		}
		return any;
	}

private:
	struct Touch {
		int index = 0, wheel = 0;
		JPH::Vec3 along, arm; // from the vehicle's centre of mass to where it touches
		JPH::Body *ground = nullptr;
		JPH::Vec3 ground_arm;
		float across = 1, pushed = 0;
		JPH::Vec3 over(const JPH::Body &body) const { return body.GetPointVelocityCOM(arm) - ground->GetPointVelocityCOM(ground_arm); }
	};
	static void apply(JPH::Body &body, JPH::Vec3Arg arm, JPH::Vec3Arg impulse) {
		if (!body.IsDynamic()) {
			return;
		}
		JPH::MotionProperties *motion = body.GetMotionProperties();
		motion->SetLinearVelocity(motion->GetLinearVelocity() + impulse * motion->GetInverseMass());
		motion->SetAngularVelocity(motion->GetAngularVelocity() + body.GetInverseInertia().Multiply3x3(arm.Cross(impulse)));
	}

	Drive &m_drive;
	int m_part;
	std::vector<Touch> m_touching;
	std::vector<double> m_mobility;
	std::vector<vehicles::Drivetrain::Contact> m_contacts;
};

// Where a wheel stands: a cylinder on level ground touches it all along, and any one point of that
// (now one edge of the tire, now the other) would rock the vehicle. So the middle of it, unless the
// ground is higher at one of its sides.
class Drive::Tester final : public JPH::VehicleCollisionTesterCastCylinder {
public:
	using VehicleCollisionTesterCastCylinder::VehicleCollisionTesterCastCylinder;
	bool Collide(JPH::PhysicsSystem &system, const JPH::VehicleConstraint &vehicle, JPH::uint index, JPH::RVec3Arg origin, JPH::Vec3Arg direction, const JPH::BodyID &own, JPH::Body *&body, JPH::SubShapeID &sub, JPH::RVec3 &at, JPH::Vec3 &normal, float &length) const override {
		if (!VehicleCollisionTesterCastCylinder::Collide(system, vehicle, index, origin, direction, own, body, sub, at, normal, length)) {
			return false;
		}
		const JPH::Vec3 axle = vehicle.GetWheelWorldTransform(index, JPH::Vec3::sAxisX(), JPH::Vec3::sAxisY()).GetAxisX().Normalized();
		const float middle = std::clamp(1.0f - std::fabs(normal.Dot(axle)) / 0.15f, 0.0f, 1.0f);
		at -= axle * (JPH::Vec3(at - origin).Dot(axle) * middle);
		return true;
	}
};

bool Drive::NotItself::ShouldCollide(const JPH::BodyID &id) const { return std::find(own.begin(), own.end(), id) == own.end(); }

Drive::Drive(JPH::PhysicsSystem &system, vehicles::DriveSpec spec, const std::vector<WheelSetup> &wheels, std::vector<JPH::BodyID> bodies, float gravity) :
		m_system(system), m_train(std::move(spec)), m_bodies(std::move(bodies)) {
	m_filter.own = m_bodies;
	JPH::Ref<Tester> tester = new Tester(Layers::MOVING, 0.1f);
	tester->SetBodyFilter(&m_filter);
	m_tester = tester;
	// The weight on each wheel: all bodies together, as they stand now.
	float mass = 0;
	JPH::RVec3 sum = JPH::RVec3::sZero();
	JPH::RVec3 origin = JPH::RVec3::sZero();
	for (const JPH::BodyID &id : m_bodies) {
		JPH::BodyLockWrite lock(m_system.GetBodyLockInterface(), id);
		if (!lock.Succeeded() || !lock.GetBody().IsDynamic()) {
			continue;
		}
		JPH::Body &body = lock.GetBody();
		if (mass == 0) {
			origin = body.GetCenterOfMassPosition();
		}
		const float own = 1.0f / body.GetMotionProperties()->GetInverseMass();
		sum += JPH::RVec3(JPH::Vec3(body.GetCenterOfMassPosition() - origin) * own);
		mass += own;
		body.GetMotionProperties()->SetLinearDamping(0.0f); // the air and the tires hold it back instead
	}
	std::vector<JPH::Vec3> places;
	JPH::Vec3 up = JPH::Vec3::sZero();
	for (const WheelSetup &setup : wheels) {
		Wheel wheel;
		wheel.setup = setup;
		m_wheels.push_back(wheel);
		const JPH::BodyLockRead lock(m_system.GetBodyLockInterface(), setup.body);
		if (lock.Succeeded()) {
			const JPH::RMat44 frame = lock.GetBody().GetWorldTransform();
			places.push_back(JPH::Vec3(frame * setup.middle - origin));
			up += frame.Multiply3x3(setup.up);
		} else {
			places.push_back(JPH::Vec3::sZero());
		}
	}
	if (m_wheels.empty() || mass <= 0) {
		return;
	}
	const std::vector<float> loads = weights(places, up.NormalizedOr(JPH::Vec3::sAxisY()), JPH::Vec3(sum) / mass, mass * gravity);
	for (std::size_t i = 0; i < m_wheels.size(); ++i) {
		m_wheels[i].share = loads[i];
		auto found = std::find_if(m_parts.begin(), m_parts.end(), [&](const Part &part) { return part.body == m_wheels[i].setup.body; });
		if (found == m_parts.end()) {
			Part part;
			part.body = m_wheels[i].setup.body;
			m_parts.push_back(part);
			found = m_parts.end() - 1;
		}
		m_wheels[i].constraint = int(found - m_parts.begin());
		m_wheels[i].index = int(found->wheels.size());
		found->wheels.push_back(int(i));
	}
	for (std::size_t p = 0; p < m_parts.size(); ++p) {
		Part &part = m_parts[p];
		JPH::VehicleConstraintSettings settings;
		settings.mUp = m_wheels[std::size_t(part.wheels[0])].setup.up;
		settings.mForward = m_wheels[std::size_t(part.wheels[0])].setup.forward;
		for (const int w : part.wheels) {
			Wheel &wheel = m_wheels[std::size_t(w)];
			const WheelSetup &setup = wheel.setup;
			const bool sprung = setup.travel > 0;
			const float omega = 6.2831853f * (sprung ? kSpringHertz * std::clamp(setup.stiffness, 0.4f, 2.5f) : kTireHertz);
			const float carried = wheel.share / gravity, stiffness = carried * omega * omega, rests = gravity / (omega * omega);
			const float height = sprung ? std::clamp(setup.height, -0.2f, 0.2f) : 0.0f;
			const float up = sprung ? vehicles::spring_rise(setup.travel, setup.radius) : kTireTravel; // from where it rests
			wheel.up = std::max(up, 0.02f - height);
			wheel.down = (sprung ? std::min(setup.travel, rests) : rests) + height;
			JPH::Ref<JPH::WheelSettings> one = new JPH::WheelSettings;
			one->mPosition = setup.middle + setup.up * wheel.up;
			one->mSuspensionDirection = -setup.up;
			one->mSteeringAxis = setup.up;
			one->mWheelUp = setup.up;
			one->mWheelForward = setup.forward;
			one->mSuspensionMinLength = 0;
			one->mSuspensionMaxLength = wheel.up + wheel.down;
			one->mSuspensionPreloadLength = rests + height - wheel.down;
			one->mSuspensionSpring = JPH::SpringSettings(JPH::ESpringMode::StiffnessAndDamping, stiffness, 2.0f * (sprung ? kSpringDamping * std::clamp(setup.damping, 0.1f, 4.0f) : kTireDamping) * carried * omega);
			one->mRadius = setup.radius;
			one->mWidth = setup.width;
			settings.mWheels.push_back(one);
			if (sprung && setup.partner > w && setup.partner < int(m_wheels.size()) && m_wheels[std::size_t(setup.partner)].constraint == int(p)) {
				JPH::VehicleAntiRollBar bar;
				bar.mLeftWheel = wheel.index;
				bar.mRightWheel = m_wheels[std::size_t(setup.partner)].index;
				bar.mStiffness = 0; // begin()
				settings.mAntiRollBars.push_back(bar);
				part.bars.push_back({ kRollCenter * std::clamp(0.5f * (setup.roll + m_wheels[std::size_t(setup.partner)].setup.roll), 0.0f, 3.0f) * stiffness, stiffness, one->mSuspensionSpring.mDamping });
			}
		}
		JPH::Ref<Controller::Settings> controller = new Controller::Settings;
		controller->drive = this;
		controller->part = int(p);
		settings.mController = controller;
		JPH::BodyLockWrite lock(m_system.GetBodyLockInterface(), part.body);
		if (!lock.Succeeded()) {
			continue;
		}
		part.constraint = new JPH::VehicleConstraint(lock.GetBody(), settings);
		part.constraint->SetVehicleCollisionTester(m_tester);
		part.constraint->SetNumStepsBetweenCollisionTestInactive(8); // parked: only whether what it stands on moves
		lock.ReleaseLock();
		m_system.AddConstraint(part.constraint);
		m_system.AddStepListener(part.constraint);
	}
}

Drive::~Drive() {
	for (Part &part : m_parts) {
		if (part.constraint) {
			m_system.RemoveStepListener(part.constraint);
			m_system.RemoveConstraint(part.constraint);
		}
	}
}

bool Drive::has(const JPH::BodyID &id) const { return std::find(m_bodies.begin(), m_bodies.end(), id) != m_bodies.end(); }

bool Drive::remove_body(const JPH::BodyID &id) {
	bool any = false;
	for (Part &part : m_parts) {
		if (part.constraint && part.body == id) {
			m_system.RemoveStepListener(part.constraint);
			m_system.RemoveConstraint(part.constraint);
			part.constraint = nullptr;
			for (const int wheel : part.wheels) {
				m_wheels[std::size_t(wheel)].on_ground = false;
			}
		}
		any |= part.constraint != nullptr;
	}
	return any;
}

void Drive::set_steering(int wheel, float angle) { m_wheels[std::size_t(wheel)].steering = std::isfinite(angle) ? std::clamp(angle, -1.4f, 1.4f) : 0.0f; }

void Drive::set_brake(int wheel, float share, bool hold) {
	Wheel &one = m_wheels[std::size_t(wheel)];
	one.brake = std::isfinite(share) ? std::clamp(share, 0.0f, 1.0f) : 0.0f;
	one.hold = hold;
}

void Drive::set_angle(int wheel, float angle) { m_wheels[std::size_t(wheel)].angle = std::isfinite(angle) ? angle : 0.0f; }

Drive::WheelState Drive::state(int wheel) const {
	const Wheel &one = m_wheels[std::size_t(wheel)];
	WheelState out;
	out.drop = one.drop;
	out.steering = one.steering;
	out.angle = one.angle;
	out.speed = float(m_train.wheel_speed(wheel));
	out.slip = one.slip;
	out.load = one.load;
	out.on_ground = one.on_ground;
	out.grip = one.traction.grip;
	out.ground = one.ground;
	return out;
}

void Drive::wake() {
	for (const Part &part : m_parts) {
		if (part.constraint) {
			m_system.GetBodyInterface().ActivateBody(part.body);
		}
	}
}

void Drive::begin(float dt) {
	for (std::size_t i = 0; i < m_wheels.size(); ++i) {
		const Wheel &wheel = m_wheels[i];
		const float holds = wheel.traction.grip * wheel.setup.radius;
		float torque = wheel.brake * kBrakes * kGrip * wheel.setup.radius * std::max(wheel.share, wheel.load);
		if (!wheel.hold && std::fabs(m_train.wheel_speed(int(i))) * double(wheel.setup.radius) > 1.0) {
			torque = std::min(torque, kNoLock * holds * wheel.load);
		}
		// An engine that still drives the wheel is held as well: brakes are stronger than engines.
		const double turns = m_train.wheel_speed(int(i)), driven = m_train.shaft_torque(int(i));
		torque += wheel.brake * float(std::fabs(turns) < 0.1 ? std::fabs(driven) : std::max(0.0, turns > 0 ? driven : -driven));
		m_train.set_brake(int(i), torque + wheel.traction.rolling * wheel.load * wheel.setup.radius);
	}
	m_train.begin(dt);
	// Jolt adds what a bar gives to the speed that the spring beside it works against, and that spring
	// turns a speed into dt (damping + dt stiffness) of push: divided by that, the bar pushes as it should.
	for (Part &part : m_parts) {
		if (!part.constraint || part.bars.empty()) {
			continue;
		}
		const float speed = m_system.GetBodyInterface().GetLinearVelocity(part.body).Length();
		const float holds = kLoose + (1.0f - kLoose) * std::clamp((speed - kWalk) / (kBends - kWalk), 0.0f, 1.0f);
		for (std::size_t i = 0; i < part.bars.size(); ++i) {
			const Part::Bar &bar = part.bars[i];
			part.constraint->GetAntiRollBars()[i].mStiffness = holds * bar.stiffness / (dt * (bar.damping + dt * bar.spring));
		}
	}
	for (const JPH::BodyID &id : m_bodies) {
		JPH::BodyLockWrite lock(m_system.GetBodyLockInterface(), id);
		if (!lock.Succeeded() || !lock.GetBody().IsActive()) {
			continue;
		}
		JPH::Body &body = lock.GetBody();
		const JPH::Vec3 velocity = body.GetLinearVelocity();
		const float speed = velocity.Length();
		if (speed > 1.0f) {
			const JPH::Vec3 half = body.GetShape()->GetLocalBounds().GetExtent(), way = (body.GetRotation().Conjugated() * (velocity / speed)).Abs();
			const float area = 4.0f * (way.GetX() * half.GetY() * half.GetZ() + way.GetY() * half.GetX() * half.GetZ() + way.GetZ() * half.GetX() * half.GetY());
			body.AddForce(-velocity * (0.5f * kAir * kDrag * area * speed));
		}
	}
}

void Drive::finish(float dt, const GroundAt &ground_at, float wet) {
	m_train.finish();
	for (std::size_t i = 0; i < m_wheels.size(); ++i) {
		Wheel &wheel = m_wheels[i];
		const float speed = float(m_train.wheel_speed(int(i)));
		wheel.angle = std::remainder(wheel.angle + speed * dt, 6.2831853f);
		const Part &part = m_parts[std::size_t(std::max(wheel.constraint, 0))];
		if (wheel.constraint < 0 || !part.constraint) {
			continue;
		}
		JPH::Wheel &one = *part.constraint->GetWheel(JPH::uint(wheel.index));
		one.SetAngularVelocity(speed);
		one.SetRotationAngle(wheel.angle);
		wheel.drop = one.GetSuspensionLength() - wheel.up;
		const JPH::Body &body = *part.constraint->GetVehicleBody();
		if (!body.IsActive()) { // at rest, with what it had on it
			wheel.slip = 0;
			continue;
		}
		wheel.on_ground = one.HasContact();
		wheel.load = wheel.on_ground ? one.GetSuspensionLambda() / dt : 0.0f;
		wheel.slip = 0;
		if (wheel.on_ground) {
			const JPH::RVec3 at = one.GetContactPosition();
			const bool tile = GroundCollision::is_tile(m_system.GetBodyInterfaceNoLock().GetUserData(one.GetContactBodyID()));
			if (tile != wheel.on_tile || (tile && JPH::Vec3(at - wheel.looked).LengthSq() > kLookAgain * kLookAgain)) {
				wheel.ground = tile && ground_at ? ground_at(at) : GroundMix{};
				wheel.on_tile = tile;
				wheel.looked = at;
			}
			wheel.traction = vehicles::traction(wheel.setup.tire, wheel.ground, wet, std::max(wheel.load, 0.5f * wheel.share), wheel.setup.radius, wheel.setup.width, wheel.setup.inflated);
			const JPH::Vec3 over = body.GetPointVelocityCOM(JPH::Vec3(one.GetContactPosition() - body.GetCenterOfMassPosition())) - one.GetContactPointVelocity();
			const float along = over.Dot(one.GetContactLongitudinal()) - speed * wheel.setup.radius, across = over.Dot(one.GetContactLateral());
			wheel.slip = std::sqrt(along * along + across * across);
		}
		if (m_train.spec().wheels[i].node >= 0) { // off the ground too
			const JPH::Vec3 rolls = body.GetRotation() * (JPH::Quat::sRotation(wheel.setup.up, wheel.steering) * wheel.setup.forward);
			const JPH::Vec3 ground = one.HasContact() ? one.GetContactPointVelocity() : JPH::Vec3::sZero();
			const float over = (body.GetPointVelocityCOM(body.GetRotation() * (wheel.setup.middle - body.GetShape()->GetCenterOfMass())) - ground).Dot(rolls);
			m_train.set_rolling(int(i), over / wheel.setup.radius);
		}
	}
}

} // namespace unp::physics
