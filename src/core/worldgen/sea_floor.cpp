// As in world_surface.cpp: only + - * / and sqrt decide anything, so every player has the same sea.

#include "core/worldgen/sea_floor.h"

#include "core/worldgen/net.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
// Metres across the passage from its middle, and how far along it (-1..1 over the reef).
struct InCave {
	float along, across, half, room;
};

float swing(float along) { // 0 at both ends and the middle, -1..1 between
	const float a = std::clamp(along, -1.0f, 1.0f);
	return 2.6f * a * (1.0f - a * a);
}

InCave in_cave(const SeaCave &c, double x, double z) {
	const float dx = float(x - c.x);
	const float dz = float(z - c.z);
	InCave out;
	out.along = (dx * c.way_x + dz * c.way_z) / c.radius;
	out.across = dz * c.way_x - dx * c.way_z - c.bend * swing(out.along);
	// Wide and high in the middle, narrower on the way in; a chamber closes before the far side.
	const float a = out.along;
	const float narrow = c.through ? 1.0f - 0.45f * smoothstep(0.1f, 0.8f, std::fabs(a)) : (a > 0.0f ? 1.0f - smoothstep(0.15f, 0.5f, a) : 1.0f - 0.45f * smoothstep(0.2f, 0.8f, -a));
	out.half = c.half * narrow;
	out.room = c.room * (0.5f + 0.5f * narrow);
	return out;
}

// The hill a reef is, without its passage: steep, craggy sides and a rough, level top.
float reef_top(const SeaCave &c, double x, double z, float ground, float &rock) {
	const double dx = x - c.x;
	const double dz = z - c.z;
	const float r = float(std::sqrt(dx * dx + dz * dz)) / c.radius;
	if (r >= 1.0f) {
		return ground;
	}
	// Corners and bays: the rim is pulled in here and there. Plain numbers of the place, so the roof
	// meets the hill exactly.
	const std::uint32_t seed = std::uint32_t(std::int64_t(c.x * 8.0)) * 73u ^ std::uint32_t(std::int64_t(c.z * 8.0));
	const float crag = 0.16f * gradient_noise(seed, dx / (0.35 * c.radius), dz / (0.35 * c.radius)) + 0.07f * gradient_noise(seed + 1u, dx / 9.0, dz / 9.0);
	const float q = r + crag;
	const float side = 1.0f - smoothstep(0.52f, 0.86f, q);
	const float fringe = 1.0f - smoothstep(0.75f, 1.0f, r);
	const float lumps = 0.12f * gradient_noise(seed + 2u, dx / 22.0, dz / 22.0) + 0.05f * gradient_noise(seed + 3u, dx / 7.0, dz / 7.0);
	const float top = c.base + c.tall * (0.9f + lumps) * side;
	rock = std::max(rock, smoothstep(0.03f, 0.2f, side * fringe));
	return ground + (std::max(top, ground) - ground) * fringe;
}

constexpr float kRoofFrom = -0.62f; // along the passage
constexpr float kRoofTo = 0.62f;
} // namespace

float sea_floor(float out) {
	const float d = std::max(out, 0.0f);
	const float beach = 7.0f * d / (d + 170.0f);             // 1 in 24 at the waterline
	const float shelf = 140.0f * d / (d + 3250.0f);          // 1 in 25, ever gentler
	const float slope = 3300.0f * smoothstep(4000.0f, 37500.0f, d);
	const float plain = 650.0f * smoothstep(30000.0f, 200000.0f, d);
	return -(beach + shelf + slope + plain);
}

SeaFloor::SeaFloor(std::uint64_t world_seed, double side) : m_size(side) {
	Rng rng(world_seed ^ 0x0CEA4F1005EAF100ull);
	m_seed = rng.next_u32();
	const auto waves = [side](double metres) { return net_cells(side / metres); };
	m_edge = waves(60000);
	m_step_kind = waves(9000);
	m_step_wave = waves(420);
	m_canyon = waves(17000);
	m_canyon_there = waves(30000);
	m_gully = waves(2600);
	m_hill = waves(14000);
	m_swell = waves(900);
	m_trench = waves(1500000);
	m_trench_there = waves(900000);
}

SeaFloor::Shaped SeaFloor::shape(double u, double v, float out, float height) const {
	Shaped s{ height, 0.0f };
	if (out < 60.0f) {
		return s;
	}
	const float there = smoothstep(60.0f, 900.0f, out); // beaches stay whole
	const float depth = -height;
	// The shelf is wider here, narrower there.
	if (out > 4000.0f) {
		const float wider = 0.35f * net_noise(m_seed, u, v, m_edge) * smoothstep(4000.0f, 12000.0f, out);
		s.height += sea_floor(out * (1.0f + wider)) - sea_floor(out);
	}
	// Hills: a few metres on the shelf, a few hundred in the deep.
	const float rough = std::min(3.0f + 0.07f * depth, 260.0f);
	s.height += there * (rough * net_fbm(m_seed + 1u, u, v, m_hill, 3) + 0.2f * std::min(rough, 14.0f) * net_fbm(m_seed + 2u, u, v, m_swell, 2));
	// Steps: here and there harder layers stand out, so the floor goes down in terraces.
	const float stepped = there * smoothstep(-0.12f, 0.12f, net_noise(m_seed + 3u, u, v, m_step_kind)) * smoothstep(9.0f, 18.0f, depth) * (1.0f - smoothstep(260.0f, 420.0f, depth));
	if (stepped > 0.0f) {
		constexpr float kTall = 17.0f;
		const float bent = s.height + 2.2f * net_noise(m_seed + 4u, u, v, m_step_wave);
		const float level = bent / kTall;
		const float k = std::floor(level);
		const float f = level - k;
		const float face = smoothstep(0.46f, 0.54f, f);
		const float terraced = (k + 0.12f * f + 0.88f * face) * kTall + (s.height - bent);
		s.height += (terraced - s.height) * stepped;
		s.rock = std::max(s.rock, stepped * smoothstep(0.43f, 0.47f, f) * (1.0f - smoothstep(0.55f, 0.6f, f)));
	}
	// Canyons and gullies, along the zero lines of a noise: so they wind, branch and end.
	const auto cut = [&](std::uint32_t salt, int cells, float width, float deep, float amount) {
		if (amount <= 0.0f) {
			return;
		}
		const float off = std::fabs(net_noise(m_seed + salt, u, v, cells)) * float(m_size) / float(cells) / 2.4f; // metres from the line, roughly
		const float w = width * (0.4f + 0.6f * amount);
		if (off < w) {
			const float t = off / w;
			const float in = (1.0f - t * t) * (1.0f - t * t);
			s.height -= deep * amount * in;
			s.rock = std::max(s.rock, 0.8f * amount * smoothstep(0.05f, 0.3f, in) * (1.0f - smoothstep(0.75f, 0.95f, in)));
		}
	};
	cut(5u, m_canyon, std::min(150.0f + 1.1f * depth, 2600.0f), std::min(14.0f + 0.55f * depth, 900.0f),
			there * smoothstep(0.0f, 0.3f, net_noise(m_seed + 6u, u, v, m_canyon_there)) * smoothstep(25.0f, 70.0f, depth) * (1.0f - smoothstep(2300.0f, 3300.0f, depth)));
	cut(7u, m_gully, 34.0f, std::min(0.25f * depth, 16.0f), there * smoothstep(0.1f, 0.4f, net_noise(m_seed + 8u, u, v, m_step_kind)) * smoothstep(14.0f, 40.0f, depth) * (1.0f - smoothstep(600.0f, 1500.0f, depth)));
	// Trenches: only in wide oceans.
	if (out > 90000.0f) {
		cut(9u, m_trench, 52000.0f, 4200.0f, smoothstep(90000.0f, 220000.0f, out) * smoothstep(0.05f, 0.35f, net_noise(m_seed + 10u, u, v, m_trench_there)));
	}
	// Boulders, strewn over some stretches and not others.
	if (depth > 7.0f && depth < 900.0f && std::fabs(u) * m_size < 0.5 * m_size - 24.0 && std::fabs(v) * m_size < 0.5 * m_size - 24.0) { // not across the map's edge
		constexpr double kApart = 24.0;
		const double x = u * m_size;
		const double z = v * m_size;
		const int cx = int(std::floor(x / kApart));
		const int cz = int(std::floor(z / kApart));
		const std::uint32_t seed = m_seed + 11u;
		const float size = hash01(seed, cx, cz);
		const float r = 0.9f + 5.0f * size * size * size;
		const float dx = float(x - (cx + 0.5) * kApart) - (hash01(seed + 1u, cx, cz) - 0.5f) * 11.0f;
		const float dz = float(z - (cz + 0.5) * kApart) - (hash01(seed + 2u, cx, cz) - 0.5f) * 11.0f;
		const float d2 = (dx * dx + dz * dz) / (r * r);
		if (d2 < 1.0f && hash01(seed + 3u, cx, cz) < 0.5f * smoothstep(-0.05f, 0.35f, net_noise(m_seed + 12u, u, v, m_swell))) {
			s.height += there * r * 0.95f * std::sqrt(1.0f - d2);
			s.rock = std::max(s.rock, there);
		}
	}
	s.height = std::min(s.height, height + (there * 6.0f)); // nothing here rises to the surface
	return s;
}

bool SeaFloor::place(double x, double z, SeaCave &c) const {
	if (!cave_in(int(std::floor(x / kCaveCell)), int(std::floor(z / kCaveCell)), c)) {
		return false;
	}
	const double dx = x - c.x;
	const double dz = z - c.z;
	return dx * dx + dz * dz < double(c.radius) * double(c.radius);
}

bool SeaFloor::cave_in(int cx, int cz, SeaCave &c) const {
	const auto draw = [&](int salt) { return hash01(m_seed + 40u + std::uint32_t(salt), cx, cz); };
	if (draw(0) > 0.4f) {
		return false;
	}
	c.radius = 45.0f + (kLargestReef - 45.0f) * draw(1) * draw(1);
	const double room = kCaveCell - 2.0 * double(c.radius) - 40.0;
	c.x = (cx + 0.5) * kCaveCell + (double(draw(2)) - 0.5) * room;
	c.z = (cz + 0.5) * kCaveCell + (double(draw(3)) - 0.5) * room;
	if (std::fabs(c.x) > 0.49 * m_size || std::fabs(c.z) > 0.49 * m_size) {
		return false;
	}
	float wx = 2.0f * draw(4) - 1.0f;
	float wz = 2.0f * draw(5) - 1.0f;
	const float length = std::sqrt(wx * wx + wz * wz);
	c.way_x = length > 0.05f ? wx / length : 1.0f;
	c.way_z = length > 0.05f ? wz / length : 0.0f;
	const float size = c.radius / kLargestReef;
	c.tall = (12.0f + 26.0f * size) * (0.8f + 0.4f * draw(6));
	c.half = (2.6f + 7.5f * size) * (0.8f + 0.5f * draw(7));
	c.room = (3.6f + 8.0f * size) * (0.8f + 0.4f * draw(8));
	c.bend = c.radius * (0.22f * (2.0f * draw(9) - 1.0f));
	c.through = draw(10) < 0.6f;
	return true;
}

float SeaFloor::with_reef(const SeaCave &c, double x, double z, float ground, float &rock) {
	const float top = reef_top(c, x, z, ground, rock);
	const InCave at = in_cave(c, x, z);
	const float aside = std::fabs(at.across);
	if (at.half < 0.5f || aside >= at.half + 1.2f || std::fabs(at.along) > 1.0f) {
		return top;
	}
	const float floor = std::min(top, c.base + 0.4f + 0.5f * smoothstep(0.3f, 1.0f, aside / at.half));
	const float open = 1.0f - smoothstep(at.half, at.half + 1.2f, aside);
	return top + (floor - top) * open * smoothstep(0.5f, 1.2f, at.half);
}

SeaFloor::Roof SeaFloor::roof(const SeaCave &c) {
	Roof out;
	constexpr int kAcross = 5;
	const float from = kRoofFrom;
	const float to = c.through ? kRoofTo : std::min(kRoofTo, 0.46f);
	const int rows = std::clamp(int((to - from) * c.radius / 7.0f), 4, 26);
	struct Point {
		float x, y, z;
	};
	std::vector<Point> over, under;
	for (int r = 0; r <= rows; ++r) {
		const float along = from + (to - from) * float(r) / float(rows);
		// The passage's width here, as in_cave() has it.
		const double mx = c.x + double(along * c.radius * c.way_x);
		const double mz = c.z + double(along * c.radius * c.way_z);
		const InCave at = in_cave(c, mx, mz);
		for (int a = 0; a <= kAcross; ++a) {
			const float s = 2.0f * float(a) / kAcross - 1.0f;
			const float across = s * (std::max(at.half, 0.6f) + 2.2f) + c.bend * swing(along);
			const double x = mx - double(across * c.way_z);
			const double z = mz + double(across * c.way_x);
			float rock = 0.0f;
			const float top = reef_top(c, x, z, c.base, rock);
			const float arch = std::sqrt(std::max(0.0f, 1.0f - s * s * 0.8f));
			const float ceiling = std::min(c.base + at.room * (0.45f + 0.55f * arch) + 0.5f * float((r * 7 + a * 3) % 3 - 1), top - 1.0f);
			over.push_back({ float(x - c.x), top + 0.15f, float(z - c.z) });
			under.push_back({ float(x - c.x), ceiling, float(z - c.z) });
		}
	}
	const int wide = kAcross + 1;
	const auto face = [&](const Point &p, const Point &q, const Point &r) {
		for (const Point *k : { &p, &q, &r }) {
			out.triangles.insert(out.triangles.end(), { k->x, k->y, k->z });
		}
	};
	const auto quad = [&](const Point &p, const Point &q, const Point &r, const Point &s) {
		face(p, q, r);
		face(p, r, s);
	};
	const auto at = [wide](int r, int a) { return std::size_t(r) * wide + a; };
	for (int r = 0; r < rows; ++r) {
		for (int a = 0; a < kAcross; ++a) {
			const std::size_t i = at(r, a), j = at(r, a + 1), k = at(r + 1, a + 1), l = at(r + 1, a);
			// A slab that is thinner than a metre (at the foot of the reef) is left out.
			const float thick = std::min({ over[i].y - under[i].y, over[j].y - under[j].y, over[k].y - under[k].y, over[l].y - under[l].y });
			if (thick < 1.0f) {
				continue;
			}
			quad(over[i], over[j], over[k], over[l]);
			quad(under[i], under[l], under[k], under[j]);
			if (r == 0) {
				quad(over[i], under[i], under[j], over[j]);
			}
			if (r == rows - 1) {
				quad(over[l], over[k], under[k], under[l]);
			}
			for (const std::size_t p : { i, j, k, l }) {
				out.hulls.insert(out.hulls.end(), { over[p].x, over[p].y, over[p].z, under[p].x, under[p].y, under[p].z });
			}
		}
	}
	return out;
}

} // namespace unp::worldgen
