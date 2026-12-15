#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/PhysicsSystem.h>

#include "core/physics/layers.h"

#include <cstddef>
#include <memory>

namespace unp::physics {

// Physical material of a dynamic body.
struct BodyMaterial {
	float density = 1000.0f;  // kg/m^3 (wood ~600, stone ~2400, steel ~7800)
	float friction = 0.6f;
	float restitution = 0.05f;
};

struct RayHit {
	bool hit = false;
	JPH::BodyID body;
	JPH::RVec3 position = JPH::RVec3::sZero();
	JPH::Vec3 normal = JPH::Vec3::sZero();
	float distance = 0.0f;
};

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
	JPH::BodyID create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
			JPH::QuatArg rotation, const BodyMaterial &material);
	// Static terrain. `heights` is row-major (z * sample_count + x); sample (x, z) sits at
	// offset + (x * cell, height, z * cell). sample_count must be >= 4 and a multiple of 2.
	JPH::BodyID create_height_field(const float *heights, JPH::uint sample_count, float cell_size,
			JPH::RVec3Arg offset);
	void remove_body(const JPH::BodyID &id);
	void optimize_broad_phase();

	void step(float dt);

	// Closest hit along origin + direction * max_distance (direction need not be normalized).
	// `ignore` (optional) is skipped, e.g. a body being held.
	RayHit cast_ray(JPH::RVec3Arg origin, JPH::Vec3Arg direction, float max_distance,
			const JPH::BodyID &ignore = JPH::BodyID()) const;

	// Storm wind: adds aerodynamic drag force F = 1/2 * rho * Cd * A * v^2 to every dynamic body,
	// with v growing with height above `ground_height` (boundary-layer profile) and A the body's
	// cross-section facing the wind. Call once per physics tick while the wind blows.
	// `drag_scale` is a gameplay multiplier on top of the physical drag (1 = real air).
	void apply_wind(JPH::Vec3Arg wind_velocity, float ground_height = 0.0f, float drag_scale = 1.0f);

	// Instant velocity change of a dynamic body (N*s), applied at its centre of mass.
	void apply_impulse(const JPH::BodyID &id, JPH::Vec3Arg impulse);

	bool is_dynamic(const JPH::BodyID &id) const;
	bool is_valid(const JPH::BodyID &id) const;

	JPH::RVec3 get_position(const JPH::BodyID &id) const;
	JPH::Quat get_rotation(const JPH::BodyID &id) const;
	JPH::RMat44 get_world_transform(const JPH::BodyID &id) const;
	JPH::uint get_body_count() const;
	JPH::uint get_active_body_count() const;

	// Wall-clock duration of the last step() in milliseconds (for profiling HUDs/benchmarks).
	double get_last_step_ms() const { return m_last_step_ms; }

	JPH::PhysicsSystem &system() { return *m_system; }
	const JPH::PhysicsSystem &system() const { return *m_system; }
	JPH::TempAllocator &temp_allocator() { return *m_temp; }
	JPH::Vec3 gravity() const { return m_system->GetGravity(); }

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

} // namespace unp::physics
