#include "core/building/parts.h"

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
		return out;
	}();
	return all;
}

Point image(const Matrix &m, const Point &p) {
	Point out;
	for (int i = 0; i < 3; ++i) {
		for (int k = 0; k < 3; ++k) {
			out[k] += float(m.axes[i][k]) * p[i];
		}
	}
	return out;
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
				out.push_back(plane);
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

bool same_outline(const std::vector<Point> &a, const std::vector<Point> &b) {
	return a.size() == b.size() && std::all_of(a.begin(), a.end(), [&](const Point &p) {
		return std::any_of(b.begin(), b.end(), [&](const Point &q) { return (p - q).length() < kClose; });
	});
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

struct Body { // one convex piece as drawn up below
	std::vector<Point> points;
	bool moving = false;
	int group = -1;          // pieces of one group have one colour; -1: every face one of its own
	bool ends_apart = false; // but its faces on the sides of the box have one each (the ends of a pipe)
	int inside_group = -1;   // its faces inside the box (on none of its sides) have this group's colour
	bool glass = false;      // a pane: its faces are glass (Face::glass)
	Point sheet;             // a pane's outward normal: its inside face collides where it is (Plane::kept)
};

struct Options {
	Joint joint = Joint::kNone;
	Point point, axis;       // what the moving half turns around
	float low = 0, high = 0; // a hinge's limits, radians
	bool boxed = false;
	bool box_collision = false;
	bool pipe = false;  // hollow and round: closes no space (Shape::closes); stretched only along a straight run
	bool frame = false; // a window's frame (Shape::frame)
	int fixed_axes = 0; // bits of the axes it can't be stretched along (Turned::fixed_axes)
	// A group added since files of format 3: their colour for it is that of `copied_group`.
	int added_group = -1, copied_group = -1;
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
	shape.boxed = options.boxed;
	shape.box_collision = options.box_collision;
	shape.closes = !options.pipe && !options.frame;
	shape.frame = options.frame;
	Turned base;
	base.size = size;
	base.run_axis = run_axis;
	base.fixed_axes = options.fixed_axes;
	base.joint_point = options.point;
	base.joint_axis = options.axis;
	for (const Body &body : bodies) {
		Piece piece;
		piece.planes = hull_planes(body.points);
		piece.moving = body.moving;
		for (Piece::Plane &plane : piece.planes) {
			plane.side = side_of(plane.normal, plane.offset, size);
			plane.kept = body.glass && plane.normal.dot(body.sheet) < -0.999f; // its inside face
		}
		base.pieces.push_back(piece);
		shape.glass = shape.glass || body.glass;
	}
	for (std::size_t i = 0; i < base.pieces.size(); ++i) {
		for (Piece::Plane &plane : base.pieces[i].planes) {
			for (std::size_t k = 0; k < base.pieces.size(); ++k) {
				for (const Piece::Plane &other : base.pieces[k].planes) {
					plane.inner |= k != i && base.pieces[k].moving == base.pieces[i].moving && plane.normal.dot(other.normal) < -0.9999f &&
							same_outline(plane.points, other.points);
				}
			}
		}
	}
	// What is seen of it. Triangles that together fill a whole side become that side.
	// Not where glass and what isn't (a frame) share a side: each keeps faces of its own.
	std::array<float, kSides> filled{};
	std::array<int, kSides> glass_on{}; // bits: 1 glass, 2 not
	std::array<int, kSides> group_on;
	group_on.fill(-2);
	for (std::size_t i = 0; i < base.pieces.size(); ++i) {
		for (const Piece::Plane &plane : base.pieces[i].planes) {
			if (plane.side >= 0) {
				filled[plane.side] += area(plane.points);
				glass_on[plane.side] |= bodies[i].glass ? 1 : 2;
				group_on[plane.side] = group_on[plane.side] == -2 || group_on[plane.side] == bodies[i].group ? bodies[i].group : -1;
			}
		}
	}
	std::array<bool, kSides> full{};
	// Which colour each face has: a whole side one of its own, else as its piece says.
	std::vector<std::pair<int, int>> keys;
	for (int side = 0; side < kSides; ++side) {
		const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
		full[side] = std::fabs(filled[side] - float(size[a] * size[b])) < 0.01f && glass_on[side] != 3;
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
				face.moving |= plane.side == side && piece.moving;
			}
		}
		base.faces.push_back(face);
		// A window's whole side is in the colour of its pane (or frame), not one of its own.
		keys.push_back(shape.glass && group_on[side] >= 0 ? std::pair<int, int>{ 1, group_on[side] } : std::pair<int, int>{ 0, side });
	}
	for (std::size_t i = 0; i < base.pieces.size(); ++i) {
		const Piece &piece = base.pieces[i];
		for (const Piece::Plane &plane : piece.planes) {
			if (!plane.inner && !(plane.side >= 0 && full[plane.side])) {
				Face face;
				face.points = plane.points;
				face.normal = plane.normal;
				face.side = plane.side;
				face.moving = piece.moving;
				face.glass = bodies[i].glass;
				// The editor's grid: not on what is round or sunk inside a boxed part, nor on what turns.
				face.grid = !options.boxed || (plane.side >= 0 && !piece.moving);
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
	for (std::size_t i = 0; i < base.faces.size(); ++i) {
		base.faces[i].paint = std::min(int(std::lower_bound(known.begin(), known.end(), keys[i]) - known.begin()), kPaints - 1);
	}
	shape.paints = std::max(1, std::min(int(known.size()), kPaints));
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
			shape.volume += plane.offset * area(plane.points) / 3.0f;
		}
	}

	for (int t = 0; t < kTurns; ++t) {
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
		for (Face &face : out.faces) {
			for (Point &p : face.points) {
				p = move(p);
			}
			face.normal = image(m, face.normal);
			face.side = side_of(face.normal, face.normal.dot(face.points[0]), out.size);
		}
		for (Piece &piece : out.pieces) {
			for (Piece::Plane &plane : piece.planes) {
				for (Point &p : plane.points) {
					p = move(p);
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
		for (int axis = 0; axis < 3; ++axis) {
			if (base.fixed_axes & (1 << axis)) {
				Cell across;
				across[axis] = 1;
				const Cell to = apply(m, across);
				out.fixed_axes |= 1 << (to.x ? 0 : to.y ? 1 : 2);
			}
		}
		for (int side = 0; side < kSides; ++side) {
			const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
			const bool whole = std::any_of(out.faces.begin(), out.faces.end(), [&](const Face &face) { return face.side == side && face.whole; });
			out.covers[side].assign(std::size_t(out.size[a] * out.size[b]), whole);
		}
		if (shape.boxed || shape.solid) {
			out.hulls = { make_hull(box(0, 0, 0, float(out.size.x), float(out.size.y), float(out.size.z)), hull_planes(box(0, 0, 0, float(out.size.x), float(out.size.y), float(out.size.z)))) };
		} else {
			for (const Piece &piece : out.pieces) {
				std::vector<Point> corners;
				for (const Piece::Plane &plane : piece.planes) {
					corners.insert(corners.end(), plane.points.begin(), plane.points.end());
				}
				out.hulls.push_back(make_hull(corners, piece.planes));
			}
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

std::vector<Point> pipe(float half, float length) { // along z
	std::vector<Point> out;
	for (int i = 0; i < 8; ++i) {
		float u, v;
		octagon(i, half, u, v);
		out.push_back({ 0.5f + u, 0.5f + v, 0.0f });
		out.push_back({ 0.5f + u, 0.5f + v, length });
	}
	return out;
}

// Comes in at -z and leaves at +y, cut at the bend.
std::vector<Body> elbow(float half) {
	Body in, up;
	for (int i = 0; i < 8; ++i) {
		float u, v;
		octagon(i, half, u, v);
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
// and a round knot in the middle (the octagon of the pipes every way) so that bends and ends close.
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
		for (int i = 0; i < 8; ++i) {
			float u, v;
			octagon(i, half, u, v);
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
	Body knot; // a rhombicuboctahedron: each of its middles is the pipes' octagon
	const float a = half, b = half * kEighth;
	for (int axis = 0; axis < 3; ++axis) {
		for (int i = 0; i < 8; ++i) {
			Point p{ 0.5f, 0.5f, 0.5f };
			p[axis] += i & 1 ? a : -a;
			p[(axis + 1) % 3] += i & 2 ? b : -b;
			p[(axis + 2) % 3] += i & 4 ? b : -b;
			knot.points.push_back(p);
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

// Thin walls, half a cell thick, their whole side on -z (z from 0 to 0.5), the same along y: walls,
// floors, partitions and the pieces that join them. Each stretches only where its slopes stay 45
// degrees (Turned::fixed_axes).
//   panel      a flat one; stretched along its face (x, y)
//   triangle   a right triangle (its right angle at x = y = 0); stretched along its face
//   mitre      cut at 45 degrees at x = 0 (x >= z): two in one cell are the square corner of two walls
//   slope      the 45 degree wall across a corner (1 <= x + z <= 1.5): its ends meet a panel on -z
//              at x = 1 and one on -x at z = 1, its outside is that of a wedge's slope
//   tip        the small triangle (x + z <= 0.5) between two slopes in a wall at 45 degrees
enum class Thin { kPanel, kTriangle, kMitre, kSlope, kTip };

Shape panel(const std::string &name, Thin kind) {
	Options options;
	options.fixed_axes = 1 << 2;
	std::vector<std::pair<float, float>> outline; // (x, z), the same at y = 0 and y = 1
	switch (kind) {
		case Thin::kPanel:
			return make(name, { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 0.5f) } }, 0, options);
		case Thin::kTriangle:
			return make(name, { 1, 1, 1 }, { { { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 0.5f }, { 1, 0, 0.5f }, { 0, 1, 0.5f } } } }, -1, options);
		case Thin::kMitre:
			outline = { { 0, 0 }, { 1, 0 }, { 1, 0.5f }, { 0.5f, 0.5f } };
			break;
		case Thin::kSlope:
			outline = { { 1, 0 }, { 1, 0.5f }, { 0.5f, 1 }, { 0, 1 } };
			break;
		case Thin::kTip:
			outline = { { 0, 0 }, { 0.5f, 0 }, { 0, 0.5f } };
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

// Rises toward +z over its length.
// Windows: panes of glass a quarter of a cell thick, their outside flush with a side of the cell or
// with the slope of the block they take the place of. Glass is a wall like any other to the physics
// and to closed spaces; it is only drawn apart (Face::glass). Frames (frame()) are as deep as a pane.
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
				if (inside && std::none_of(out.begin(), out.end(), [&](const Point &q) { return (q - p).length() < 1e-4f; })) {
					out.push_back(p);
				}
			}
		}
	}
	return out;
}

// Panes just inside the slopes of a solid (its corners `points`, in a box of `size`): one under each
// of its faces that is on no side of the box, parted from the next where two slopes meet.
std::vector<Body> panes_under(const std::vector<Point> &points, const Cell &size) {
	std::vector<Piece::Plane> slopes;
	for (const Piece::Plane &plane : hull_planes(points)) {
		if (side_of(plane.normal, plane.offset, size) < 0) {
			slopes.push_back(plane);
		}
	}
	std::vector<Body> out;
	for (const Piece::Plane &slope : slopes) {
		std::vector<std::pair<Point, float>> cuts = { { slope.normal * -1.0f, kPane - slope.offset } };
		for (const Piece::Plane &other : slopes) {
			if (&other != &slope) { // nearer this slope than that one
				cuts.push_back({ other.normal - slope.normal, other.offset - slope.offset });
			}
		}
		Body pane;
		pane.points = clipped(points, cuts);
		pane.group = 0;
		pane.glass = true;
		pane.sheet = slope.normal; // outward
		out.push_back(pane);
	}
	return out;
}

// A window as made: its panes, its box, and how it is stretched.
struct Window {
	std::string name;
	Cell size;
	std::vector<Body> panes;
	int run_axis = -1;
	int fixed_axes = 0;
};

// A pane on the -z side of its cell: square, or a right triangle (its right angle at x = y = 0).
// Stretched along its face.
Window flat_window(const std::string &name, bool triangle) {
	Body pane;
	pane.points = triangle ? std::vector<Point>{ { 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, kPane }, { 1, 0, kPane }, { 0, 1, kPane } } : box(0, 0, 0, 1, 1, kPane);
	pane.group = 0;
	pane.glass = true;
	pane.sheet = { 0, 0, -1 }; // outward
	return { name, { 1, 1, 1 }, { pane }, triangle ? -1 : 0, 1 << 2 };
}

Shape glass(const Window &window) {
	Options options;
	options.fixed_axes = window.fixed_axes;
	return make(window.name, window.size, window.panes, window.run_axis, options);
}

// The frames of a window: one along each edge of the outside of its panes, a pane's thickness wide
// in the pane's plane and as deep as the pane, cut from the pane itself so that it lies in it
// exactly (Shape::frame). An edge two panes share (a corner's ridge) has one frame over both. Each
// is made turned from its pane (Shape::frame_turn), each edge's frame another way and none as the
// pane: a part is known by where it begins and its turn, so frames on the edges of a pane, which
// may all begin where it does, have turns of their own (Build::frame_for()). One along an edge the
// window is stretched along is stretched with it.
std::vector<Shape> frames_of(const Window &window) {
	struct Edge {
		Point a, b;
		std::vector<std::pair<std::size_t, Point>> on; // pane, the way into it from the edge
	};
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
			for (std::size_t k = 0; k < round.size(); ++k) {
				const Point a = round[k], b = round[(k + 1) % round.size()];
				Point in = n.cross((b - a).normalized());
				if (in.dot(middle - a) < 0) {
					in = in * -1.0f;
				}
				const auto same = std::find_if(edges.begin(), edges.end(), [&](const Edge &e) {
					return ((e.a - a).length() < 1e-4f && (e.b - b).length() < 1e-4f) || ((e.a - b).length() < 1e-4f && (e.b - a).length() < 1e-4f);
				});
				if (same != edges.end()) {
					same->on.push_back({ i, in });
				} else {
					edges.push_back({ a, b, { { i, in } } });
				}
			}
		}
	}
	std::vector<Shape> out;
	static constexpr int kMade[] = { 2, 1, 3, 4, 5, 6, 7, 8 }; // the turns they are made in, none 0
	for (std::size_t k = 0; k < edges.size() && k < std::size(kMade); ++k) {
		const Edge &edge = edges[k];
		const int made = kMade[k];
		// Turned, then moved back into a box from 0.
		const Point box = turn_point(made, Point{ float(window.size.x), float(window.size.y), float(window.size.z) });
		const Point shift{ std::max(0.0f, -box.x), std::max(0.0f, -box.y), std::max(0.0f, -box.z) };
		const Cell size{ int(std::lround(std::fabs(box.x))), int(std::lround(std::fabs(box.y))), int(std::lround(std::fabs(box.z))) };
		std::vector<Body> bars;
		for (const auto &[pane, in] : edge.on) {
			Body bar;
			bar.points = clipped(window.panes[pane].points, { { in, kPane + in.dot(edge.a) } });
			for (Point &p : bar.points) {
				p = turn_point(made, p) + shift;
			}
			bar.group = 0;
			bars.push_back(bar);
		}
		const Point along = turn_point(made, (edge.b - edge.a).normalized());
		int axis = -1, fixed = 0;
		for (int i = 0; i < 3; ++i) {
			const Point own = turn_point(made, Point{ i == 0 ? 1.0f : 0.0f, i == 1 ? 1.0f : 0.0f, i == 2 ? 1.0f : 0.0f });
			for (int j = 0; j < 3; ++j) {
				fixed |= std::fabs(own[j]) > 0.5f && (window.fixed_axes & (1 << i)) ? 1 << j : 0;
			}
		}
		for (int i = 0; i < 3; ++i) {
			axis = std::fabs(along[i]) > 0.999f && !(fixed & (1 << i)) ? i : axis;
		}
		Options options;
		options.frame = true;
		options.fixed_axes = axis < 0 ? 7 : 7 & ~(1 << axis);
		// The first, of a square pane's edge, is the frame of the inventory (part_catalog.gd).
		const std::string name = window.name == "glass" && k == 0 ? "frame" : "frame_" + window.name + "_" + std::to_string(k + 1);
		out.push_back(make(name, size, bars, axis, options));
		out.back().frame_turn = made;
	}
	return out;
}

// A pane in the place of the slopes of a block (`solid`, its corners): a wedge's, a corner's, a
// pyramid's. Not stretched, but for a wedge's along its width: its slopes would change.
Window slope_window(const std::string &name, const Cell &size, const std::vector<Point> &solid, int run_axis, int fixed_axes) {
	return { name, size, panes_under(solid, size), run_axis, fixed_axes };
}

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
	for (Body piece : rim(3, 1.05f, 0.5f, 1.0f, 0)) { // around the hollow the head turns in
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
	const std::vector<std::pair<float, float>> plate = half ? std::vector<std::pair<float, float>>{ { 0.2f, 0.2f }, { 0.7f, 0.2f }, { 0.7f, 0.5f }, { 0.6f, 0.7f }, { 0.2f, 0.8f } }
														  : std::vector<std::pair<float, float>>{ { 0.3f, 0.2f }, { 0.7f, 0.2f }, { 0.7f, 0.5f }, { 0.6f, 0.7f }, { 0.4f, 0.7f }, { 0.3f, 0.5f } };
	Body base{ along_x(0, 1, { { half ? 0.2f : 0.0f, 0 }, { 1, 0 }, { 0.8f, 0.2f }, { 0.2f, 0.2f } }) };
	Body left{ along_x(0, 0.1f, plate) }, right{ along_x(0.9f, 1, plate) };
	Body pin{ octagon_along_x(0.1f, 0.9f, 0.5f, 0.5f, 0.15f) }, knuckle{ box(0.1f, 0.5f, 0.4f, 0.9f, 0.8f, 0.6f) };
	Body head{ along_x(0, 1, { { 0.2f, 0.8f }, { 0.8f, 0.8f }, { 1, 1 }, { 0, 1 } }) };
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
		Body cover{ along_x(0, 1, { { 0, 0 }, { 0.2f, 0 }, { 0.2f, 0.8f }, { 0, 1 } }) }; // under the edge of the top leaf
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
	options.boxed = options.box_collision = true;
	return make("hinge_3x3", { 3, 1, 3 }, bodies, -1, options);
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
Shape light() {
	Body base{ box(0, 0, 0, 1, 0.7f, 1) };
	base.group = 0;
	base.inside_group = 1;
	std::vector<Body> bodies{ base };
	for (Body piece : rim(1, 0.36f, 0.7f, 1, 0)) {
		piece.inside_group = 1;
		bodies.push_back(piece);
	}
	Options options;
	options.boxed = options.box_collision = true;
	return make("light", { 1, 1, 1 }, bodies, -1, options);
}

// The mirror images of one part, found among the turns of `to` (itself, or its other hand).
void find_mirrors(Shape &shape, int self, const Shape &to, int to_index) {
	for (int t = 0; t < kTurns; ++t) {
		for (int axis = 0; axis < 3; ++axis) {
			if (shape.mirrors[t][axis].turn >= 0) {
				continue;
			}
			const Turned &from = shape.turned[t];
			std::vector<std::vector<Point>> wanted;
			for (const Face &face : from.faces) {
				std::vector<Point> points = face.points;
				for (Point &p : points) {
					p[axis] = float(from.size[axis]) - p[axis];
				}
				wanted.push_back(points);
			}
			for (int k = 0; k < kTurns && shape.mirrors[t][axis].turn < 0; ++k) {
				const Turned &other = to.turned[k];
				Shape::Mirror mirror;
				bool fits = other.size == from.size && other.faces.size() == from.faces.size();
				for (std::size_t i = 0; fits && i < wanted.size(); ++i) {
					fits = false;
					for (const Face &face : other.faces) {
						if (same_outline(face.points, wanted[i]) && face.moving == from.faces[i].moving) {
							fits = true;
							mirror.paint[from.faces[i].paint] = face.paint;
							break;
						}
					}
				}
				if (fits) {
					mirror.shape = to_index == self ? -1 : to_index;
					mirror.turn = k;
					shape.mirrors[t][axis] = mirror;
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
	// The long ones are of two hands, mirror images of each other: 2x1 is the other hand of 1x2.
	const std::vector<std::pair<int, int>> corners = { { 1, 1 }, { 2, 2 }, { 4, 4 }, { 8, 8 }, { 1, 2 }, { 2, 4 }, { 4, 8 }, { 2, 1 }, { 4, 2 }, { 8, 4 } };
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
	out.push_back(make("knob", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, knob));
	// New parts go last, so that the numbers of the others stay as they were. A new part:
	//   1. its shape: make(name, size, bodies, run_axis, options), as its own pieces (convex, of
	//      points in cells from 0 to size). Options say what it is to the rest: `boxed` takes up its
	//      whole cell to other parts (and `box_collision` to the physics), `pipe` closes no space,
	//      `fixed_axes` limits stretching (a thin wall's thickness, a 45 degree slope), `joint` and
	//      its point, axis and limits make a servo or hinge, whose moving pieces turn. A piece that
	//      is glass (Body::glass, Body::sheet: windows) is drawn apart and see-through. Faces, the
	//      outline of its sides, turns, mirror images, stretching, physics hulls (F3), closed
	//      spaces and bodies all come from the pieces and these options, with nothing more to do.
	//   2. PartCatalog.PARTS (name, tab, description), FAMILIES if it is one size or kind of
	//      another part (one icon, Left / Right), HANDS if it is another's mirror image;
	//      VehicleEditor.POINTING if it should stand on the face it is put on. The UI self test
	//      fails for a shape that has none of these.
	//   3. a doctest of what is new about it (tests/test_volumes.cpp for how it closes a space,
	//      tests/test_glass.cpp for glass). tests/test_building.cpp already checks every part is
	//      closed, as big as it says and a mirror image of itself or another in all 24 turns.
	out.push_back(hinge(false, true));
	out.push_back(hinge(true, true));
	out.push_back(processor("processor", 1, 1));
	out.push_back(make("switch", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, knob)); // its rocker: PartVisuals
	out.push_back(processor("processor_1x2", 1, 2));
	out.push_back(processor("processor_2x2", 2, 2));
	out.push_back(light());
	out.push_back(make("slider", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, knob)); // its tracks and knobs: PartVisuals
	out.push_back(make("button", { 1, 1, 1 }, { { box(0, 0, 0, 1, 1, 1) } }, 0, knob)); // its cap: PartVisuals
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
	std::vector<Window> windows = { flat_window("glass", false), flat_window("glass_triangle", true) };
	for (const int length : { 1, 2, 4, 8 }) { // where wedges would be (wedge())
		const float l = float(length);
		windows.push_back(slope_window(length == 1 ? "glass_slope" : "glass_slope_1x" + std::to_string(length), { 1, 1, length },
				{ { 0, 0, 0 }, { 1, 0, 0 }, { 0, 0, l }, { 1, 0, l }, { 0, 1, l }, { 1, 1, l } }, 0, (1 << 1) | (1 << 2)));
	}
	windows.push_back(slope_window("glass_corner", { 1, 1, 1 }, { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 0, 1 }, { 1, 0, 1 }, { 1, 1, 1 } }, -1, 7));
	windows.push_back(slope_window("glass_pyramid", { 1, 1, 1 }, { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 0, 1 }, { 0, 1, 0 } }, -1, 7));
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
	// What follows from what a part is, the same for every part, new ones too:
	//   stretchy   what isn't boxed and has no joint (blocks, wedges, panels), and a straight pipe
	//              along its length; not joints, controls, lights, bends or junctions
	//   seals_box  boxed and no joint and no pipe: controls and lights, which close their cell
	//   closes     all but pipes (Options::pipe) and frames (the glass they are on closes)
	for (Shape &shape : out) {
		const bool pipe = !shape.closes && !shape.frame, straight = shape.turned[0].run_axis >= 0;
		shape.stretchy = shape.joint == Joint::kNone && (!shape.boxed || (pipe && straight));
		shape.seals_box = shape.boxed && shape.joint == Joint::kNone && !pipe;
	}
	for (std::size_t i = 0; i < out.size(); ++i) {
		find_mirrors(out[i], int(i), out[i], int(i));
	}
	for (std::size_t i = 0; i < out.size(); ++i) { // what isn't its own mirror image is another part
		for (std::size_t k = 0; k < out.size(); ++k) {
			if (k != i && std::fabs(out[k].volume - out[i].volume) < 1e-4f && out[k].paints == out[i].paints) { // (as cut, alike to a float)
				find_mirrors(out[i], int(i), out[k], int(k));
			}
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
			std::vector<Point> corners;
			for (const Piece::Plane &plane : piece.planes) {
				corners.insert(corners.end(), plane.points.begin(), plane.points.end());
			}
			out.hulls.push_back(make_hull(corners, piece.planes));
		}
	}
	return out;
}

} // namespace

const Turned &turned_of(int shape, int turn, const Cell &size) {
	const Shape &form = shapes()[std::size_t(shape)];
	const Turned &own = form.turned[std::size_t(turn)];
	if (size.x <= 0 || size.y <= 0 || size.z <= 0 || size == own.size) {
		return own;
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

int turn_back(int turn) {
	for (int other = 0; other < kTurns; ++other) {
		if (turn_after(other, turn) == 0) {
			return other;
		}
	}
	return 0;
}

} // namespace unp::building
