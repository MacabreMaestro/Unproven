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
	const JPH::Vec3 gravity = m_world.gravity();
	if (GroundCollision *ground = m_world.ground()) {
		const JPH::RVec3 at = m_character->GetPosition();
		ground->require(double(at.GetX()), double(at.GetZ()), PhysicsWorld::collision_reach(m_character->GetLinearVelocity().Length()));
		// Never stay under the surface (a hard push can do that): rise back out of it.
		const float depth = ground->ground().height(double(at.GetX()), double(at.GetZ())) - float(at.GetY());
		if (depth > 0.3f) {
			const float up = std::min(depth, std::max(3.0f, 8.0f * depth) * dt);
			m_character->SetPosition(at + JPH::Vec3(0, up, 0));
			m_character->SetLinearVelocity(JPH::Vec3::sZero());
			return;
		}
	}
	const float feet = float(m_character->GetPosition().GetY());
	m_swimming = m_world.has_sea() && feet < -0.65f * m_settings.height;
	m_character->UpdateGroundVelocity();

	const JPH::Vec3 current = m_character->GetLinearVelocity();
	const bool grounded = m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround &&
			!m_character->IsSlopeTooSteep(m_character->GetGroundNormal());
	// Moving away from the ground (e.g. just jumped) doesn't count as grounded.
	const bool moving_away = (current - m_character->GetGroundVelocity()).GetY() > 0.1f;

	JPH::Vec3 velocity;
	if (m_swimming) {
		// Drifts up until the head is out; the rise control swims up faster.
		const float target = std::clamp((-0.78f * m_settings.height - feet) * 2.0f, -1.0f, m_rise ? 3.0f : 1.2f);
		const JPH::Vec3 wanted = 0.55f * m_desired + JPH::Vec3(0, target, 0);
		velocity = current + (wanted - current) * std::min(1.0f, 4.0f * dt);
	} else if (grounded && !moving_away) {
		velocity = m_character->GetGroundVelocity() + m_desired;
		if (m_jump_requested) {
			velocity += JPH::Vec3(0, m_settings.jump_speed, 0);
		}
	} else {
		// Air: keep momentum, steer a little toward the input.
		const JPH::Vec3 horizontal(current.GetX(), 0, current.GetZ());
		const float blend = std::clamp(m_settings.air_control * dt * 10.0f, 0.0f, 1.0f);
		velocity = horizontal + (m_desired - horizontal) * blend + JPH::Vec3(0, current.GetY(), 0);
	}
	m_jump_requested = false;
	if (!m_swimming) {
		velocity += gravity * dt;
	}
	m_character->SetLinearVelocity(velocity);

	JPH::CharacterVirtual::ExtendedUpdateSettings update_settings;
	if (m_swimming) {
		update_settings.mStickToFloorStepDown = JPH::Vec3::sZero();
	}
	update_settings.mWalkStairsStepUp = JPH::Vec3(0, m_settings.step_height, 0);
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

JPH::Vec3 CharacterController::get_velocity() const { return m_character->GetLinearVelocity(); }

bool CharacterController::is_on_ground() const {
	return m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround;
}

} // namespace unp::physics
