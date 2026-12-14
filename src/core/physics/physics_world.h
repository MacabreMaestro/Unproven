#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/PhysicsSystem.h>

#include "core/physics/layers.h"

#include <cstddef>
#include <memory>

namespace sw::physics {

struct WorldSettings {
	JPH::uint max_bodies = 65536;
	JPH::uint body_mutexes = 0; // 0 = Jolt picks
	JPH::uint max_body_pairs = 65536;
	JPH::uint max_contact_constraints = 32768;
	int collision_steps = 1; // raise for stiffer stacks at 60 Hz
	std::size_t temp_allocator_bytes = 32 * 1024 * 1024;
};

// One simulation world. Owns its Jolt PhysicsSystem, job system and temp allocator.
// Later: structures, constraints, contact listeners and queries hang off this.
class PhysicsWorld {
public:
	explicit PhysicsWorld(const WorldSettings &settings = {});
	~PhysicsWorld();
	PhysicsWorld(const PhysicsWorld &) = delete;
	PhysicsWorld &operator=(const PhysicsWorld &) = delete;

	JPH::BodyID create_static_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents);
	JPH::BodyID create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
			JPH::QuatArg rotation = JPH::Quat::sIdentity());
	void remove_body(const JPH::BodyID &id);
	void optimize_broad_phase();

	void step(float dt);

	JPH::RVec3 get_position(const JPH::BodyID &id) const;
	JPH::Quat get_rotation(const JPH::BodyID &id) const;
	JPH::RMat44 get_world_transform(const JPH::BodyID &id) const;
	JPH::uint get_body_count() const;
	JPH::uint get_active_body_count() const;

	// Wall-clock duration of the last step() in milliseconds (for profiling HUDs/benchmarks).
	double get_last_step_ms() const { return m_last_step_ms; }

	JPH::PhysicsSystem &system() { return *m_system; }

private:
	WorldSettings m_settings;
	double m_last_step_ms = 0.0;
	// Filters must outlive m_system (members destroy in reverse order).
	BPLayerInterface m_bp_layers;
	ObjectVsBroadPhaseFilter m_obj_vs_bp;
	ObjectPairFilter m_obj_pair;
	std::unique_ptr<JPH::TempAllocatorImpl> m_temp;
	std::unique_ptr<JPH::JobSystemThreadPool> m_jobs;
	std::unique_ptr<JPH::PhysicsSystem> m_system;
};

} // namespace sw::physics
