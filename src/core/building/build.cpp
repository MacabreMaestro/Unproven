#include "core/building/build.h"

#include "core/building/engines.h"

#include <algorithm>
#include <cmath>
#include <deque>
#include <map>
#include <set>
#include <tuple>
#include <unordered_set>

namespace unp::building {

namespace {

constexpr float kClose = 1e-3f;

Point to_point(const Cell &c) { return { float(c.x), float(c.y), float(c.z) }; }

template <class F>
void each_cell(const Cell &at, const Cell &size, F f) {
	for (int z = 0; z < size.z; ++z) {
		for (int y = 0; y < size.y; ++y) {
			for (int x = 0; x < size.x; ++x) {
				f(Cell{ at.x + x, at.y + y, at.z + z });
			}
		}
	}
}

// The cells of a part's box along one side that a flat thing on that side lies over.
template <class F>
void each_under(const Cell &at, const Cell &size, int side, const std::vector<Point> &points, F f) {
	const int axis = side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
	float low_a = 1e9f, high_a = -1e9f, low_b = 1e9f, high_b = -1e9f;
	for (const Point &p : points) {
		low_a = std::min(low_a, p[a]), high_a = std::max(high_a, p[a]);
		low_b = std::min(low_b, p[b]), high_b = std::max(high_b, p[b]);
	}
	Cell cell = at;
	cell[axis] += side % 2 ? size[axis] - 1 : 0;
	for (int i = int(std::floor(low_a + kClose)); i < int(std::ceil(high_a - kClose)); ++i) {
		for (int k = int(std::floor(low_b + kClose)); k < int(std::ceil(high_b - kClose)); ++k) {
			Cell c = cell;
			c[a] += i;
			c[b] += k;
			f(c);
		}
	}
}

int floor_div(int a, int b) { return a >= 0 ? a / b : -((b - 1 - a) / b); }

// The area of a flat convex outline on a plane across `axis` that lies within the square of cells
// from (low_a, low_b) one cell across (in cells).
float area_in_square(const std::vector<Point> &points, int axis, float low_a, float low_b) {
	const int a = (axis + 1) % 3, b = (axis + 2) % 3;
	std::vector<std::pair<float, float>> poly;
	for (const Point &p : points) {
		poly.push_back({ p[a], p[b] });
	}
	// Cut by each edge of the square in turn (Sutherland-Hodgman).
	const float edges[4][3] = { { 1, 0, low_a }, { -1, 0, -(low_a + 1) }, { 0, 1, low_b }, { 0, -1, -(low_b + 1) } };
	for (const auto &edge : edges) {
		std::vector<std::pair<float, float>> kept;
		for (std::size_t i = 0; i < poly.size(); ++i) {
			const auto p = poly[i], q = poly[(i + 1) % poly.size()];
			const float dp = edge[0] * p.first + edge[1] * p.second - edge[2];
			const float dq = edge[0] * q.first + edge[1] * q.second - edge[2];
			if (dp >= 0) {
				kept.push_back(p);
			}
			if ((dp >= 0) != (dq >= 0)) {
				const float t = dp / (dp - dq);
				kept.push_back({ p.first + (q.first - p.first) * t, p.second + (q.second - p.second) * t });
			}
		}
		poly = kept;
		if (poly.size() < 3) {
			return 0;
		}
	}
	float twice = 0;
	for (std::size_t i = 0; i < poly.size(); ++i) {
		const auto p = poly[i], q = poly[(i + 1) % poly.size()];
		twice += p.first * q.second - q.first * p.second;
	}
	return std::abs(twice) * 0.5f;
}

} // namespace

// ------------------------------------------------------------------ parts and changes

float Part::volume() const {
	const Cell own = form().turned[turn].size, now = turned().size;
	if (setup == 0 && (form().window < 0 || !stretched())) {
		return form().volume * float(now.x * now.y * now.z) / float(own.x * own.y * own.z);
	}
	// Glass and frames are made anew stretched (Shape::window), engines by their setup: pyramids from 0 over every plane.
	float out = 0;
	for (const Piece &piece : turned().pieces) {
		for (const Piece::Plane &plane : piece.planes) {
			Point twice;
			for (std::size_t i = 2; i < plane.points.size(); ++i) {
				twice = twice + (plane.points[i - 1] - plane.points[0]).cross(plane.points[i] - plane.points[0]);
			}
			out += plane.offset * 0.5f * twice.length() / 3.0f;
		}
	}
	return out;
}

float Part::mass() const {
	if (form().drive == Drive::kEngine || form().drive == Drive::kManifold) {
		return engine_mass(form(), setup);
	}
	return form().weight > 0 ? form().weight * volume() / std::max(form().volume, 1e-6f) : volume() * kCell * kCell * kCell * material_density(material);
}

bool Build::track_under(const Cell &at, int shape, int turn, std::uint32_t body, int &back, int &ahead) const {
	back = ahead = 0;
	const Shape &form = shapes()[std::size_t(shape)];
	const Turned &turned = form.turned[std::size_t(turn)];
	if (form.rides <= 0) {
		return false;
	}
	const auto whole = [](const Point &p) { return Cell{ int(std::floor(p.x)), int(std::floor(p.y)), int(std::floor(p.z)) }; };
	const Cell way{ int(std::lround(turned.joint_axis.x)), int(std::lround(turned.joint_axis.y)), int(std::lround(turned.joint_axis.z)) };
	int axis = 0;
	while (axis < 2 && way[axis] == 0) {
		++axis;
	}
	// Track of its kind and body in this cell, running along `way` with its middle in line: a track,
	// or another carriage's own.
	const auto on_track = [&](const Cell &cell) {
		bool found = false;
		each_in(cell, [&](const Spot &spot) {
			const Part &part = m_parts.at(spot);
			const Turned &other = part.turned();
			const bool along = part.is_joint() ? std::fabs(other.joint_axis[axis]) > 0.5f : other.run_axis == axis;
			const Cell middle = whole(to_point(spot.at) + other.track_at);
			bool in_line = true;
			for (int k = 0; k < 3; ++k) {
				in_line = in_line && (k == axis || middle[k] == cell[k]);
			}
			found = found || (part.form().track == form.rides && part.body == body && along && in_line);
		});
		return found;
	};
	const Cell own = whole(to_point(at) + turned.track_at);
	const auto step = [&](int n) { return Cell{ own.x + way.x * n, own.y + way.y * n, own.z + way.z * n }; };
	constexpr int kMost = 2 * kReach;
	while (ahead < kMost && on_track(step(ahead + 1))) {
		++ahead;
	}
	while (back < kMost && on_track(step(-back - 1))) {
		++back;
	}
	return true;
}

Build::Refusal Build::why_not(const Cell &at, int shape, int turn, const Make &make) const {
	return why_not(at, shape, turn, make, nullptr);
}

Build::Refusal Build::why_not(const Cell &at, int shape, int turn, const Make &make, const Spot *leaving_out) const {
	if (!can_make(shape, turn, make)) {
		return Refusal::kNoSuchPart;
	}
	const Cell box = turned_of(shape, turn, make).size;
	for (int axis = 0; axis < 3; ++axis) {
		if (at[axis] < -kReach || at[axis] + box[axis] > kReach) {
			return Refusal::kTooFar;
		}
	}
	const Spot spot{ at, turn };
	if (m_parts.count(spot) && !(leaving_out && *leaving_out == spot)) { // a part is known by where it begins and its turn
		return Refusal::kTaken;
	}
	for (const Spot &other : in_the_way(at, shape, turn, make)) {
		if (!(leaving_out && *leaving_out == other)) {
			return Refusal::kTaken;
		}
	}
	if (shapes()[std::size_t(shape)].frame) {
		const Turned &frame = turned_of(shape, turn, make);
		if (!in_glass(at, frame, leaving_out)) {
			return Refusal::kNotOnGlass;
		}
		if (frame_there(at, shape, frame)) {
			return Refusal::kTaken;
		}
	}
	return m_parts.size() >= kMostParts + (leaving_out ? 1 : 0) ? Refusal::kTooMany : Refusal::kNone;
}

std::vector<Spot> Build::in_the_way(const Cell &at, int shape, int turn, const Make &make) const {
	std::vector<Spot> out;
	if (!can_make(shape, turn, make)) {
		return out;
	}
	const Turned &mine = turned_of(shape, turn, make);
	each_cell(at, mine.size, [&](const Cell &c) {
		each_in(c, [&](const Spot &other_at) {
			if (std::find(out.begin(), out.end(), other_at) != out.end()) {
				return;
			}
			if (other_at == Spot{ at, turn }) { // the same spot: taken, whatever the shapes
				out.push_back(other_at);
				return;
			}
			const Part &theirs = m_parts.at(other_at);
			const Shape &own = shapes()[std::size_t(shape)];
			if ((own.frame && (theirs.form().glass || theirs.form().frame)) || (theirs.form().frame && (own.glass || own.frame))) {
				return; // frames go into glass, and into each other where they meet
			}
			const Turned &other = theirs.turned();
			for (const Hull &a : mine.hulls) {
				for (const Hull &b : other.hulls) {
					if (overlap(a, to_point(at), b, to_point(other_at.at))) {
						out.push_back(other_at);
						return;
					}
				}
			}
		});
	});
	return out;
}

const Part *Build::part(const Spot &at) const {
	const auto found = m_parts.find(at);
	return found == m_parts.end() ? nullptr : &found->second;
}

const Part *Build::part(const Cell &at) const {
	const Part *best = nullptr;
	each_in(at, [&](const Spot &spot) {
		if (spot.at == at && (!best || spot.turn < best->turn)) {
			best = &m_parts.at(spot);
		}
	});
	return best;
}

const Part *Build::keyed(const Cell &key, Spot &at) const {
	const Part *best = nullptr;
	int best_worth = 0;
	each_in(key, [&](const Spot &spot) {
		const Part &part = m_parts.at(spot);
		const int worth = key_of(spot, part) == key ? 2 : spot.at == key ? 1 : 0;
		if (worth > best_worth || (worth > 0 && worth == best_worth && spot.turn < at.turn)) {
			best = &part;
			best_worth = worth;
			at = spot;
		}
	});
	return best;
}

bool Build::find(const Cell &cell, Spot &at) const {
	const auto found = m_cells.find(cell);
	if (found == m_cells.end()) {
		return false;
	}
	at = found->second;
	return true;
}

void Build::bounds(Cell &low, Cell &high) const {
	if (!m_bounds_known) {
		m_bounds_known = true;
		bool first = true;
		for (const auto &[spot, part] : m_parts) {
			const Cell &at = spot.at;
			const Cell end = at + part.turned().size;
			for (int axis = 0; axis < 3; ++axis) {
				m_low[axis] = first ? at[axis] : std::min(m_low[axis], at[axis]);
				m_high[axis] = first ? end[axis] - 1 : std::max(m_high[axis], end[axis] - 1);
			}
			first = false;
		}
	}
	low = m_low;
	high = m_high;
}

namespace {

std::uint64_t print_of(const Cell &at, const Part &part) {
	std::uint64_t h = 0xCBF29CE484222325ull;
	const auto take = [&h](std::uint32_t value) {
		h = (h ^ value) * 0x9E3779B97F4A7C15ull;
		h ^= h >> 32;
	};
	for (int axis = 0; axis < 3; ++axis) {
		take(std::uint32_t(at[axis]));
	}
	take(part.body);
	take(part.is_joint() ? part.head : 0x80000000u);
	take(std::uint32_t(part.shape) << 16 | std::uint32_t(part.flags) << 8 | part.turn);
	take(part.material);
	if (part.setup != 0) {
		take(part.setup);
	}
	for (int i = 0; i < part.form().paints; ++i) {
		take(part.paint[std::size_t(i)]);
	}
	if (part.stretched()) {
		const Cell size = part.turned().size;
		take(std::uint32_t(size.x) | std::uint32_t(size.y) << 10 | std::uint32_t(size.z) << 20);
	}
	return h;
}

} // namespace

void Build::put(const Cell &at, const Part &given) {
	Part part = given;
	if (!part.stretched()) {
		part.size = {}; // one way to say "as it is"
	}
	const Spot spot{ at, part.turn };
	m_print += print_of(at, part);
	const Cell size = part.turned().size;
	each_cell(at, size, [&](const Cell &c) {
		if (!m_cells.emplace(c, spot).second) {
			m_more.emplace(c, spot);
		}
	});
	if (m_parts.empty()) {
		m_bounds_known = false;
	} else if (m_bounds_known) {
		for (int axis = 0; axis < 3; ++axis) {
			m_low[axis] = std::min(m_low[axis], at[axis]);
			m_high[axis] = std::max(m_high[axis], at[axis] + size[axis] - 1);
		}
	}
	m_parts[spot] = part;
}

void Build::drop(const Spot &at) {
	const auto found = m_parts.find(at);
	if (found == m_parts.end()) {
		return;
	}
	m_print -= print_of(at.at, found->second);
	each_cell(at.at, found->second.turned().size, [&](const Cell &c) {
		const auto [from, to] = m_more.equal_range(c);
		const auto first = m_cells.find(c);
		if (first != m_cells.end() && first->second == at) { // another one takes its place
			if (from != to) {
				first->second = from->second;
				m_more.erase(from);
			} else {
				m_cells.erase(first);
			}
			return;
		}
		for (auto it = from; it != to; ++it) {
			if (it->second == at) {
				m_more.erase(it);
				return;
			}
		}
	});
	m_parts.erase(found);
	m_bounds_known = false;
}

void Build::apply(const Spot &at, const Part *now) {
	drop(at);
	if (now) {
		put(at.at, *now);
	}
}

bool Build::place(const Cell &at, const Part &given) {
	if (why_not(at, given.shape, given.turn, given.make()) != Refusal::kNone) {
		return false;
	}
	Part part = given;
	if (part.is_joint() && (part.head == 0 || part.head == part.body)) { // a joint's turning half is a body of its own
		part.head = new_body();
	}
	put(at, part);
	Change change;
	change.at = at;
	change.turn = part.turn;
	change.has = true;
	change.after = m_parts.at({ at, part.turn });
	m_step.push_back(change);
	return true;
}

bool Build::remove(const Spot &at) {
	const Part *old = part(at);
	if (!old) {
		return false;
	}
	Change change;
	change.at = at.at;
	change.turn = at.turn;
	change.had = true;
	change.before = *old;
	const std::size_t mark = m_step.size();
	m_step.push_back(change);
	const bool glass = old->form().glass;
	const Cell low = at.at, high = at.at + old->turned().size - Cell{ 1, 1, 1 };
	drop(at);
	if (glass && !m_holding_frames) {
		drop_loose_frames(low, high, mark);
	}
	return true;
}

bool Build::remove(const Cell &at) {
	const Part *old = part(at);
	return old && remove(Spot{ at, old->turn });
}

Build::Refusal Build::why_not_reshape(const Spot &at, const Cell &to, const Cell &size) const {
	const Part *old = part(at);
	if (!old) {
		return Refusal::kNoSuchPart;
	}
	return why_not(to, old->shape, old->turn, size, &at);
}

bool Build::reshape(const Spot &at, const Cell &to, const Cell &size) {
	if (why_not_reshape(at, to, size) != Refusal::kNone) {
		return false;
	}
	Part now = *part(at);
	now.size = size;
	if (to == at.at && now.turned().size == part(at)->turned().size) {
		return false; // as it was
	}
	const Cell old_low = at.at, old_high = at.at + part(at)->turned().size - Cell{ 1, 1, 1 };
	const std::size_t mark = m_step.size();
	m_holding_frames = true;
	remove(at);
	m_holding_frames = false;
	put(to, now);
	Change change;
	change.at = to;
	change.turn = now.turn;
	change.has = true;
	change.after = m_parts.at({ to, now.turn });
	m_step.push_back(change);
	if (now.form().glass) {
		drop_loose_frames(old_low, old_high, mark);
	}
	return true;
}

Cell Build::refit_at(const Spot &at, const Part &part, std::uint32_t setup) {
	const Point moved = part.turned().joint_point - turned_of(part.shape, part.turn, Make{ {}, setup }).joint_point;
	return at.at + Cell{ int(std::lround(moved.x)), int(std::lround(moved.y)), int(std::lround(moved.z)) };
}

std::vector<Spot> Build::refit_cost(const std::vector<Refit> &all) const {
	std::vector<Spot> out, sections;
	for (const Refit &one : all) {
		sections.push_back(one.at);
	}
	for (const Refit &one : all) {
		const Part *old = part(one.at);
		if (old == nullptr || !can_make(old->shape, old->turn, Make{ {}, one.setup }) || old->setup == one.setup) {
			continue;
		}
		const auto add = [&](const Spot &spot) {
			if (std::find(out.begin(), out.end(), spot) == out.end() && std::find(sections.begin(), sections.end(), spot) == sections.end()) {
				out.push_back(spot);
			}
		};
		const Cell to = refit_at(one.at, *old, one.setup);
		for (const Spot &other : in_the_way(to, old->shape, old->turn, Make{ {}, one.setup })) {
			add(other);
		}
		// Manifolds that are on a port there no longer is.
		const Turned &now = turned_of(old->shape, old->turn, Make{ {}, one.setup });
		for (const Spot &on : manifolds_on(*this, { one.at })) {
			const Port &theirs = part(on)->turned().ports[0];
			const bool stays = std::any_of(now.ports.begin(), now.ports.end(), [&](const Port &port) {
				return port.kind == theirs.kind && (to_point(to) + port.at - to_point(on.at) - theirs.at).length() < 0.05f && port.way.dot(theirs.way) < -0.9f;
			});
			if (!stays) {
				add(on);
			}
		}
	}
	return out;
}

Build::Refusal Build::why_not_refit(const std::vector<Refit> &all) const {
	for (const Refit &one : all) {
		const Part *old = part(one.at);
		if (old == nullptr || old->form().drive != Drive::kEngine || !can_make(old->shape, old->turn, Make{ {}, one.setup })) {
			return Refusal::kNoSuchPart;
		}
		const Cell to = refit_at(one.at, *old, one.setup), box = turned_of(old->shape, old->turn, Make{ {}, one.setup }).size;
		for (int axis = 0; axis < 3; ++axis) {
			if (to[axis] < -kReach || to[axis] + box[axis] > kReach) {
				return Refusal::kTooFar;
			}
		}
	}
	return Refusal::kNone;
}

bool Build::refit(const std::vector<Refit> &all) {
	if (why_not_refit(all) != Refusal::kNone) {
		return false;
	}
	for (const Spot &spot : refit_cost(all)) {
		remove(spot);
	}
	std::vector<std::pair<Cell, Part>> made;
	for (const Refit &one : all) {
		const Part old = *part(one.at);
		if (old.setup == one.setup) {
			continue;
		}
		made.push_back({ refit_at(one.at, old, one.setup), old });
		made.back().second.setup = one.setup;
		made.back().second.size = {};
		remove(one.at);
	}
	for (const auto &[at, now] : made) { // (all old ones are gone: two may have swapped)
		place(at, now);
	}
	return !made.empty();
}

bool Build::set_paint(const Spot &at, int paint, std::uint32_t color) {
	const auto found = m_parts.find(at);
	if (found == m_parts.end() || paint < 0 || paint >= found->second.form().paints || found->second.paint[std::size_t(paint)] == color) {
		return false;
	}
	Change change;
	change.at = at.at;
	change.turn = at.turn;
	change.had = change.has = true;
	change.before = found->second;
	found->second.paint[std::size_t(paint)] = color;
	change.after = found->second;
	m_print += print_of(at.at, change.after) - print_of(at.at, change.before);
	// Several faces of one part in one step are one change.
	if (!m_step.empty() && m_step.back().spot() == at && m_step.back().has) {
		m_step.back().after = change.after;
	} else {
		m_step.push_back(change);
	}
	return true;
}

bool Build::set_material(const Spot &at, int material) {
	const auto found = m_parts.find(at);
	if (found == m_parts.end() || material < 0 || material >= kMaterials || found->second.material == material || found->second.form().weight > 0) {
		return false;
	}
	Change change;
	change.at = at.at;
	change.turn = at.turn;
	change.had = change.has = true;
	change.before = found->second;
	found->second.material = std::uint8_t(material);
	change.after = found->second;
	m_print += print_of(at.at, change.after) - print_of(at.at, change.before);
	// Just placed or painted in this step: one change.
	if (!m_step.empty() && m_step.back().spot() == at && m_step.back().has) {
		m_step.back().after = change.after;
	} else {
		m_step.push_back(change);
	}
	return true;
}

void Build::mass_of(float &mass, Point &centre) const {
	mass = 0;
	Point moment; // kg m
	for (const auto &[spot, part] : m_parts) {
		// The middle of its pieces: each plane with the corner of the part as a pyramid (its volume
		// offset * area / 3, its middle 3/4 of the way to the plane's), signed by the plane's offset.
		float volume = 0;
		Point sum;
		for (const Piece &piece : part.turned().pieces) {
			if (piece.ramp) { // weighs nothing: what is seen does
				continue;
			}
			for (const Piece::Plane &plane : piece.planes) {
				float area = 0;
				Point middle;
				for (std::size_t i = 2; i < plane.points.size(); ++i) {
					const float a = 0.5f * (plane.points[i - 1] - plane.points[0]).cross(plane.points[i] - plane.points[0]).length();
					area += a;
					middle = middle + (plane.points[0] + plane.points[i - 1] + plane.points[i]) * (a / 3.0f);
				}
				if (area <= 0) {
					continue;
				}
				const float v = plane.offset * area / 3.0f;
				volume += v;
				sum = sum + middle * (0.75f * v / area);
			}
		}
		const Cell size = part.turned().size;
		const Point own = std::fabs(volume) > 1e-6f ? sum * (1.0f / volume) : Point{ float(size.x), float(size.y), float(size.z) } * 0.5f;
		const float m = part.mass();
		mass += m;
		moment = moment + (Point{ float(spot.at.x), float(spot.at.y), float(spot.at.z) } + own) * (m * kCell);
	}
	centre = mass > 0 ? moment * (1.0f / mass) : Point{};
}

bool Build::set_flags(const Spot &at, std::uint8_t flags) {
	const auto found = m_parts.find(at);
	if (found == m_parts.end() || found->second.form().joint == Joint::kNone || found->second.flags == flags) {
		return false;
	}
	Change change;
	change.at = at.at;
	change.turn = at.turn;
	change.had = change.has = true;
	change.before = found->second;
	found->second.flags = flags;
	change.after = found->second;
	m_print += print_of(at.at, change.after) - print_of(at.at, change.before);
	m_step.push_back(change);
	return true;
}

bool Build::has_body(std::uint32_t body) const {
	return body == 0 || std::any_of(m_parts.begin(), m_parts.end(), [body](const auto &one) {
		return one.second.body == body || (one.second.is_joint() && one.second.head == body);
	});
}

std::uint32_t Build::new_body() const {
	for (;;) {
		m_seed ^= m_seed << 13;
		m_seed ^= m_seed >> 7;
		m_seed ^= m_seed << 17;
		const std::uint32_t body = std::uint32_t(m_seed >> 33) | 1u; // 31 bits, never 0
		if (!has_body(body)) {
			return body;
		}
	}
}

Build::MergeRefusal Build::why_not_merge(std::uint32_t a, std::uint32_t b) const {
	if (a == b) {
		return MergeRefusal::kSame;
	}
	if (!has_body(a) || !has_body(b)) {
		return MergeRefusal::kNoSuchBody;
	}
	const auto merged = [a, b](std::uint32_t body) { return body == a ? b : body; };
	std::vector<std::pair<std::uint32_t, std::uint32_t>> joints; // foot, turning half: as they would be
	for (const auto &[at, part] : m_parts) {
		if (part.is_joint()) {
			const std::uint32_t foot = merged(part.body), turning = merged(part.head);
			if (foot == turning) {
				return MergeRefusal::kOwnJoint;
			}
			joints.push_back({ foot, turning });
		}
	}
	std::unordered_map<std::uint32_t, std::uint32_t> root; // which bodies joints join, to find loops
	const auto find = [&root](std::uint32_t body) {
		for (auto it = root.find(body); it != root.end() && it->second != body; it = root.find(body)) {
			body = it->second;
		}
		return body;
	};
	for (const auto &[foot, turning] : joints) {
		const std::uint32_t x = find(foot), y = find(turning);
		if (x == y) {
			return MergeRefusal::kLoop;
		}
		root[x] = y;
		root.emplace(y, y);
	}
	return MergeRefusal::kNone;
}

int Build::merge_bodies(std::uint32_t a, std::uint32_t b) {
	if (why_not_merge(a, b) != MergeRefusal::kNone) {
		return 0;
	}
	if (a == 0) { // the main one stays
		std::swap(a, b);
	}
	std::vector<Spot> moved;
	for (const auto &[at, part] : m_parts) {
		if (part.body == a || (part.is_joint() && part.head == a)) {
			moved.push_back(at);
		}
	}
	for (const Spot &at : moved) {
		Part &part = m_parts.at(at);
		Change change;
		change.at = at.at;
		change.turn = at.turn;
		change.had = change.has = true;
		change.before = part;
		m_print -= print_of(at.at, part);
		if (part.body == a) {
			part.body = b;
		}
		if (part.is_joint() && part.head == a) {
			part.head = b;
		}
		m_print += print_of(at.at, part);
		change.after = part;
		m_step.push_back(change);
	}
	return int(moved.size());
}

const Step &Build::end(int most_undo) {
	if (!m_step.empty()) {
		m_done.push_back(m_step);
		m_undone.clear();
		if (int(m_done.size()) > std::max(1, most_undo)) {
			m_done.erase(m_done.begin(), m_done.end() - std::max(1, most_undo));
		}
	}
	return m_step;
}

Step Build::revert(const Step &step, bool back) {
	Step done;
	const auto one = [&](const Change &change) {
		Change now;
		now.at = change.at;
		now.turn = change.turn;
		now.had = back ? change.has : change.had;
		now.has = back ? change.had : change.has;
		now.before = back ? change.after : change.before;
		now.after = back ? change.before : change.after;
		const Part *here = part(change.spot());
		if (now.had ? !here || !(*here == now.before) : here != nullptr) {
			return; // it isn't what this step left
		}
		if (!now.had && why_not(now.at, now.after.shape, now.after.turn, now.after.make()) != Refusal::kNone) {
			return;
		}

		apply(now.spot(), now.has ? &now.after : nullptr);
		done.push_back(now);
	};
	if (back) {
		std::for_each(step.rbegin(), step.rend(), one);
	} else {
		std::for_each(step.begin(), step.end(), one);
	}
	return done;
}

Step Build::undo() {
	if (m_done.empty()) {
		return {};
	}
	m_undone.push_back(m_done.back());
	m_done.pop_back();
	return revert(m_undone.back(), true);
}

Step Build::redo() {
	if (m_undone.empty()) {
		return {};
	}
	m_done.push_back(m_undone.back());
	m_undone.pop_back();
	return revert(m_done.back(), false);
}

void Build::forget_steps() {
	m_done.clear();
	m_undone.clear();
	m_step.clear();
}

void Build::clear() {
	m_parts.clear();
	m_print = 0;
	m_cells.clear();
	m_more.clear();
	m_low = m_high = {};
	m_bounds_known = true;
	forget_steps();
}

void Build::move(const Cell &by) {
	const std::unordered_map<Spot, Part, SpotHash> old = std::move(m_parts);
	m_parts.clear();
	m_print = 0;
	m_cells.clear();
	m_more.clear();
	forget_steps();
	for (const auto &[at, part] : old) {
		put(at.at + by, part);
	}
	m_bounds_known = false;
}

// ------------------------------------------------------------------ finding

bool Build::cast(const Point &from, const Point &way, Hit &out, const std::vector<bool> *shapes) const {
	if (m_parts.empty() || way.length() < 1e-6f) {
		return false;
	}
	const Point dir = way.normalized();
	const Point start = from * (1.0f / kCell);
	Cell low, high;
	bounds(low, high);
	float enter = 0.0f, leave = 1e9f;
	for (int axis = 0; axis < 3; ++axis) {
		const float a = float(low[axis]) - start[axis], b = float(high[axis] + 1) - start[axis];
		if (std::fabs(dir[axis]) < 1e-7f) {
			if (a > 0.0f || b < 0.0f) {
				return false;
			}
			continue;
		}
		enter = std::max(enter, std::min(a / dir[axis], b / dir[axis]));
		leave = std::min(leave, std::max(a / dir[axis], b / dir[axis]));
	}
	if (enter > leave) {
		return false;
	}
	const Point entry = start + dir * (enter + 1e-4f);
	Cell cell;
	Point next{ 1e9f, 1e9f, 1e9f }, gap{ 1e9f, 1e9f, 1e9f };
	for (int axis = 0; axis < 3; ++axis) {
		cell[axis] = std::clamp(int(std::floor(entry[axis])), low[axis], high[axis]);
		if (std::fabs(dir[axis]) > 1e-7f) {
			gap[axis] = std::fabs(1.0f / dir[axis]);
			next[axis] = enter + (dir[axis] > 0 ? float(cell[axis] + 1) - entry[axis] : entry[axis] - float(cell[axis])) * gap[axis];
		}
	}
	// A frame is hit a little before what it lies in (it is in glass, face to face with it), so that
	// it is easy to paint; of things alike as near, the one that is drawn (Build::trimmed()).
	constexpr float kPrefer = 0.05f; // cells
	float best = 1e9f;
	int best_rank = 3; // 0: a frame's end, 1: a frame, 2: anything else
	Spot best_spot;
	const auto earlier = [](const Spot &a, const Spot &b) { return std::tie(a.at.x, a.at.y, a.at.z, a.turn) < std::tie(b.at.x, b.at.y, b.at.z, b.turn); };
	std::vector<Spot> tried, here;
	while (true) {
		const float until = std::min({ next.x, next.y, next.z });
		here.clear();
		each_in(cell, [&](const Spot &at) {
			if (std::find(tried.begin(), tried.end(), at) == tried.end()) {
				here.push_back(at);
			}
		});
		if (tried.size() > 64) { // only those of the last cells can come again
			tried.erase(tried.begin(), tried.begin() + 32);
		}
		for (const Spot &spot : here) {
			tried.push_back(spot);
			const Part &part = m_parts.at(spot);
			if (shapes != nullptr && !(*shapes)[std::size_t(part.shape)]) {
				continue;
			}
			const Cell &at = spot.at;
			const Point local = start - to_point(at);
			// Where the ray meets a face of it (`t` along it from `start`), if nearer than the best yet.
			const auto meets = [&](const Face &face, float &t, Point &p) {
				const float against = face.normal.dot(dir);
				if (against > -1e-6f) {
					return false;
				}
				t = (face.normal.dot(face.points[0]) - face.normal.dot(local)) / against;
				p = local + dir * t;
				bool inside = t >= 0.0f;
				for (std::size_t i = 0; inside && i < face.points.size(); ++i) {
					const Point &a = face.points[i], &b = face.points[(i + 1) % face.points.size()];
					inside = (b - a).cross(p - a).dot(face.normal) > -1e-4f;
				}
				return inside;
			};
			const auto take = [&](float t, float score, int rank, const Point &p, const Point &normal, int paint, bool moving) {
				best = score;
				best_rank = rank;
				best_spot = spot;
				out.part = at;
				out.turn = spot.turn;
				out.paint = paint;
				out.moving = moving;
				out.distance = t * kCell;
				out.point = (p + to_point(at)) * kCell;
				out.normal = normal;
				// The way out: where the face looks most; a slope as steep as it is wide leads up.
				float most = 0.0f;
				for (const int axis : { 1, 0, 2 }) {
					if (std::fabs(normal[axis]) > most + 0.01f) {
						most = std::fabs(normal[axis]);
						out.side = axis * 2 + (normal[axis] > 0 ? 1 : 0);
					}
				}
				const Point in = p + to_point(at) - normal * 0.01f;
				const Cell size = part.turned().size;
				for (int axis = 0; axis < 3; ++axis) {
					out.free[axis] = std::clamp(int(std::floor(in[axis])), at[axis], at[axis] + size[axis] - 1);
				}
				const int axis = out.side / 2;
				out.free[axis] = out.side % 2 ? at[axis] + size[axis] : at[axis] - 1;
				if (part.form().drive == Drive::kEngine) { // the first cell that way with room beside its cylinders
					const Hull cell = hull_of({ { 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 }, { 1, 1, 0 }, { 0, 0, 1 }, { 1, 0, 1 }, { 0, 1, 1 }, { 1, 1, 1 } });
					const auto taken = [&](const Cell &c) {
						return std::any_of(part.turned().hulls.begin(), part.turned().hulls.end(), [&](const Hull &hull) { return overlap(hull, to_point(at), cell, to_point(c)); });
					};
					Cell c = out.free;
					for (c[axis] = int(std::floor(in[axis])); c[axis] != out.free[axis] && taken(c);) {
						c[axis] += out.side % 2 ? 1 : -1;
					}
					out.free = c;
				}
				const Point front = p + to_point(at) + normal * 0.02f;
				out.front = { int(std::floor(front.x)), int(std::floor(front.y)), int(std::floor(front.z)) };
			};
			const auto beaten = [&](float score, int rank) {
				return score > best + 1e-4f || (score > best - 1e-4f && (rank > best_rank || (rank == best_rank && !earlier(spot, best_spot))));
			};
			if (part.form().ladder >= 0) {
				// A ladder is its whole box (it is thin bars, hard to hit): where the ray goes into
				// it, the colour of the bar it meets in there (the first, if it meets none).
				const Cell size = part.turned().size;
				float in_at = -1e9f, out_at = 1e9f;
				int across = -1;
				for (int axis = 0; axis < 3; ++axis) {
					if (std::fabs(dir[axis]) < 1e-7f) {
						if (local[axis] < 0.0f || local[axis] > float(size[axis])) {
							in_at = 1e9f;
						}
						continue;
					}
					const float a = -local[axis] / dir[axis], b = (float(size[axis]) - local[axis]) / dir[axis];
					if (std::min(a, b) > in_at) {
						in_at = std::min(a, b);
						across = axis;
					}
					out_at = std::min(out_at, std::max(a, b));
				}
				if (across < 0 || in_at < 0.0f || in_at > out_at || beaten(in_at, 2)) {
					continue;
				}
				int paint = 0;
				float nearest = 1e9f;
				for (const Face &face : part.turned().faces) {
					float t = 0;
					Point p;
					if (meets(face, t, p) && t < nearest) {
						nearest = t;
						paint = paint_of(spot, part, face);
					}
				}
				Point normal;
				normal[across] = dir[across] > 0 ? -1.0f : 1.0f;
				take(in_at, in_at, 2, local + dir * in_at, normal, paint, false);
				continue;
			}
			for (const Face &face : part.turned().faces) {
				const bool frame = part.form().frame;
				const int rank = frame ? (face.joint ? 0 : 1) : 2;
				float t = 0;
				Point p;
				if (!meets(face, t, p) || beaten(t - (frame ? kPrefer : 0.0f), rank)) {
					continue;
				}
				take(t, t - (frame ? kPrefer : 0.0f), rank, p, face.normal, paint_of(spot, part, face), face.moving);
			}
		}
		if (best + kPrefer <= until + 1e-3f) {
			return true;
		}
		const int axis = next.x <= next.y && next.x <= next.z ? 0 : next.y <= next.z ? 1 : 2;
		cell[axis] += dir[axis] > 0 ? 1 : -1;
		next[axis] += gap[axis];
		if (cell[axis] < low[axis] || cell[axis] > high[axis]) {
			return best < 1e8f;
		}
	}
}

std::vector<Spot> Build::parts_in(const Cell &low, const Cell &high) const {
	std::vector<Spot> out;
	const double cells = double(high.x - low.x + 1) * (high.y - low.y + 1) * (high.z - low.z + 1);
	if (cells < double(m_parts.size()) * 4.0) {
		std::unordered_set<Spot, SpotHash> seen;
		each_cell(low, high - low + Cell{ 1, 1, 1 }, [&](const Cell &c) {
			each_in(c, [&](const Spot &at) {
				if (seen.insert(at).second) {
					out.push_back(at);
				}
			});
		});
		return out;
	}
	for (const auto &[spot, part] : m_parts) {
		const Cell &at = spot.at;
		const Cell end = at + part.turned().size;
		if (at.x <= high.x && at.y <= high.y && at.z <= high.z && end.x > low.x && end.y > low.y && end.z > low.z) {
			out.push_back(spot);
		}
	}
	return out;
}

std::vector<std::pair<Spot, int>> Build::outer_faces() const {
	std::vector<std::pair<Spot, int>> out;
	if (m_parts.empty()) {
		return out;
	}
	Cell low, high;
	bounds(low, high);
	low = low - Cell{ 1, 1, 1 };
	const Cell size = high + Cell{ 2, 2, 2 } - low;
	const std::size_t total = std::size_t(size.x) * std::size_t(size.y) * std::size_t(size.z);
	const auto index = [&](const Cell &c) {
		return std::size_t(c.x - low.x) + std::size_t(size.x) * (std::size_t(c.y - low.y) + std::size_t(size.y) * std::size_t(c.z - low.z));
	};
	// Air that is connected to the outside, going through cells that aren't filled up.
	std::vector<bool> air(total, false);
	std::vector<Cell> open{ low };
	air[0] = true;
	while (!open.empty()) {
		const Cell c = open.back();
		open.pop_back();
		for (int side = 0; side < kSides; ++side) {
			const Cell n = c + side_step(side);
			bool out_of_it = false;
			for (int axis = 0; axis < 3; ++axis) {
				out_of_it |= n[axis] < low[axis] || n[axis] >= low[axis] + size[axis];
			}
			if (out_of_it || air[index(n)] || side_filled(c, side, kAnyBody) || side_filled(n, side ^ 1, kAnyBody)) {
				continue;
			}
			air[index(n)] = true;
			open.push_back(n);
		}
	}
	for (const auto &[spot, part] : m_parts) {
		const Cell &at = spot.at;
		std::array<bool, kPaints> seen{};
		for (const Face &face : part.turned().faces) {
			if (seen[std::size_t(face.paint)]) {
				continue;
			}
			bool free = false;
			if (face.side >= 0) {
				each_under(at, part.turned().size, face.side, face.points, [&](const Cell &c) { free |= air[index(c + side_step(face.side))]; });
			} else {
				each_cell(at, part.turned().size, [&](const Cell &c) { free |= air[index(c)]; });
			}
			if (free) {
				seen[std::size_t(face.paint)] = true;
				out.push_back({ spot, face.paint });
			}
		}
	}
	return out;
}

// ------------------------------------------------------------------ bodies

std::vector<BodyPlan> Build::bodies() const {
	// Every body there is: the main one, those of parts, those of the turning halves of joints.
	std::set<std::uint32_t> ids;
	std::vector<std::pair<Cell, const Part *>> joints; // (joints are boxed: one begins in a cell at most)
	for (const auto &[at, part] : m_parts) {
		if (part.body != 0) {
			ids.insert(part.body);
		}
		if (part.is_joint() && part.head != 0) {
			ids.insert(part.head);
			joints.push_back({ at.at, &part });
		}
	}
	std::sort(joints.begin(), joints.end(), [](const auto &p, const auto &q) { return std::tie(p.first.x, p.first.y, p.first.z, p.second->turn) < std::tie(q.first.x, q.first.y, q.first.z, q.second->turn); });
	std::vector<BodyPlan> all(1);
	std::unordered_map<std::uint32_t, int> index{ { 0u, 0 } };
	for (const std::uint32_t id : ids) {
		BodyPlan body;
		body.id = id;
		body.main = false;
		index[id] = int(all.size());
		all.push_back(body);
	}
	std::vector<std::vector<int>> holds(all.size()); // the joints whose foot is on each body
	std::vector<bool> held(all.size(), false);
	for (std::size_t j = 0; j < joints.size(); ++j) {
		const Part &part = *joints[j].second;
		if (part.head != part.body) {
			holds[std::size_t(index[part.body])].push_back(int(j));
			held[std::size_t(index[part.head])] = true;
		}
	}
	// From the main body and the loose ones, whatever hangs on them, parents first.
	std::vector<int> order, parent_of(all.size(), -1);
	std::vector<bool> seen(all.size(), false);
	std::deque<int> next;
	const auto start = [&](int body) {
		if (!seen[std::size_t(body)]) {
			seen[std::size_t(body)] = true;
			all[std::size_t(body)].loose = body != 0;
			next.push_back(body);
		}
	};
	const auto spread = [&]() {
		while (!next.empty()) {
			const int at = next.front();
			next.pop_front();
			order.push_back(at);
			for (const int j : holds[std::size_t(at)]) {
				const Cell &cell = joints[std::size_t(j)].first;
				const Part &part = *joints[std::size_t(j)].second;
				BodyPlan &body = all[std::size_t(index[part.head])];
				if (seen[std::size_t(index[part.head])]) { // held already (only older files): this one doesn't turn it
					continue;
				}
				seen[std::size_t(index[part.head])] = true;
				parent_of[std::size_t(index[part.head])] = at;
				body.primary = (part.flags & Part::kPrimary) != 0;
				body.joint = cell;
				body.joint_turn = part.turn;
				body.key = key_of(Spot{ cell, part.turn }, part);
				body.kind = part.form().joint;
				body.axis = part.turned().joint_axis;
				body.hinge = (to_point(cell) + part.turned().joint_point) * kCell;
				body.low = part.form().low;
				body.high = part.form().high;
				if (part.flags & Part::kReversed) { // the same way round, counted the other way
					body.axis = body.axis * -1.0f;
					body.low = -part.form().high;
					body.high = -part.form().low;
				}
				body.large = part.turned().size.x * part.turned().size.y * part.turned().size.z > 1;
				body.torque = part.form().torque;
				body.shape = part.shape;
				body.paint.assign(part.paint.begin(), part.paint.begin() + part.form().paints);
				if (body.kind == Joint::kSlider) { // as far as its track and the tracks in line with it go
					int back = 0, ahead = 0;
					track_under(cell, part.shape, part.turn, part.body, back, ahead);
					body.low = -float(back) * kCell;
					body.high = float(ahead) * kCell;
				}
				next.push_back(index[part.head]);
			}
		}
	};
	start(0);
	spread();
	for (std::size_t i = 1; i < all.size(); ++i) {
		if (!held[i]) {
			start(int(i));
			spread();
		}
	}
	for (std::size_t i = 1; i < all.size(); ++i) { // held only in a loop of joints: loose
		if (!seen[i]) {
			start(int(i));
			spread();
		}
	}
	for (const auto &[at, part] : m_parts) {
		BodyPlan &body = all[std::size_t(index[part.body])];
		body.volume += part.volume() * kCell * kCell * kCell;
		body.mass += part.mass();
		body.parts += 1;
	}
	std::vector<int> place(all.size());
	for (std::size_t i = 0; i < order.size(); ++i) {
		place[std::size_t(order[i])] = int(i);
	}
	std::vector<BodyPlan> out;
	for (const int from : order) {
		out.push_back(all[std::size_t(from)]);
		const int parent = parent_of[std::size_t(from)];
		out.back().parent = parent < 0 ? 0 : place[std::size_t(parent)];
		if (out.back().loose) {
			out.back().kind = Joint::kNone;
		}
	}
	return out;
}

// ------------------------------------------------------------------ the picture

// Whether two outlines are the same, one shifted by `shift`.
static bool same_points(const std::vector<Point> &a, const Point &shift, const std::vector<Point> &b) {
	return a.size() == b.size() && std::all_of(a.begin(), a.end(), [&](const Point &p) {
		return std::any_of(b.begin(), b.end(), [&](const Point &q) { return (p + shift - q).length() < kClose; });
	});
}

// (The turning half of a joint that nothing is built on is a body of its own all the same.)
bool Build::outline_behind(const Spot &spot, const Part &part, int side, const std::vector<Point> &points, bool moving, bool with_glass,
		bool with_frames) const {
	bool found = false;
	const Cell &at = spot.at;
	each_under(at, part.turned().size, side, points, [&](const Cell &c) {
		if (found) {
			return;
		}
		each_in(c + side_step(side), [&](const Spot &other_spot) { // every part there: a cell can be shared
			const Part &other = m_parts.at(other_spot);
			const Point shift = to_point(at - other_spot.at);
			if (other.form().frame && !with_frames) {
				return;
			}
			for (const Face &face : other.turned().faces) {
				if (found || face.side != (side ^ 1) || part.body_of(moving) != other.body_of(face.moving) || (face.glass && !with_glass)) {
					continue;
				}
				found |= same_points(points, shift, face.points);
			}
		});
	});
	return found;
}

bool Build::face_against(const Spot &spot, const Part &part, const Face &face, bool with_glass, bool with_frames) const {
	bool found = false;
	std::vector<Spot> tried;
	each_cell(spot.at, part.turned().size, [&](const Cell &c) {
		each_in(c, [&](const Spot &other_spot) {
			if (found || other_spot == spot || std::find(tried.begin(), tried.end(), other_spot) != tried.end()) {
				return;
			}
			tried.push_back(other_spot);
			const Part &other = m_parts.at(other_spot);
			if (other.form().frame && !with_frames) {
				return;
			}
			const Point shift = to_point(spot.at - other_spot.at);
			for (const Face &theirs : other.turned().faces) {
				if (!found && theirs.normal.dot(face.normal) < -0.9999f && part.body_of(face.moving) == other.body_of(theirs.moving) && (with_glass || !theirs.glass)) {
					found = same_points(face.points, shift, theirs.points);
				}
			}
		});
	});
	return found;
}

bool Build::side_filled(const Cell &behind, int side, std::int64_t body, bool with_glass, bool with_frames) const {
	const int axis = side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
	const float plane = float(behind[axis] + side % 2); // where that side of the cell is
	bool covers = false;
	float area = 0;
	each_in(behind, [&](const Spot &other_spot) {
		const Part &other = m_parts.at(other_spot);
		const Cell &other_at = other_spot.at;
		if (covers || (body != kAnyBody && std::int64_t(other.body) != body) || (other.form().frame && !with_frames)) {
			return;
		}
		if ((with_glass || !other.form().glass) && other.turned().covers_at(side, behind - other_at)) {
			covers = true;
			return;
		}
		for (const Face &face : other.turned().faces) { // parts can't overlap, so faces on one plane don't either
			if (face.side != side || face.moving || (face.glass && !with_glass) || std::abs(face.points[0][axis] + float(other_at[axis]) - plane) > kClose) {
				continue;
			}
			std::vector<Point> placed;
			for (const Point &p : face.points) {
				placed.push_back(p + to_point(other_at));
			}
			area += area_in_square(placed, axis, float(behind[a]), float(behind[b]));
		}
	});
	return covers || area > 1.0f - kClose;
}

bool Build::hidden(const Spot &spot, const Part &part, const Face &face, bool drawing) const {
	const bool with_glass = !drawing || face.glass, with_frames = drawing;
	if (face.side < 0 && face.detail) {
		return false;
	}
	if (face.side < 0) {
		return face_against(spot, part, face, with_glass, with_frames);
	}
	bool all = true;
	each_under(spot.at, part.turned().size, face.side, face.points, [&](const Cell &c) {
		all = all && side_filled(c + side_step(face.side), face.side ^ 1, part.body_of(face.moving), with_glass, with_frames);
	});
	return all || outline_behind(spot, part, face.side, face.points, face.moving, with_glass, with_frames);
}

struct Build::Drawn {
	std::vector<std::int32_t> near, far; // indices of what is only there near by, and only far away
	bool with_far = false;
	int apart = kAllApart; // only faces of this (Piece::apart)
	// Whole squares by the plane they are on: (side, place along it, colour, body) -> (a, b).
	std::map<std::tuple<int, int, std::uint32_t, float>, std::vector<std::pair<int, int>>> squares;
	Mesh mesh;
	Drawn *glass = nullptr; // where glass goes (it may be this one); none: it isn't drawn
	Drawn *dark = nullptr;  // glass in the walls of a hidden space (Filling), which isn't seen through; none: with the rest
};

namespace {

// A convex outline (cells) of `poly` on its plane less the convex outline `cut` on the same plane:
// the convex pieces left. `u`, `v`: two ways along the plane.
std::vector<std::vector<Point>> less(const std::vector<Point> &poly, const std::vector<Point> &cut, const Point &u, const Point &v) {
	const auto keep = [&](const std::vector<Point> &in, const Point &p, const Point &q, float sign) { // the side of p -> q
		std::vector<Point> out;
		const auto side = [&](const Point &x) {
			const float ax = (q - p).dot(u), ay = (q - p).dot(v), bx = (x - p).dot(u), by = (x - p).dot(v);
			return sign * (ax * by - ay * bx);
		};
		for (std::size_t i = 0; i < in.size(); ++i) {
			const Point a = in[i], b = in[(i + 1) % in.size()];
			const float da = side(a), db = side(b);
			if (da >= 0) {
				out.push_back(a);
			}
			if ((da >= 0) != (db >= 0)) {
				out.push_back(a + (b - a) * (da / (da - db)));
			}
		}
		return out;
	};
	const auto area = [&](const std::vector<Point> &in) {
		float twice = 0;
		for (std::size_t i = 0; i + 2 < in.size(); ++i) {
			const Point a = in[i + 1] - in[0], b = in[i + 2] - in[0];
			twice += a.dot(u) * b.dot(v) - a.dot(v) * b.dot(u);
		}
		return twice * 0.5f;
	};
	const float turning = area(cut) >= 0 ? 1.0f : -1.0f; // which side of its edges is inside it
	std::vector<std::vector<Point>> out;
	std::vector<Point> rest = poly;
	for (std::size_t i = 0; i < cut.size() && rest.size() >= 3; ++i) {
		const Point p = cut[i], q = cut[(i + 1) % cut.size()];
		const std::vector<Point> outside = keep(rest, p, q, -turning);
		if (outside.size() >= 3 && std::fabs(area(outside)) > 1e-6f) {
			out.push_back(outside);
		}
		rest = keep(rest, p, q, turning);
	}
	return out;
}

// The convex outline (in order round it) of points on a plane.
std::vector<Point> round_outline(std::vector<Point> points, const Point &u, const Point &v) {
	std::vector<Point> unique;
	for (const Point &p : points) {
		if (std::none_of(unique.begin(), unique.end(), [&](const Point &q) { return (q - p).length() < 1e-4f; })) {
			unique.push_back(p);
		}
	}
	if (unique.size() < 3) {
		return {};
	}
	Point middle;
	for (const Point &p : unique) {
		middle = middle + p;
	}
	middle = middle * (1.0f / float(unique.size()));
	std::sort(unique.begin(), unique.end(), [&](const Point &p, const Point &q) {
		return std::atan2((p - middle).dot(v), (p - middle).dot(u)) < std::atan2((q - middle).dot(v), (q - middle).dot(u));
	});
	// Corners on a straight line between others go.
	std::vector<Point> out;
	for (std::size_t i = 0; i < unique.size(); ++i) {
		const Point a = unique[(i + unique.size() - 1) % unique.size()], b = unique[i], c = unique[(i + 1) % unique.size()];
		const Point ab = b - a, bc = c - b;
		if (std::fabs(ab.dot(u) * bc.dot(v) - ab.dot(v) * bc.dot(u)) > 1e-7f) {
			out.push_back(b);
		}
	}
	return out.size() >= 3 ? out : std::vector<Point>{};
}

} // namespace

std::vector<std::vector<Point>> Build::trimmed(const Spot &spot, const Part &part, const Face &face) const {
	constexpr float kOn = 1e-3f;
	const Point n = face.normal;
	const Point u = (std::fabs(n.x) < 0.9f ? Point{ 1, 0, 0 } : Point{ 0, 1, 0 }).cross(n).normalized(), v = n.cross(u);
	std::vector<Point> poly;
	for (const Point &p : face.points) {
		poly.push_back(p + to_point(spot.at));
	}
	const float plane = n.dot(poly[0]);
	const std::uint32_t body = part.body_of(face.moving);
	Point low = poly[0], high = poly[0];
	for (const Point &p : poly) {
		for (int axis = 0; axis < 3; ++axis) {
			low[axis] = std::min(low[axis], p[axis]);
			high[axis] = std::max(high[axis], p[axis]);
		}
	}
	std::vector<Spot> near;
	for (int z = int(std::floor(low.z - kOn)); z <= int(std::floor(high.z + kOn)); ++z) {
		for (int y = int(std::floor(low.y - kOn)); y <= int(std::floor(high.y + kOn)); ++y) {
			for (int x = int(std::floor(low.x - kOn)); x <= int(std::floor(high.x + kOn)); ++x) {
				each_in(Cell{ x, y, z }, [&](const Spot &other) {
					if (!(other == spot) && std::find(near.begin(), near.end(), other) == near.end()) {
						near.push_back(other);
					}
				});
			}
		}
	}
	const auto first = [](const Spot &a, const Spot &b) { return std::tie(a.at.x, a.at.y, a.at.z, a.turn) < std::tie(b.at.x, b.at.y, b.at.z, b.turn); };
	std::vector<std::vector<Point>> pieces = { poly };
	for (const Spot &other_spot : near) {
		const Part &other = m_parts.at(other_spot);
		if (!face.glass && other.form().glass) {
			continue; // glass cuts only glass
		}
		for (const Piece &piece : other.turned().pieces) {
			if (piece.ramp || other.body_of(piece.moving) != body || pieces.empty()) {
				continue;
			}
			// Where the piece is next to the plane, and what it has on it.
			float nearest = 1e9f, furthest = -1e9f;
			std::vector<Point> on;
			for (const Piece::Plane &side : piece.planes) {
				for (std::size_t i = 0; i < side.points.size(); ++i) {
					const Point a = side.points[i] + to_point(other_spot.at), b = side.points[(i + 1) % side.points.size()] + to_point(other_spot.at);
					const float da = n.dot(a) - plane, db = n.dot(b) - plane;
					nearest = std::min(nearest, da);
					furthest = std::max(furthest, da);
					if (std::fabs(da) <= kOn) {
						on.push_back(a);
					} else if ((da > kOn && db < -kOn) || (da < -kOn && db > kOn)) {
						on.push_back(a + (b - a) * (da / (da - db)));
					}
				}
			}
			if (nearest > kOn || furthest < -kOn) {
				continue; // it doesn't reach the plane
			}
			if (furthest <= kOn) {
				// Behind it, its face on the plane facing the same way: one of the two is seen. A frame
				// over glass; of two frames, an end (where frames meet, Piece::joint) over the rest of
				// one, else the one that comes first.
				const bool cuts = (face.glass && !other.form().glass) ||
						(part.form().frame && other.form().frame && (piece.joint != face.joint ? piece.joint : first(other_spot, spot)));
				if (!cuts) {
					continue;
				}
			}
			// In front of it touching it, or through it (it is inside the piece there): cut.
			const std::vector<Point> cut = round_outline(on, u, v);
			if (cut.empty()) {
				continue;
			}
			std::vector<std::vector<Point>> left;
			for (const std::vector<Point> &one : pieces) {
				for (std::vector<Point> &rest : less(one, cut, u, v)) {
					left.push_back(std::move(rest));
				}
			}
			pieces = std::move(left);
		}
	}
	return pieces;
}

bool Build::in_glass(const Cell &at, const Turned &frame, const Spot *leaving_out) const {
	std::vector<Spot> glass;
	each_cell(at, frame.size, [&](const Cell &c) {
		each_in(c, [&](const Spot &other) {
			if (m_parts.at(other).form().glass && !(leaving_out && *leaving_out == other) && std::find(glass.begin(), glass.end(), other) == glass.end()) {
				glass.push_back(other);
			}
		});
	});
	for (const Piece &piece : frame.pieces) {
		for (const Piece::Plane &side : piece.planes) {
			for (const Point &corner : side.points) {
				const Point p = corner + to_point(at);
				bool inside = false;
				for (const Spot &g : glass) {
					for (const Piece &pane : m_parts.at(g).turned().pieces) {
						inside = inside || std::all_of(pane.planes.begin(), pane.planes.end(), [&](const Piece::Plane &bound) {
							return bound.normal.dot(p - to_point(g.at)) <= bound.offset + 1e-3f;
						});
					}
				}
				if (!inside) {
					return false;
				}
			}
		}
	}
	return !glass.empty();
}

bool Build::frame_there(const Cell &at, int shape, const Turned &frame) const {
	// The same corners as a frame there: the same frame (it may have another turn that looks alike).
	std::vector<Point> mine;
	for (const Piece &piece : frame.pieces) {
		for (const Piece::Plane &side : piece.planes) {
			for (const Point &p : side.points) {
				mine.push_back(p + to_point(at));
			}
		}
	}
	bool found = false;
	each_cell(at, frame.size, [&](const Cell &c) {
		each_in(c, [&](const Spot &other) {
			const Part &theirs = m_parts.at(other);
			if (found || !theirs.form().frame) {
				return;
			}
			// The middle of a piece of one inside the other, but for their ends: along the same edge
			// (frames only meet at their ends otherwise, or cross).
			const auto middle_in = [](const Turned &a, const Cell &a_at, const Turned &b, const Cell &b_at) {
				for (const Piece &piece : a.pieces) {
					if (piece.joint) {
						continue;
					}
					Point middle;
					int n = 0;
					for (const Piece::Plane &side : piece.planes) {
						for (const Point &p : side.points) {
							middle = middle + p;
							++n;
						}
					}
					middle = middle * (1.0f / float(n)) + to_point(a_at);
					for (const Piece &into : b.pieces) {
						if (std::all_of(into.planes.begin(), into.planes.end(), [&](const Piece::Plane &bound) {
								return bound.normal.dot(middle - to_point(b_at)) < bound.offset - 1e-3f;
							})) {
							return true;
						}
					}
				}
				return false;
			};
			found = middle_in(frame, at, theirs.turned(), other.at) || middle_in(theirs.turned(), other.at, frame, at);
		});
	});
	return found;
}

bool Build::joined(const Spot &spot, const Part &part, int piece) const {
	const Turned &turned = part.turned();
	if (!part.form().frame || piece < 0 || piece >= int(turned.hulls.size())) {
		return false;
	}
	const Hull &mine = turned.hulls[std::size_t(piece)];
	Point low{ 1e9f, 1e9f, 1e9f }, high{ -1e9f, -1e9f, -1e9f };
	for (const Point &p : mine.points) {
		for (int axis = 0; axis < 3; ++axis) {
			low[axis] = std::min(low[axis], p[axis]);
			high[axis] = std::max(high[axis], p[axis]);
		}
	}
	bool found = false;
	for (int z = int(std::floor(low.z)); z <= int(std::floor(high.z)) && !found; ++z) {
		for (int y = int(std::floor(low.y)); y <= int(std::floor(high.y)) && !found; ++y) {
			for (int x = int(std::floor(low.x)); x <= int(std::floor(high.x)) && !found; ++x) {
				each_in(spot.at + Cell{ x, y, z }, [&](const Spot &other_spot) {
					const Part &other = m_parts.at(other_spot);
					if (found || other_spot == spot || !other.form().frame || other.body != part.body) {
						return;
					}
					for (const Hull &theirs : other.turned().hulls) {
						found = found || overlap(mine, to_point(spot.at), theirs, to_point(other_spot.at));
					}
				});
			}
		}
	}
	return found;
}

int Build::paint_of(const Spot &spot, const Part &part, const Face &face) const {
	return face.joint && !joined(spot, part, face.piece) ? 0 : face.paint;
}

void Build::drop_loose_frames(const Cell &low, const Cell &high, std::size_t before) {
	std::vector<Spot> loose;
	for (const Spot &spot : parts_in(low - Cell{ 1, 1, 1 }, high + Cell{ 1, 1, 1 })) {
		const Part &part = m_parts.at(spot);
		if (part.form().frame && !in_glass(spot.at, part.turned(), nullptr)) {
			loose.push_back(spot);
		}
	}
	const std::size_t from = m_step.size();
	for (const Spot &spot : loose) {
		remove(spot);
	}
	// Before the change to the glass in the step: undone, the glass is back before they are.
	std::rotate(m_step.begin() + std::ptrdiff_t(before), m_step.begin() + std::ptrdiff_t(from), m_step.end());
}

bool Build::frame_for(const Point &hit, FrameSpot &out) const {
	const Cell cell{ int(std::floor(hit.x)), int(std::floor(hit.y)), int(std::floor(hit.z)) };
	float best = 1e9f;
	bool free = false; // the nearest is: none there yet
	std::vector<Spot> tried;
	for (int dz = -1; dz <= 1; ++dz) { // the glass hit: in the cell of the point or next to it, on its surface
		for (int dy = -1; dy <= 1; ++dy) {
			for (int dx = -1; dx <= 1; ++dx) {
				each_in(cell + Cell{ dx, dy, dz }, [&](const Spot &g) {
					const Part &glass = m_parts.at(g);
					if (!glass.form().glass || std::find(tried.begin(), tried.end(), g) != tried.end()) {
						return;
					}
					tried.push_back(g);
					const Cell gsize = glass.turned().size;
					for (const int shape : glass.form().frames) {
						{ // turned as the glass is (Shape::frame_turn)
							const int turn = turn_after(glass.turn, turn_back(shapes()[std::size_t(shape)].frame_turn));
							const Turned &base = turned_of(shape, turn, {});
							// As large as the glass every way but those it is fixed along: across the face of a
							// pane that is the same cell after cell (Turned::uniform_axes), it is one cell wide.
							Cell size = base.size;
							for (int axis = 0; axis < 3; ++axis) {
								if (!(base.fixed_axes & (1 << axis))) {
									size[axis] = gsize[axis];
								}
							}
							if (size.x > gsize.x || size.y > gsize.y || size.z > gsize.z || !can_stretch(shape, turn, size)) {
								continue;
							}
							const Turned &frame = turned_of(shape, turn, size);
							// Where it begins: so that it is in the glass's box and has the cell hit in it,
							// where it can.
							Cell first, last;
							for (int axis = 0; axis < 3; ++axis) {
								first[axis] = std::max(g.at[axis], std::min(cell[axis], g.at[axis] + gsize[axis] - 1) - size[axis] + 1);
								last[axis] = std::min(g.at[axis] + gsize[axis] - size[axis], std::max(g.at[axis], cell[axis]));
							}
							for (int z = first.z; z <= last.z; ++z) {
								for (int y = first.y; y <= last.y; ++y) {
									for (int x = first.x; x <= last.x; ++x) {
										const Cell at{ x, y, z };
										// How far the point is from it: the most it is outside one of its planes.
										float far = 1e9f;
										for (const Piece &piece : frame.pieces) {
											float outside = -1e9f;
											for (const Piece::Plane &side : piece.planes) {
												outside = std::max(outside, side.normal.dot(hit - to_point(at)) - side.offset);
											}
											far = std::min(far, outside);
										}
										if (far >= best) {
											continue;
										}
										const Refusal why = why_not(at, shape, turn, size);
										if (why != Refusal::kNone && !(why == Refusal::kTaken && in_glass(at, frame, nullptr) && frame_there(at, shape, frame))) {
											continue;
										}
										best = far;
										free = why == Refusal::kNone;
										out = { at, shape, turn, size };
									}
								}
							}
						}
					}
				});
			}
		}
	}
	return best < 1e8f && free;
}

// `moving`: 0 only what stands still, 1 only what turns, 2 both. With `low` and `high`, only what
// starts in those cells.
void Build::draw(const Spot &spot, const Part &part, int moving, const Cell *low, const Cell *high, Drawn &out, const Filling *filling) const {
	const Cell &at = spot.at;
	const Turned &turned = part.turned();
	// A hidden space: nothing of a wall's face that is inside it (Filling).
	const auto hidden_in = [&](const Cell &c) { return filling != nullptr && filling->hides(filling->volumes.at(c)); };
	// Glass in the wall of a hidden space isn't seen through (Drawn::dark).
	bool dark = false;
	if (filling != nullptr && part.form().glass && out.dark != nullptr) {
		const auto walls = filling->volumes.walling.find(spot);
		if (walls != filling->volumes.walling.end()) {
			for (const std::int32_t volume : walls->second) {
				dark = dark || filling->hides(volume);
			}
		}
	}
	const bool trim = part.form().glass || part.form().frame;
	for (const Face &face : turned.faces) {
		if ((moving != 2 && face.moving != (moving == 1)) || (face.glass && out.glass == nullptr) || (out.apart != kAllApart && face.apart != out.apart)) {
			continue;
		}
		Drawn &to = face.glass ? (dark ? *out.dark : *out.glass) : out;
		if (filling != nullptr && !face.whole) {
			bool all = true;
			if (face.side >= 0) {
				each_under(at, turned.size, face.side, face.points, [&](const Cell &c) { all = all && hidden_in(c + side_step(face.side)); });
			} else { // a slope: what is just in front of it
				Point middle;
				for (const Point &p : face.points) {
					middle = middle + p;
				}
				middle = middle * (1.0f / float(face.points.size())) + to_point(at) + face.normal * 0.13f;
				all = filling->hides(filling->volumes.at_point(middle));
			}
			if (all) {
				continue;
			}
		}
		const std::uint32_t color = part.paint[std::size_t(face.joint ? paint_of(spot, part, face) : face.paint)];
		const float body = body_key(part.body_of(face.moving));
		if (trim) { // glass and frames: what nothing covers (trimmed()), all of it from where the part begins
			if (low && (at.x < low->x || at.y < low->y || at.z < low->z || at.x > high->x || at.y > high->y || at.z > high->z)) {
				continue;
			}
			if (filling != nullptr && face.whole) {
				bool all = true;
				each_under(at, turned.size, face.side, face.points, [&](const Cell &c) { all = all && hidden_in(c + side_step(face.side)); });
				if (all) {
					continue;
				}
			}
			for (const std::vector<Point> &piece : trimmed(spot, part, face)) {
				const std::int32_t first = std::int32_t(to.mesh.points.size());
				for (const Point &p : piece) {
					to.mesh.points.push_back(p * kCell);
					to.mesh.normals.push_back(face.normal);
					to.mesh.colors.push_back(color);
					to.mesh.bodies.push_back(body);
					to.mesh.grid.push_back(face.grid ? 1.0f : 0.0f);
				}
				for (std::int32_t i = 2; i < std::int32_t(piece.size()); ++i) { // Godot: clockwise
					to.mesh.indices.insert(to.mesh.indices.end(), { first, first + i, first + i - 1 });
				}
			}
			continue;
		}
		if (face.whole) {
			const int axis = face.side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
			each_under(at, turned.size, face.side, face.points, [&](const Cell &c) {
				if (low && (c.x < low->x || c.y < low->y || c.z < low->z || c.x > high->x || c.y > high->y || c.z > high->z)) {
					return;
				}
				if (side_filled(c + side_step(face.side), face.side ^ 1, part.body_of(face.moving), face.glass) || hidden_in(c + side_step(face.side))) {
					return;
				}
				to.squares[{ face.side, c[axis] + face.side % 2, color, body }].push_back({ c[a], c[b] });
			});
			continue;
		}
		if ((low && (at.x < low->x || at.y < low->y || at.z < low->z || at.x > high->x || at.y > high->y || at.z > high->z)) || hidden(spot, part, face, true)) {
			continue;
		}
		const std::int32_t first = std::int32_t(to.mesh.points.size());
		for (const Point &p : face.points) {
			to.mesh.points.push_back((p + to_point(at)) * kCell);
			to.mesh.normals.push_back(face.normal);
			to.mesh.colors.push_back(color);
			to.mesh.bodies.push_back(body);
			to.mesh.grid.push_back(face.grid ? 1.0f : 0.0f);
		}
		std::vector<std::int32_t> &indices = face.seen == Seen::kNear ? to.near : to.mesh.indices;
		for (std::int32_t i = 2; i < std::int32_t(face.points.size()); ++i) { // Godot: clockwise
			indices.insert(indices.end(), { first, first + i, first + i - 1 });
		}
	}
	if (!out.with_far || moving == 1) {
		return;
	}
	for (const Face &face : turned.far_faces) {
		const std::int32_t first = std::int32_t(out.mesh.points.size());
		for (const Point &p : face.points) {
			out.mesh.points.push_back((p + to_point(at)) * kCell);
			out.mesh.normals.push_back(face.normal);
			out.mesh.colors.push_back(part.paint[std::size_t(face.paint)]);
			out.mesh.bodies.push_back(body_key(part.body));
			out.mesh.grid.push_back(0.0f);
		}
		for (std::int32_t i = 2; i < std::int32_t(face.points.size()); ++i) {
			out.far.insert(out.far.end(), { first, first + i, first + i - 1 });
		}
	}
}

// Squares side by side with the same colour become one rectangle.
Mesh Build::finish(const Drawn &drawn) {
	Mesh mesh = drawn.mesh;
	for (const auto &[key, list] : drawn.squares) {
		const auto [side, along, color, body] = key;
		const int axis = side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
		std::vector<std::pair<int, int>> squares = list;
		std::sort(squares.begin(), squares.end(), [](const auto &p, const auto &q) { return std::tie(p.second, p.first) < std::tie(q.second, q.first); });
		struct Strip {
			int a0, a1, b0, b1;
		};
		std::vector<Strip> done, rows; // rows: those that end in the row before
		std::size_t i = 0;
		while (i < squares.size()) {
			const int row = squares[i].second;
			std::vector<Strip> now;
			while (i < squares.size() && squares[i].second == row) {
				Strip strip{ squares[i].first, squares[i].first + 1, row, row + 1 };
				++i;
				while (i < squares.size() && squares[i].second == row && squares[i].first == strip.a1) {
					++strip.a1;
					++i;
				}
				now.push_back(strip);
			}
			std::size_t k = 0;
			for (Strip &strip : now) {
				while (k < rows.size() && rows[k].a0 < strip.a0) {
					done.push_back(rows[k++]);
				}
				if (k < rows.size() && rows[k].a0 == strip.a0 && rows[k].a1 == strip.a1 && rows[k].b1 == row) {
					strip.b0 = rows[k++].b0;
				}
			}
			done.insert(done.end(), rows.begin() + std::ptrdiff_t(k), rows.end());
			rows = now;
		}
		done.insert(done.end(), rows.begin(), rows.end());
		for (const Strip &strip : done) {
			const std::int32_t first = std::int32_t(mesh.points.size());
			Point normal;
			normal[axis] = side % 2 ? 1.0f : -1.0f;
			for (int corner = 0; corner < 4; ++corner) {
				Point p;
				p[axis] = float(along);
				p[a] = float(corner == 1 || corner == 2 ? strip.a1 : strip.a0);
				p[b] = float(corner >= 2 ? strip.b1 : strip.b0);
				mesh.points.push_back(p * kCell);
				mesh.normals.push_back(normal);
				mesh.colors.push_back(color);
				mesh.bodies.push_back(body);
				mesh.grid.push_back(1.0f);
			}
			if (side % 2) {
				mesh.indices.insert(mesh.indices.end(), { first, first + 2, first + 1, first, first + 3, first + 2 });
			} else {
				mesh.indices.insert(mesh.indices.end(), { first, first + 1, first + 2, first, first + 2, first + 3 });
			}
		}
	}
	if (drawn.with_far && !drawn.near.empty()) {
		mesh.far = mesh.indices;
		mesh.far.insert(mesh.far.end(), drawn.far.begin(), drawn.far.end());
	}
	mesh.indices.insert(mesh.indices.end(), drawn.near.begin(), drawn.near.end());
	return mesh;
}

Mesh Build::chunk_mesh(const Cell &chunk, Mesh *glass, std::vector<Point> *glass_lines) const {
	const Cell low{ chunk.x * kChunk, chunk.y * kChunk, chunk.z * kChunk };
	const Cell high = low + Cell{ kChunk - 1, kChunk - 1, kChunk - 1 };
	Drawn drawn, glassy;
	drawn.glass = glass != nullptr ? &glassy : nullptr;
	for (const Spot &at : parts_in(low, high)) {
		const Part &part = m_parts.at(at);
		draw(at, part, 2, &low, &high, drawn);
		if (glass_lines != nullptr && part.form().glass) { // its own outline, apart from the next pane's
			Drawn alone;
			alone.glass = &alone;
			draw(at, part, 2, &low, &high, alone);
			const std::vector<Point> lines = edges_of(finish(alone));
			glass_lines->insert(glass_lines->end(), lines.begin(), lines.end());
		}
	}
	if (glass != nullptr) {
		*glass = finish(glassy);
	}
	return finish(drawn);
}

Mesh Build::body_mesh(const std::vector<BodyPlan> &plan, int body, const Filling *filling, Mesh *glass, Mesh *dark, int apart) const {
	const BodyPlan &own = plan[std::size_t(body)];
	Drawn drawn, glassy, darker;
	drawn.apart = apart;
	drawn.with_far = apart == 0;
	drawn.glass = glass != nullptr ? &glassy : nullptr;
	drawn.dark = dark != nullptr ? &darker : nullptr;
	for (const auto &[at, part] : m_parts) {
		const bool foot = own.has(part.body), turning = part.is_joint() && own.has(part.head);
		if (filling != nullptr) {
			const auto standing = filling->volumes.standing.find(at);
			if (standing != filling->volumes.standing.end() && filling->hides(standing->second)) {
				continue;
			}
		}
		if (foot || turning) {
			draw(at, part, !part.is_joint() || (foot && turning) ? 2 : turning ? 1 : 0, nullptr, nullptr, drawn, filling);
		}
	}
	if (glass != nullptr) {
		*glass = finish(glassy);
	}
	if (dark != nullptr) {
		*dark = finish(darker);
	}
	return finish(drawn);
}

Mesh Build::apart_mesh(const Part &given, int apart) {
	Build one;
	Part part = given;
	part.body = part.head = 0;
	one.put({}, part);
	return one.body_mesh(one.bodies(), 0, nullptr, nullptr, nullptr, apart);
}

Mesh Build::part_mesh(int shape, int turn) {
	Part part;
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	return part_mesh(part);
}

Mesh Build::part_mesh(const Part &given, Mesh *glass_apart) {
	Build one;
	Part part = given;
	part.body = part.head = 0; // a joint with no head of its own: both halves are drawn as the main body
	one.put({}, part);
	if (glass_apart != nullptr) {
		return one.body_mesh(one.bodies(), 0, nullptr, glass_apart, nullptr, kAllApart);
	}
	// Its glass too, in the same picture (as the ghost shows it).
	Mesh glass;
	Mesh mesh = one.body_mesh(one.bodies(), 0, nullptr, &glass, nullptr, kAllApart);
	const std::int32_t shift = std::int32_t(mesh.points.size());
	mesh.points.insert(mesh.points.end(), glass.points.begin(), glass.points.end());
	mesh.normals.insert(mesh.normals.end(), glass.normals.begin(), glass.normals.end());
	mesh.colors.insert(mesh.colors.end(), glass.colors.begin(), glass.colors.end());
	mesh.bodies.insert(mesh.bodies.end(), glass.bodies.begin(), glass.bodies.end());
	mesh.grid.insert(mesh.grid.end(), glass.grid.begin(), glass.grid.end());
	for (const std::int32_t i : glass.indices) {
		mesh.indices.push_back(i + shift);
	}
	return mesh;
}

float body_key(std::uint32_t body) {
	if (body == 0) {
		return 0.0f;
	}
	std::uint32_t h = body * 0x9E3779B1u;
	h ^= h >> 15;
	h *= 0x85EBCA77u;
	h ^= h >> 13;
	return float((h & 0xFFFFFu) | 1u); // whole numbers up to 2^20, never 0
}

std::uint32_t legacy_body(const Cell &joint) {
	std::uint32_t h = std::uint32_t(joint.x) * 73856093u ^ std::uint32_t(joint.y) * 19349663u ^ std::uint32_t(joint.z) * 83492791u;
	h ^= h >> 13;
	h *= 0xC2B2AE35u;
	h ^= h >> 16;
	return (h & 0x7FFFFFFFu) | 1u;
}

// ------------------------------------------------------------------ painting a whole side

namespace {

// Whether two flat outlines in one plane have a piece of an edge in common.
bool share_edge(const std::vector<Point> &a, const Point &shift_a, const std::vector<Point> &b, const Point &shift_b) {
	for (std::size_t i = 0; i < a.size(); ++i) {
		const Point p0 = a[i] + shift_a, p1 = a[(i + 1) % a.size()] + shift_a;
		const Point way = p1 - p0;
		const float length = way.length();
		if (length < kClose) {
			continue;
		}
		const Point along = way * (1.0f / length);
		for (std::size_t k = 0; k < b.size(); ++k) {
			const Point q0 = b[k] + shift_b, q1 = b[(k + 1) % b.size()] + shift_b;
			// On one line...
			if ((q0 - p0).cross(along).length() > kClose || (q1 - p0).cross(along).length() > kClose) {
				continue;
			}
			// ...and over a stretch of it.
			const float s0 = (q0 - p0).dot(along), s1 = (q1 - p0).dot(along);
			if (std::min(std::max(s0, s1), length) - std::max(std::min(s0, s1), 0.0f) > kClose) {
				return true;
			}
		}
	}
	return false;
}

} // namespace

std::vector<std::pair<Spot, int>> Build::plane_faces(const Spot &start, int paint) const {
	std::vector<std::pair<Spot, int>> out;
	const Part *first = part(start);
	if (!first || paint < 0 || paint >= first->form().paints) {
		return out;
	}
	struct Seen {
		Spot at;
		const Face *face;
	};
	std::vector<Seen> open;
	for (const Face &face : first->turned().faces) {
		if (face.paint == paint) {
			open.push_back({ start, &face });
		}
	}
	if (open.empty()) {
		return out;
	}
	const Point normal = open[0].face->normal;
	const float offset = normal.dot(open[0].face->points[0] + to_point(start.at));
	const auto key = [](const Spot &s, int p) { return std::make_tuple(s.at.x, s.at.y, s.at.z, s.turn, p); };
	std::set<std::tuple<int, int, int, int, int>> taken{ key(start, paint) };
	out.push_back({ start, paint });
	while (!open.empty() && out.size() < 20000) {
		const Seen from = open.back();
		open.pop_back();
		const Part &from_part = m_parts.at(from.at);
		const Cell size = from_part.turned().size;
		std::vector<Spot> near;
		each_cell(from.at.at - Cell{ 1, 1, 1 }, size + Cell{ 2, 2, 2 }, [&](const Cell &c) {
			each_in(c, [&](const Spot &at) {
				if (std::find(near.begin(), near.end(), at) == near.end()) {
					near.push_back(at);
				}
			});
		});
		for (const Spot &at : near) {
			const Part &other = m_parts.at(at);
			for (const Face &face : other.turned().faces) {
				if (face.normal.dot(normal) < 0.9999f || std::fabs(normal.dot(face.points[0] + to_point(at.at)) - offset) > kClose ||
						taken.count(key(at, face.paint))) {
					continue;
				}
				if (share_edge(from.face->points, to_point(from.at.at), face.points, to_point(at.at))) {
					taken.insert(key(at, face.paint));
					out.push_back({ at, face.paint });
					// Every face of that colour goes on from there.
					for (const Face &same : other.turned().faces) {
						if (same.paint == face.paint && same.normal.dot(normal) > 0.9999f) {
							open.push_back({ at, &same });
						}
					}
				}
			}
		}
	}
	return out;
}

} // namespace unp::building
