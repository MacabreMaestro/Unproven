#include "core/building/parts.h"

#include <algorithm>
#include <cmath>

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

struct Body { // one convex piece as drawn up below
	std::vector<Point> points;
	bool moving = false;
};

// `round`: everything that isn't an end is one side to paint.
Shape make(const std::string &name, const Cell &size, const std::vector<Body> &bodies, int run_axis, bool round = false, Joint joint = Joint::kNone) {
	Shape shape;
	shape.name = name;
	shape.joint = joint;
	Turned base;
	base.size = size;
	base.run_axis = run_axis;
	for (const Body &body : bodies) {
		Piece piece;
		piece.planes = hull_planes(body.points);
		piece.moving = body.moving;
		for (Piece::Plane &plane : piece.planes) {
			plane.side = side_of(plane.normal, plane.offset, size);
		}
		base.pieces.push_back(piece);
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
	std::array<float, kSides> filled{};
	for (const Piece &piece : base.pieces) {
		for (const Piece::Plane &plane : piece.planes) {
			if (plane.side >= 0) {
				filled[plane.side] += area(plane.points);
			}
		}
	}
	std::array<bool, kSides> full{};
	for (int side = 0; side < kSides; ++side) {
		const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
		full[side] = std::fabs(filled[side] - float(size[a] * size[b])) < 0.01f;
		if (!full[side]) {
			continue;
		}
		Face face;
		face.side = side;
		face.whole = true;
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
	}
	for (const Piece &piece : base.pieces) {
		for (const Piece::Plane &plane : piece.planes) {
			if (!plane.inner && !(plane.side >= 0 && full[plane.side])) {
				Face face;
				face.points = plane.points;
				face.normal = plane.normal;
				face.side = plane.side;
				face.moving = piece.moving;
				base.faces.push_back(face);
			}
		}
	}
	int next = round ? 1 : 0;
	for (Face &face : base.faces) {
		const bool end = face.side >= 0 && (run_axis < 0 ? std::fabs(area(face.points)) > 0.0f && face.points.size() > 4 : face.side / 2 == run_axis);
		face.paint = round && !end ? 0 : std::min(next++, kPaints - 1);
	}
	shape.paints = std::max(1, std::min(next, kPaints));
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
		for (int side = 0; side < kSides; ++side) {
			const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
			const bool whole = std::any_of(out.faces.begin(), out.faces.end(), [&](const Face &face) { return face.side == side && face.whole; });
			out.covers[side].assign(std::size_t(out.size[a] * out.size[b]), whole);
		}
	}

	for (int t = 0; t < kTurns; ++t) {
		for (int axis = 0; axis < 3; ++axis) {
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
				const Turned &to = shape.turned[k];
				Shape::Mirror mirror;
				bool fits = to.size == from.size;
				for (std::size_t i = 0; fits && i < wanted.size(); ++i) {
					fits = false;
					for (const Face &face : to.faces) {
						if (same_outline(face.points, wanted[i]) && face.moving == from.faces[i].moving) {
							fits = true;
							mirror.paint[from.faces[i].paint] = face.paint;
							break;
						}
					}
				}
				if (fits) {
					mirror.turn = k;
					shape.mirrors[t][axis] = mirror;
				}
			}
		}
	}
	return shape;
}

std::vector<Point> box(float x0, float y0, float z0, float x1, float y1, float z1) {
	std::vector<Point> out;
	for (int i = 0; i < 8; ++i) {
		out.push_back({ i & 1 ? x1 : x0, i & 2 ? y1 : y0, i & 4 ? z1 : z0 });
	}
	return out;
}

constexpr float kEighth = 0.41421356f; // half a side of an octagon whose sides are 1 from its middle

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
	return { in, up };
}

Shape block(const std::string &name, int x, int y, int z) {
	return make(name, { x, y, z }, { { box(0, 0, 0, float(x), float(y), float(z)) } }, 0);
}

// Rises toward +z over its length.
Shape wedge(const std::string &name, int wide, int length) {
	const float w = float(wide), l = float(length);
	return make(name, { wide, 1, length }, { { { { 0, 0, 0 }, { w, 0, 0 }, { 0, 0, l }, { w, 0, l }, { 0, 1, l }, { w, 1, l } } } }, 0);
}

std::vector<Shape> make_all() {
	std::vector<Shape> out;
	out.push_back(block("block", 1, 1, 1));
	out.push_back(block("block_1x2", 1, 1, 2));
	out.push_back(block("block_1x4", 1, 1, 4));
	out.push_back(block("plate_2x2", 2, 1, 2));
	out.push_back(block("plate_4x4", 4, 1, 4));
	out.push_back(block("block_2x2x2", 2, 2, 2));
	out.push_back(block("block_4x4x4", 4, 4, 4));
	out.push_back(wedge("wedge", 1, 1));
	out.push_back(wedge("wedge_1x2", 1, 2));
	out.push_back(wedge("wedge_1x4", 1, 4));
	out.push_back(wedge("wedge_2x1", 2, 1));
	out.push_back(wedge("wedge_4x1", 4, 1));
	// Where two wedges meet: around the outside of a corner, and inside one.
	out.push_back(make("corner", { 1, 1, 1 }, { { { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 0, 1 }, { 1, 0, 1 }, { 1, 1, 1 } } } }, -1));
	out.push_back(make("inner_corner", { 1, 1, 1 },
			{ { { { 0, 0, 0 }, { 1, 0, 0 }, { 1, 1, 0 }, { 1, 0, 1 }, { 1, 1, 1 } } }, { { { 0, 0, 0 }, { 0, 0, 1 }, { 1, 0, 1 }, { 0, 1, 1 }, { 1, 1, 1 } } } }, -1));
	out.push_back(make("pyramid", { 1, 1, 1 }, { { { { 0, 0, 0 }, { 1, 0, 0 }, { 0, 0, 1 }, { 1, 0, 1 }, { 0.5f, 1, 0.5f } } } }, -1));
	// What a pyramid standing on its tip leaves of a block.
	out.push_back(make("inverted_pyramid", { 1, 1, 1 },
			{ { { { 0, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 0, 1, 1 }, { 0.5f, 0, 0.5f } } }, { { { 1, 0, 0 }, { 1, 1, 0 }, { 1, 0, 1 }, { 1, 1, 1 }, { 0.5f, 0, 0.5f } } },
					{ { { 0, 0, 0 }, { 0, 1, 0 }, { 1, 0, 0 }, { 1, 1, 0 }, { 0.5f, 0, 0.5f } } }, { { { 0, 0, 1 }, { 0, 1, 1 }, { 1, 0, 1 }, { 1, 1, 1 }, { 0.5f, 0, 0.5f } } } }, -1));
	out.push_back(make("pipe_small", { 1, 1, 1 }, { { pipe(0.25f, 1.0f) } }, 2, true));
	out.push_back(make("pipe_small_1x4", { 1, 1, 4 }, { { pipe(0.25f, 4.0f) } }, 2, true));
	out.push_back(make("pipe_small_bend", { 1, 1, 1 }, elbow(0.25f), -1, true));
	out.push_back(make("pipe_large", { 1, 1, 1 }, { { pipe(0.5f, 1.0f) } }, 2, true));
	out.push_back(make("pipe_large_1x4", { 1, 1, 4 }, { { pipe(0.5f, 4.0f) } }, 2, true));
	out.push_back(make("pipe_large_bend", { 1, 1, 1 }, elbow(0.5f), -1, true));
	for (const Joint joint : { Joint::kPivot, Joint::kRotor }) {
		Body foot{ box(0, 0, 0, 1, 0.5f, 1) }, head;
		for (int i = 0; i < 8; ++i) {
			float u, v;
			octagon(i, joint == Joint::kPivot ? 0.5f : 0.25f, u, v);
			head.points.push_back({ 0.5f + u, 0.5f, 0.5f + v });
			head.points.push_back({ 0.5f + u, 1.0f, 0.5f + v });
		}
		head.moving = true;
		out.push_back(make(joint == Joint::kPivot ? "pivot" : "rotor", { 1, 1, 1 }, { foot, head }, -1, true, joint));
	}
	return out;
}

} // namespace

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

int quarter_turn(int first, int axis, bool back) {
	const Matrix next = product(quarter(axis, back), turns()[std::size_t(first)]);
	return int(std::find(turns().begin(), turns().end(), next) - turns().begin());
}

} // namespace unp::building
