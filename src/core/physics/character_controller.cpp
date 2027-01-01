#include <Jolt/Jolt.h>

#include "core/physics/character_controller.h"

#include "core/physics/physics_world.h"

#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>

#include <algorithm>
#include <cmath>

namespace unp::physics {

namespace {
constexpr float kCarryReach = 0.5f;       // metres from a vehicle's collision shape: its field (carry())
constexpr float kCarryRate = 3.0f;        // per second: how fast speed across up comes to the vehicle's in it
constexpr float kSlipFromDegrees = 41.0f; // feet begin to slip on ground this steep
constexpr float kSlipSpeed = 2.4f;        // m/s, just before it is too steep to stand on
constexpr float kSlideFrom = 0.35f;       // of the way from slipping to too steep: shown sliding, and no way up
constexpr float kSlideSpeed = 4.0f;       // m/s at most, sliding down ground too steep to stand on
constexpr float kClimbOverMass = 800.0f;   // kg: lighter things in the way are pushed, not stepped up onto
constexpr float kUphill = 0.5f;           // share of the speed lost walking up a 45 degree slope (less on gentler ones)
constexpr float kDownhill = 0.25f;        // and walking down one (keeping their footing)
constexpr double kAirHeight = 8000.0;     // metres over which the air gets 2.7 times thinner
constexpr float kSwimPivot = 1.15f;       // m above the feet: a swimmer's body turns about here (CharacterRig.SWIM_PIVOT)
constexpr float kChest = 1.25f;            // m up the body from the feet: the middle of a swimmer's capsule
constexpr float kSwimFrom = 0.65f;         // of their height under water: they swim, and until it is
constexpr float kSwimUntil = 0.58f;        // less than this (so at the edge it doesn't change with every wave)
constexpr float kRoomUpright = 1.6f;       // m between floor and ceiling: less, a swimmer stays lying
constexpr float kSwimFast = 3.0f;          // m/s, swimming up (Jump) or down (Crouch)
constexpr float kLetsThrough = 0.15f;      // of the way lost to bumps in the ground isn't being held back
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

// A capsule this tall, shifted up so the character's position is at its feet; turned about
// `pivot` metres above the feet (kSwimPivot unless given: a swimmer lying in the water) so that it
// points `up`. `centre`: its middle, up the body from the feet, if not half its height.
JPH::RefConst<JPH::Shape> CharacterController::make_shape(float height, JPH::Vec3Arg up, float pivot_at, float centre_at) const {
	const float half_cylinder = std::max(0.05f, 0.5f * height - m_settings.radius);
	const JPH::Quat turn = JPH::Quat::sFromTo(JPH::Vec3::sAxisY(), up);
	const JPH::Vec3 pivot(0.0f, pivot_at < 0.0f ? kSwimPivot : pivot_at, 0.0f);
	const JPH::Vec3 centre = pivot + turn * (JPH::Vec3(0.0f, centre_at < 0.0f ? half_cylinder + m_settings.radius : centre_at, 0.0f) - pivot);
	JPH::RotatedTranslatedShapeSettings shape(centre, turn, new JPH::CapsuleShape(half_cylinder, m_settings.radius));
	return shape.Create().Get();
}

// Swimming, the capsule is a short one round the head and chest that lies along the body
// (set_body_up): a swimmer goes as close to the bottom as the body looks, and through a hole a
// crouched person fits through (the legs feel for the bottom: update()); out of the water it stands again. Turned anew only when the body
// has turned a little (2 degrees), and always: whatever it then overlaps pushes it out.
void CharacterController::lie() {
	const JPH::Vec3 up = m_swimming ? m_body_up : JPH::Vec3::sAxisY();
	if (m_floating == m_swimming && up.Dot(m_shape_up) > 0.9994f) {
		return;
	}
	m_floating = m_swimming;
	const bool upright = !m_swimming;
	JPH::RefConst<JPH::Shape> shape = upright ? (m_crouched ? m_crouching : m_standing) : make_shape(m_settings.swimming_height, up, kSwimPivot, kChest);
	JPH::PhysicsSystem &system = m_world.system();
	m_character->SetShape(shape.GetPtr(), 1.0e6f, system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
			system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
	m_shape_up = upright ? JPH::Vec3::sAxisY() : up;
	const float half_cylinder = std::max(0.05f, 0.5f * m_settings.swimming_height - m_settings.radius);
	const float centre = kSwimPivot + (kChest - kSwimPivot) * m_shape_up.GetY();
	m_lowest = upright ? 0.0f : std::max(0.0f, centre - half_cylinder * std::abs(m_shape_up.GetY()) - m_settings.radius);
}

JPH::RVec3 CharacterController::chest(JPH::QuatArg level) const {
	return m_character->GetPosition() + level * (JPH::Vec3(0.0f, kSwimPivot, 0.0f) + m_shape_up * (kChest - kSwimPivot));
}

float CharacterController::feel(JPH::RVec3Arg from, JPH::Vec3Arg way) const {
	const JPH::RRayCast ray(from, way);
	JPH::RayCastResult hit;
	const JPH::PhysicsSystem &system = m_world.system();
	const bool found = system.GetNarrowPhaseQuery().CastRay(ray, hit, system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING), system.GetDefaultLayerFilter(Layers::MOVING));
	return found ? hit.mFraction : 1.0f;
}

void CharacterController::set_input(const CharacterInput &input) {
	const bool jump = m_input.jump || input.jump;
	m_input = input;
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
		m_shape_up = JPH::Vec3::sAxisY();
		m_lowest = 0.0f;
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
		m_world.require_ground(m_character->GetPosition(), JPH::Vec3::sZero(), double(m_settings.radius));
	}
}

// Through the air: `velocity` after the air's drag and their own steering toward `wanted`.
JPH::Vec3 CharacterController::fly(JPH::Vec3Arg velocity, JPH::Vec3Arg wanted, JPH::Vec3Arg up, float gravity, double altitude, float dt) const {
	const float air = float(std::exp(-std::max(altitude, 0.0) / kAirHeight));
	const float speed = velocity.Length();
	const float share = air * speed * speed / (m_settings.terminal_speed * m_settings.terminal_speed); // of their weight
	JPH::Vec3 out = velocity / (1.0f + gravity * share / std::max(speed, 0.01f) * dt); // never turns it round
	const float pace = wanted.Length();
	if (pace > 0.01f) {
		const float grip = std::min(share, 1.0f);
		const float most = (m_settings.least_steering * air + (m_settings.most_steering - m_settings.least_steering) * grip) * dt;
		const JPH::Vec3 way = wanted / pace;
		const JPH::Vec3 level = out - up * out.Dot(up);
		const float along = level.Dot(way);
		const float target = pace + std::max(m_settings.glide_speed - pace, 0.0f) * grip;
		out += way * std::clamp(target - along, 0.0f, most);
		const JPH::Vec3 aside = level - way * along;
		const float sideways = aside.Length();
		if (sideways > 0.01f) {
			out -= aside / sideways * std::min(sideways, most * grip);
		}
	}
	return out;
}

void CharacterController::update(float dt) {
	if (dt <= 0.0f) {
		return;
	}
	if (m_held) {
		m_world.require_ground(m_character->GetPosition(), m_character->GetLinearVelocity(), double(m_settings.radius));
		place_held();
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
	double floor = -1.0e9; // the ground under them
	if (GroundCollision *ground = m_world.ground()) {
		m_world.require_ground(at, m_character->GetLinearVelocity(), double(m_settings.radius));
		// Never stay under the surface (a hard push can do that): rise back out of it, all the way,
		// or a capsule narrower than 0.3 m would be left inside it.
		floor = double(ground->ground().height(place.x, place.z));
		// (Lying in the water, the feet may be under the ground: the capsule's lowest point counts.)
		const float depth = float(floor - place.altitude) - m_lowest;
		if (depth > 0.3f || (m_rising && depth > 0.01f)) {
			m_rising = true;
			m_character->SetPosition(at + up * std::min(depth, std::max(3.0f, 8.0f * depth) * dt));
			m_character->SetLinearVelocity(JPH::Vec3::sZero());
			return;
		}
		m_rising = false;
	}
	PhysicsWorld::Water water{ 0.0, JPH::Vec3::sZero() };
	const bool wet = m_world.wet_at(at, place, water);
	// From the water's surface; lying in shallow water, no lower than the ground (so they stand up).
	const float feet = wet ? float(std::max(place.altitude, floor) - water.level) : 0.0f;
	m_swimming = wet && feet < -(m_swimming ? kSwimUntil : kSwimFrom) * m_settings.height;
	// A river carries swimmers along, and tugs at the legs of those who wade.
	const JPH::Vec3 drift = level * water.flow * std::clamp(-feet / (0.65f * m_settings.height), 0.0f, 1.0f);
	crouch(m_input.crouch && !m_swimming);
	lie();
	m_character->UpdateGroundVelocity();

	m_sliding = !m_swimming && m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnSteepGround &&
			m_character->GetLinearVelocity().Length() > 1.0f;

	// Along the ground; only swimming may it go up or down too.
	const JPH::Vec3 desired = level * (m_swimming ? m_input.horizontal : JPH::Vec3(m_input.horizontal.GetX(), 0.0f, m_input.horizontal.GetZ()));
	const JPH::Vec3 current = m_character->GetLinearVelocity();
	const bool grounded = m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround &&
			!m_character->IsSlopeTooSteep(m_character->GetGroundNormal());
	const bool steep = !m_swimming && (m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnSteepGround ||
			(m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround && !grounded));
	// Moving away from the ground (e.g. just jumped) doesn't count as grounded.
	const bool moving_away = (current - m_character->GetGroundVelocity()).Dot(up) > 0.1f;

	JPH::Vec3 velocity;
	JPH::Vec3 legs = JPH::Vec3::sZero(); // where they would take them along the ground
	m_leap_for = std::max(m_leap_for - dt, 0.0f);
	if (m_swimming) {
		m_leap_for = 0.0f;
		// Floats up until the head is out; rise swims up faster, dive swims down. Swimming the way
		// they look goes up or down with it (game code gives the way a slope up or down): down as
		// deep as they like, up at least as fast as they float, but never out past the surface.
		const float surface = (-0.78f * m_settings.height - feet) * 2.0f;
		float target = std::clamp(surface, -1.0f, m_input.rise ? kSwimFast : 1.2f);
		const float swum = 0.55f * desired.Dot(up);
		if (m_input.dive && !m_input.rise) {
			target = -kSwimFast;
		} else if (swum < -0.05f && !m_input.rise) {
			target = swum;
		} else if (swum > 0.05f) {
			target = std::min(std::max(swum, target), std::max(surface, target));
		}
		// Upright, the legs stand on what is under them, if there is room.
		const JPH::RVec3 middle = chest(level);
		const JPH::Vec3 body = level * m_shape_up;
		const float under = kChest * (1.0f - feel(middle, body * -kChest));
		if (under > 0.0f) {
			target = std::max(target, std::min(6.0f * under, 1.5f) * std::max(m_shape_up.GetY(), 0.0f));
		}
		constexpr float kFar = 2.0f;
		const float room = kFar * (feel(middle, up * kFar) + feel(middle, up * -kFar));
		m_cramped = room < kRoomUpright + (m_cramped ? 0.15f : 0.0f);
		const JPH::Vec3 along = desired - up * desired.Dot(up);
		velocity = current + (0.55f * along + drift + up * target - current) * std::min(1.0f, 4.0f * dt);
	} else if (grounded && !moving_away) {
		const JPH::Vec3 normal = m_character->GetGroundNormal();
		const float cosine = normal.Dot(up);
		// Slopes are slower going, the steeper the way they walk rises or falls; up more than down.
		JPH::Vec3 walk = desired;
		const float wanted = desired.Length();
		if (wanted > 1.0e-3f) {
			const float rise = -normal.Dot(desired / wanted) / std::max(cosine, 0.2f); // metres up per metre along
			walk *= 1.0f - kUphill * std::clamp(rise, 0.0f, 1.0f) - kDownhill * std::clamp(-rise, 0.0f, 1.0f);
		}
		// Feet slip on steep ground, the more the closer it is to too steep to stand on; slipping, they
		// can't walk up it (across and down, they still can), and once they are sliding not at all.
		const float grip = std::cos(JPH::DegreesToRadians(kSlipFromDegrees));
		const float none = std::cos(JPH::DegreesToRadians(m_settings.max_slope_degrees));
		const JPH::Vec3 downhill = (normal - up * cosine).NormalizedOr(JPH::Vec3::sZero());
		// Stairs are steps, however steep their ramp: no slipping on them.
		const bool stairs = m_character->GetGroundMaterial() == stairs_material();
		float share = 0.0f;
		if (cosine < grip && !stairs) {
			share = std::min((grip - cosine) / (grip - none), 1.0f);
			const float climbing = -walk.Dot(downhill);
			if (climbing > 0.0f) {
				walk += downhill * climbing * std::min(share / kSlideFrom, 1.0f);
			}
		}
		velocity = m_character->GetGroundVelocity() + walk + 0.35f * drift + downhill * (kSlipSpeed * share);
		legs = walk - normal * walk.Dot(normal);
		legs -= up * legs.Dot(up);
		m_leap_for = 0.0f;
		if (cosine < grip) {
			m_sliding = share > kSlideFrom;
		}
		if (m_input.jump && (!m_jump_held || m_landed_for >= m_settings.jump_pause)) {
			float speed = m_settings.jump_speed;
			if (m_leap_height > 0.0f) {
				speed = std::max(speed, std::sqrt(2.0f * gravity.Length() * m_leap_height));
				m_leap = m_character->GetGroundVelocity() + level * m_leap_along;
				m_leap_for = 2.0f * speed / gravity.Length();
			}
			velocity += up * speed;
			legs = JPH::Vec3::sZero();
		}
	} else if (steep && !moving_away) {
		// Too steep to stand on: they slide down it, held to it, at most as fast as kSlideSpeed.
		const JPH::Vec3 normal = m_character->GetGroundNormal();
		velocity = current + gravity * dt;
		velocity -= normal * std::min(velocity.Dot(normal), 0.0f); // nothing into the slope
		const float speed = velocity.Length();
		if (speed > kSlideSpeed) {
			velocity *= kSlideSpeed / speed;
		}
		// A little steering, never up it; pressed on, to stay on it.
		JPH::Vec3 steer = 0.3f * desired * dt;
		const JPH::Vec3 down_it = (normal - up * normal.Dot(up)).NormalizedOr(JPH::Vec3::sZero());
		steer += down_it * std::max(-steer.Dot(down_it), 0.0f);
		velocity += steer - normal * 0.5f;
		m_sliding = true;
	} else {
		velocity = fly(current, desired, up, gravity.Length(), place.altitude, dt);
		const float pace = m_leap.Length();
		if (m_leap_for > 0.0f && pace > 0.01f) { // up against what it jumps over: on, as soon as it is over it
			velocity += m_leap / pace * std::max(pace - velocity.Dot(m_leap) / pace, 0.0f);
		}
	}
	m_landed_for = grounded && !moving_away ? m_landed_for + dt : 0.0f;
	const bool slid = steep && !moving_away && !m_swimming;
	m_jump_held = m_input.jump;
	m_input.jump = false;
	m_leap_height = 0.0f;
	m_cramped = m_cramped && m_swimming;
	if (grounded && !moving_away && !m_swimming) {
		const JPH::Vec3 normal = m_character->GetGroundNormal();
		velocity += normal * gravity.Dot(normal) * dt; // pressed on, not creeping downhill
	} else if (!m_swimming && !slid) {
		velocity += gravity * dt;
	}
	if (!m_swimming && !(grounded && !moving_away)) {
		carry(velocity, up, dt);
	}
	m_character->SetLinearVelocity(velocity);

	JPH::CharacterVirtual::ExtendedUpdateSettings update_settings;
	update_settings.mStickToFloorStepDown = m_swimming ? JPH::Vec3::sZero() : up * -0.5f;
	const float step = m_input.sprint ? m_settings.sprint_step_height : m_settings.step_height;
	update_settings.mWalkStairsStepUp = up * step;
	JPH::PhysicsSystem &system = m_world.system();
	m_character->ExtendedUpdate(dt, gravity, update_settings,
			system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
			system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
	// Walking into a step Jolt didn't climb (two blocks high, its edge under the capsule's round
	// bottom: steep ground, not a wall): up it, if there is room and a floor to stand on.
	const JPH::Vec3 asked = desired - up * desired.Dot(up);
	const JPH::Vec3 went = JPH::Vec3(m_character->GetPosition() - at) - up * JPH::Vec3(m_character->GetPosition() - at).Dot(up);
	bool pushing = false; // something light ahead goes along instead (a crate, a free door)
	if (asked.Length() > 0.3f) {
		for (const JPH::CharacterContact &contact : m_character->GetActiveContacts()) {
			if (contact.mMotionTypeB == JPH::EMotionType::Dynamic && contact.mContactNormal.Dot(asked) < 0.0f) {
				const JPH::BodyLockRead lock(system.GetBodyLockInterface(), contact.mBodyB);
				pushing |= lock.Succeeded() && lock.GetBody().GetMotionProperties()->GetInverseMass() > 1.0f / (kClimbOverMass);
			}
		}
	}
	if (!m_swimming && !m_input.jump && !pushing && asked.Length() > 0.3f && went.Length() < 0.3f * asked.Length() * dt &&
			m_character->GetGroundState() != JPH::CharacterBase::EGroundState::InAir) {
		const JPH::Vec3 ahead = asked.Normalized();
		m_character->WalkStairs(dt, up * step, ahead * m_settings.radius, ahead * (2.0f * m_settings.radius),
				up * -step, system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
				system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
	}
	const float pace = legs.Length();
	float lost = 0.0f; // of the way the legs would have taken them
	if (pace > 0.3f) {
		const JPH::Vec3 by = JPH::Vec3(m_character->GetPosition() - at) / dt - m_character->GetGroundVelocity();
		lost = std::clamp((1.0f - by.Dot(legs) / (pace * pace) - kLetsThrough) / (1.0f - kLetsThrough), 0.0f, 1.0f);
	}
	m_held_back += (lost - m_held_back) * std::min(1.0f, 10.0f * dt);
	// Held back (wedged in a fold of the ground, against a wall): they go on as fast as they really
	// moved, so no speed builds up that would throw them later.
	const JPH::Vec3 moved = JPH::Vec3(m_character->GetPosition() - at) / dt;
	if (!m_swimming && moved.Length() < velocity.Length() - 2.0f) { // only ever slower: being pushed out of something isn't speed
		m_character->SetLinearVelocity(moved);
	}
	check_ground(m_world.chart().place(to_planet(m_character->GetPosition())));
}

// Close to a vehicle (kCarryReach of its collision shape) and not standing on anything, as when
// wedged between its parts or jumping inside it: how fast they go along, across `up`, comes slowly
// (kCarryRate) to how fast the vehicle goes there. So a moving vehicle doesn't keep running into
// them, pushing them out and being pushed back, and they stay with it in the air inside it. Up and
// down is left alone (gravity, jumps, waves), and so is anything lighter than they are.
void CharacterController::carry(JPH::Vec3 &velocity, JPH::Vec3Arg up, float dt) {
	JPH::PhysicsSystem &system = m_world.system();
	JPH::CollideShapeSettings settings;
	settings.mMaxSeparationDistance = kCarryReach;
	JPH::AllHitCollisionCollector<JPH::CollideShapeCollector> hits;
	const JPH::RMat44 at = m_character->GetCenterOfMassTransform();
	// Only what moves (not the ground or anything fixed), and not secondary bodies, which touch nothing.
	const JPH::SpecifiedBroadPhaseLayerFilter moving(BroadPhaseLayers::MOVING);
	const JPH::SpecifiedObjectLayerFilter solid(Layers::MOVING);
	system.GetNarrowPhaseQuery().CollideShape(m_character->GetShape(), JPH::Vec3::sOne(), at, settings, at.GetTranslation(), hits, moving, solid);
	JPH::BodyID nearest;
	float closest = -1.0e9f; // the deepest: a separation is negative
	for (const JPH::CollideShapeResult &hit : hits.mHits) {
		if (hit.mPenetrationDepth <= closest) {
			continue;
		}
		JPH::BodyLockRead lock(system.GetBodyLockInterfaceNoLock(), hit.mBodyID2);
		if (!lock.Succeeded() || !lock.GetBody().IsDynamic() || lock.GetBody().GetMotionProperties()->GetInverseMass() * m_settings.mass > 1.0f) {
			continue;
		}
		closest = hit.mPenetrationDepth;
		nearest = hit.mBodyID2;
	}
	if (nearest.IsInvalid()) {
		return;
	}
	const JPH::Vec3 there = system.GetBodyInterfaceNoLock().GetPointVelocity(nearest, m_character->GetPosition());
	const JPH::Vec3 apart = velocity - there;
	velocity -= (apart - up * apart.Dot(up)) * std::min(1.0f, kCarryRate * dt);
}

JPH::RVec3 CharacterController::get_feet_position() const { return m_character->GetPosition(); }

void CharacterController::set_feet_position(JPH::RVec3Arg position) {
	let_go();
	m_character->SetPosition(position);
	m_character->SetLinearVelocity(JPH::Vec3::sZero());
}

void CharacterController::change_chart(const Chart &from, const Chart &to) {
	if (m_held && m_held_body.IsInvalid()) { // held in the physics' own frame: the same place in the new one
		const Move held = move_between(from, to, m_held_feet);
		m_held_feet = held.position;
		m_held_up = held.turn * m_held_up;
	}
	const Move move = move_between(from, to, m_character->GetPosition());
	const JPH::Vec3 velocity = m_character->GetLinearVelocity();
	m_character->SetPosition(move.position);
	m_character->SetLinearVelocity(move.turn * velocity);
}

JPH::Vec3 CharacterController::get_velocity() const { return m_character->GetLinearVelocity(); }

WaterMover CharacterController::water_mover() const {
	WaterMover out;
	out.middle = m_character->GetCenterOfMassPosition();
	const JPH::Vec3 up = up_at(out.middle);
	const JPH::Vec3 body = m_swimming ? m_body_up : up;
	JPH::Vec3 side = body.GetNormalizedPerpendicular();
	const float width = m_settings.radius;
	out.set_box({ body, side, body.Cross(side) }, { m_swimming ? m_settings.height * 0.5f : height() * 0.5f, width, width }, up);
	out.velocity = get_velocity();
	return out;
}

float CharacterController::get_ground_turn() const {
	const JPH::BodyID ground = m_character->GetGroundBodyID();
	return is_on_ground() && m_world.is_dynamic(ground) ? m_world.system().GetBodyInterface().GetAngularVelocity(ground).Dot(up_at(m_character->GetPosition())) : 0.0f;
}

JPH::Vec3 CharacterController::get_ground_velocity() const {
	return is_on_ground() && !m_swimming ? m_character->GetGroundVelocity() : JPH::Vec3::sZero();
}

bool CharacterController::is_on_ground() const {
	return !m_held && m_character->GetGroundState() == JPH::CharacterBase::EGroundState::OnGround;
}

JPH::BodyID CharacterController::get_carrier() const {
	if (m_held) {
		return m_held_body;
	}
	const JPH::BodyID ground = m_character->GetGroundBodyID();
	return is_on_ground() && m_world.is_dynamic(ground) ? ground : JPH::BodyID();
}

void CharacterController::hold(const JPH::BodyID &body, JPH::RVec3Arg feet, JPH::Vec3Arg up, bool crouched) {
	m_held = true;
	m_held_body = body;
	m_held_feet = feet;
	m_held_up = up.NormalizedOr(JPH::Vec3::sAxisY());
	m_held_low = crouched;
	m_swimming = false;
	m_sliding = false;
	place_held();
}

void CharacterController::after_step() {
	if (m_held) {
		place_held();
	}
}

// Where hold() says, in the frame of what holds them as it is now; the capsule along its way up
// (in the character's own frame, which is level where it is), turned about the feet.
void CharacterController::place_held() {
	JPH::PhysicsSystem &system = m_world.system();
	JPH::RVec3 feet = m_held_feet;
	JPH::Vec3 up = m_held_up;
	JPH::Vec3 velocity = JPH::Vec3::sZero();
	if (!m_held_body.IsInvalid()) {
		const JPH::BodyLockRead lock(system.GetBodyLockInterface(), m_held_body);
		if (!lock.Succeeded()) { // it is gone
			let_go();
			return;
		}
		const JPH::RMat44 frame = lock.GetBody().GetWorldTransform();
		feet = frame * JPH::Vec3(m_held_feet);
		up = frame.Multiply3x3(m_held_up).NormalizedOr(up_at(feet));
		velocity = lock.GetBody().GetPointVelocity(feet);
	}
	const JPH::Quat level = upright_at(feet);
	m_character->SetUp(up_at(feet));
	m_character->SetRotation(level);
	const JPH::Vec3 local = (level.Conjugated() * up).NormalizedOr(JPH::Vec3::sAxisY());
	if (local.Dot(m_shape_up) < 0.9994f || m_held_low != m_crouched) {
		const float tall = m_held_low ? std::min(m_settings.crouched_height, m_settings.height) : m_settings.height;
		m_character->SetShape(make_shape(tall, local, 0.0f).GetPtr(), 1.0e6f, system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
				system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
		m_shape_up = local;
		m_crouched = m_held_low;
		m_lowest = 0.0f;
	}
	m_character->SetPosition(feet);
	m_character->SetLinearVelocity(velocity);
}

void CharacterController::let_go(JPH::Vec3Arg push) {
	if (!m_held) {
		return;
	}
	m_character->SetLinearVelocity(m_character->GetLinearVelocity() + push);
	m_held = false;
	m_held_body = JPH::BodyID();
	JPH::PhysicsSystem &system = m_world.system();
	const JPH::RVec3 at = m_character->GetPosition();
	m_character->SetUp(up_at(at));
	m_character->SetRotation(upright_at(at));
	// Upright: standing where there is room for it, else crouched (it stands up once it can).
	const bool stands = m_character->SetShape(m_standing.GetPtr(), 0.02f, system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
			system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
	if (!stands) {
		m_character->SetShape(m_crouching.GetPtr(), 1.0e6f, system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING),
				system.GetDefaultLayerFilter(Layers::MOVING), {}, {}, m_world.temp_allocator());
	}
	m_crouched = !stands;
	m_input.crouch = m_crouched;
	m_shape_up = JPH::Vec3::sAxisY();
	m_lowest = 0.0f;
	m_landed_for = 0.0f;
}

bool CharacterController::fits(JPH::RVec3Arg feet, JPH::Vec3Arg up, bool crouched, float give) const {
	const JPH::Quat level = upright_at(feet);
	const JPH::Vec3 local = (level.Conjugated() * up).NormalizedOr(JPH::Vec3::sAxisY());
	const float tall = crouched ? std::min(m_settings.crouched_height, m_settings.height) : m_settings.height;
	const JPH::RefConst<JPH::Shape> shape = local.GetY() > 0.9999f ? (crouched ? m_crouching : m_standing) : make_shape(tall, local, 0.0f);
	const JPH::RMat44 at = JPH::RMat44::sRotationTranslation(level, feet).PreTranslated(shape->GetCenterOfMass());
	JPH::CollideShapeSettings settings;
	settings.mBackFaceMode = JPH::EBackFaceMode::CollideWithBackFaces;
	JPH::AllHitCollisionCollector<JPH::CollideShapeCollector> hits;
	const JPH::PhysicsSystem &system = m_world.system();
	system.GetNarrowPhaseQuery().CollideShape(shape, JPH::Vec3::sOne(), at, settings, at.GetTranslation(), hits,
			system.GetDefaultBroadPhaseLayerFilter(Layers::MOVING), system.GetDefaultLayerFilter(Layers::MOVING));
	for (const JPH::CollideShapeResult &hit : hits.mHits) {
		if (hit.mPenetrationDepth > give) {
			return false;
		}
	}
	return true;
}

} // namespace unp::physics
