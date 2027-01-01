#include "core/building/parts.h"

#include "core/building/engine_shapes.h"
#include "core/building/engines.h"

#include <algorithm>
#include <cmath>
#include <memory>
#include <mutex>
#include <unordered_map>

namespace unp::building {

float Point::length() const { return std::sqrt(dot(*this)); }
Point Point::normalized() const {
	const float l = length();
	return l > 0 ? *this * (1.0f / l) : *this;
}

namespace {

constexpr float kClose = 1e-3f;

struct Matrix { // columns are the images of the axes, all of them axes themselves
	std::array<Cell, 3> axes;
	bool operator==(const Matrix &o) const { return axes == o.axes; }
};

Cell apply(const Matrix &m, const Cell &c) {
	Cell out;
	for (int i = 0; i < 3; ++i) {
		for (int k = 0; k < 3; ++k) {
			out[k] += m.axes[i][k] * c[i];
		}
	}
	return out;
}

Matrix quarter(int axis, bool back) {
	const int a = (axis + 1) % 3, b = (axis + 2) % 3;
	Matrix m;
	m.axes[axis][axis] = 1;
	m.axes[a][b] = back ? -1 : 1;
	m.axes[b][a] = back ? 1 : -1;
	return m;
}

Matrix product(const Matrix &second, const Matrix &first) {
	Matrix out;
	for (int i = 0; i < 3; ++i) {
		out.axes[i] = apply(second, first.axes[i]);
	}
	return out;
}

Matrix across(int axis) { // a mirror
	Matrix m;
	for (int i = 0; i < 3; ++i) {
		m.axes[i][i] = i == axis ? -1 : 1;
	}
	return m;
}

const std::vector<Matrix> &turns() {
	static const std::vector<Matrix> all = [] {
		Matrix none;
		for (int i = 0; i < 3; ++i) {
			none.axes[i][i] = 1;
		}
		std::vector<Matrix> out{ none };
		for (int i = 0; i < 3; ++i) { // 0..3: around y
			out.push_back(product(quarter(1, false), out.back()));
		}
		for (std::size_t i = 0; i < out.size(); ++i) { // and wherever quarter turns lead from there
			for (int axis : { 0, 2 }) {
				const Matrix next = product(quarter(axis, false), out[i]);
				if (std::find(out.begin(), out.end(), next) == out.end()) {
					out.push_back(next);
				}
			}
		}
		for (int t = 0; t < kRotations; ++t) { // the same of its mirror image
			out.push_back(product(out[std::size_t(t)], across(0)));
		}
		return out;
	}();
	return all;
}

int turn_of(const Matrix &m) { return int(std::find(turns().begin(), turns().end(), m) - turns().begin()); }

Point image(const Matrix &m, const Point &p) {
	Point out;
	for (int i = 0; i < 3; ++i) {
		for (int k = 0; k < 3; ++k) {
			out[k] += float(m.axes[i][k]) * p[i];
		}
	}
	return out;
}

bool same_outline(const std::vector<Point> &a, const std::vector<Point> &b) {
	return a.size() == b.size() && std::all_of(a.begin(), a.end(), [&](const Point &p) {
		return std::any_of(b.begin(), b.end(), [&](const Point &q) { return (p - q).length() < kClose; });
	});
}

// The flat sides of the smallest convex body around the points, each counterclockwise.
std::vector<Piece::Plane> hull_planes(const std::vector<Point> &points) {
	std::vector<Piece::Plane> out;
	const int n = int(points.size());
	for (int a = 0; a < n; ++a) {
		for (int b = a + 1; b < n; ++b) {
			for (int c = b + 1; c < n; ++c) {
				Point normal = (points[b] - points[a]).cross(points[c] - points[a]);
				if (normal.length() < 1e-4f) {
					continue;
				}
				normal = normal.normalized();
				float offset = normal.dot(points[a]);
				bool above = false, below = false;
				for (const Point &p : points) {
					above |= normal.dot(p) > offset + kClose;
					below |= normal.dot(p) < offset - kClose;
				}
				if (above == below) {
					continue; // it cuts through
				}
				if (above) {
					normal = normal * -1.0f;
					offset = -offset;
				}
				const bool known = std::any_of(out.begin(), out.end(), [&](const Piece::Plane &plane) {
					return plane.normal.dot(normal) > 0.9999f && std::fabs(plane.offset - offset) < kClose;
				});
				if (known) {
					continue;
				}
				Piece::Plane plane;
				plane.normal = normal;
				plane.offset = offset;
				Point middle;
				for (const Point &p : points) {
					if (std::fabs(normal.dot(p) - offset) < kClose &&
							std::none_of(plane.points.begin(), plane.points.end(), [&](const Point &q) { return (p - q).length() < kClose; })) {
						plane.points.push_back(p);
						middle = middle + p;
					}
				}
				middle = middle * (1.0f / float(plane.points.size()));
				const Point u = (plane.points[0] - middle).normalized();
				const Point v = normal.cross(u);
				std::sort(plane.points.begin(), plane.points.end(), [&](const Point &p, const Point &q) {
					return std::atan2((p - middle).dot(v), (p - middle).dot(u)) < std::atan2((q - middle).dot(v), (q - middle).dot(u));
				});
				// Corners only, not what lies on an edge between two.
				std::vector<Point> corners;
				const std::size_t count = plane.points.size();
				for (std::size_t i = 0; i < count; ++i) {
					const Point before = plane.points[(i + count - 1) % count], at = plane.points[i], after = plane.points[(i + 1) % count];
					if ((at - before).normalized().cross((after - at).normalized()).length() > 1e-3f) {
						corners.push_back(at);
					}
				}
				plane.points = corners;
				// Corners nearly in one plane can give it more than once, a little turned: once.
				const bool again = std::any_of(out.begin(), out.end(), [&](const Piece::Plane &other) {
					return other.normal.dot(plane.normal) > 0.99f && same_outline(other.points, plane.points);
				});
				if (!again && plane.points.size() >= 3) {
					out.push_back(plane);
				}
			}
		}
	}
	return out;
}

float area(const std::vector<Point> &points) {
	Point sum;
	for (std::size_t i = 2; i < points.size(); ++i) {
		sum = sum + (points[i - 1] - points[0]).cross(points[i] - points[0]);
	}
	return 0.5f * sum.length();
}

int side_of(const Point &normal, float offset, const Cell &size) {
	for (int axis = 0; axis < 3; ++axis) {
		if (normal[axis] < -0.9999f && std::fabs(offset) < kClose) {
			return axis * 2;
		}
		if (normal[axis] > 0.9999f && std::fabs(offset - float(size[axis])) < kClose) {
			return axis * 2 + 1;
		}
	}
	return -1;
}

Hull make_hull(const std::vector<Point> &corners, const std::vector<Piece::Plane> &planes) {
	Hull out;
	const auto add = [](std::vector<Point> &list, Point way) {
		way = way.normalized();
		for (int axis = 0; axis < 3; ++axis) { // one of the two ways, always the same
			if (std::fabs(way[axis]) > kClose) {
				if (way[axis] < 0) {
					way = way * -1.0f;
				}
				break;
			}
		}
		if (std::none_of(list.begin(), list.end(), [&](const Point &known) { return (known - way).length() < kClose; })) {
			list.push_back(way);
		}
	};
	for (const Point &p : corners) {
		if (std::none_of(out.points.begin(), out.points.end(), [&](const Point &q) { return (p - q).length() < kClose; })) {
			out.points.push_back(p);
		}
	}
	for (const Piece::Plane &plane : planes) {
		add(out.normals, plane.normal);
		for (std::size_t i = 0; i < plane.points.size(); ++i) {
			add(out.edges, plane.points[(i + 1) % plane.points.size()] - plane.points[i]);
		}
	}
	return out;
}

// The first cell of a box that is all inside one of the hulls: nothing else can be there.
Cell own_cell(const std::vector<Hull> &hulls, const Cell &size) {
	for (int z = 0; z < size.z; ++z) {
		for (int y = 0; y < size.y; ++y) {
			for (int x = 0; x < size.x; ++x) {
				for (const Hull &hull : hulls) {
					const bool inside = std::all_of(hull.normals.begin(), hull.normals.end(), [&](const Point &n) {
						float low = 1e9f, high = -1e9f, cell_low = 1e9f, cell_high = -1e9f;
						for (const Point &p : hull.points) {
							low = std::min(low, n.dot(p));
							high = std::max(high, n.dot(p));
						}
						for (int i = 0; i < 8; ++i) {
							const float at = n.dot({ float(x + (i & 1)), float(y + (i >> 1 & 1)), float(z + (i >> 2 & 1)) });
							cell_low = std::min(cell_low, at);
							cell_high = std::max(cell_high, at);
						}
						return cell_low > low - kClose && cell_high < high + kClose;
					});
					if (inside) {
						return { x, y, z };
					}
				}
			}
		}
	}
	return {};
}

struct Body { // one convex piece as drawn up below
	std::vector<Point> points;
	bool moving = false;
	int group = -1;          // pieces of one group have one colour; -1: every face one of its own
	bool ends_apart = false; // but its faces on the sides of the box have one each (the ends of a pipe)
	int inside_group = -1;   // its faces inside the box (on none of its sides) have this group's colour
	bool grid = false;       // the editor draws the grid on it even if it turns in a boxed part (a head's top)
	bool glass = false;      // a pane: its faces are glass (Face::glass)
	Point sheet;             // a pane's outward normal: its inside face collides where it is (Plane::kept)
	bool joint = false;      // a frame's end (Piece::joint)
	bool ramp = false;       // only to the physics (Piece::ramp)
	int apart = 0;           // Piece::apart
	std::uint32_t color = Shape::kPlacedColor; // Shape::own_colors
};

struct Options {
	Joint joint = Joint::kNone;
	Point point, axis;       // what the moving half turns around
	float low = 0, high = 0; // a hinge's limits, radians
	float torque = 0;        // N m at strength 100 (Shape::torque)
	std::vector<Rod> rods;   // Turned::rods
	int rod_group = -1;      // the group whose colour they are drawn in (Rod::paint)
	int track = 0, rides = 0; // Shape::track, rides
	Point track_at;          // Turned::track_at
	Point head_low, head_high, base_low, base_high; // Turned::head_low, head_high, base_low, base_high
	bool boxed = false;
	bool box_collision = false;
	bool pipe = false;  // hollow and round: closes no space (Shape::closes); stretched only along a straight run
	bool frame = false; // a window's frame (Shape::frame)
	int fixed_axes = 0; // bits of the axes it can't be stretched along (Turned::fixed_axes)
	int uniform_axes = 0; // Turned::uniform_axes
	// A group added since files of format 3: their colour for it is that of `copied_group`.
	int added_group = -1, copied_group = -1;
	std::vector<std::uint32_t> decor; // Shape::decor_colors, one for each colour the game draws on it
	bool faced = false;      // Shape::faced; what has `decor` is
	int ladder = -1;        // Shape::ladder
	float grip_span = 0;    // Shape::grip_span
	Drive drive = Drive::kNone; // Shape::drive, weight; Turned::shafts
	float weight = 0;
	std::vector<Shaft> shafts;
	const EngineDrawing *drawing = nullptr; // what is seen, in place of the sides of its pieces
	int only = -1;              // the one turn it is made in; -1: all
};

std::vector<Point> box(float x0, float y0, float z0, float x1, float y1, float z1) {
	std::vector<Point> out;
	for (int i = 0; i < 8; ++i) {
		out.push_back({ i & 1 ? x1 : x0, i & 2 ? y1 : y0, i & 4 ? z1 : z0 });
	}
	return out;
}

Shape make(const std::string &name, const Cell &size, const std::vector<Body> &bodies, int run_axis, const Options &options = {}) {
	Shape shape;
	shape.name = name;
	shape.joint = options.joint;
	shape.low = options.low;
	shape.high = options.high;
	shape.torque = options.torque;
	shape.track = options.track;
	shape.rides = options.rides;
	shape.boxed = options.boxed;
	shape.box_collision = options.box_collision;
	shape.closes = !options.pipe && !options.frame && options.ladder < 0;
	shape.frame = options.frame;
	shape.ladder = options.ladder;
	shape.grip_span = options.grip_span;
	shape.drive = options.drive;
	shape.weight = options.weight;
	shape.faced = options.faced || !options.decor.empty();
	shape.own_colors.fill(Shape::kPlacedColor);
	Turned base;
	base.size = size;
	base.run_axis = run_axis;
	base.fixed_axes = options.fixed_axes;
	base.uniform_axes = options.uniform_axes;
	base.joint_point = options.point;
	base.joint_axis = options.axis;
	base.rods = options.rods;
	base.track_at = options.track_at;
	base.shafts = options.shafts;
	base.head_low = options.head_low;
	base.head_high = options.head_high;
	base.base_low = options.base_low;
	base.base_high = options.base_high;
	for (const Body &body : bodies) {
		Piece piece;
		piece.planes = hull_planes(body.points);
		piece.moving = body.moving;
		piece.joint = body.joint;
		piece.ramp = body.ramp;
		piece.apart = body.apart;
		for (Piece::Plane &plane : piece.planes) {
			plane.side = side_of(plane.normal, plane.offset, size);
			plane.kept = body.glass && plane.normal.dot(body.sheet) < -0.999f; // its inside face
			// A stair's wedges as they are: the slopes of a flight meet in one, to walk on, with no
			// cracks where one stair stands on the next.
			plane.kept = plane.kept || body.ramp;
		}
		base.pieces.push_back(piece);
		shape.glass = shape.glass || body.glass;
	}
	for (std::size_t i = 0; i < base.pieces.size(); ++i) {
		for (Piece::Plane &plane : base.pieces[i].planes) {
			for (std::size_t k = 0; k < base.pieces.size(); ++k) {
				for (const Piece::Plane &other : base.pieces[k].planes) {
					plane.inner |= k != i && !base.pieces[k].ramp && base.pieces[k].moving == base.pieces[i].moving && plane.normal.dot(other.normal) < -0.9999f &&
							(same_outline(plane.points, other.points) ||
									// two panes of one window where they part: one glass, however their outlines meet
									(bodies[i].glass && bodies[k].glass && plane.side < 0 && std::fabs(plane.offset + other.offset) < kClose));
				}
			}
		}
	}
	if (options.drawing != nullptr) {
		for (const EngineDrawing::Side &side : options.drawing->sides) {
			Face face;
			face.points = side.points;
			face.normal = side.normal;
			face.paint = side.paint;
			face.side = side_of(side.normal, side.normal.dot(side.points[0]), size);
			face.grid = false;
			face.detail = true;
			face.seen = side.seen;
			face.piece = 0;
			(side.seen == Seen::kFar ? base.far_faces : base.faces).push_back(std::move(face));
		}
		shape.paints = int(options.drawing->colors.size());
		std::copy(options.drawing->colors.begin(), options.drawing->colors.end(), shape.own_colors.begin());
		base.ports = options.drawing->ports;
	}
	// What is seen of it. Triangles that together fill a whole side become that side.
	// Not where glass and what isn't (a frame) share a side: each keeps faces of its own.
	std::array<float, kSides> filled{};
	std::array<int, kSides> glass_on{}; // bits: 1 glass, 2 not
	std::array<int, kSides> group_on;
	std::array<int, kSides> moving_on{}; // bits: 1 what stays, 2 what turns: a side of both is no one face
	group_on.fill(-2);
	for (std::size_t i = 0; i < base.pieces.size(); ++i) {
		for (const Piece::Plane &plane : base.pieces[i].planes) {
			if (plane.side >= 0 && !base.pieces[i].ramp) {
				filled[plane.side] += area(plane.points);
				glass_on[plane.side] |= bodies[i].glass ? 1 : 2;
				moving_on[plane.side] |= base.pieces[i].moving ? 2 : 1;
				group_on[plane.side] = group_on[plane.side] == -2 || group_on[plane.side] == bodies[i].group ? bodies[i].group : -1;
			}
		}
	}
	std::array<bool, kSides> full{};
	// Which colour each face has: a whole side one of its own, else as its piece says.
	std::vector<std::pair<int, int>> keys;
	for (int side = 0; side < kSides && options.drawing == nullptr; ++side) {
		const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
		full[side] = std::fabs(filled[side] - float(size[a] * size[b])) < 0.01f && glass_on[side] != 3 && moving_on[side] != 3;
		if (!full[side]) {
			continue;
		}
		Face face;
		face.side = side;
		face.whole = true;
		face.glass = glass_on[side] == 1;
		face.normal[side / 2] = side % 2 ? 1.0f : -1.0f;
		for (int i = 0; i < 4; ++i) {
			const int k = side % 2 ? i : 3 - i;
			Point p;
			p[side / 2] = side % 2 ? float(size[side / 2]) : 0.0f;
			p[a] = k == 1 || k == 2 ? float(size[a]) : 0.0f;
			p[b] = k >= 2 ? float(size[b]) : 0.0f;
			face.points.push_back(p);
		}
		for (const Piece &piece : base.pieces) {
			for (const Piece::Plane &plane : piece.planes) {
				face.moving |= plane.side == side && piece.moving && !piece.ramp;
			}
		}
		base.faces.push_back(face);
		// A window's whole side is in the colour of its pane (or frame), not one of its own.
		keys.push_back(shape.glass && group_on[side] >= 0 ? std::pair<int, int>{ 1, group_on[side] } : std::pair<int, int>{ 0, side });
	}
	for (std::size_t i = 0; i < base.pieces.size() && options.drawing == nullptr; ++i) {
		const Piece &piece = base.pieces[i];
		for (const Piece::Plane &plane : piece.planes) {
			if (!piece.ramp && !plane.inner && !(plane.side >= 0 && full[plane.side])) {
				Face face;
				face.points = plane.points;
				face.normal = plane.normal;
				face.side = plane.side;
				face.moving = piece.moving;
				face.glass = bodies[i].glass;
				face.joint = bodies[i].joint;
				face.apart = bodies[i].apart;
				face.piece = int(i);
				// The editor's grid: not on what is round or sunk inside a boxed part, nor on what turns.
				face.grid = !options.boxed || (plane.side >= 0 && !piece.moving) || bodies[i].grid;
				base.faces.push_back(face);
				const Body &body = bodies[i];
				const int group = body.inside_group >= 0 && plane.side < 0 ? body.inside_group : body.group;
				keys.push_back(group >= 0 && !(body.ends_apart && plane.side >= 0) ? std::pair<int, int>{ 1, group } : std::pair<int, int>{ 2, int(base.faces.size()) });
			}
		}
	}
	// Whole sides first, then groups, then single faces: the same order for parts alike.
	std::vector<std::pair<int, int>> known = keys;
	std::sort(known.begin(), known.end());
	known.erase(std::unique(known.begin(), known.end()), known.end());
	for (std::size_t i = 0; i < keys.size(); ++i) {
		base.faces[i].paint = std::min(int(std::lower_bound(known.begin(), known.end(), keys[i]) - known.begin()), kPaints - 1);
	}
	shape.paints = options.drawing != nullptr ? shape.paints : std::max(1, std::min(int(known.size()), kPaints));
	for (const Face &face : base.faces) {
		if (face.piece >= 0 && options.drawing == nullptr) {
			shape.own_colors[std::size_t(face.paint)] = bodies[std::size_t(face.piece)].color;
		}
	}
	if (!options.decor.empty()) { // after all the others: no face has them
		shape.decor_from = shape.paints;
		shape.decor = std::min(int(options.decor.size()), std::min(4, kPaints - shape.paints));
		for (int i = 0; i < shape.decor; ++i) {
			shape.decor_colors[std::size_t(i)] = options.decor[std::size_t(i)];
		}
		shape.paints += shape.decor;
	}
	if (options.rod_group >= 0) {
		const int paint = int(std::lower_bound(known.begin(), known.end(), std::pair<int, int>{ 1, options.rod_group }) - known.begin());
		for (Rod &rod : base.rods) {
			rod.paint = std::min(paint, shape.paints - 1);
		}
	}
	if (options.added_group >= 0) {
		const auto index_of = [&](int group) {
			return int(std::lower_bound(known.begin(), known.end(), std::pair<int, int>{ 1, group }) - known.begin());
		};
		// The added group must sort last, so that the older colours keep their places.
		if (index_of(options.added_group) == shape.paints - 1) {
			shape.old_paints = shape.paints - 1;
			shape.copies = index_of(options.copied_group);
		}
	}
	shape.solid = bodies.size() == 1 && full[0] && full[1] && full[2] && full[3] && full[4] && full[5];
	for (const Piece &piece : base.pieces) { // pyramids from 0 over every plane
		for (const Piece::Plane &plane : piece.planes) {
			shape.volume += piece.ramp ? 0.0f : plane.offset * area(plane.points) / 3.0f;
		}
	}

	for (int t = 0; t < kTurns; ++t) {
		if (options.only >= 0 && t != options.only) {
			continue;
		}
		const Matrix &m = turns()[t];
		const Cell far = apply(m, size);
		const Point shift{ float(std::max(0, -far.x)), float(std::max(0, -far.y)), float(std::max(0, -far.z)) };
		const auto move = [&](Point p) {
			p = image(m, p) + shift;
			for (int axis = 0; axis < 3; ++axis) { // exact again where it was
				const float whole = std::round(p[axis] * 2.0f) * 0.5f;
				p[axis] = std::fabs(p[axis] - whole) < 1e-4f ? whole : p[axis];
			}
			return p;
		};
		Turned &out = shape.turned[t];
		out = base;
		out.size = { std::abs(far.x), std::abs(far.y), std::abs(far.z) };
		out.joint_point = move(base.joint_point);
		out.joint_axis = image(m, base.joint_axis);
		if (is_mirrored(t) && (options.joint == Joint::kServo || options.joint == Joint::kHinge)) {
			out.joint_axis = out.joint_axis * -1.0f; // what turns one way turns the other in a mirror
		}
		out.track_at = move(base.track_at);
		for (Shaft &shaft : out.shafts) {
			shaft.at = move(shaft.at);
			shaft.way = image(m, shaft.way);
		}
		for (Port &port : out.ports) {
			port.at = move(port.at);
			port.way = image(m, port.way);
			port.out = image(m, port.out);
		}
		for (Rod &rod : out.rods) {
			rod.base = move(rod.base);
			rod.head = move(rod.head);
			rod.axis = image(m, rod.axis);
		}
		const auto box_of = [&](const Point &low, const Point &high, Point &out_low, Point &out_high) {
			const Point a = move(low), b = move(high);
			out_low = { std::min(a.x, b.x), std::min(a.y, b.y), std::min(a.z, b.z) };
			out_high = { std::max(a.x, b.x), std::max(a.y, b.y), std::max(a.z, b.z) };
		};
		if (base.has_head_box()) {
			box_of(base.head_low, base.head_high, out.head_low, out.head_high);
		}
		if (base.has_base_box()) {
			box_of(base.base_low, base.base_high, out.base_low, out.base_high);
		}
		for (std::vector<Face> *faces : { &out.faces, &out.far_faces }) {
			for (Face &face : *faces) {
				for (Point &p : face.points) {
					p = move(p);
				}
				if (is_mirrored(t)) { // counterclockwise again
					std::reverse(face.points.begin(), face.points.end());
				}
				face.normal = image(m, face.normal);
				face.side = side_of(face.normal, face.normal.dot(face.points[0]), out.size);
			}
		}
		for (Piece &piece : out.pieces) {
			for (Piece::Plane &plane : piece.planes) {
				for (Point &p : plane.points) {
					p = move(p);
				}
				if (is_mirrored(t)) {
					std::reverse(plane.points.begin(), plane.points.end());
				}
				plane.normal = image(m, plane.normal);
				plane.offset = plane.normal.dot(plane.points[0]);
				plane.side = side_of(plane.normal, plane.offset, out.size);
			}
		}
		if (run_axis >= 0) {
			Cell along;
			along[run_axis] = 1;
			const Cell to = apply(m, along);
			out.run_axis = to.x ? 0 : to.y ? 1 : 2;
		}
		out.fixed_axes = 0;
		out.uniform_axes = 0;
		for (int axis = 0; axis < 3; ++axis) {
			Cell across;
			across[axis] = 1;
			const Cell to = apply(m, across);
			const int bit = 1 << (to.x ? 0 : to.y ? 1 : 2);
			out.fixed_axes |= base.fixed_axes & (1 << axis) ? bit : 0;
			out.uniform_axes |= base.uniform_axes & (1 << axis) ? bit : 0;
		}
		for (int side = 0; side < kSides; ++side) {
			const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
			const bool whole = std::any_of(out.faces.begin(), out.faces.end(), [&](const Face &face) { return face.side == side && face.whole; });
			out.covers[side].assign(std::size_t(out.size[a] * out.size[b]), whole);
		}
		if (shape.boxed && out.has_base_box()) { // only its two boxes
			for (const auto &[low, high] : { std::pair{ out.base_low, out.base_high }, std::pair{ out.head_low, out.head_high } }) {
				const std::vector<Point> corners = box(low.x, low.y, low.z, high.x, high.y, high.z);
				out.hulls.push_back(make_hull(corners, hull_planes(corners)));
			}
		} else if (shape.boxed || shape.solid) {
			out.hulls = { make_hull(box(0, 0, 0, float(out.size.x), float(out.size.y), float(out.size.z)), hull_planes(box(0, 0, 0, float(out.size.x), float(out.size.y), float(out.size.z)))) };
		} else {
			for (const Piece &piece : out.pieces) {
				if (piece.ramp) {
					continue;
				}
				std::vector<Point> corners;
				for (const Piece::Plane &plane : piece.planes) {
					corners.insert(corners.end(), plane.points.begin(), plane.points.end());
				}
				out.hulls.push_back(make_hull(corners, piece.planes));
			}
		}
		out.key = own_cell(out.hulls, out.size);
		if (options.drive == Drive::kEngine) { // one of its crankcase, the same whatever cylinders it has
			const Point in = out.joint_point - Point{ 0.25f, 0.25f, 0.25f };
			out.key = { int(std::floor(in.x)), int(std::floor(in.y)), int(std::floor(in.z)) };
		}
	}

	return shape;
}

constexpr float kEighth = 0.41421356f; // half a side of an octagon whose sides are 1 from its middle
constexpr float kQuarter = 1.5707963f;

// Corner i of an octagon whose flat sides are `half` from its middle.
void octagon(int i, float half, float &u, float &v) {
	static const float us[8] = { 1, kEighth, -kEighth, -1, -1, -kEighth, kEighth, 1 };
	static const float vs[8] = { kEighth, 1, 1, kEighth, -kEighth, -1, -1, -kEighth };
	u = us[i] * half;
	v = vs[i] * half;
}

// Corner i of the round outline of pipes: an octagon, its eight corners `half` from the middle, one
// on each axis, so that no flat side lies on a side of the cell (where the editor would draw the grid
// on it) and it is the same however a pipe is turned or mirrored.
constexpr int kPipeSides = 8;
constexpr float kPi = 3.14159265f;
void pipe_ring(int i, float half, float &u, float &v) {
	const float angle = float(i) * 2.0f * kPi / float(kPipeSides);
	u = half * std::cos(angle);
	v = half * std::sin(angle);
}

std::vector<Point> pipe(float half, float length) { // along z
	std::vector<Point> out;
	for (int i = 0; i < kPipeSides; ++i) {
		float u, v;
		pipe_ring(i, half, u, v);
		out.push_back({ 0.5f + u, 0.5f + v, 0.0f });
		out.push_back({ 0.5f + u, 0.5f + v, length });
	}
	return out;
}

// Comes in at -z and leaves at +y, cut at the bend.
std::vector<Body> elbow(float half) {
	Body in, up;
	for (int i = 0; i < kPipeSides; ++i) {
		float u, v;
		pipe_ring(i, half, u, v);
		in.points.push_back({ 0.5f + u, 0.5f + v, 0.0f });
		in.points.push_back({ 0.5f + u, 0.5f + v, 0.5f - v });
		up.points.push_back({ 0.5f + u, 0.5f + v, 0.5f - v });
		up.points.push_back({ 0.5f + u, 1.0f, 0.5f - v });
	}
	in.group = up.group = 0;
	in.ends_apart = up.ends_apart = true;
	return { in, up };
}

// Pipes meeting in the middle of the cell, one to each side in `ways` (side numbers: -x, +x, -y,
// +y, -z, +z): a pipe right through where both sides of an axis have one, else one from the middle,
// and a round knot in the middle (a ball whose three middle sections are the pipes' outline, with
// no flat faces) so that bends and ends close.
std::vector<Body> junction(float half, const std::vector<int> &ways) {
	std::vector<Body> out;
	const auto has = [&](int side) { return std::find(ways.begin(), ways.end(), side) != ways.end(); };
	for (int axis = 0; axis < 3; ++axis) {
		const bool low = has(axis * 2), high = has(axis * 2 + 1);
		if (!low && !high) {
			continue;
		}
		const float from = low ? 0.0f : 0.5f, to = high ? 1.0f : 0.5f;
		Body arm;
		for (int i = 0; i < kPipeSides; ++i) {
			float u, v;
			pipe_ring(i, half, u, v);
			for (const float at : { from, to }) {
				Point p{ 0.5f, 0.5f, 0.5f };
				p[axis] = at;
				p[(axis + 1) % 3] += u;
				p[(axis + 2) % 3] += v;
				arm.points.push_back(p);
			}
		}
		arm.group = 0;
		arm.ends_apart = true;
		out.push_back(arm);
	}
	Body knot; // rings of latitude an eighth round apart, poles on y: its sections through x, y and z are the pipes' outline
	knot.points.push_back({ 0.5f, 0.5f - half, 0.5f });
	knot.points.push_back({ 0.5f, 0.5f + half, 0.5f });
	for (int ring = 1; ring < kPipeSides / 2; ++ring) {
		float y, r;
		pipe_ring(ring, half, y, r); // (from the south pole round)
		for (int i = 0; i < kPipeSides; ++i) {
			float u, v;
			pipe_ring(i, r, u, v);
			knot.points.push_back({ 0.5f + u, 0.5f - y, 0.5f + v });
		}
	}
	knot.group = 0;
	out.push_back(knot);
	return out;
}

// A prism along x from x0 to x1, its outline given as (z, y).
std::vector<Point> along_x(float x0, float x1, const std::vector<std::pair<float, float>> &outline) {
	std::vector<Point> out;
	for (const auto &[z, y] : outline) {
		out.push_back({ x0, y, z });
		out.push_back({ x1, y, z });
	}
	return out;
}

// A prism along y from y0 to y1 around (cx, cz): an octagon.
std::vector<Point> upright_octagon(float cx, float cz, float half, float y0, float y1) {
	std::vector<Point> out;
	for (int i = 0; i < 8; ++i) {
		float u, v;
		octagon(i, half, u, v);
		out.push_back({ cx + u, y0, cz + v });
		out.push_back({ cx + u, y1, cz + v });
	}
	return out;
}

// An octagon along x around (y, z) = (cy, cz).
std::vector<Point> octagon_along_x(float x0, float x1, float cy, float cz, float half) {
	std::vector<Point> out;
	for (int i = 0; i < 8; ++i) {
		float u, v;
		octagon(i, half, u, v);
		out.push_back({ x0, cy + u, cz + v });
		out.push_back({ x1, cy + u, cz + v });
	}
	return out;
}

// Quarter turn around the x axis through (y, z) = (0.5, 0.5): +y goes to +z.
std::vector<Point> folded(std::vector<Point> points) {
	for (Point &p : points) {
		p = { p.x, 1.0f - p.z, p.y };
	}
	return points;
}

Shape block(const std::string &name) { return make(name, { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0); }

// Thin walls, half a cell thick (or `thick`: a quarter for the thin ones), their whole side on -z
// (z from 0 to 0.5), the same along y: walls, floors, partitions, skins and the pieces that join them. Each stretches only where its slopes stay 45
// degrees (Turned::fixed_axes).
//   panel      a flat one; stretched along its face (x, y)
//   triangle   a right triangle (its right angle at x = y = 0); stretched along its face
//   mitre      cut at 45 degrees at x = 0 (x >= z): two in one cell are the square corner of two walls
//   slope      the 45 degree wall across a corner (1 <= x + z <= 1.5): its ends meet a panel on -z
//              at x = 1 and one on -x at z = 1, its outside is that of a wedge's slope
//   tip        the small triangle (x + z <= 0.5) between two slopes in a wall at 45 degrees
enum class Thin { kPanel, kTriangle, kMitre, kSlope, kTip };

Shape panel(const std::string &name, Thin kind, float thick = 0.5f) {
	Options options;
	options.fixed_axes = 1 << 2;
	std::vector<std::pair<float, float>> outline; // (x, z), the same at y = 0 and y = 1
	const float t = thick;
	switch (kind) {
		case Thin::kPanel:
			return make(name, { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, t) } }, 0, options);
		case Thin::kTriangle:
			return make(name, { 1, 1, 1 }, { { { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, t }, { 1, 0, t }, { 0, 1, t } } } }, -1, options);
		case Thin::kMitre:
			outline = { { 0.0f, 0.0f }, { 1.0f, 0.0f }, { 1.0f, t }, { t, t } };
			break;
		case Thin::kSlope:
			outline = { { 1.0f, 0.0f }, { 1.0f, t }, { t, 1.0f }, { 0.0f, 1.0f } };
			break;
		case Thin::kTip:
			outline = { { 0.0f, 0.0f }, { t, 0.0f }, { 0.0f, t } };
			break;
	}
	options.fixed_axes = (1 << 0) | (1 << 2); // only along y, its length
	std::vector<Point> points;
	for (const auto &[x, z] : outline) {
		points.push_back({ x, 0, z });
		points.push_back({ x, 1, z });
	}
	return make(name, { 1, 1, 1 }, { { points } }, 1, options);
}

// Windows: panes of glass, their outside flush with a side of the cell or with the slope of the
// block they take the place of. Glass is a wall like any other to the physics and to closed spaces;
// it is only drawn apart (Face::glass). A pane is a quarter of a cell thick where it meets a side of
// its box (kPane): a sloping pane's foot on the floor, its top under a roof, so that panes meet
// panes and frames meet frames flush whatever their slopes; between them it is as thick as that
// makes it. Frames (frame_shape()) are as deep as the pane they lie in.
constexpr float kPane = 0.25f;

// The corners of a convex solid (`points`) cut by the half-spaces normal.dot(p) <= offset.
std::vector<Point> clipped(const std::vector<Point> &points, const std::vector<std::pair<Point, float>> &cuts) {
	std::vector<std::pair<Point, float>> all = cuts;
	for (const Piece::Plane &plane : hull_planes(points)) {
		all.push_back({ plane.normal, plane.offset });
	}
	std::vector<Point> out;
	for (std::size_t i = 0; i < all.size(); ++i) {
		for (std::size_t j = i + 1; j < all.size(); ++j) {
			for (std::size_t k = j + 1; k < all.size(); ++k) {
				const Point &a = all[i].first, &b = all[j].first, &c = all[k].first;
				const float det = a.dot(b.cross(c));
				if (std::fabs(det) < 1e-6f) {
					continue;
				}
				const Point p = (b.cross(c) * all[i].second + c.cross(a) * all[j].second + a.cross(b) * all[k].second) * (1.0f / det);
				const bool inside = std::all_of(all.begin(), all.end(), [&](const auto &cut) { return cut.first.dot(p) <= cut.second + 1e-4f; });
				// Corners closer than this are one (the first found): a sliver between them would be
				// a face too small to draw that its neighbours can't meet exactly.
				if (inside && std::none_of(out.begin(), out.end(), [&](const Point &q) { return (q - p).length() < 3e-3f; })) {
					out.push_back(p);
				}
			}
		}
	}
	return out;
}

// Whether points are the corners of something with room inside (not flat, not a line).
bool has_room(const std::vector<Point> &points) { return points.size() >= 4 && hull_planes(points).size() >= 4; }

// The point on three planes (normal.dot(p) = offset); false where two of them are alike.
bool meet(const std::pair<Point, float> &a, const std::pair<Point, float> &b, const std::pair<Point, float> &c, Point &out) {
	const float det = a.first.dot(b.first.cross(c.first));
	if (std::fabs(det) < 1e-6f) {
		return false;
	}
	out = (b.first.cross(c.first) * a.second + c.first.cross(a.first) * b.second + a.first.cross(b.first) * c.second) * (1.0f / det);
	return true;
}

// Panes in the place of the slopes of a solid (its corners `points`, in a box of `size`): one under
// each of its faces that is on no side of the box. Each lies between that face and a plane through
// its corners moved kPane into the solid along the sides of the box they are on: along the edge
// where two sides meet, or across the face's edge on the one side it is on. So where a pane meets a
// side of its box, it is kPane deep there along the side. Two panes part on the plane through the
// ridge they meet on and where their insides meet.
std::vector<Body> panes_in(const std::vector<Point> &points, const Cell &size) {
	std::vector<Piece::Plane> slopes, sides;
	for (Piece::Plane plane : hull_planes(points)) {
		plane.side = side_of(plane.normal, plane.offset, size);
		(plane.side < 0 ? slopes : sides).push_back(plane);
	}
	const auto on = [](const Piece::Plane &plane, const Point &p) { return std::fabs(plane.normal.dot(p) - plane.offset) < kClose; };
	// Each slope's inside: (outward normal, offset), the pane being where normal.dot(p) >= offset.
	std::vector<std::pair<Point, float>> insides;
	for (const Piece::Plane &slope : slopes) {
		const std::vector<Point> &corners = slope.points; // in order round it
		std::vector<Point> moved;
		for (std::size_t i = 0; i < corners.size(); ++i) {
			const Point v = corners[i];
			std::vector<const Piece::Plane *> at;
			for (const Piece::Plane &side : sides) {
				if (on(side, v)) {
					at.push_back(&side);
				}
			}
			if (at.size() == 2) { // along the edge of the box the two sides meet in, into the box
				int axis = 3 - at[0]->side / 2 - at[1]->side / 2;
				if (axis < 0 || axis > 2 || at[0]->side / 2 == at[1]->side / 2) {
					continue;
				}
				Point m = v;
				m[axis] += v[axis] < float(size[axis]) * 0.5f ? kPane : -kPane;
				moved.push_back(m);
			} else if (at.size() == 1) { // across the slope's edge on that side
				const Point before = corners[(i + corners.size() - 1) % corners.size()], after = corners[(i + 1) % corners.size()];
				const Point other = on(*at[0], after) ? after : before;
				if (!on(*at[0], other)) {
					continue;
				}
				const Point edge = (other - v).normalized(), in = slope.normal * -1.0f, n = at[0]->normal;
				const Point way = (in - edge * edge.dot(in) - n * n.dot(in)).normalized();
				moved.push_back(v + way * kPane);
			}
		}
		// The plane through the three moved corners furthest apart.
		Point normal = slope.normal;
		float most = 0;
		for (std::size_t a = 0; a < moved.size(); ++a) {
			for (std::size_t b = a + 1; b < moved.size(); ++b) {
				for (std::size_t c = b + 1; c < moved.size(); ++c) {
					const Point cross = (moved[b] - moved[a]).cross(moved[c] - moved[a]);
					if (cross.length() > most) {
						most = cross.length();
						normal = cross.normalized();
					}
				}
			}
		}
		if (most < 1e-4f) { // too few: as deep as kPane, across the face
			insides.push_back({ slope.normal, slope.offset - kPane });
			continue;
		}
		if (normal.dot(slope.normal) < 0) {
			normal = normal * -1.0f;
		}
		insides.push_back({ normal, normal.dot(moved[0]) });
	}
	std::vector<Body> out;
	for (std::size_t s = 0; s < slopes.size(); ++s) {
		const Piece::Plane &slope = slopes[s];
		std::vector<std::pair<Point, float>> cuts = { { insides[s].first * -1.0f, -insides[s].second } };
		Point middle;
		for (const Point &p : slope.points) {
			middle = middle + p;
		}
		middle = middle * (1.0f / float(slope.points.size())) - slope.normal * 0.01f; // just inside this one's face
		for (std::size_t o = 0; o < slopes.size(); ++o) {
			if (o == s) {
				continue;
			}
			const Piece::Plane &other = slopes[o];
			std::vector<Point> ridge;
			for (const Point &p : slope.points) {
				if (on(other, p)) {
					ridge.push_back(p);
				}
			}
			Point inner;
			bool parted = false;
			if (ridge.size() == 2) {
				const Point way = (ridge[1] - ridge[0]).normalized(), mid = (ridge[0] + ridge[1]) * 0.5f;
				if (meet(insides[s], insides[o], { way, way.dot(mid) }, inner)) {
					Point normal = way.cross(inner - mid);
					if (normal.length() > 1e-5f) {
						normal = normal.normalized();
						if (normal.dot(middle) > normal.dot(mid)) {
							normal = normal * -1.0f;
						}
						cuts.push_back({ normal, normal.dot(mid) });
						parted = true;
					}
				}
			}
			if (!parted) { // nearer this slope than that one
				cuts.push_back({ other.normal - slope.normal, other.offset - slope.offset });
			}
		}
		Body pane;
		pane.points = clipped(points, cuts);
		pane.group = 0;
		pane.glass = true;
		pane.sheet = slope.normal; // outward
		if (has_room(pane.points)) {
			out.push_back(pane);
		}
	}
	return out;
}

// The kinds of window, each made at any size (window_of()), so stretched it is made anew.
enum class Pane { kFlat, kTriangle, kSlope, kCorner, kPyramid };

// A window as made: its panes, its box, and how it is stretched.
struct Window {
	std::string name;
	Pane kind = Pane::kFlat;
	Cell size;
	std::vector<Body> panes;
	int run_axis = -1;
	int fixed_axes = 0;
	int uniform_axes = 0; // Turned::uniform_axes
};

//   flat      a pane on the -z side of its cell, stretched along its face
//   triangle  the same, a right triangle (its right angle at x = y = 0)
//   slope     where a wedge's slope would be (wedge()): rising toward +y over z, the same along x
//   corner    where a corner's slopes would be (corner())
//   pyramid   where a pyramid's slope would be (pyramid())
// All but flat panes can be stretched every way, their slopes with them.
Window window_of(Pane kind, const std::string &name, const Cell &size) {
	const float x = float(size.x), y = float(size.y), z = float(size.z);
	Window out;
	out.name = name;
	out.kind = kind;
	out.size = size;
	switch (kind) {
		case Pane::kFlat:
		case Pane::kTriangle: {
			Body pane;
			pane.points = kind == Pane::kTriangle ? std::vector<Point>{ { 0, 0, 0 }, { x, 0, 0 }, { 0, y, 0 }, { 0, 0, kPane }, { x, 0, kPane }, { 0, y, kPane } } : box(0, 0, 0, x, y, kPane);
			pane.group = 0;
			pane.glass = true;
			pane.sheet = { 0, 0, -1 }; // outward
			out.panes = { pane };
			out.run_axis = kind == Pane::kTriangle ? -1 : 0;
			out.fixed_axes = 1 << 2;
			out.uniform_axes = kind == Pane::kTriangle ? 0 : 3;
			break;
		}
		case Pane::kSlope:
			out.panes = panes_in({ { 0, 0, 0 }, { x, 0, 0 }, { 0, 0, z }, { x, 0, z }, { 0, y, z }, { x, y, z } }, size);
			out.run_axis = 0;
			out.uniform_axes = 1;
			break;
		case Pane::kCorner:
			out.panes = panes_in({ { 0, 0, 0 }, { x, 0, 0 }, { 0, 0, z }, { x, 0, z }, { x, y, z } }, size);
			break;
		case Pane::kPyramid:
			out.panes = panes_in({ { 0, 0, 0 }, { x, 0, 0 }, { 0, 0, z }, { 0, y, 0 } }, size);
			break;
	}
	return out;
}

Shape glass(const Window &window) {
	Options options;
	options.fixed_axes = window.fixed_axes;
	options.uniform_axes = window.uniform_axes;
	Shape out = make(window.name, window.size, window.panes, window.run_axis, options);
	out.window = int(window.kind);
	return out;
}

// What is within kPane of an edge of a pane's outside, in its plane: in.dot(p) <= offset.
struct Strip {
	Point in; // into the pane, across the edge
	float offset = 0;
	std::pair<Point, float> within() const { return { in, offset }; }
	std::pair<Point, float> beyond() const { return { in * -1.0f, -offset }; }
};

// An edge of the outside of a window's panes, and the panes it is on: each with its strip along
// the edge and those along its edges before and after it (at the edge's ends a and b).
struct Edge {
	Point a, b;
	struct On {
		std::size_t pane;
		Strip own, at_a, at_b;
	};
	std::vector<On> on;
};

// The edges of a window, always in the same order for the same kind of window: a stretched one's
// are those of the one made (scaled, as its outside is).
std::vector<Edge> window_edges(const Window &window) {
	std::vector<Edge> edges;
	for (std::size_t i = 0; i < window.panes.size(); ++i) {
		const Body &pane = window.panes[i];
		for (const Piece::Plane &outside : hull_planes(pane.points)) {
			if (outside.normal.dot(pane.sheet) < 0.999f) {
				continue;
			}
			// Its corners in order round its middle.
			const Point n = outside.normal;
			const Point u = (std::fabs(n.x) < 0.9f ? Point{ 1, 0, 0 } : Point{ 0, 1, 0 }).cross(n).normalized(), v = n.cross(u);
			Point middle;
			for (const Point &p : outside.points) {
				middle = middle + p;
			}
			middle = middle * (1.0f / float(outside.points.size()));
			std::vector<Point> round = outside.points;
			std::sort(round.begin(), round.end(), [&](const Point &p, const Point &q) {
				return std::atan2((p - middle).dot(v), (p - middle).dot(u)) < std::atan2((q - middle).dot(v), (q - middle).dot(u));
			});
			const std::size_t count = round.size();
			std::vector<Strip> strips(count);
			for (std::size_t k = 0; k < count; ++k) {
				const Point a = round[k], b = round[(k + 1) % count];
				Point in = n.cross((b - a).normalized());
				if (in.dot(middle - a) < 0) {
					in = in * -1.0f;
				}
				strips[k] = { in, kPane + in.dot(a) };
			}
			for (std::size_t k = 0; k < count; ++k) {
				const Point a = round[k], b = round[(k + 1) % count];
				const Strip &own = strips[k], &before = strips[(k + count - 1) % count], &after = strips[(k + 1) % count];
				const auto same = std::find_if(edges.begin(), edges.end(), [&](const Edge &e) {
					return ((e.a - a).length() < 1e-4f && (e.b - b).length() < 1e-4f) || ((e.a - b).length() < 1e-4f && (e.b - a).length() < 1e-4f);
				});
				if (same == edges.end()) {
					edges.push_back({ a, b, { { i, own, before, after } } });
				} else if ((same->a - a).length() < 1e-4f) {
					same->on.push_back({ i, own, before, after });
				} else { // the other way round
					same->on.push_back({ i, own, after, before });
				}
			}
		}
	}
	return edges;
}

// A frame along one edge of a window: a strip of each pane the edge is on, kPane wide in the
// pane's plane and as deep as the pane, cut from the pane itself so that it lies in it exactly
// (Shape::frame). An edge two panes share (a corner's ridge) has one frame over both. Each strip
// is three pieces: its ends, where the frames along the next edges would cross it (Piece::joint,
// a colour each), and the rest.
//
// It is made turned from its pane (Shape::frame_turn), each edge's frame another way and none as the
// pane: a part is known by where it begins and its turn, so frames on the edges of a pane, which may
// all begin where it does, have turns of their own (Build::frame_for()). Its box is the window's;
// along an edge the window is stretched cell after cell along (Window::uniform_axes), it is
// stretched with it, and across such an edge it is a cell wide, so that it goes on any line of cells
// across the window.
Shape frame_shape(const Window &window, const Edge &edge, int made, const std::string &name) {
	// Turned, then moved back into a box from 0.
	const Point box = turn_point(made, Point{ float(window.size.x), float(window.size.y), float(window.size.z) });
	const Point shift{ std::max(0.0f, -box.x), std::max(0.0f, -box.y), std::max(0.0f, -box.z) };
	const Cell size{ int(std::lround(std::fabs(box.x))), int(std::lround(std::fabs(box.y))), int(std::lround(std::fabs(box.z))) };
	std::vector<Body> bars;
	for (const Edge::On &on : edge.on) {
		const std::vector<Point> &pane = window.panes[on.pane].points;
		struct Bit {
			int group;
			std::vector<std::pair<Point, float>> cuts;
		};
		const Bit bits[] = {
			{ 0, { on.own.within(), on.at_a.beyond(), on.at_b.beyond() } }, // the middle
			{ 1, { on.own.within(), on.at_a.within() } },                   // the end at a
			{ 2, { on.own.within(), on.at_b.within(), on.at_a.beyond() } }, // the end at b
		};
		for (const Bit &bit : bits) {
			Body bar;
			bar.points = clipped(pane, bit.cuts);
			if (!has_room(bar.points)) {
				continue;
			}
			for (Point &p : bar.points) {
				p = turn_point(made, p) + shift;
			}
			bar.group = bit.group;
			bar.joint = bit.group != 0;
			bars.push_back(bar);
		}
	}
	// The axes of the window, as they are in the frame.
	const auto in_frame = [&](int axis) {
		const Point own = turn_point(made, Point{ axis == 0 ? 1.0f : 0.0f, axis == 1 ? 1.0f : 0.0f, axis == 2 ? 1.0f : 0.0f });
		return std::fabs(own.x) > 0.5f ? 0 : std::fabs(own.y) > 0.5f ? 1 : 2;
	};
	const Point along = (edge.b - edge.a).normalized();
	int run = -1; // the window's axis the edge runs along, if any
	for (int i = 0; i < 3; ++i) {
		run = std::fabs(along[i]) > 0.999f ? i : run;
	}
	int fixed = 0;
	for (int i = 0; i < 3; ++i) {
		if ((window.fixed_axes & (1 << i)) || ((window.uniform_axes & (1 << i)) && i != run)) {
			fixed |= 1 << in_frame(i);
		}
	}
	const int axis = run >= 0 && !(fixed & (1 << in_frame(run))) ? in_frame(run) : -1;
	Options options;
	options.frame = true;
	options.fixed_axes = fixed;
	Shape out = make(name, size, bars, axis, options);
	out.frame_turn = made;
	out.window = int(window.kind);
	return out;
}

// The frames of a window, one for each edge of it (window_edges()).
std::vector<Shape> frames_of(const Window &window) {
	std::vector<Shape> out;
	static constexpr int kMade[] = { 2, 1, 3, 4, 5, 6, 7, 8 }; // the turns they are made in, none 0
	const std::vector<Edge> edges = window_edges(window);
	for (std::size_t k = 0; k < edges.size() && k < std::size(kMade); ++k) {
		// The first, of a square pane's edge, is the frame of the inventory (part_catalog.gd).
		const std::string name = window.name == "glass" && k == 0 ? "frame" : "frame_" + window.name + "_" + std::to_string(k + 1);
		out.push_back(frame_shape(window, edges[k], kMade[k], name));
		out.back().frame_edge = int(k);
	}
	return out;
}

// Rises toward +z over its length.
Shape wedge(const std::string &name, int length) {
	const float l = float(length);
	return make(name, { 1, 1, length }, { { { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 0, l }, { 1, 0, l }, { 0, 1, l }, { 1, 1, l } } } }, 0);
}

// Around the outside of a corner where two slopes meet: one a cells long (x), the other b (z).
Shape corner(const std::string &name, int a, int b) {
	const float x = float(a), z = float(b);
	return make(name, { a, 1, b }, { { { { 0, 0, 0 }, { x, 0, 0 }, { 0, 0, z }, { x, 0, z }, { x, 1, z } } } }, -1);
}

// The inside of such a corner.
Shape inner_corner(const std::string &name, int a, int b) {
	const float x = float(a), z = float(b);
	return make(name, { a, 1, b },
			{ { { { 0, 0, 0 }, { x, 0, 0 }, { x, 1, 0 }, { x, 0, z }, { x, 1, z } } }, { { { 0, 0, 0 }, { 0, 0, z }, { x, 0, z }, { 0, 1, z }, { x, 1, z } } } }, -1);
}

// Three slopes meeting in a point: the end of a slope that also falls away sideways.
Shape pyramid(const std::string &name, int a, int b) {
	const float x = float(a), z = float(b);
	return make(name, { a, 1, b }, { { { { 0, 0, 0 }, { x, 0, 0 }, { 0, 0, z }, { 0, 1, 0 } } } }, -1);
}

// A box with such a corner cut off: what is left between pyramids and blocks.
Shape inverse_pyramid(const std::string &name, int a, int b) {
	const float x = float(a), z = float(b);
	std::vector<Point> points;
	for (const Point &p : box(0, 0, 0, x, 1, z)) {
		if (!(p.x > 0 && p.y > 0 && p.z > 0)) {
			points.push_back(p);
		}
	}
	return make(name, { a, 1, b }, { { points } }, -1);
}

// A flat foot with a head that turns on it (around y), the same size as a large pipe.
Shape servo() {
	Body foot{ box(0, 0, 0, 1, 0.5f, 1) }, head{ upright_octagon(0.5f, 0.5f, 0.5f, 0.5f, 1.0f) };
	foot.group = 0;
	head.group = 1;
	head.moving = true;
	Options options;
	options.joint = Joint::kServo;
	options.point = { 0.5f, 0.5f, 0.5f };
	options.axis = { 0, 1, 0 };
	options.torque = kSmallTorque;
	options.boxed = options.box_collision = true;
	return make("servo", { 1, 1, 1 }, { foot, head }, -1, options);
}

// The rim around an octagonal hollow `half` from the middle of a square `side` wide, from y0 to y1:
// eight pieces, one on each flat of the octagon and one in each corner.
std::vector<Body> rim(float side, float half, float y0, float y1, int group) {
	const float c = side * 0.5f, h = half, k = half * kEighth, s = side;
	const std::vector<std::vector<std::pair<float, float>>> outlines = { // (x, z)
		{ { c + h, c - k }, { s, c - k }, { s, c + k }, { c + h, c + k } },
		{ { c - k, c + h }, { c + k, c + h }, { c + k, s }, { c - k, s } },
		{ { 0, c - k }, { c - h, c - k }, { c - h, c + k }, { 0, c + k } },
		{ { c - k, 0 }, { c + k, 0 }, { c + k, c - h }, { c - k, c - h } },
		{ { c + h, c + k }, { s, c + k }, { s, s }, { c + k, s }, { c + k, c + h } },
		{ { c - k, c + h }, { c - k, s }, { 0, s }, { 0, c + k }, { c - h, c + k } },
		{ { 0, 0 }, { c - k, 0 }, { c - k, c - h }, { c - h, c - k }, { 0, c - k } },
		{ { c + k, 0 }, { s, 0 }, { s, c - k }, { c + h, c - k }, { c + k, c - h } },
	};
	std::vector<Body> out;
	for (const auto &outline : outlines) {
		Body piece;
		for (const auto &[x, z] : outline) {
			piece.points.push_back({ x, y0, z });
			piece.points.push_back({ x, y1, z });
		}
		piece.group = group;
		out.push_back(piece);
	}
	return out;
}

// Three by three: a thin head two blocks across, sunk into the top of the foot.
Shape large_servo() {
	std::vector<Body> bodies;
	// The floor and walls of the hollow the head turns in have the head's colour.
	Body slab{ box(0, 0, 0, 3, 0.5f, 3) };
	slab.group = 0;
	slab.inside_group = 1;
	bodies.push_back(slab);
	for (Body piece : rim(3, 1.125f, 0.5f, 1.0f, 0)) { // around the hollow the head turns in
		piece.inside_group = 1;
		bodies.push_back(piece);
	}
	constexpr float c = 1.5f;
	Body head{ upright_octagon(c, c, 1.0f, 0.5f, 1.0f) };
	head.group = 1;
	head.moving = true;
	bodies.push_back(head);
	Options options;
	options.joint = Joint::kServo;
	options.point = { c, 0.5f, c };
	options.axis = { 0, 1, 0 };
	options.torque = kLargeTorque;
	options.boxed = options.box_collision = true;
	return make("servo_3x3", { 3, 1, 3 }, bodies, -1, options);
}

// Two leaves on a pin along x, the top one turning. Their edges are cut at 45 degrees, so that the
// top one meets the bottom one flat when it is turned all the way, and never goes through it. The
// plates at the ends that hold the pin are flat on the foot and round toward the pin.
//
// `half`: it turns only toward +z (bent: from there up), and a cover closes the other side, so that
// the hinge is flush there. The side plates then reach to the cover.
Shape hinge(bool bent, bool half) {
	// In quarters and eighths of a block: leaves a quarter thick, plates an eighth, a pin a quarter
	// across. No point of a plate is further from the pin than the leaves' insides are (a quarter),
	// so a leaf never touches one, however far it turns.
	const std::vector<std::pair<float, float>> plate = half ? std::vector<std::pair<float, float>>{ { 0.25f, 0.25f }, { 0.625f, 0.25f }, { 0.625f, 0.625f }, { 0.25f, 0.75f } }
														  : std::vector<std::pair<float, float>>{ { 0.375f, 0.25f }, { 0.625f, 0.25f }, { 0.625f, 0.625f }, { 0.375f, 0.625f } };
	Body base{ along_x(0, 1, { { half ? 0.25f : 0.0f, 0 }, { 1, 0 }, { 0.75f, 0.25f }, { 0.25f, 0.25f } }) };
	Body left{ along_x(0, 0.125f, plate) }, right{ along_x(0.875f, 1, plate) };
	Body pin{ octagon_along_x(0.125f, 0.875f, 0.5f, 0.5f, 0.125f) }, knuckle{ box(0.125f, 0.5f, 0.375f, 0.875f, 0.75f, 0.625f) };
	Body head{ along_x(0, 1, { { 0.25f, 0.75f }, { 0.75f, 0.75f }, { 1, 1 }, { 0, 1 } }) };
	base.group = 0;
	left.group = 1;
	right.group = 5; // each side plate its own colour (group 5 is newer than the others)
	pin.group = knuckle.group = 2;
	head.group = 3;
	for (Body *moving : { &pin, &knuckle, &head }) {
		moving->moving = true;
		if (bent) {
			moving->points = folded(moving->points);
		}
	}
	std::vector<Body> bodies{ base, left, right, pin, knuckle, head };
	if (half) {
		Body cover{ along_x(0, 1, { { 0, 0 }, { 0.25f, 0 }, { 0.25f, 0.75f }, { 0, 1 } }) }; // under the edge of the top leaf
		cover.group = 4;
		bodies.push_back(cover);
	}
	Options options;
	options.joint = Joint::kHinge;
	options.point = { 0.5f, 0.5f, 0.5f };
	options.axis = { 1, 0, 0 };
	options.added_group = 5;
	options.copied_group = 1;
	if (half) {
		options.low = bent ? -kQuarter : 0.0f;
		options.high = bent ? 0.0f : kQuarter;
	} else {
		options.low = bent ? -2.0f * kQuarter : -kQuarter;
		options.high = bent ? 0.0f : kQuarter;
	}
	options.torque = kSmallTorque;
	options.boxed = options.box_collision = true;
	return make(std::string(bent ? "hinge_bent" : "hinge") + (half ? "_half" : ""), { 1, 1, 1 }, bodies, -1, options);
}

// Three by three, turning on a pin through the middle of the middle block, as a small hinge does
// in its own block: so the two side by side turn about one line, and their bodies can be one. The
// row on one side stays, the row on the other turns; their ends meet at 45 degrees at the pin. Each
// third of both can be painted alone.
Shape large_hinge() {
	std::vector<Body> bodies;
	for (int i = 0; i < 3; ++i) {
		const float x0 = float(i), x1 = float(i + 1);
		Body base{ along_x(x0, x1, { { 0, 0 }, { 1, 0 }, { 1.5f, 0.5f }, { 1, 1 }, { 0, 1 } }) };
		Body strip{ along_x(x0, x1, { { 1.5f, 0.5f }, { 2, 0 }, { 3, 0 }, { 3, 1 }, { 2, 1 } }) };
		base.group = i;
		strip.group = 3 + i;
		strip.moving = true;
		bodies.push_back(base);
		bodies.push_back(strip);
	}
	Body pin{ octagon_along_x(0, 3, 0.5f, 1.5f, 0.25f) };
	pin.group = 6;
	bodies.push_back(pin);
	Options options;
	options.joint = Joint::kHinge;
	options.point = { 1.5f, 0.5f, 1.5f };
	options.axis = { 1, 0, 0 };
	options.low = -kQuarter;
	options.high = kQuarter;
	options.torque = kLargeTorque;
	options.boxed = options.box_collision = true;
	return make("hinge_3x3", { 3, 1, 3 }, bodies, -1, options);
}

// Heavy duty hinges: a base `base` cells long and a head `head` long, side by side along z, `width`
// across (x) and `height` high (y), both solid blocks to look at. Their tops are one flat face, the
// sealed side; the head turns about the line where the two meet on it, up to 90 degrees toward that
// side, so that the face folds into an L and stays closed at the fold. A head turned the other way
// would go through the base. Under the base, on each piston's line (`pistons`, x), a channel a little
// wider than the piston, closed at the far end and open toward the head, for a cylinder that pivots
// on a pin there and a rod to an eye whose middle is on the head's face (both drawn by the game: Rod, in the
// pins' colour). Lengths are quarters, eighths and sixteenths of the height. To the physics the base
// and the head are whole cells (Turned::head_low, head_high).
Shape heavy_hinge(const std::string &name, float width, float height, float base, float head, const std::vector<float> &pistons, float torque) {
	const float s = height, end = base + head;
	// The channel's closed end, its roof, its half width. A large one's end is thinner, so that its
	// pistons are as long as they can be.
	const float back = (height > 1 ? 0.125f : 0.25f) * s, roof = 0.75f * s, half = 0.25f * s;
	const Point pin{ 0, 0.1875f * s, back + 0.125f * s };             // where each cylinder pivots (y, z)
	std::vector<Body> bodies;
	const auto add = [&](std::vector<Point> points, int group, bool moving) {
		Body body{ std::move(points) };
		body.group = group;
		body.moving = moving;
		bodies.push_back(body);
		return &bodies.back();
	};
	add(box(0, 0, 0, width, s, back), 0, false);       // the closed end
	add(box(0, roof, back, width, s, base), 0, false); // over the channels
	float from = 0;                                    // and beside them
	Options options;
	for (const float x : pistons) {
		if (x - half > from) {
			add(box(from, 0, back, x - half, roof, base), 0, false);
		}
		from = x + half;
		add(octagon_along_x(x - half, x + half, pin.y, pin.z, 0.0625f * s), 1, false); // the pin it pivots on
		Rod rod;
		rod.base = { x, pin.y, pin.z };
		rod.head = { x, 0.3125f * s, base }; // the eye's middle on the head's face, so it holds on to it
		rod.axis = { 1, 0, 0 };
		rod.radius = 0.125f * s;
		rod.cylinder = rod.rod = (rod.head - rod.base).length(); // closed, each reaches the other's end
		options.rods.push_back(rod);
	}
	if (width > from) {
		add(box(from, 0, back, width, roof, base), 0, false);
	}
	add(box(0, 0, base, width, s, end), -1, true)->grid = true; // the head: a block, each face its own colour
	options.rod_group = 1;
	options.joint = Joint::kHinge;
	options.point = { width * 0.5f, height, base };
	options.axis = { 1, 0, 0 };
	options.low = -kQuarter; // the right-hand way about +x lifts the head over the top
	options.high = 0.0f;
	options.torque = torque;
	options.head_low = { 0, 0, base };
	options.head_high = { width, height, end };
	options.boxed = options.box_collision = true;
	return make(name, { int(width), int(height), int(end) }, bodies, -1, options);
}

// Heavy duty servos: a head that turns at most 90 degrees either way, in a base closed all round
// like the 3x3 servo's but with room round the head, where two pairs of hydraulic cylinders lie, one
// pair on each side of it, their rods meeting at the pinion under the head (as rotary actuators turn).
// The cylinders are the part's own, in one colour of their own. Both sizes: a round head flush with
// the top in a base one high. `turned`: built turned all the way left, so that it turns 180 degrees
// right and no further: a servo that must start turned. Mirrored it is the one built turned right.
Shape heavy_servo(const std::string &name, int size, bool turned, float torque) {
	const bool large = size > 3;
	const float n = float(size), c = n * 0.5f, wall = 0.375f, floor = 0.25f, top = 1.0f;
	const float radius = large ? 0.25f : 0.125f, rod = radius * 0.5f;     // the cylinders and their rods
	const float pinion = large ? 1.625f : 0.75f;                          // the rods touch it
	const float line = pinion + rod;                                      // the rods' lines, either side of the middle
	const float inner = large ? 0.875f : 0.375f;                          // where the cylinders begin, from the middle
	const float y = floor + radius;
	std::vector<Body> bodies;
	const auto add = [&](std::vector<Point> points, int group, bool moving) {
		Body body{ std::move(points) };
		body.group = group;
		body.moving = moving;
		bodies.push_back(body);
		return &bodies.back();
	};
	add(box(0, 0, 0, n, floor, n), 0, false);
	add(box(0, floor, 0, n, top, wall), 0, false);
	add(box(0, floor, n - wall, n, top, n), 0, false);
	add(box(0, floor, wall, wall, top, n - wall), 0, false);
	add(box(n - wall, floor, wall, n, top, n - wall), 0, false);
	// A chamfer in each inner corner, at 45 degrees, from just over the cylinders' caps to the top:
	// from above the opening is an octagon, clear of the head as it turns.
	const float corner = large ? 1.25f : 0.75f;
	const float over = y + radius + 0.0625f; // the top of the cylinders' caps
	for (const float x : { wall, n - wall }) {
		for (const float z : { wall, n - wall }) {
			const float dx = x < c ? corner : -corner, dz = z < c ? corner : -corner;
			add({ { x, over, z }, { x + dx, over, z }, { x, over, z + dz },
					{ x, top, z }, { x + dx, top, z }, { x, top, z + dz } },
					0, false);
		}
	}
	for (const float side : { -1.0f, 1.0f }) {
		const float z = c + side * line;
		for (const float way : { -1.0f, 1.0f }) { // a cylinder from the wall in, a cap at the wall
			const float a = c + way * inner, b = c + way * (c - wall - 0.125f), w = c + way * (c - wall);
			add(octagon_along_x(std::min(a, b), std::max(a, b), y, z, radius), 1, false);
			add(octagon_along_x(std::min(b, w), std::max(b, w), y, z, radius + 0.0625f), 1, false);
		}
		add(octagon_along_x(c - inner, c + inner, y, z, rod), 1, false); // the rods, through to the pinion
	}
	Options options;
	add(upright_octagon(c, c, pinion, floor, top), 2, true); // round: no grid drawn on it, painted in one click
	options.joint = Joint::kHinge; // a hinge about y: it has ends, unlike servos
	options.point = { c, floor, c };
	options.axis = { 0, 1, 0 };
	// Built turned: the head goes 180 degrees the other way.
	options.low = turned ? -2.0f * kQuarter : -kQuarter;
	options.high = turned ? 0.0f : kQuarter;
	options.torque = torque;
	options.boxed = options.box_collision = true;
	return make(name, { size, 1, size }, bodies, -1, options);
}

// The pieces of a track along x, in cells of its own (z across, y up), from x 0 to 1.
//   1, a rail: a plate the whole cell wide a quarter high, so that it closes against blocks; on it
//      a web a quarter thick, and the rail a half wide and a half high, which a carriage's wheels
//      run under.
//   2, heavy duty, three wide: a floor and side walls a quarter thick, and in them two cylinders
//      side by side on the floor, an eighth below the top, meeting in the middle (their lower halves
//      in the floor, so nothing is closed in). Over each side a ledge a half wide and a quarter thick,
//      flush with the top, each face its own colour like a block's. The cylinders' colour is one; the
//      walls and floor are another.
constexpr float kHeavyTrackAxis = 0.25f; // the heavy duty track's cylinders: their axes' height (on the floor)

std::vector<Body> track_pieces(int kind) {
	std::vector<Body> out;
	const auto add = [&](std::vector<Point> points, int group) {
		Body body{ std::move(points) };
		body.group = group;
		out.push_back(body);
	};
	if (kind == 1) {
		add(box(0, 0, 0, 1, 0.25f, 1), 0);
		add(box(0, 0.25f, 0.375f, 1, 0.5f, 0.625f), 0);
		add(box(0, 0.5f, 0.25f, 1, 1, 0.75f), 1);
		return out;
	}
	add(box(0, 0, 0, 1, 0.25f, 3), 0);
	add(box(0, 0.25f, 0, 1, 0.75f, 0.25f), 0);
	add(box(0, 0.25f, 2.75f, 1, 0.75f, 3), 0);
	add(box(0, 0.75f, 0, 1, 1, 0.5f), -1); // the ledges (clear of the cylinders: 0.75 high where they end)
	add(box(0, 0.75f, 2.5f, 1, 1, 3), -1);
	for (const float z : { 0.875f, 2.125f }) { // their upper halves
		std::vector<std::pair<float, float>> outline;
		for (int i = 0; i <= 8; ++i) {
			outline.push_back({ z + 0.625f * std::cos(float(i) * kQuarter * 0.25f), kHeavyTrackAxis + 0.625f * std::sin(float(i) * kQuarter * 0.25f) });
		}
		add(along_x(0, 1, outline), 1);
	}
	return out;
}

// A track (`kind` as for track_pieces()), stretched to any length along x: what carriages slide
// along. To the physics and the editor its whole box, closing no space, as straight pipes are.
Shape track(int kind) {
	Options options;
	options.boxed = options.box_collision = options.pipe = true;
	options.track = kind;
	options.track_at = { 0.5f, 0.5f, kind == 1 ? 0.5f : 1.5f };
	options.fixed_axes = kind == 1 ? 0 : 2 | 4; // the heavy duty one only longer
	return make(kind == 1 ? "track" : "track_heavy", { 1, 1, kind == 1 ? 1 : 3 }, track_pieces(kind), 0, options);
}

// A carriage: a cell of track (`kind`) and on it a block that slides along it and the tracks of its
// kind in line with it (Joint::kSlider), as far as they go (Build::bodies()). The block is the
// head, each face its own colour, and the rest of what moves has one colour.
//   1: two skirts a quarter thick hang from the block either side of the rail, and on them four
//      small wheels run under the rail's head.
//   2, three wide: the block over the middle, and under it a shoe that fills the groove between
//      the track's cylinders, cut to their round tops. Only the track and the block are the part's
//      (Turned::base_low, base_high), so the cells beside the block are free.
Shape carriage(int kind) {
	std::vector<Body> bodies = track_pieces(kind);
	const auto add = [&](std::vector<Point> points, int group) {
		Body body{ std::move(points) };
		body.group = group;
		body.moving = true;
		bodies.push_back(body);
		return &bodies.back();
	};
	const float c = kind == 1 ? 0.5f : 1.5f;
	add(box(0, 1, c - 0.5f, 1, 2, c + 0.5f), -1)->grid = true;
	if (kind == 1) {
		for (const float z : { 0.0f, 0.75f }) {
			add(box(0, 0.25f, z, 1, 1, z + 0.25f), 2);
		}
		for (const float x : { 0.25f, 0.75f }) {
			for (const float z : { 0.25f, 0.625f }) { // under the rail's head, beside the web
				std::vector<Point> wheel;
				for (int i = 0; i < 8; ++i) {
					float u, v;
					octagon(i, 0.125f, u, v);
					wheel.push_back({ x + u, 0.375f + v, z });
					wheel.push_back({ x + u, 0.375f + v, z + 0.125f });
				}
				add(wheel, 2);
			}
		}
	} else {
		// The groove: between the two cylinders' outlines (track_pieces()), from where they meet up to
		// the top, under the block; in slabs, each between two corners of the outlines, so each is convex.
		const auto left = [](int i) { // corner i of the left cylinder's outline, from where they meet (0) up
			return std::pair<float, float>{ 0.875f + 0.625f * std::cos(float(i) * kQuarter * 0.25f), kHeavyTrackAxis + 0.625f * std::sin(float(i) * kQuarter * 0.25f) };
		};
		for (int i = 0; i < 3; ++i) {
			const auto [z0, y0] = left(i);
			const auto [z1, y1] = left(i + 1);
			std::vector<std::pair<float, float>> outline{ { z0, y0 }, { 3 - z0, y0 }, { 3 - z1, y1 }, { z1, y1 } };
			if (i == 0) {
				outline.erase(outline.begin()); // they meet in a point
			}
			add(along_x(0, 1, outline), 2);
		}
		const auto [z3, y3] = left(3);
		const auto [z4, y4] = left(4);
		const float edge = y3 + (y4 - y3) * (z3 - 1.0f) / (z3 - z4); // the outline where the block's side is
		add(along_x(0, 1, { { z3, y3 }, { 3 - z3, y3 }, { 2, edge }, { 2, 1 }, { 1, 1 }, { 1, edge } }), 2);
	}
	Options options;
	options.joint = Joint::kSlider;
	options.point = { 0.5f, 1, c };
	options.axis = { 1, 0, 0 };
	options.track = options.rides = kind;
	options.track_at = { 0.5f, 0.5f, c };
	options.torque = kind == 1 ? kCarriageForce : kHeavyCarriageForce;
	options.head_low = { 0, 1, c - 0.5f };
	options.head_high = { 1, 2, c + 0.5f };
	options.base_low = { 0, 0, 0 };
	options.base_high = { 1, 1, kind == 1 ? 1.0f : 3.0f };
	options.boxed = options.box_collision = true;
	return make(kind == 1 ? "carriage" : "carriage_heavy", { 1, 2, kind == 1 ? 1 : 3 }, bodies, -1, options);
}

// A block with a shallow round (octagonal) hollow on top, for a pointer (drawn by the game, not here).
Shape dial() {
	Body face{ box(0, 0, 0, 1, 0.8f, 1) };
	face.group = 1;
	std::vector<Body> bodies{ face };
	for (const Body &piece : rim(1, 0.4f, 0.8f, 1, 0)) {
		bodies.push_back(piece);
	}
	Options options;
	options.boxed = options.box_collision = true;
	options.faced = true; // its pointer
	return make("dial", { 1, 1, 1 }, bodies, -1, options);
}

// A processor `width` by `length` cells: a low chip on a flat foot, its top flat for its name (drawn
// by the game, as are the pins along its sides). The foot, the chip's sides, its top and the mark of
// its front can each be painted.
Shape processor(const std::string &name, int width, int length) {
	const float w = float(width), l = float(length);
	Body foot{ box(0, 0, 0, w, 0.15f, l) }, chip{ box(0.1f, 0.15f, 0.1f, w - 0.1f, 0.45f, l - 0.1f) };
	// Its mark is in the middle of its front edge (-z), so that it is its own mirror image left to right.
	Body top{ box(0.14f, 0.45f, 0.14f, w - 0.14f, 0.5f, l - 0.14f) }, mark{ box(w * 0.5f - 0.035f, 0.5f, 0.2f, w * 0.5f + 0.035f, 0.51f, 0.27f) };
	foot.group = 0;
	chip.group = 1;
	top.group = 2;
	mark.group = 3;
	Options options;
	options.boxed = options.box_collision = true;
	return make(name, { width, 1, length }, { foot, chip, top, mark }, -1, options);
}

// A lamp sunk into the top of a block: its bulb is drawn by the game. The hollow can be painted
// apart from the rest, as a reflector.
Shape light(std::vector<std::uint32_t> decor) {
	constexpr float kFloor = 0.3f; // of the hollow
	Body base{ box(0, 0, 0, 1, kFloor, 1) };
	base.group = 0;
	base.inside_group = 1;
	std::vector<Body> bodies{ base };
	for (Body piece : rim(1, 0.45f, kFloor, 1, 0)) {
		piece.inside_group = 1;
		bodies.push_back(piece);
	}
	Options options;
	options.boxed = options.box_collision = true;
	options.decor = std::move(decor);
	return make("light", { 1, 1, 1 }, bodies, -1, options);
}

// A bulb's socket, on the floor of its cell: a round foot half a cell across (as wide as a small
// pipe), bevelled at its top, and a tapering collar for the glass (each its own colour). The glass,
// and a cage from the foot's rim, are drawn by the game (PartVisuals), above it.
Shape bulb(std::vector<std::uint32_t> decor) {
	const auto ring = [](float half, float y, std::vector<Point> &into) {
		for (int i = 0; i < 8; ++i) {
			float u, v;
			octagon(i, half, u, v);
			into.push_back({ 0.5f + u, y, 0.5f + v });
		}
	};
	Body foot, socket;
	ring(0.25f, 0.0f, foot.points);
	ring(0.25f, 0.06f, foot.points);
	ring(0.21f, 0.1f, foot.points);
	ring(0.16f, 0.1f, socket.points);
	ring(0.13f, 0.24f, socket.points);
	foot.group = 0;
	socket.group = 1;
	Options options;
	options.boxed = options.box_collision = true;
	options.decor = std::move(decor);
	return make("bulb", { 1, 1, 1 }, { foot, socket }, -1, options);
}

// Stairs (Shape::stair): one block high, rising toward +z, `size` cells (x wide, z deep; 2 or 3
// wide as placed). One tread, a thin plate at the bottom of the block across its front half, and a
// thin side plate at each end that runs up along the slope: a wedge under it in front, and behind
// that a wedge the other way up (flat on top), so a side plate is a slanted band one block high. A
// flight is stair on stair, each one block up and one back, its front on the back of the one below:
// its tread lies on that one's back, the plates join in one band and the slopes in one ramp. So any
// stair can begin a flight. The top of a flight (Stair::kTop) has no back: its front only, half as
// deep, which ends at a floor or deck at the top of its block. To the physics a stair is its wedges
// (Body::ramp), whose slope runs from the front of its tread to the front of the next one up.
// Stretched deeper, its steps are longer (a gentler flight); wider, the treads are.
enum class Stair { kMiddle, kTop };

Shape stairs(Stair kind, const std::string &name, const Cell &size) {
	const float w = float(size.x), d = float(size.z);
	const float run = kind == Stair::kTop ? d : 0.5f * d; // the depth of a step
	constexpr float kTread = 0.1f, kSide = 0.1f;
	std::vector<Body> bodies;
	Body tread{ box(kSide, 0, 0, w - kSide, kTread, run) };
	tread.group = 0;
	bodies.push_back(tread);
	for (const float x : { 0.0f, w - kSide }) { // the side plates
		Body side;
		for (const float at : { x, x + kSide }) {
			side.points.insert(side.points.end(), { { at, 0, 0 }, { at, 0, run }, { at, 1, run } });
			if (kind == Stair::kMiddle) {
				side.points.push_back({ at, 1, d });
			}
		}
		side.group = 1;
		bodies.push_back(side);
	}
	Body front{ { { 0, 0, 0 }, { w, 0, 0 }, { 0, 0, run }, { w, 0, run }, { 0, 1, run }, { w, 1, run } } };
	front.ramp = true;
	bodies.push_back(front);
	if (kind == Stair::kMiddle) { // what the stair above stands on
		Body back{ { { 0, 0, run }, { w, 0, run }, { 0, 1, run }, { w, 1, run }, { 0, 1, d }, { w, 1, d } } };
		back.ramp = true;
		bodies.push_back(back);
	}
	Options options;
	options.fixed_axes = 1 << 1; // always one block high
	Shape out = make(name, size, bodies, -1, options);
	out.stair = int(kind);
	return out;
}

// Ladders (Shape::ladder), on a wall at their -z side (z = 0), climbed toward +y. A grab handle is
// a round bar bent into a U, its corners chamfered, standing out of two round plates on the wall:
// its grip a cell's three fifths (12 cm) out, across x. The wide one is three cells across. A ladder
// is two square rails the whole height of its cell, so that ladders stacked make one, a rung across
// between them as far out as a handle's grip, and a bracket from each rail back to the wall. None is
// anything to the physics: the game holds a climber to their grips (Turned::joint_point, the middle
// of the grip; joint_axis, the way up).
enum class Ladder { kHandle, kWideHandle, kLadder };

// A round bar (an octagon around) from `a` to `b`, `r` from its axis to its flat sides, going on
// past both ends by `past` (where it meets another bar at a bend).
Body bar(const Point &a, const Point &b, float r, float past = 0.0f) {
	const Point along = (b - a).normalized();
	const Point helper = std::fabs(along.y) < 0.9f ? Point{ 0, 1, 0 } : Point{ 1, 0, 0 };
	const Point u = along.cross(helper).normalized(), v = along.cross(u);
	Body out;
	for (const Point &end : { a - along * past, b + along * past }) {
		for (int i = 0; i < 8; ++i) {
			float cu = 0, cv = 0;
			octagon(i, r, cu, cv);
			out.points.push_back(end + u * cu + v * cv);
		}
	}
	return out;
}

// A round plate on the wall (z = 0 up to `thick`) around (x, y), `r` to its flat sides.
Body plate(float x, float y, float r, float thick) {
	Body out;
	for (const float z : { 0.0f, thick }) {
		for (int i = 0; i < 8; ++i) {
			float cu = 0, cv = 0;
			octagon(i, r, cu, cv);
			out.points.push_back({ x + cu, y + cv, z });
		}
	}
	return out;
}

Shape ladder(Ladder kind, const std::string &name) {
	constexpr float kOut = 0.6f;  // the grip's middle, out from the wall
	constexpr float kMiddle = 0.5f;
	std::vector<Body> bodies;
	Options options;
	options.boxed = true;    // its whole box, to other parts and the mouse
	options.ladder = int(kind);
	options.axis = { 0, 1, 0 };
	if (kind == Ladder::kLadder) {
		constexpr float kRail = 0.08f, kDeep = 0.12f; // half a rail across and front to back
		for (const float x : { 0.5f, 2.5f }) {
			Body rail{ box(x - kRail, 0, kOut - kDeep, x + kRail, 1, kOut + kDeep) };
			rail.group = 0;
			bodies.push_back(rail);
			Body bracket{ box(x - 0.05f, 0.4f, 0, x + 0.05f, 0.6f, kOut - kDeep) };
			bracket.group = 0;
			bodies.push_back(bracket);
		}
		Body rung = bar({ 0.5f + kRail, kMiddle, kOut }, { 2.5f - kRail, kMiddle, kOut }, 0.07f);
		rung.group = 1;
		bodies.push_back(rung);
		options.point = { 1.5f, kMiddle, kOut };
		options.grip_span = 2.0f - 2.0f * kRail;
	} else {
		const float wide = kind == Ladder::kWideHandle ? 3.0f : 1.0f;
		const float left = kind == Ladder::kWideHandle ? 0.3f : 0.22f, right = wide - left;
		constexpr float kR = 0.065f, kBend = 0.12f, kPast = kR * 0.4142f;
		for (const float x : { left, right }) { // the legs out of the wall, and the plates they stand in
			Body leg = bar({ x, kMiddle, 0.02f }, { x, kMiddle, kOut - kBend }, kR, kPast);
			leg.group = 0;
			bodies.push_back(leg);
			Body foot = plate(x, kMiddle, 0.11f, 0.04f);
			foot.group = 1;
			bodies.push_back(foot);
		}
		Body bend_left = bar({ left, kMiddle, kOut - kBend }, { left + kBend, kMiddle, kOut }, kR, kPast);
		Body bend_right = bar({ right, kMiddle, kOut - kBend }, { right - kBend, kMiddle, kOut }, kR, kPast);
		Body grip = bar({ left + kBend, kMiddle, kOut }, { right - kBend, kMiddle, kOut }, kR, kPast);
		for (Body *one : { &bend_left, &bend_right, &grip }) {
			one->group = 0;
			bodies.push_back(*one);
		}
		options.point = { 0.5f * wide, kMiddle, kOut };
		options.grip_span = right - left;
	}
	const Cell size{ kind == Ladder::kHandle ? 1 : 3, 1, 1 };
	return make(name, size, bodies, -1, options);
}

// ------------------------------------------------------------------ machines

constexpr std::uint32_t kIron = 0x6E7378, kDarkIron = 0x3C4045, kRubber = 0x1C1D1F, kBright = 0xB4B8BC, kSpring = 0x2E3136, kCloth = 0x33302C;
constexpr int kSmallestWheel = 3, kLargestWheel = 15, kWidestWheel = 5; // cells
constexpr int kShortestAxle = 5, kLongestAxle = 15;
constexpr int kShortestGearbox = 2, kLongestGearbox = 4, kThickestGearbox = 5;
constexpr int kShortestArm = 2, kLongestArm = 5;
constexpr float kShaftR = 0.2f; // of a shaft, cells

Body part_of(std::vector<Point> points, int group, std::uint32_t color, int apart = 0) {
	Body out{ std::move(points) };
	out.group = group;
	out.color = color;
	out.apart = apart;
	return out;
}

Body rod(const Point &a, const Point &b, float r, int group, std::uint32_t color, int apart = 0) {
	Body out = bar(a, b, r);
	out.group = group;
	out.color = color;
	out.apart = apart;
	return out;
}

// A box along z whose four long edges are cut off, `cut` cells each way.
Body housing(float x0, float y0, float x1, float y1, float z0, float z1, float cut, int group, std::uint32_t color) {
	std::vector<Point> points;
	for (const float z : { z0, z1 }) {
		for (const float x : { x0, x1 }) {
			const float in = x == x0 ? cut : -cut;
			points.insert(points.end(), { { x + in, y0, z }, { x, y0 + cut, z }, { x, y1 - cut, z }, { x + in, y1, z } });
		}
	}
	return part_of(std::move(points), group, color);
}

Options machine(Drive drive, float weight, std::vector<Shaft> shafts) {
	Options options;
	options.boxed = true;
	options.pipe = true; // closes no space
	options.drive = drive;
	options.weight = weight;
	options.shafts = std::move(shafts);
	return options;
}

// A shaft in its cell: along z, from -z round to +y, or along z with a branch to +y. Bends and
// branches are in a gear housing.
Shape shaft_straight() {
	return make("shaft", { 1, 1, 1 }, { rod({ 0.5f, 0.5f, 0 }, { 0.5f, 0.5f, 1 }, kShaftR, 0, kBright) }, 2,
			machine(Drive::kShaft, 4, { { { 0.5f, 0.5f, 0 }, { 0, 0, -1 } }, { { 0.5f, 0.5f, 1 }, { 0, 0, 1 } } }));
}

Shape shaft_bent(const std::string &name, bool tee) {
	std::vector<Body> bodies = { part_of(box(0.18f, 0.18f, 0.18f, 0.82f, 0.82f, 0.82f), 0, kIron),
		rod({ 0.5f, 0.5f, 0 }, { 0.5f, 0.5f, 0.18f }, kShaftR, 1, kBright), rod({ 0.5f, 0.82f, 0.5f }, { 0.5f, 1, 0.5f }, kShaftR, 1, kBright) };
	std::vector<Shaft> ends = { { { 0.5f, 0.5f, 0 }, { 0, 0, -1 } }, { { 0.5f, 1, 0.5f }, { 0, 1, 0 } } };
	if (tee) {
		bodies.push_back(rod({ 0.5f, 0.5f, 0.82f }, { 0.5f, 0.5f, 1 }, kShaftR, 1, kBright));
		ends.push_back({ { 0.5f, 0.5f, 1 }, { 0, 0, 1 } });
	}
	return make(name, { 1, 1, 1 }, bodies, -1, machine(Drive::kShaft, tee ? 11.0f : 9.0f, ends));
}

// Along z: a housing with a bolted flange round each end and a rib round every cell between, and the
// shaft in and out in its middle, in a bearing. Longer, it holds more gears; thicker (`thick` cells,
// an odd number), it takes more torque.
Shape gearbox(const std::string &name, int thick, int length) {
	const float t = float(thick), l = float(length), middle = 0.5f * t, in = 0.09f + 0.03f * t, edge = 0.03f, cut = 0.16f * t, bearing = 0.22f + 0.1f * t;
	std::vector<Body> bodies = { housing(in, in, t - in, t - in, 0.3f, l - 0.3f, cut, 0, kIron),
		housing(edge, edge, t - edge, t - edge, 0.18f, 0.3f, cut, 1, kDarkIron), housing(edge, edge, t - edge, t - edge, l - 0.3f, l - 0.18f, cut, 1, kDarkIron),
		rod({ middle, middle, 0.08f }, { middle, middle, 0.18f }, bearing, 0, kIron), rod({ middle, middle, l - 0.18f }, { middle, middle, l - 0.08f }, bearing, 0, kIron),
		rod({ middle, middle, 0 }, { middle, middle, 0.08f }, kShaftR, 2, kBright), rod({ middle, middle, l - 0.08f }, { middle, middle, l }, kShaftR, 2, kBright) };
	const float rib = 0.5f * (in + edge);
	for (int at = 1; at < length; ++at) {
		bodies.push_back(housing(rib, rib, t - rib, t - rib, float(at) - 0.06f, float(at) + 0.06f, cut, 0, kIron));
	}
	if (thick > 1) { // the bolts of the flanges, two by each corner
		const float near = 0.16f, far = cut + 0.22f, r = 0.07f;
		for (const auto &[x, y] : { std::pair{ near, far }, std::pair{ far, near } }) {
			for (const float px : { x, t - x }) {
				for (const float py : { y, t - y }) {
					bodies.push_back(part_of(box(px - r, py - r, 0.11f, px + r, py + r, 0.18f), 2, kBright));
					bodies.push_back(part_of(box(px - r, py - r, l - 0.18f, px + r, py + r, l - 0.11f), 2, kBright));
				}
			}
		}
	}
	return make(name, { thick, thick, length }, bodies, 2, machine(Drive::kGearbox, 30.0f * l * std::pow(t, 1.6f), { { { middle, middle, 0 }, { 0, 0, -1 } }, { { middle, middle, l }, { 0, 0, 1 } } }));
}

// The shaft in at the top, toward -z; out of the bottom one toward -z, under what drives it, and one
// toward +z.
Shape transfer_case() {
	std::vector<Body> bodies = { housing(0.1f, 0.1f, 0.9f, 1.9f, 0.3f, 1.7f, 0.2f, 0, kIron), housing(0.06f, 0.06f, 0.94f, 1.94f, 0.94f, 1.06f, 0.2f, 0, kIron),
		housing(0.03f, 0.03f, 0.97f, 1.97f, 0.18f, 0.3f, 0.2f, 1, kDarkIron), housing(0.03f, 0.03f, 0.97f, 1.97f, 1.7f, 1.82f, 0.2f, 1, kDarkIron) };
	for (const auto &[y, z0, z1] : { std::array{ 1.5f, 0.18f, 0.0f }, std::array{ 0.5f, 0.18f, 0.0f }, std::array{ 0.5f, 1.82f, 2.0f } }) { // each in its bearing
		const float out = z1 > z0 ? z0 + 0.1f : z0 - 0.1f;
		bodies.push_back(rod({ 0.5f, y, z0 }, { 0.5f, y, out }, 0.32f, 0, kIron));
		bodies.push_back(rod({ 0.5f, y, out }, { 0.5f, y, z1 }, kShaftR, 2, kBright));
	}
	return make("transfer_case", { 1, 2, 2 }, bodies, -1, machine(Drive::kTransfer, 95, { { { 0.5f, 1.5f, 0 }, { 0, 0, -1 } }, { { 0.5f, 0.5f, 0 }, { 0, 0, -1 } }, { { 0.5f, 0.5f, 2 }, { 0, 0, 1 } } }));
}

Shape differential() {
	const std::vector<Body> bodies = { rod({ 0.18f, 0.5f, 0.5f }, { 0.82f, 0.5f, 0.5f }, 0.42f, 0, kIron),
		rod({ 0, 0.5f, 0.5f }, { 0.18f, 0.5f, 0.5f }, kShaftR, 1, kBright), rod({ 0.82f, 0.5f, 0.5f }, { 1, 0.5f, 0.5f }, kShaftR, 1, kBright),
		rod({ 0.5f, 0.5f, 0 }, { 0.5f, 0.5f, 0.08f }, kShaftR, 1, kBright), rod({ 0.5f, 0.5f, 0.92f }, { 0.5f, 0.5f, 1 }, kShaftR, 1, kBright) };
	return make("differential", { 1, 1, 1 }, bodies, -1, machine(Drive::kDifferential, 35,
			{ { { 0.5f, 0.5f, 0 }, { 0, 0, -1 } }, { { 0.5f, 0.5f, 1 }, { 0, 0, 1 } }, { { 0, 0.5f, 0.5f }, { -1, 0, 0 } }, { { 1, 0.5f, 0.5f }, { 1, 0, 0 } } }));
}

// Bolted to the vehicle on its -x side, where a shaft may come in; a wheel goes on its +x side.
Shape hub() {
	const std::vector<Body> bodies = { part_of(box(0, 0.05f, 0.05f, 0.35f, 0.95f, 0.95f), 0, kIron), rod({ 0.35f, 0.5f, 0.5f }, { 0.8f, 0.5f, 0.5f }, 0.34f, 1, kDarkIron),
		rod({ 0.8f, 0.5f, 0.5f }, { 1, 0.5f, 0.5f }, kShaftR, 2, kBright) };
	return make("hub", { 1, 1, 1 }, bodies, -1, machine(Drive::kHub, 18, { { { 0, 0.5f, 0.5f }, { -1, 0, 0 } }, { { 1, 0.5f, 0.5f }, { 1, 0, 0 }, true } }));
}

// Along x, `wide` cells: the beam in the lower row, a differential in its middle with the shaft in
// and out along z, a hub at each end; over it a leaf spring at each side, which is bolted to the
// vehicle above at both its ends.
Shape leaf_axle(const std::string &name, int wide) {
	const float w = float(wide), middle = 0.5f * w, y = 0.5f, z = 2.5f;
	std::vector<Body> bodies = { rod({ 0.35f, y, z }, { middle - 0.55f, y, z }, 0.27f, 0, kDarkIron, 1), rod({ middle + 0.55f, y, z }, { w - 0.35f, y, z }, 0.27f, 0, kDarkIron, 1),
		rod({ middle - 0.55f, y, z }, { middle + 0.55f, y, z }, 0.48f, 1, kIron, 1), rod({ 0, y, z }, { 0.35f, y, z }, 0.42f, 1, kIron, 1), rod({ w - 0.35f, y, z }, { w, y, z }, 0.42f, 1, kIron, 1),
		rod({ middle, y, 0 }, { middle, y, z - 0.48f }, kShaftR, 2, kBright, 1), rod({ middle, y, z + 0.48f }, { middle, y, 5 }, kShaftR, 2, kBright, 1) };
	for (const int side : { 0, 1 }) {
		const float x = side == 0 ? 1.1f : w - 1.1f, a = x - 0.17f, b = x + 0.17f;
		const auto leaf = [&](float z0, float y0, float z1, float y1, float thick) { // sloped, along z
			std::vector<Point> points;
			for (const float edge : { a, b }) {
				points.insert(points.end(), { { edge, y0, z0 }, { edge, y0 - thick, z0 }, { edge, y1, z1 }, { edge, y1 - thick, z1 } });
			}
			return part_of(std::move(points), 3, kSpring, 2 + side);
		};
		bodies.push_back(leaf(0.25f, 1.72f, z, 1.12f, 0.14f)); // the long one, eye to eye
		bodies.push_back(leaf(z, 1.12f, 4.75f, 1.72f, 0.14f));
		bodies.push_back(leaf(1.0f, 1.38f, z, 0.98f, 0.12f)); // and two shorter under it
		bodies.push_back(leaf(z, 0.98f, 4.0f, 1.38f, 0.12f));
		bodies.push_back(leaf(1.7f, 1.05f, z, 0.86f, 0.1f));
		bodies.push_back(leaf(z, 0.86f, 3.3f, 1.05f, 0.1f));
		for (const auto &[z0, z1] : { std::pair{ 0.02f, 0.48f }, std::pair{ 4.52f, 4.98f } }) {
			bodies.push_back(part_of(box(x - 0.3f, 1.5f, z0, x + 0.3f, 2, z1), 4, kIron));
		}
	}
	Options options = machine(Drive::kAxle, 60.0f + 17.0f * w, { { { middle, y, 0 }, { 0, 0, -1 } }, { { middle, y, 5 }, { 0, 0, 1 } }, { { 0, y, z }, { -1, 0, 0 }, true }, { { w, y, z }, { 1, 0, 0 }, true } });
	return make(name, { wide, 2, 5 }, bodies, -1, options);
}

// Along x, `wide` cells: bolted to the vehicle on its -x side, where a shaft may come in; two
// wishbones lead out to the hub on its +x side, with the shaft between them and a coil spring from the
// bracket's top down to the lower one. Drawn apart: 1 what goes up and down with the wheel, 2 what
// swings between that and the bracket, 3 the spring.
Shape wishbone(const std::string &name, int wide) {
	const float w = float(wide), z = 1.5f, y = 1.5f, low = 0.62f, high = 2.36f, out = w - 0.42f, in = 0.3f;
	std::vector<Body> bodies = { part_of(box(0, 0.3f, 0.1f, 0.22f, 2.95f, 2.9f), 0, kIron), part_of(box(0.22f, 2.7f, 1.1f, 0.75f, 2.95f, 1.9f), 0, kIron),
		part_of(box(out - 0.13f, 0.42f, 1.22f, out + 0.13f, 2.56f, 1.78f), 1, kDarkIron, 1), rod({ out + 0.1f, y, z }, { w, y, z }, 0.42f, 1, kIron, 1) };
	for (const float side : { -1.0f, 1.0f }) {
		bodies.push_back(rod({ in, low, z + side * 1.05f }, { out - 0.1f, low, z + side * 0.12f }, 0.11f, 2, kDarkIron, 2));
		bodies.push_back(rod({ in, high, z + side * 0.85f }, { out - 0.1f, high, z + side * 0.12f }, 0.09f, 2, kDarkIron, 2));
	}
	bodies.push_back(rod({ 0.22f, y, z }, { out, y, z }, 0.15f, 3, kBright, 2));
	const Point top{ 0.52f, 2.7f, z }, foot{ in + 0.55f * (out - in), low + 0.05f, z }, along = foot - top;
	bodies.push_back(rod(top, top + along * 0.5f, 0.07f, 4, kBright, 3)); // the damper: its rod, and its body below
	bodies.push_back(rod(top + along * 0.5f, foot, 0.13f, 5, kSpring, 3));
	for (int i = 0; i < 9; ++i) { // the coils
		const float from = 0.05f + 0.1f * float(i);
		bodies.push_back(rod(top + along * from, top + along * (from + 0.045f), 0.25f, 5, kSpring, 3));
	}
	return make(name, { wide, 3, 3 }, bodies, -1, machine(Drive::kArm, 22.0f + 8.0f * w, { { { 0, y, z }, { -1, 0, 0 } }, { { w, y, z }, { 1, 0, 0 }, true } }));
}

// Its axle along x: a tire of kTread sides around a rim, as wide as its box, and a disc in the rim's
// middle with the hub through it.
Shape wheel() {
	constexpr int kTread = 32;
	constexpr float kD = 5.0f, kC = 2.5f, kRim = 0.6f; // how far out the rim is of the tire
	const auto ring = [&](float x, float r, float at) { // r to the middle of a side; `at`: which corner
		const float angle = (at + 0.5f) * 2.0f * kPi / float(kTread), out = r / std::cos(kPi / float(kTread));
		return Point{ x, kC + out * std::cos(angle), kC + out * std::sin(angle) };
	};
	std::vector<Body> bodies;
	const float outer = 0.5f * kD, inner = outer * kRim;
	for (int i = 0; i < kTread; ++i) {
		std::vector<Point> points;
		for (const float at : { float(i), float(i + 1) }) {
			points.insert(points.end(), { ring(0, inner, at), ring(0, outer * 0.93f, at), ring(0.14f, outer, at), ring(0.86f, outer, at), ring(1, outer * 0.93f, at), ring(1, inner, at) });
		}
		bodies.push_back(part_of(std::move(points), 0, kRubber, 1));
	}
	const auto disc = [&](float x0, float x1, float r, int group, std::uint32_t color) {
		std::vector<Point> points;
		for (int i = 0; i < kTread; ++i) {
			points.push_back(ring(x0, r, float(i)));
			points.push_back(ring(x1, r, float(i)));
		}
		bodies.push_back(part_of(std::move(points), group, color, 1));
	};
	disc(0.3f, 0.7f, inner, 1, Shape::kPlacedColor);
	disc(0.0f, 1.0f, 0.45f, 2, kDarkIron);
	for (int i = 0; i < 4; ++i) { // bolted ribs, so that it is seen turning
		const float angle = float(i) * 0.5f * kPi, c = std::cos(angle), s = std::sin(angle);
		std::vector<Point> points;
		for (const float x : { 0.18f, 0.82f }) {
			for (const auto &[r, across] : { std::pair{ 0.45f, 0.2f }, std::pair{ 0.45f, -0.2f }, std::pair{ inner * 0.92f, 0.12f }, std::pair{ inner * 0.92f, -0.12f } }) {
				points.push_back({ x, kC + r * c - across * s, kC + r * s + across * c });
			}
		}
		bodies.push_back(part_of(std::move(points), 1, Shape::kPlacedColor, 1));
	}
	return make("wheel", { 1, 5, 5 }, bodies, -1, machine(Drive::kWheel, 65, { { { 0, kC, kC }, { -1, 0, 0 }, true }, { { 1, kC, kC }, { 1, 0, 0 }, true } }));
}

// A section of an engine, or a manifold, with a setup (engines.h); `form` as new_engine() or new_manifold()
// makes it. In one turn only, or all.
Shape engineered(const Shape &form, std::uint32_t setup, int only = -1) {
	const bool engine = form.drive == Drive::kEngine;
	const EngineDrawing drawing = engine ? draw_engine(form, setup) : draw_manifold(form, setup);
	std::vector<Body> bodies;
	for (const std::vector<Point> &solid : drawing.solids) {
		bodies.push_back(part_of(solid, 0, kIron));
	}
	Options options = machine(form.drive, engine_mass(form, setup), drawing.shafts);
	options.boxed = false; // others may stand between its cylinders
	options.drawing = &drawing;
	options.only = only;
	options.point = drawing.middle;
	Shape out = make(form.name, drawing.size, bodies, -1, options);
	out.engine_size = form.engine_size;
	out.radial = form.radial;
	out.service = form.service;
	return out;
}

Shape new_engine(const std::string &name, int size, bool radial) {
	Shape form;
	form.name = name;
	form.drive = Drive::kEngine;
	form.engine_size = size;
	form.radial = radial;
	return engineered(form, 0);
}

Shape new_manifold(const std::string &name, Service service) {
	Shape form;
	form.name = name;
	form.drive = Drive::kManifold;
	form.service = service;
	return engineered(form, 0);
}

// Whoever sits in it looks toward -z. Only what is seen of it is in the way of other parts; its
// steering wheel is drawn by the game, which turns it.
Shape driver_seat() {
	std::vector<Body> bodies = { part_of(box(0.75f, 0, 3.2f, 2.25f, 1.3f, 5.2f), 0, kDarkIron), part_of(box(0.35f, 1.3f, 2.9f, 2.65f, 2.0f, 5.3f), 1, kCloth) };
	std::vector<Point> back;
	for (const float x : { 0.4f, 2.6f }) {
		back.insert(back.end(), { { x, 1.9f, 5.3f }, { x, 1.9f, 5.75f }, { x, 5.0f, 5.55f }, { x, 5.0f, 6.0f } });
	}
	bodies.push_back(part_of(std::move(back), 1, kCloth));
	const Point hand = kSeatHand, foot = kSeatFoot;
	bodies.push_back(part_of(box(1.1f, 0, 0.05f, 1.9f, 0.45f, 0.75f), 0, kDarkIron));
	bodies.push_back(rod(foot, hand, 0.13f, 0, kDarkIron));
	// The steering wheel: a ring of sixteen pieces across its column, three spokes and the hub they meet in.
	const Point along = (hand - foot).normalized(), u{ 1, 0, 0 }, v = along.cross(u).normalized();
	const auto around = [&](float r, float angle, float out) { return hand + u * (r * std::cos(angle)) + v * (r * std::sin(angle)) + along * out; };
	for (int i = 0; i < 16; ++i) {
		std::vector<Point> points;
		for (const float angle : { float(i) * kPi / 8.0f, float(i + 1) * kPi / 8.0f }) {
			for (const float r : { 0.98f, 1.14f }) {
				points.push_back(around(r, angle, 0.0f));
				points.push_back(around(r, angle, 0.14f));
			}
		}
		bodies.push_back(part_of(std::move(points), 2, kRubber, 1));
	}
	for (const float angle : { 0.0f, kPi, -0.5f * kPi }) {
		bodies.push_back(rod(around(0.12f, angle, 0.07f), around(1.0f, angle, 0.07f), 0.06f, 2, kRubber, 1));
	}
	bodies.push_back(rod(hand + along * -0.02f, hand + along * 0.17f, 0.24f, 2, kRubber, 1));
	Options options = machine(Drive::kSeat, 28, {});
	options.boxed = false;
	options.point = kSeatHips;
	options.axis = { 0, 1, 0 };
	return make("driver_seat", { 3, 5, 6 }, bodies, -1, options);
}

bool near(const Point &a, const Point &b) { return (a - b).length() < kClose; }

// Whether two parts as they stand look and work the same: their faces, what they turn or slide on and
// where shafts and pistons meet them. `paint`: which of the second's paints each of the first's is.
bool alike(const Shape &form, const Turned &a, const Turned &b, std::array<int, kPaints> &paint, bool to_look_at = false) {
	if (a.size != b.size || a.faces.size() != b.faces.size()) {
		return false;
	}
	paint.fill(-1);
	for (const Face &face : a.faces) {
		int &as = paint[std::size_t(face.paint)];
		const auto found = std::find_if(b.faces.begin(), b.faces.end(), [&](const Face &theirs) {
			return (as < 0 || theirs.paint == as) && theirs.moving == face.moving && theirs.glass == face.glass && theirs.apart == face.apart && near(theirs.normal, face.normal) &&
					same_outline(theirs.points, face.points);
		});
		if (found == b.faces.end()) {
			return false;
		}
		as = found->paint;
	}
	for (int i = 0; i < kPaints; ++i) { // what no face has (Shape::decor) stays as it is
		paint[std::size_t(i)] = paint[std::size_t(i)] < 0 ? i : paint[std::size_t(i)];
	}
	if (to_look_at) {
		return true;
	}
	const bool turns = a.joint_axis.length() > 0.5f, slides = form.track > 0; // else the points mean nothing
	if (!near(a.joint_axis, b.joint_axis) || (turns && !near(a.joint_point, b.joint_point)) || (slides && !near(a.track_at, b.track_at)) || a.rods.size() != b.rods.size() ||
			a.shafts.size() != b.shafts.size()) {
		return false;
	}
	return std::all_of(a.rods.begin(), a.rods.end(), [&](const Rod &rod) {
		return std::any_of(b.rods.begin(), b.rods.end(), [&](const Rod &theirs) { return near(theirs.base, rod.base) && near(theirs.head, rod.head); });
	}) && std::all_of(a.shafts.begin(), a.shafts.end(), [&](const Shaft &shaft) {
		return std::any_of(b.shafts.begin(), b.shafts.end(), [&](const Shaft &theirs) { return near(theirs.at, shaft.at) && near(theirs.way, shaft.way) && theirs.hub == shaft.hub; });
	});
}

// The mirror images of a part, in its own terms. As it is made it may look and work the same mirrored
// some way (a wedge left to right); then its image in any turn is itself, turned. If it does no way,
// its image is itself mirrored (is_mirrored()). Also the turns it looks the same in (Shape::same).
void find_mirrors(Shape &shape) {
	struct Way { // a way it is alike turned or mirrored: a turn of it as it is made
		int turn = 0;
		std::array<int, kPaints> paint{};
	};
	std::vector<Way> all, mirrored;
	const int left_right = kRotations; // turn 0 mirrored across x
	for (int t = 0; t < kTurns; ++t) {
		Way way;
		way.turn = t;
		// (An engine's sides may all look alike, but its setup says which is which: only itself, mirrored if it has to be.)
		const bool made_ways = shape.drive == Drive::kEngine || shape.drive == Drive::kManifold;
		if ((!made_ways || t == 0) && (!shape.faced || t == 0 || t == left_right) && alike(shape, shape.turned[std::size_t(t)], shape.turned[0], way.paint)) {
			all.push_back(way);
			if (is_mirrored(t) && turn_after(t, t) == 0) { // a mirror undoes itself; turned and mirrored at once isn't one
				mirrored.push_back(way);
			}
		}
	}
	// Left to right before front to back before top to bottom, so that parts stay the way up they are.
	const auto worth = [](const Way &way) {
		for (const auto &[axis, first] : { std::pair{ 0, 0 }, std::pair{ 2, 1 }, std::pair{ 1, 2 } }) {
			if (way.turn == turn_of(across(axis))) {
				return first;
			}
		}
		return 3 + way.turn;
	};
	std::sort(mirrored.begin(), mirrored.end(), [&](const Way &a, const Way &b) { return worth(a) < worth(b); });
	for (int t = 0; t < kTurns; ++t) {
		for (int axis = 0; axis < 3; ++axis) {
			Shape::Mirror &out = shape.mirrors[std::size_t(t)][std::size_t(axis)];
			out.shape = -1;
			out.turn = mirrored_turn(t, axis);
			for (int i = 0; i < kPaints; ++i) {
				out.paint[std::size_t(i)] = i;
			}
			if (!is_mirrored(out.turn) || mirrored.empty()) {
				continue;
			}
			// The one that leaves its turn as it is, if there is one; so an image's image is the part again.
			const int stays = turn_after(turn_back(t), out.turn);
			const auto same = std::find_if(mirrored.begin(), mirrored.end(), [&](const Way &way) { return way.turn == stays; });
			const Way &way = same != mirrored.end() ? *same : mirrored.front();
			out.turn = turn_after(out.turn, way.turn);
			out.paint = way.paint;
		}
		shape.same[std::size_t(t)] = kTurns;
		for (const Way &way : all) {
			const int as = turn_after(t, way.turn);
			if (as < shape.same[std::size_t(t)]) {
				shape.same[std::size_t(t)] = as;
				shape.same_paint[std::size_t(t)] = way.paint;
			}
		}
	}
}

// A frame's mirror image is the frame the mirror image of its glass has there, turned as frames on
// that glass are (Shape::frame_turn): so it goes where Build::frame_for() would put it, never where
// another frame of that glass may be.
void find_frame_mirrors(std::vector<Shape> &all, int self) {
	Shape &shape = all[std::size_t(self)];
	const Shape &glass = all[std::size_t(shape.frame_of)];
	for (int t = 0; t < kTurns; ++t) {
		const int on = turn_after(t, shape.frame_turn); // the glass's turn
		for (int axis = 0; axis < 3; ++axis) {
			const Shape::Mirror &image = glass.mirrors[std::size_t(on)][std::size_t(axis)];
			const Turned &wanted = shape.turned[std::size_t(mirrored_turn(t, axis))];
			for (const int frame : glass.frames) {
				const int turn = turn_after(image.turn, turn_back(all[std::size_t(frame)].frame_turn));
				Shape::Mirror mirror;
				if (alike(shape, wanted, all[std::size_t(frame)].turned[std::size_t(turn)], mirror.paint)) {
					mirror.shape = frame == self ? -1 : frame;
					mirror.turn = turn;
					shape.mirrors[std::size_t(t)][std::size_t(axis)] = mirror;
					break;
				}
			}
		}
	}
}

std::vector<Shape> make_all() {
	std::vector<Shape> out;
	out.push_back(block("block"));
	for (const int length : { 1, 2, 4, 8 }) {
		out.push_back(wedge(length == 1 ? "wedge" : "wedge_1x" + std::to_string(length), length));
	}
	const std::vector<std::pair<int, int>> corners = { { 1, 1 }, { 2, 2 }, { 4, 4 }, { 8, 8 }, { 1, 2 }, { 2, 4 }, { 4, 8 } };
	for (const auto &[a, b] : corners) {
		const std::string size = a == 1 && b == 1 ? "" : "_" + std::to_string(a) + "x" + std::to_string(b);
		out.push_back(corner("corner" + size, a, b));
		out.push_back(inner_corner("inner_corner" + size, a, b));
	}
	const std::vector<std::pair<int, int>> pyramids = { { 1, 1 }, { 1, 2 }, { 1, 4 }, { 1, 8 }, { 2, 2 } };
	for (const auto &[a, b] : pyramids) {
		const std::string size = a == 1 && b == 1 ? "" : "_" + std::to_string(a) + "x" + std::to_string(b);
		out.push_back(pyramid("pyramid" + size, a, b));
		out.push_back(inverse_pyramid("inverse_pyramid" + size, a, b));
	}
	for (const float half : { 0.25f, 0.5f }) {
		const std::string kind = half < 0.3f ? "pipe_small" : "pipe_large";
		Body tube{ pipe(half, 1.0f) };
		tube.group = 0;
		tube.ends_apart = true;
		Options options;
		options.boxed = options.box_collision = true; // to the physics and the editor its whole cell
		options.pipe = true;
		out.push_back(make(kind, { 1, 1, 1 }, { tube }, 2, options));
		out.push_back(make(kind + "_bend", { 1, 1, 1 }, elbow(half), -1, options));
	}
	// Junctions, every way pipes can meet in one cell (the straight pipe and the bend above): each has
	// one going -z, so that put on a face it joins what is there. New parts go last; see below.
	const std::vector<std::pair<std::string, std::vector<int>>> junctions = {
		{ "end", { 4 } }, { "tee", { 4, 5, 1 } }, { "corner", { 4, 1, 3 } }, { "cross", { 4, 5, 0, 1 } },
		{ "tee_corner", { 4, 5, 1, 3 } }, { "five", { 4, 5, 0, 1, 3 } }, { "six", { 0, 1, 2, 3, 4, 5 } },
	};
	out.push_back(servo());
	out.push_back(large_servo());
	out.push_back(hinge(false, false));
	out.push_back(hinge(true, false));
	out.push_back(large_hinge());
	out.push_back(dial());
	Options knob;
	knob.boxed = knob.box_collision = true;
	// Controls are a whole cell (0.2 m every way); what moves on them stands on top of it, past the
	// collider, so that panels of them can be packed tight.
	// The colours of what the game draws on controls (Shape::decor), placed in these: what one holds
	// (a knob's cap, a switch's rocker or handle, a button's cap, a slider's knobs), what it stands in
	// (a switch's frame or plate, a button's ring), a lamp's lens or glass (its tint) and what holds it.
	const auto controls = [&](std::vector<std::uint32_t> decor) {
		Options with = knob;
		with.decor = std::move(decor);
		return with;
	};
	// A lamp's lens is its tint (ControlLook.tint()), and what it shines in when it is only switched on: near white.
	constexpr std::uint32_t kBlack = 0x1F1F21, kChrome = 0xB8BABB, kRed = 0xD9332A, kIvory = 0xEBEBE6, kLens = 0xF4F4F0, kWarm = 0xF8F0DA;
	out.push_back(make("knob", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, controls({ kBlack })));
	// New parts go last, so that the numbers of the others stay as they were. A new part:
	//   1. its shape: make(name, size, bodies, run_axis, options), as its own pieces (convex, of
	//      points in cells from 0 to size). Options say what it is to the rest: `boxed` takes up its
	//      whole cell to other parts (and `box_collision` to the physics), `pipe` closes no space,
	//      `fixed_axes` limits stretching (a thin wall's thickness, a 45 degree slope), `joint` and
	//      its point, axis and limits make a servo or hinge, whose moving pieces turn. A piece that
	//      is glass (Body::glass, Body::sheet: windows) is drawn apart and see-through. Faces, the
	//      outline of its sides, turns, mirror images, stretching, physics hulls (F3), closed
	//      spaces and bodies all come from the pieces and these options, with nothing more to do.
	//      A mirror image is never a part of its own: every part can be mirrored (is_mirrored()), and
	//      find_mirrors() sees which look the same so. What looks one way only for what the game
	//      draws on it says so (Options::faced; what has `decor` does).
	//   2. PartCatalog.PARTS (name, tab, description), FAMILIES if it is one size or kind of
	//      another part (one icon, Left / Right);
	//      VehicleEditor.POINTING if it should stand on the face it is put on. The UI self test
	//      fails for a shape that has none of these.
	//   3. a doctest of what is new about it (tests/test_volumes.cpp for how it closes a space,
	//      tests/test_glass.cpp for glass). tests/test_building.cpp already checks every part is
	//      closed, as big as it says and mirrored right in all its turns, and that what has
	//      settings or links has a cell of its own to keep them by (Turned::key).
	out.push_back(hinge(false, true));
	out.push_back(hinge(true, true));
	out.push_back(processor("processor", 1, 1));
	out.push_back(make("switch", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, controls({ kIvory, kBlack }))); // its rocker: PartVisuals
	out.push_back(processor("processor_1x2", 1, 2));
	out.push_back(processor("processor_2x2", 2, 2));
	out.push_back(light({ kLens, kBlack }));
	out.push_back(make("slider", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, controls({ 0x9A9CA1 }))); // its tracks and knobs: PartVisuals
	out.push_back(make("button", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, controls({ kRed, kBlack }))); // its cap: PartVisuals
	out.push_back(panel("panel", Thin::kPanel));
	out.push_back(panel("panel_triangle", Thin::kTriangle));
	for (const float half : { 0.25f, 0.5f }) {
		Options options;
		options.boxed = options.box_collision = options.pipe = true;
		for (const auto &[name, ways] : junctions) {
			out.push_back(make(std::string(half < 0.3f ? "pipe_small_" : "pipe_large_") + name, { 1, 1, 1 }, junction(half, ways), -1, options));
		}
	}
	out.push_back(panel("panel_mitre", Thin::kMitre));
	out.push_back(panel("panel_slope", Thin::kSlope));
	out.push_back(panel("panel_tip", Thin::kTip));
	std::vector<Window> windows = { window_of(Pane::kFlat, "glass", { 1, 1, 1 }), window_of(Pane::kTriangle, "glass_triangle", { 1, 1, 1 }) };
	for (const int length : { 1, 2, 4, 8 }) { // where wedges would be (wedge()); any other length is one stretched
		windows.push_back(window_of(Pane::kSlope, length == 1 ? "glass_slope" : "glass_slope_1x" + std::to_string(length), { 1, 1, length }));
	}
	windows.push_back(window_of(Pane::kCorner, "glass_corner", { 1, 1, 1 }));
	windows.push_back(window_of(Pane::kPyramid, "glass_pyramid", { 1, 1, 1 }));
	std::vector<int> glass_at;
	for (const Window &window : windows) {
		glass_at.push_back(int(out.size()));
		out.push_back(glass(window));
	}
	for (std::size_t i = 0; i < windows.size(); ++i) { // their frames after them all
		for (Shape &frame : frames_of(windows[i])) {
			frame.frame_of = glass_at[i];
			out[std::size_t(glass_at[i])].frames.push_back(int(out.size()));
			out.push_back(std::move(frame));
		}
	}
	out.push_back(heavy_hinge("hinge_heavy", 1, 1, 2, 1, { 0.5f }, kHeavyTorque));
	out.push_back(heavy_hinge("hinge_heavy_large", 3, 2, 3, 1, { 0.75f, 2.25f }, kLargeHeavyTorque));
	for (const bool turned : { false, true }) {
		const std::string suffix = turned ? "_turned" : "";
		out.push_back(heavy_servo("servo_heavy" + suffix, 3, turned, kHeavyServoTorque));
		out.push_back(heavy_servo("servo_heavy_large" + suffix, 5, turned, kLargeHeavyServoTorque));
	}
	out.push_back(track(1));
	out.push_back(track(2));
	out.push_back(carriage(1));
	out.push_back(carriage(2));
	// Thin panels, a quarter of a cell thick (5 cm): skins, wings and light walls. There is no thin
	// sloped panel or panel corner: across 45 degrees they would be too thin for any collision shape
	// once it is kGive smaller all round.
	out.push_back(panel("panel_thin", Thin::kPanel, 0.25f));
	out.push_back(panel("panel_thin_triangle", Thin::kTriangle, 0.25f));
	out.push_back(panel("panel_thin_mitre", Thin::kMitre, 0.25f));
	// An indicator: a control block with a small lens on top (drawn by the game, which lights it; it
	// gives no light). A bulb: a socket on the floor of its cell, its glass (and cage) drawn by the
	// game; it lights what is round it like a light. Both are their whole cell to the physics.
	out.push_back(make("indicator", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, controls({ kLens, kChrome })));
	out.push_back(bulb({ kWarm, kBlack }));
	// Stairs: 2 and 3 blocks wide, and the top of a flight of each.
	for (const int wide : { 2, 3 }) {
		const std::string named = wide == 2 ? "stairs" : "stairs_wide";
		out.push_back(stairs(Stair::kMiddle, named, { wide, 1, 2 }));
		out.push_back(stairs(Stair::kTop, named + "_top", { wide, 1, 1 }));
	}
	// Ladders: a grab handle, a wide one and a ladder of two rails and a rung.
	out.push_back(ladder(Ladder::kHandle, "handle"));
	out.push_back(ladder(Ladder::kWideHandle, "handle_wide"));
	out.push_back(ladder(Ladder::kLadder, "ladder"));
	// Machines (Shape::drive): the parts of a drivetrain, its wheels and who drives it.
	out.push_back(shaft_straight());
	out.push_back(shaft_bent("shaft_corner", false));
	out.push_back(shaft_bent("shaft_tee", true));
	out.push_back(gearbox("gearbox_small", 1, 2));
	out.push_back(differential());
	out.push_back(hub());
	out.push_back(leaf_axle("leaf_axle", 7));
	out.push_back(wheel());
	out.push_back(driver_seat());
	out.push_back(transfer_case());
	out.push_back(wishbone("wishbone", 3));
	// Engines: sections of crankshaft to put cylinders on (engines.h), and what goes on those.
	const char *const sizes[kEngineSizes] = { "small", "medium", "large", "huge" };
	for (const bool radial : { false, true }) {
		for (int size = 0; size < kEngineSizes; ++size) {
			if (!radial || kRadialCounts[std::size_t(size)] > 0) {
				out.push_back(new_engine(std::string(radial ? "radial_" : "crankshaft_") + sizes[size], size, radial));
			}
		}
	}
	const char *const services[kServices] = { "manifold_air", "manifold_fuel", "manifold_coolant", "manifold_exhaust" };
	for (int i = 0; i < kServices; ++i) {
		out.push_back(new_manifold(services[i], Service(i)));
	}
	// What follows from what a part is, the same for every part, new ones too:
	//   stretchy   what isn't boxed and has no joint (blocks, wedges, panels), and a straight pipe
	//              along its length; not joints, controls, lights, bends or junctions
	//   seals_box  boxed and no joint and no pipe: controls and lights, which close their cell
	//   closes     all but pipes (Options::pipe) and frames (the glass they are on closes)
	for (Shape &shape : out) {
		const bool pipe = !shape.closes && !shape.frame && shape.ladder < 0, straight = shape.turned[0].run_axis >= 0;
		shape.stretchy = shape.joint == Joint::kNone && (!shape.boxed || (pipe && straight));
		shape.seals_box = shape.boxed && shape.joint == Joint::kNone && !pipe && shape.ladder < 0;
		if (shape.drive != Drive::kNone) { // machines: how far is in most_of(), least_of()
			shape.stretchy = shape.drive == Drive::kWheel || shape.drive == Drive::kAxle || shape.drive == Drive::kArm || shape.drive == Drive::kGearbox || (shape.drive == Drive::kShaft && straight);
			shape.seals_box = false;
		}
	}
	for (Shape &shape : out) {
		find_mirrors(shape);
	}
	for (std::size_t i = 0; i < out.size(); ++i) { // frames after their glass
		if (out[i].frame) {
			find_frame_mirrors(out, int(i));
		}
	}
	return out;
}

} // namespace

namespace {

// `base` stretched to the box `size` (both whole cells).
Turned stretched(const Turned &base, const Cell &size, bool boxed) {
	Turned out = base;
	out.size = size;
	const Point scale{ float(size.x) / float(base.size.x), float(size.y) / float(base.size.y), float(size.z) / float(base.size.z) };
	const auto at = [&](const Point &p) { return Point{ p.x * scale.x, p.y * scale.y, p.z * scale.z }; };
	// A plane's normal goes the other way: it is scaled by the inverse.
	const auto normal = [&](const Point &n) { return Point{ n.x / scale.x, n.y / scale.y, n.z / scale.z }.normalized(); };
	for (Face &face : out.faces) {
		for (Point &p : face.points) {
			p = at(p);
		}
		face.normal = normal(face.normal);
	}
	for (Shaft &shaft : out.shafts) {
		shaft.at = at(shaft.at);
	}
	for (Piece &piece : out.pieces) {
		for (Piece::Plane &plane : piece.planes) {
			for (Point &p : plane.points) {
				p = at(p);
			}
			plane.normal = normal(plane.normal);
			plane.offset = plane.normal.dot(plane.points[0]);
		}
	}
	for (int side = 0; side < kSides; ++side) {
		const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
		const bool whole = std::any_of(out.faces.begin(), out.faces.end(), [&](const Face &face) { return face.side == side && face.whole; });
		out.covers[side].assign(std::size_t(size[a] * size[b]), whole);
	}
	out.hulls.clear();
	if (boxed) {
		out.hulls = { make_hull(box(0, 0, 0, float(size.x), float(size.y), float(size.z)), hull_planes(box(0, 0, 0, float(size.x), float(size.y), float(size.z)))) };
	} else {
		for (const Piece &piece : out.pieces) {
			if (piece.ramp) {
				continue;
			}
			std::vector<Point> corners;
			for (const Piece::Plane &plane : piece.planes) {
				corners.insert(corners.end(), plane.points.begin(), plane.points.end());
			}
			out.hulls.push_back(make_hull(corners, piece.planes));
		}
	}
	out.key = own_cell(out.hulls, out.size);
	return out;
}

} // namespace

namespace {

// Glass or a frame (Shape::window) made at another size: `size` is that of its box as it is made
// (its turn 0). A frame is of its glass at the size that makes its box this one, along the edge of
// it that is the stretch of its own (the outside of a window stretches as its box does).
Shape remade(const Shape &form, const Cell &size) {
	if (form.stair >= 0) {
		return stairs(Stair(form.stair), form.name, size);
	}
	if (form.drive == Drive::kAxle) {
		return leaf_axle(form.name, size.x);
	}
	if (form.drive == Drive::kArm) {
		return wishbone(form.name, size.x);
	}
	if (form.drive == Drive::kGearbox) {
		return gearbox(form.name, size.x, size.z);
	}
	const Pane kind = Pane(form.window);
	if (form.glass) {
		return glass(window_of(kind, form.name, size));
	}
	const Shape &of = shapes()[std::size_t(form.frame_of)];
	const Point back = turn_point(turn_back(form.frame_turn), Point{ float(size.x), float(size.y), float(size.z) });
	const Cell wanted{ int(std::lround(std::fabs(back.x))), int(std::lround(std::fabs(back.y))), int(std::lround(std::fabs(back.z))) };
	const Window made = window_of(kind, of.name, of.turned[0].size), now = window_of(kind, of.name, wanted);
	const std::vector<Edge> was = window_edges(made), edges = window_edges(now);
	if (form.frame_edge < 0 || form.frame_edge >= int(was.size())) {
		return form;
	}
	const auto scaled = [&](const Point &p) {
		return Point{ p.x * float(wanted.x) / float(made.size.x), p.y * float(wanted.y) / float(made.size.y), p.z * float(wanted.z) / float(made.size.z) };
	};
	const Point a = scaled(was[std::size_t(form.frame_edge)].a), b = scaled(was[std::size_t(form.frame_edge)].b);
	for (const Edge &edge : edges) {
		if (((edge.a - a).length() < 1e-3f && (edge.b - b).length() < 1e-3f) || ((edge.a - b).length() < 1e-3f && (edge.b - a).length() < 1e-3f)) {
			Shape out = frame_shape(now, edge, form.frame_turn, form.name);
			out.frame_of = form.frame_of;
			out.frame_edge = form.frame_edge;
			return out;
		}
	}
	return form;
}

} // namespace

Hull hull_of(const std::vector<Point> &points) { return make_hull(points, hull_planes(points)); }

const Turned &turned_of(int shape, int turn, const Make &make) {
	const Shape &form = shapes()[std::size_t(shape)];
	const Turned &own = form.turned[std::size_t(turn)];
	const Cell &size = make.size;
	if (make.setup != 0) {
		static std::mutex lock;
		static std::unordered_map<std::uint64_t, std::unique_ptr<Turned>> made; // (its elements never move)
		const std::uint64_t key = std::uint64_t(make.setup) | std::uint64_t(shape) << 32 | std::uint64_t(turn) << 48;
		const std::lock_guard<std::mutex> hold(lock);
		std::unique_ptr<Turned> &found = made[key];
		if (!found) {
			found = std::make_unique<Turned>(engineered(form, make.setup, turn).turned[std::size_t(turn)]);
		}
		return *found;
	}
	if (size.x <= 0 || size.y <= 0 || size.z <= 0 || size == own.size) {
		return own;
	}
	if (form.window >= 0 || form.stair >= 0 || form.drive == Drive::kAxle || form.drive == Drive::kArm || form.drive == Drive::kGearbox) {
		static std::mutex lock;
		static std::unordered_map<std::uint64_t, std::unique_ptr<Shape>> made; // (its elements never move)
		const Point back = turn_point(turn_back(turn), Point{ float(size.x), float(size.y), float(size.z) });
		const Cell base{ int(std::lround(std::fabs(back.x))), int(std::lround(std::fabs(back.y))), int(std::lround(std::fabs(back.z))) };
		const std::uint64_t key = std::uint64_t(shape) | std::uint64_t(base.x & 0xFF) << 24 | std::uint64_t(base.y & 0xFF) << 32 | std::uint64_t(base.z & 0xFF) << 40;
		const std::lock_guard<std::mutex> hold(lock);
		std::unique_ptr<Shape> &found = made[key];
		if (!found) {
			found = std::make_unique<Shape>(remade(form, base));
		}
		return found->turned[std::size_t(turn)];
	}
	static std::mutex lock;
	static std::unordered_map<std::uint64_t, std::unique_ptr<Turned>> made; // (its elements never move)
	const std::uint64_t key = std::uint64_t(shape) | std::uint64_t(turn) << 16 | std::uint64_t(size.x & 0xFF) << 24 |
			std::uint64_t(size.y & 0xFF) << 32 | std::uint64_t(size.z & 0xFF) << 40;
	const std::lock_guard<std::mutex> hold(lock);
	std::unique_ptr<Turned> &found = made[key];
	if (!found) {
		found = std::make_unique<Turned>(stretched(own, size, form.boxed || form.solid));
	}
	return *found;
}

namespace {
// A box as it is before it is turned.
Cell unturned(int turn, const Cell &size) {
	const Point back = turn_point(turn_back(turn), Point{ float(size.x), float(size.y), float(size.z) });
	return { int(std::lround(std::fabs(back.x))), int(std::lround(std::fabs(back.y))), int(std::lround(std::fabs(back.z))) };
}

// The sizes a machine can be stretched to (its box as it is made).
bool machine_fits(const Shape &form, const Cell &size) {
	const Cell own = form.turned[0].size;
	switch (form.drive) {
		case Drive::kWheel: // round, its hub in the middle of a cell
			return size.x >= 1 && size.x <= kWidestWheel && size.y == size.z && size.y % 2 == 1 && size.y >= kSmallestWheel && size.y <= kLargestWheel;
		case Drive::kAxle:
			return size.x % 2 == 1 && size.x >= kShortestAxle && size.x <= kLongestAxle && size.y == own.y && size.z == own.z;
		case Drive::kGearbox:
			return size.x == size.y && size.x % 2 == 1 && size.x >= 1 && size.x <= kThickestGearbox && size.z >= kShortestGearbox && size.z <= kLongestGearbox;
		case Drive::kArm:
			return size.x >= kShortestArm && size.x <= kLongestArm && size.y == own.y && size.z == own.z;
		case Drive::kShaft:
			return size.x == own.x && size.y == own.y && size.z >= 1 && size.z <= kMostStretch;
		default:
			return size == own;
	}
}
} // namespace

void drag_side(int shape, int turn, Cell &at, Cell &size, int side, int cells) {
	const Shape &form = shapes()[std::size_t(shape)];
	const int axis = side / 2, step = cells < 0 ? -1 : 1;
	bool all_round = form.drive == Drive::kAxle;
	Cell round; // 1 along the axes that grow together
	round[axis] = 1;
	if (form.drive == Drive::kWheel || form.drive == Drive::kGearbox) {
		const Point along = turn_point(turn, form.drive == Drive::kWheel ? Point{ 1, 0, 0 } : Point{ 0, 0, 1 }); // its axle, or its shaft
		if (std::fabs(along[axis]) < 0.5f) {
			all_round = true;
			for (int k = 0; k < 3; ++k) {
				round[k] = std::fabs(along[k]) < 0.5f ? 1 : 0;
			}
		}
	}
	const Cell first_at = at, first = size;
	for (int n = step; std::abs(n) <= std::min(std::abs(cells), 4 * kMostStretch); n += step) {
		Cell now = first, there = first_at;
		for (int k = 0; k < 3; ++k) {
			if (round[k]) {
				now[k] += all_round ? 2 * n : n;
				there[k] -= all_round ? n : side % 2 == 0 ? n : 0;
			}
		}
		if (now.x > 0 && now.y > 0 && now.z > 0 && can_stretch(shape, turn, now)) {
			at = there;
			size = now;
		}
	}
}

bool can_make(int shape, int turn, const Make &make) {
	return make.setup == 0 ? can_stretch(shape, turn, make.size) : shape >= 0 && shape < int(shapes().size()) && turn >= 0 && turn < kTurns && setup_fits(shapes()[std::size_t(shape)], make.setup);
}

bool can_stretch(int shape, int turn, const Cell &size) {
	if (shape < 0 || shape >= int(shapes().size()) || turn < 0 || turn >= kTurns) {
		return false;
	}
	const Shape &form = shapes()[std::size_t(shape)];
	const Turned &own = form.turned[std::size_t(turn)];
	if (size.x <= 0 && size.y <= 0 && size.z <= 0) {
		return true; // as it is
	}
	if (size == own.size) {
		return true;
	}
	if (!form.stretchy) {
		return false;
	}
	if (form.drive != Drive::kNone) { // as it is made: across, up and along
		return machine_fits(form, unturned(turn, size));
	}
	for (int axis = 0; axis < 3; ++axis) {
		if (size[axis] < 1 || size[axis] > kMostStretch || (form.boxed && axis != own.run_axis && size[axis] != own.size[axis]) ||
				((own.fixed_axes & (1 << axis)) && size[axis] != own.size[axis])) {
			return false;
		}
	}
	return true;
}

bool Turned::covers_at(int side, const Cell &cell) const {
	const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
	return covers[side][std::size_t(cell[a] + size[a] * cell[b])];
}

const std::vector<Shape> &shapes() {
	static const std::vector<Shape> all = make_all();
	return all;
}

const Retired *find_retired(const std::string &name) {
	static const std::vector<Retired> all = [] {
		std::vector<Retired> out;
		const auto add = [&](const Shape &was, const std::string &now, bool reversed) {
			Retired one;
			one.name = was.name;
			one.shape = find_shape(now);
			one.reversed = reversed;
			for (int t = kRotations; t < kTurns; ++t) { // the other hand of it
				if (alike(was, was.turned[0], shapes()[std::size_t(one.shape)].turned[std::size_t(t)], one.paint, true)) {
					one.turn = t;
					out.push_back(one);
					return;
				}
			}
		};
		// Corners longer one way than the other, of the other hand.
		for (const auto &[a, b] : { std::pair{ 2, 1 }, std::pair{ 4, 2 }, std::pair{ 8, 4 } }) {
			const std::string was = "_" + std::to_string(a) + "x" + std::to_string(b), now = "_" + std::to_string(b) + "x" + std::to_string(a);
			add(corner("corner" + was, a, b), "corner" + now, false);
			add(inner_corner("inner_corner" + was, a, b), "inner_corner" + now, false);
		}
		// Heavy duty servos built turned left and right: one now, mirrored. Angles counted the same way
		// for both, so those built turned right still do.
		for (const auto &[kind, size] : { std::pair{ "servo_heavy", 3 }, std::pair{ "servo_heavy_large", 5 } }) {
			Retired left;
			left.name = std::string(kind) + "_turned_left";
			left.shape = find_shape(std::string(kind) + "_turned");
			for (int i = 0; i < kPaints; ++i) {
				left.paint[std::size_t(i)] = i;
			}
			out.push_back(left);
			add(heavy_servo(std::string(kind) + "_turned_right", size, true, 0), std::string(kind) + "_turned", true);
		}
		// Engines of a set shape (until 0.3.16): sections that are made with the same cylinders. Their colours were
		// the crankcase, cylinders, heads and covers, those of the one in line after one for its underside.
		const auto engine = [&](const std::string &name, const std::string &now, const Crank &crank, const Cell &size, const Point &middle) {
			Retired one;
			one.name = name;
			one.shape = find_shape(now);
			one.setup = crank.setup();
			one.size = size;
			one.middle = middle;
			one.paint = name == "engine_small" ? std::array<int, kPaints>{ 0, 0, 1, 2, 3 } : std::array<int, kPaints>{ 0, 1, 2, 3 };
			for (std::size_t i = name == "engine_small" ? 5 : 4; i < one.paint.size(); ++i) {
				one.paint[i] = -1;
			}
			out.push_back(one);
		};
		Crank line, v, flat;
		line.mask = 1u;
		v.mask = 0b100001u; // the sides at 30 degrees to the left and right of an edge on top
		v.roll = 1;
		v.sides = 0b000001u; // their intakes between them
		flat.mask = 0b010010u; // at 90 and 270 degrees
		flat.roll = 1;
		engine("engine_small", "crankshaft_small", line, { 1, 3, 1 }, { 0.5f, 0.5f, 0.5f });
		engine("engine_small_v60", "crankshaft_small", v, { 3, 3, 1 }, { 1.5f, 0.5f, 0.5f });
		engine("engine_small_v90", "crankshaft_small", v, { 3, 2, 1 }, { 1.5f, 0.5f, 0.5f });
		engine("engine_small_flat", "crankshaft_small", flat, { 5, 1, 1 }, { 2.5f, 0.5f, 0.5f });
		for (const auto &[cylinders, count] : { std::pair{ 3, 1 }, std::pair{ 5, 0 }, std::pair{ 7, 2 }, std::pair{ 9, 3 } }) {
			Crank all_round;
			all_round.count = count;
			engine("engine_small_radial_" + std::to_string(cylinders), "radial_small", all_round, { 5, 5, 1 }, { 2.5f, 2.5f, 0.5f });
		}
		return out;
	}();
	const auto found = std::find_if(all.begin(), all.end(), [&](const Retired &one) { return one.name == name; });
	return found == all.end() ? nullptr : &*found;
}

int find_shape(const std::string &name) {
	const std::vector<Shape> &all = shapes();
	for (std::size_t i = 0; i < all.size(); ++i) {
		if (all[i].name == name) {
			return int(i);
		}
	}
	return -1;
}

Point turn_point(int turn, const Point &p) { return image(turns()[std::size_t(turn)], p); }

bool overlap(const Hull &a, const Point &at_a, const Hull &b, const Point &at_b) {
	const Point shift = at_b - at_a;
	const auto apart_along = [&](Point axis) {
		if (axis.length() < 1e-4f) {
			return false;
		}
		axis = axis.normalized();
		float low_a = 1e9f, high_a = -1e9f, low_b = 1e9f, high_b = -1e9f;
		for (const Point &p : a.points) {
			low_a = std::min(low_a, axis.dot(p)), high_a = std::max(high_a, axis.dot(p));
		}
		for (const Point &p : b.points) {
			low_b = std::min(low_b, axis.dot(p + shift)), high_b = std::max(high_b, axis.dot(p + shift));
		}
		return high_a <= low_b + kClose * 10.0f || high_b <= low_a + kClose * 10.0f;
	};
	for (const std::vector<Point> *normals : { &a.normals, &b.normals }) {
		for (const Point &n : *normals) {
			if (apart_along(n)) {
				return false;
			}
		}
	}
	for (const Point &e : a.edges) {
		for (const Point &f : b.edges) {
			if (apart_along(e.cross(f))) {
				return false;
			}
		}
	}
	return true;
}

int quarter_turn(int first, int axis, bool back) {
	const Matrix next = product(quarter(axis, back), turns()[std::size_t(first)]);
	return int(std::find(turns().begin(), turns().end(), next) - turns().begin());
}

int turn_after(int second, int first) {
	const Matrix next = product(turns()[std::size_t(second)], turns()[std::size_t(first)]);
	return int(std::find(turns().begin(), turns().end(), next) - turns().begin());
}

int mirrored_turn(int turn, int axis) { return turn_of(product(across(axis), turns()[std::size_t(turn)])); }

int turn_back(int turn) {
	for (int other = 0; other < kTurns; ++other) {
		if (turn_after(other, turn) == 0) {
			return other;
		}
	}
	return 0;
}

} // namespace unp::building
