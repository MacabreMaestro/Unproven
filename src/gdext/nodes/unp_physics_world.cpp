#include <Jolt/Jolt.h> // must be first

#include "gdext/nodes/unp_physics_world.h"

#include "core/physics/character_controller.h"
#include "core/physics/physics_world.h"
#include "gdext/convert.h"
#include "core/common/waves.h"
#include "core/worldgen/net.h"
#include "gdext/resources/drive_info.h"
#include "gdext/resources/unp_baked_vehicle.h"
#include "gdext/resources/unp_weather.h"
#include "gdext/resources/unp_world_surface.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include <algorithm>
#include <cmath>
#include <map>

namespace unp::gdext {

UnpPhysicsWorld::UnpPhysicsWorld() {
	// Step after game logic (players, storm) has set this tick's inputs and forces.
	set_physics_process_priority(100);
}
UnpPhysicsWorld::~UnpPhysicsWorld() = default; // defined here: PhysicsWorld is complete

void UnpPhysicsWorld::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create_ground", "half_extents"), &UnpPhysicsWorld::create_ground);
	ClassDB::bind_method(D_METHOD("spawn_box", "position", "half_extents", "rotation"), &UnpPhysicsWorld::spawn_box,
			DEFVAL(Quaternion()));
	ClassDB::bind_method(D_METHOD("get_body_transform", "body_id"), &UnpPhysicsWorld::get_body_transform);
	ClassDB::bind_method(D_METHOD("sync_multimesh", "multimesh", "body_ids", "camera", "max_distance"), &UnpPhysicsWorld::sync_multimesh,
			DEFVAL(Vector3()), DEFVAL(0.0f));
	ClassDB::bind_method(D_METHOD("get_body_count"), &UnpPhysicsWorld::get_body_count);
	ClassDB::bind_method(D_METHOD("get_active_body_count"), &UnpPhysicsWorld::get_active_body_count);
	ClassDB::bind_method(D_METHOD("get_last_step_ms"), &UnpPhysicsWorld::get_last_step_ms);
	ClassDB::bind_method(D_METHOD("spawn_block", "position", "half_extents", "rotation", "density", "friction", "restitution"),
			&UnpPhysicsWorld::spawn_block);
	ClassDB::bind_method(D_METHOD("spawn_vehicle", "vehicle", "frame"), &UnpPhysicsWorld::spawn_vehicle);
	ClassDB::bind_method(D_METHOD("create_drive", "vehicle", "bodies", "settings"), &UnpPhysicsWorld::create_drive);
	ClassDB::bind_method(D_METHOD("set_drive_controls", "drive", "steering", "brake", "handbrake", "forward"), &UnpPhysicsWorld::set_drive_controls);
	ClassDB::bind_method(D_METHOD("set_drive_engine", "drive", "engine", "throttle", "running"), &UnpPhysicsWorld::set_drive_engine);
	ClassDB::bind_method(D_METHOD("set_drive_gear", "drive", "gearbox", "gear"), &UnpPhysicsWorld::set_drive_gear);
	ClassDB::bind_method(D_METHOD("set_drive_transfer", "drive", "transfer", "locked", "low"), &UnpPhysicsWorld::set_drive_transfer);
	ClassDB::bind_method(D_METHOD("is_drive_low", "drive", "transfer"), &UnpPhysicsWorld::is_drive_low);
	ClassDB::bind_method(D_METHOD("set_drive_lock", "drive", "differential", "locked"), &UnpPhysicsWorld::set_drive_lock);
	ClassDB::bind_method(D_METHOD("set_drive_wheel", "drive", "wheel", "steering", "brake"), &UnpPhysicsWorld::set_drive_wheel);
	ClassDB::bind_method(D_METHOD("get_drive_wheels", "drive"), &UnpPhysicsWorld::get_drive_wheels);
	ClassDB::bind_method(D_METHOD("get_drive_engines", "drive"), &UnpPhysicsWorld::get_drive_engines);
	ClassDB::bind_method(D_METHOD("get_drive_gear", "drive", "gearbox"), &UnpPhysicsWorld::get_drive_gear);
	BIND_CONSTANT(kWheelNumbers);
	ClassDB::bind_method(D_METHOD("set_hinge_drive", "hinge", "spin", "value", "speed", "torque"), &UnpPhysicsWorld::set_hinge_drive);
	ClassDB::bind_method(D_METHOD("get_hinge_angle", "hinge"), &UnpPhysicsWorld::get_hinge_angle);
	ClassDB::bind_method(D_METHOD("is_box_touched", "frame", "half_extents"), &UnpPhysicsWorld::is_box_touched);
	ClassDB::bind_method(D_METHOD("is_box_free", "frame", "half_extents"), &UnpPhysicsWorld::is_box_free);
	ClassDB::bind_method(D_METHOD("set_vehicle_place", "bodies", "place", "velocity", "angular_velocity", "awake", "share"), &UnpPhysicsWorld::set_vehicle_place, DEFVAL(1.0));
	ClassDB::bind_method(D_METHOD("get_character_ground_turn", "handle"), &UnpPhysicsWorld::get_character_ground_turn);
	ClassDB::bind_method(D_METHOD("get_character_ground_velocity", "handle"), &UnpPhysicsWorld::get_character_ground_velocity);
	ClassDB::bind_method(D_METHOD("remove_body", "body_id"), &UnpPhysicsWorld::remove_body);
	ClassDB::bind_method(D_METHOD("is_body_valid", "body_id"), &UnpPhysicsWorld::is_body_valid);
	ClassDB::bind_method(D_METHOD("get_body_place", "body_id"), &UnpPhysicsWorld::get_body_place);
	ClassDB::bind_method(D_METHOD("set_body_place", "body_id", "place", "velocity", "angular_velocity", "awake"), &UnpPhysicsWorld::set_body_place);
	ClassDB::bind_method(D_METHOD("get_awake_bodies"), &UnpPhysicsWorld::get_awake_bodies);
	ClassDB::bind_method(D_METHOD("get_body_motion", "body_id"), &UnpPhysicsWorld::get_body_motion);
	ClassDB::bind_method(D_METHOD("frame_at", "x", "altitude", "z"), &UnpPhysicsWorld::frame_at);
	ClassDB::bind_method(D_METHOD("set_ground", "surface", "sea"), &UnpPhysicsWorld::set_ground);
	ClassDB::bind_method(D_METHOD("set_ground_wetness", "wet"), &UnpPhysicsWorld::set_ground_wetness);
	ClassDB::bind_method(D_METHOD("get_ground_height", "position"), &UnpPhysicsWorld::get_ground_height);
	ClassDB::bind_method(D_METHOD("set_origin", "x", "z", "around"), &UnpPhysicsWorld::set_origin, DEFVAL(Vector3()));
	ClassDB::bind_method(D_METHOD("get_altitude", "position"), &UnpPhysicsWorld::get_altitude);
	ClassDB::bind_method(D_METHOD("get_height_above_ground", "position"), &UnpPhysicsWorld::get_height_above_ground);
	ClassDB::bind_method(D_METHOD("put_on_ground", "position", "height"), &UnpPhysicsWorld::put_on_ground, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("find_ground", "places", "most"), &UnpPhysicsWorld::find_ground);
	ClassDB::bind_method(D_METHOD("move_over_ground", "position", "movement"), &UnpPhysicsWorld::move_over_ground);
	ClassDB::bind_method(D_METHOD("get_upright", "position"), &UnpPhysicsWorld::get_upright);
	ClassDB::bind_method(D_METHOD("to_world_rotation", "position", "rotation"), &UnpPhysicsWorld::to_world_rotation);
	ClassDB::bind_method(D_METHOD("from_world_rotation", "position", "rotation"), &UnpPhysicsWorld::from_world_rotation);
	ClassDB::bind_method(D_METHOD("get_moving", "around", "distance", "most"), &UnpPhysicsWorld::get_moving);
	ClassDB::bind_method(D_METHOD("get_water_movers", "around", "distance", "most"), &UnpPhysicsWorld::get_water_movers);
	BIND_CONSTANT(kMoverNumbers);
	ClassDB::bind_method(D_METHOD("get_origin_x"), &UnpPhysicsWorld::get_origin_x);
	ClassDB::bind_method(D_METHOD("get_origin_z"), &UnpPhysicsWorld::get_origin_z);
	ClassDB::bind_method(D_METHOD("to_world", "position"), &UnpPhysicsWorld::to_world);
	ClassDB::bind_method(D_METHOD("from_world", "x", "altitude", "z"), &UnpPhysicsWorld::from_world);
	ClassDB::bind_method(D_METHOD("get_paths", "seconds", "most"), &UnpPhysicsWorld::get_paths);
	ClassDB::bind_method(D_METHOD("get_distance_to_paths", "position", "seconds"), &UnpPhysicsWorld::get_distance_to_paths);
	ClassDB::bind_method(D_METHOD("get_ground_tiles"), &UnpPhysicsWorld::get_ground_tiles);
	ClassDB::bind_method(D_METHOD("get_solid_rocks"), &UnpPhysicsWorld::get_solid_rocks);
	ClassDB::bind_method(D_METHOD("refresh_clearings"), &UnpPhysicsWorld::refresh_clearings);
	ClassDB::bind_method(D_METHOD("get_ground_tile_size"), &UnpPhysicsWorld::get_ground_tile_size);
	ClassDB::bind_method(D_METHOD("get_ground_tile_count"), &UnpPhysicsWorld::get_ground_tile_count);
	ClassDB::bind_method(D_METHOD("is_character_swimming", "handle"), &UnpPhysicsWorld::is_character_swimming);
	ClassDB::bind_method(D_METHOD("add_static_box", "position", "half_extents"), &UnpPhysicsWorld::add_static_box);
	ClassDB::bind_method(D_METHOD("add_static_hull", "position", "points"), &UnpPhysicsWorld::add_static_hull);
	ClassDB::bind_method(D_METHOD("add_static_pieces", "frame", "pieces", "key"), &UnpPhysicsWorld::add_static_pieces, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("cast_rays", "from", "way"), &UnpPhysicsWorld::cast_rays);
	ClassDB::bind_method(D_METHOD("raycast", "from", "to", "ignore_body_id"), &UnpPhysicsWorld::raycast, DEFVAL(-1));
	ClassDB::bind_method(D_METHOD("apply_wind", "wind_velocity", "drag_scale"), &UnpPhysicsWorld::apply_wind, DEFVAL(1.0f));
	ClassDB::bind_method(D_METHOD("apply_weather", "weather", "moment", "drag_scale"), &UnpPhysicsWorld::apply_weather);
	ClassDB::bind_method(D_METHOD("set_sea_state", "time", "storm", "heading_from", "heading_to", "turned"), &UnpPhysicsWorld::set_sea_state, DEFVAL(0), DEFVAL(0), DEFVAL(1.0));
	ClassDB::bind_method(D_METHOD("get_water_level", "position", "through_hulls"), &UnpPhysicsWorld::get_water_level, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("is_near_water", "middle", "radius"), &UnpPhysicsWorld::is_near_water);
	ClassDB::bind_method(D_METHOD("make_water_mover", "number", "middle", "axes", "half", "velocity"), &UnpPhysicsWorld::make_water_mover);
	ClassDB::bind_method(D_METHOD("get_surf_reach", "position"), &UnpPhysicsWorld::get_surf_reach);
	ClassDB::bind_method(D_METHOD("get_water", "position"), &UnpPhysicsWorld::get_water);
	ClassDB::bind_method(D_METHOD("set_arctic_rivers", "running"), &UnpPhysicsWorld::set_arctic_rivers);
	ClassDB::bind_static_method("UnpPhysicsWorld", D_METHOD("get_waves", "heading"), &UnpPhysicsWorld::get_waves, DEFVAL(0));
	ClassDB::bind_static_method("UnpPhysicsWorld", D_METHOD("get_wave_headings"), &UnpPhysicsWorld::get_wave_headings);
	ClassDB::bind_method(D_METHOD("apply_impulse", "body_id", "impulse"), &UnpPhysicsWorld::apply_impulse);
	ClassDB::bind_method(D_METHOD("create_character", "feet_position", "radius", "height"), &UnpPhysicsWorld::create_character,
			DEFVAL(0.175f), DEFVAL(1.68f));
	ClassDB::bind_method(D_METHOD("set_character_input", "handle", "horizontal_velocity", "jump", "rise", "crouch", "dive", "sprint"),
			&UnpPhysicsWorld::set_character_input, DEFVAL(false), DEFVAL(false), DEFVAL(false), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("leap_character", "handle", "height", "along"), &UnpPhysicsWorld::leap_character);
	ClassDB::bind_method(D_METHOD("get_character_held_back", "handle"), &UnpPhysicsWorld::get_character_held_back);
	ClassDB::bind_method(D_METHOD("is_character_cramped", "handle"), &UnpPhysicsWorld::is_character_cramped);
	ClassDB::bind_method(D_METHOD("set_character_body_up", "handle", "up"), &UnpPhysicsWorld::set_character_body_up);
	ClassDB::bind_method(D_METHOD("is_character_sliding", "handle"), &UnpPhysicsWorld::is_character_sliding);
	ClassDB::bind_method(D_METHOD("is_character_crouched", "handle"), &UnpPhysicsWorld::is_character_crouched);
	ClassDB::bind_method(D_METHOD("get_character_ground_repairs", "handle"), &UnpPhysicsWorld::get_character_ground_repairs);
	ClassDB::bind_method(D_METHOD("get_character_position", "handle"), &UnpPhysicsWorld::get_character_position);
	ClassDB::bind_method(D_METHOD("set_character_position", "handle", "feet_position"), &UnpPhysicsWorld::set_character_position);
	ClassDB::bind_method(D_METHOD("hold_character", "handle", "body_id", "feet", "up", "crouched"), &UnpPhysicsWorld::hold_character);
	ClassDB::bind_method(D_METHOD("let_go_character", "handle", "push"), &UnpPhysicsWorld::let_go_character, DEFVAL(Vector3()));
	ClassDB::bind_method(D_METHOD("is_character_held", "handle"), &UnpPhysicsWorld::is_character_held);
	ClassDB::bind_method(D_METHOD("get_character_carrier", "handle"), &UnpPhysicsWorld::get_character_carrier);
	ClassDB::bind_method(D_METHOD("character_fits", "handle", "feet", "up", "crouched"), &UnpPhysicsWorld::character_fits);
	ClassDB::bind_method(D_METHOD("get_character_velocity", "handle"), &UnpPhysicsWorld::get_character_velocity);
	ClassDB::bind_method(D_METHOD("is_character_on_ground", "handle"), &UnpPhysicsWorld::is_character_on_ground);
	ClassDB::bind_method(D_METHOD("set_simulating", "simulating"), &UnpPhysicsWorld::set_simulating);
	ClassDB::bind_method(D_METHOD("is_simulating"), &UnpPhysicsWorld::is_simulating);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "simulating"), "set_simulating", "is_simulating");
}

namespace {

constexpr double kFollowBeyond = 6000.0; // metres from the simulation's origin
constexpr double kOriginStep = 4096.0;

using unp::physics::to_jolt;
using unp::physics::to_planet;

unp::Vec3d to_vec3d(const Vector3 &v) { return { double(v.x), double(v.y), double(v.z) }; }
Vector3 to_godot(const unp::Vec3d &v) { return Vector3(float(v.x), float(v.y), float(v.z)); }
Vector3 to_godot(JPH::Vec3Arg v) { return Vector3(v.GetX(), v.GetY(), v.GetZ()); }
JPH::RVec3 to_exact(const Vector3 &v) { return to_jolt(to_vec3d(v)); }
Vector3 to_scene(JPH::RVec3Arg v) { return to_godot(to_planet(v)); }

unp::Chart nearby_chart(double x, double z) {
	return { std::round(x / kOriginStep) * kOriginStep, std::round(z / kOriginStep) * kOriginStep };
}

} // namespace

bool UnpPhysicsWorld::same_origin() const { return m_world->chart().x == m_scene.x && m_world->chart().z == m_scene.z; }

// Between the scene and the simulation, whose origins usually are the same.
#define UNP_IN(p) (same_origin() ? unp::physics::Move{ to_exact(p), JPH::Quat::sIdentity() } : unp::physics::move_between(m_scene, m_world->chart(), to_exact(p)))
#define UNP_OUT(p) (same_origin() ? unp::physics::Move{ (p), JPH::Quat::sIdentity() } : unp::physics::move_between(m_world->chart(), m_scene, (p)))

void UnpPhysicsWorld::ensure_world() {
	if (!m_world) {
		m_world = std::make_unique<unp::physics::PhysicsWorld>();
	}
}

void UnpPhysicsWorld::_ready() {
	if (Engine::get_singleton()->is_editor_hint()) {
		return; // never simulate inside the editor
	}
	ensure_world();
}

void UnpPhysicsWorld::_physics_process(double delta) {
	if (m_world && m_simulating) {
		follow_characters();
		std::vector<JPH::RVec3> watchers;
		for (const auto &c : m_characters) {
			c->update((float)delta);
			watchers.push_back(c->get_feet_position());
		}
		m_world->set_watchers(std::move(watchers));
		m_world->step((float)delta);
		for (const auto &c : m_characters) { // the held ones go with what holds them
			c->after_step();
		}
	}
}

// Keeps the simulation's origin near the first character. (Multiplayer: other players are simulated on
// their own machines, see SharedWorld.)
void UnpPhysicsWorld::follow_characters() {
	if (m_characters.empty()) {
		return;
	}
	const unp::Chart old = m_world->chart();
	const unp::Place place = old.place(to_planet(m_characters[0]->get_feet_position()));
	if (std::hypot(place.x - old.x, place.z - old.z) < kFollowBeyond) {
		return;
	}
	const unp::Chart next = nearby_chart(place.x, place.z);
	m_world->set_chart(next, m_map_side);
	for (const auto &c : m_characters) {
		c->change_chart(old, next);
	}
}

void UnpPhysicsWorld::create_ground(const Vector3 &half_extents) {
	ensure_world();
	m_world->create_static_box(JPH::RVec3(0, -half_extents.y, 0), to_jolt_vec3(half_extents));
	m_world->optimize_broad_phase();
}

int64_t UnpPhysicsWorld::spawn_box(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation) {
	ensure_world();
	const unp::physics::Move in = UNP_IN(position);
	const JPH::BodyID id = m_world->create_dynamic_box(in.position, to_jolt_vec3(half_extents), (in.turn * to_jolt_quat(rotation)).Normalized());
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}

Transform3D UnpPhysicsWorld::get_body_transform(int64_t body_id) const {
	if (!m_world || body_id < 0) {
		return Transform3D();
	}
	const JPH::BodyID id((JPH::uint32)body_id);
	const unp::physics::Move out = UNP_OUT(m_world->get_position(id));
	return Transform3D(Basis(to_godot(out.turn * m_world->get_rotation(id))), to_scene(out.position));
}

void UnpPhysicsWorld::sync_multimesh(const Ref<MultiMesh> &multimesh, const PackedInt64Array &body_ids,
		const Vector3 &camera, float max_distance) const {
	if (!m_world || multimesh.is_null()) {
		return;
	}
	const int64_t count = body_ids.size();
	const int32_t capacity = multimesh->get_instance_count();
	if (count > capacity || count * 4 < capacity) {
		// Growing in steps: every resize throws the GPU buffer away.
		multimesh->set_instance_count(int32_t(count + count / 2));
	}
	if (count == 0) {
		multimesh->set_visible_instance_count(0);
		return;
	}
	// Godot's TRANSFORM_3D buffer layout: 12 floats per instance, the 3x4 matrix row by row
	// (basis.x.r, basis.y.r, basis.z.r, origin.r) for r = x, y, z.
	PackedFloat32Array buffer;
	buffer.resize(int64_t(multimesh->get_instance_count()) * 12);
	float *out = buffer.ptrw();
	const int64_t *ids = body_ids.ptr();
	int32_t visible = 0;
	const bool same = same_origin();
	for (int64_t i = 0; i < count; ++i) {
		const JPH::RMat44 m = m_world->get_world_transform(JPH::BodyID((JPH::uint32)ids[i]));
		JPH::Mat44 turn = JPH::Mat44::sIdentity();
		Vector3 at;
		if (same) {
			at = to_scene(m.GetTranslation());
		} else {
			const unp::physics::Move moved = UNP_OUT(m.GetTranslation());
			at = to_scene(moved.position);
			turn = JPH::Mat44::sRotation(moved.turn);
		}
		if (max_distance > 0.0f && at.distance_squared_to(camera) > max_distance * max_distance) {
			continue;
		}
		const JPH::Vec3 axes[3] = { turn.Multiply3x3(m.GetColumn3(0)), turn.Multiply3x3(m.GetColumn3(1)), turn.Multiply3x3(m.GetColumn3(2)) };
		float *row = out + int64_t(visible++) * 12;
		for (int r = 0; r < 3; ++r) {
			row[r * 4 + 0] = axes[0][r];
			row[r * 4 + 1] = axes[1][r];
			row[r * 4 + 2] = axes[2][r];
			row[r * 4 + 3] = float(at[r]);
		}
	}
	multimesh->set_buffer(buffer);
	multimesh->set_visible_instance_count(visible);
}

namespace {
JPH::BodyID to_body_id(int64_t id) {
	return id < 0 ? JPH::BodyID() : JPH::BodyID((JPH::uint32)id);
}
int64_t from_body_id(const JPH::BodyID &id) {
	return id.IsInvalid() ? -1 : (int64_t)id.GetIndexAndSequenceNumber();
}
} // namespace

int64_t UnpPhysicsWorld::spawn_block(const Vector3 &position, const Vector3 &half_extents, const Quaternion &rotation,
		float density, float friction, float restitution) {
	ensure_world();
	const unp::physics::BodyMaterial material{ density, friction, restitution };
	const unp::physics::Move in = UNP_IN(position);
	return from_body_id(m_world->create_dynamic_box(in.position, to_jolt_vec3(half_extents),
			(in.turn * to_jolt_quat(rotation)).Normalized(), material));
}

Dictionary UnpPhysicsWorld::spawn_vehicle(const Ref<UnpBakedVehicle> &vehicle, const Transform3D &frame) {
	Dictionary out;
	ERR_FAIL_COND_V(vehicle.is_null(), out);
	ensure_world();
	const unp::physics::Move in = UNP_IN(frame.origin);
	const JPH::Quat turn = (in.turn * to_jolt_quat(frame.basis.get_rotation_quaternion())).Normalized();
	PackedInt64Array bodies;
	PackedInt32Array hinges;
	for (const UnpBakedVehicle::Body &part : vehicle->bodies()) {
		const JPH::BodyID id = part.ghost ? m_world->create_ghost(in.position, turn, part.mass, part.middle, part.half)
										  : m_world->create_hull(part.shape, in.position, turn, part.mass, 0.6f);
		int hinge = -1;
		if (!part.plan.main && !part.plan.loose && !id.IsInvalid()) {
			const auto join = [&](const unp::building::Point &at, const unp::building::Point &axis, float low, float high) {
				return m_world->create_hinge(to_body_id(bodies[part.plan.parent]), id, in.position + turn * JPH::Vec3(at.x, at.y, at.z), turn * JPH::Vec3(axis.x, axis.y, axis.z), low, high);
			};
			if (part.plan.kind == unp::building::Joint::kSlider) { // along its track, in metres
				const unp::building::Point &at = part.plan.hinge, &axis = part.plan.axis;
				hinge = m_world->create_slider(to_body_id(bodies[part.plan.parent]), id, in.position + turn * JPH::Vec3(at.x, at.y, at.z), turn * JPH::Vec3(axis.x, axis.y, axis.z), part.plan.low, part.plan.high);
			} else {
				hinge = join(part.plan.hinge, part.plan.axis, part.plan.low, part.plan.high);
			}
		}
		if (bodies.is_empty()) {
			m_world->set_dry_spaces(id, vehicle->dry());
		}
		bodies.push_back(from_body_id(id));
		hinges.push_back(hinge);
	}
	out["bodies"] = bodies;
	out["hinges"] = hinges;
	return out;
}

struct UnpPhysicsWorld::DriveOf {
	unp::building::DrivePlan plan;
	int drive = -1;
	std::vector<float> own_steering, own_brake; // NAN: as the rest
	// What it was told last: it is woken by anything new.
	double steering = 0, brake = 0;
	bool handbrake = false, forward = true, changed = true;
};

int UnpPhysicsWorld::create_drive(const Ref<UnpBakedVehicle> &vehicle, const PackedInt64Array &bodies, const Dictionary &settings) {
	ERR_FAIL_COND_V(vehicle.is_null() || !m_world || std::size_t(bodies.size()) != vehicle->bodies().size(), -1);
	if (vehicle->drive().empty()) {
		return -1;
	}
	auto made = std::make_unique<DriveOf>();
	made->plan = vehicle->drive();
	apply_settings(made->plan, settings);
	std::vector<JPH::BodyID> all;
	for (int64_t i = 0; i < bodies.size(); ++i) {
		if (is_body_valid(bodies[i])) {
			all.push_back(to_body_id(bodies[i]));
		}
	}
	const unp::vehicles::DriveSpec spec = unp::building::make_spec(made->plan);
	std::vector<int> low; // transfer cases that begin in their low range
	std::vector<unp::physics::WheelSetup> wheels;
	for (std::size_t i = 0; i < made->plan.wheels.size(); ++i) {
		const unp::building::DrivePlan::Wheel &from = made->plan.wheels[i];
		unp::physics::WheelSetup wheel;
		int body = from.body; // what has nothing solid goes with what it is on, in the same frame
		while (body > 0 && bodies[body] < 0) {
			body = vehicle->bodies()[std::size_t(body)].plan.parent;
		}
		wheel.body = to_body_id(bodies[body]);
		wheel.middle = JPH::Vec3(from.middle.x, from.middle.y, from.middle.z);
		wheel.forward = JPH::Vec3(from.forward.x, from.forward.y, from.forward.z);
		wheel.radius = spec.wheels[i].radius;
		wheel.width = from.width * 0.9f;
		wheel.stiffness = from.stiffness;
		wheel.damping = from.damping;
		wheel.height = from.height;
		wheel.roll = from.roll;
		wheel.tire = from.tire;
		wheel.inflated = from.inflated;
		if (from.axle >= 0 || from.arm >= 0) {
			wheel.travel = from.travel;
			wheel.partner = from.partner;
		}
		wheels.push_back(wheel);
	}
	for (std::size_t i = 0; i < made->plan.transfers.size(); ++i) {
		if (made->plan.transfers[i].range) {
			low.push_back(int(made->plan.gearboxes.size() + i));
		}
	}
	made->own_steering.assign(wheels.size(), NAN);
	made->own_brake.assign(wheels.size(), NAN);
	made->drive = m_world->create_drive(spec, wheels, all);
	if (made->drive < 0) {
		return -1;
	}
	for (const int box : low) {
		m_world->drive(made->drive)->train().set_gear(box, 1);
	}
	auto slot = std::find(m_drives.begin(), m_drives.end(), nullptr);
	if (slot == m_drives.end()) {
		slot = m_drives.insert(slot, nullptr);
	}
	*slot = std::move(made);
	return int(slot - m_drives.begin());
}

#define UNP_DRIVE(index, otherwise)                                                                                                    \
	DriveOf *of = (index) >= 0 && std::size_t(index) < m_drives.size() ? m_drives[std::size_t(index)].get() : nullptr;                \
	unp::physics::Drive *drive = of != nullptr && m_world ? m_world->drive(of->drive) : nullptr;                                      \
	if (drive == nullptr) {                                                                                                            \
		return otherwise;                                                                                                              \
	}

void UnpPhysicsWorld::set_drive_controls(int index, double steering, double brake, bool handbrake, bool forward) {
	UNP_DRIVE(index, )
	if (!of->changed && steering == of->steering && brake == of->brake && handbrake == of->handbrake && forward == of->forward) {
		return;
	}
	of->steering = steering;
	of->brake = brake;
	of->handbrake = handbrake;
	of->forward = forward;
	of->changed = false;
	drive->wake();
	const std::vector<float> angles = unp::building::steering(of->plan, float(steering));
	for (int i = 0; i < drive->wheel_count(); ++i) {
		const std::size_t w = std::size_t(i);
		drive->set_steering(i, std::isfinite(of->own_steering[w]) ? of->own_steering[w] : angles[w]);
		const float own = of->own_brake[w], strength = of->plan.wheels[w].brakes;
		drive->set_brake(i, (handbrake ? 1.0f : std::isfinite(own) ? own : float(brake)) * strength, handbrake);
	}
	drive->train().set_forward(forward);
}

void UnpPhysicsWorld::set_drive_engine(int index, int engine, double throttle, bool running) {
	UNP_DRIVE(index, )
	if (engine >= 0 && std::size_t(engine) < of->plan.engines.size()) {
		drive->train().set_engine(engine, float(throttle), running);
		if (running && throttle > 0.0) {
			drive->wake();
		}
	}
}

void UnpPhysicsWorld::set_drive_lock(int index, int differential, bool locked) {
	UNP_DRIVE(index, )
	if (differential >= 0 && std::size_t(differential) < of->plan.differentials.size() && !of->plan.differentials[std::size_t(differential)].blind && drive->train().spec().differentials[std::size_t(differential)].locked != locked) {
		drive->train().set_locked(differential, locked);
	}
}

void UnpPhysicsWorld::set_drive_gear(int index, int gearbox, int gear) {
	UNP_DRIVE(index, )
	if (gearbox >= 0 && std::size_t(gearbox) < of->plan.gearboxes.size()) {
		drive->train().set_gear(gearbox, gear);
	}
}

void UnpPhysicsWorld::set_drive_transfer(int index, int transfer, bool locked, bool low) {
	UNP_DRIVE(index, )
	if (transfer < 0 || std::size_t(transfer) >= of->plan.transfers.size()) {
		return;
	}
	const int box = int(of->plan.gearboxes.size()) + transfer, differential = int(of->plan.differentials.size()) + transfer;
	drive->train().set_gear(box, low ? 1 : 2);
	const bool fast = locked || of->plan.transfers[std::size_t(transfer)].blind;
	if (drive->train().spec().differentials[std::size_t(differential)].locked != fast) {
		drive->train().set_locked(differential, fast);
	}
}

bool UnpPhysicsWorld::is_drive_low(int index, int transfer) const {
	UNP_DRIVE(index, false)
	return transfer >= 0 && std::size_t(transfer) < of->plan.transfers.size() && drive->train().ratio(int(of->plan.gearboxes.size()) + transfer) > 1.0f;
}

void UnpPhysicsWorld::set_drive_wheel(int index, int wheel, double steering, double brake) {
	UNP_DRIVE(index, )
	(void)drive;
	const auto put = [of](float &to, float value) {
		of->changed = of->changed || !(to == value || (std::isnan(to) && std::isnan(value)));
		to = value;
	};
	if (wheel >= 0 && std::size_t(wheel) < of->own_steering.size()) {
		put(of->own_steering[std::size_t(wheel)], float(steering));
		put(of->own_brake[std::size_t(wheel)], float(brake));
	}
}

PackedFloat32Array UnpPhysicsWorld::get_drive_wheels(int index) const {
	PackedFloat32Array out;
	UNP_DRIVE(index, out)
	for (int i = 0; i < drive->wheel_count(); ++i) {
		const unp::physics::Drive::WheelState now = drive->state(i);
		const float loose = now.ground.sand + now.ground.snow + now.ground.mud;
		for (const float number : { now.drop, now.steering, now.angle, now.speed, now.slip, now.load, now.on_ground ? 1.0f : 0.0f, now.grip, now.ground.hard + now.ground.ice, loose }) {
			out.push_back(number);
		}
	}
	return out;
}

PackedFloat32Array UnpPhysicsWorld::get_drive_engines(int index) const {
	PackedFloat32Array out;
	UNP_DRIVE(index, out)
	for (std::size_t i = 0; i < of->plan.engines.size(); ++i) {
		out.push_back(drive->train().engine_rpm(int(i)));
		out.push_back(drive->train().engine_load(int(i)));
	}
	return out;
}

int UnpPhysicsWorld::get_drive_gear(int index, int gearbox) const {
	UNP_DRIVE(index, 0)
	return gearbox >= 0 && std::size_t(gearbox) < of->plan.gearboxes.size() ? drive->train().gear(gearbox) : 0;
}
#undef UNP_DRIVE

void UnpPhysicsWorld::set_hinge_drive(int hinge, bool spin, double value, double speed, double torque) {
	if (m_world) {
		m_world->set_hinge_drive(hinge, spin, float(value), float(speed), float(torque));
	}
}

double UnpPhysicsWorld::get_hinge_angle(int hinge) const { return m_world ? double(m_world->hinge_angle(hinge)) : 0.0; }

bool UnpPhysicsWorld::is_box_touched(const Transform3D &frame, const Vector3 &half_extents) const {
	if (!m_world) {
		return false;
	}
	const unp::physics::Move in = UNP_IN(frame.origin);
	return m_world->is_touched(in.position, (in.turn * to_jolt_quat(frame.basis.get_rotation_quaternion())).Normalized(), to_jolt_vec3(half_extents));
}

bool UnpPhysicsWorld::is_box_free(const Transform3D &frame, const Vector3 &half_extents) const {
	if (!m_world) {
		return true;
	}
	const unp::physics::Move in = UNP_IN(frame.origin);
	const JPH::RVec3 at = in.position;
	const JPH::Quat level = (in.turn * to_jolt_quat(frame.basis.get_rotation_quaternion())).Normalized();
	const JPH::Vec3 half = to_jolt_vec3(half_extents);
	for (const auto &c : m_characters) {
		const JPH::Vec3 from = level.Conjugated() * JPH::Vec3(c->get_feet_position() - at);
		if (std::fabs(from.GetX()) < half.GetX() + 0.4f && std::fabs(from.GetZ()) < half.GetZ() + 0.4f && from.GetY() < half.GetY() && from.GetY() > -half.GetY() - 1.7f) {
			return false;
		}
	}
	return m_world->is_free(at, level, half);
}

void UnpPhysicsWorld::remove_body(int64_t body_id) {
	if (m_world && body_id >= 0) {
		m_world->remove_body(to_body_id(body_id));
		for (std::unique_ptr<DriveOf> &one : m_drives) {
			if (one && m_world->drive(one->drive) == nullptr) {
				one.reset();
			}
		}
	}
}

bool UnpPhysicsWorld::is_body_valid(int64_t body_id) const {
	return m_world && body_id >= 0 && m_world->is_valid(to_body_id(body_id));
}

PackedFloat64Array UnpPhysicsWorld::get_body_place(int64_t body_id) const {
	PackedFloat64Array out;
	out.resize(7);
	out.set(6, 1.0);
	if (is_body_valid(body_id)) {
		const JPH::RVec3 at = m_world->get_position(to_body_id(body_id));
		const unp::Place place = m_world->chart().place(to_planet(at));
		const JPH::Quat turn = (unp::physics::upright_at(at).Conjugated() * m_world->get_rotation(to_body_id(body_id))).Normalized();
		out.set(0, place.x);
		out.set(1, place.altitude);
		out.set(2, place.z);
		out.set(3, turn.GetX());
		out.set(4, turn.GetY());
		out.set(5, turn.GetZ());
		out.set(6, turn.GetW());
	}
	return out;
}

namespace {
// Position and rotation in the simulation, and what turns directions there. False if it is no place.
bool read_place(const unp::Chart &chart, double map_side, const PackedFloat64Array &place, JPH::RVec3 &at, JPH::Quat &turn, JPH::Quat &frame) {
	ERR_FAIL_COND_V_MSG(place.size() != 7, false, "Expected x, altitude, z and a rotation.");
	double x = place[0];
	double z = place[2];
	const bool turned = map_side > 0.0 && unp::worldgen::nearest_copy(x, z, chart.x, chart.z, map_side);
	at = to_jolt(chart.position({ x, place[1], z }));
	frame = unp::physics::upright_at(at);
	if (turned) {
		frame = frame * JPH::Quat(0, 1, 0, 0); // half way round
	}
	const JPH::Quat there = JPH::Quat(float(place[3]), float(place[4]), float(place[5]), float(place[6]));
	ERR_FAIL_COND_V_MSG(!(there.LengthSq() > 0.25f), false, "Not a rotation.");
	turn = (frame * there.Normalized()).Normalized();
	return true;
}
} // namespace

void UnpPhysicsWorld::set_body_place(int64_t body_id, const PackedFloat64Array &place, const Vector3 &velocity,
		const Vector3 &angular_velocity, bool awake) {
	JPH::RVec3 at;
	JPH::Quat turn, frame;
	if (is_body_valid(body_id) && read_place(m_world->chart(), m_map_side, place, at, turn, frame)) {
		m_world->set_body_state(to_body_id(body_id), at, turn, frame * to_jolt_vec3(velocity), frame * to_jolt_vec3(angular_velocity), awake);
	}
}

void UnpPhysicsWorld::set_vehicle_place(const PackedInt64Array &bodies, const PackedFloat64Array &place, const Vector3 &velocity,
		const Vector3 &angular_velocity, bool awake, double share) {
	JPH::RVec3 at;
	JPH::Quat turn, frame;
	if (bodies.is_empty() || !is_body_valid(bodies[0]) || !read_place(m_world->chart(), m_map_side, place, at, turn, frame)) {
		return;
	}
	const JPH::RVec3 from = m_world->get_position(to_body_id(bodies[0]));
	const JPH::Quat before = m_world->get_rotation(to_body_id(bodies[0]));
	if (share < 1.0) {
		at = from + (at - from) * share;
		turn = before.SLERP(turn, float(share)).Normalized();
	}
	const JPH::Quat moved = (turn * before.Conjugated()).Normalized();
	const JPH::Vec3 speed = frame * to_jolt_vec3(velocity), spin = frame * to_jolt_vec3(angular_velocity);
	for (const int64_t body : bodies) {
		if (is_body_valid(body)) {
			const JPH::Vec3 arm = moved * JPH::Vec3(m_world->get_position(to_body_id(body)) - from);
			m_world->set_body_state(to_body_id(body), at + arm, (moved * m_world->get_rotation(to_body_id(body))).Normalized(), speed + spin.Cross(arm), spin, awake);
		}
	}
}

PackedVector3Array UnpPhysicsWorld::get_body_motion(int64_t body_id) const {
	PackedVector3Array out;
	out.resize(2);
	if (is_body_valid(body_id)) {
		const JPH::BodyID id = to_body_id(body_id);
		JPH::Vec3 velocity, angular;
		m_world->system().GetBodyInterface().GetLinearAndAngularVelocity(id, velocity, angular);
		const JPH::Quat level = unp::physics::upright_at(m_world->get_position(id)).Conjugated();
		out.set(0, to_godot(level * velocity));
		out.set(1, to_godot(level * angular));
	}
	return out;
}

PackedInt64Array UnpPhysicsWorld::get_awake_bodies() const {
	PackedInt64Array out;
	if (m_world) {
		for (const JPH::BodyID &id : m_world->awake_bodies()) {
			out.push_back(from_body_id(id));
		}
	}
	return out;
}

int64_t UnpPhysicsWorld::add_static_box(const Vector3 &position, const Vector3 &half_extents) {
	ensure_world();
	const JPH::BodyID id = m_world->create_static_box(UNP_IN(position).position, to_jolt_vec3(half_extents));
	ERR_FAIL_COND_V_MSG(id.IsInvalid(), -1, "add_static_box: Jolt rejected the box.");
	return from_body_id(id);
}

int64_t UnpPhysicsWorld::add_static_hull(const Vector3 &position, const PackedVector3Array &points) {
	ensure_world();
	std::vector<JPH::Vec3> corners;
	corners.reserve(std::size_t(points.size()));
	for (const Vector3 &p : points) {
		corners.push_back(to_jolt_vec3(p));
	}
	const JPH::BodyID id = m_world->create_static_hull(UNP_IN(position).position, corners);
	ERR_FAIL_COND_V_MSG(id.IsInvalid(), -1, "add_static_hull: Jolt rejected the points.");
	return from_body_id(id);
}

int64_t UnpPhysicsWorld::add_static_pieces(const Transform3D &frame, const PackedVector3Array &pieces, int64_t key) {
	ensure_world();
	std::vector<std::vector<JPH::Vec3>> shapes;
	for (int64_t i = 0; i < pieces.size() && !m_world->has_pieces(key);) {
		const int64_t corners = int64_t(pieces[i].x);
		ERR_FAIL_COND_V_MSG(corners < 4 || i + corners >= pieces.size(), -1, "add_static_pieces: a piece without its corners.");
		std::vector<JPH::Vec3> &one = shapes.emplace_back();
		for (int64_t k = 1; k <= corners; ++k) {
			one.push_back(to_jolt_vec3(pieces[i + k]));
		}
		i += corners + 1;
	}
	const unp::physics::Move in = UNP_IN(frame.origin);
	const JPH::BodyID id = m_world->create_static_pieces(in.position, (in.turn * to_jolt_quat(frame.basis.get_rotation_quaternion())).Normalized(), shapes, key);
	ERR_FAIL_COND_V_MSG(id.IsInvalid(), -1, "add_static_pieces: Jolt rejected them.");
	return from_body_id(id);
}

void UnpPhysicsWorld::set_ground(const Ref<UnpWorldSurface> &surface, bool sea) {
	ERR_FAIL_COND_MSG(surface.is_null() || !surface->is_created(), "set_ground: the surface isn't created.");
	ensure_world();
	m_ground = surface->surface();
	m_map_side = surface->surface()->size();
	m_corners.clear();
	m_world->set_ground(m_ground, sea);
	m_surface = surface;
	refresh_clearings();
}

void UnpPhysicsWorld::refresh_clearings() {
	if (m_world && m_world->ground() && m_surface.is_valid()) {
		m_world->ground()->set_taken([surface = m_surface](double x, double z) {
			return std::any_of(surface->clearings().begin(), surface->clearings().end(), [&](const unp::worldgen::Clearing &area) { return area.holds(x, z); });
		});
	}
}

void UnpPhysicsWorld::set_ground_wetness(double wet) {
	ensure_world();
	m_world->set_wetness(float(std::clamp(wet, 0.0, 1.0)));
}

double UnpPhysicsWorld::get_ground_height(const Vector3 &position) const {
	const unp::Place place = m_scene.place(to_vec3d(position));
	return m_ground ? double(m_ground->height(place.x, place.z)) : 0.0;
}

Transform3D UnpPhysicsWorld::set_origin(int64_t x, int64_t z, const Vector3 &around) {
	const unp::Chart next{ double(x), double(z) };
	const unp::physics::Move move = unp::physics::move_between(m_scene, next, to_exact(around));
	const Basis turn(to_godot(move.turn));
	m_scene = next;
	if (m_world && m_characters.empty()) {
		m_world->set_chart(next, m_map_side); // nobody to follow yet
	}
	return Transform3D(turn, to_scene(move.position) - turn.xform(around));
}

double UnpPhysicsWorld::get_altitude(const Vector3 &position) const { return m_scene.place(to_vec3d(position)).altitude; }

double UnpPhysicsWorld::get_height_above_ground(const Vector3 &position) const {
	return get_altitude(position) - get_ground_height(position);
}

Vector3 UnpPhysicsWorld::put_on_ground(const Vector3 &position, double height) const {
	unp::Place place = m_scene.place(to_vec3d(position));
	const double ground = m_ground ? double(m_ground->height(place.x, place.z)) : 0.0;
	place.altitude = (m_world && m_world->ground() ? m_world->ground()->top_at(place.x, place.z, ground) : ground) + height;
	return to_godot(m_scene.position(place));
}

PackedVector4Array UnpPhysicsWorld::find_ground(const PackedVector3Array &places, int most) const {
	PackedVector4Array out;
	out.resize(places.size());
	out.fill(Vector4(0.0f, 0.0f, 0.0f, -1.0f));
	if (!m_ground) {
		return out;
	}
	constexpr double kStep = unp::kGroundCell;
	constexpr std::size_t kMost = 20000;
	if (m_corners.size() > kMost) {
		m_corners.clear();
	}
	Vector4 *row = out.ptrw();
	for (int64_t i = 0; i < places.size(); ++i) {
		unp::Place place = m_scene.place(to_vec3d(places[i]));
		const double x = std::floor(place.x / kStep), z = std::floor(place.z / kStep);
		Corner corners[4];
		bool known = true;
		for (int k = 0; k < 4 && known; ++k) {
			const double cx = x + (k & 1), cz = z + (k >> 1);
			const std::uint64_t key = std::uint64_t(std::int64_t(cx)) << 32 | (std::uint64_t(std::int64_t(cz)) & 0xffffffff);
			auto found = m_corners.find(key);
			if (found == m_corners.end()) {
				if (most-- <= 0) {
					known = false;
					break;
				}
				const float height = float(m_ground->height(cx * kStep, cz * kStep));
				unp::physics::PhysicsWorld::Water water;
				const bool wet = m_world && m_world->water_at({ cx * kStep, double(height), cz * kStep }, water) && water.level > double(height) - 2.0; // waves
				found = m_corners.insert({ key, { height, wet } }).first;
			}
			corners[k] = found->second;
		}
		if (!known) {
			continue;
		}
		const float u = float(place.x / kStep - x), v = float(place.z / kStep - z);
		const float heights[4] = { corners[0].height, corners[1].height, corners[2].height, corners[3].height };
		place.altitude = double(unp::GroundSource::on_triangles(heights, u, v));
		const Vector3 at = to_godot(m_scene.position(place));
		row[i] = Vector4(at.x, at.y, at.z, corners[0].wet || corners[1].wet || corners[2].wet || corners[3].wet ? 1.0f : 0.0f);
	}
	return out;
}

Vector3 UnpPhysicsWorld::move_over_ground(const Vector3 &position, const Vector3 &movement) const {
	unp::Place place = m_scene.place(to_vec3d(position));
	const double scale = unp::kPlanetRadius / (unp::kPlanetRadius + std::max(place.altitude, -1000.0));
	place.x += double(movement.x) * scale;
	place.z += double(movement.z) * scale;
	place.altitude += double(movement.y);
	return to_godot(m_scene.position(place));
}

Basis UnpPhysicsWorld::get_upright(const Vector3 &position) const {
	return Basis(to_godot(unp::physics::upright_at(to_exact(position))));
}

PackedFloat64Array UnpPhysicsWorld::to_world(const Vector3 &position) const {
	const unp::Place place = m_scene.place(to_vec3d(position));
	PackedFloat64Array out;
	out.push_back(place.x);
	out.push_back(place.altitude);
	out.push_back(place.z);
	return out;
}

Vector3 UnpPhysicsWorld::from_world(double x, double altitude, double z) const {
	return to_godot(m_scene.position({ x, altitude, z }));
}

Transform3D UnpPhysicsWorld::frame_at(double x, double altitude, double z) const {
	const bool turned = m_map_side > 0.0 && unp::worldgen::nearest_copy(x, z, m_scene.x, m_scene.z, m_map_side);
	const Vector3 at = from_world(x, altitude, z);
	Basis frame = get_upright(at);
	if (turned) {
		frame = frame * Basis(Vector3(0, 1, 0), real_t(3.14159265358979)); // half way round
	}
	return Transform3D(frame, at);
}

Quaternion UnpPhysicsWorld::to_world_rotation(const Vector3 &position, const Quaternion &rotation) const {
	return to_godot((unp::physics::upright_at(to_exact(position)).Conjugated() * to_jolt_quat(rotation)).Normalized());
}

Quaternion UnpPhysicsWorld::from_world_rotation(const Vector3 &position, const Quaternion &rotation) const {
	return to_godot((unp::physics::upright_at(to_exact(position)) * to_jolt_quat(rotation)).Normalized());
}

PackedVector4Array UnpPhysicsWorld::get_moving(const Vector3 &around, double distance, int most) const {
	PackedVector4Array out;
	if (!m_world) {
		return out;
	}
	struct Thing {
		double distance;
		Vector4 sphere;
	};
	std::vector<Thing> things;
	const auto add = [&](JPH::RVec3Arg position, float radius) {
		const Vector3 at = to_scene(UNP_OUT(position).position);
		const double away = double(at.distance_to(around));
		if (away < distance) {
			things.push_back({ away, Vector4(at.x, at.y, at.z, radius) });
		}
	};
	for (const auto &c : m_characters) {
		add(c->get_feet_position(), c->settings().radius);
	}
	for (const unp::physics::PhysicsWorld::Moving &body : m_world->moving()) {
		add(body.position, body.radius);
	}
	std::sort(things.begin(), things.end(), [](const Thing &a, const Thing &b) { return a.distance < b.distance; });
	for (std::size_t i = 0; i < things.size() && int(i) < most; ++i) {
		out.push_back(things[i].sphere);
	}
	return out;
}

// Its kMoverNumbers numbers.
static void put_mover(const unp::physics::WaterMover &m, double number, double *to) {
	const JPH::Quat level = unp::physics::upright_at(m.middle).Conjugated(); // to the map's east, up and south
	const JPH::Vec3 along = level * m.along, velocity = level * m.velocity;
	for (const double one : { number, m.x, m.z, m.level, m.above, double(m.half_high), double(along.GetX()), double(along.GetZ()), double(m.half_along),
				 double(m.half_across), double(velocity.GetX()), double(velocity.GetY()), double(velocity.GetZ()), double(m.flow.GetX()), double(m.flow.GetZ()) }) {
		*to++ = one;
	}
}

PackedFloat64Array UnpPhysicsWorld::get_water_movers(const Vector3 &around, double distance, int most) const {
	PackedFloat64Array out;
	if (!m_world) {
		return out;
	}
	const JPH::RVec3 middle = UNP_IN(around).position;
	std::vector<unp::physics::WaterMover> movers = m_world->water_movers(middle, distance);
	// Those that show most first: large ones, and near ones.
	const auto shows = [&](const unp::physics::WaterMover &m) { return double(m.half_along + m.half_across) / (4.0 + double((m.middle - middle).Length())); };
	std::sort(movers.begin(), movers.end(), [&](const auto &a, const auto &b) { return shows(a) > shows(b); });
	movers.resize(std::min(movers.size(), std::size_t(std::max(most, 0))));
	out.resize(int64_t(movers.size()) * kMoverNumbers);
	double *to = out.ptrw();
	for (const unp::physics::WaterMover &m : movers) {
		put_mover(m, double(m.id), to);
		to += kMoverNumbers;
	}
	return out;
}

PackedFloat64Array UnpPhysicsWorld::make_water_mover(int64_t number, const Vector3 &middle, const Basis &axes, const Vector3 &half, const Vector3 &velocity) const {
	PackedFloat64Array out;
	if (!m_world) {
		return out;
	}
	const unp::physics::Move in = UNP_IN(middle);
	unp::physics::WaterMover mover;
	mover.middle = in.position;
	const auto axis = [&](int i) { return in.turn * to_jolt_vec3(axes.get_column(i).normalized()); };
	mover.set_box({ axis(0), axis(1), axis(2) }, { float(half.x), float(half.y), float(half.z) }, unp::physics::up_at(in.position));
	mover.velocity = in.turn * to_jolt_vec3(velocity);
	if (m_world->find_water(mover)) {
		out.resize(kMoverNumbers);
		put_mover(mover, double(number), out.ptrw());
	}
	return out;
}

PackedVector4Array UnpPhysicsWorld::get_paths(double seconds, int most) const {
	PackedVector4Array out;
	if (!m_world) {
		return out;
	}
	struct Path {
		double distance;
		Vector4 from, way;
	};
	std::vector<Path> paths;
	Vector3 first;
	const auto add = [&](JPH::RVec3Arg position, float radius, JPH::Vec3Arg velocity) {
		const unp::physics::Move moved = UNP_OUT(position);
		const Vector3 at = to_scene(moved.position);
		const Vector3 way = to_godot(moved.turn * velocity) * real_t(seconds);
		first = paths.empty() ? at : first;
		paths.push_back({ double(at.distance_to(first)), Vector4(at.x, at.y, at.z, radius), Vector4(way.x, way.y, way.z, 0.0f) });
	};
	for (const auto &c : m_characters) {
		add(c->get_feet_position(), c->settings().radius, c->get_velocity());
	}
	for (const unp::physics::PhysicsWorld::Moving &body : m_world->moving()) {
		add(body.position, body.radius, body.velocity);
	}
	std::stable_sort(paths.begin(), paths.end(), [](const Path &a, const Path &b) { return a.distance < b.distance; });
	for (std::size_t i = 0; i < paths.size() && int(i) < most; ++i) {
		out.push_back(paths[i].from);
		out.push_back(paths[i].way);
	}
	return out;
}

double UnpPhysicsWorld::get_distance_to_paths(const Vector3 &position, double seconds) const {
	const PackedVector4Array paths = get_paths(seconds, INT32_MAX);
	double best = 1e12;
	for (int64_t i = 0; i + 1 < paths.size(); i += 2) {
		const Vector3 from(paths[i].x, paths[i].y, paths[i].z);
		const Vector3 way(paths[i + 1].x, paths[i + 1].y, paths[i + 1].z);
		const real_t length = way.length_squared();
		const real_t share = length > 1e-6f ? std::clamp((position - from).dot(way) / length, real_t(0), real_t(1)) : real_t(0);
		best = std::min(best, double(position.distance_to(from + way * share)) - double(paths[i].w));
	}
	return best;
}

PackedVector2Array UnpPhysicsWorld::get_ground_tiles() const {
	PackedVector2Array out;
	if (m_world && m_world->ground()) {
		for (const auto &[x, z] : m_world->ground()->tile_corners()) {
			out.push_back(Vector2(float(x - m_scene.x), float(z - m_scene.z)));
		}
	}
	return out;
}

PackedVector3Array UnpPhysicsWorld::get_solid_rocks() const {
	PackedVector3Array out;
	if (m_world && m_world->ground()) {
		for (const unp::GroundRock &rock : m_world->ground()->solid_rocks()) {
			for (std::size_t t = 0; t + 2 < rock.triangles.size(); t += 3) {
				for (const std::size_t k : { t, t + 2, t + 1 }) { // Godot's front faces are clockwise
					const float *p = &rock.points[std::size_t(rock.triangles[k]) * 3];
					out.push_back(to_godot(m_scene.position({ rock.x + double(p[0]), rock.altitude + double(p[1]), rock.z + double(p[2]) })));
				}
			}
		}
	}
	return out;
}

PackedFloat32Array UnpPhysicsWorld::cast_rays(const PackedVector3Array &from, const Vector3 &way) const {
	PackedFloat32Array out;
	if (!m_world) {
		return out;
	}
	out.resize(from.size() * 8);
	float *row = out.ptrw();
	const float length = float(way.length());
	const JPH::BodyLockInterface &locks = m_world->system().GetBodyLockInterface();
	for (int64_t i = 0; i < from.size(); ++i, row += 8) {
		std::fill(row, row + 8, 0.0f);
		row[0] = -1.0f;
		const unp::physics::Move in = UNP_IN(from[i]);
		const unp::physics::RayHit hit = m_world->cast_ray(in.position, in.turn * to_jolt_vec3(way), length);
		if (!hit.hit) {
			continue;
		}
		const unp::physics::Move back = UNP_OUT(hit.position);
		const Vector3 up = to_godot(back.turn * hit.normal);
		Vector3 moves;
		{
			JPH::BodyLockRead lock(locks, hit.body);
			if (lock.Succeeded() && !lock.GetBody().IsStatic()) {
				moves = to_godot(back.turn * lock.GetBody().GetPointVelocity(hit.position));
				row[7] = 1.0f;
			}
		}
		const float values[7] = { hit.distance / std::max(length, 1e-6f), float(up.x), float(up.y), float(up.z), float(moves.x), float(moves.y), float(moves.z) };
		std::copy(values, values + 7, row);
	}
	return out;
}

Dictionary UnpPhysicsWorld::raycast(const Vector3 &from, const Vector3 &to, int64_t ignore_body_id) const {
	Dictionary out;
	out["hit"] = false;
	if (!m_world) {
		return out;
	}
	const Vector3 delta = to - from;
	const unp::physics::Move in = UNP_IN(from);
	const unp::physics::RayHit hit = m_world->cast_ray(in.position, in.turn * to_jolt_vec3(delta),
			(float)delta.length(), to_body_id(ignore_body_id));
	if (!hit.hit) {
		return out;
	}
	out["hit"] = true;
	out["body_id"] = from_body_id(hit.body);
	const unp::physics::Move back = UNP_OUT(hit.position);
	out["position"] = to_scene(back.position);
	out["normal"] = to_godot(back.turn * hit.normal);
	out["distance"] = hit.distance;
	return out;
}

void UnpPhysicsWorld::apply_wind(const Vector3 &wind_velocity, float drag_scale) {
	if (m_world) {
		m_world->apply_wind(to_jolt_vec3(wind_velocity), drag_scale);
	}
}

void UnpPhysicsWorld::apply_weather(const Ref<UnpWeather> &weather, const PackedFloat64Array &moment, float drag_scale) {
	ERR_FAIL_COND_MSG(weather.is_null() || !weather->is_created(), "apply_weather: the weather isn't created.");
	if (!m_world) {
		return;
	}
	// It hardly changes within a hundred metres.
	constexpr double kSame = 128.0;
	std::map<std::pair<std::int64_t, std::int64_t>, unp::worldgen::WeatherSample> known;
	const unp::worldgen::WeatherMoment now = UnpWeather::to_moment(moment);
	m_world->apply_wind([&](const unp::Place &place) {
		const auto [found, fresh] = known.try_emplace({ std::int64_t(std::floor(place.x / kSame)), std::int64_t(std::floor(place.z / kSame)) });
		if (fresh) {
			found->second = weather->weather()->sample(place.x, place.z, now);
		}
		const float gust = unp::worldgen::Weather::gust(place.x, place.z, now.clock);
		return JPH::Vec3(found->second.wind_x * gust, 0.0f, found->second.wind_z * gust);
	},
			drag_scale);
}

void UnpPhysicsWorld::set_sea_state(double time, float storm, int heading_from, int heading_to, double turned) {
	ensure_world();
	m_world->set_sea_state(time, storm, unp::SeaHeading{ heading_from, heading_to, turned });
}

double UnpPhysicsWorld::get_water_level(const Vector3 &position, bool through_hulls) const {
	unp::physics::PhysicsWorld::Water water;
	const unp::Place place = m_scene.place(to_vec3d(position));
	return m_world && (through_hulls ? m_world->water_at(place, water) : m_world->wet_at(UNP_IN(position).position, place, water)) ? water.level : -1e6;
}

bool UnpPhysicsWorld::is_near_water(const Vector3 &middle, double radius) const {
	unp::physics::PhysicsWorld::Water water;
	const unp::Place place = m_scene.place(to_vec3d(middle));
	return m_world && m_world->water_at(place, water) && std::fabs(place.altitude - water.level) < radius + 3.0; // waves
}

double UnpPhysicsWorld::get_surf_reach(const Vector3 &position) const {
	return m_world ? m_world->surf_reach(m_scene.place(to_vec3d(position))) : -1.0;
}

Dictionary UnpPhysicsWorld::get_water(const Vector3 &position) const {
	using Water = unp::physics::PhysicsWorld::Water;
	Dictionary out;
	Water water;
	if (m_world && m_world->wet_at(UNP_IN(position).position, m_scene.place(to_vec3d(position)), water)) {
		out["level"] = water.level;
		out["flow"] = Vector2(water.flow.GetX(), water.flow.GetZ());
		out["muddy"] = water.muddy;
		out["kind"] = water.kind == Water::kSea ? StringName("sea") : water.kind == Water::kLake ? StringName("lake") : StringName("river");
	}
	return out;
}

void UnpPhysicsWorld::set_arctic_rivers(bool running) {
	ensure_world();
	m_world->set_arctic_rivers(running);
}

int UnpPhysicsWorld::get_wave_headings() { return unp::kHeadings; }

PackedVector4Array UnpPhysicsWorld::get_waves(int heading) {
	PackedVector4Array out;
	for (int i = 0; i < unp::kWaveCount; ++i) {
		const unp::Wave &w = unp::wave(heading, i);
		out.push_back(Vector4(w.x, w.z, w.speed, float(w.band) + w.height)); // band in the whole part, height < 1 in the rest
	}
	return out;
}

void UnpPhysicsWorld::apply_impulse(int64_t body_id, const Vector3 &impulse) {
	if (m_world && body_id >= 0) {
		m_world->apply_impulse(to_body_id(body_id), to_jolt_vec3(impulse));
	}
}

unp::physics::CharacterController *UnpPhysicsWorld::character(int64_t handle) const {
	if (handle < 0 || handle >= (int64_t)m_characters.size()) {
		return nullptr;
	}
	return m_characters[(size_t)handle].get();
}

int64_t UnpPhysicsWorld::create_character(const Vector3 &feet_position, float radius, float height) {
	ensure_world();
	unp::physics::CharacterSettings settings;
	settings.radius = radius;
	settings.height = height;
	m_characters.push_back(std::make_unique<unp::physics::CharacterController>(*m_world, UNP_IN(feet_position).position, settings));
	return (int64_t)m_characters.size() - 1;
}

// `horizontal_velocity`: along the ground where the character is (x east, z south there).
void UnpPhysicsWorld::set_character_input(int64_t handle, const Vector3 &horizontal_velocity, bool jump, bool rise, bool crouch, bool dive, bool sprint) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "set_character_input: invalid character handle.");
	c->set_input({ to_jolt_vec3(horizontal_velocity), jump, rise, crouch, dive, sprint });
}

// The next jump goes `height` metres up and keeps going `along` (as the velocity in
// set_character_input) at least that fast: over something low ahead.
void UnpPhysicsWorld::leap_character(int64_t handle, float height, const Vector3 &along) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "leap_character: invalid character handle.");
	c->leap(height, to_jolt_vec3(along));
}

// 0..1: how much of the way they walk something ahead takes from them (a wall: all).
float UnpPhysicsWorld::get_character_held_back(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, 0.0f, "get_character_held_back: invalid character handle.");
	return c->held_back();
}

// Swimming where there is no room to be upright.
bool UnpPhysicsWorld::is_character_cramped(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_cramped: invalid character handle.");
	return c->is_cramped();
}

// Swimming, the way the body's head points (in the character's frame, as the velocity): the
// capsule lies along it.
void UnpPhysicsWorld::set_character_body_up(int64_t handle, const Vector3 &up) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "set_character_body_up: invalid character handle.");
	c->set_body_up(to_jolt_vec3(up));
}

bool UnpPhysicsWorld::is_character_sliding(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_sliding: invalid character handle.");
	return c->is_sliding();
}

bool UnpPhysicsWorld::is_character_crouched(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_crouched: invalid character handle.");
	return c->is_crouched();
}

int64_t UnpPhysicsWorld::get_character_ground_repairs(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, 0, "get_character_ground_repairs: invalid character handle.");
	return c->ground_repairs();
}

Vector3 UnpPhysicsWorld::get_character_position(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, Vector3(), "get_character_position: invalid character handle.");
	return to_scene(UNP_OUT(c->get_feet_position()).position);
}

void UnpPhysicsWorld::set_character_position(int64_t handle, const Vector3 &feet_position) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "set_character_position: invalid character handle.");
	c->set_feet_position(UNP_IN(feet_position).position);
	follow_characters();
}

void UnpPhysicsWorld::hold_character(int64_t handle, int64_t body_id, const Vector3 &feet, const Vector3 &up, bool crouched) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "hold_character: invalid character handle.");
	if (body_id < 0) {
		const unp::physics::Move in = UNP_IN(feet);
		c->hold(JPH::BodyID(), in.position, in.turn * to_jolt_vec3(up), crouched);
	} else {
		c->hold(JPH::BodyID((JPH::uint32)body_id), JPH::RVec3(feet.x, feet.y, feet.z), to_jolt_vec3(up), crouched);
	}
}

void UnpPhysicsWorld::let_go_character(int64_t handle, const Vector3 &push) {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_MSG(c, "let_go_character: invalid character handle.");
	c->let_go(UNP_OUT(c->get_feet_position()).turn.Conjugated() * to_jolt_vec3(push)); // as get_character_velocity(), the other way
}

bool UnpPhysicsWorld::is_character_held(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_held: invalid character handle.");
	return c->is_held();
}

int64_t UnpPhysicsWorld::get_character_carrier(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, -1, "get_character_carrier: invalid character handle.");
	const JPH::BodyID body = c->get_carrier();
	return body.IsInvalid() ? -1 : int64_t(body.GetIndexAndSequenceNumber());
}

bool UnpPhysicsWorld::character_fits(int64_t handle, const Vector3 &feet, const Vector3 &up, bool crouched) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "character_fits: invalid character handle.");
	const unp::physics::Move in = UNP_IN(feet);
	return c->fits(in.position, in.turn * to_jolt_vec3(up), crouched);
}

Vector3 UnpPhysicsWorld::get_character_velocity(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, Vector3(), "get_character_velocity: invalid character handle.");
	return to_godot(UNP_OUT(c->get_feet_position()).turn * c->get_velocity());
}

// What the character stands on moves this fast where it stands (a vehicle's deck); zero otherwise.
Vector3 UnpPhysicsWorld::get_character_ground_velocity(int64_t handle) const {
	const auto *c = character(handle);
	return c ? to_godot(UNP_OUT(c->get_feet_position()).turn * c->get_ground_velocity()) : Vector3();
}

double UnpPhysicsWorld::get_character_ground_turn(int64_t handle) const {
	const auto *c = character(handle);
	return c ? double(c->get_ground_turn()) : 0.0;
}

bool UnpPhysicsWorld::is_character_on_ground(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_on_ground: invalid character handle.");
	return c->is_on_ground();
}

bool UnpPhysicsWorld::is_character_swimming(int64_t handle) const {
	unp::physics::CharacterController *c = character(handle);
	ERR_FAIL_NULL_V_MSG(c, false, "is_character_swimming: invalid character handle.");
	return c->is_swimming();
}

int UnpPhysicsWorld::get_ground_tile_count() const {
	return m_world && m_world->ground() ? int(m_world->ground()->tile_count()) : 0;
}

int UnpPhysicsWorld::get_ground_tile_size() const { return unp::physics::GroundCollision::kTileMeters; }

int UnpPhysicsWorld::get_body_count() const {
	return m_world ? (int)m_world->get_body_count() : 0;
}

int UnpPhysicsWorld::get_active_body_count() const {
	return m_world ? (int)m_world->get_active_body_count() : 0;
}

double UnpPhysicsWorld::get_last_step_ms() const {
	return m_world ? m_world->get_last_step_ms() : 0.0;
}

#undef UNP_IN
#undef UNP_OUT

} // namespace unp::gdext
