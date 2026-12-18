#include <Jolt/Jolt.h>

#include "core/physics/character_controller.h"

#include "core/physics/physics_world.h"

#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>

#include <algorithm>

namespace unp::physics {

namespace {
constexpr float kSlipFromDegrees = 41.0f; // feet begin to slip on ground this steep
constexpr float kSlipSpeed = 2.4f;        // m/s, just before it is too steep to stand on
} // namespace

CharacterController::CharacterController(PhysicsWorld &world, JPH::RVec3Arg feet_position,
		const CharacterSettings &settings) :
		m_world(world), m_settings(settings) {
	m_standing = make_shape(settings.height);
	m_crouching = make_shape(std::min(settings.crouched_height, settings.height));

	JPH::CharacterVirtualSettings cs;
	cs.mShape = m_standing;
	cs.mMaxSlopeAngle = JPH::DegreesToRadians(settings.max_slope_degrees);
	cs.mMass = settings.mass;
	cs.mMaxStrength = settings.max_push_force;
	cs.mSupportingVolume = JPH::Plane(JPH::Vec3::sAxisY(), -settings.radius); // only the bottom sphere supports
	cs.mCharacterPadding = 0.02f;
	cs.mPenetrationRecoverySpeed = 1.0f;
	m_character = new JPH::CharacterVirtual(&cs, feet_position, JPH::Quat::sIdentity(), 0, &world.system());
}

CharacterController::~CharacterController() = default;

// A capsule this tall, shifted up so the character's position is at its feet.
JPH::RefConst<JPH::Shape> CharacterController::make_shape(float height) const {
	const float half_cylinder = std::max(0.05f, 0.5f * height - m_settings.radius);
	JPH::RotatedTranslatedShapeSettings shape(JPH::Vec3(0, half_cylinder + m_settings.radius, 0), JPH::Quat::sIdentity(),
			new JPH::CapsuleShape(half_cylinder, m_settings.radius));
	return shape.Create().Get();
}

void CharacterController::set_input(const CharacterInput &input) {
	const bool jump = m_input.jump || input.jump;
	m_input = input;
	m_input.horizontal = JPH::Vec3(input.horizontal.GetX(), 0.0f, input.horizontal.GetZ());
	m_input.jump = jump;
}

// Crouches at once; stands up only where the full height fits.
void CharacterController::crouch(bool wanted) {
	if (wanted == m_crouched) {
		return;
	}
	JPH::PhysicsSystem &system = m_world.system();
	if (m_character->SetShape(wanted ? m_crouching.GetPtr() : m_standing.GetPtr(), wanted ? 1.0e6f : 0.02f,
				system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING), system.GetDefaultLayerFilter(Layers::MOVING), {}, {},
				m_world.temp_allocator())) {
		m_crouched = wanted;
	}
}

// Standing on a ground tile, the feet must be on the ground itself. If not, the tile is wrong
// (it never should be): it is made again, and the character put back on the ground.
void CharacterController::check_ground(const Place &place) {
	GroundCollision *ground = m_world.ground();
	if (ground == nullptr || m_character->GetGroundState() != JPH::CharacterBase::EGroundState::OnGround ||
			!GroundCollision::is_tile(m_world.system().GetBodyInterface().GetUserData(m_character->GetGroundBodyID()))) {
		return;
	}
	const double above = place.altitude - double(ground->ground().height(place.x, place.z));
	if (above > 0.35) {
		++m_repairs;
		ground->rebuild(place.x, place.z, 2.0 * GroundCollision::kTileMeters);
		ground->require(place.x, place.z, PhysicsWorld::collision_reach(0.0f));
	}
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
	PhysicsWorld::Water water{ 0.0, JPH::Vec3::sZero() };
	const bool wet = m_world.water_at(place, water);
	const float feet = wet ? float(place.altitude - water.level) : 0.0f; // from the water's surface
	m_swimming = wet && feet < -0.65f * m_settings.height;
	// A river carries swimmers along, and tugs at the legs of those who wade.
	const JPH::Vec3 drift = level * water.flow * std::clamp(-feet / (0.65f * m_settings.height), 0.0f, 1.0f);
	crouch(m_input.crouch && !m_swimming);
	m_character->UpdateGroundVelocity();

	m_sliding = !m_swimming && m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnSteepGround &&
			m_character->GetLinearVelocity().Length() > 1.0f;

	const JPH::Vec3 desired = level * m_input.horizontal;
	const JPH::Vec3 current = m_character->GetLinearVelocity();
	const bool grounded = m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround &&
			!m_character->IsSlopeTooSteep(m_character->GetGroundNormal());
	// Moving away from the ground (e.g. just jumped) doesn't count as grounded.
	const bool moving_away = (current - m_character->GetGroundVelocity()).Dot(up) > 0.1f;

	JPH::Vec3 velocity;
	if (m_swimming) {
		// Floats up until the head is out; rise swims up faster, dive swims down.
		float target = std::clamp((-0.78f * m_settings.height - feet) * 2.0f, -1.0f, m_input.rise ? 3.0f : 1.2f);
		if (m_input.dive && !m_input.rise) {
			target = -1.6f;
		}
		velocity = current + (0.55f * desired + drift + up * target - current) * std::min(1.0f, 4.0f * dt);
	} else if (grounded && !moving_away) {
		velocity = m_character->GetGroundVelocity() + desired + 0.35f * drift;
		// Feet slip on steep ground, the more the closer it is to too steep to stand on.
		const JPH::Vec3 normal = m_character->GetGroundNormal();
		const float cosine = normal.Dot(up);
		const float grip = std::cos(JPH::DegreesToRadians(kSlipFromDegrees));
		const float none = std::cos(JPH::DegreesToRadians(m_settings.max_slope_degrees));
		if (cosine < grip) {
			const float share = std::min((grip - cosine) / (grip - none), 1.0f);
			velocity += (normal - up * cosine).NormalizedOr(JPH::Vec3::sZero()) * (kSlipSpeed * share);
			m_sliding = share > 0.35f;
		}
		if (m_input.jump) {
			velocity += up * m_settings.jump_speed;
		}
	} else {
		// Air: keep momentum, steer a little toward the input.
		const JPH::Vec3 vertical = up * current.Dot(up);
		const JPH::Vec3 horizontal = current - vertical;
		const float blend = std::clamp(m_settings.air_control * dt * 10.0f, 0.0f, 1.0f);
		velocity = horizontal + (desired - horizontal) * blend + vertical;
	}
	m_input.jump = false;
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
	check_ground(m_world.chart().place(to_planet(m_character->GetPosition())));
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
