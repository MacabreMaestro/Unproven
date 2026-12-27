#include "core/building/build.h"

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
	return form().volume * float(now.x * now.y * now.z) / float(own.x * own.y * own.z);
}

Build::Refusal Build::why_not(const Cell &at, int shape, int turn, const Cell &size) const {
	return why_not(at, shape, turn, size, nullptr);
}

Build::Refusal Build::why_not(const Cell &at, int shape, int turn, const Cell &size, const Spot *leaving_out) const {
	if (!can_stretch(shape, turn, size)) {
		return Refusal::kNoSuchPart;
	}
	const Cell box = turned_of(shape, turn, size).size;
	for (int axis = 0; axis < 3; ++axis) {
		if (at[axis] < -kReach || at[axis] + box[axis] > kReach) {
			return Refusal::kTooFar;
		}
	}
	const Spot spot{ at, turn };
	if (m_parts.count(spot) && !(leaving_out && *leaving_out == spot)) { // a part is known by where it begins and its turn
		return Refusal::kTaken;
	}
	for (const Spot &other : in_the_way(at, shape, turn, size)) {
		if (!(leaving_out && *leaving_out == other)) {
			return Refusal::kTaken;
		}
	}
	return m_parts.size() >= kMostParts + (leaving_out ? 1 : 0) ? Refusal::kTooMany : Refusal::kNone;
}

std::vector<Spot> Build::in_the_way(const Cell &at, int shape, int turn, const Cell &size) const {
	std::vector<Spot> out;
	if (!can_stretch(shape, turn, size)) {
		return out;
	}
	const Turned &mine = turned_of(shape, turn, size);
	each_cell(at, mine.size, [&](const Cell &c) {
		each_in(c, [&](const Spot &other_at) {
			if (std::find(out.begin(), out.end(), other_at) != out.end()) {
				return;
			}
			if (other_at == Spot{ at, turn }) { // the same spot: taken, whatever the shapes
				out.push_back(other_at);
				return;
			}
			const Turned &other = m_parts.at(other_at).turned();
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
	if (why_not(at, given.shape, given.turn, given.size) != Refusal::kNone) {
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
	m_step.push_back(change);
	drop(at);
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
	remove(at);
	put(to, now);
	Change change;
	change.at = to;
	change.turn = now.turn;
	change.has = true;
	change.after = m_parts.at({ to, now.turn });
	m_step.push_back(change);
	return true;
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
		if (!now.had && why_not(now.at, now.after.shape, now.after.turn, now.after.size) != Refusal::kNone) {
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

bool Build::cast(const Point &from, const Point &way, Hit &out) const {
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
	float best = 1e9f;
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
			const Cell &at = spot.at;
			const Point local = start - to_point(at);
			for (const Face &face : part.turned().faces) {
				const float against = face.normal.dot(dir);
				if (against > -1e-6f) {
					continue;
				}
				const float t = (face.normal.dot(face.points[0]) - face.normal.dot(local)) / against;
				if (t < 0.0f || t >= best) {
					continue;
				}
				const Point p = local + dir * t;
				bool inside = true;
				for (std::size_t i = 0; inside && i < face.points.size(); ++i) {
					const Point &a = face.points[i], &b = face.points[(i + 1) % face.points.size()];
					inside = (b - a).cross(p - a).dot(face.normal) > -1e-4f;
				}
				if (!inside) {
					continue;
				}
				best = t;
				out.part = at;
				out.turn = spot.turn;
				out.paint = face.paint;
				out.moving = face.moving;
				out.distance = t * kCell;
				out.point = (p + to_point(at)) * kCell;
				out.normal = face.normal;
				// The way out: where the face looks most; a slope as steep as it is wide leads up.
				float most = 0.0f;
				for (const int axis : { 1, 0, 2 }) {
					if (std::fabs(face.normal[axis]) > most + 0.01f) {
						most = std::fabs(face.normal[axis]);
						out.side = axis * 2 + (face.normal[axis] > 0 ? 1 : 0);
					}
				}
				const Point in = p + to_point(at) - face.normal * 0.01f;
				const Cell size = part.turned().size;
				for (int axis = 0; axis < 3; ++axis) {
					out.free[axis] = std::clamp(int(std::floor(in[axis])), at[axis], at[axis] + size[axis] - 1);
				}
				const int axis = out.side / 2;
				out.free[axis] = out.side % 2 ? at[axis] + size[axis] : at[axis] - 1;
				const Point front = p + to_point(at) + face.normal * 0.02f;
				out.front = { int(std::floor(front.x)), int(std::floor(front.y)), int(std::floor(front.z)) };
			}
		}
		if (best <= until + 1e-3f) {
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
	std::sort(joints.begin(), joints.end(), [](const auto &p, const auto &q) { return std::tie(p.first.x, p.first.y, p.first.z) < std::tie(q.first.x, q.first.y, q.first.z); });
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
				body.kind = part.form().joint;
				body.axis = part.turned().joint_axis;
				body.hinge = (to_point(cell) + part.turned().joint_point) * kCell;
				body.low = part.form().low;
				body.high = part.form().high;
				body.large = part.turned().size.x * part.turned().size.y * part.turned().size.z > 1;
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
bool Build::outline_behind(const Spot &spot, const Part &part, int side, const std::vector<Point> &points, bool moving, bool with_glass) const {
	bool found = false;
	const Cell &at = spot.at;
	each_under(at, part.turned().size, side, points, [&](const Cell &c) {
		if (found) {
			return;
		}
		each_in(c + side_step(side), [&](const Spot &other_spot) { // every part there: a cell can be shared
			const Part &other = m_parts.at(other_spot);
			const Point shift = to_point(at - other_spot.at);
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

bool Build::face_against(const Spot &spot, const Part &part, const Face &face, bool with_glass) const {
	bool found = false;
	std::vector<Spot> tried;
	each_cell(spot.at, part.turned().size, [&](const Cell &c) {
		each_in(c, [&](const Spot &other_spot) {
			if (found || other_spot == spot || std::find(tried.begin(), tried.end(), other_spot) != tried.end()) {
				return;
			}
			tried.push_back(other_spot);
			const Part &other = m_parts.at(other_spot);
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

bool Build::side_filled(const Cell &behind, int side, std::int64_t body, bool with_glass) const {
	const int axis = side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
	const float plane = float(behind[axis] + side % 2); // where that side of the cell is
	bool covers = false;
	float area = 0;
	each_in(behind, [&](const Spot &other_spot) {
		const Part &other = m_parts.at(other_spot);
		const Cell &other_at = other_spot.at;
		if (covers || (body != kAnyBody && std::int64_t(other.body) != body)) {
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
	const bool with_glass = !drawing || face.glass;
	if (face.side < 0) {
		return face_against(spot, part, face, with_glass);
	}
	bool all = true;
	each_under(spot.at, part.turned().size, face.side, face.points, [&](const Cell &c) {
		all = all && side_filled(c + side_step(face.side), face.side ^ 1, part.body_of(face.moving), with_glass);
	});
	return all || outline_behind(spot, part, face.side, face.points, face.moving, with_glass);
}

struct Build::Drawn {
	// Whole squares by the plane they are on: (side, place along it, colour, body) -> (a, b).
	std::map<std::tuple<int, int, std::uint32_t, float>, std::vector<std::pair<int, int>>> squares;
	Mesh mesh;
	Drawn *glass = nullptr; // where glass goes (it may be this one); none: it isn't drawn
};

// `moving`: 0 only what stands still, 1 only what turns, 2 both. With `low` and `high`, only what
// starts in those cells.
void Build::draw(const Spot &spot, const Part &part, int moving, const Cell *low, const Cell *high, Drawn &out, const Filling *filling) const {
	const Cell &at = spot.at;
	const Turned &turned = part.turned();
	// A hidden space: nothing of a wall's face that is inside it (Filling).
	const auto hidden_in = [&](const Cell &c) { return filling != nullptr && filling->hides(filling->volumes.at(c)); };
	for (const Face &face : turned.faces) {
		if ((moving != 2 && face.moving != (moving == 1)) || (face.glass && out.glass == nullptr)) {
			continue;
		}
		Drawn &to = face.glass ? *out.glass : out;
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
		const std::uint32_t color = part.paint[std::size_t(face.paint)];
		const float body = body_key(part.body_of(face.moving));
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
		for (std::int32_t i = 2; i < std::int32_t(face.points.size()); ++i) { // Godot: clockwise
			to.mesh.indices.insert(to.mesh.indices.end(), { first, first + i, first + i - 1 });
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
	return mesh;
}

Mesh Build::chunk_mesh(const Cell &chunk, Mesh *glass) const {
	const Cell low{ chunk.x * kChunk, chunk.y * kChunk, chunk.z * kChunk };
	const Cell high = low + Cell{ kChunk - 1, kChunk - 1, kChunk - 1 };
	Drawn drawn, glassy;
	drawn.glass = glass != nullptr ? &glassy : nullptr;
	for (const Spot &at : parts_in(low, high)) {
		draw(at, m_parts.at(at), 2, &low, &high, drawn);
	}
	if (glass != nullptr) {
		*glass = finish(glassy);
	}
	return finish(drawn);
}

Mesh Build::body_mesh(const std::vector<BodyPlan> &plan, int body, const Filling *filling, Mesh *glass) const {
	const BodyPlan &own = plan[std::size_t(body)];
	Drawn drawn, glassy;
	drawn.glass = glass != nullptr ? &glassy : nullptr;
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
	return finish(drawn);
}

Mesh Build::part_mesh(int shape, int turn) {
	Part part;
	part.shape = std::uint16_t(shape);
	part.turn = std::uint8_t(turn);
	return part_mesh(part);
}

Mesh Build::part_mesh(const Part &given) {
	Build one;
	Part part = given;
	part.body = part.head = 0; // a joint with no head of its own: both halves are drawn as the main body
	one.put({}, part);
	// Its glass too, in the same picture (as the pictures of parts and the ghost show it).
	Mesh glass;
	Mesh mesh = one.body_mesh(one.bodies(), 0, nullptr, &glass);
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
