#include "core/shape/body_shape.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <map>
#include <memory>
#include <unordered_map>

namespace unp::shape {

namespace {

Vec3 operator+(const Vec3 &a, const Vec3 &b) { return { a.x + b.x, a.y + b.y, a.z + b.z }; }
Vec3 operator-(const Vec3 &a, const Vec3 &b) { return { a.x - b.x, a.y - b.y, a.z - b.z }; }
Vec3 operator*(const Vec3 &a, double s) { return { a.x * s, a.y * s, a.z * s }; }
double dot(const Vec3 &a, const Vec3 &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
Vec3 cross(const Vec3 &a, const Vec3 &b) { return { a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
double length(const Vec3 &a) { return std::sqrt(dot(a, a)); }
Vec3 normalized(const Vec3 &a) {
	const double l = length(a);
	return l > 1e-20 ? a * (1.0 / l) : Vec3{ 0.0, 1.0, 0.0 };
}

constexpr double kFar = 1e9;

// Two spheres joined by the cone that touches both (exact; after Inigo Quilez).
double round_cone(const Vec3 &p, const Vec3 &a, const Vec3 &b, double r1, double r2) {
	const Vec3 ba = b - a;
	const double l2 = dot(ba, ba);
	const double rr = r1 - r2;
	const double a2 = l2 - rr * rr;
	if (l2 < 1e-14 || a2 <= 1e-14) {   // one sphere holds the other
		return std::min(length(p - a) - r1, length(p - b) - r2);
	}
	const double il2 = 1.0 / l2;
	const Vec3 pa = p - a;
	const double y = dot(pa, ba);
	const double z = y - l2;
	const Vec3 w = pa * l2 - ba * y;
	const double x2 = dot(w, w);
	const double y2 = y * y * l2;
	const double z2 = z * z * l2;
	const double k = (rr > 0.0 ? 1.0 : rr < 0.0 ? -1.0 : 0.0) * rr * rr * x2;
	if ((z > 0.0 ? 1.0 : z < 0.0 ? -1.0 : 0.0) * a2 * z2 > k) {
		return std::sqrt(x2 + z2) * il2 - r2;
	}
	if ((y > 0.0 ? 1.0 : y < 0.0 ? -1.0 : 0.0) * a2 * y2 < k) {
		return std::sqrt(x2 + y2) * il2 - r1;
	}
	return (std::sqrt(x2 * a2 * il2) + y * rr) * il2 - r1;
}

// An ellipsoid's distance, near enough (its sign is exact).
double ellipsoid(const Vec3 &p, const Vec3 &centre, const std::array<Vec3, 3> &axes) {
	const Vec3 d = p - centre;
	double q[3], r[3];
	for (int i = 0; i < 3; ++i) {
		r[i] = std::max(length(axes[i]), 1e-6);
		q[i] = dot(d, axes[i]) / r[i];
	}
	const double k0 = std::sqrt((q[0] / r[0]) * (q[0] / r[0]) + (q[1] / r[1]) * (q[1] / r[1]) + (q[2] / r[2]) * (q[2] / r[2]));
	const double k1 = std::sqrt((q[0] / (r[0] * r[0])) * (q[0] / (r[0] * r[0])) + (q[1] / (r[1] * r[1])) * (q[1] / (r[1] * r[1])) +
			(q[2] / (r[2] * r[2])) * (q[2] / (r[2] * r[2])));
	if (k1 < 1e-12) {
		return -std::min({ r[0], r[1], r[2] });
	}
	return k0 * (k0 - 1.0) / k1;
}

double shape_distance(const Shape &s, const Vec3 &p) {
	return s.kind == Shape::Kind::RoundCone ? round_cone(p, s.a, s.b, s.ra, s.rb) : ellipsoid(p, s.a, s.axes);
}

// The smallest of two, blended over k (quadratic smooth minimum).
double smooth_min(double a, double b, double k) {
	if (k <= 0.0) {
		return std::min(a, b);
	}
	const double h = std::max(k - std::fabs(a - b), 0.0) / k;
	return std::min(a, b) - h * h * k * 0.25;
}

double combine(double d, const Shape &s, double own) {
	if (s.op == ShapeOp::Join) {
		return smooth_min(d, own, s.blend);
	}
	return -smooth_min(-d, own, s.blend);   // Cut: the largest of d and -own
}

struct Box {
	Vec3 low, high;
};

Box bounds(const Shape &s) {
	Box box;
	if (s.kind == Shape::Kind::RoundCone) {
		box.low = { std::min(s.a.x - s.ra, s.b.x - s.rb), std::min(s.a.y - s.ra, s.b.y - s.rb), std::min(s.a.z - s.ra, s.b.z - s.rb) };
		box.high = { std::max(s.a.x + s.ra, s.b.x + s.rb), std::max(s.a.y + s.ra, s.b.y + s.rb), std::max(s.a.z + s.ra, s.b.z + s.rb) };
	} else {
		Vec3 reach;
		for (const Vec3 &axis : s.axes) {
			reach = reach + Vec3{ std::fabs(axis.x), std::fabs(axis.y), std::fabs(axis.z) };
		}
		box.low = s.a - reach;
		box.high = s.a + reach;
	}
	const Vec3 more{ s.blend, s.blend, s.blend };
	box.low = box.low - more;
	box.high = box.high + more;
	return box;
}

bool overlaps(const Box &a, const Box &b) {
	return a.low.x <= b.high.x && b.low.x <= a.high.x && a.low.y <= b.high.y && b.low.y <= a.high.y && a.low.z <= b.high.z && b.low.z <= a.high.z;
}

// ------------------------------------------------------------------ quadric simplification

// A symmetric 4x4 matrix: the sum of squared distances to planes.
struct Quadric {
	double m[10] = {};
	Quadric() = default;
	Quadric(double a, double b, double c, double d) {
		m[0] = a * a; m[1] = a * b; m[2] = a * c; m[3] = a * d;
		m[4] = b * b; m[5] = b * c; m[6] = b * d;
		m[7] = c * c; m[8] = c * d;
		m[9] = d * d;
	}
	Quadric &operator+=(const Quadric &o) {
		for (int i = 0; i < 10; ++i) {
			m[i] += o.m[i];
		}
		return *this;
	}
	double det(int a11, int a12, int a13, int a21, int a22, int a23, int a31, int a32, int a33) const {
		return m[a11] * m[a22] * m[a33] + m[a13] * m[a21] * m[a32] + m[a12] * m[a23] * m[a31] - m[a13] * m[a22] * m[a31] -
				m[a11] * m[a23] * m[a32] - m[a12] * m[a21] * m[a33];
	}
	double error(const Vec3 &p) const {
		const double x = p.x, y = p.y, z = p.z;
		return m[0] * x * x + 2 * m[1] * x * y + 2 * m[2] * x * z + 2 * m[3] * x + m[4] * y * y + 2 * m[5] * y * z + 2 * m[6] * y +
				m[7] * z * z + 2 * m[8] * z + m[9];
	}
};

struct Simplifier {
	struct Vertex {
		Vec3 p;
		Quadric q;
		int first = 0, count = 0;
	};
	struct Triangle {
		int v[3];
		double err[4];
		bool deleted = false, dirty = false;
		Vec3 n;
	};
	struct Ref {
		int triangle, corner;
	};
	std::vector<Vertex> vertices;
	std::vector<Triangle> triangles;
	std::vector<Ref> refs;

	double collapse_error(int a, int b, Vec3 &out) const {
		Quadric q = vertices[a].q;
		q += vertices[b].q;
		const double det = q.det(0, 1, 2, 1, 4, 5, 2, 5, 7);
		if (std::fabs(det) > 1e-18) {
			out.x = -1.0 / det * q.det(1, 2, 3, 4, 5, 6, 5, 7, 8);
			out.y = 1.0 / det * q.det(0, 2, 3, 1, 5, 6, 2, 7, 8);
			out.z = -1.0 / det * q.det(0, 1, 3, 1, 4, 6, 2, 5, 8);
			// Not far off the edge: a nearly flat place has its best point anywhere.
			const Vec3 middle = (vertices[a].p + vertices[b].p) * 0.5;
			const double span = length(vertices[a].p - vertices[b].p);
			if (length(out - middle) < span * 1.5) {
				return q.error(out);
			}
		}
		const Vec3 p1 = vertices[a].p, p2 = vertices[b].p, p3 = (p1 + p2) * 0.5;
		const double e1 = q.error(p1), e2 = q.error(p2), e3 = q.error(p3);
		const double best = std::min({ e1, e2, e3 });
		out = best == e1 ? p1 : best == e2 ? p2 : p3;
		return best;
	}

	// Whether moving vertex `a` (joined with `b`) to p would turn a triangle over or make it a sliver.
	bool flips(const Vec3 &p, int a, int b, std::vector<bool> &deleted) const {
		const Vertex &v = vertices[a];
		for (int k = 0; k < v.count; ++k) {
			const Triangle &t = triangles[refs[v.first + k].triangle];
			if (t.deleted) {
				continue;
			}
			const int s = refs[v.first + k].corner;
			const int id1 = t.v[(s + 1) % 3];
			const int id2 = t.v[(s + 2) % 3];
			if (id1 == b || id2 == b) {
				deleted[k] = true;
				continue;
			}
			const Vec3 d1 = normalized(vertices[id1].p - p);
			const Vec3 d2 = normalized(vertices[id2].p - p);
			if (std::fabs(dot(d1, d2)) > 0.999) {
				return true;
			}
			const Vec3 n = normalized(cross(d1, d2));
			deleted[k] = false;
			if (dot(n, t.n) < 0.2) {
				return true;
			}
		}
		return false;
	}

	void update_errors(Triangle &t) {
		Vec3 p;
		for (int j = 0; j < 3; ++j) {
			t.err[j] = collapse_error(t.v[j], t.v[(j + 1) % 3], p);
		}
		t.err[3] = std::min({ t.err[0], t.err[1], t.err[2] });
	}

	void update_triangles(int into, const Vertex &v, const std::vector<bool> &deleted, int &gone) {
		for (int k = 0; k < v.count; ++k) {
			const Ref r = refs[v.first + k];
			Triangle &t = triangles[r.triangle];
			if (t.deleted) {
				continue;
			}
			if (deleted[k]) {
				t.deleted = true;
				++gone;
				continue;
			}
			t.v[r.corner] = into;
			t.dirty = true;
			update_errors(t);
			refs.push_back(r);
		}
	}

	void rebuild(bool first) {
		if (!first) {
			std::size_t kept = 0;
			for (const Triangle &t : triangles) {
				if (!t.deleted) {
					triangles[kept++] = t;
				}
			}
			triangles.resize(kept);
		}
		for (Vertex &v : vertices) {
			v.first = 0;
			v.count = 0;
		}
		for (const Triangle &t : triangles) {
			for (int j = 0; j < 3; ++j) {
				++vertices[t.v[j]].count;
			}
		}
		int first_ref = 0;
		for (Vertex &v : vertices) {
			v.first = first_ref;
			first_ref += v.count;
			v.count = 0;
		}
		refs.resize(triangles.size() * 3);
		for (int i = 0; i < int(triangles.size()); ++i) {
			const Triangle &t = triangles[i];
			for (int j = 0; j < 3; ++j) {
				Vertex &v = vertices[t.v[j]];
				refs[v.first + v.count] = { i, j };
				++v.count;
			}
		}
		if (first) {
			for (Triangle &t : triangles) {
				const Vec3 &p0 = vertices[t.v[0]].p, &p1 = vertices[t.v[1]].p, &p2 = vertices[t.v[2]].p;
				t.n = normalized(cross(p1 - p0, p2 - p0));
				const Quadric q(t.n.x, t.n.y, t.n.z, -dot(t.n, p0));
				for (int j = 0; j < 3; ++j) {
					vertices[t.v[j]].q += q;
				}
			}
			for (Triangle &t : triangles) {
				update_errors(t);
			}
		}
	}

	void run(std::size_t target) {
		rebuild(true);
		int gone = 0;
		const int start = int(triangles.size());
		std::vector<bool> deleted0, deleted1;
		for (int iteration = 0; iteration < 200; ++iteration) {
			if (start - gone <= int(target)) {
				break;
			}
			if (iteration % 5 == 0) {
				rebuild(false);
			}
			for (Triangle &t : triangles) {
				t.dirty = false;
			}
			const double threshold = 1e-13 * std::pow(double(iteration + 3), 7.0);
			for (std::size_t i = 0; i < triangles.size(); ++i) {
				Triangle &t = triangles[i];
				if (t.err[3] > threshold || t.deleted || t.dirty) {
					continue;
				}
				for (int j = 0; j < 3; ++j) {
					if (t.err[j] > threshold) {
						continue;
					}
					const int i0 = t.v[j];
					const int i1 = t.v[(j + 1) % 3];
					Vertex &v0 = vertices[i0];
					const Vertex &v1 = vertices[i1];
					Vec3 p;
					collapse_error(i0, i1, p);
					deleted0.assign(v0.count, false);
					deleted1.assign(v1.count, false);
					if (flips(p, i0, i1, deleted0) || flips(p, i1, i0, deleted1)) {
						continue;
					}
					v0.p = p;
					v0.q += v1.q;
					const int first = int(refs.size());
					update_triangles(i0, v0, deleted0, gone);
					update_triangles(i0, vertices[i1], deleted1, gone);
					const int count = int(refs.size()) - first;
					if (count <= v0.count) {
						if (count > 0) {
							std::copy(refs.begin() + first, refs.begin() + first + count, refs.begin() + v0.first);
						}
					} else {
						v0.first = first;
					}
					v0.count = count;
					break;
				}
				if (start - gone <= int(target)) {
					break;
				}
			}
		}
		rebuild(false);
	}
};

} // namespace

double BodyShape::distance(const Vec3 &p) const {
	double d = kFar;
	for (const Shape &s : m_shapes) {
		if (s.op != ShapeOp::Paint) {
			d = combine(d, s, shape_distance(s, p));
		}
	}
	return d;
}

void simplify(IndexedMesh &mesh, std::size_t target) {
	if (mesh.triangles.size() <= target) {
		return;
	}
	Simplifier s;
	s.vertices.resize(mesh.points.size());
	for (std::size_t i = 0; i < mesh.points.size(); ++i) {
		s.vertices[i].p = mesh.points[i];
	}
	s.triangles.reserve(mesh.triangles.size());
	for (const auto &t : mesh.triangles) {
		Simplifier::Triangle tri{};
		tri.v[0] = t[0];
		tri.v[1] = t[1];
		tri.v[2] = t[2];
		s.triangles.push_back(tri);
	}
	s.run(target);
	// Only the points still used, in order.
	std::vector<int> moved(s.vertices.size(), -1);
	IndexedMesh out;
	for (const Simplifier::Triangle &t : s.triangles) {
		std::array<int, 3> tri{};
		for (int j = 0; j < 3; ++j) {
			int &m = moved[t.v[j]];
			if (m < 0) {
				m = int(out.points.size());
				out.points.push_back(s.vertices[t.v[j]].p);
			}
			tri[j] = m;
		}
		if (tri[0] != tri[1] && tri[1] != tri[2] && tri[0] != tri[2]) {
			out.triangles.push_back(tri);
		}
	}
	mesh = std::move(out);
}

BodyMesh BodyShape::build(double cell, std::size_t triangle_target) const {
	BodyMesh result;
	std::vector<int> solid;   // the shapes that make the surface (Join, Cut), in order
	std::vector<Box> boxes;
	Box all{ { kFar, kFar, kFar }, { -kFar, -kFar, -kFar } };
	for (int i = 0; i < int(m_shapes.size()); ++i) {
		const Shape &s = m_shapes[i];
		if (s.op == ShapeOp::Paint) {
			continue;
		}
		solid.push_back(i);
		boxes.push_back(bounds(s));
		if (s.op == ShapeOp::Join) {
			all.low = { std::min(all.low.x, boxes.back().low.x), std::min(all.low.y, boxes.back().low.y), std::min(all.low.z, boxes.back().low.z) };
			all.high = { std::max(all.high.x, boxes.back().high.x), std::max(all.high.y, boxes.back().high.y), std::max(all.high.z, boxes.back().high.z) };
		}
	}
	if (solid.empty() || cell <= 0.0) {
		return result;
	}

	// The grid, in blocks of B^3 points: only those near the surface are worked out point by point;
	// the others take the distance at their middle (far enough from the surface to be all one side).
	constexpr int B = 8;
	const Vec3 origin = all.low - Vec3{ 2 * cell, 2 * cell, 2 * cell };
	const int nx = int(std::ceil((all.high.x - origin.x) / cell)) + 3;
	const int ny = int(std::ceil((all.high.y - origin.y) / cell)) + 3;
	const int nz = int(std::ceil((all.high.z - origin.z) / cell)) + 3;
	const int bx = (nx + B - 1) / B, by = (ny + B - 1) / B, bz = (nz + B - 1) / B;
	std::vector<std::unique_ptr<float[]>> blocks(std::size_t(bx) * by * bz);
	std::vector<float> uniform(blocks.size(), float(kFar));
	const double half = B * cell * std::sqrt(3.0) * 0.5;
	std::vector<int> near;
	for (int kz = 0; kz < bz; ++kz) {
		for (int ky = 0; ky < by; ++ky) {
			for (int kx = 0; kx < bx; ++kx) {
				const Vec3 low = origin + Vec3{ double(kx * B), double(ky * B), double(kz * B) } * cell;
				const Box box{ low - Vec3{ cell, cell, cell }, low + Vec3{ double(B + 1), double(B + 1), double(B + 1) } * cell };
				near.clear();
				for (int i = 0; i < int(solid.size()); ++i) {
					if (overlaps(box, boxes[i])) {
						near.push_back(solid[i]);
					}
				}
				const std::size_t index = (std::size_t(kz) * by + ky) * bx + kx;
				if (near.empty()) {
					continue;
				}
				auto eval = [&](const Vec3 &p) {
					double d = kFar;
					for (int i : near) {
						d = combine(d, m_shapes[i], shape_distance(m_shapes[i], p));
					}
					return d;
				};
				const double middle = eval(low + Vec3{ B * 0.5, B * 0.5, B * 0.5 } * cell);
				if (std::fabs(middle) > half * 1.6 + 2.0 * cell) {
					uniform[index] = float(middle);
					continue;
				}
				auto values = std::make_unique<float[]>(B * B * B);
				for (int z = 0; z < B; ++z) {
					for (int y = 0; y < B; ++y) {
						for (int x = 0; x < B; ++x) {
							values[(z * B + y) * B + x] = float(eval(low + Vec3{ double(x), double(y), double(z) } * cell));
						}
					}
				}
				blocks[index] = std::move(values);
			}
		}
	}
	auto value = [&](int x, int y, int z) -> float {
		if (x < 0 || y < 0 || z < 0 || x >= bx * B || y >= by * B || z >= bz * B) {
			return float(kFar);
		}
		const std::size_t index = (std::size_t(z / B) * by + y / B) * bx + x / B;
		const float *values = blocks[index].get();
		return values ? values[((z % B) * B + y % B) * B + x % B] : uniform[index];
	};

	// Surface nets: a point in each cell the surface crosses (the middle of where it crosses the
	// cell's edges), and a quad across each grid edge it crosses.
	IndexedMesh mesh;
	std::unordered_map<std::int64_t, int> point_of;
	auto key = [&](int x, int y, int z) { return (std::int64_t(z) * (by * B + 1) + y) * (bx * B + 1) + x; };
	static const int kEdges[12][2] = { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 6, 7 }, { 0, 2 }, { 1, 3 }, { 4, 6 }, { 5, 7 }, { 0, 4 }, { 1, 5 }, { 2, 6 }, { 3, 7 } };
	auto point_in = [&](int x, int y, int z) -> int {
		const std::int64_t k = key(x, y, z);
		const auto found = point_of.find(k);
		if (found != point_of.end()) {
			return found->second;
		}
		float c[8];
		for (int i = 0; i < 8; ++i) {
			c[i] = value(x + (i & 1), y + ((i >> 1) & 1), z + ((i >> 2) & 1));
		}
		Vec3 sum;
		int crossings = 0;
		for (const auto &e : kEdges) {
			const float a = c[e[0]], b = c[e[1]];
			if ((a < 0.0f) != (b < 0.0f)) {
				const double t = double(a) / double(a - b);
				const Vec3 pa{ double(e[0] & 1), double((e[0] >> 1) & 1), double((e[0] >> 2) & 1) };
				const Vec3 pb{ double(e[1] & 1), double((e[1] >> 1) & 1), double((e[1] >> 2) & 1) };
				sum = sum + pa + (pb - pa) * t;
				++crossings;
			}
		}
		const Vec3 local = crossings > 0 ? sum * (1.0 / crossings) : Vec3{ 0.5, 0.5, 0.5 };
		const int index = int(mesh.points.size());
		mesh.points.push_back(origin + (Vec3{ double(x), double(y), double(z) } + local) * cell);
		point_of.emplace(k, index);
		return index;
	};
	for (int kz = 0; kz < bz; ++kz) {
		for (int ky = 0; ky < by; ++ky) {
			for (int kx = 0; kx < bx; ++kx) {
				if (!blocks[(std::size_t(kz) * by + ky) * bx + kx]) {
					continue;
				}
				for (int z = kz * B; z < kz * B + B; ++z) {
					for (int y = ky * B; y < ky * B + B; ++y) {
						for (int x = kx * B; x < kx * B + B; ++x) {
							const bool inside = value(x, y, z) < 0.0f;
							for (int axis = 0; axis < 3; ++axis) {
								const int ax = axis == 0, ay = axis == 1, az = axis == 2;
								if ((value(x + ax, y + ay, z + az) < 0.0f) == inside) {
									continue;
								}
								// The four cells round this edge, anticlockwise about +axis.
								int quad[4];
								static const int kAround[4][2] = { { -1, -1 }, { 0, -1 }, { 0, 0 }, { -1, 0 } };
								for (int q = 0; q < 4; ++q) {
									int c[3] = { x, y, z };
									c[(axis + 1) % 3] += kAround[q][0];
									c[(axis + 2) % 3] += kAround[q][1];
									quad[q] = point_in(c[0], c[1], c[2]);
								}
								if (!inside) {   // the outside is toward -axis: turn it round
									std::swap(quad[1], quad[3]);
								}
								// Split along the shorter diagonal.
								if (length(mesh.points[quad[0]] - mesh.points[quad[2]]) <= length(mesh.points[quad[1]] - mesh.points[quad[3]])) {
									mesh.triangles.push_back({ quad[0], quad[1], quad[2] });
									mesh.triangles.push_back({ quad[0], quad[2], quad[3] });
								} else {
									mesh.triangles.push_back({ quad[0], quad[1], quad[3] });
									mesh.triangles.push_back({ quad[1], quad[2], quad[3] });
								}
							}
						}
					}
				}
			}
		}
	}
	blocks.clear();

	if (triangle_target > 0) {
		simplify(mesh, triangle_target);
	}

	// Paint: each triangle the paint's edge crosses is cut along it (where the distance to the
	// paint shapes, worked out at its corners, is 0), so the cloth ends in a clean line.
	std::vector<double> painted(mesh.points.size());
	auto paint_distance = [&](const Vec3 &p) {
		double d = kFar;
		for (const Shape &s : m_shapes) {
			if (s.op == ShapeOp::Paint) {
				d = std::min(d, shape_distance(s, p));
			}
		}
		return d;
	};
	std::uint8_t paint_id = 0;
	for (const Shape &s : m_shapes) {
		if (s.op == ShapeOp::Paint) {
			paint_id = std::uint8_t(s.paint);
		}
	}
	for (std::size_t i = 0; i < mesh.points.size(); ++i) {
		painted[i] = paint_distance(mesh.points[i]);
	}
	std::vector<std::uint8_t> triangle_paint;
	{
		std::vector<std::array<int, 3>> cut;
		std::map<std::pair<int, int>, int> on_edge;   // the point where the edge crosses it
		auto crossing = [&](int a, int b) {
			const auto k = std::minmax(a, b);
			const auto found = on_edge.find(k);
			if (found != on_edge.end()) {
				return found->second;
			}
			const double t = painted[a] / (painted[a] - painted[b]);
			const int index = int(mesh.points.size());
			mesh.points.push_back(mesh.points[a] + (mesh.points[b] - mesh.points[a]) * t);
			painted.push_back(0.0);
			on_edge.emplace(k, index);
			return index;
		};
		for (const auto &t : mesh.triangles) {
			int inside = 0;
			for (int j = 0; j < 3; ++j) {
				inside += painted[t[j]] < 0.0;
			}
			if (inside == 0 || inside == 3) {
				cut.push_back(t);
				triangle_paint.push_back(inside == 3 ? paint_id : 0);
				continue;
			}
			// Turned so that corner 0 is alone on its side.
			int lone = 0;
			for (int j = 0; j < 3; ++j) {
				if ((painted[t[j]] < 0.0) == (inside == 1)) {
					lone = j;
				}
			}
			const int a = t[lone], b = t[(lone + 1) % 3], c = t[(lone + 2) % 3];
			const int ab = crossing(a, b), ac = crossing(a, c);
			const std::uint8_t alone = inside == 1 ? paint_id : 0;
			const std::uint8_t rest = inside == 1 ? 0 : paint_id;
			cut.push_back({ a, ab, ac });
			triangle_paint.push_back(alone);
			cut.push_back({ ab, b, c });
			triangle_paint.push_back(rest);
			cut.push_back({ ab, c, ac });
			triangle_paint.push_back(rest);
		}
		mesh.triangles = std::move(cut);
	}

	// Bones: from the joined shapes nearest each point, as far as they blend there.
	std::vector<std::array<int, 4>> bone_of(mesh.points.size());
	std::vector<std::array<float, 4>> weight_of(mesh.points.size());
	std::vector<std::pair<int, double>> pull;
	for (std::size_t i = 0; i < mesh.points.size(); ++i) {
		const Vec3 &p = mesh.points[i];
		double nearest = kFar;
		pull.clear();
		for (const Shape &s : m_shapes) {
			if (s.op == ShapeOp::Join) {
				const double d = shape_distance(s, p);
				nearest = std::min(nearest, d);
				pull.emplace_back(s.bone, d - std::max(s.blend, 0.004) * 0.5);
			}
		}
		// Each bone counts with its nearest shape.
		std::vector<std::pair<int, double>> by_bone;
		for (const auto &[bone, d] : pull) {
			auto found = std::find_if(by_bone.begin(), by_bone.end(), [bone = bone](const auto &e) { return e.first == bone; });
			if (found == by_bone.end()) {
				by_bone.emplace_back(bone, d);
			} else {
				found->second = std::min(found->second, d);
			}
		}
		double least = kFar;
		for (const auto &e : by_bone) {
			least = std::min(least, e.second);
		}
		for (auto &e : by_bone) {
			e.second = std::exp(-(e.second - least) / 0.008);   // within a centimetre or so: shared
		}
		std::sort(by_bone.begin(), by_bone.end(), [](const auto &a, const auto &b) { return a.second > b.second; });
		double total = 0.0;
		for (int k = 0; k < 4 && k < int(by_bone.size()); ++k) {
			total += by_bone[k].second;
		}
		for (int k = 0; k < 4; ++k) {
			const bool has = k < int(by_bone.size()) && by_bone[k].second / total > 0.02;
			bone_of[i][k] = has ? by_bone[k].first : 0;
			weight_of[i][k] = has ? float(by_bone[k].second / total) : 0.0f;
		}
		float sum = weight_of[i][0] + weight_of[i][1] + weight_of[i][2] + weight_of[i][3];
		for (float &w : weight_of[i]) {
			w /= sum;
		}
	}

	// Smooth normals: the way the distance grows at each point (the surface's own, not the small
	// triangles', whose facets would speckle the light). Where a point's triangle faces well away
	// from that (in the fold of a cut), the triangle's own.
	std::vector<Vec3> smooth(mesh.points.size());
	const double step = cell * 0.5;
	for (std::size_t i = 0; i < mesh.points.size(); ++i) {
		const Vec3 &p = mesh.points[i];
		smooth[i] = normalized(Vec3{
				distance({ p.x + step, p.y, p.z }) - distance({ p.x - step, p.y, p.z }),
				distance({ p.x, p.y + step, p.z }) - distance({ p.x, p.y - step, p.z }),
				distance({ p.x, p.y, p.z + step }) - distance({ p.x, p.y, p.z - step }) });
	}
	result.corners.reserve(mesh.triangles.size() * 3);
	for (const auto &t : mesh.triangles) {
		const Vec3 &a = mesh.points[t[0]], &b = mesh.points[t[1]], &c = mesh.points[t[2]];
		const Vec3 n = normalized(cross(b - a, c - a));
		for (int j = 0; j < 3; ++j) {
			const int k = t[j];
			const Vec3 &m = smooth[k];
			result.corners.push_back(mesh.points[k]);
			result.normals.push_back(m.x * n.x + m.y * n.y + m.z * n.z > 0.3 ? m : n);
			for (int w = 0; w < 4; ++w) {
				result.bones.push_back(bone_of[k][w]);
				result.weights.push_back(weight_of[k][w]);
			}
		}
		result.paint.push_back(triangle_paint[&t - mesh.triangles.data()]);
	}
	return result;
}

} // namespace unp::shape
