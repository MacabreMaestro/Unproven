#include "core/structures/structure_kit.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace unp::structures {

namespace {
constexpr double kTurn = 6.283185307179586;
}

V3 cross(const V3 &a, const V3 &b) { return { a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
float dot(const V3 &a, const V3 &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
V3 normalized(const V3 &v) {
	const float length = std::sqrt(dot(v, v));
	return length > 1e-9f ? v * (1.0f / length) : V3{ 0.0f, 1.0f, 0.0f };
}

std::vector<V3> Solid::corners() const {
	const float mx = (lo.x + hi.x) * 0.5f, mz = (lo.z + hi.z) * 0.5f;
	std::vector<V3> out{ { lo.x, lo.y, lo.z }, { hi.x, lo.y, lo.z }, { hi.x, lo.y, hi.z }, { lo.x, lo.y, hi.z } };
	switch (kind) {
		case Box:
			out.insert(out.end(), { { lo.x, hi.y, lo.z }, { hi.x, hi.y, lo.z }, { hi.x, hi.y, hi.z }, { lo.x, hi.y, hi.z } });
			break;
		case RoofX: out.insert(out.end(), { { lo.x, hi.y, mz }, { hi.x, hi.y, mz } }); break;
		case RoofZ: out.insert(out.end(), { { mx, hi.y, lo.z }, { mx, hi.y, hi.z } }); break;
		case RampUpX: out.insert(out.end(), { { hi.x, hi.y, lo.z }, { hi.x, hi.y, hi.z } }); break;
		case RampDownX: out.insert(out.end(), { { lo.x, hi.y, lo.z }, { lo.x, hi.y, hi.z } }); break;
		case RampUpZ: out.insert(out.end(), { { lo.x, hi.y, hi.z }, { hi.x, hi.y, hi.z } }); break;
		case RampDownZ: out.insert(out.end(), { { lo.x, hi.y, lo.z }, { hi.x, hi.y, lo.z } }); break;
		case Heap: out.push_back({ mx, hi.y, mz }); break;
		case Cylinder: {
			out.clear();
			constexpr int kSides = 10;
			for (int i = 0; i < kSides; ++i) {
				const float c = float(std::cos(kTurn * i / kSides)), s = float(std::sin(kTurn * i / kSides));
				for (const float y : { lo.y, hi.y }) {
					out.push_back({ mx + c * (hi.x - mx), y, mz + s * (hi.z - mz) });
				}
			}
			break;
		}
	}
	return out;
}

void Kit::quad(Mesh &mesh, Slot slot, const V3 *points, int count, const float *wall) {
	const std::int32_t first = std::int32_t(mesh.positions.size() / 3);
	const V3 normal = normalized(cross(points[1] - points[0], points[2] - points[0]));
	for (int i = 0; i < count; ++i) {
		mesh.positions.insert(mesh.positions.end(), { points[i].x, points[i].y, points[i].z });
		mesh.normals.insert(mesh.normals.end(), { normal.x, normal.y, normal.z });
		mesh.slots.push_back(std::uint8_t(slot));
		if (&mesh == &m_shape.near) {
			m_part_of.push_back(m_part);
		}
		mesh.walls.insert(mesh.walls.end(), { wall ? wall[i * 2] : 0.0f, wall ? wall[i * 2 + 1] : 0.0f, wall ? wall[count * 2] : 0.0f, wall ? wall[count * 2 + 1] : 0.0f });
	}
	for (int i = 1; i + 1 < count; ++i) { // Godot's front faces are clockwise
		mesh.indices.insert(mesh.indices.end(), { first, first + i + 1, first + i });
	}
}

void Kit::face(Slot slot, const std::vector<V3> &points) {
	if (!m_joined) {
		++m_part;
	}
	quad(m_shape.near, slot, points.data(), int(points.size()));
}

void Kit::box(Slot slot, V3 lo, V3 hi, Slot top) {
	const bool joined = m_joined;
	if (!joined) {
		begin_part();
	}
	if (lo.y == 0.0f) {
		lo.y = -kSkirt;
	}
	const V3 p[8] = { { lo.x, lo.y, hi.z }, { hi.x, lo.y, hi.z }, { hi.x, lo.y, lo.z }, { lo.x, lo.y, lo.z }, { lo.x, hi.y, hi.z }, { hi.x, hi.y, hi.z }, { hi.x, hi.y, lo.z }, { lo.x, hi.y, lo.z } };
	constexpr int kFaces[6][4] = { { 0, 1, 5, 4 }, { 1, 2, 6, 5 }, { 2, 3, 7, 6 }, { 3, 0, 4, 7 }, { 4, 5, 6, 7 }, { 3, 2, 1, 0 } };
	for (int f = 0; f < (lo.y < 0.0f ? 5 : 6); ++f) { // nobody sees what stands in the ground from below
		face(f == 4 && top != Slot::Count ? top : slot, { p[kFaces[f][0]], p[kFaces[f][1]], p[kFaces[f][2]], p[kFaces[f][3]] });
	}
	m_joined = joined;
}

void Kit::gable(V3 lo, V3 hi, bool along_x, float over, Slot roof, Slot wall) {
	constexpr float kThick = 0.16f;
	const float a0 = along_x ? lo.x : lo.z, a1 = along_x ? hi.x : hi.z;
	const float b0 = along_x ? lo.z : lo.x, b1 = along_x ? hi.z : hi.x;
	const float middle = (b0 + b1) * 0.5f, rise = hi.y - lo.y, low = lo.y - over * rise / (middle - b0);
	const auto put = [&](Slot slot, std::vector<V3> points) { // along, up, across -> x, y, z
		for (V3 &p : points) {
			p = along_x ? V3{ p.x, p.y, p.z } : V3{ p.z, p.y, p.x };
		}
		if (!along_x) {
			std::reverse(points.begin(), points.end());
		}
		face(slot, points);
	};
	begin_part();
	put(wall, { { a0, lo.y, b0 }, { a0, lo.y, b1 }, { a0, hi.y, middle } });
	put(wall, { { a1, lo.y, b1 }, { a1, lo.y, b0 }, { a1, hi.y, middle } });
	for (const float side : { -1.0f, 1.0f }) {
		begin_part();
		const float edge = side < 0.0f ? b0 - over : b1 + over;
		std::vector<V3> above{ { a0 - over, low + kThick, edge }, { a0 - over, hi.y + kThick, middle }, { a1 + over, hi.y + kThick, middle }, { a1 + over, low + kThick, edge } };
		if (side > 0.0f) {
			std::reverse(above.begin(), above.end());
		}
		put(roof, above);
		std::vector<V3> below = above;
		for (V3 &p : below) {
			p.y -= kThick;
		}
		for (int i = 0; i < 4; ++i) { // its edge
			const int j = (i + 1) % 4;
			put(Slot::Trim, { below[std::size_t(i)], below[std::size_t(j)], above[std::size_t(j)], above[std::size_t(i)] });
		}
		std::reverse(below.begin(), below.end());
		put(Slot::Trim, below);
	}
	end_part();
}

void Kit::hip(V3 lo, V3 hi, float over, Slot roof) {
	lo.x -= over, lo.z -= over, hi.x += over, hi.z += over;
	const float in = std::min(hi.x - lo.x, hi.z - lo.z) * 0.5f;
	const bool along_x = hi.x - lo.x >= hi.z - lo.z;
	const float mx = (lo.x + hi.x) * 0.5f, mz = (lo.z + hi.z) * 0.5f;
	const V3 a = along_x ? V3{ lo.x + in, hi.y, mz } : V3{ mx, hi.y, hi.z - in };
	const V3 b = along_x ? V3{ hi.x - in, hi.y, mz } : V3{ mx, hi.y, lo.z + in };
	const V3 p[4] = { { lo.x, lo.y, hi.z }, { hi.x, lo.y, hi.z }, { hi.x, lo.y, lo.z }, { lo.x, lo.y, lo.z } };
	const std::vector<std::vector<V3>> faces = along_x ? std::vector<std::vector<V3>>{ { p[0], p[1], b, a }, { p[2], p[3], a, b }, { p[1], p[2], b }, { p[3], p[0], a } }
													   : std::vector<std::vector<V3>>{ { p[0], p[1], a }, { p[2], p[3], b }, { p[1], p[2], b, a }, { p[3], p[0], a, b } };
	begin_part();
	for (std::vector<V3> one : faces) {
		if (one.size() == 4) { // a square one has points instead of a ridge
			const V3 d = one[2] - one[3];
			if (dot(d, d) < 1e-6f) {
				one.pop_back();
			}
		}
		face(roof, one);
		quad(m_shape.far, roof, one.data(), int(one.size()));
	}
	face(Slot::Trim, { p[3], p[2], p[1], p[0] });
	end_part();
}

void Kit::cylinder(Slot slot, float x, float z, float y0, float y1, float r0, float r1, int sides, Slot top) {
	r1 = r1 < 0.0f ? r0 : r1;
	if (y0 == 0.0f) {
		y0 = -kSkirt;
	}
	const auto at = [&](int i, float y, float r) { return V3{ x + r * float(std::sin(kTurn * i / sides)), y, z + r * float(std::cos(kTurn * i / sides)) }; };
	const bool joined = m_joined;
	if (!joined) {
		begin_part();
	}
	std::vector<V3> cap;
	for (int i = 0; i < sides; ++i) {
		if (r1 > 0.01f) {
			face(slot, { at(i, y0, r0), at(i + 1, y0, r0), at(i + 1, y1, r1), at(i, y1, r1) });
			cap.push_back(at(i, y1, r1));
		} else {
			face(slot, { at(i, y0, r0), at(i + 1, y0, r0), at(0, y1, 0.0f) });
		}
	}
	if (cap.size() > 2) {
		face(top == Slot::Count ? slot : top, cap);
	}
	m_joined = joined;
	if (r0 > 0.9f) { // large enough to be seen from afar
		const int few = std::max(5, sides / 2);
		const auto far_at = [&](int i, float y, float r) { return V3{ x + r * float(std::sin(kTurn * i / few)), y, z + r * float(std::cos(kTurn * i / few)) }; };
		for (int i = 0; i < few; ++i) {
			const V3 p[4] = { far_at(i, y0, r0), far_at(i + 1, y0, r0), far_at(i + 1, y1, std::max(r1, 0.02f)), far_at(i, y1, std::max(r1, 0.02f)) };
			quad(m_shape.far, slot, p, 4);
		}
		if (cap.size() > 2) {
			std::vector<V3> lid;
			for (int i = 0; i < few; ++i) {
				lid.push_back(far_at(i, y1, r1));
			}
			quad(m_shape.far, top == Slot::Count ? slot : top, lid.data(), few);
		}
	}
}

void Kit::beam(Slot slot, V3 from, V3 to, float width) {
	const V3 way = normalized(to - from);
	const V3 side = normalized(std::fabs(way.y) > 0.95f ? cross(way, { 1.0f, 0.0f, 0.0f }) : cross(way, { 0.0f, 1.0f, 0.0f })) * (width * 0.5f);
	const V3 up = normalized(cross(side, way)) * (width * 0.5f);
	const V3 ring[4] = { side + up, up - side, side * -1.0f - up, side - up };
	const bool joined = m_joined;
	if (!joined) {
		begin_part();
	}
	for (int i = 0; i < 4; ++i) {
		const int j = (i + 1) % 4;
		face(slot, { from + ring[j], from + ring[i], to + ring[i], to + ring[j] });
	}
	m_joined = joined;
}

void Kit::vault(V3 lo, V3 hi, int bands, Slot roof, Slot wall) {
	const float mx = (lo.x + hi.x) * 0.5f, half = (hi.x - lo.x) * 0.5f;
	std::vector<V3> ring;
	for (int i = 0; i <= bands; ++i) {
		const double a = kTurn * 0.5 * i / bands;
		ring.push_back({ mx - half * float(std::cos(a)), lo.y + (hi.y - lo.y) * float(std::sin(a)), 0.0f });
	}
	for (int i = 0; i < bands; ++i) {
		const V3 a = ring[std::size_t(i)], b = ring[std::size_t(i) + 1];
		const std::vector<V3> band{ { a.x, a.y, lo.z }, { a.x, a.y, hi.z }, { b.x, b.y, hi.z }, { b.x, b.y, lo.z } };
		face(roof, band);
		if (i % 2 == 0) { // half as many from afar
			const V3 c = ring[std::size_t(std::min(i + 2, bands))];
			const V3 wide[4] = { band[0], band[1], { c.x, c.y, hi.z }, { c.x, c.y, lo.z } };
			quad(m_shape.far, roof, wide, 4);
		}
	}
	if (wall == Slot::Count) {
		return;
	}
	for (const bool front : { true, false }) {
		std::vector<V3> end = ring;
		for (V3 &p : end) {
			p.z = front ? hi.z - 0.3f : lo.z + 0.3f;
		}
		if (front) {
			std::reverse(end.begin(), end.end());
		}
		face(wall, end);
		quad(m_shape.far, wall, end.data(), int(end.size()));
	}
}

void Kit::body(V3 lo, V3 hi, Slot slot, Slot top) {
	// Each wall is a part, a high one a part for every few storeys: they are raised and fall one by one.
	constexpr float kHigh = 7.0f;
	const int layers = std::max(1, int((hi.y - lo.y) / kHigh));
	const float foot = lo.y == 0.0f ? -kSkirt : lo.y;
	for (int k = 0; k < layers; ++k) {
		const float y0 = k == 0 ? foot : lo.y + (hi.y - lo.y) * float(k) / float(layers), y1 = lo.y + (hi.y - lo.y) * float(k + 1) / float(layers);
		const V3 p[4] = { { lo.x, 0, hi.z }, { hi.x, 0, hi.z }, { hi.x, 0, lo.z }, { lo.x, 0, lo.z } };
		for (int side = 0; side < 4; ++side) {
			const V3 &a = p[side], &b = p[(side + 1) % 4];
			face(slot, { { a.x, y0, a.z }, { b.x, y0, b.z }, { b.x, y1, b.z }, { a.x, y1, a.z } });
		}
	}
	face(top != Slot::Count ? top : slot, { { lo.x, hi.y, hi.z }, { hi.x, hi.y, hi.z }, { hi.x, hi.y, lo.z }, { lo.x, hi.y, lo.z } });
	if (foot >= 0.0f) {
		face(slot, { { lo.x, foot, lo.z }, { hi.x, foot, lo.z }, { hi.x, foot, hi.z }, { lo.x, foot, hi.z } });
	}
	solid(Solid::Box, lo, hi);
}

void Kit::base(V3 lo, V3 hi) { box(Slot::Secondary, { lo.x - 0.1f, 0.0f, lo.z - 0.1f }, { hi.x + 0.1f, 0.6f, hi.z + 0.1f }); }

void Kit::parapet(V3 lo, V3 hi, float height) {
	constexpr float kThick = 0.3f;
	begin_part();
	for (const auto &[x0, z0, x1, z1] : { std::array<float, 4>{ lo.x, lo.z, hi.x, lo.z + kThick }, { lo.x, hi.z - kThick, hi.x, hi.z }, { lo.x, lo.z + kThick, lo.x + kThick, hi.z - kThick }, { hi.x - kThick, lo.z + kThick, hi.x, hi.z - kThick } }) {
		box(Slot::Trim, { x0 - 0.06f, lo.y - 0.25f, z0 - 0.06f }, { x1 + 0.06f, lo.y + height, z1 + 0.06f });
	}
	end_part();
}

void Kit::far_box(Slot slot, V3 lo, V3 hi, Slot top, float storey, float bay, float from) {
	if (lo.y == 0.0f) {
		lo.y = -kSkirt;
	}
	const V3 p[8] = { { lo.x, lo.y, hi.z }, { hi.x, lo.y, hi.z }, { hi.x, lo.y, lo.z }, { lo.x, lo.y, lo.z }, { lo.x, hi.y, hi.z }, { hi.x, hi.y, hi.z }, { hi.x, hi.y, lo.z }, { lo.x, hi.y, lo.z } };
	constexpr int kFaces[4][4] = { { 0, 1, 5, 4 }, { 1, 2, 6, 5 }, { 2, 3, 7, 6 }, { 3, 0, 4, 7 } };
	for (int f = 0; f < 4; ++f) {
		const float wide = f % 2 == 0 ? hi.x - lo.x : hi.z - lo.z;
		const float fits = bay > 0.0f ? wide / std::max(1.0f, std::floor(wide / bay + 0.01f)) : 0.0f; // as windows() spreads them
		const V3 q[4] = { p[kFaces[f][0]], p[kFaces[f][1]], p[kFaces[f][2]], p[kFaces[f][3]] };
		const float wall[10] = { 0.0f, lo.y - from, wide, lo.y - from, wide, hi.y - from, 0.0f, hi.y - from, storey, fits };
		quad(m_shape.far, slot, q, 4, wall);
	}
	const V3 lid[4] = { p[4], p[5], p[6], p[7] };
	quad(m_shape.far, top, lid, 4);
}

void Kit::far_gable(V3 lo, V3 hi, bool along_x, Slot roof, Slot wall) {
	const float mx = (lo.x + hi.x) * 0.5f, mz = (lo.z + hi.z) * 0.5f;
	const V3 p[4] = { { lo.x, lo.y, hi.z }, { hi.x, lo.y, hi.z }, { hi.x, lo.y, lo.z }, { lo.x, lo.y, lo.z } };
	const V3 a = along_x ? V3{ lo.x, hi.y, mz } : V3{ mx, hi.y, hi.z }, b = along_x ? V3{ hi.x, hi.y, mz } : V3{ mx, hi.y, lo.z };
	const std::vector<std::pair<Slot, std::vector<V3>>> faces = along_x
			? std::vector<std::pair<Slot, std::vector<V3>>>{ { roof, { p[0], p[1], b, a } }, { roof, { p[2], p[3], a, b } }, { wall, { p[1], p[2], b } }, { wall, { p[3], p[0], a } } }
			: std::vector<std::pair<Slot, std::vector<V3>>>{ { roof, { p[1], p[2], b, a } }, { roof, { p[3], p[0], a, b } }, { wall, { p[0], p[1], a } }, { wall, { p[2], p[3], b } } };
	for (const auto &[slot, points] : faces) {
		quad(m_shape.far, slot, points.data(), int(points.size()));
	}
}

void Kit::plate(Slot slot, Side side, float at, float along, float y, float width, float height, float out) {
	const float h = width * 0.5f;
	switch (side) {
		case Side::Front: box(slot, { along - h, y, at - 0.02f }, { along + h, y + height, at + out }); break;
		case Side::Back: box(slot, { along - h, y, at - out }, { along + h, y + height, at + 0.02f }); break;
		case Side::Left: box(slot, { at - out, y, along - h }, { at + 0.02f, y + height, along + h }); break;
		case Side::Right: box(slot, { at - 0.02f, y, along - h }, { at + out, y + height, along + h }); break;
	}
}

// One flat face on a wall, `out` metres in front of it.
namespace {
std::vector<V3> on_wall(Side side, float at, float along, float y, float width, float height, float out) {
	const float h = width * 0.5f;
	switch (side) {
		case Side::Front: return { { along - h, y, at + out }, { along + h, y, at + out }, { along + h, y + height, at + out }, { along - h, y + height, at + out } };
		case Side::Back: return { { along + h, y, at - out }, { along - h, y, at - out }, { along - h, y + height, at - out }, { along + h, y + height, at - out } };
		case Side::Left: return { { at - out, y, along - h }, { at - out, y, along + h }, { at - out, y + height, along + h }, { at - out, y + height, along - h } };
		default: return { { at + out, y, along + h }, { at + out, y, along - h }, { at + out, y + height, along - h }, { at + out, y + height, along + h } };
	}
}
} // namespace

void Kit::window(Side side, float at, float along, float y, float width, float height) {
	begin_part();
	plate(Slot::Trim, side, at, along, y - 0.1f, width + 0.24f, height + 0.2f, 0.06f);
	face(Slot::Glass, on_wall(side, at, along, y, width, height, 0.075f));
	face(Slot::Trim, on_wall(side, at, along, y + height * 0.5f - 0.035f, width, 0.07f, 0.09f)); // two sashes
	if (width > 1.6f) {
		const int panes = int(std::lround(width / 1.1f));
		for (int i = 1; i < panes; ++i) {
			face(Slot::Trim, on_wall(side, at, along - width * 0.5f + width * float(i) / float(panes), y, 0.07f, height, 0.09f));
		}
	}
	end_part();
}

void Kit::door(Side side, float at, float along, float y, float width, float height) {
	begin_part();
	plate(Slot::Trim, side, at, along, y + 0.001f, width + 0.3f, height + 0.15f, 0.06f);
	face(Slot::Accent, on_wall(side, at, along, y, width, height, 0.08f));
	face(Slot::Glass, on_wall(side, at, along, y + height * 0.52f, width * 0.66f, height * 0.36f, 0.095f)); // half glazed
	end_part();
}

void Kit::windows(V3 lo, V3 hi, int storeys, float storey, float bay, const char *sides, float width, float height, bool skip_door) {
	for (int f = 0; f < storeys; ++f) {
		for (const char *s = sides; *s; ++s) {
			const Side side = *s == 'f' ? Side::Front : *s == 'b' ? Side::Back : *s == 'l' ? Side::Left : Side::Right;
			const bool along_x = side == Side::Front || side == Side::Back;
			const float from = along_x ? lo.x : lo.z, to = along_x ? hi.x : hi.z;
			const int count = std::max(1, int((to - from) / bay + 0.01f));
			for (int i = 0; i < count; ++i) {
				const float along = from + (to - from) * (float(i) + 0.5f) / float(count);
				if (skip_door && f == 0 && side == Side::Front && std::fabs(along - (from + to) * 0.5f) < bay * 0.4f) {
					continue;
				}
				window(side, side == Side::Front ? hi.z : side == Side::Back ? lo.z : side == Side::Left ? lo.x : hi.x, along, lo.y + float(f) * storey + 0.9f, width, height);
			}
		}
	}
}

void Kit::sign(Side side, float at, float along, float y, float width, float height) {
	begin_part();
	plate(Slot::Trim, side, at, along, y - 0.08f, width + 0.16f, height + 0.16f, 0.1f);
	const float place[10] = { 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, 1.0f, 0.0f, 1.0f, width, height };
	quad(m_shape.near, Slot::Sign, on_wall(side, at, along, y, width, height, 0.13f).data(), 4, place); // its letters are drawn on by the shader
	end_part();
}

void Kit::awning(float x0, float x1, float z, float y, float deep) {
	begin_part();
	const V3 a{ x0, y, z }, b{ x1, y, z }, c{ x1, y - 0.6f, z + deep }, d{ x0, y - 0.6f, z + deep };
	face(Slot::Accent, { d, c, b, a });
	face(Slot::Dark, { a, b, { c.x, c.y - 0.02f, c.z }, { d.x, d.y - 0.02f, d.z } });
	face(Slot::Accent, { { d.x, d.y - 0.28f, d.z }, { c.x, c.y - 0.28f, c.z }, c, d });
	end_part();
}

void Kit::chimney(float x, float z, float y0, float y1, float width) {
	const float h = width * 0.5f;
	begin_part();
	box(Slot::Secondary, { x - h, y0, z - h }, { x + h, y1, z + h });
	box(Slot::Trim, { x - h - 0.08f, y1, z - h - 0.08f }, { x + h + 0.08f, y1 + 0.15f, z + h + 0.08f }, Slot::Dark);
	end_part();
}

void Kit::broken_wall(V3 from, V3 to, float height_from, float height_to, Slot slot, float thick) {
	const float length = std::sqrt((to.x - from.x) * (to.x - from.x) + (to.z - from.z) * (to.z - from.z));
	const int pieces = std::max(2, int(length / 1.9f));
	const V3 in = V3{ -(to.z - from.z), 0.0f, to.x - from.x } * (-thick / length); // to the left, seen from outside it is behind
	std::vector<float> top;
	for (int i = 0; i <= pieces; ++i) {
		top.push_back(from.y + (height_from + (height_to - height_from) * float(i) / float(pieces)) * rng.range(0.6f, 1.12f));
	}
	const float foot = from.y == 0.0f ? -kSkirt : from.y;
	begin_part();
	for (int i = 0; i < pieces; ++i) {
		const V3 a = from + (to - from) * (float(i) / float(pieces)), b = from + (to - from) * (float(i + 1) / float(pieces));
		const float ya = top[std::size_t(i)], yb = top[std::size_t(i) + 1];
		const V3 p[4] = { { a.x, foot, a.z }, { b.x, foot, b.z }, { b.x, yb, b.z }, { a.x, ya, a.z } };
		const V3 q[4] = { { b.x + in.x, foot, b.z + in.z }, { a.x + in.x, foot, a.z + in.z }, { a.x + in.x, ya, a.z + in.z }, { b.x + in.x, yb, b.z + in.z } };
		face(slot, { p[0], p[1], p[2], p[3] });
		face(Slot::Dark, { q[0], q[1], q[2], q[3] });
		face(Slot::Secondary, { p[3], p[2], q[3], q[2] });
		if (i == 0 || i == pieces - 1) { // its ends
			i == 0 ? face(Slot::Secondary, { q[1], p[0], p[3], q[2] }) : face(Slot::Secondary, { p[1], q[0], q[3], p[2] });
		}
	}
	end_part();
	// From afar: one plain piece, seen from both sides.
	const V3 f[4] = { { from.x, foot, from.z }, { to.x, foot, to.z }, { to.x, from.y + height_to * 0.9f, to.z }, { from.x, from.y + height_from * 0.9f, from.z } };
	quad(m_shape.far, slot, f, 4);
	const V3 b[4] = { f[1], f[0], f[3], f[2] };
	quad(m_shape.far, Slot::Dark, b, 4);
}

void Kit::heap(float x, float z, float half_x, float half_z, float height, Slot slot) {
	constexpr int kSides = 7;
	V3 foot[kSides], shoulder[kSides];
	for (int i = 0; i < kSides; ++i) {
		const float c = float(std::sin(kTurn * i / kSides)), s = float(std::cos(kTurn * i / kSides));
		const float out = rng.range(0.85f, 1.1f), in = 0.45f * rng.range(0.7f, 1.2f);
		foot[i] = { x + half_x * c * out, -0.5f, z + half_z * s * out };
		shoulder[i] = { x + half_x * c * in, height * rng.range(0.6f, 1.0f), z + half_z * s * in };
	}
	const Slot kinds[5] = { slot, slot, Slot::Concrete, Slot::Dark, Slot::Primary };
	begin_part();
	for (int i = 0; i < kSides; ++i) {
		const int j = (i + 1) % kSides;
		face(kinds[rng.range_int(0, 4)], { foot[i], foot[j], shoulder[j], shoulder[i] });
		face(kinds[rng.range_int(0, 2)], { shoulder[i], shoulder[j], { x, height, z } });
		const V3 far[3] = { foot[i], foot[j], { x, height, z } };
		quad(m_shape.far, i % 2 ? slot : Slot::Concrete, far, 3);
	}
	for (int i = 0; i < 4; ++i) { // blocks lying on it
		const float away = rng.range(0.3f, 1.0f), turn = rng.uniform(), w = rng.range(0.2f, 0.45f);
		const float px = x + half_x * away * float(std::sin(kTurn * turn)), pz = z + half_z * away * float(std::cos(kTurn * turn));
		const float y = height * (1.0f - away) * 0.9f;
		box(kinds[rng.range_int(0, 4)], { px - w, y - 0.3f, pz - w * 0.6f }, { px + w, y + w, pz + w * 0.6f });
	}
	end_part();
	solid(Solid::Heap, { x - half_x, -0.3f, z - half_z }, { x + half_x, height, z + half_z });
}

void Kit::ruin(V3 lo, V3 hi, float height) {
	const float w = hi.x - lo.x, d = hi.z - lo.z;
	box(Slot::Dark, { lo.x, 0.0f, lo.z }, { hi.x, 0.12f, hi.z });
	broken_wall({ hi.x, 0.0f, lo.z }, { lo.x, 0.0f, lo.z }, height, height * 0.55f);
	broken_wall({ lo.x, 0.0f, lo.z }, { lo.x, 0.0f, hi.z }, height * 0.95f, height * 0.25f);
	broken_wall({ lo.x, 0.0f, hi.z }, { hi.x, 0.0f, hi.z }, height * 0.25f, height * 0.12f);
	broken_wall({ hi.x, 0.0f, hi.z }, { hi.x, 0.0f, lo.z }, height * 0.12f, height * 0.5f);
	solid(Solid::Box, { lo.x, 0.0f, lo.z }, { hi.x, height * 0.7f, lo.z + 0.5f });
	solid(Solid::Box, { lo.x, 0.0f, lo.z + 0.5f }, { lo.x + 0.5f, height * 0.6f, hi.z - d * 0.4f });
	heap(lo.x + w * 0.55f, lo.z + d * 0.55f, w * 0.42f, d * 0.4f, std::min(height * 0.5f, std::min(w, d) * 0.22f));
	for (int i = 0; i < 4; ++i) {
		const V3 a{ lo.x + w * rng.range(0.1f, 0.9f), 0.2f, lo.z + d * rng.range(0.15f, 0.85f) };
		beam(Slot::Wood, a, { a.x + rng.range(-3.0f, 3.0f), height * rng.range(0.25f, 0.65f), a.z + rng.range(-3.0f, 3.0f) }, 0.22f);
	}
}

void Kit::stump(V3 lo, V3 hi, float stump) {
	const float w = hi.x - lo.x;
	body(lo, { hi.x, stump, hi.z }, Slot::Primary, Slot::Dark);
	far_box(Slot::Primary, lo, { hi.x, stump, hi.z }, Slot::Dark);
	broken_wall({ hi.x, stump, lo.z }, { lo.x, stump, lo.z }, 3.0f, 1.2f);
	broken_wall({ lo.x, stump, lo.z }, { lo.x, stump, hi.z }, 2.4f, 0.8f);
	broken_wall({ lo.x, stump, hi.z }, { hi.x, stump, hi.z }, 0.8f, 1.6f);
	broken_wall({ hi.x, stump, hi.z }, { hi.x, stump, lo.z }, 1.6f, 2.6f);
	heap((lo.x + hi.x) * 0.5f - w * 0.1f, hi.z + 1.2f, w * 0.45f, 3.6f, 1.7f);
	heap(hi.x + 0.8f, (lo.z + hi.z) * 0.5f, 3.2f, (hi.z - lo.z) * 0.4f, 1.6f);
}

void Kit::finish() {
	Mesh &near = m_shape.near;
	const std::size_t corners = m_part_of.size();
	struct Part {
		V3 lo{ 1e9f, 1e9f, 1e9f }, hi{ -1e9f, -1e9f, -1e9f };
	};
	std::vector<Part> parts(std::size_t(m_part) + 1);
	m_shape.lo = { 1e9f, 0.0f, 1e9f };
	m_shape.hi = { -1e9f, 0.0f, -1e9f };
	const auto grow = [](V3 &lo, V3 &hi, const float *p) {
		lo = { std::min(lo.x, p[0]), std::min(lo.y, p[1]), std::min(lo.z, p[2]) };
		hi = { std::max(hi.x, p[0]), std::max(hi.y, p[1]), std::max(hi.z, p[2]) };
	};
	for (std::size_t i = 0; i < corners; ++i) {
		Part &part = parts[std::size_t(m_part_of[i])];
		grow(part.lo, part.hi, &near.positions[i * 3]);
		grow(m_shape.lo, m_shape.hi, &near.positions[i * 3]);
	}
	m_shape.lo.y = 0.0f;
	// From the ground up, and at the same height what is largest first: walls before their windows.
	float last = 0.001f;
	std::vector<float> turn(parts.size(), 0.0f);
	for (std::size_t k = 0; k < parts.size(); ++k) {
		const Part &part = parts[k];
		if (part.hi.x < part.lo.x) {
			continue;
		}
		const V3 size = part.hi - part.lo;
		const float small = 1.0f / (1.0f + std::max({ size.x, size.y, size.z }));
		turn[k] = std::max(part.lo.y, 0.0f) + m_shape.hi.y * (0.6f * small + 0.03f * float(k % 4)); // not all at once
		last = std::max(last, turn[k]);
	}
	near.parts.resize(corners * 4);
	for (std::size_t i = 0; i < corners; ++i) {
		const Part &part = parts[std::size_t(m_part_of[i])];
		const V3 middle = (part.lo + part.hi) * 0.5f;
		const float values[4] = { middle.x, middle.y, middle.z, turn[std::size_t(m_part_of[i])] / last };
		std::copy(values, values + 4, &near.parts[i * 4]);
	}
}

} // namespace unp::structures
