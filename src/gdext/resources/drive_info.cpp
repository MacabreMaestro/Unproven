#include "gdext/resources/drive_info.h"

#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include <algorithm>
#include <cmath>
#include <string>

namespace unp::gdext {
using namespace godot;
using unp::building::Cell;
using unp::building::DrivePlan;
using unp::building::Point;

namespace {
Vector3 vec(const Point &p) { return Vector3(p.x, p.y, p.z); }
Vector3i cell(const Cell &c) { return Vector3i(c.x, c.y, c.z); }

class Settings {
public:
	Settings(const Dictionary &all, const Cell &at) {
		const Variant own = all.get(String::num_int64(at.x) + "," + String::num_int64(at.y) + "," + String::num_int64(at.z), Variant());
		if (own.get_type() == Variant::DICTIONARY) {
			m_own = own;
		}
	}
	float number(const char *name, float otherwise, float low, float high) const {
		const Variant value = m_own.get(StringName(name), Variant());
		if (value.get_type() != Variant::FLOAT && value.get_type() != Variant::INT) {
			return otherwise;
		}
		const double given = value;
		return std::isfinite(given) ? std::clamp(float(given), low, high) : otherwise;
	}
	bool flag(const char *name, bool otherwise = false) const {
		const Variant value = m_own.get(StringName(name), Variant());
		return value.get_type() == Variant::BOOL ? bool(value) : otherwise;
	}
	bool any(std::initializer_list<const char *> names) const {
		return std::any_of(names.begin(), names.end(), [&](const char *name) { return m_own.has(StringName(name)); });
	}
	// 1 at 50, half at 0, twice at 100.
	float twice(const char *name) const { return std::pow(2.0f, (number(name, 50.0f, 0.0f, 100.0f) - 50.0f) / 50.0f); }

private:
	Dictionary m_own;
};

const char *name_of(DrivePlan::Trouble what) {
	switch (what) {
		case DrivePlan::Trouble::kLooseEngine: return "loose_engine";
		case DrivePlan::Trouble::kNoCylinders: return "no_cylinders";
		case DrivePlan::Trouble::kNoPower: return "no_power";
		case DrivePlan::Trouble::kTurnedRound: return "turned_round";
		case DrivePlan::Trouble::kFlatWheel: return "flat_wheel";
		case DrivePlan::Trouble::kTiltedAxle: return "tilted_axle";
		case DrivePlan::Trouble::kNoWheels: return "no_wheels";
		case DrivePlan::Trouble::kNoGearbox: return "no_gearbox";
		case DrivePlan::Trouble::kUnevenGears: return "uneven_gears";
		case DrivePlan::Trouble::kWeakGearbox: return "weak_gearbox";
		case DrivePlan::Trouble::kNoSeat: return "no_seat";
	}
	return "";
}
} // namespace

PackedInt32Array served_of(const unp::building::EnginePower &made) {
	PackedInt32Array out;
	for (const int one : made.served) {
		out.push_back(one);
	}
	return out;
}

void apply_engine_settings(DrivePlan::Engine &engine, const Dictionary &settings) {
	for (const Cell &at : engine.sections) { // they share their settings: those of the first that has any
		const Settings own(settings, at);
		if (own.any({ "power", "revs", "idle", "flywheel" })) {
			engine.power = 0.01f * own.number("power", 100.0f, 20.0f, 100.0f);
			engine.revs = 0.01f * own.number("revs", 100.0f, 50.0f, 100.0f);
			engine.idle = 0.01f * own.number("idle", 100.0f, 70.0f, 200.0f);
			engine.flywheel = own.twice("flywheel");
			return;
		}
	}
}

void apply_settings(DrivePlan &plan, const Dictionary &settings) {
	for (DrivePlan::Engine &engine : plan.engines) {
		apply_engine_settings(engine, settings);
	}
	for (DrivePlan::Gearbox &box : plan.gearboxes) {
		const Settings own(settings, box.at);
		box.lowest = own.number("low", box.lowest, 1.0f, 12.0f);
		box.highest = std::min(own.number("high", box.highest, 0.5f, 3.0f), box.lowest);
		box.kind = unp::vehicles::Shift(int(std::lround(own.number("gear_kind", 0.0f, 0.0f, 2.0f)))); // as the settings list them
		box.gears = std::min(int(std::lround(own.number("gears", 8.0f, 1.0f, 8.0f))), box.most);
		for (int g = 0; g < 8; ++g) {
			box.own[g] = own.number(("gear_" + std::to_string(g + 1)).c_str(), 0.0f, 0.0f, 12.0f);
			box.own[g] = box.own[g] > 0.0f ? std::max(box.own[g], 0.3f) : 0.0f;
		}
	}
	for (DrivePlan::Transfer &one : plan.transfers) {
		const Settings own(settings, one.at);
		one.low = own.number("low_range", one.low, 1.0f, 5.0f);
		one.locked = own.flag("lock");
		one.range = own.flag("range");
	}
	for (DrivePlan::Differential &diff : plan.differentials) {
		const Settings own(settings, diff.at);
		diff.ratio = own.number("ratio", diff.ratio, 1.0f, 20.0f);
		diff.locked = own.flag("lock");
	}
	for (DrivePlan::Wheel &wheel : plan.wheels) {
		const Settings own(settings, wheel.at);
		wheel.fill = 0.01f * own.number("diameter", 100.0f * wheel.fill, 70.0f, 100.0f);
		wheel.steer = DrivePlan::Steer(int(std::lround(own.number("steering", 0.0f, 0.0f, 3.0f))));
		wheel.most_steer = own.number("steer_most", 30.0f, 5.0f, 45.0f) * 0.01745329f;
		if (!own.flag("powered", true)) {
			wheel.node = -1;
		}
		wheel.tire = unp::vehicles::Tire(int(std::lround(own.number("tire", 0.0f, 0.0f, float(unp::vehicles::kTires - 1)))));
		wheel.inflated = own.twice("pressure");
		wheel.brakes = 0.01f * own.number("brakes", 100.0f, 0.0f, 100.0f);
		if (wheel.axle >= 0 || wheel.arm >= 0) {
			const Settings springs(settings, wheel.axle >= 0 ? plan.axles[std::size_t(wheel.axle)].at : plan.arms[std::size_t(wheel.arm)].at);
			wheel.travel = 0.01f * springs.number("travel", 100.0f * DrivePlan::kSpringTravel, 4.0f, 30.0f);
			wheel.stiffness = springs.twice("stiffness");
			wheel.damping = springs.twice("damping");
			wheel.height = 0.01f * springs.number("height", 0.0f, -8.0f, 12.0f);
			wheel.roll = springs.number("anti_roll", 50.0f, 0.0f, 100.0f) / 50.0f;
		}
	}
	unp::building::check(plan);
}

Dictionary drive_info(const DrivePlan &plan) {
	const unp::building::DriveSummary sum = unp::building::summarize(plan);
	const unp::vehicles::DriveSpec spec = unp::building::make_spec(plan);
	const std::vector<bool> steers = unp::building::steered(plan);
	Dictionary out;
	out["cylinders"] = sum.cylinders;
	out["litres"] = sum.litres;
	out["power"] = sum.power;
	out["torque"] = sum.torque;
	out["top_speed"] = sum.top_speed;
	out["driven"] = sum.driven;
	out["steered"] = sum.steered;
	out["gears"] = sum.gears;
	out["stepless"] = sum.stepless;
	out["forward"] = vec(plan.forward);
	out["reach"] = unp::building::steering_reach(plan);
	float most_steer = 0.0f; // of any wheel that steers
	for (std::size_t i = 0; i < plan.wheels.size(); ++i) {
		most_steer = steers[i] ? std::max(most_steer, plan.wheels[i].most_steer) : most_steer;
	}
	out["most_steer"] = most_steer;
	Array engines, gearboxes, transfers, differentials, wheels, axles, arms, seats, problems;
	for (const DrivePlan::Engine &engine : plan.engines) {
		Dictionary one;
		Array sections;
		for (const Cell &at : engine.sections) {
			sections.push_back(cell(at));
		}
		one["sections"] = sections;
		const unp::vehicles::EngineSpec made = unp::building::engine_spec(engine);
		one["cylinders"] = engine.made.cylinders;
		one["litres"] = engine.made.litres;
		one["power"] = made.power();
		one["torque"] = made.peak_torque();
		one["limit"] = made.limit;
		one["idle"] = made.idle;
		one["weight"] = engine.weight;
		one["served"] = served_of(engine.made);
		one["liquid"] = engine.made.liquid;
		one["connected"] = engine.node >= 0;
		one["body"] = int(engine.body);
		one["middle"] = vec(engine.middle);
		engines.push_back(one);
	}
	const std::vector<float> strained = unp::building::strain(plan);
	for (std::size_t i = 0; i < plan.gearboxes.size(); ++i) {
		const DrivePlan::Gearbox &box = plan.gearboxes[i];
		const float takes = box.kind == unp::vehicles::Shift::kContinuous ? 0.5f * box.takes : box.takes;
		Dictionary one;
		one["at"] = cell(box.at);
		one["gears"] = box.gears;
		one["stepless"] = box.kind == unp::vehicles::Shift::kContinuous;
		one["room"] = box.most;
		one["takes"] = takes; // N m, and what reaches it
		one["torque"] = strained[i] * takes;
		gearboxes.push_back(one);
	}
	for (const DrivePlan::Transfer &from : plan.transfers) {
		Dictionary one;
		one["at"] = cell(from.at);
		one["blind"] = from.blind;
		transfers.push_back(one);
	}
	for (const DrivePlan::Differential &diff : plan.differentials) {
		Dictionary one;
		one["at"] = cell(diff.at);
		one["axle"] = diff.axle;
		one["blind"] = diff.blind;
		differentials.push_back(one);
	}
	for (std::size_t i = 0; i < plan.wheels.size(); ++i) {
		const DrivePlan::Wheel &wheel = plan.wheels[i];
		Dictionary one;
		one["at"] = cell(wheel.at);
		one["body"] = wheel.body;
		one["middle"] = vec(wheel.middle);
		one["radius"] = spec.wheels[i].radius;
		one["box"] = 0.5f * wheel.size;
		one["width"] = wheel.width;
		one["forward"] = vec(wheel.forward);
		one["axle"] = wheel.axle;
		one["arm"] = wheel.arm;
		one["side"] = wheel.side;
		one["steers"] = bool(steers[i]);
		one["driven"] = wheel.node >= 0;
		wheels.push_back(one);
	}
	for (const DrivePlan::Axle &axle : plan.axles) {
		Dictionary one;
		one["at"] = cell(axle.at);
		one["body"] = axle.body;
		for (int side = 0; side < 2; ++side) {
			PackedInt32Array on;
			for (const int wheel : axle.wheels[side]) {
				on.push_back(wheel);
			}
			one[side == 0 ? "left" : "right"] = on;
		}
		axles.push_back(one);
	}
	for (const DrivePlan::Arm &arm : plan.arms) {
		Dictionary one;
		one["at"] = cell(arm.at);
		one["body"] = arm.body;
		one["from"] = vec(arm.from);
		one["to"] = vec(arm.to);
		PackedInt32Array on;
		for (const int wheel : arm.wheels) {
			on.push_back(wheel);
		}
		one["wheels"] = on;
		arms.push_back(one);
	}
	for (const DrivePlan::Seat &seat : plan.seats) {
		Dictionary one;
		one["at"] = cell(seat.at);
		one["body"] = seat.body;
		one["hips"] = vec(seat.hips);
		one["forward"] = vec(seat.forward);
		one["up"] = vec(seat.up);
		seats.push_back(one);
	}
	for (const DrivePlan::Problem &problem : plan.problems) {
		Dictionary one;
		one["what"] = StringName(name_of(problem.what));
		one["at"] = cell(problem.at);
		problems.push_back(one);
	}
	out["engines"] = engines;
	out["gearboxes"] = gearboxes;
	out["transfers"] = transfers;
	out["differentials"] = differentials;
	out["wheels"] = wheels;
	out["axles"] = axles;
	out["arms"] = arms;
	out["seats"] = seats;
	out["problems"] = problems;
	return out;
}

} // namespace unp::gdext
