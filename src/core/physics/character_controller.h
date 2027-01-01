#pragma once
// Player movement: a Jolt CharacterVirtual (capsule) that walks on terrain and structures,
// climbs small steps, sticks to slopes, jumps, swims and pushes dynamic blocks around.
// Game code sets the desired horizontal velocity and a jump request each tick; update() does
// the rest. Lives alongside (not inside) the PhysicsSystem, so PhysicsWorld drives it.
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Character/CharacterVirtual.h>

#include "core/common/planet.h"
#include "core/physics/water_mover.h"

namespace unp::physics {

class PhysicsWorld;

struct CharacterSettings {
	// About a person's shoulders: with the 2 cm padding around it (CharacterVirtual) it goes
	// through a doorway two blocks (0.4 m) wide.
	float radius = 0.175f;
	float height = 1.68f;          // total, feet to the top: just under the body's 1.7 m (CharacterRig)
	float mass = 80.0f;            // kg; how hard the player shoves blocks
	float max_push_force = 400.0f; // N
	float max_slope_degrees = 50.0f;
	float jump_speed = 3.2f;       // m/s: the feet about half a metre up
	// In the air they keep the speed they have. The air holds them back with the square of it, until
	// at terminal_speed it carries their weight; how well they can steer grows with the same force,
	// from next to nothing to a skydiver's, and no further however fast they are thrown.
	float terminal_speed = 54.0f;  // m/s, belly down near the sea
	float least_steering = 1.5f;   // m/s^2
	float most_steering = 14.0f;
	float glide_speed = 18.0f;     // m/s, the most a falling person can make along the ground
	float jump_pause = 0.1f;       // s on the ground between jumps while the key is held
	float step_height = 0.3f;      // stairs / small ledges (a block) climbed automatically,
	float sprint_step_height = 0.45f; // and sprinting (two blocks)
	float crouched_height = 0.88f;  // total while crouching
	float swimming_height = 0.8f;   // the length of the capsule swimming: head and chest, so a low hole will do
};

// What the player asks for this tick.
struct CharacterInput {
	JPH::Vec3 horizontal = JPH::Vec3::sZero(); // velocity along the ground: x and z where the character is (swimming, y too: up or down)
	bool jump = false;   // held: jumps again and again, whenever there is ground to jump from
	bool rise = false;   // in the water: swim up
	bool crouch = false; // lower and slower; stands up again only where there is room
	bool dive = false;   // in the water: swim down (otherwise it floats at the surface)
	bool sprint = false; // steps up higher (sprint_step_height)
};

class CharacterController {
public:
	CharacterController(PhysicsWorld &world, JPH::RVec3Arg feet_position, const CharacterSettings &settings = {});
	~CharacterController();
	CharacterController(const CharacterController &) = delete;
	CharacterController &operator=(const CharacterController &) = delete;

	void set_input(const CharacterInput &input);
	// Swimming, the body lies along the way it swims: `up` is the way its head points, in the
	// character's frame (as `horizontal`); the capsule turns with it about kSwimPivot.
	void set_body_up(JPH::Vec3Arg up) { m_body_up = up.NormalizedOr(JPH::Vec3::sAxisY()); }
	// The next jump goes this high (metres), over something low ahead, and keeps going `along` (as
	// `horizontal`) at least that fast however long it is up against it.
	void leap(float height, JPH::Vec3Arg along) { m_leap_height = height; m_leap_along = along; }
	void update(float dt);
	// Held where the game puts them (on a ladder, climbing over a ledge): the feet at `feet` in the
	// frame of `body` (metres; an invalid body: the physics' own frame), the capsule along `up` there
	// (`crouched`: the low one), turned about the feet. They are put there before and after every
	// step however the body moves, going as fast as it goes there; the keys and gravity don't move
	// them meanwhile. Holding again just moves them on.
	void hold(const JPH::BodyID &body, JPH::RVec3Arg feet, JPH::Vec3Arg up, bool crouched);
	// Free again: upright (where the full height fits, else crouched), going as fast as they went
	// and `push` more (jumping off).
	void let_go(JPH::Vec3Arg push = JPH::Vec3::sZero());
	bool is_held() const { return m_held; }
	// What they are held to (hold()), else what they stand on if it moves (a vehicle); invalid if neither.
	JPH::BodyID get_carrier() const;
	// Whether the capsule (standing, or `crouched`), its feet at `feet` and along `up` (the physics'
	// frame), would be clear of everything solid (not secondary bodies), give or take `give` metres.
	bool fits(JPH::RVec3Arg feet, JPH::Vec3Arg up, bool crouched, float give = 0.01f) const;
	// After the world stepped: a held character goes where what holds it went.
	void after_step();

	JPH::RVec3 get_feet_position() const;
	void set_feet_position(JPH::RVec3Arg position); // teleport, clears velocity; lets go if held
	JPH::Vec3 get_velocity() const;
	// Their body as the water meets it, but for what only the world knows (PhysicsWorld::find_water).
	WaterMover water_mover() const;
	// After PhysicsWorld::set_chart(): the same place seen from the new chart.
	void change_chart(const Chart &from, const Chart &to);
	bool is_on_ground() const;
	// Radians per second that what they stand on turns around the way up; 0 in the air.
	float get_ground_turn() const;
	// The velocity of what they stand on, where their feet are; zero in the air or the water.
	JPH::Vec3 get_ground_velocity() const;
	bool is_swimming() const { return m_swimming; }
	// Slipping down a slope too steep to hold on to.
	bool is_sliding() const { return m_sliding; }
	bool is_crouched() const { return m_crouched; }
	// 0..1: how much of the way their legs would take them along the ground something ahead takes from
	// them (a wall: all, a vehicle they push: most).
	float held_back() const { return m_held_back; }
	// Swimming where there is no room to be upright in the water (a tunnel, under a hull).
	bool is_cramped() const { return m_cramped; }
	float height() const { return m_crouched ? m_settings.crouched_height : m_settings.height; }
	// How often a ground tile under the character had to be made again (should stay 0).
	int ground_repairs() const { return m_repairs; }
	const CharacterSettings &settings() const { return m_settings; }

private:
	JPH::RefConst<JPH::Shape> make_shape(float height, JPH::Vec3Arg up = JPH::Vec3::sAxisY(), float pivot = -1.0f, float centre = -1.0f) const;
	void place_held(); // where it is held (hold())
	void lie(); // the capsule lies as the body does (swimming), or stands
	JPH::RVec3 chest(JPH::QuatArg level) const; // the middle of the swimming capsule
	float feel(JPH::RVec3Arg from, JPH::Vec3Arg way) const; // 0..1 of `way` to the first solid thing
	void carry(JPH::Vec3 &velocity, JPH::Vec3Arg up, float dt); // near a vehicle and off the ground: along with it
	void crouch(bool wanted);
	JPH::Vec3 fly(JPH::Vec3Arg velocity, JPH::Vec3Arg wanted, JPH::Vec3Arg up, float gravity, double altitude, float dt) const;
	void check_ground(const Place &place);

	PhysicsWorld &m_world;
	CharacterSettings m_settings;
	JPH::Ref<JPH::CharacterVirtual> m_character;
	JPH::RefConst<JPH::Shape> m_standing;
	JPH::RefConst<JPH::Shape> m_crouching;
	JPH::Vec3 m_body_up = JPH::Vec3::sAxisY();
	JPH::Vec3 m_shape_up = JPH::Vec3::sAxisY(); // the way the capsule points now (upright unless swimming)
	float m_lowest = 0.0f; // m above the feet: the capsule's lowest point (0 upright)
	bool m_floating = false; // the capsule is the swimming one
	bool m_cramped = false;
	float m_held_back = 0.0f;
	float m_leap_height = 0.0f;
	JPH::Vec3 m_leap_along = JPH::Vec3::sZero();
	JPH::Vec3 m_leap = JPH::Vec3::sZero(); // while it lasts: the velocity it keeps at least, the physics' frame
	float m_leap_for = 0.0f; // s left of it
	CharacterInput m_input;
	bool m_swimming = false;
	bool m_rising = false; // out of the ground, where something pushed them under it
	bool m_sliding = false;
	bool m_crouched = false;
	bool m_jump_held = false;
	float m_landed_for = 0.0f; // seconds since they last came down
	bool m_held = false;
	JPH::BodyID m_held_body;
	JPH::RVec3 m_held_feet = JPH::RVec3::sZero(); // in its frame
	JPH::Vec3 m_held_up = JPH::Vec3::sAxisY();
	bool m_held_low = false;
	int m_repairs = 0;
};

} // namespace unp::physics
