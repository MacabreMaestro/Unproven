#pragma once
// No Jolt here on purpose: Godot-facing headers stay light (pimpl).
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>

#include <godot_cpp/variant/dictionary.hpp>

#include "core/common/planet.h"
#include "gdext/resources/unp_world_surface.h"

#include <memory>
#include <unordered_map>
#include <vector>

namespace unp {
class GroundSource;
}
namespace unp::physics {
class PhysicsWorld;
class CharacterController;
}

namespace unp::gdext {
using namespace godot;

class UnpBakedVehicle;
class UnpWeather;
class UnpWorldSurface;

// Scene node that owns one C++ Jolt world and steps it on Godot's physics tick.
//
// Two kinds of position (see core/common/planet.h):
//  - places: metres along the ground from the centre of the map, plus the altitude above the sea.
//    64-bit, exact everywhere, the same for every player. Use them for anything stored or sent.
//  - scene positions: ordinary 3D positions around an origin, a place near the camera. The ground
//    curves away from it, and "up" is straight away from the planet's centre: +y at the origin,
//    tilted elsewhere (1 degree per 111 km). Godot's 32-bit numbers are only exact near zero, so
//    the origin follows the camera (WorldView).
// All methods take and return scene positions unless they say otherwise.
//
// The simulation has an origin of its own that follows the first character, so wherever the
// camera goes, physics stays exact around the players. Bodies far away from it are asleep.
class UnpPhysicsWorld : public Node3D {
	GDCLASS(UnpPhysicsWorld, Node3D)

public:
	UnpPhysicsWorld();
	~UnpPhysicsWorld() override;

	void _ready() override;
	void _physics_process(double delta) override;

	// --- Bodies (bootstrap-level API; structures/parts come later) ---
	void create_ground(const Vector3 &half_extents);
	// Fixed, invisible box (e.g. the boundary of the playable area). Returns the body id.
	int64_t add_static_box(const Vector3 &position, const Vector3 &half_extents);
	// The same with the smallest convex shape around the points (relative to `position`, in map directions).
	int64_t add_static_hull(const Vector3 &position, const PackedVector3Array &points);
	// Several such shapes as one body, turned as `frame` is. `pieces`: for each the number of its corners (x), then those.
	// `key`: bodies with the same one, if not negative, share one shape (the pieces must be the same).
	int64_t add_static_pieces(const Transform3D &frame, const PackedVector3Array &pieces, int64_t key = -1);
	int64_t spawn_box(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation);
	Transform3D get_body_transform(int64_t body_id) const;
	// Dynamic box with a physical material (density kg/m^3, friction, restitution).
	int64_t spawn_block(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation,
			float density, float friction, float restitution);
	// A vehicle, its cell 0 at `frame`. {bodies: PackedInt64Array, hinges: PackedInt32Array}, one for each
	// of its bodies, -1 for what it has none (what is only seen, and the main body's hinge).
	Dictionary spawn_vehicle(const Ref<UnpBakedVehicle> &vehicle, const Transform3D &frame);
	// The wheels and the drivetrain of a vehicle just spawned (UnpBakedVehicle::get_drive() says which are
	// which, in the same order), with the settings of its parts. `bodies`: as spawn_vehicle() gave them.
	// -1 if it has none. It goes with its bodies.
	int create_drive(const Ref<UnpBakedVehicle> &vehicle, const PackedInt64Array &bodies, const Dictionary &settings);
	// `steering`: radians to the left, for the wheels furthest from what it turns about. `brake`: 0 to 1, which
	// doesn't lock the wheels; `handbrake` does.
	void set_drive_controls(int drive, double steering, double brake, bool handbrake, bool forward);
	void set_drive_engine(int drive, int engine, double throttle, bool running);
	void set_drive_lock(int drive, int differential, bool locked);
	void set_drive_gear(int drive, int gearbox, int gear); // 1 ...: that one, 0: none, -1: reverse, 1000: by itself
	void set_drive_transfer(int drive, int transfer, bool locked, bool low);
	// One wheel otherwise than the rest, until set again: its angle (radians to the left) and its brake (0
	// to 1); NAN: as the rest.
	void set_drive_wheel(int drive, int wheel, double steering, double brake);
	// Per wheel: metres down from where it was built, radians it is steered, radians it has turned, radians
	// per second, m/s its tire slides, N on it, 1 on the ground.
	static constexpr int kWheelNumbers = 7;
	PackedFloat32Array get_drive_wheels(int drive) const;
	// Per engine: rpm, load (0 to 1).
	PackedFloat32Array get_drive_engines(int drive) const;
	bool is_drive_low(int drive, int transfer) const;
	int get_drive_gear(int drive, int gearbox) const; // -1 reverse, 0 between two
	// Turns what is on a hinge to an angle (radians), strongly but not at any cost.
	void set_hinge_drive(int hinge, bool spin, double value, double speed, double torque);
	double get_hinge_angle(int hinge) const;
	// Whether a body that is awake (a vehicle that moves) reaches into a box. Characters don't count.
	bool is_box_touched(const Transform3D &frame, const Vector3 &half_extents) const;
	// Whether no moving body is in a box around the middle of `frame`, and no character either.
	bool is_box_free(const Transform3D &frame, const Vector3 &half_extents) const;
	// Puts the bodies of a vehicle (the main one first) where another computer has it, moving as it
	// says there: like set_body_place(), with everything on hinges moved along. `share`: 1 = there,
	// less = part of the way.
	void set_vehicle_place(const PackedInt64Array &bodies, const PackedFloat64Array &place, const Vector3 &velocity, const Vector3 &angular_velocity, bool awake, double share);
	void remove_body(int64_t body_id);
	bool is_body_valid(int64_t body_id) const;
	// Where a body is in the world: x, altitude, z and its rotation relative to the ground there (x, y,
	// z, w). Exact however far away it is, so this is what to save and to send.
	PackedFloat64Array get_body_place(int64_t body_id) const;
	// Puts a dynamic body there, moving (velocities are relative to the ground there too) or at
	// rest. The place may come from another machine, in another copy of the map: the nearest is meant.
	void set_body_place(int64_t body_id, const PackedFloat64Array &place, const Vector3 &velocity, const Vector3 &angular_velocity, bool awake);
	// [velocity, angular velocity], relative to the ground there.
	PackedVector3Array get_body_motion(int64_t body_id) const;
	PackedInt64Array get_awake_bodies() const;

	// --- Ground and origin ---
	// The world's ground; with `sea`, water at height 0. Collision exists only around things.
	void set_ground(const Ref<UnpWorldSurface> &surface, bool sea);
	// The surface has other clearings: big rocks in them are gone.
	void refresh_clearings();
	void set_ground_wetness(double wet); // by rain, 0 to 1: tires hold less
	// Altitude of the ground below or above a position.
	double get_ground_height(const Vector3 &position) const;
	// Moves the scene's origin (whole metres, a place). Nothing moves in the world; what has a
	// position in the scene must be moved along by the returned transform, which is exact around
	// `around` (a scene position) and good to a millimetre for kilometres.
	Transform3D set_origin(int64_t x, int64_t z, const Vector3 &around);
	int64_t get_origin_x() const { return int64_t(m_scene.x); }
	int64_t get_origin_z() const { return int64_t(m_scene.z); }
	double get_altitude(const Vector3 &position) const;
	double get_height_above_ground(const Vector3 &position) const;
	// The position `height` above the ground (below or above the given one).
	Vector3 put_on_ground(const Vector3 &position, double height) const;
	// For many small things at once, like raindrops: where the ground is under or over these places in the
	// scene. Its corners are remembered, `most` new ones in a call. w: 1 where water may stand over it, 0
	// where none does, -1: not known yet.
	PackedVector4Array find_ground(const PackedVector3Array &places, int most) const;
	// Moves over the ground: x and z along it, y up. Far from the ground you circle the planet.
	Vector3 move_over_ground(const Vector3 &position, const Vector3 &movement) const;
	// +y = up there. Turns directions meant for the origin into those at another position.
	Basis get_upright(const Vector3 &position) const;
	// A position as [x, altitude, z], a place, and back.
	PackedFloat64Array to_world(const Vector3 &position) const;
	Vector3 from_world(double x, double altitude, double z) const;
	// The same for a place from another machine, which may be in another copy of the map (it repeats
	// as you go round): the nearest one. The basis turns directions and rotations that are relative
	// to the ground there into the scene's.
	Transform3D frame_at(double x, double altitude, double z) const;
	// A rotation relative to the ground there, to store with a place, and back.
	Quaternion to_world_rotation(const Vector3 &position, const Quaternion &rotation) const;
	Quaternion from_world_rotation(const Vector3 &position, const Quaternion &rotation) const;

	// The sea's waves: their clock (s) and how stormy it is, 0..1. Set every tick.
	void set_sea_state(double time, float storm, int heading_from = 0, int heading_to = 0, double turned = 1.0);
	// Altitude of the surface of the sea (waves included), lake or river at a position; -1e6 if there is no water.
	// None (as over dry land) in a vehicle's closed spaces, unless `through_hulls`.
	double get_water_level(const Vector3 &position, bool through_hulls = false) const;
	// Whether the surface of any water crosses a ball there, vehicles or not.
	bool is_near_water(const Vector3 &middle, double radius) const;
	// How high above the still sea waves run up the beach there; below 0 where there is none.
	double get_surf_reach(const Vector3 &position) const;
	// All about the water there: level (altitude), flow (m/s east and south), kind (&"sea", &"lake",
	// &"river"). Empty if there is none.
	Dictionary get_water(const Vector3 &position) const;
	void set_arctic_rivers(bool running); // they only run in summer
	// What sea.gdshaderinc needs to draw the same waves: (x, z, speed, height) each.
	static PackedVector4Array get_waves(int heading = 0);
	static int get_wave_headings();

	// --- Queries ---
	// { hit: bool, body_id: int, position: Vector3, normal: Vector3, distance: float }
	// Many rays at once, all going the same way (rain): for each eight numbers, how far along `way` it
	// hits (0..1, -1: nothing), the way up there and how what it hits moves (m/s), 1 if that isn't fixed.
	PackedFloat32Array cast_rays(const PackedVector3Array &from, const Vector3 &way) const;
	Dictionary raycast(const Vector3 &from, const Vector3 &to, int64_t ignore_body_id) const;

	// --- Forces ---
	void apply_wind(const Vector3 &wind_velocity, float drag_scale);
	// Wind as the weather has it around every body, gusts included.
	void apply_weather(const Ref<UnpWeather> &weather, const PackedFloat64Array &moment, float drag_scale);
	void apply_impulse(int64_t body_id, const Vector3 &impulse);

	// --- Characters (player movement; stepped with the world) ---
	int64_t create_character(const Vector3 &feet_position, float radius, float height);
	void set_character_input(int64_t handle, const Vector3 &horizontal_velocity, bool jump, bool rise, bool crouch, bool dive, bool sprint);
	void leap_character(int64_t handle, float height, const Vector3 &along);
	float get_character_held_back(int64_t handle) const;
	bool is_character_cramped(int64_t handle) const;
	void set_character_body_up(int64_t handle, const Vector3 &up);
	bool is_character_sliding(int64_t handle) const;
	bool is_character_crouched(int64_t handle) const;
	int64_t get_character_ground_repairs(int64_t handle) const;
	Vector3 get_character_position(int64_t handle) const;
	void set_character_position(int64_t handle, const Vector3 &feet_position);
	// Held where the game puts them (CharacterController::hold()): `body_id` -1, `feet` and `up` in
	// the scene; else in that body's frame (metres), however it moves.
	void hold_character(int64_t handle, int64_t body_id, const Vector3 &feet, const Vector3 &up, bool crouched);
	void let_go_character(int64_t handle, const Vector3 &push = Vector3()); // push: m/s more (the scene's frame)
	bool is_character_held(int64_t handle) const;
	// The body they are held to, else the moving one they stand on; -1 for neither.
	int64_t get_character_carrier(int64_t handle) const;
	// Whether its capsule (standing or crouched), feet at `feet` along `up` (the scene), touches nothing.
	bool character_fits(int64_t handle, const Vector3 &feet, const Vector3 &up, bool crouched) const;
	Vector3 get_character_velocity(int64_t handle) const;
	bool is_character_on_ground(int64_t handle) const;
	// How fast what they stand on turns, seen from above (radians per second, to the left), 0 in the air.
	double get_character_ground_turn(int64_t handle) const;
	Vector3 get_character_ground_velocity(int64_t handle) const;
	bool is_character_swimming(int64_t handle) const;

	// --- Rendering sync: writes every body's transform into a MultiMesh buffer in one call.
	// The MultiMesh must use TRANSFORM_3D; its instance_count grows as needed. With
	// max_distance > 0, bodies further than that from `camera` are left out.
	void sync_multimesh(const Ref<MultiMesh> &multimesh, const PackedInt64Array &body_ids, const Vector3 &camera,
			float max_distance) const;

	// Things on the move near a position, nearest first, as (x, y, z, radius): characters and
	// bodies. For what they push aside, like grass.
	PackedVector4Array get_moving(const Vector3 &around, double distance, int most) const;
	// What moves in water or is about to fall into it, up to `distance` away, `most` of them, those that
	// show most first; the same for characters, blocks and vehicles. kMoverNumbers each: a number that
	// stays the same, x and z on the map, the water's level there, how far its middle is above it, half
	// its height, the way it is longest (east, south), half its length and half its width, its velocity
	// (east, up, south) and the water's (east, south).
	static constexpr int kMoverNumbers = 15;
	PackedFloat64Array get_water_movers(const Vector3 &around, double distance, int most) const;
	// The same numbers for something that isn't in the physics here (another player, an animal):
	// `axes` its own, `half` half its size along them. Empty where there is no water near it.
	PackedFloat64Array make_water_mover(int64_t number, const Vector3 &middle, const Basis &axes, const Vector3 &half, const Vector3 &velocity) const;

	// Where things must be solid: near everything that moves, and ahead of it as far as it gets in
	// `seconds`, not to its sides or behind it. As pairs of (x, y, z, radius) and (how far it gets
	// in that time, 0), nearest to the first character first.
	PackedVector4Array get_paths(double seconds, int most) const;
	// The distance (m) of a position from the nearest of those.
	double get_distance_to_paths(const Vector3 &position, double seconds) const;

	// --- Stats ---
	// The corners of the squares of ground that are solid now, from the scene's origin, as if the planet were flat.
	PackedVector2Array get_ground_tiles() const;
	// The big rocks that are solid now, three corners in the scene for each of their faces.
	PackedVector3Array get_solid_rocks() const;
	int get_ground_tile_size() const;
	int get_body_count() const;
	int get_active_body_count() const;
	int get_ground_tile_count() const;
	double get_last_step_ms() const;

	// Pauses stepping without destroying the world.
	void set_simulating(bool simulating) { m_simulating = simulating; }
	bool is_simulating() const { return m_simulating; }

protected:
	static void _bind_methods();

private:
	void ensure_world();
	unp::physics::CharacterController *character(int64_t handle) const;
	std::unique_ptr<unp::physics::PhysicsWorld> m_world;
	// Declared after m_world so they are destroyed first (they reference it).
	std::vector<std::unique_ptr<unp::physics::CharacterController>> m_characters;
	struct DriveOf; // a vehicle's plan, and its drive in the physics
	std::vector<std::unique_ptr<DriveOf>> m_drives;
	std::shared_ptr<const unp::GroundSource> m_ground;
	struct Corner {
		float height;
		bool wet;
	};
	mutable std::unordered_map<std::uint64_t, Corner> m_corners; // of find_ground()
	Ref<UnpWorldSurface> m_surface; // m_ground's, for its clearings
	bool same_origin() const;
	void follow_characters();
	unp::Chart m_scene;
	double m_map_side = 0.0;
	bool m_simulating = true;
};

} // namespace unp::gdext
