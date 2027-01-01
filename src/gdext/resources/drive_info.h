#pragma once
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>

#include "core/building/drive_plan.h"

namespace unp::gdext {

// The settings of a build's parts ({"x,y,z": {setting: value}}, as VehicleDesign has them) put into
// its plan: what isn't there, or isn't sound, stays as it is without one.
void apply_settings(unp::building::DrivePlan &plan, const godot::Dictionary &settings);
void apply_engine_settings(unp::building::DrivePlan::Engine &engine, const godot::Dictionary &settings); // (apply_settings() does)
godot::PackedInt32Array served_of(const unp::building::EnginePower &made);

// A plan for GDScript; `at` is always the cell of the part, places are metres in the build's frame:
// {cylinders, litres, power (W), torque (N m), top_speed (m/s), driven, steered, gears, forward, reach
//  (metres from what it turns about to the wheels that steer),
//  engines: [{sections: [cells], cylinders, litres, power, torque, limit, idle (rpm), weight, served: [cylinders
//   with a manifold for air, fuel, coolant, exhaust], liquid (how many are liquid-cooled), connected, body, middle}], gearboxes: [{at, gears}],
//  differentials: [{at, axle}],
//  wheels: [{at, body, middle, radius, box (its part's own radius), width, forward, axle, side, steers, driven}],
//  axles: [{at, body, left: [wheels at its -x end], right}], seats: [{at, body, hips, forward}],
//  problems: [{what: &"loose_engine" ..., at}]}
godot::Dictionary drive_info(const unp::building::DrivePlan &plan);

} // namespace unp::gdext
