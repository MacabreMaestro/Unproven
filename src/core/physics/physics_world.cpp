#include <Jolt/Jolt.h>

#include "core/physics/physics_world.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>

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
	m_sea = sea;
}

void PhysicsWorld::prepare_bodies(float dt) {
	m_active.clear();
	m_system->GetActiveBodies(JPH::EBodyType::RigidBody, m_active);
	for (const JPH::BodyID &id : m_active) {
		JPH::BodyLockWrite lock(m_system->GetBodyLockInterface(), id);
		if (!lock.Succeeded() || !lock.GetBody().IsDynamic()) {
			continue;
		}
		JPH::Body &body = lock.GetBody();
		const JPH::AABox box = body.GetWorldSpaceBounds();
		const JPH::RVec3 at = body.GetCenterOfMassPosition();
		const JPH::Vec3 half = box.GetExtent();
		const double reach = std::max(half.GetX(), half.GetZ()) + collision_reach(body.GetLinearVelocity().Length());
		lock.ReleaseLock(); // adding ground tiles locks bodies itself
		if (m_ground) {
			m_ground->require(double(at.GetX()), double(at.GetZ()), reach);
		}
		if (m_sea && box.mMin.GetY() < 0.0f) {
			JPH::BodyLockWrite again(m_system->GetBodyLockInterface(), id);
			if (again.Succeeded()) {
				JPH::Body &wet = again.GetBody();
				const float density = 1.0f / (wet.GetMotionProperties()->GetInverseMass() * std::max(wet.GetShape()->GetVolume(), 1e-6f));
				wet.ApplyBuoyancyImpulse(JPH::RVec3(at.GetX(), 0, at.GetZ()), JPH::Vec3::sAxisY(), 1000.0f / density, 0.5f, 0.05f,
						JPH::Vec3::sZero(), m_system->GetGravity(), dt);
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
		const float depth = m_ground->ground().height(double(at.GetX()), double(at.GetZ())) - float(at.GetY());
		if (depth > 0.05f) {
			JPH::Vec3 velocity = bodies.GetLinearVelocity(id);
			velocity.SetY(std::min(1.5f + 6.0f * depth, 60.0f)); // set, not added: it must not shoot out
			bodies.SetLinearVelocity(id, velocity);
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
	const float speed = wind_velocity.Length();
	if (speed < 1.0e-3f) {
		return;
	}
	const JPH::Vec3 wind_dir = wind_velocity / speed;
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
		{
			JPH::BodyLockRead lock(m_system->GetBodyLockInterface(), id);
			if (!lock.Succeeded()) {
				continue;
			}
			const JPH::AABox bounds = lock.GetBody().GetWorldSpaceBounds();
			extent = bounds.GetSize();
			const JPH::RVec3 at = lock.GetBody().GetCenterOfMassPosition();
			height = float(at.GetY());
			if (m_ground) {
				height -= m_ground->ground().height(double(at.GetX()), double(at.GetZ()));
			}
		}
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
	bi.RemoveBody(id);
	bi.DestroyBody(id);
}

void PhysicsWorld::optimize_broad_phase() { m_system->OptimizeBroadPhase(); }

void PhysicsWorld::step(float dt) {
	const auto start = std::chrono::steady_clock::now();
	if (m_ground || m_sea) {
		prepare_bodies(dt);
	}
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

JPH::uint PhysicsWorld::get_body_count() const { return m_system->GetNumBodies(); }

JPH::uint PhysicsWorld::get_active_body_count() const {
	return m_system->GetNumActiveBodies(JPH::EBodyType::RigidBody);
}

} // namespace unp::physics
