#include <Jolt/Jolt.h>

#include "core/physics/character_controller.h"

#include "core/physics/physics_world.h"

#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>

#include <algorithm>

namespace unp::physics {

CharacterController::CharacterController(PhysicsWorld &world, JPH::RVec3Arg feet_position,
		const CharacterSettings &settings) :
		m_world(world), m_settings(settings) {
	const float half_cylinder = std::max(0.05f, 0.5f * settings.height - settings.radius);
	// Capsule shifted up so the character's position is at its feet.
	JPH::RotatedTranslatedShapeSettings shape_settings(JPH::Vec3(0, half_cylinder + settings.radius, 0),
			JPH::Quat::sIdentity(), new JPH::CapsuleShape(half_cylinder, settings.radius));

	JPH::CharacterVirtualSettings cs;
	cs.mShape = shape_settings.Create().Get();
	cs.mMaxSlopeAngle = JPH::DegreesToRadians(settings.max_slope_degrees);
	cs.mMass = settings.mass;
	cs.mMaxStrength = settings.max_push_force;
	cs.mSupportingVolume = JPH::Plane(JPH::Vec3::sAxisY(), -settings.radius); // only the bottom sphere supports
	cs.mCharacterPadding = 0.02f;
	cs.mPenetrationRecoverySpeed = 1.0f;
	m_character = new JPH::CharacterVirtual(&cs, feet_position, JPH::Quat::sIdentity(), 0, &world.system());
}

CharacterController::~CharacterController() = default;

void CharacterController::set_input(JPH::Vec3Arg horizontal_velocity, bool jump, bool rise) {
	m_rise = rise;
	m_desired = JPH::Vec3(horizontal_velocity.GetX(), 0.0f, horizontal_velocity.GetZ());
	m_jump_requested = m_jump_requested || jump;
}

void CharacterController::update(float dt) {
	if (dt <= 0.0f) {
		return;
	}
	// Up is away from the planet's centre.
	const JPH::RVec3 at = m_character->GetPosition();
	const JPH::Vec3 gravity = gravity_at(at);
	const JPH::Vec3 up = up_at(at);
	const JPH::Quat level = upright_at(at);
	m_character->SetUp(up);
	m_character->SetRotation(level);
	const Place place = m_world.chart().place(to_planet(at));
	if (GroundCollision *ground = m_world.ground()) {
		ground->require(place.x, place.z, PhysicsWorld::collision_reach(m_character->GetLinearVelocity().Length()));
		// Never stay under the surface (a hard push can do that): rise back out of it.
		const float depth = float(double(ground->ground().height(place.x, place.z)) - place.altitude);
		if (depth > 0.3f) {
			m_character->SetPosition(at + up * std::min(depth, std::max(3.0f, 8.0f * depth) * dt));
			m_character->SetLinearVelocity(JPH::Vec3::sZero());
			return;
		}
	}
	const float feet = float(place.altitude - (m_world.has_sea() && place.altitude < 0.5 ? m_world.sea_level(place) : 0.0)); // from the water
	m_swimming = m_world.has_sea() && feet < -0.65f * m_settings.height;
	m_character->UpdateGroundVelocity();

	const JPH::Vec3 desired = level * m_desired;
	const JPH::Vec3 current = m_character->GetLinearVelocity();
	const bool grounded = m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround &&
			!m_character->IsSlopeTooSteep(m_character->GetGroundNormal());
	// Moving away from the ground (e.g. just jumped) doesn't count as grounded.
	const bool moving_away = (current - m_character->GetGroundVelocity()).Dot(up) > 0.1f;

	JPH::Vec3 velocity;
	if (m_swimming) {
		// Drifts up until the head is out; the rise control swims up faster.
		const float target = std::clamp((-0.78f * m_settings.height - feet) * 2.0f, -1.0f, m_rise ? 3.0f : 1.2f);
		velocity = current + (0.55f * desired + up * target - current) * std::min(1.0f, 4.0f * dt);
	} else if (grounded && !moving_away) {
		velocity = m_character->GetGroundVelocity() + desired;
		if (m_jump_requested) {
			velocity += up * m_settings.jump_speed;
		}
	} else {
		// Air: keep momentum, steer a little toward the input.
		const JPH::Vec3 vertical = up * current.Dot(up);
		const JPH::Vec3 horizontal = current - vertical;
		const float blend = std::clamp(m_settings.air_control * dt * 10.0f, 0.0f, 1.0f);
		velocity = horizontal + (desired - horizontal) * blend + vertical;
	}
	m_jump_requested = false;
	if (grounded && !moving_away && !m_swimming) {
		const JPH::Vec3 normal = m_character->GetGroundNormal();
		velocity += normal * gravity.Dot(normal) * dt; // pressed on, not creeping downhill
	} else if (!m_swimming) {
		velocity += gravity * dt;
	}
	m_character->SetLinearVelocity(velocity);

	JPH::CharacterVirtual::ExtendedUpdateSettings update_settings;
	update_settings.mStickToFloorStepDown = m_swimming ? JPH::Vec3::sZero() : up * -0.5f;
	update_settings.mWalkStairsStepUp = up * m_settings.step_height;
	JPH::PhysicsSystem &system = m_world.system();
	m_character->ExtendedUpdate(dt, gravity, update_settings,
			system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
			system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
}

JPH::RVec3 CharacterController::get_feet_position() const { return m_character->GetPosition(); }

void CharacterController::set_feet_position(JPH::RVec3Arg position) {
	m_character->SetPosition(position);
	m_character->SetLinearVelocity(JPH::Vec3::sZero());
}

void CharacterController::change_chart(const Chart &from, const Chart &to) {
	const Move move = move_between(from, to, m_character->GetPosition());
	const JPH::Vec3 velocity = m_character->GetLinearVelocity();
	m_character->SetPosition(move.position);
	m_character->SetLinearVelocity(move.turn * velocity);
}

JPH::Vec3 CharacterController::get_velocity() const { return m_character->GetLinearVelocity(); }

bool CharacterController::is_on_ground() const {
	return m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround;
}

} // namespace unp::physics
