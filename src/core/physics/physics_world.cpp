#include <Jolt/Jolt.h>

#include "core/physics/physics_world.h"

#include "core/common/waves.h"
#include "core/worldgen/net.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <thread>

namespace unp::physics {

PhysicsWorld::PhysicsWorld(const WorldSettings &settings) :
		m_settings(settings) {
	m_temp = std::make_unique<JPH::TempAllocatorImpl>(settings.temp_allocator_bytes);
	const int threads = std::max(1, int(std::thread::hardware_concurrency()) - 1);
	m_jobs = std::make_unique<JPH::JobSystemThreadPool>(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, threads);
	m_system = std::make_unique<JPH::PhysicsSystem>();
	m_system->Init(settings.max_bodies, settings.body_mutexes, settings.max_body_pairs,
			settings.max_contact_constraints, m_bp_layers, m_obj_vs_bp, m_obj_pair);
}

PhysicsWorld::~PhysicsWorld() {
	m_ground.reset();
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		if (bi.IsAdded(id)) {
			bi.RemoveBody(id);
		}
		bi.DestroyBody(id);
	}
}

JPH::BodyID PhysicsWorld::create_static_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents) {
	JPH::BodyCreationSettings bcs(new JPH::BoxShape(half_extents), position, JPH::Quat::sIdentity(),
			JPH::EMotionType::Static, Layers::NON_MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::DontActivate);
}

JPH::BodyID PhysicsWorld::create_static_hull(JPH::RVec3Arg position, const std::vector<JPH::Vec3> &points) {
	const JPH::ConvexHullShapeSettings hull(points.data(), int(points.size()));
	const JPH::ShapeSettings::ShapeResult shape = hull.Create();
	if (shape.HasError()) {
		return JPH::BodyID();
	}
	const JPH::BodyCreationSettings bcs(shape.Get(), position, JPH::Quat::sIdentity(), JPH::EMotionType::Static,
			Layers::NON_MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::DontActivate);
}

JPH::BodyID PhysicsWorld::create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
		JPH::QuatArg rotation) {
	JPH::BodyCreationSettings bcs(new JPH::BoxShape(half_extents), position, rotation,
			JPH::EMotionType::Dynamic, Layers::MOVING);
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
}

JPH::BodyID PhysicsWorld::create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
		JPH::QuatArg rotation, const BodyMaterial &material) {
	auto *shape = new JPH::BoxShape(half_extents);
	shape->SetDensity(std::max(1.0f, material.density));
	JPH::BodyCreationSettings bcs(shape, position, rotation, JPH::EMotionType::Dynamic, Layers::MOVING);
	bcs.mFriction = material.friction;
	bcs.mRestitution = material.restitution;
	return m_system->GetBodyInterface().CreateAndAddBody(bcs, JPH::EActivation::Activate);
}

void PhysicsWorld::set_ground(std::shared_ptr<const GroundSource> ground, bool sea) {
	m_ground = ground ? std::make_unique<GroundCollision>(*m_system, std::move(ground)) : nullptr;
	if (m_ground) {
		m_ground->set_chart(m_chart);
	}
	m_sea = sea;
}

void PhysicsWorld::set_sea_state(double time, float storm) {
	m_sea_time = time;
	m_sea_storm = storm;
}

double PhysicsWorld::sea_level(const Place &place) const {
	return m_ground ? wave_height(place.x, place.z, m_sea_time, -double(m_ground->ground().height(place.x, place.z)), double(m_sea_storm)) : 0.0;
}

bool PhysicsWorld::water_at(const Place &place, Water &out) const {
	InlandWater inland;
	if (m_ground && m_ground->ground().inland_water(place.x, place.z, inland) && (m_arctic_rivers || !inland.arctic_river)) {
		out = { inland.level, JPH::Vec3(inland.flow_x, 0.0f, inland.flow_z), inland.river ? Water::kRiver : Water::kLake };
		return true;
	}
	if (m_sea && place.altitude < double(kHighestWave) && (!m_ground || m_ground->ground().sea_possible(place.x, place.z))) {
		out = { sea_level(place), JPH::Vec3::sZero() };
		return true;
	}
	return false;
}

void PhysicsWorld::set_chart(const Chart &chart, double side) {
	if (m_ground) {
		m_ground->set_chart(chart); // its tiles are made again when something needs them
	}
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		JPH::RVec3 at;
		JPH::Quat rotation;
		bodies.GetPositionAndRotation(id, at, rotation);
		Place place = m_chart.place(to_planet(at));
		const bool turned = side > 0.0 && worldgen::nearest_copy(place.x, place.z, chart.x, chart.z, side);
		const JPH::RVec3 there = to_jolt(chart.position(place));
		JPH::Quat turn = upright_at(at).Conjugated();
		if (turned) {
			turn = JPH::Quat(0, 1, 0, 0) * turn; // half way round
		}
		turn = (upright_at(there) * turn).Normalized();
		bodies.SetPositionAndRotation(id, there, (turn * rotation).Normalized(), JPH::EActivation::DontActivate);
		if (bodies.IsActive(id)) {
			bodies.SetLinearAndAngularVelocity(id, turn * bodies.GetLinearVelocity(id), turn * bodies.GetAngularVelocity(id));
		}
	}
	m_chart = chart;
}

void PhysicsWorld::require_ground(JPH::RVec3Arg at, JPH::Vec3Arg velocity, double radius) {
	if (!m_ground) {
		return;
	}
	const Place place = m_chart.place(to_planet(at));
	const JPH::Vec3 way = upright_at(at).Conjugated() * velocity * kAhead; // x and z as on the map
	const double low = place.altitude - radius - kGroundMargin + std::min(0.0, double(way.GetY()));
	const GroundSource &ground = m_ground->ground();
	const double far = std::hypot(double(way.GetX()), double(way.GetZ()));
	// Cliffs on the way count as well: the ground may rise as fast as one gets there.
	if (low - far > std::max(double(ground.height(place.x, place.z)), double(ground.height(place.x + way.GetX(), place.z + way.GetZ())))) {
		return;
	}
	m_ground->require(place.x, place.z, radius + kGroundMargin, way.GetX(), way.GetZ());
}

bool PhysicsWorld::watched(JPH::RVec3Arg at, double reach) const {
	for (const JPH::RVec3 &watcher : m_watchers) {
		if (double((at - watcher).LengthSq()) < reach * reach) {
			return true;
		}
	}
	return m_watchers.empty();
}

// What is far from everybody stops where it is.
void PhysicsWorld::rest_far_bodies() {
	if (m_watchers.empty()) {
		return;
	}
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	m_active.clear();
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, m_active);
	for (const JPH::BodyID &id : m_active) {
		if (bodies.GetMotionType(id) == JPH::EMotionType::Dynamic && !watched(bodies.GetCenterOfMassPosition(id), kSimulated * 1.1)) {
			Resting resting{ id, JPH::Vec3::sZero(), JPH::Vec3::sZero() };
			bodies.GetLinearAndAngularVelocity(id, resting.velocity, resting.angular);
			bodies.DeactivateBody(id);
			m_resting.push_back(resting);
		}
	}
}

// And goes on when somebody comes near.
void PhysicsWorld::wake_near_bodies() {
	const auto done = [this](const Resting &resting) {
		if (!is_valid(resting.body)) {
			return true;
		}
		JPH::BodyInterface &bodies = m_system->GetBodyInterface();
		if (!watched(bodies.GetCenterOfMassPosition(resting.body), kSimulated)) {
			return false;
		}
		if (!bodies.IsActive(resting.body)) { // else something has woken it already
			bodies.ActivateBody(resting.body);
			bodies.SetLinearAndAngularVelocity(resting.body, resting.velocity, resting.angular);
		}
		return true;
	};
	m_resting.erase(std::remove_if(m_resting.begin(), m_resting.end(), done), m_resting.end());
}

void PhysicsWorld::prepare_bodies(float dt) {
	wake_near_bodies();
	rest_far_bodies();
	m_active.clear();
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, m_active);
	for (const JPH::BodyID &id : m_active) {
		JPH::BodyLockWrite lock(m_system->GetBodyLockInterface(), id);
		if (!lock.Succeeded() || !lock.GetBody().IsDynamic()) {
			continue;
		}
		JPH::Body &body = lock.GetBody();
		const JPH::RVec3 at = body.GetCenterOfMassPosition();
		const JPH::Vec3 half = body.GetWorldSpaceBounds().GetExtent();
		const JPH::Vec3 gravity = gravity_at(at);
		// Jolt itself pulls straight down; this is what is missing to the planet's centre.
		body.AddForce((gravity - m_system->GetGravity()) / body.GetMotionProperties()->GetInverseMass());
		const Place place = m_chart.place(to_planet(at));
		const JPH::Vec3 velocity = body.GetLinearVelocity();
		lock.ReleaseLock(); // adding ground tiles locks bodies itself
		require_ground(at, velocity, double(half.ReduceMax()));
		Water water;
		if (water_at(place, water) && place.altitude < water.level + double(half.Length())) {
			JPH::BodyLockWrite again(m_system->GetBodyLockInterface(), id);
			if (again.Succeeded()) {
				JPH::Body &wet = again.GetBody();
				const float density = 1.0f / (wet.GetMotionProperties()->GetInverseMass() * std::max(wet.GetShape()->GetVolume(), 1e-6f));
				wet.ApplyBuoyancyImpulse(to_jolt(m_chart.position({ place.x, water.level, place.z })), up_at(at), 1000.0f / density, 0.5f, 0.05f,
						upright_at(at) * water.flow, gravity, dt);
			}
		}
	}
}

// A fast object or a hard push can end up under the surface. It rises out again: quickly from
// deep down, gently near the top.
void PhysicsWorld::raise_buried() {
	JPH::BodyInterface &bodies = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : m_active) {
		if (!bodies.IsAdded(id) || bodies.GetMotionType(id) != JPH::EMotionType::Dynamic) {
			continue;
		}
		const JPH::RVec3 at = bodies.GetCenterOfMassPosition(id);
		const Place place = m_chart.place(to_planet(at));
		const float depth = float(double(m_ground->ground().height(place.x, place.z)) - place.altitude);
		if (depth > 0.05f) {
			const JPH::Vec3 up = up_at(at);
			const JPH::Vec3 velocity = bodies.GetLinearVelocity(id);
			// Set, not added: it must not shoot out.
			bodies.SetLinearVelocity(id, velocity + up * (std::min(1.5f + 6.0f * depth, 60.0f) - velocity.Dot(up)));
		}
	}
}

bool PhysicsWorld::is_valid(const JPH::BodyID &id) const {
	return !id.IsInvalid() && m_system->GetBodyInterface().IsAdded(id);
}

bool PhysicsWorld::is_dynamic(const JPH::BodyID &id) const {
	return is_valid(id) && m_system->GetBodyInterface().GetMotionType(id) == JPH::EMotionType::Dynamic;
}

namespace {
// Skips one body in queries.
class IgnoreBodyFilter final : public JPH::BodyFilter {
public:
	explicit IgnoreBodyFilter(const JPH::BodyID &id) :
			m_id(id) {}
	bool ShouldCollide(const JPH::BodyID &id) const override { return id != m_id; }
	bool ShouldCollideLocked(const JPH::Body &body) const override { return body.GetID() != m_id; }

private:
	JPH::BodyID m_id;
};
} // namespace

RayHit PhysicsWorld::cast_ray(JPH::RVec3Arg origin, JPH::Vec3Arg direction, float max_distance,
		const JPH::BodyID &ignore) const {
	RayHit out;
	if (direction.LengthSq() < 1.0e-12f || max_distance <= 0.0f) {
		return out;
	}
	const JPH::Vec3 dir = direction.Normalized() * max_distance;
	const JPH::RRayCast ray(origin, dir);
	JPH::RayCastResult result;
	const IgnoreBodyFilter body_filter(ignore);
	if (!m_system->GetNarrowPhaseQuery().CastRay(ray, result, {}, {}, body_filter)) {
		return out;
	}
	out.hit = true;
	out.body = result.mBodyID;
	out.position = ray.GetPointOnRay(result.mFraction);
	out.distance = result.mFraction * max_distance;
	JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), result.mBodyID);
	if (lock.Succeeded()) {
		out.normal = lock.GetBody().GetWorldSpaceSurfaceNormal(result.mSubShapeID2, out.position);
	}
	return out;
}

void PhysicsWorld::apply_wind(JPH::Vec3Arg wind_velocity, float drag_scale) {
	const JPH::Vec3 wind = wind_velocity;
	apply_wind([wind](const Place &) { return wind; }, drag_scale);
}

void PhysicsWorld::apply_wind(const std::function<JPH::Vec3(const Place &)> &wind_at, float drag_scale) {
	constexpr float air_density = 1.225f; // kg/m^3
	constexpr float drag_coefficient = 1.05f; // flat-faced box
	JPH::BodyIDVector ids;
	m_system->GetBodies(ids);
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	for (const JPH::BodyID &id : ids) {
		if (bi.GetMotionType(id) != JPH::EMotionType::Dynamic) {
			continue;
		}
		// Cross-section facing the wind: project the world AABB onto the wind direction.
		JPH::Vec3 extent;
		float height = 0.0f;
		JPH::Vec3 wind = JPH::Vec3::sZero();
		{
			JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), id);
			if (!lock.Succeeded()) {
				continue;
			}
			const JPH::AABox bounds = lock.GetBody().GetWorldSpaceBounds();
			extent = bounds.GetSize();
			const JPH::RVec3 at = lock.GetBody().GetCenterOfMassPosition();
			const Place place = m_chart.place(to_planet(at));
			if (!watched(at, kSimulated)) {
				continue;
			}
			wind = wind_at(place);
			height = float(place.altitude);
			if (m_ground) {
				height -= m_ground->ground().height(place.x, place.z);
			}
		}
		const float speed = wind.Length();
		if (speed < kFeltWind) {
			continue; // no block notices, and what lies still can stay asleep
		}
		const JPH::Vec3 wind_dir = wind / speed;
		const float area = std::fabs(wind_dir.GetX()) * extent.GetY() * extent.GetZ() +
				std::fabs(wind_dir.GetZ()) * extent.GetY() * extent.GetX() +
				std::fabs(wind_dir.GetY()) * extent.GetX() * extent.GetZ();
		// Wind speed grows with height (power-law boundary layer), calm right at the ground.
		const float profile = std::pow(std::clamp(height, 0.25f, 60.0f) / 10.0f, 0.2f);
		const float v = speed * profile;
		const float force = 0.5f * air_density * drag_coefficient * area * v * v * drag_scale;
		bi.AddForce(id, wind_dir * force, JPH::EActivation::Activate);
	}
}

void PhysicsWorld::apply_impulse(const JPH::BodyID &id, JPH::Vec3Arg impulse) {
	if (is_dynamic(id)) {
		m_system->GetBodyInterface().AddImpulse(id, impulse);
		m_system->GetBodyInterface().ActivateBody(id);
	}
}

void PhysicsWorld::remove_body(const JPH::BodyID &id) {
	if (!is_valid(id)) {
		return;
	}
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	const bool held = is_dynamic(id); // what lies on it or leans against it must notice
	JPH::AABox around = bi.GetTransformedShape(id).GetWorldSpaceBounds();
	bi.RemoveBody(id);
	bi.DestroyBody(id);
	if (held) {
		around.ExpandBy(JPH::Vec3::sReplicate(0.1f));
		bi.ActivateBodiesInAABox(around, {}, {});
	}
}

void PhysicsWorld::set_body_state(const JPH::BodyID &id, JPH::RVec3Arg position, JPH::QuatArg rotation, JPH::Vec3Arg velocity,
		JPH::Vec3Arg angular_velocity, bool awake) {
	if (!is_dynamic(id)) {
		return;
	}
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	bi.SetPositionAndRotation(id, position, rotation.Normalized(), awake ? JPH::EActivation::Activate : JPH::EActivation::DontActivate);
	if (awake) {
		bi.SetLinearAndAngularVelocity(id, velocity, angular_velocity);
	} else {
		bi.DeactivateBody(id); // also stops it
	}
}

std::vector<JPH::BodyID> PhysicsWorld::awake_bodies() const {
	JPH::BodyIDVector ids;
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, ids);
	std::vector<JPH::BodyID> out;
	out.reserve(ids.size());
	for (const JPH::BodyID &id : ids) {
		if (is_dynamic(id)) {
			out.push_back(id);
		}
	}
	return out;
}

void PhysicsWorld::optimize_broad_phase() { m_system->OptimizeBroadPhase(); }

void PhysicsWorld::step(float dt) {
	const auto start = std::chrono::steady_clock::now();
	prepare_bodies(dt);
	m_system->Update(dt, m_settings.collision_steps, m_temp.get(), m_jobs.get());
	if (m_ground) {
		raise_buried();
		m_ground->advance(dt);
	}
	m_last_step_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

JPH::RVec3 PhysicsWorld::get_position(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetPosition(id);
}

JPH::Quat PhysicsWorld::get_rotation(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetRotation(id);
}

JPH::RMat44 PhysicsWorld::get_world_transform(const JPH::BodyID &id) const {
	return m_system->GetBodyInterface().GetWorldTransform(id);
}

std::vector<PhysicsWorld::Moving> PhysicsWorld::moving() const {
	std::vector<Moving> out;
	for (const JPH::BodyID &id : m_active) {
		JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), id);
		if (lock.Succeeded() && lock.GetBody().IsDynamic()) {
			out.push_back({ lock.GetBody().GetCenterOfMassPosition(), 0.6f * lock.GetBody().GetWorldSpaceBounds().GetExtent().Length(), lock.GetBody().GetLinearVelocity() });
		}
	}
	return out;
}

JPH::uint PhysicsWorld::get_body_count() const { return m_system->GetNumBodies(); }

JPH::uint PhysicsWorld::get_active_body_count() const {
	return m_system->GetNumActiveBodies(JPH::EBodyType::RigidBody);
}

} // namespace unp::physics
