#include "core/building/engines.h"

#include "core/building/build.h"

#include <algorithm>
#include <cmath>

namespace unp::building {

namespace {
constexpr float kPi = 3.14159265f;

Point point_of(const Cell &c) { return { float(c.x), float(c.y), float(c.z) }; }
Cell whole(const Point &p) { return { int(std::lround(p.x)), int(std::lround(p.y)), int(std::lround(p.z)) }; }
int axis_of(const Point &way) { return std::fabs(way.x) > 0.5f ? 0 : std::fabs(way.y) > 0.5f ? 1 : 2; }

// Which of `steps` places around the shaft a direction of a part, turned, is at, and whether what goes on from
// it (`next`) goes on from there too or comes back.
int place_of(int turn, float angle, int steps, bool &onward) {
	Point up, right;
	engine_frame(axis_of(turn_point(turn, { 0, 0, 1 })), up, right);
	const Point way = turn_point(turn, { std::sin(angle), std::cos(angle), 0 }), next = turn_point(turn, { std::cos(angle), -std::sin(angle), 0 });
	const float there = std::atan2(way.dot(right), way.dot(up));
	onward = (right * std::cos(there) - up * std::sin(there)).dot(next) > 0;
	return ((int(std::lround(there * float(steps) / (2.0f * kPi))) % steps) + steps) % steps;
}

// The same manifold made turned halfway: 1 about the shaft, 2 end for end, 3 both; 0 as it is. What is small can
// share a cell with others, and parts that begin in one cell have to be turned differently (Spot).
void turn_half(int way, int &turn, Fitting &fitting) {
	if (way == 0) {
		return;
	}
	const Point half = way == 1 ? Point{ -1, -1, 1 } : way == 2 ? Point{ -1, 1, -1 } : Point{ 1, -1, -1 };
	for (int t = 0; t < kTurns; ++t) {
		if (turn_point(t, { 1, 0, 0 }).dot(turn_point(turn, { half.x, 0, 0 })) > 0.9f && turn_point(t, { 0, 1, 0 }).dot(turn_point(turn, { 0, half.y, 0 })) > 0.9f &&
				turn_point(t, { 0, 0, 1 }).dot(turn_point(turn, { 0, 0, half.z })) > 0.9f) {
			turn = t;
			break;
		}
	}
	const int count = fitting.radial > 0 ? kCounts[std::size_t(fitting.radial - 1)] : 6;
	if (way != 1) { // angles the other way round
		fitting.slot = (2 * count - fitting.slot - (fitting.radial > 0 ? 0 : fitting.roll)) % count;
		fitting.roll = fitting.radial > 0 ? (4 - fitting.roll) % 4 : fitting.roll;
		fitting.other = !fitting.other;
	}
	if (way != 2) { // and half of it on
		(fitting.radial > 0 ? fitting.roll : fitting.slot) += fitting.radial > 0 ? 2 : 3;
		fitting.slot %= count;
		fitting.roll %= 4;
	}
}
} // namespace

Crank Crank::of(std::uint32_t setup) {
	Crank out;
	out.mask = setup & 63u;
	out.sides = setup >> 6 & 63u;
	out.roll = int(setup >> 12 & 3u);
	out.head = Head(setup >> 14 & 3u);
	out.liquid = (setup >> 16 & 1u) != 0;
	out.count = int(setup >> 17 & 7u);
	return out;
}

std::uint32_t Crank::setup() const {
	return mask | sides << 6 | std::uint32_t(roll) << 12 | std::uint32_t(head) << 14 | (liquid ? 1u << 16 : 0u) | std::uint32_t(count) << 17;
}

Fitting Fitting::of(std::uint32_t setup) {
	Fitting out;
	out.size = int(setup & 3u);
	out.radial = int(setup >> 2 & 7u);
	out.slot = int(setup >> 5 & 15u);
	out.roll = int(setup >> 9 & 3u);
	out.other = (setup >> 11 & 1u) != 0;
	return out;
}

std::uint32_t Fitting::setup() const {
	return std::uint32_t(size) | std::uint32_t(radial) << 2 | std::uint32_t(slot) << 5 | std::uint32_t(roll) << 9 | (other ? 1u << 11 : 0u);
}

bool setup_fits(const Shape &shape, std::uint32_t setup) {
	if (setup == 0) {
		return true;
	}
	if (shape.drive == Drive::kManifold) {
		const Fitting fitting = Fitting::of(setup);
		const int counts = fitting.radial == 0 ? 1 : kRadialCounts[std::size_t(fitting.size)];
		return fitting.setup() == setup && fitting.radial <= counts && (fitting.radial == 0 ? fitting.slot < 6 && fitting.roll < 2 : fitting.slot < kCounts[std::size_t(fitting.radial - 1)]);
	}
	if (shape.drive != Drive::kEngine) {
		return false;
	}
	const Crank crank = Crank::of(setup);
	if (crank.setup() != setup) { // more than there is
		return false;
	}
	return shape.radial ? crank.mask == 0 && crank.sides < 2 && crank.count < kRadialCounts[std::size_t(shape.engine_size)] : crank.count == 0 && crank.roll < 2 && (crank.sides & ~crank.mask) == 0;
}

CrankForm crank_form(const Shape &shape, const Crank &crank) {
	const EngineSize &size = kEngineSize[std::size_t(shape.engine_size)];
	const float six = 0.8660254f * float(size.across), cylinder = size.reach - six;
	CrankForm out;
	if (!shape.radial) {
		out.flat = six;
		for (int i = 0; i < 6; ++i) {
			if (crank.mask >> i & 1u) {
				out.slots.push_back(i);
				out.angles.push_back((float(i) + 0.5f * float(crank.roll)) * kPi / 3.0f);
			}
		}
	} else {
		const int count = kCounts[std::size_t(crank.count)];
		out.sides = count < 4 ? 2 * count : count; // (every other side of six)
		out.flat = std::max(0.5f / std::tan(kPi / float(count)), 0.8f) * float(size.length);
		for (int i = 0; i < count; ++i) {
			out.slots.push_back(i);
			out.angles.push_back(0.5f * kPi * float(crank.roll) + 2.0f * kPi * float(i) / float(count));
		}
	}
	out.reach = out.flat + cylinder;
	return out;
}

int cylinders_of(const Shape &shape, std::uint32_t setup) {
	if (shape.drive != Drive::kEngine) {
		return 0;
	}
	const Crank crank = Crank::of(setup);
	int out = 0;
	for (std::uint32_t left = crank.mask; left != 0; left &= left - 1) {
		++out;
	}
	return shape.radial ? kCounts[std::size_t(crank.count)] : out;
}

float engine_mass(const Shape &shape, std::uint32_t setup) {
	if (shape.drive == Drive::kManifold) {
		return 0.06f * kEngineSize[std::size_t(Fitting::of(setup).size)].cylinder;
	}
	const EngineSize &size = kEngineSize[std::size_t(shape.engine_size)];
	const Crank crank = Crank::of(setup);
	const int count = cylinders_of(shape, setup);
	return size.crank * (shape.radial ? 0.3f * float(count) : 1.0f) + size.cylinder * float(count) * kHeads[std::size_t(crank.head)].weight * (crank.liquid ? kLiquidWeight : 1.0f);
}

bool Layout::operator==(const Layout &o) const {
	return radial == o.radial && places == o.places && intakes == o.intakes && edge == o.edge && cylinders == o.cylinders && head == o.head && liquid == o.liquid;
}

void engine_frame(int axis, Point &up, Point &right) {
	up = axis == 1 ? Point{ 0, 0, -1 } : Point{ 0, 1, 0 };
	right = axis == 0 ? Point{ 0, 0, 1 } : Point{ 1, 0, 0 };
}

Layout layout_of(int shape, int turn, std::uint32_t setup) {
	const Shape &form = shapes()[std::size_t(shape)];
	const Crank crank = Crank::of(setup);
	Layout out;
	out.radial = form.radial;
	out.head = crank.head;
	out.liquid = crank.liquid;
	out.cylinders = cylinders_of(form, setup);
	bool onward = false;
	if (form.radial) {
		out.places = 1u << place_of(turn, 0.5f * kPi * float(crank.roll), 12, onward);
		out.intakes = onward != ((crank.sides & 1u) != 0) ? 1u : 0u;
		return out;
	}
	out.edge = place_of(turn, kPi / 6.0f * float(crank.roll), 12, onward) % 2 == 1;
	for (int i = 0; i < 6; ++i) {
		if (crank.mask >> i & 1u) {
			const int place = place_of(turn, (float(i) + 0.5f * float(crank.roll)) * kPi / 3.0f, 12, onward);
			out.places |= 1u << place;
			out.intakes |= onward != ((crank.sides >> i & 1u) != 0) ? 1u << place : 0u;
		}
	}
	return out;
}

std::uint32_t setup_of(int shape, int turn, const Layout &layout) {
	const Shape &form = shapes()[std::size_t(shape)];
	Crank out;
	out.head = layout.head;
	out.liquid = layout.liquid;
	bool onward = false;
	if (form.radial) {
		for (int i = 0; i < kRadialCounts[std::size_t(form.engine_size)]; ++i) {
			out.count = kCounts[std::size_t(i)] == layout.cylinders ? i : out.count;
		}
		for (int roll = 0; roll < 4; ++roll) {
			if (layout.places >> place_of(turn, 0.5f * kPi * float(roll), 12, onward) & 1u) {
				out.roll = roll;
				out.sides = onward != ((layout.intakes & 1u) != 0) ? 1u : 0u;
				break;
			}
		}
		return out.setup();
	}
	// Cylinders are all on the sides of one of the two ways to make it: every other place.
	constexpr std::uint32_t kEven = 0b010101010101u;
	const bool edge = layout.places == 0 ? layout.edge : (layout.places & kEven) == 0;
	out.roll = (place_of(turn, 0.0f, 12, onward) % 2 == 1) == edge ? 0 : 1;
	for (int i = 0; i < 6; ++i) {
		const int place = place_of(turn, (float(i) + 0.5f * float(out.roll)) * kPi / 3.0f, 12, onward);
		if (layout.places >> place & 1u) {
			out.mask |= 1u << i;
			out.sides |= onward != ((layout.intakes >> place & 1u) != 0) ? 1u << i : 0u;
		}
	}
	return out.setup();
}

std::vector<Spot> engine_at(const Build &build, const Spot &at) {
	std::vector<Spot> out;
	const Part *first = build.part(at);
	if (first == nullptr || first->form().drive != Drive::kEngine) {
		return out;
	}
	out.push_back(at);
	for (const int end : { 0, 1 }) { // along its shaft, from each end of it
		Spot from = at;
		Point way = first->turned().shafts[std::size_t(end)].way;
		for (int count = 0; count < 2 * Build::kReach; ++count) {
			const std::vector<Shaft> &shafts = build.part(from)->turned().shafts;
			const Shaft &shaft = shafts[0].way.dot(way) > 0.5f ? shafts[0] : shafts[1];
			const Point meets = point_of(from.at) + shaft.at;
			const Point behind = meets + way * 0.5f;
			Spot next;
			bool found = false;
			build.each_in({ int(std::floor(behind.x)), int(std::floor(behind.y)), int(std::floor(behind.z)) }, [&](const Spot &spot) {
				const Part &part = *build.part(spot);
				if (found || part.shape != first->shape || part.body != first->body) {
					return;
				}
				for (const Shaft &theirs : part.turned().shafts) {
					if (theirs.way.dot(way) < -0.5f && (point_of(spot.at) + theirs.at - meets).length() < 0.01f) {
						next = spot;
						found = true;
					}
				}
			});
			if (!found) {
				break;
			}
			out.push_back(next);
			from = next;
		}
		std::reverse(out.begin(), out.end());
	}
	if (out.size() > 1 && std::tie(out.back().at.z, out.back().at.y, out.back().at.x) < std::tie(out.front().at.z, out.front().at.y, out.front().at.x)) {
		std::reverse(out.begin(), out.end());
	}
	return out;
}

std::vector<ManifoldSpot> manifolds_for(const Build &build, const Spot &at, const Point &point, int shape) {
	std::vector<ManifoldSpot> out;
	const Part *on = build.part(at);
	if (on == nullptr || on->form().drive != Drive::kEngine || shape < 0 || shape >= int(shapes().size()) || shapes()[std::size_t(shape)].drive != Drive::kManifold) {
		return out;
	}
	const Service kind = shapes()[std::size_t(shape)].service;
	// The cylinder pointed at: the one whose way out is nearest to the way to the point.
	const Point middle = point_of(at.at) + on->turned().joint_point, to = point - middle;
	int best = -1;
	float most = -1e9f;
	Point way;
	for (const Port &port : on->turned().ports) {
		if (port.out.dot(to) > most) {
			most = port.out.dot(to);
			way = port.out;
			best = port.slot;
		}
	}
	if (best < 0) {
		return out;
	}
	const std::vector<Spot> sections = on->form().radial ? std::vector<Spot>{ at } : engine_at(build, at);
	for (const Spot &spot : sections) {
		const Part &part = *build.part(spot);
		const Crank crank = Crank::of(part.setup);
		const std::vector<Spot> has = manifolds_on(build, { spot });
		for (const Port &port : part.turned().ports) {
			if (port.kind != kind || (!part.form().radial && port.out.dot(way) < 0.99f)) {
				continue;
			}
			Fitting fitting;
			fitting.size = part.form().engine_size;
			fitting.radial = part.form().radial ? crank.count + 1 : 0;
			fitting.slot = port.slot;
			fitting.roll = crank.roll;
			fitting.other = (crank.sides >> (part.form().radial ? 0 : port.slot) & 1u) != 0;
			ManifoldSpot one;
			for (int way = 0; way < 4; ++way) { // (the kinds begin with one each: what is there already rarely matters)
				Fitting turned = fitting;
				one.turn = spot.turn;
				turn_half((way + int(kind)) % 4, one.turn, turned);
				one.setup = turned.setup();
				one.at = spot.at + whole(part.turned().joint_point - turned_of(shape, one.turn, Make{ {}, one.setup }).joint_point);
				if (build.part(Spot{ one.at, one.turn }) == nullptr &&
						std::none_of(out.begin(), out.end(), [&](const ManifoldSpot &other) { return other.at == one.at && other.turn == one.turn; })) {
					break;
				}
			}
			const bool there = std::any_of(has.begin(), has.end(), [&](const Spot &other) {
				const Part &theirs = *build.part(other);
				return theirs.form().service == kind && (point_of(other.at) + theirs.turned().ports[0].at - point_of(spot.at) - port.at).length() < 0.05f;
			});
			if (!there) {
				out.push_back(one);
			}
		}
	}
	return out;
}

std::vector<Spot> manifolds_on(const Build &build, const std::vector<Spot> &sections) {
	std::vector<Spot> out;
	for (const Spot &spot : sections) {
		const Part *part = build.part(spot);
		if (part == nullptr) {
			continue;
		}
		const Point low = point_of(spot.at);
		for (const Port &port : part->turned().ports) {
			// It may reach into more than one cell, and only just into some.
			const float around = 0.15f * float(kEngineSize[std::size_t(part->form().engine_size)].length);
			const Point middle = low + port.at + port.way * around;
			const Point along = port.way.cross(port.out);
			Cell from, to;
			for (int axis = 0; axis < 3; ++axis) {
				const float reach = std::fabs(along[axis]) > 0.5f ? 0.0f : around;
				(axis == 0 ? from.x : axis == 1 ? from.y : from.z) = int(std::floor(middle[axis] - reach));
				(axis == 0 ? to.x : axis == 1 ? to.y : to.z) = int(std::floor(middle[axis] + reach));
			}
			const auto look = [&](const Spot &other) {
				const Part &theirs = *build.part(other);
				if (theirs.form().drive == Drive::kManifold && theirs.form().service == port.kind && theirs.body == part->body &&
						(point_of(other.at) + theirs.turned().ports[0].at - low - port.at).length() < 0.05f && theirs.turned().ports[0].way.dot(port.way) < -0.9f &&
						std::find(out.begin(), out.end(), other) == out.end()) {
					out.push_back(other);
				}
			};
			for (int x = from.x; x <= to.x; ++x) {
				for (int y = from.y; y <= to.y; ++y) {
					for (int z = from.z; z <= to.z; ++z) {
						build.each_in({ x, y, z }, look);
					}
				}
			}
		}
	}
	return out;
}

void EnginePower::add(const Shape &shape, std::uint32_t setup) {
	const int more = cylinders_of(shape, setup);
	if (more == 0) {
		return;
	}
	const EngineSize &size = kEngineSize[std::size_t(shape.engine_size)];
	const Crank crank = Crank::of(setup);
	const HeadKind &kind = kHeads[std::size_t(crank.head)];
	const float most = size.limit * kind.speed, own = float(more) / float(cylinders + more);
	limit = cylinders == 0 ? most : std::min(limit, most); // (the slowest of them: they are on one shaft)
	idle = size.idle;
	spin = size.spin;
	pressure += (kind.pressure - pressure) * own;
	best += (kind.best - best) * own;
	litres += size.litres * float(more);
	cylinders += more;
	liquid += crank.liquid ? more : 0;
}

float EnginePower::all_pressure() const {
	float out = pressure;
	for (int i = 0; i < kServices; ++i) {
		out *= 1.0f + kServed[std::size_t(i)] * share(Service(i));
	}
	if (liquid > 0) { // (only those have a port for it)
		const float cooled = std::min(1.0f, float(served[std::size_t(Service::kCoolant)]) / float(liquid)), part = float(liquid) / float(cylinders);
		out *= 1.0f + part * (kUncooled + (kCooled - kUncooled) * cooled - 1.0f);
	}
	return out;
}

} // namespace unp::building
