#include "core/building/drive_plan.h"

#include <algorithm>
#include <cmath>
#include <deque>
#include <map>
#include <numeric>
#include <tuple>

namespace unp::building {

namespace {
constexpr float kLine = 0.3f; // m: wheels this close along the vehicle are one line of them

struct Sets { // what is joined
	std::vector<int> of;
	int add() {
		of.push_back(int(of.size()));
		return of.back();
	}
	int find(int i) {
		while (of[std::size_t(i)] != i) {
			i = of[std::size_t(i)] = of[std::size_t(of[std::size_t(i)])];
		}
		return i;
	}
	void join(int a, int b) { of[std::size_t(find(a))] = find(b); }
};

struct Machine {
	Spot spot;
	const Part *part = nullptr;
	int body = 0;
	std::vector<int> ends; // per Turned::shafts: what turns there
};

int main_axis(const Point &way) {
	return std::fabs(way.x) > 0.5f ? 0 : std::fabs(way.y) > 0.5f ? 1 : 2;
}
Point middle_of(const Machine &machine) {
	const Cell size = machine.part->turned().size;
	return Point{ float(machine.spot.at.x) + 0.5f * float(size.x), float(machine.spot.at.y) + 0.5f * float(size.y), float(machine.spot.at.z) + 0.5f * float(size.z) } * kCell;
}
Point left_of(const Point &forward) { return Point{ 0, 1, 0 }.cross(forward); }
} // namespace

bool fit_shaft(const Build &build, const Spot &on, int side, const Point &point, int shape, const Cell &size, int turn, bool keep_turn, ShaftFit &out) {
	constexpr float kNear = 1.3f; // cells from a shaft's end that still mean it; a hub is meant by the whole side
	const Part *under = build.part(on);
	if (under == nullptr || shape < 0 || shape >= int(shapes().size()) || shapes()[std::size_t(shape)].turned[0].shafts.empty()) {
		return false;
	}
	const bool any_side = under->form().drive == Drive::kShaft;
	const Shaft *end = nullptr;
	Point end_at;
	float nearest = 1e9f;
	for (const Shaft &shaft : under->turned().shafts) {
		const int axis = main_axis(shaft.way);
		if (!any_side && side != axis * 2 + (shaft.way[axis] > 0 ? 1 : 0)) {
			continue;
		}
		const Point there = shaft.at + Point{ float(on.at.x), float(on.at.y), float(on.at.z) };
		const float away = (there - point).length();
		if (away < nearest && (shaft.hub || away < kNear)) {
			nearest = away;
			end = &shaft;
			end_at = there;
		}
	}
	if (end == nullptr) {
		return false;
	}
	std::vector<int> turns = { turn };
	if (!keep_turn) {
		turns.push_back(under->turn);
		for (const bool upright : { true, false }) {
			for (int t = 0; t < kTurns; ++t) {
				if ((turn_point(t, { 0, 1, 0 }).y > 0.9f) == upright) {
					turns.push_back(t);
				}
			}
		}
	}
	bool found = false;
	for (const int t : turns) {
		Cell box;
		if (size.x > 0) {
			const Point turned = turn_point(t, { float(size.x), float(size.y), float(size.z) });
			box = { int(std::lround(std::fabs(turned.x))), int(std::lround(std::fabs(turned.y))), int(std::lround(std::fabs(turned.z))) };
		}
		for (const Shaft &shaft : turned_of(shape, t, box).shafts) {
			if (shaft.hub != end->hub || shaft.way.dot(end->way) > -0.9f) {
				continue;
			}
			const Point low = end_at - shaft.at;
			const Cell at{ int(std::lround(low.x)), int(std::lround(low.y)), int(std::lround(low.z)) };
			const bool free = build.why_not(at, shape, t, box) == Build::Refusal::kNone;
			if (free || !found) {
				out = { at, t };
				found = true;
			}
			if (free) {
				return true;
			}
		}
	}
	return found;
}

DrivePlan plan_drive(const Build &build, const std::vector<BodyPlan> &bodies) {
	DrivePlan plan;
	std::vector<Machine> machines;
	for (const auto &[spot, part] : build.parts()) {
		if (part.form().drive == Drive::kNone) {
			continue;
		}
		Machine one;
		one.spot = spot;
		one.part = &part;
		for (std::size_t b = 0; b < bodies.size(); ++b) {
			if (bodies[b].has(part.body)) {
				one.body = int(b);
			}
		}
		machines.push_back(std::move(one));
	}
	std::sort(machines.begin(), machines.end(), [](const Machine &a, const Machine &b) {
		return std::tie(a.spot.at.z, a.spot.at.y, a.spot.at.x, a.spot.turn) < std::tie(b.spot.at.z, b.spot.at.y, b.spot.at.x, b.spot.turn);
	});

	// Every part's own shafts, then those that meet.
	Sets sets;
	for (Machine &one : machines) {
		const std::vector<Shaft> &shafts = one.part->turned().shafts;
		const Drive drive = one.part->form().drive;
		if (drive == Drive::kGearbox) {
			one.ends = { sets.add(), sets.add() };
		} else if (drive == Drive::kDifferential || drive == Drive::kAxle) {
			const int in = sets.add(), left = sets.add(), right = sets.add();
			one.ends = { in, in, left, right };
		} else {
			one.ends.assign(shafts.size(), shafts.empty() ? -1 : sets.add());
		}
	}
	struct End {
		int machine, shaft;
	};
	// Where a shaft ends: (place, axis, which way, whether it is a hub, body), places being whole halves of a cell.
	using Where = std::tuple<int, int, int, int, bool, bool, int>;
	std::map<Where, End> ends;
	const auto where = [&](const Machine &one, const Shaft &shaft, bool other) {
		const int axis = main_axis(shaft.way);
		const bool ahead = shaft.way[axis] > 0;
		const auto half = [](float cells) { return int(std::lround(cells * 2.0f)); };
		return Where{ half(shaft.at.x) + 2 * one.spot.at.x, half(shaft.at.y) + 2 * one.spot.at.y, half(shaft.at.z) + 2 * one.spot.at.z, axis, ahead != other, shaft.hub, one.body };
	};
	for (std::size_t m = 0; m < machines.size(); ++m) {
		const std::vector<Shaft> &shafts = machines[m].part->turned().shafts;
		for (std::size_t s = 0; s < shafts.size(); ++s) {
			ends[where(machines[m], shafts[s], false)] = { int(m), int(s) };
		}
	}
	std::vector<std::vector<std::pair<int, int>>> on_hubs(machines.size()); // per machine: (its shaft, the machine joined there) of hubs
	Sets engines;                                                           // sections of one engine
	for (std::size_t m = 0; m < machines.size(); ++m) {
		engines.add();
	}
	std::vector<bool> turns_something(machines.size(), false);
	for (std::size_t m = 0; m < machines.size(); ++m) {
		const std::vector<Shaft> &shafts = machines[m].part->turned().shafts;
		for (std::size_t s = 0; s < shafts.size(); ++s) {
			const auto found = ends.find(where(machines[m], shafts[s], true));
			if (found == ends.end()) {
				continue;
			}
			const Machine &other = machines[std::size_t(found->second.machine)];
			sets.join(machines[m].ends[s], other.ends[std::size_t(found->second.shaft)]);
			if (shafts[s].hub) {
				on_hubs[m].push_back({ int(s), found->second.machine });
			}
			if (machines[m].part->form().drive == Drive::kEngine) {
				if (other.part->form().drive == Drive::kEngine) {
					engines.join(int(m), found->second.machine);
				} else {
					turns_something[m] = true;
				}
			}
		}
	}

	// The nodes in the order they are met.
	std::map<int, int> node_of;
	const auto node = [&](int end) {
		const auto [entry, added] = node_of.try_emplace(sets.find(end), plan.nodes);
		plan.nodes += added ? 1 : 0;
		return entry->second;
	};
	for (const Machine &one : machines) { // the seat first: which way is forward
		if (one.part->form().drive == Drive::kSeat) {
			DrivePlan::Seat seat;
			seat.at = one.spot.at;
			seat.body = one.body;
			seat.hips = (Point{ float(seat.at.x), float(seat.at.y), float(seat.at.z) } + one.part->turned().joint_point) * kCell;
			seat.forward = turn_point(one.spot.turn, { 0, 0, -1 });
			seat.up = turn_point(one.spot.turn, { 0, 1, 0 });
			plan.seats.push_back(seat);
		}
	}
	for (const DrivePlan::Seat &seat : plan.seats) {
		if (std::fabs(seat.forward.y) < 0.5f) {
			plan.forward = seat.forward;
			break;
		}
	}
	const Point left = left_of(plan.forward);
	std::map<int, int> engine_of; // first section's set -> engine
	for (std::size_t m = 0; m < machines.size(); ++m) {
		const Machine &one = machines[m];
		if (one.part->form().drive != Drive::kEngine) {
			continue;
		}
		const auto [entry, added] = engine_of.try_emplace(engines.find(int(m)), int(plan.engines.size()));
		if (added) {
			plan.engines.push_back({});
			plan.engines.back().body = std::uint32_t(one.body);
		}
		DrivePlan::Engine &engine = plan.engines[std::size_t(entry->second)];
		engine.sections.push_back(one.spot.at);
		engine.cylinders += one.part->form().cylinders;
		engine.litres += one.part->form().litres * float(one.part->form().cylinders);
		engine.weight += one.part->mass();
		engine.middle = engine.middle + middle_of(one);
		if (turns_something[m]) {
			engine.node = node(one.ends[0]);
		}
	}
	for (DrivePlan::Engine &engine : plan.engines) {
		engine.middle = engine.middle * (1.0f / float(engine.sections.size()));
		if (engine.node < 0) {
			plan.problems.push_back({ DrivePlan::Trouble::kLooseEngine, engine.sections[0] });
		}
	}
	std::vector<int> axle_of(machines.size(), -1);
	for (std::size_t m = 0; m < machines.size(); ++m) {
		const Machine &one = machines[m];
		const Drive drive = one.part->form().drive;
		if (drive == Drive::kGearbox) {
			DrivePlan::Gearbox box;
			box.at = one.spot.at;
			box.in = node(one.ends[0]);
			box.out = node(one.ends[1]);
			const Cell size = one.part->turned().size;
			const int length = std::max({ size.x, size.y, size.z });
			box.gears = length <= 2 ? 3 : length == 3 ? 5 : 8;
			plan.gearboxes.push_back(box);
		} else if (drive == Drive::kDifferential || drive == Drive::kAxle) {
			DrivePlan::Differential diff;
			diff.at = one.spot.at;
			diff.in = node(one.ends[0]);
			diff.left = node(one.ends[2]);
			diff.right = node(one.ends[3]);
			diff.axle = drive == Drive::kAxle;
			plan.differentials.push_back(diff);
			if (diff.axle) {
				axle_of[m] = int(plan.axles.size());
				DrivePlan::Axle axle;
				axle.at = one.spot.at;
				axle.body = one.body;
				plan.axles.push_back(axle);
				if (turn_point(one.spot.turn, { 0, 1, 0 }).y < 0.5f) {
					plan.problems.push_back({ DrivePlan::Trouble::kTiltedAxle, one.spot.at });
					axle_of[m] = -2;
				}
			}
		}
	}

	// How far each node is from an engine, over gearboxes and differentials.
	std::vector<int> far(std::size_t(plan.nodes), -1), whose(std::size_t(plan.nodes), -1);
	std::deque<int> next;
	for (std::size_t e = 0; e < plan.engines.size(); ++e) {
		const int at = plan.engines[e].node;
		if (at >= 0 && far[std::size_t(at)] < 0) {
			far[std::size_t(at)] = 0;
			whose[std::size_t(at)] = int(e);
			next.push_back(at);
		}
	}
	while (!next.empty()) {
		const int at = next.front();
		next.pop_front();
		const auto reach = [&](int to) {
			if (far[std::size_t(to)] < 0) {
				far[std::size_t(to)] = far[std::size_t(at)] + 1;
				whose[std::size_t(to)] = whose[std::size_t(at)];
				next.push_back(to);
			}
		};
		for (const DrivePlan::Gearbox &box : plan.gearboxes) {
			if (box.in == at || box.out == at) {
				reach(box.in == at ? box.out : box.in);
			}
		}
		for (const DrivePlan::Differential &diff : plan.differentials) {
			if (diff.in == at || diff.left == at || diff.right == at) {
				reach(diff.in), reach(diff.left), reach(diff.right);
			}
		}
	}
	for (DrivePlan::Gearbox &box : plan.gearboxes) {
		if (far[std::size_t(box.in)] < 0) {
			plan.problems.push_back({ DrivePlan::Trouble::kNoPower, box.at });
			continue;
		}
		if (far[std::size_t(box.out)] < far[std::size_t(box.in)]) {
			std::swap(box.in, box.out);
		}
		box.engine = whose[std::size_t(box.in)];
	}
	for (std::size_t i = 0; i < plan.differentials.size(); ++i) {
		DrivePlan::Differential &diff = plan.differentials[i];
		const int in = far[std::size_t(diff.in)];
		if (in >= 0 && (far[std::size_t(diff.left)] < in || far[std::size_t(diff.right)] < in)) {
			plan.problems.push_back({ DrivePlan::Trouble::kTurnedRound, diff.at });
		}
	}
	// One that shares between others: what its sides turn (through gearboxes too) leads into another.
	for (DrivePlan::Differential &diff : plan.differentials) {
		std::vector<int> seen = { diff.left, diff.right };
		for (std::size_t i = 0; i < seen.size() && !diff.between && !diff.axle; ++i) {
			const int at = seen[i];
			for (const DrivePlan::Gearbox &box : plan.gearboxes) {
				if (box.in == at && std::find(seen.begin(), seen.end(), box.out) == seen.end()) {
					seen.push_back(box.out);
				}
			}
			for (const DrivePlan::Differential &other : plan.differentials) {
				diff.between = diff.between || (&other != &diff && other.in == at);
			}
		}
	}

	// Wheels: each on what its hub faces lead to, through other wheels beside it.
	for (std::size_t m = 0; m < machines.size(); ++m) {
		const Machine &one = machines[m];
		if (one.part->form().drive != Drive::kWheel) {
			continue;
		}
		const std::vector<Shaft> &shafts = one.part->turned().shafts;
		const int axis = main_axis(shafts[0].way);
		if (axis == 1) {
			plan.problems.push_back({ DrivePlan::Trouble::kFlatWheel, one.spot.at });
			continue;
		}
		DrivePlan::Wheel wheel;
		wheel.at = one.spot.at;
		wheel.body = one.body;
		wheel.middle = middle_of(one);
		const Cell size = one.part->turned().size;
		wheel.size = float(size.y) * kCell;
		wheel.width = float(size[axis]) * kCell;
		wheel.weight = one.part->mass();
		wheel.forward = axis == 0 ? Point{ 0, 0, -1 } : Point{ -1, 0, 0 };
		if (wheel.forward.dot(plan.forward) < -0.5f) {
			wheel.forward = wheel.forward * -1.0f;
		}
		wheel.along = wheel.middle.dot(plan.forward);
		wheel.across = wheel.middle.dot(left);
		std::vector<int> beside = { int(m) };
		for (std::size_t i = 0; i < beside.size(); ++i) {
			for (const auto &[shaft, other] : on_hubs[std::size_t(beside[i])]) {
				(void)shaft;
				const Drive drive = machines[std::size_t(other)].part->form().drive;
				if (drive == Drive::kWheel) {
					if (std::find(beside.begin(), beside.end(), other) == beside.end()) {
						beside.push_back(other);
					}
					continue;
				}
				wheel.held = true;
				wheel.node = node(one.ends[0]);
				if (drive == Drive::kAxle && axle_of[std::size_t(other)] >= 0 && wheel.axle < 0) {
					wheel.axle = axle_of[std::size_t(other)];
					for (const auto &[end, there] : on_hubs[std::size_t(other)]) {
						if (there == beside[i]) {
							wheel.side = end == 3 ? 1 : 0;
						}
					}
				}
			}
		}
		if (wheel.axle >= 0) {
			plan.axles[std::size_t(wheel.axle)].wheels[wheel.side].push_back(int(plan.wheels.size()));
		}
		plan.wheels.push_back(wheel);
	}

	// What is missing.
	far.resize(std::size_t(plan.nodes), -1); // (with those only wheels are on)
	bool drives = false;
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		drives = drives || (wheel.node >= 0 && far[std::size_t(wheel.node)] >= 0);
	}
	const bool any = std::any_of(plan.engines.begin(), plan.engines.end(), [](const DrivePlan::Engine &one) { return one.node >= 0; });
	if (any && !drives) {
		plan.problems.push_back({ DrivePlan::Trouble::kNoWheels, plan.engines[0].sections[0] });
	}
	if (drives) {
		// What the engines turn without a gearbox between.
		std::vector<bool> direct(std::size_t(plan.nodes), false);
		for (const DrivePlan::Engine &engine : plan.engines) {
			if (engine.node >= 0) {
				direct[std::size_t(engine.node)] = true;
			}
		}
		for (bool more = true; more;) {
			more = false;
			for (const DrivePlan::Differential &diff : plan.differentials) {
				for (const int side : { diff.left, diff.right }) {
					if (direct[std::size_t(diff.in)] && !direct[std::size_t(side)]) {
						direct[std::size_t(side)] = more = true;
					}
				}
			}
		}
		int with = 0, without = 0;
		for (const DrivePlan::Wheel &wheel : plan.wheels) {
			if (wheel.node >= 0 && far[std::size_t(wheel.node)] >= 0) {
				++(direct[std::size_t(wheel.node)] ? without : with);
			}
		}
		if (with == 0) {
			plan.problems.push_back({ DrivePlan::Trouble::kNoGearbox, plan.engines[0].sections[0] });
		} else if (without > 0) {
			plan.problems.push_back({ DrivePlan::Trouble::kUnevenGears, plan.engines[0].sections[0] });
		}
		for (const DrivePlan::Differential &diff : plan.differentials) {
			// An axle nothing drives is fine (a front axle); a differential alone is for power.
			if (!diff.axle && far[std::size_t(diff.in)] < 0) {
				plan.problems.push_back({ DrivePlan::Trouble::kNoPower, diff.at });
			}
		}
		if (plan.seats.empty()) {
			plan.problems.push_back({ DrivePlan::Trouble::kNoSeat, plan.engines[0].sections[0] });
		}
	}
	return plan;
}

vehicles::DriveSpec make_spec(const DrivePlan &plan) {
	vehicles::DriveSpec spec;
	spec.nodes = plan.nodes;
	const auto extra = [&spec] { return spec.nodes++; };
	for (const DrivePlan::Engine &engine : plan.engines) {
		vehicles::EngineSpec one;
		one.node = engine.node >= 0 ? engine.node : extra();
		one.litres = engine.litres;
		spec.engines.push_back(one);
	}
	for (const DrivePlan::Gearbox &box : plan.gearboxes) {
		vehicles::GearboxSpec one;
		one.in = box.in;
		one.out = box.out;
		one.ratios = vehicles::spread_ratios(box.gears, box.lowest, box.highest);
		one.reverse = box.lowest;
		one.engine = box.engine;
		spec.gearboxes.push_back(std::move(one));
	}
	for (const DrivePlan::Differential &diff : plan.differentials) {
		spec.differentials.push_back({ diff.in, diff.left, diff.right, diff.between ? 1.0f : diff.ratio, diff.locked });
	}
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		vehicles::WheelSpec one;
		one.node = wheel.node;
		one.radius = 0.5f * wheel.size * wheel.fill;
		one.inertia = 0.65f * wheel.weight * one.radius * one.radius;
		spec.wheels.push_back(one);
	}
	return spec;
}

namespace {
// Per wheel 1 (as a front wheel), -1 or 0, and what the vehicle turns about: metres forward.
std::vector<int> steer_signs(const DrivePlan &plan, float &pivot, float &reach) {
	std::vector<float> lines; // from the front
	const auto level = [&](const DrivePlan::Wheel &wheel) { return std::fabs(wheel.forward.dot(plan.forward)) > 0.5f; };
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		if (level(wheel) && std::none_of(lines.begin(), lines.end(), [&](float at) { return std::fabs(at - wheel.along) < kLine; })) {
			lines.push_back(wheel.along);
		}
	}
	std::sort(lines.begin(), lines.end(), std::greater<float>());
	const std::size_t leading = lines.size() >= 4 ? 2 : lines.size() >= 2 ? 1 : 0;
	std::vector<int> out;
	float sum = 0, all = 0;
	int count = 0;
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		int sign = 0;
		if (level(wheel) && wheel.held) {
			switch (wheel.steer) {
				case DrivePlan::Steer::kAutomatic:
					for (std::size_t i = 0; i < leading; ++i) {
						sign = sign || std::fabs(lines[i] - wheel.along) < kLine ? 1 : 0;
					}
					break;
				case DrivePlan::Steer::kOff: break;
				case DrivePlan::Steer::kNormal: sign = 1; break;
				case DrivePlan::Steer::kReversed: sign = -1; break;
			}
		}
		out.push_back(sign);
		all += wheel.along;
		if (sign == 0) {
			sum += wheel.along;
			++count;
		}
	}
	pivot = count > 0 ? sum / float(count) : plan.wheels.empty() ? 0.0f : all / float(plan.wheels.size());
	reach = 0;
	for (std::size_t i = 0; i < out.size(); ++i) {
		reach = out[i] != 0 ? std::max(reach, std::fabs(plan.wheels[i].along - pivot)) : reach;
	}
	return out;
}
} // namespace

float steering_reach(const DrivePlan &plan) {
	float pivot = 0, reach = 0;
	steer_signs(plan, pivot, reach);
	return reach;
}

std::vector<bool> steered(const DrivePlan &plan) {
	float pivot = 0, reach = 0;
	std::vector<bool> out;
	for (const int sign : steer_signs(plan, pivot, reach)) {
		out.push_back(sign != 0);
	}
	return out;
}

std::vector<float> steering(const DrivePlan &plan, float angle) {
	float pivot = 0, reach = 0;
	const std::vector<int> signs = steer_signs(plan, pivot, reach);
	std::vector<float> out(signs.size(), 0.0f);
	if (std::fabs(angle) < 1e-4f) {
		return out;
	}
	reach = std::max(reach, 0.2f);
	float middle = 0; // of its wheels, to the left
	for (const DrivePlan::Wheel &wheel : plan.wheels) {
		middle += wheel.across / float(plan.wheels.size());
	}
	const float centre = reach / std::tan(angle); // what it turns about is this far to the left
	for (std::size_t i = 0; i < signs.size(); ++i) {
		if (signs[i] == 0) {
			continue;
		}
		const float ahead = plan.wheels[i].along - pivot;
		const float far = std::max(std::fabs(ahead), 0.1f * reach);
		const bool natural = ahead * float(signs[i]) > 0; // it rolls around that point; else (all wheels one way) only as far
		const float from = natural ? std::fabs(centre) - (centre > 0 ? 1.0f : -1.0f) * (plan.wheels[i].across - middle) : std::fabs(centre);
		out[i] = std::atan2(far, std::max(from, 0.1f)) * float(signs[i]) * (angle > 0 ? 1.0f : -1.0f);
	}
	return out;
}

DriveSummary summarize(const DrivePlan &plan) {
	DriveSummary out;
	const vehicles::DriveSpec spec = make_spec(plan);
	// How fast each node turns for the engine it is driven by at its limit, in top gear.
	std::vector<double> speed(std::size_t(spec.nodes), 0.0);
	for (std::size_t e = 0; e < plan.engines.size(); ++e) {
		out.cylinders += plan.engines[e].cylinders;
		out.litres += plan.engines[e].litres;
		out.power += spec.engines[e].power();
		out.torque += spec.engines[e].peak_torque();
		speed[std::size_t(spec.engines[e].node)] = double(spec.engines[e].limit) * 6.283185307 / 60.0;
	}
	for (std::size_t round = 0; round < spec.gearboxes.size() + spec.differentials.size(); ++round) {
		const auto pass = [&](int to, double as) {
			if (speed[std::size_t(to)] == 0) {
				speed[std::size_t(to)] = as;
			}
		};
		for (const vehicles::GearboxSpec &box : spec.gearboxes) {
			pass(box.out, speed[std::size_t(box.in)] / double(box.ratios.back()));
		}
		for (const vehicles::DifferentialSpec &diff : spec.differentials) {
			pass(diff.left, speed[std::size_t(diff.in)] / double(diff.ratio));
			pass(diff.right, speed[std::size_t(diff.in)] / double(diff.ratio));
		}
	}
	for (const DrivePlan::Gearbox &box : plan.gearboxes) {
		out.gears = std::max(out.gears, box.gears);
	}
	const std::vector<bool> turned = steered(plan);
	for (std::size_t i = 0; i < spec.wheels.size(); ++i) {
		out.steered += turned[i] ? 1 : 0;
		const vehicles::WheelSpec &wheel = spec.wheels[i];
		if (wheel.node >= 0 && speed[std::size_t(wheel.node)] > 0) {
			++out.driven;
			const float fast = float(speed[std::size_t(wheel.node)]) * wheel.radius;
			out.top_speed = out.top_speed > 0 ? std::min(out.top_speed, fast) : fast;
		}
	}
	return out;
}

} // namespace unp::building
