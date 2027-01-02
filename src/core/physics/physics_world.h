#pragma once
#include <Jolt/Jolt.h>

#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/Constraints/HingeConstraint.h>
#include <Jolt/Physics/Constraints/SliderConstraint.h>
#include <Jolt/Physics/PhysicsSystem.h>

#include "core/common/dry_spaces.h"
#include "core/common/surf.h"
#include "core/common/waves.h"
#include "core/physics/drive.h"
#include "core/physics/frame.h"
#include "core/physics/ground_collision.h"
#include "core/physics/layers.h"
#include "core/physics/shore_map.h"
#include "core/physics/water_mover.h"

#include <cstddef>
#include <functional>
#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::physics {

// Physical material of a dynamic body.
struct BodyMaterial {
	float density = 1000.0f;  // kg/m^3 (wood ~600, stone ~2400, steel ~7800)
	float friction = 0.6f;
	float restitution = 0.05f;
};

// One convex piece of something bigger, in metres.
struct HullPart {
	bool box = true;
	JPH::Vec3 middle = JPH::Vec3::sZero(), half = JPH::Vec3::sZero(); // a box
	std::vector<JPH::Vec3> points;                                    // or corners
	float density = 1000.0f;                                          // kg/m^3: where the mass is (the body's mass is set apart)
	bool stairs = false;                                              // a stair's ramp (stairs_material())
};
// What a stair's ramp is made of: characters walk up it however steep, without slipping
// (CharacterController), as up the steps that are drawn.
const JPH::PhysicsMaterial *stairs_material();
// All of them as one shape, null if nothing is left of them. Can be made on any thread.
JPH::RefConst<JPH::Shape> make_hull(const std::vector<HullPart> &parts);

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
//
// Everything is pulled toward the centre of the planet. Jolt's coordinates are positions in
// chart(), so shapes are only exact around its anchor (micrometres within 10 km): move the anchor
// along with the players. In multiplayer every machine has one, around its own player.
// Later: structures, constraints, contact listeners and queries hang off this.
class PhysicsWorld {
public:
	explicit PhysicsWorld(const WorldSettings &settings = {});
	~PhysicsWorld();
	PhysicsWorld(const PhysicsWorld &) = delete;
	PhysicsWorld &operator=(const PhysicsWorld &) = delete;

	JPH::BodyID create_static_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents);
	// The smallest convex shape around the points (relative to `position`). Invalid id if they are flat.
	JPH::BodyID create_static_hull(JPH::RVec3Arg position, const std::vector<JPH::Vec3> &points, bool stairs = false);
	// Several of them as one body. Those with the same `key` (not negative) share one shape: has_pieces() tells
	// whether it is known, then `pieces` may be empty. Invalid id if one is flat.
	bool has_pieces(std::int64_t key) const { return m_pieces.count(key) != 0; }
	JPH::BodyID create_static_pieces(JPH::RVec3Arg position, JPH::QuatArg rotation, const std::vector<std::vector<JPH::Vec3>> &pieces, std::int64_t key = -1);
	JPH::BodyID create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
			JPH::QuatArg rotation = JPH::Quat::sIdentity());
	JPH::BodyID create_dynamic_box(JPH::RVec3Arg position, JPH::Vec3Arg half_extents,
			JPH::QuatArg rotation, const BodyMaterial &material);
	// Something big made of many parts, like a vehicle. Walked on, driven into the ground it rises out
	// of it wherever it is too deep, not only at its middle.
	JPH::BodyID create_hull(const JPH::RefConst<JPH::Shape> &shape, JPH::RVec3Arg position, JPH::QuatArg rotation, float mass, float friction);
	// Something that only turns on a joint: it weighs `mass`, spread over a box (`middle`, `half`, in its
	// own frame), but has no shape: it touches nothing, and rays and water don't find it.
	JPH::BodyID create_ghost(JPH::RVec3Arg position, JPH::QuatArg rotation, float mass, JPH::Vec3Arg middle, JPH::Vec3Arg half);
	// Holds `moving` to `base` so that it can only turn around `axis` through `point`: without end,
	// or with low < high from -pi to pi, between those (radians from how it is now). Goes with either
	// of the bodies. -1 if it can't be made. Held where it is until set_hinge_drive().
	int create_hinge(const JPH::BodyID &base, const JPH::BodyID &moving, JPH::RVec3Arg point, JPH::Vec3Arg axis, float low = 0, float high = 0);
	// Turns it to `value` (radians, as far round as it takes, also more than once), or with `spin`
	// at `value` radians per second, at most at `speed` and with at most `torque` (N m).
	void set_hinge_drive(int hinge, bool spin, float value, float speed, float torque);
	// Radians from how it was made, counting every turn.
	float hinge_angle(int hinge) const;
	// Holds `moving` to `base` so that it can only slide along `axis`, from low to high metres
	// (low <= 0 <= high) from where it is now. The same as a hinge from there on, in metres for
	// radians and N for N m: set_hinge_drive() (never with spin), hinge_angle(). -1 if it can't be made.
	int create_slider(const JPH::BodyID &base, const JPH::BodyID &moving, JPH::RVec3Arg point, JPH::Vec3Arg axis, float low, float high);
	// Wheels and what turns them, for bodies that stand as they were built. -1 if it can't be made. Goes
	// with the bodies its wheels are on.
	int create_drive(vehicles::DriveSpec spec, const std::vector<WheelSetup> &wheels, const std::vector<JPH::BodyID> &bodies);
	Drive *drive(int index) { return index >= 0 && index < int(m_drives.size()) ? m_drives[std::size_t(index)].get() : nullptr; }
	// Whether no body is in a box.
	// Whether a body that is awake, not a ghost, reaches into a box.
	bool is_touched(JPH::RVec3Arg middle, JPH::QuatArg rotation, JPH::Vec3Arg half_extents) const;
	bool is_free(JPH::RVec3Arg middle, JPH::QuatArg rotation, JPH::Vec3Arg half_extents) const;
	// The world's ground and, optionally, a sea around height 0 that things float and swim in.
	// Collision with the ground only exists around moving things (see GroundCollision).
	void set_ground(std::shared_ptr<const GroundSource> ground, bool sea);
	// Which part of the planet this world is around.
	const Chart &chart() const { return m_chart; }
	// Moves the anchor; everything stays where it is on the planet. Bodies are in the copy of
	// the map nearest to it: with a `side` (metres), one that has come round again is moved over.
	void set_chart(const Chart &chart, double side = 0.0);
	GroundCollision *ground() { return m_ground.get(); }
	bool has_sea() const { return m_sea; }
	// Makes the ground solid under something of this radius, and ahead of it as far as it gets in
	// kAhead seconds. Nothing is made for what is too high up to touch the ground by then.
	void require_ground(JPH::RVec3Arg at, JPH::Vec3Arg velocity, double radius);
	// Only what is this near one of these positions is simulated; the rest stands still, as it is,
	// until somebody comes. None: everything is. Call before each step.
	void set_watchers(std::vector<JPH::RVec3> watchers) { m_watchers = std::move(watchers); }
	static constexpr double kSimulated = 300.0;
	void remove_body(const JPH::BodyID &id);
	void optimize_broad_phase();

	void step(float dt);

	// Closest hit along origin + direction * max_distance (direction need not be normalized).
	// `ignore` (optional) is skipped, e.g. a body being held.
	RayHit cast_ray(JPH::RVec3Arg origin, JPH::Vec3Arg direction, float max_distance,
			const JPH::BodyID &ignore = JPH::BodyID()) const;

	// Storm wind: adds aerodynamic drag force F = 1/2 * rho * Cd * A * v^2 to every dynamic body,
	// with v growing with height above the ground (boundary-layer profile) and A the body's
	// cross-section facing the wind. Call once per physics tick while the wind blows.
	// `drag_scale` is a gameplay multiplier on top of the physical drag (1 = real air).
	void apply_wind(JPH::Vec3Arg wind_velocity, float drag_scale = 1.0f);
	// The same with wind that differs from place to place.
	void apply_wind(const std::function<JPH::Vec3(const Place &)> &wind_at, float drag_scale);
	// The sea's clock in seconds, how stormy it is (0..1) and which way the waves run (see
	// core/common/waves.h).
	void set_sea_state(double time, float storm, const unp::SeaHeading &heading = {});
	// Altitude of the surface of the sea at a place.
	double sea_level(const Place &place) const;
	// How high above the still sea waves wash over the beach at a place; below 0 where there is none.
	double surf_reach(const Place &place) const;
	// Waits until the shores that something has come near are known (tests).
	void finish_shores() const;
	// The water a place is in or over. All that floats, swims or wades goes by this alone, whatever
	// kind of water it is: they differ in their surface (waves) and in how they flow.
	struct Water {
		enum Kind { kSea, kLake, kRiver };
		double level;        // altitude of its surface there
		JPH::Vec3 flow;      // m/s, level: x and z as on the map, y 0
		Kind kind = kSea;
		bool muddy = false;  // an oasis: one can't see far in it
	};
	bool water_at(const Place &place, Water &out) const;
	// The same for something there: none in a vehicle's closed spaces, where it is dry however deep
	// the vehicle lies. `itself`: a body whose own spaces don't count.
	bool wet_at(JPH::RVec3Arg at, const Place &place, Water &out, const JPH::BodyID &itself = JPH::BodyID()) const;
	// The closed spaces of a body, in its frame.
	void set_dry_spaces(const JPH::BodyID &id, std::shared_ptr<const DrySpaces> spaces);
	bool is_dry(JPH::RVec3Arg at, const JPH::BodyID &itself = JPH::BodyID()) const;
	// The bodies that are awake and in the water or about to be, not further than `reach` metres.
	std::vector<WaterMover> water_movers(JPH::RVec3Arg around, double reach) const;
	// Fills in what depends on where it is; false if there is no water, or it isn't in it nor near.
	bool find_water(WaterMover &mover, const JPH::BodyID &itself = JPH::BodyID()) const;
	// How wet the rain has made the ground, 0 to 1: tires hold less on it.
	void set_wetness(float wet) { m_wet = wet; }
	// Arctic rivers run in summer only.
	void set_arctic_rivers(bool running) { m_arctic_rivers = running; }

	// Instant velocity change of a dynamic body (N*s), applied at its centre of mass.
	void apply_impulse(const JPH::BodyID &id, JPH::Vec3Arg impulse);

	// Puts a dynamic body somewhere as it is elsewhere (another player's machine): moving, or at
	// rest and left alone until something touches it.
	void set_body_state(const JPH::BodyID &id, JPH::RVec3Arg position, JPH::QuatArg rotation, JPH::Vec3Arg velocity,
			JPH::Vec3Arg angular_velocity, bool awake);
	// The dynamic bodies that aren't asleep.
	std::vector<JPH::BodyID> awake_bodies() const;

	bool is_dynamic(const JPH::BodyID &id) const;
	bool is_valid(const JPH::BodyID &id) const;

	JPH::RVec3 get_position(const JPH::BodyID &id) const;
	JPH::Quat get_rotation(const JPH::BodyID &id) const;
	JPH::RMat44 get_world_transform(const JPH::BodyID &id) const;
	JPH::uint get_body_count() const;
	JPH::uint get_active_body_count() const;

	// The dynamic bodies that moved in the last step.
	struct Moving {
		JPH::RVec3 position;
		float radius;
		JPH::Vec3 velocity;
	};
	std::vector<Moving> moving() const;

	// Wall-clock duration of the last step() in milliseconds (for profiling HUDs/benchmarks).
	double get_last_step_ms() const { return m_last_step_ms; }

	JPH::PhysicsSystem &system() { return *m_system; }
	const JPH::PhysicsSystem &system() const { return *m_system; }
	JPH::TempAllocator &temp_allocator() { return *m_temp; }

private:
	static constexpr float kAhead = 0.3f;       // seconds
	static constexpr double kGroundMargin = 2.5; // metres of solid ground around a body
	static constexpr float kFeltWind = 7.0f; // m/s
	static constexpr float kSinksIn = 0.35f; // metres: what a big body is in the ground by itself, on rough ground
	// Around each step: the planet's pull, solid ground under every moving body, buoyancy, and nothing below ground.
	void prepare_bodies(float dt);
	void raise_buried();
	float depth_of(const JPH::BodyID &id, JPH::RVec3Arg at) const; // how far something is in the ground
	bool watched(JPH::RVec3Arg at, double reach) const;
	void rest_far_bodies();
	void wake_near_bodies();

	WorldSettings m_settings;
	double m_last_step_ms = 0.0;
	// Filters must outlive m_system (members destroy in reverse order).
	BPLayerInterface m_bp_layers;
	ObjectVsBroadPhaseFilter m_obj_vs_bp;
	ObjectPairFilter m_obj_pair;
	std::unique_ptr<JPH::TempAllocatorImpl> m_temp;
	std::unique_ptr<JPH::JobSystemThreadPool> m_jobs;
	std::unique_ptr<JPH::PhysicsSystem> m_system;
	std::unique_ptr<GroundCollision> m_ground;
	std::unordered_map<std::int64_t, JPH::RefConst<JPH::Shape>> m_pieces; // create_static_pieces()
	std::unique_ptr<ShoreMap> m_shores; // for the waves that roll in to them (surf.h)
	Surf surf(const Place &place, double height, JPH::Vec3 &push) const;
	Chart m_chart;
	bool m_sea = false;
	bool m_arctic_rivers = true;
	float m_wet = 0.0f;
	double m_sea_time = 0.0;
	unp::SeaHeading m_sea_heading;
	float m_sea_storm = 0.0f;
	JPH::BodyIDVector m_active; // reused every step
	std::vector<JPH::RVec3> m_watchers;
	struct Resting { // a body that stands still because nobody is near
		JPH::BodyID body;
		JPH::Vec3 velocity; // it goes on with
		JPH::Vec3 angular;
	};
	std::vector<Resting> m_resting;
	struct Hinge { // or a slider (create_slider()): metres for radians
		JPH::BodyID base, moving;
		JPH::Ref<JPH::TwoBodyConstraint> joint; // null: gone
		bool slides = false;
		float now() const;   // radians round (-pi..pi), or metres along
		float aimed() const; // the speed it is told to go at
		void aim(float speed);
		void limit(float most); // its torque (N m), or force (N)
		bool spin = false;
		float value = 0, speed = 0, torque = 0; // set_hinge_drive()
		float turned = 0;       // counting every turn
		float last = 0;         // as Jolt says, -pi..pi
		bool holding = false;   // there (within kHingeNear): no longer pushed, so what it moves may sleep
	};
	// (Of a slider, the same in metres: 3.5 mm, 17.5 mm.)
	static constexpr float kHingeNear = 0.0035f; // radians (0.2 degrees): a servo this near where it should be stops
	static constexpr float kHingeFar = 0.0175f;  // radians (1 degree): and starts again once this far off
	static constexpr float kHingeNoise = 0.0002f; // radians: a change of where a servo should be that wakes nothing
	void drive_hinges(float dt);
	std::vector<std::unique_ptr<Drive>> m_drives; // null: gone
	std::vector<Hinge> m_hinges;
	// Points all around a hull, from its centre of mass: where its depth in the ground is taken.
	std::unordered_map<JPH::uint32, std::vector<JPH::Vec3>> m_hulls;
	std::unordered_map<JPH::uint32, std::shared_ptr<const DrySpaces>> m_dry; // by body
};

} // namespace unp::physics
