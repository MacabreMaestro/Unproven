#include <Jolt/Jolt.h>

#include "core/physics/physics_world.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>

#include <algorithm>
#include <chrono>
#include <thread>

namespace sw::physics {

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

void PhysicsWorld::remove_body(const JPH::BodyID &id) {
	JPH::BodyInterface &bi = m_system->GetBodyInterface();
	bi.RemoveBody(id);
	bi.DestroyBody(id);
}

void PhysicsWorld::optimize_broad_phase() { m_system->OptimizeBroadPhase(); }

void PhysicsWorld::step(float dt) {
	const auto start = std::chrono::steady_clock::now();
	m_system->Update(dt, m_settings.collision_steps, m_temp.get(), m_jobs.get());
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

} // namespace sw::physics
