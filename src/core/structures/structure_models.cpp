// How each kind of structure is built. Sizes are those of the building designs: storeys of 3 to 3.4 m,
// a window every 3 m, doors 2.2 m high, next to a person of 1.7 m.

#include "core/structures/structure_book.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <mutex>

namespace unp::structures {

namespace {

constexpr float kTau = 6.2831853f;
using Build = void (*)(Kit &whole, Kit &ruin);

// A plain body with its windows, near and far.
void block(Kit &k, V3 lo, V3 hi, int storeys, float storey, Slot wall = Slot::Primary, const char *sides = "fblr", bool skip_door = true) {
	k.body(lo, hi, wall);
	k.far_box(wall, lo, hi, Slot::Roof, storey, 3.0f, lo.y);
	k.windows(lo, hi, storeys, storey, 3.0f, sides, 1.0f, 1.4f, skip_door);
}
void gable_roof(Kit &k, V3 lo, V3 hi, bool along_x, float over = 0.4f, Slot wall = Slot::Primary) {
	k.gable(lo, hi, along_x, over, Slot::Roof, wall);
	k.far_gable({ lo.x - over * 0.5f, lo.y, lo.z - over * 0.5f }, { hi.x + over * 0.5f, hi.y, hi.z + over * 0.5f }, along_x, Slot::Roof, wall);
	k.solid(along_x ? Solid::RoofX : Solid::RoofZ, lo, hi);
}
// Walls of a hall with one wide door in front, open inside.
void hall_walls(Kit &k, float half_x, float z0, float z1, float height, float door_half, float door_height, float thick, Slot wall) {
	const V3 walls[5][2] = {
		{ { -half_x, 0, z0 }, { half_x, height, z0 + thick } },
		{ { -half_x, 0, z0 + thick }, { -half_x + thick, height, z1 - thick } },
		{ { half_x - thick, 0, z0 + thick }, { half_x, height, z1 - thick } },
		{ { -half_x, 0, z1 - thick }, { -door_half, height, z1 } },
		{ { door_half, 0, z1 - thick }, { half_x, height, z1 } },
	};
	for (const auto &w : walls) {
		k.body(w[0], w[1], wall);
	}
	k.body({ -door_half, door_height, z1 - thick }, { door_half, height, z1 }, wall);
}
void mast(Kit &k, float x, float z, float y0, float y1, float foot, float head, int pieces, Slot slot, float thick) {
	const auto at = [&](float t, int corner) {
		const float w = foot + (head - foot) * t;
		return V3{ x + (corner == 1 || corner == 2 ? w : -w), y0 + (y1 - y0) * t, z + (corner >= 2 ? w : -w) };
	};
	for (int c = 0; c < 4; ++c) {
		k.beam(slot, at(0, c), at(1, c), thick);
	}
	for (int i = 0; i < pieces; ++i) {
		k.begin_part();
		for (int c = 0; c < 4; ++c) {
			k.beam(slot, at(float(i) / float(pieces), c), at(float(i + 1) / float(pieces), (c + 1) % 4), thick * 0.55f);
		}
		k.end_part();
	}
	k.far_box(slot, { x - (foot + head) * 0.3f, y0, z - (foot + head) * 0.3f }, { x + (foot + head) * 0.3f, y1, z + (foot + head) * 0.3f }, slot);
}

// ------------------------------------------------------------------ homes

void shack(Kit &k, Kit &r) {
	k.body({ -2, 0, -2.5f }, { 2, 2.3f, 2.5f }, Slot::Wood);
	k.far_box(Slot::Wood, { -2, 0, -2.5f }, { 2, 2.6f, 2.5f });
	k.begin_part();
	k.face(Slot::Roof, { { -2.3f, 2.9f, 2.9f }, { 2.3f, 2.9f, 2.9f }, { 2.3f, 2.25f, -2.8f }, { -2.3f, 2.25f, -2.8f } });
	k.face(Slot::Dark, { { -2.3f, 2.2f, -2.8f }, { 2.3f, 2.2f, -2.8f }, { 2.3f, 2.85f, 2.9f }, { -2.3f, 2.85f, 2.9f } });
	k.face(Slot::Wood, { { -2, 2.3f, 2.5f }, { 2, 2.3f, 2.5f }, { 2, 2.85f, 2.5f }, { -2, 2.85f, 2.5f } });
	k.end_part();
	k.door(Side::Front, 2.5f, 0.9f, 0, 0.9f, 2);
	k.window(Side::Front, 2.5f, -0.8f, 0.9f, 0.8f, 0.9f);
	k.window(Side::Left, -2, 0, 0.9f, 0.8f, 0.9f);
	k.cylinder(Slot::Metal, 1.4f, -1.4f, 2.3f, 3.6f, 0.1f, 0.1f, 6);
	r.heap(0, 0, 1.9f, 2.2f, 0.8f, Slot::Wood);
	r.beam(Slot::Wood, { -1.6f, 0.2f, 1.8f }, { 1.4f, 1.2f, -1 }, 0.2f);
	r.beam(Slot::Wood, { 1.6f, 0.1f, 1.2f }, { -0.8f, 0.9f, -1.9f }, 0.2f);
}
void cottage(Kit &k, Kit &r) {
	const V3 lo{ -4, 0, -3.6f }, hi{ 4, 3, 3.6f };
	k.body(lo, hi);
	k.base(lo, hi);
	k.far_box(Slot::Primary, lo, hi, Slot::Roof, 3, 2.7f);
	gable_roof(k, { -4, 3, -3.6f }, { 4, 6, 3.6f }, true);
	k.door(Side::Front, 3.6f, 0);
	for (const float x : { -2.6f, 2.6f }) {
		k.window(Side::Front, 3.6f, x, 0.9f);
		k.window(Side::Back, -3.6f, x, 0.9f);
	}
	for (const float z : { -1.6f, 1.6f }) {
		k.window(Side::Left, -4, z, 0.9f);
		k.window(Side::Right, 4, z, 0.9f);
	}
	k.window(Side::Left, -4, 0, 3.5f, 0.9f, 1.1f);
	k.window(Side::Right, 4, 0, 3.5f, 0.9f, 1.1f);
	k.box(Slot::Wood, { -1.6f, 0, 3.6f }, { 1.6f, 0.2f, 5.1f });
	k.begin_part();
	k.box(Slot::Roof, { -1.9f, 2.6f, 3.6f }, { 1.9f, 2.8f, 5.4f });
	for (const float x : { -1.5f, 1.5f }) {
		k.box(Slot::Trim, { x - 0.08f, 0.2f, 4.94f }, { x + 0.08f, 2.6f, 5.1f });
	}
	k.end_part();
	k.chimney(2.6f, -0.8f, 4, 6.9f);
	r.ruin(lo, hi, 2.2f);
	r.chimney(2.6f, -0.8f, 0, 4.2f);
}
void house(Kit &k, Kit &r) {
	const V3 lo{ -4.6f, 0, -4 }, hi{ 4.6f, 6, 4 };
	block(k, lo, hi, 2, 3);
	k.base(lo, hi);
	gable_roof(k, { lo.x, 6, lo.z }, { hi.x, 9.2f, hi.z }, true);
	k.door(Side::Front, 4, 0);
	k.window(Side::Left, lo.x, 0, 6.5f, 0.9f, 1.1f);
	k.window(Side::Right, hi.x, 0, 6.5f, 0.9f, 1.1f);
	k.box(Slot::Wood, { lo.x, 0, 4 }, { hi.x, 0.2f, 6 });
	k.begin_part(); // the porch
	k.box(Slot::Roof, { lo.x - 0.2f, 2.8f, 4 }, { hi.x + 0.2f, 3, 6.2f });
	for (const float x : { -4.4f, -1.5f, 1.5f, 4.4f }) {
		k.box(Slot::Trim, { x - 0.1f, 0.2f, 5.8f }, { x + 0.1f, 2.8f, 6 });
	}
	k.end_part();
	k.chimney(3, -1, 7, 10.2f);
	r.ruin(lo, hi, 3.2f);
	r.chimney(3, -1, 0, 5.4f);
}
void row_house(Kit &k, Kit &r) {
	const V3 lo{ -3, 0, -5 }, hi{ 3, 9.4f, 5 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, { hi.x, 10, hi.z }, Slot::Roof, 3.1f, 3);
	k.parapet({ -3, 9.4f, -5 }, { 3, 9.4f, 5 });
	k.door(Side::Front, 5, -1.7f, 0.2f, 1, 2.3f);
	k.box(Slot::Concrete, { -2.5f, 0, 5 }, { -0.9f, 0.2f, 6 });
	k.window(Side::Front, 5, 1.2f, 0.9f);
	for (const float y : { 4.0f, 7.1f }) {
		k.window(Side::Front, 5, -1.7f, y);
		k.window(Side::Front, 5, 1.2f, y);
	}
	for (const float y : { 0.9f, 4.0f, 7.1f }) {
		k.window(Side::Back, -5, -1.4f, y);
		k.window(Side::Back, -5, 1.4f, y);
	}
	k.chimney(-2.4f, -1, 9.4f, 11.3f, 0.9f);
	r.ruin(lo, hi, 4.2f);
}
void apartment_house(Kit &k, Kit &r) {
	const V3 lo{ -9, 0, -7 }, hi{ 9, 16.8f, 7 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, { 9, 4, 7 }, Slot::Roof, 4, 6);
	k.far_box(Slot::Primary, { -9, 4, -7 }, { 9, 17.4f, 7 }, Slot::Roof, 3.2f, 3, 4);
	k.windows({ -9, 4, -7 }, hi, 4, 3.2f);
	k.windows(lo, hi, 1, 4, 3, "blr");
	k.parapet({ -9, 16.8f, -7 }, { 9, 16.8f, 7 });
	k.box(Slot::Trim, { -9.15f, 3.5f, -7.15f }, { 9.15f, 3.85f, 7.15f });
	for (const float x : { -5.9f, 5.9f }) {
		k.window(Side::Front, 7, x, 0.7f, 4.8f, 2.3f);
		k.awning(x - 2.6f, x + 2.6f, 7.1f, 3.3f);
	}
	k.door(Side::Front, 7, 0, 0, 1.6f, 2.6f);
	k.body({ -2, 16.8f, -5 }, { 2, 19.4f, -2 }, Slot::Secondary);
	for (int f = 1; f <= 4; ++f) { // fire stairs
		const float y = 4 + float(f - 1) * 3.2f + 0.1f;
		k.begin_part();
		k.box(Slot::Metal, { 9, y, -2.5f }, { 10.2f, y + 0.08f, 2.5f });
		k.box(Slot::Metal, { 10.14f, y + 0.9f, -2.5f }, { 10.2f, y + 0.97f, 2.5f });
		k.beam(Slot::Metal, { 9.6f, y, 2 }, { 9.6f, y + 3.2f, -2 }, 0.25f);
		k.end_part();
	}
	r.stump(lo, hi, 7.2f);
}
void desert_house(Kit &k, Kit &r) {
	const V3 lo{ -4.5f, 0, -4 }, hi{ 4.5f, 3.6f, 4 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, { 4.5f, 4.1f, 4 }, Slot::Roof, 3.2f, 4.5f);
	k.body({ -4.5f, 3.6f, -4 }, { 0.5f, 6.4f, 1 });
	k.far_box(Slot::Primary, { -4.5f, 3.6f, -4 }, { 0.5f, 6.8f, 1 }, Slot::Roof, 2.8f, 2.5f, 3.6f);
	k.begin_part(); // raised edges of its roofs
	k.box(Slot::Primary, { -4.5f, 3.6f, 3.7f }, { 4.5f, 4.1f, 4 });
	k.box(Slot::Primary, { 4.2f, 3.6f, -4 }, { 4.5f, 4.1f, 3.7f });
	k.box(Slot::Primary, { 0.5f, 3.6f, -4 }, { 4.2f, 4.1f, -3.7f });
	k.end_part();
	k.door(Side::Front, 4, 1.2f, 0, 1.1f, 2.2f);
	for (const float x : { -2.8f, 3.4f }) {
		k.window(Side::Front, 4, x, 1.2f, 0.6f, 0.9f);
		k.window(Side::Back, -4, x, 1.2f, 0.6f, 0.9f);
	}
	k.window(Side::Front, 1, -2, 4.6f, 0.7f, 1);
	k.window(Side::Left, -4.5f, 0, 1.2f, 0.6f, 0.9f);
	k.window(Side::Right, 4.5f, 0, 1.2f, 0.6f, 0.9f);
	for (const float x : { -3.6f, -1.8f, 0.0f, 1.8f, 3.6f }) { // ends of its beams
		k.beam(Slot::Wood, { x, 3.1f, 3.9f }, { x, 3.1f, 4.5f }, 0.2f);
	}
	r.ruin(lo, hi, 2.6f);
}
void desert_block(Kit &k, Kit &r) {
	const V3 lo{ -7, 0, -6 }, hi{ 7, 9.6f, 6 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, { 7, 10.2f, 6 }, Slot::Roof, 3.2f, 3.5f);
	k.windows(lo, hi, 3, 3.2f, 3.5f, "fblr", 0.7f, 1.2f, true);
	k.door(Side::Front, 6, 0, 0, 1.4f, 2.5f);
	k.parapet({ -7, 9.6f, -6 }, { 7, 9.6f, 6 });
	k.body({ -1.5f, 9.6f, -4.5f }, { 2, 12, -1.5f });
	for (const float y : { 3.4f, 6.6f }) { // balconies
		k.begin_part();
		k.box(Slot::Wood, { -3, y, 6 }, { 3, y + 0.15f, 7.2f });
		k.box(Slot::Trim, { -3, y + 0.15f, 7.08f }, { 3, y + 1, 7.2f });
		k.end_part();
	}
	r.ruin(lo, hi, 3.6f);
}
void on_posts(Kit &k, Kit &r, float half_x, float half_z, float floor, float wall, float ridge, bool along_x) {
	const V3 lo{ -half_x, floor, -half_z }, hi{ half_x, floor + wall, half_z };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, hi, Slot::Roof, wall, 3, floor);
	gable_roof(k, { lo.x, hi.y, lo.z }, { hi.x, hi.y + ridge, hi.z }, along_x, 0.9f);
	const int across = std::max(2, int(half_x / 1.8f) + 1);
	for (int i = 0; i < across; ++i) {
		for (const float z : { -half_z + 0.3f, half_z + 1.4f }) {
			const float x = -half_x + 0.3f + (2 * half_x - 0.6f) * float(i) / float(across - 1);
			k.box(Slot::Wood, { x - 0.14f, 0, z - 0.14f }, { x + 0.14f, z > 0 ? floor + wall - 0.1f : floor, z + 0.14f });
		}
	}
	k.box(Slot::Wood, { -half_x, floor - 0.2f, half_z }, { half_x, floor, half_z + 1.7f }); // veranda
	k.box(Slot::Roof, { -half_x - 0.3f, floor + wall - 0.15f, half_z }, { half_x + 0.3f, floor + wall, half_z + 2.1f });
	k.solid(Solid::Box, { -half_x, 0, -half_z }, { half_x, floor, half_z + 1.7f });
	k.solid(Solid::RampDownZ, { -0.8f, 0, half_z + 1.7f }, { 0.8f, floor, half_z + 1.7f + floor * 1.7f });
	const int steps = std::max(3, int(floor / 0.3f));
	k.begin_part();
	for (int i = 0; i < steps; ++i) {
		const float y = floor * float(steps - i) / float(steps) - 0.12f, z = half_z + 1.7f + floor * 1.7f * (float(i) + 0.1f) / float(steps);
		k.box(Slot::Wood, { -0.8f, y - 0.1f, z }, { 0.8f, y, z + 0.4f });
	}
	k.end_part();
	k.door(Side::Front, half_z, 0, floor);
	k.windows(lo, hi, 1, wall, 3, "fblr", 1.1f, 1.1f, true);
	r.heap(0, 0, half_x, half_z, 1.3f, Slot::Wood);
	for (int i = 0; i < 6; ++i) {
		const float x = r.rng.range(-half_x, half_x), z = r.rng.range(-half_z, half_z);
		r.beam(Slot::Wood, { x, 0, z }, { x + r.rng.range(-1.0f, 1.0f), r.rng.range(1.0f, 2.6f), z + r.rng.range(-1.0f, 1.0f) }, 0.26f);
	}
}
void stilt_house(Kit &k, Kit &r) { on_posts(k, r, 4, 3.4f, 1.4f, 2.8f, 2.6f, true); }
void long_house(Kit &k, Kit &r) { on_posts(k, r, 9, 4.2f, 1.2f, 3, 3.4f, true); }

// ------------------------------------------------------------------ towns

void shop(Kit &k, Kit &r, float half_x, float half_z, float height, int storeys) {
	const V3 lo{ -half_x, 0, -half_z }, hi{ half_x, height, half_z };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, { half_x, height + 0.6f, half_z }, Slot::Roof, height / float(storeys), 3);
	k.parapet({ lo.x, height, lo.z }, { hi.x, height, hi.z });
	const float pane = half_x - 1.5f;
	for (const float s : { -1.0f, 1.0f }) {
		k.window(Side::Front, half_z, s * (0.9f + pane * 0.5f), 0.6f, pane, 2.2f);
	}
	k.door(Side::Front, half_z, 0, 0, 1.2f, 2.4f);
	k.sign(Side::Front, half_z, 0, 3.15f, half_x * 1.6f, 0.75f);
	k.awning(-half_x + 0.3f, half_x - 0.3f, half_z + 0.15f, 3.0f);
	for (int f = 1; f < storeys; ++f) {
		k.windows({ lo.x, 0, lo.z }, hi, 1, height, 2.4f, "", 1, 1);
		const int count = std::max(2, int(half_x * 2 / 2.3f));
		for (int i = 0; i < count; ++i) {
			const float x = lo.x + 2 * half_x * (float(i) + 0.5f) / float(count);
			k.window(Side::Front, half_z, x, 1.1f + float(f) * height / float(storeys), 1.1f, 1.6f);
			k.window(Side::Back, -half_z, x, 1.1f + float(f) * height / float(storeys), 1, 1.4f);
		}
	}
	k.door(Side::Back, -half_z, 0);
	r.ruin(lo, hi, 3.6f);
}
void shop_house(Kit &k, Kit &r) {
	shop(k, r, 4.5f, 7, 7.6f, 2);
	k.chimney(3, -3, 7.6f, 9.4f);
}
void desert_shop(Kit &k, Kit &r) {
	shop(k, r, 4.5f, 6, 7, 2);
	for (const float x : { -3.0f, 0.0f, 3.0f }) {
		k.beam(Slot::Wood, { x, 6.5f, 5.9f }, { x, 6.5f, 6.6f }, 0.22f);
	}
}
void corner_building(Kit &k, Kit &r) {
	constexpr float s = 7, h = 11.4f, round = 3.6f;
	std::vector<V3> plan{ { -s, 0, s } };
	for (int i = 0; i <= 6; ++i) { // the rounded corner looks at the crossing
		const float a = kTau * 0.25f * float(i) / 6.0f;
		plan.push_back({ s - round + round * std::sin(a), 0, s - round + round * std::cos(a) });
	}
	plan.push_back({ s, 0, -s });
	plan.push_back({ -s, 0, -s });
	const auto ring = [&](Slot slot, float y0, float y1, float out, Slot top) {
		const float scale = 1 + out / s;
		std::vector<V3> lid;
		k.begin_part();
		for (std::size_t i = 0; i < plan.size(); ++i) {
			const V3 a = plan[i] * scale, b = plan[(i + 1) % plan.size()] * scale;
			k.face(slot, { { a.x, y0, a.z }, { b.x, y0, b.z }, { b.x, y1, b.z }, { a.x, y1, a.z } });
			lid.push_back({ a.x, y1, a.z });
		}
		k.face(top, lid);
		k.end_part();
	};
	ring(Slot::Primary, -kSkirt, h + 0.6f, 0, Slot::Roof);
	ring(Slot::Secondary, -kSkirt, 0.6f, 0.1f, Slot::Secondary);
	ring(Slot::Glass, 0.9f, 3.1f, 0.05f, Slot::Trim);
	ring(Slot::Trim, 3.3f, 3.8f, 0.35f, Slot::Trim);
	ring(Slot::Accent, 3.8f, 4.5f, 0.12f, Slot::Trim);
	for (const float y : { 5.0f, 8.4f }) {
		ring(Slot::Glass, y, y + 1.5f, 0.05f, Slot::Trim);
		ring(Slot::Trim, y - 0.25f, y - 0.05f, 0.14f, Slot::Trim);
		ring(Slot::Trim, y + 1.55f, y + 1.75f, 0.14f, Slot::Trim);
	}
	k.door(Side::Front, s + 0.1f, -4.5f, 0, 1.4f, 2.5f);
	k.sign(Side::Front, s + 0.35f, -1.5f, 3.35f, 6, 0.9f);
	k.box(Slot::Accent, { s - 3.2f, h - 3, s - 0.5f }, { s - 2.6f, h + 4.5f, s + 0.3f }); // the fin
	k.solid(Solid::Box, { -s, 0, -s }, { s, h, s - round });
	k.solid(Solid::Box, { -s, 0, s - round }, { s - round, h, s });
	k.solid(Solid::Cylinder, { s - 2 * round, 0, s - 2 * round }, { s, h, s });
	k.far_box(Slot::Primary, { -s, 0, -s }, { s, h + 0.6f, s }, Slot::Roof, 3.5f, 2);
	r.stump({ -s, 0, -s }, { s, h, s }, 3.9f);
}
void office(Kit &k, Kit &r, int storeys) {
	constexpr float kGround = 5, kStorey = 3.4f;
	k.body({ -12, 0, -10 }, { 12, kGround, 10 }, Slot::Secondary);
	k.far_box(Slot::Secondary, { -12, 0, -10 }, { 12, kGround, 10 }, Slot::Roof, 5, 6);
	k.box(Slot::Trim, { -12.2f, 4.6f, -10.2f }, { 12.2f, 5, 10.2f });
	for (const float x : { -9.0f, -4.6f, 4.6f, 9.0f }) {
		k.window(Side::Front, 10, x, 0.8f, 3.8f, 2.9f);
	}
	k.door(Side::Front, 10, 0, 0, 2.6f, 3);
	const int above = storeys - 1;
	const int low = std::max(1, above / 2), middle = above > 4 ? std::max(1, above * 3 / 10) : above - low;
	const struct {
		float in_x, in_z;
		int storeys;
	} steps[3] = { { 0, 0, low }, { 3, 2.5f, middle }, { 6, 5, above - low - middle } };
	float y = kGround;
	for (const auto &step : steps) { // set back twice, as tall houses of the time are
		if (step.storeys <= 0) {
			continue;
		}
		const float x = 12 - step.in_x, z = 10 - step.in_z, top = y + float(step.storeys) * kStorey;
		k.body({ -x, y, -z }, { x, top, z });
		k.far_box(Slot::Primary, { -x, y, -z }, { x, top + 0.6f, z }, Slot::Roof, kStorey, 2.9f, y);
		for (const Side side : { Side::Front, Side::Back, Side::Left, Side::Right }) {
			const bool along_x = side == Side::Front || side == Side::Back;
			const float half = along_x ? x : z, at = side == Side::Front ? z : side == Side::Back ? -z : side == Side::Left ? -x : x;
			const int bays = int(half * 2 / 2.9f);
			for (int i = 0; i < bays; ++i) { // one tall strip of glass a bay, crossed by the floors
				k.plate(Slot::Glass, side, at, -half + 2 * half * (float(i) + 0.5f) / float(bays), y + 0.6f, 1.35f, top - y - 1, 0.03f);
			}
			for (int f = 0; f < step.storeys; ++f) {
				k.plate(Slot::Primary, side, at, 0, y + float(f) * kStorey + 2.5f, half * 2 - 0.5f, 1.2f, 0.08f);
			}
		}
		y = top;
		k.parapet({ -x, y, -z }, { x, y, z });
	}
	k.body({ -2, y, -2 }, { 2, y + 3, 2 }, Slot::Secondary);
	k.cylinder(Slot::Metal, 0, 0, y + 3, y + 9, 0.12f, 0.12f, 6);
	r.stump({ -12, 0, -10 }, { 12, 0, 10 }, 11.8f);
}
void office_low(Kit &k, Kit &r) { office(k, r, 5); }
void office_high(Kit &k, Kit &r) { office(k, r, 10); }
void office_tower(Kit &k, Kit &r) { office(k, r, 17); }
void town_hall(Kit &k, Kit &r) {
	const V3 lo{ -12, 0, -7 }, hi{ 12, 8.4f, 7 };
	block(k, lo, hi, 2, 4.1f);
	k.base(lo, hi);
	k.hip({ -12, 8.4f, -7 }, { 12, 11.8f, 7 }, 0.6f);
	k.solid(Solid::Box, { -9, 8.4f, -4 }, { 9, 10.8f, 4 });
	k.begin_part(); // the portico
	k.box(Slot::Concrete, { -3.6f, 0, 7 }, { 3.6f, 0.8f, 10.2f });
	for (int i = 1; i <= 3; ++i) {
		k.box(Slot::Concrete, { -3.6f, 0, 10.2f + 0.4f * float(i - 1) }, { 3.6f, 0.8f - 0.2f * float(i), 10.2f + 0.4f * float(i) });
	}
	k.end_part();
	k.solid(Solid::Box, { -3.6f, 0, 7 }, { 3.6f, 0.8f, 10.2f });
	k.solid(Solid::RampDownZ, { -3.6f, 0, 10.2f }, { 3.6f, 0.8f, 11.7f });
	for (const float x : { -3.0f, -1.0f, 1.0f, 3.0f }) {
		k.cylinder(Slot::Trim, x, 9.5f, 0.8f, 5.6f, 0.3f, 0.3f, 8);
		k.solid(Solid::Cylinder, { x - 0.3f, 0.8f, 9.2f }, { x + 0.3f, 5.6f, 9.8f });
	}
	k.box(Slot::Trim, { -3.8f, 5.6f, 7 }, { 3.8f, 6.2f, 10.1f });
	k.gable({ -3.8f, 6.2f, 7 }, { 3.8f, 7.7f, 10.1f }, false, 0.2f);
	k.door(Side::Front, 7, 0, 0.8f, 1.8f, 2.9f);
	k.body({ -2.2f, 8.4f, -2.2f }, { 2.2f, 18, 2.2f });
	k.far_box(Slot::Primary, { -2.2f, 8.4f, -2.2f }, { 2.2f, 18, 2.2f });
	for (const Side side : { Side::Front, Side::Back, Side::Left, Side::Right }) { // its clock
		k.plate(Slot::Lamp, side, side == Side::Front || side == Side::Right ? 2.2f : -2.2f, 0, 15.2f, 1.9f, 1.9f, 0.1f);
	}
	k.box(Slot::Trim, { -2.5f, 17.6f, -2.5f }, { 2.5f, 18, 2.5f });
	k.hip({ -2.2f, 18, -2.2f }, { 2.2f, 21.4f, 2.2f }, 0.3f);
	k.cylinder(Slot::Metal, 0, 0, 21.2f, 25, 0.07f, 0.07f, 6);
	k.box(Slot::Accent, { 0.05f, 23.4f, -0.03f }, { 2, 24.7f, 0.03f });
	r.ruin(lo, hi, 4.6f);
	r.body({ -2.2f, 0, -2.2f }, { 2.2f, 8, 2.2f }, Slot::Primary, Slot::Dark); // its tower's stump stays a landmark
	r.far_box(Slot::Primary, { -2.2f, 0, -2.2f }, { 2.2f, 9, 2.2f }, Slot::Dark);
	r.broken_wall({ -2.2f, 8, 2.2f }, { 2.2f, 8, 2.2f }, 1, 2.4f);
	r.broken_wall({ 2.2f, 8, -2.2f }, { -2.2f, 8, -2.2f }, 3, 1);
}
void bell_tower(Kit &k, Kit &r) {
	const V3 lo{ -4.5f, 0, -10 }, hi{ 4.5f, 6, 6 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, hi, Slot::Roof, 6, 3.5f);
	gable_roof(k, { lo.x, 6, lo.z }, { hi.x, 10.6f, hi.z }, false);
	for (const float z : { -7.0f, -3.5f, 0.0f, 3.5f }) {
		k.window(Side::Left, -4.5f, z, 1.4f, 1, 3);
		k.window(Side::Right, 4.5f, z, 1.4f, 1, 3);
	}
	k.body({ -2.1f, 0, 5.8f }, { 2.1f, 15, 9.8f });
	k.far_box(Slot::Primary, { -2.1f, 0, 5.8f }, { 2.1f, 15, 9.8f });
	k.plate(Slot::Dark, Side::Front, 9.8f, 0, 11.6f, 1.6f, 2.4f);
	k.plate(Slot::Dark, Side::Back, 5.8f, 0, 11.6f, 1.6f, 2.4f);
	k.plate(Slot::Dark, Side::Left, -2.1f, 7.8f, 11.6f, 1.6f, 2.4f);
	k.plate(Slot::Dark, Side::Right, 2.1f, 7.8f, 11.6f, 1.6f, 2.4f);
	k.box(Slot::Trim, { -2.4f, 10.8f, 5.5f }, { 2.4f, 11.1f, 10.1f });
	k.box(Slot::Trim, { -2.4f, 14.7f, 5.5f }, { 2.4f, 15, 10.1f });
	k.hip({ -2.1f, 15, 5.8f }, { 2.1f, 21, 9.8f }, 0.3f);
	k.door(Side::Front, 9.8f, 0, 0, 1.6f, 2.8f);
	k.window(Side::Front, 9.8f, 0, 5, 1, 1.8f);
	r.ruin(lo, hi, 4);
	r.body({ -2.1f, 0, 5.8f }, { 2.1f, 6.5f, 9.8f }, Slot::Primary, Slot::Dark);
	r.far_box(Slot::Primary, { -2.1f, 0, 5.8f }, { 2.1f, 7.6f, 9.8f }, Slot::Dark);
	r.broken_wall({ -2.1f, 6.5f, 9.8f }, { 2.1f, 6.5f, 9.8f }, 1, 3);
}
void hospital(Kit &k, Kit &r) {
	block(k, { -16, 0, -5 }, { 16, 10.6f, 5 }, 3, 3.5f, Slot::Primary, "blr");
	k.windows({ -16, 0, -5 }, { -5, 10.6f, 5 }, 3, 3.5f, 3, "f");
	k.windows({ 5, 0, -5 }, { 16, 10.6f, 5 }, 3, 3.5f, 3, "f");
	k.parapet({ -16, 10.6f, -5 }, { 16, 10.6f, 5 });
	block(k, { -5, 0, 5 }, { 5, 13, 9 }, 3, 3.5f, Slot::Primary, "f");
	k.parapet({ -5, 13, -5 }, { 5, 13, 9 });
	k.body({ -5, 10.6f, -5 }, { 5, 13, 5 });
	k.door(Side::Front, 9, 0, 0, 2.4f, 2.6f);
	k.begin_part();
	k.box(Slot::Trim, { -3, 3, 9 }, { 3, 3.3f, 12 });
	for (const float x : { -2.7f, 2.7f }) {
		k.box(Slot::Trim, { x - 0.15f, 0, 11.7f }, { x + 0.15f, 3, 12 });
	}
	k.end_part();
	k.plate(Slot::Sign, Side::Front, 9, 0, 11, 2.2f, 1.9f, 0.1f); // its cross in the holder's colour
	k.plate(Slot::Accent, Side::Front, 9, 0, 11.7f, 1.5f, 0.5f, 0.16f);
	k.plate(Slot::Accent, Side::Front, 9, 0, 11.2f, 0.5f, 1.5f, 0.16f);
	r.stump({ -16, 0, -5 }, { 16, 0, 5 }, 3.6f);
}
void public_hall(Kit &k, Kit &r) {
	k.body({ -9, 0, -14 }, { 9, 8, 9 });
	k.far_box(Slot::Primary, { -9, 0, -14 }, { 9, 8, 9 }, Slot::Roof, 8, 5);
	gable_roof(k, { -9, 8, -14 }, { 9, 11.4f, 9 }, false);
	k.body({ -10, 0, 9 }, { 10, 11, 13 });
	k.far_box(Slot::Primary, { -10, 0, 9 }, { 10, 11.6f, 13 }, Slot::Roof, 5.5f, 3.3f);
	k.parapet({ -10, 11, 9 }, { 10, 11, 13 });
	for (const float z : { -10.0f, -5.0f, 0.0f, 5.0f }) {
		k.window(Side::Left, -9, z, 2.6f, 1.2f, 3.4f);
		k.window(Side::Right, 9, z, 2.6f, 1.2f, 3.4f);
	}
	for (const float x : { -2.4f, 0.0f, 2.4f }) {
		k.door(Side::Front, 13, x, 0, 1.6f, 2.6f);
	}
	for (const float x : { -7.0f, -4.2f, 4.2f, 7.0f }) {
		k.window(Side::Front, 13, x, 6, 1.2f, 2.6f);
	}
	k.box(Slot::Trim, { -6, 3.4f, 13 }, { 6, 4.3f, 15.5f });
	k.sign(Side::Front, 15.5f, 0, 3.45f, 9, 0.7f);
	k.box(Slot::Accent, { -0.5f, 5.2f, 13 }, { 0.5f, 13, 13.9f });
	r.ruin({ -10, 0, -14 }, { 10, 11, 13 }, 4.8f);
}
void fire_station(Kit &k, Kit &r) {
	const V3 lo{ -7, 0, -7 }, hi{ 7, 7.4f, 7 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, { 7, 8, 7 }, Slot::Roof, 3.7f, 3);
	k.parapet({ -7, 7.4f, -7 }, { 7, 7.4f, 7 });
	for (const float x : { -3.4f, 3.4f }) {
		k.begin_part();
		k.plate(Slot::Trim, Side::Front, 7, x, 0.01f, 4.5f, 4.3f);
		k.plate(Slot::Accent, Side::Front, 7, x, 0.01f, 4, 4, 0.12f);
		k.plate(Slot::Glass, Side::Front, 7, x, 2.5f, 3.5f, 0.7f, 0.16f);
		k.end_part();
	}
	k.windows({ -7, 4.2f, -7 }, { 7, 7.4f, 7 }, 1, 3.2f, 3, "fb");
	k.windows(lo, hi, 2, 3.7f, 3, "lr");
	k.body({ 3.4f, 7.4f, -6.6f }, { 6.6f, 13, -3.4f });
	k.far_box(Slot::Primary, { 3.4f, 7.4f, -6.6f }, { 6.6f, 13, -3.4f });
	k.hip({ 3.4f, 13, -6.6f }, { 6.6f, 14.6f, -3.4f }, 0.3f);
	r.ruin(lo, hi, 4);
}
void filling_station(Kit &k, Kit &r) {
	k.body({ -4, 0, -6 }, { 4, 3.6f, 0 });
	k.far_box(Slot::Primary, { -4, 0, -6 }, { 4, 4, 0 }, Slot::Roof, 3.6f, 4);
	k.parapet({ -4, 3.6f, -6 }, { 4, 3.6f, 0 }, 0.4f);
	k.window(Side::Front, 0, 1.8f, 0.9f, 3.4f, 1.9f);
	k.door(Side::Front, 0, -1.6f);
	k.body({ -5, 3.5f, 0 }, { 5, 3.9f, 8.5f }, Slot::Trim);
	k.far_box(Slot::Trim, { -5, 3.5f, 0 }, { 5, 3.9f, 8.5f });
	k.sign(Side::Front, 8.5f, 0, 3.5f, 6, 0.4f);
	for (const float x : { -3.6f, 3.6f }) {
		k.body({ x - 0.2f, 0, 7.2f }, { x + 0.2f, 3.5f, 7.6f }, Slot::Trim);
	}
	k.box(Slot::Concrete, { -2.6f, 0, 4.6f }, { 2.6f, 0.2f, 6 });
	for (const float x : { -1.6f, 0.0f, 1.6f }) {
		k.begin_part();
		k.box(Slot::Accent, { x - 0.3f, 0.2f, 5.1f }, { x + 0.3f, 1.7f, 5.5f });
		k.cylinder(Slot::Lamp, x, 5.3f, 1.7f, 2.2f, 0.25f, 0.25f, 8);
		k.end_part();
	}
	k.solid(Solid::Box, { -2.6f, 0, 4.6f }, { 2.6f, 1.7f, 6 });
	r.ruin({ -4, 0, -6 }, { 4, 3.6f, 0 }, 2.2f);
	r.box(Slot::Trim, { -4.5f, 0.3f, 1 }, { 4.5f, 0.6f, 7 });
}
void market_hall(Kit &k, Kit &r) {
	for (const float x : { -8.0f, 8.0f }) {
		for (const float z : { -12.0f, -6.0f, 0.0f, 6.0f, 12.0f }) {
			k.body({ x - 0.25f, 0, z - 0.25f }, { x + 0.25f, 5, z + 0.25f }, Slot::Trim);
		}
	}
	gable_roof(k, { -8.6f, 5, -12.6f }, { 8.6f, 8.6f, 12.6f }, false, 0.5f, Slot::Accent);
	k.far_box(Slot::Trim, { -7.5f, 0, -12 }, { 7.5f, 1.2f, 12 }, Slot::Concrete);
	for (const float x : { -4.5f, 4.5f }) {
		for (const float z : { -9.5f, -3.5f, 2.5f, 8.5f }) { // stalls
			k.begin_part();
			k.box(Slot::Wood, { x - 1.4f, 0, z - 1.5f }, { x + 1.4f, 1, z + 1.5f });
			k.box(Slot::Canvas, { x - 1.3f, 1, z - 1.4f }, { x + 1.3f, 1.25f, z - 0.2f });
			k.end_part();
			k.solid(Solid::Box, { x - 1.4f, 0, z - 1.5f }, { x + 1.4f, 1, z + 1.5f });
		}
	}
	r.heap(-1.5f, 1, 6.5f, 8, 1.3f, Slot::Roof);
	r.beam(Slot::Trim, { -8, 0, -12 }, { -7.4f, 3.8f, -11 }, 0.5f);
	r.beam(Slot::Trim, { 8, 0, 6 }, { 7, 2.9f, 6.8f }, 0.5f);
}
void exchange(Kit &k, Kit &r) {
	const V3 lo{ -5, 0, -5 }, hi{ 5, 7.2f, 5 };
	block(k, lo, hi, 2, 3.5f);
	k.parapet({ -5, 7.2f, -5 }, { 5, 7.2f, 5 });
	k.door(Side::Front, 5, 0);
	mast(k, 0, -1, 7.2f, 34, 1.6f, 0.25f, 7, Slot::Metal, 0.16f);
	k.solid(Solid::Box, { -1, 7.2f, -2 }, { 1, 34, 0 });
	k.box(Slot::Lamp, { -0.2f, 34, -1.2f }, { 0.2f, 34.5f, -0.8f });
	r.ruin(lo, hi, 3.4f);
}
void water_tower(Kit &k, Kit &r) {
	for (const float x : { -1.0f, 1.0f }) {
		for (const float z : { -1.0f, 1.0f }) {
			k.beam(Slot::Trim, { x * 3.2f, -0.5f, z * 3.2f }, { x * 2.2f, 13, z * 2.2f }, 0.35f);
		}
	}
	k.box(Slot::Trim, { -2.9f, 5, -2.9f }, { 2.9f, 5.15f, 2.9f });
	k.cylinder(Slot::Metal, 0, 0, 0, 13, 0.4f, 0.4f, 8);
	k.cylinder(Slot::Trim, 0, 0, 12.8f, 13.1f, 3.8f, 3.8f, 16);
	k.cylinder(Slot::Primary, 0, 0, 13.1f, 18.5f, 3.4f, 3.4f, 16);
	k.cylinder(Slot::Roof, 0, 0, 18.5f, 20.6f, 3.7f, 0, 16);
	k.far_box(Slot::Trim, { -2.2f, 0, -2.2f }, { 2.2f, 13, 2.2f });
	k.sign(Side::Front, 3.35f, 0, 14.8f, 3.2f, 1.4f);
	k.solid(Solid::Box, { -3, 0, -3 }, { 3, 13, 3 });
	k.solid(Solid::Cylinder, { -3.5f, 13, -3.5f }, { 3.5f, 19.5f, 3.5f });
	r.beam(Slot::Trim, { -3.2f, -0.5f, -3.2f }, { -2.6f, 6, -2.6f }, 0.35f);
	r.beam(Slot::Trim, { 3.2f, -0.5f, 3.2f }, { 2.6f, 4, 2.6f }, 0.35f);
	r.heap(3, 3, 4.5f, 3.6f, 1.6f, Slot::Primary);
}
void substation(Kit &k, Kit &r) {
	k.box(Slot::Concrete, { -6, 0, -5 }, { 6, 0.12f, 5 });
	for (const float x : { -3.6f, 0.0f, 3.6f }) {
		k.begin_part();
		k.box(Slot::Metal, { x - 1, 0.12f, -1.8f }, { x + 1, 2.4f, 0.6f });
		for (const float d : { -0.5f, 0.5f }) {
			k.cylinder(Slot::Trim, x + d, -0.6f, 2.4f, 3.3f, 0.14f, 0.1f, 6);
		}
		k.end_part();
		k.solid(Solid::Box, { x - 1, 0, -1.8f }, { x + 1, 2.4f, 0.6f });
		k.far_box(Slot::Metal, { x - 1, 0, -1.8f }, { x + 1, 2.6f, 0.6f });
	}
	for (const float x : { -5.4f, 5.4f }) {
		k.beam(Slot::Trim, { x, 0, -3 }, { x, 7, -3 }, 0.3f);
	}
	k.beam(Slot::Trim, { -5.4f, 6.8f, -3 }, { 5.4f, 6.8f, -3 }, 0.3f);
	for (const float x : { -6.0f, 6.0f }) {
		k.beam(Slot::Metal, { x, 1.6f, -5 }, { x, 1.6f, 5 }, 0.06f);
		k.beam(Slot::Metal, { x, 0.9f, -5 }, { x, 0.9f, 5 }, 0.06f);
	}
	r.heap(-1, -0.6f, 4.4f, 2.4f, 1.2f, Slot::Metal);
	r.box(Slot::Dark, { 2.6f, 0, -1.8f }, { 4.6f, 1.8f, 0.6f });
}
void workshop(Kit &k, Kit &r) {
	hall_walls(k, 3, -3, 3, 3.2f, 1.9f, 2.8f, 0.3f, Slot::Wood);
	k.far_box(Slot::Wood, { -3, 0, -3 }, { 3, 3.2f, 3 });
	gable_roof(k, { -3, 3.2f, -3 }, { 3, 4.6f, 3 }, true, 0.3f, Slot::Wood);
	k.sign(Side::Front, 3.32f, 0, 2.85f, 3, 0.35f);
	r.heap(0, 0, 2.8f, 2.8f, 1, Slot::Wood);
}
void motor_pool(Kit &k, Kit &r) {
	k.vault({ -8.8f, 0, -11 }, { 8.8f, 8.8f, 11 }, 12, Slot::Roof, Slot::Count);
	k.begin_part(); // its inside, seen from below
	for (int i = 0; i < 12; ++i) {
		const float a = kTau * 0.5f * float(i) / 12, b = kTau * 0.5f * float(i + 1) / 12;
		const V3 p{ -8.65f * std::cos(a), 8.65f * std::sin(a), 0 }, q{ -8.65f * std::cos(b), 8.65f * std::sin(b), 0 };
		k.face(Slot::Secondary, { { p.x, p.y, 10.6f }, { p.x, p.y, -10.6f }, { q.x, q.y, -10.6f }, { q.x, q.y, 10.6f } });
	}
	k.end_part();
	const auto end = [&](float z, bool front, float door_half, float door_height) { // an end wall, with room for the doors
		k.begin_part();
		for (int i = 0; i < 12; ++i) {
			const float a = kTau * 0.5f * float(i) / 12, b = kTau * 0.5f * float(i + 1) / 12;
			const float x0 = -8.7f * std::cos(a), x1 = -8.7f * std::cos(b), y0 = 8.7f * std::sin(a), y1 = 8.7f * std::sin(b);
			const float foot = door_half > 0 && std::fabs(x0 + x1) * 0.5f < door_half ? door_height : -kSkirt;
			const V3 p[4] = { { x0, foot, z }, { x1, foot, z }, { x1, std::max(y1, foot), z }, { x0, std::max(y0, foot), z } };
			if (front) {
				k.face(Slot::Primary, { p[0], p[1], p[2], p[3] });
				k.face(Slot::Secondary, { V3{ p[1].x, p[1].y, z - 0.1f }, V3{ p[0].x, p[0].y, z - 0.1f }, V3{ p[3].x, p[3].y, z - 0.1f }, V3{ p[2].x, p[2].y, z - 0.1f } });
			} else {
				k.face(Slot::Primary, { p[1], p[0], p[3], p[2] });
				k.face(Slot::Secondary, { V3{ p[0].x, p[0].y, z + 0.1f }, V3{ p[1].x, p[1].y, z + 0.1f }, V3{ p[2].x, p[2].y, z + 0.1f }, V3{ p[3].x, p[3].y, z + 0.1f } });
			}
		}
		k.end_part();
	};
	end(10.7f, true, 6.2f, 6);
	end(-10.7f, false, 0, 0);
	k.far_box(Slot::Primary, { -8, 0, -10.6f }, { 8, 3.9f, 10.6f });
	k.far_box(Slot::Dark, { -6.1f, 0, 10.5f }, { 6.1f, 5.9f, 10.8f });
	for (const float s : { -1.0f, 1.0f }) { // the door leaves, slid aside
		k.body({ s * 9.2f - 3, 0, 11.2f }, { s * 9.2f + 3, 6.2f, 11.5f }, Slot::Accent);
		k.far_box(Slot::Accent, { s * 9.2f - 3, 0, 11.2f }, { s * 9.2f + 3, 6.2f, 11.5f });
		k.solid(Solid::Box, { s > 0 ? 8.2f : -8.8f, 0, -11 }, { s > 0 ? 8.8f : -8.2f, 4, 11 });
	}
	k.box(Slot::Trim, { -12.2f, 6.2f, 11.1f }, { 12.2f, 6.5f, 11.6f });
	k.sign(Side::Front, 11.1f, 0, 6.7f, 6, 1);
	k.solid(Solid::Box, { -8.2f, 0, -11 }, { 8.2f, 7.4f, -10.6f });
	k.solid(Solid::Box, { -8.2f, 0, 10.6f }, { -6, 6, 11 });
	k.solid(Solid::Box, { 6, 0, 10.6f }, { 8.2f, 6, 11 });
	k.solid(Solid::Box, { -6.5f, 6, 10.6f }, { 6.5f, 7.4f, 11 });
	// Its curve: a flat piece on top and a slope to each side, thick enough that nothing falls through.
	k.solid(Solid::RoofZ, { -8.8f, 7.2f, -11 }, { 8.8f, 9, 11 });
	r.heap(1, 1, 6, 7.5f, 1.5f, Slot::Roof);
	for (const float z : { -10.0f, -5.0f, 0.0f, 5.0f, 10.0f }) { // bent ribs
		r.beam(Slot::Metal, { -8.6f, -0.5f, z }, { -6.5f, 5, z - 0.6f }, 0.3f);
		r.beam(Slot::Metal, { 8.6f, -0.5f, z }, { 7.4f, 3.2f, z + 0.5f }, 0.3f);
	}
	r.broken_wall({ 8.6f, 0, -10.8f }, { -8.6f, 0, -10.8f }, 2, 1.2f);
	r.solid(Solid::Box, { -8.6f, 0, -11 }, { 8.6f, 1.4f, -10.5f });
}
void rural_hangar(Kit &k, Kit &r) {
	hall_walls(k, 10, -8, 8, 6.6f, 7.5f, 6, 0.4f, Slot::Accent);
	k.far_box(Slot::Accent, { -10, 0, -8 }, { 10, 6.6f, 8 });
	k.far_box(Slot::Dark, { -7.5f, 0, 7.9f }, { 7.5f, 6, 8.1f });
	gable_roof(k, { -10, 6.6f, -8 }, { 10, 9.8f, 8 }, false, 0.5f, Slot::Accent);
	for (const float s : { -1.0f, 1.0f }) {
		k.body({ s * 9.6f - 1.9f, 0, 8.3f }, { s * 9.6f + 1.9f, 6.2f, 8.6f }, Slot::Secondary);
	}
	k.box(Slot::Trim, { -11.6f, 6.2f, 8.2f }, { 11.6f, 6.5f, 8.7f });
	k.sign(Side::Front, 8.02f, 0, 7.1f, 4, 1);
	for (const float z : { -5.0f, 0.0f, 4.5f }) {
		k.window(Side::Left, -10, z, 1.9f, 1.5f, 1.2f);
		k.window(Side::Right, 10, z, 1.9f, 1.5f, 1.2f);
	}
	r.ruin({ -10, 0, -8 }, { 10, 6.6f, 8 }, 2.6f);
}
void hangar(Kit &k, Kit &r) {
	hall_walls(k, 21, -18, 18, 10, 17, 9, 0.5f, Slot::Secondary);
	k.far_box(Slot::Secondary, { -21, 0, -18 }, { 21, 10, 18 }, Slot::Roof, 10, 6);
	k.far_box(Slot::Dark, { -17, 0, 17.9f }, { 17, 9, 18.1f });
	k.vault({ -21.3f, 10, -18.5f }, { 21.3f, 15, 18.5f }, 10, Slot::Roof, Slot::Secondary);
	k.begin_part();
	for (int i = 0; i < 10; ++i) {
		const float a = kTau * 0.5f * float(i) / 10, b = kTau * 0.5f * float(i + 1) / 10;
		const V3 p{ -21 * std::cos(a), 9.85f + 5 * std::sin(a), 0 }, q{ -21 * std::cos(b), 9.85f + 5 * std::sin(b), 0 };
		k.face(Slot::Secondary, { { p.x, p.y, 18 }, { p.x, p.y, -18 }, { q.x, q.y, -18 }, { q.x, q.y, 18 } });
	}
	k.end_part();
	k.solid(Solid::RoofZ, { -21, 10, -18 }, { 21, 15, 18 });
	for (const float s : { -1.0f, 1.0f }) {
		k.body({ s * 19.4f - 2.6f, 0, 18.4f }, { s * 19.4f + 2.6f, 9, 18.8f }, Slot::Accent);
		for (const float z : { -12.0f, -4.0f, 4.0f, 12.0f }) {
			k.window(s < 0 ? Side::Left : Side::Right, s * 21, z, 4.6f, 3.6f, 2.4f);
		}
	}
	k.box(Slot::Trim, { -23, 9, 18.3f }, { 23, 9.5f, 18.9f });
	k.sign(Side::Front, 18.3f, 0, 11.2f, 9, 1.5f);
	r.ruin({ -21, 0, -18 }, { 21, 10, 18 }, 4.4f);
}

// ------------------------------------------------------------------ industry and farms

void works_hall(Kit &k, Kit &r) {
	const V3 lo{ -12, 0, -9 }, hi{ 12, 6.4f, 9 };
	k.body(lo, hi, Slot::Secondary);
	k.far_box(Slot::Secondary, lo, hi, Slot::Roof, 6.4f, 4);
	for (int i = 0; i < 3; ++i) { // a sawtooth roof, glass on its steep side
		const float a = -12 + 8 * float(i), b = a + 7.6f;
		k.begin_part();
		k.face(Slot::Roof, { { a, 6.4f, 9.2f }, { b, 9.6f, 9.2f }, { b, 9.6f, -9.2f }, { a, 6.4f, -9.2f } });
		k.face(Slot::Glass, { { b, 6.4f, 9 }, { b, 6.4f, -9 }, { b, 9.5f, -9 }, { b, 9.5f, 9 } });
		k.face(Slot::Secondary, { { a, 6.4f, 9 }, { b, 6.4f, 9 }, { b, 9.5f, 9 } });
		k.face(Slot::Secondary, { { b, 6.4f, -9 }, { a, 6.4f, -9 }, { b, 9.5f, -9 } });
		k.end_part();
		k.far_box(Slot::Roof, { a + 3, 6.4f, -9 }, { b, 8.8f, 9 }, Slot::Roof);
		k.window(Side::Front, 9, a + 4, 1.5f, 6, 3.5f);
		k.window(Side::Back, -9, a + 4, 1.5f, 6, 3.5f);
	}
	k.solid(Solid::Box, { -12, 6.4f, -9 }, { 12, 8.4f, 9 });
	k.plate(Slot::Accent, Side::Right, 12, 0, 0.01f, 4.4f, 4.6f, 0.1f);
	k.sign(Side::Front, 9, 0, 5.4f, 8, 0.8f);
	k.cylinder(Slot::Secondary, -14.5f, -5, 0, 22, 1.2f, 0.85f, 12, Slot::Dark);
	k.solid(Solid::Cylinder, { -15.7f, 0, -6.2f }, { -13.3f, 22, -3.8f });
	r.ruin(lo, hi, 3.6f);
}
void warehouse(Kit &k, Kit &r) {
	const V3 lo{ -7.5f, 0, -14 }, hi{ 7.5f, 5.6f, 14 };
	k.body(lo, hi);
	k.far_box(Slot::Primary, lo, hi, Slot::Roof);
	gable_roof(k, { lo.x, 5.6f, lo.z }, { hi.x, 8.6f, hi.z }, false, 0.5f);
	for (const float s : { -1.0f, 1.0f }) {
		for (const float z : { -9.0f, 0.0f, 9.0f }) {
			k.plate(Slot::Accent, s < 0 ? Side::Left : Side::Right, s * 7.5f, z, 1, 3.2f, 3.2f, 0.1f);
		}
		k.box(Slot::Concrete, { s * 8.3f - 0.8f, 0, -13 }, { s * 8.3f + 0.8f, 1, 13 });
		k.box(Slot::Roof, { s * 8.5f - 1, 4.4f, -13 }, { s * 8.5f + 1, 4.55f, 13 });
	}
	k.solid(Solid::Box, { -9.1f, 0, -13 }, { 9.1f, 1, 13 });
	k.plate(Slot::Accent, Side::Front, 14, 0, 0.01f, 4, 4.2f, 0.1f);
	k.sign(Side::Front, 14, 0, 4.7f, 6, 0.8f);
	r.ruin(lo, hi, 3);
}
void chimney_stack(Kit &k, Kit &r) {
	k.cylinder(Slot::Secondary, 0, 0, 0, 40, 2, 1.2f, 14, Slot::Dark);
	k.cylinder(Slot::Trim, 0, 0, 37, 37.8f, 1.4f, 1.4f, 14);
	k.box(Slot::Secondary, { -2.4f, 0, -2.4f }, { 2.4f, 3, 2.4f });
	k.solid(Solid::Cylinder, { -1.9f, 0, -1.9f }, { 1.9f, 40, 1.9f });
	r.cylinder(Slot::Secondary, 0, 0, 0, 7, 2, 1.85f, 14, Slot::Dark);
	r.solid(Solid::Cylinder, { -1.9f, 0, -1.9f }, { 1.9f, 7, 1.9f });
	r.heap(4, 2, 5, 3.4f, 1.5f);
}
void storage_tank(Kit &k, Kit &r) {
	k.cylinder(Slot::Primary, 0, 0, 0, 10, 7, 7, 20, Slot::Roof);
	k.cylinder(Slot::Trim, 0, 0, 9.7f, 10.1f, 7.15f, 7.15f, 20, Slot::Roof);
	k.box(Slot::Metal, { -0.4f, 0, 7 }, { 0.4f, 10, 7.4f });
	k.solid(Solid::Cylinder, { -7, 0, -7 }, { 7, 10.2f, 7 });
	r.heap(0, 0, 6.4f, 6.4f, 1.3f, Slot::Metal);
	for (int i = 0; i < 9; ++i) { // its torn wall
		const float a = kTau * float(i) / 14, b = kTau * float(i + 1) / 14;
		r.broken_wall({ 7 * std::sin(a), 0, 7 * std::cos(a) }, { 7 * std::sin(b), 0, 7 * std::cos(b) }, 1.5f + float(i % 4), 1.5f + float((i + 1) % 4), Slot::Secondary, 0.1f);
	}
}
void power_station(Kit &k, Kit &r) {
	k.body({ -19, 0, -8 }, { 1, 18, 8 }, Slot::Secondary);
	k.far_box(Slot::Secondary, { -19, 0, -8 }, { 1, 18.6f, 8 }, Slot::Roof, 18, 5);
	k.parapet({ -19, 18, -8 }, { 1, 18, 8 });
	for (const float x : { -16.5f, -11.5f, -6.5f, -1.5f }) {
		k.window(Side::Front, 8, x, 3, 2.4f, 12);
	}
	k.body({ 1, 0, -8 }, { 19, 10, 8 });
	k.far_box(Slot::Primary, { 1, 0, -8 }, { 19, 10, 8 }, Slot::Roof, 10, 3.6f);
	gable_roof(k, { 1, 10, -8 }, { 19, 12.6f, 8 }, true, 0.3f);
	for (const float x : { 3.6f, 7.2f, 10.8f, 14.4f }) {
		k.window(Side::Front, 8, x, 2.4f, 2, 5.5f);
	}
	k.door(Side::Front, 8, 17.3f, 0, 2.6f, 4);
	for (const float x : { -14.0f, -4.0f }) {
		k.cylinder(Slot::Secondary, x, -12, 0, 44, 2.2f, 1.5f, 14, Slot::Dark);
		k.cylinder(Slot::Trim, x, -12, 40, 41, 1.75f, 1.75f, 14);
		k.solid(Solid::Cylinder, { x - 2, 0, -14 }, { x + 2, 44, -10 });
	}
	r.ruin({ -19, 0, -8 }, { 19, 10, 8 }, 5.4f);
	for (const auto &[x, y] : { std::pair(-14.0f, 9.0f), std::pair(-4.0f, 15.0f) }) {
		r.cylinder(Slot::Secondary, x, -12, 0, y, 2.2f, 2, 14, Slot::Dark);
		r.solid(Solid::Cylinder, { x - 2, 0, -14 }, { x + 2, y, -10 });
	}
}
void blast_furnace(Kit &k, Kit &r) {
	k.body({ -8, 0, -8 }, { 8, 1, 8 }, Slot::Concrete, Slot::Concrete);
	k.cylinder(Slot::Secondary, 0, 0, 1, 8, 4.6f, 4.6f, 16);
	k.cylinder(Slot::Metal, 0, 0, 8, 20, 4.6f, 2.6f, 16);
	k.cylinder(Slot::Metal, 0, 0, 20, 25, 2.6f, 2.2f, 16, Slot::Lamp);
	k.box(Slot::Trim, { -5.6f, 8, -5.6f }, { 5.6f, 8.25f, 5.6f });
	for (const float x : { -1.0f, 1.0f }) {
		for (const float z : { -1.0f, 1.0f }) {
			k.beam(Slot::Trim, { x * 5.4f, 1, z * 5.4f }, { x * 3.4f, 26, z * 3.4f }, 0.45f);
		}
	}
	for (const float z : { -5.0f, 0.0f, 5.0f }) { // its stoves
		k.cylinder(Slot::Metal, -11, z, 0, 17, 2, 2, 12, Slot::Roof);
		k.solid(Solid::Cylinder, { -13, 0, z - 2 }, { -9, 17, z + 2 });
	}
	k.beam(Slot::Metal, { 0, 26, 0 }, { -11, 18, 0 }, 1.3f);
	k.beam(Slot::Trim, { 14, -0.5f, 0 }, { 2, 27, 0 }, 2);
	k.solid(Solid::Cylinder, { -5.2f, 1, -5.2f }, { 5.2f, 9, 5.2f });
	k.solid(Solid::Cylinder, { -3.4f, 9, -3.4f }, { 3.4f, 26, 3.4f });
	r.body({ -8, 0, -8 }, { 8, 1, 8 }, Slot::Concrete, Slot::Concrete);
	r.cylinder(Slot::Secondary, 0, 0, 1, 8, 4.6f, 4.5f, 16, Slot::Dark);
	r.solid(Solid::Cylinder, { -5, 0, -5 }, { 5, 8.4f, 5 });
	r.cylinder(Slot::Metal, -11, 5, 0, 9, 2, 2, 12, Slot::Dark);
	r.solid(Solid::Cylinder, { -13, 0, 3 }, { -9, 9, 7 });
	r.heap(3, 7, 6.5f, 4, 2.2f, Slot::Metal);
}
void refinery_columns(Kit &k, Kit &r) {
	k.box(Slot::Concrete, { -7, 0, -5 }, { 7, 0.15f, 5 });
	for (const auto &[x, z, top, radius] : { std::array<float, 4>{ -4, -1, 24, 1.3f }, { -0.4f, -2, 18, 1 }, { 2.4f, -2, 14, 1.6f }, { 5, 1, 6, 1.4f } }) {
		k.cylinder(Slot::Metal, x, z, 0.15f, top, radius, radius, 12, Slot::Trim);
		k.solid(Solid::Cylinder, { x - radius, 0, z - radius }, { x + radius, top, z + radius });
	}
	for (const float y : { 8.0f, 14.0f, 20.0f }) {
		k.box(Slot::Trim, { -5.6f, y, -2.6f }, { -2.4f, y + 0.15f, 0.6f });
	}
	k.begin_part();
	for (const float y : { 3.5f, 4.2f, 4.9f }) {
		k.beam(Slot::Accent, { -6.5f, y, 3 }, { 6.5f, y, 3 }, 0.3f);
	}
	for (const float x : { -6.0f, 0.0f, 6.0f }) {
		k.box(Slot::Trim, { x - 0.12f, 0, 2.8f }, { x + 0.12f, 5.2f, 3.2f });
	}
	k.end_part();
	k.solid(Solid::Box, { -6.5f, 3.2f, 2.7f }, { 6.5f, 5.2f, 3.3f });
	k.beam(Slot::Metal, { -4, 23, -1 }, { 2.4f, 15, -2 }, 0.4f);
	k.beam(Slot::Metal, { 5, 6, 1 }, { 2.4f, 12, -2 }, 0.35f);
	k.cylinder(Slot::Metal, 6, -4, 0, 20, 0.25f, 0.25f, 8);
	k.cylinder(Slot::Lamp, 6, -4, 20, 22, 0.1f, 0.5f, 6); // the flare
	r.box(Slot::Concrete, { -7, 0, -5 }, { 7, 0.15f, 5 });
	r.cylinder(Slot::Dark, -4, -1, 0.15f, 7, 1.3f, 1.2f, 12);
	r.solid(Solid::Cylinder, { -5.3f, 0, -2.3f }, { -2.7f, 7, 0.3f });
	r.beam(Slot::Metal, { -2, 1.1f, -2 }, { 9, 1.1f, 3.5f }, 2);
	r.heap(2, -1, 4.5f, 3.4f, 1.5f, Slot::Metal);
}
void mine_headframe(Kit &k, Kit &r) {
	for (const float x : { -1.0f, 1.0f }) {
		for (const float z : { -1.0f, 1.0f }) {
			k.beam(Slot::Trim, { x * 3, -0.5f, z * 3 }, { x * 1.8f, 22, z * 1.8f }, 0.5f);
		}
		k.beam(Slot::Trim, { x * 2.4f, 22, 1.8f }, { x * 2.4f, -0.5f, 14 }, 0.5f);
		k.begin_part(); // a winding wheel
		for (int i = 0; i < 12; ++i) {
			const float a = kTau * float(i) / 12, b = kTau * float(i + 1) / 12;
			k.beam(Slot::Accent, { x, 24 + 2.2f * std::sin(a), 2.2f * std::cos(a) }, { x, 24 + 2.2f * std::sin(b), 2.2f * std::cos(b) }, 0.25f);
		}
		k.beam(Slot::Accent, { x, 21.9f, 0 }, { x, 26.1f, 0 }, 0.15f);
		k.beam(Slot::Accent, { x, 24, -2.1f }, { x, 24, 2.1f }, 0.15f);
		k.end_part();
	}
	for (const float y : { 7.0f, 14.0f, 21.5f }) {
		k.box(Slot::Trim, { -3, y, -3 }, { 3, y + 0.25f, 3 });
	}
	k.far_box(Slot::Trim, { -2, 5, -2 }, { 2, 25, 2 }, Slot::Trim);
	block(k, { -3.6f, 0, -3.6f }, { 3.6f, 5, 3.6f }, 1, 5, Slot::Primary, "lr");
	k.solid(Solid::Box, { -2.2f, 5, -2.2f }, { 2.2f, 22, 2.2f });
	block(k, { -5, 0, 14 }, { 5, 5.4f, 23 }, 1, 5.4f);
	gable_roof(k, { -5, 5.4f, 14 }, { 5, 7.8f, 23 }, false);
	k.door(Side::Front, 23, 0);
	r.heap(0, 0, 4.5f, 4.5f, 1.8f, Slot::Metal);
	r.beam(Slot::Trim, { -3, -0.5f, 3 }, { -2.4f, 8, 2.4f }, 0.5f);
	r.beam(Slot::Trim, { 3, 0, -3 }, { 8, 1, 3 }, 0.5f);
	r.ruin({ -5, 0, 14 }, { 5, 5.4f, 23 }, 2.6f);
}
void oil_derrick(Kit &k, Kit &r) {
	mast(k, 0, 0, 0.4f, 26, 3.6f, 0.7f, 6, Slot::Trim, 0.3f);
	k.box(Slot::Wood, { -4, 0, -4 }, { 4, 0.6f, 4 });
	k.solid(Solid::Box, { -3.9f, 0, -3.9f }, { 3.9f, 0.6f, 3.9f });
	k.solid(Solid::Box, { -2.2f, 0.6f, -2.2f }, { 2.2f, 13, 2.2f });
	k.solid(Solid::Box, { -1, 13, -1 }, { 1, 26, 1 });
	k.body({ 4, 0, -2.5f }, { 9, 3, 2.5f });
	k.far_box(Slot::Primary, { 4, 0, -2.5f }, { 9, 3.2f, 2.5f });
	k.box(Slot::Roof, { 3.8f, 3, -2.8f }, { 9.2f, 3.2f, 2.8f });
	k.box(Slot::Accent, { -1, 26, -1 }, { 1, 26.8f, 1 });
	r.beam(Slot::Trim, { -3.4f, -0.5f, 3.4f }, { -2.6f, 6, 2.6f }, 0.3f);
	r.beam(Slot::Trim, { 3.4f, 0, -3 }, { -9, 1.4f, -8 }, 0.3f);
	r.beam(Slot::Trim, { 3.4f, 0, 3 }, { -9, 0.8f, -4 }, 0.3f);
	r.heap(5, 0, 3.4f, 2.8f, 1.1f);
}
void barn(Kit &k, Kit &r) {
	const V3 lo{ -6, 0, -9 }, hi{ 6, 4.4f, 9 };
	k.body(lo, hi, Slot::Accent);
	k.far_box(Slot::Accent, lo, hi);
	for (const float s : { -1.0f, 1.0f }) { // a roof in two slopes
		for (const auto &[x0, y0, x1, y1] : { std::array<float, 4>{ 6.4f, 4, 3.6f, 7.4f }, { 3.6f, 7.4f, 0, 9.2f } }) {
			std::vector<V3> slope{ { s * x0, y0, 9.5f }, { s * x0, y0, -9.5f }, { s * x1, y1, -9.5f }, { s * x1, y1, 9.5f } };
			if (s < 0) {
				std::swap(slope[0], slope[1]);
				std::swap(slope[2], slope[3]);
			}
			k.face(Slot::Roof, slope);
		}
	}
	k.face(Slot::Accent, { { -6, 4.4f, 9 }, { 6, 4.4f, 9 }, { 3.6f, 7.3f, 9 }, { 0, 9.1f, 9 }, { -3.6f, 7.3f, 9 } });
	k.face(Slot::Accent, { { 6, 4.4f, -9 }, { -6, 4.4f, -9 }, { -3.6f, 7.3f, -9 }, { 0, 9.1f, -9 }, { 3.6f, 7.3f, -9 } });
	k.far_gable({ -6.3f, 4.2f, -9.3f }, { 6.3f, 9.2f, 9.3f }, false, Slot::Roof, Slot::Accent);
	k.solid(Solid::RoofZ, { -6, 4.4f, -9 }, { 6, 9, 9 });
	k.plate(Slot::Trim, Side::Front, 9, 0, 0.01f, 4.6f, 4.3f, 0.05f);
	k.plate(Slot::Wood, Side::Front, 9, 0, 0.01f, 4.2f, 4.1f, 0.1f);
	k.plate(Slot::Dark, Side::Front, 9, 0, 5.6f, 1.4f, 1.6f, 0.06f);
	for (const float z : { -6.0f, -2.0f, 2.0f, 6.0f }) {
		k.window(Side::Left, -6, z, 1.6f, 0.9f, 0.9f);
		k.window(Side::Right, 6, z, 1.6f, 0.9f, 0.9f);
	}
	r.ruin(lo, hi, 2.2f);
}
void silo(Kit &k, Kit &r) {
	for (const float x : { -3.1f, 3.1f }) {
		k.cylinder(Slot::Concrete, x, 0, 0, 15, 3, 3, 16);
		k.cylinder(Slot::Roof, x, 0, 15, 16.6f, 3.15f, 0.4f, 16);
		k.solid(Solid::Cylinder, { x - 3, 0, -3 }, { x + 3, 16, 3 });
	}
	k.box(Slot::Trim, { -2, 15.6f, -1 }, { 2, 18, 1 });
	k.box(Slot::Secondary, { -1.2f, 0, 1.6f }, { 1.2f, 16, 3.6f });
	r.cylinder(Slot::Concrete, -3.1f, 0, 0, 5, 3, 2.9f, 16, Slot::Dark);
	r.solid(Solid::Cylinder, { -6.1f, 0, -3 }, { -0.1f, 5, 3 });
	r.heap(4, 1, 4.4f, 4, 1.7f, Slot::Concrete);
}

// ------------------------------------------------------------------ coast

void harbor_crane(Kit &k, Kit &r) {
	for (const float x : { -1.0f, 1.0f }) {
		for (const float z : { -1.0f, 1.0f }) {
			k.beam(Slot::Accent, { x * 4.5f, -0.5f, z * 4 }, { x * 3, 13, z * 2.6f }, 0.6f);
		}
	}
	for (const float z : { -3.9f, 3.9f }) {
		k.box(Slot::Accent, { -4.4f, 4.4f, z - 0.3f }, { 4.4f, 5, z + 0.3f });
	}
	k.box(Slot::Trim, { -3.6f, 13, -3.4f }, { 3.6f, 14, 3.4f });
	k.box(Slot::Primary, { -2, 14, -3.6f }, { 2, 17.4f, 1.4f });
	k.plate(Slot::Glass, Side::Front, 1.4f, 0, 15, 3, 1.6f);
	k.beam(Slot::Accent, { 0, 15, 1 }, { 0, 29, 20 }, 1);
	k.beam(Slot::Metal, { 0, 17.4f, -3 }, { 0, 29, 20 }, 0.15f);
	k.beam(Slot::Metal, { 0, 29, 20 }, { 0, 6, 20 }, 0.1f);
	k.box(Slot::Metal, { -0.3f, 5.2f, 19.7f }, { 0.3f, 6, 20.3f });
	k.far_box(Slot::Accent, { -3.4f, 0, -3 }, { 3.4f, 17, 3 }, Slot::Accent);
	for (const float s : { -1.0f, 1.0f }) {
		k.solid(Solid::Box, { s > 0 ? 3.6f : -4.8f, 0, -4.2f }, { s > 0 ? 4.8f : -3.6f, 13, 4.2f });
	}
	k.solid(Solid::Box, { -3.6f, 13, -3.6f }, { 3.6f, 17.4f, 3.4f });
	r.beam(Slot::Accent, { -4.5f, -0.5f, -4 }, { -3.4f, 8, -3 }, 0.6f);
	r.beam(Slot::Accent, { 1, 1.4f, 0 }, { 5, 0.6f, 16 }, 1);
	r.heap(0, 1, 4.5f, 4, 1.8f, Slot::Metal);
}
void lighthouse(Kit &k, Kit &r) {
	k.cylinder(Slot::Trim, 0, 0, 0, 1.2f, 3.6f, 3.6f, 16);
	k.cylinder(Slot::Sign, 0, 0, 1.2f, 19, 2.9f, 1.9f, 16);
	k.cylinder(Slot::Accent, 0, 0, 7, 11, 2.64f, 2.4f, 16);
	k.cylinder(Slot::Trim, 0, 0, 19, 19.4f, 2.9f, 2.9f, 16);
	k.cylinder(Slot::Lamp, 0, 0, 19.4f, 22, 1.4f, 1.4f, 10);
	k.cylinder(Slot::Roof, 0, 0, 22, 23.8f, 1.8f, 0, 10);
	k.door(Side::Front, 2.85f, 0, 1.2f);
	k.solid(Solid::Cylinder, { -3.6f, 0, -3.6f }, { 3.6f, 1.2f, 3.6f });
	k.solid(Solid::Cylinder, { -2.6f, 1.2f, -2.6f }, { 2.6f, 19.4f, 2.6f });
	k.solid(Solid::Cylinder, { -1.5f, 19.4f, -1.5f }, { 1.5f, 23, 1.5f });
	r.cylinder(Slot::Trim, 0, 0, 0, 1.2f, 3.6f, 3.6f, 16);
	r.cylinder(Slot::Sign, 0, 0, 1.2f, 6.5f, 2.9f, 2.6f, 16, Slot::Dark);
	r.solid(Solid::Cylinder, { -2.8f, 0, -2.8f }, { 2.8f, 6.5f, 2.8f });
	r.heap(3.6f, 2, 4, 3.4f, 1.6f, Slot::Sign);
}
// A wooden jetty out over the water, along z; its deck is its floor.
void jetty(Kit &k, Kit &r) {
	k.box(Slot::Wood, { -1.6f, -0.3f, -12 }, { 1.6f, 0, 12 });
	for (float z = -11; z < 12; z += 5.5f) {
		for (const float x : { -1.5f, 1.5f }) {
			k.box(Slot::Wood, { x - 0.16f, -5, z - 0.16f }, { x + 0.16f, 0.9f, z + 0.16f });
		}
	}
	k.solid(Solid::Box, { -1.6f, -0.45f, -12 }, { 1.6f, 0, 12 });
	k.far_box(Slot::Wood, { -1.6f, -0.5f, -12 }, { 1.6f, 0.01f, 12 }, Slot::Wood);
	(void)r;
}

// ------------------------------------------------------------------ war

void control_tower(Kit &k, Kit &r) {
	const V3 lo{ -4.5f, 0, -4 }, hi{ 4.5f, 6.4f, 4 };
	block(k, lo, hi, 2, 3.2f);
	k.parapet({ -4.5f, 6.4f, -4 }, { 4.5f, 6.4f, 4 });
	k.door(Side::Front, 4, 0);
	k.body({ -2.8f, 6.4f, -2.6f }, { 2.8f, 8, 2.6f });
	k.body({ -3.2f, 8, -3 }, { 3.2f, 10, 3 }, Slot::Glass);
	k.box(Slot::Roof, { -3.8f, 10, -3.6f }, { 3.8f, 10.35f, 3.6f });
	k.far_box(Slot::Glass, { -3.2f, 6.4f, -3 }, { 3.2f, 10.3f, 3 });
	k.cylinder(Slot::Metal, 1, -1, 10.3f, 14, 0.07f, 0.07f, 6);
	r.ruin(lo, hi, 3.4f);
}
void lookout(Kit &k, Kit &r) {
	for (const float x : { -1.0f, 1.0f }) {
		for (const float z : { -1.0f, 1.0f }) {
			k.beam(Slot::Wood, { x * 1.9f, -0.6f, z * 1.9f }, { x * 1.3f, 9, z * 1.3f }, 0.24f);
		}
	}
	k.beam(Slot::Wood, { -1.8f, 0.5f, 1.8f }, { 1.5f, 6, 1.5f }, 0.14f);
	k.beam(Slot::Wood, { 1.8f, 0.5f, -1.8f }, { -1.5f, 6, -1.5f }, 0.14f);
	k.box(Slot::Wood, { -1.7f, 6, -1.7f }, { 1.7f, 6.15f, 1.7f });
	for (const float s : { -1.7f, 1.58f }) {
		k.box(Slot::Canvas, { -1.7f, 6.15f, s }, { 1.7f, 7.1f, s + 0.12f });
		k.box(Slot::Canvas, { s, 6.15f, -1.58f }, { s + 0.12f, 7.1f, 1.58f });
	}
	k.hip({ -1.8f, 8.6f, -1.8f }, { 1.8f, 9.8f, 1.8f }, 0.2f);
	k.far_box(Slot::Wood, { -1.2f, 0, -1.2f }, { 1.2f, 8.6f, 1.2f });
	k.beam(Slot::Metal, { 0, 0.1f, 2.1f }, { 0, 6.3f, 1.75f }, 0.3f); // its ladder
	k.solid(Solid::Box, { -1.7f, 0, -1.7f }, { 1.7f, 7.1f, 1.7f });
	k.solid(Solid::Box, { -1.8f, 8.6f, -1.8f }, { 1.8f, 9.4f, 1.8f });
	r.heap(0, 0, 2.2f, 2.2f, 0.7f, Slot::Wood);
	r.beam(Slot::Wood, { -1.9f, -0.5f, 1.9f }, { -1.5f, 2.2f, 1.6f }, 0.24f);
}
void barracks(Kit &k, Kit &r) { // a round hut of sheet iron
	k.vault({ -3.6f, 0, -7 }, { 3.6f, 3.6f, 7 }, 8, Slot::Canvas, Slot::Wood);
	k.door(Side::Front, 6.7f, 0);
	for (const float x : { -1.9f, 1.9f }) {
		k.window(Side::Front, 6.7f, x, 1.1f, 0.8f, 0.9f);
	}
	k.solid(Solid::Box, { -3.5f, 0, -7 }, { 3.5f, 1.7f, 7 });
	k.solid(Solid::RoofZ, { -3.5f, 1.7f, -7 }, { 3.5f, 3.7f, 7 });
	r.heap(0, 0, 3.2f, 6, 1, Slot::Metal);
}
void command_post(Kit &k, Kit &r) {
	const V3 lo{ -5, 0, -4 }, hi{ 5, 3, 4 };
	k.body(lo, hi, Slot::Concrete, Slot::Earth);
	k.far_box(Slot::Concrete, lo, hi, Slot::Earth);
	k.box(Slot::Earth, { -5.6f, 2.9f, -4.6f }, { 5.6f, 3.5f, 4.6f });
	k.door(Side::Front, 4, -2.5f, 0, 1.1f, 2.1f);
	k.plate(Slot::Dark, Side::Front, 4, 2, 1.3f, 3, 0.5f, 0.03f);
	k.cylinder(Slot::Metal, 4, -3, 3.5f, 10, 0.07f, 0.07f, 6);
	k.box(Slot::Accent, { -4.55f, 5, 3.97f }, { -2.8f, 6.1f, 4.03f }); // its flag
	k.cylinder(Slot::Metal, -4.6f, 4, 0, 6.2f, 0.05f, 0.05f, 6);
	k.solid(Solid::RampUpZ, { -5, 0, -6.5f }, { 5, 3, -4 });
	k.begin_part(); // earth thrown up behind it
	k.face(Slot::Earth, { { 5, -0.4f, -7 }, { -5, -0.4f, -7 }, { -5, 3, -4 }, { 5, 3, -4 } });
	k.face(Slot::Earth, { { -5, -0.4f, -7 }, { -5, -0.4f, -4 }, { -5, 3, -4 } });
	k.face(Slot::Earth, { { 5, -0.4f, -4 }, { 5, -0.4f, -7 }, { 5, 3, -4 } });
	k.end_part();
	r.ruin(lo, hi, 2);
}
void tent(Kit &k, Kit &r) {
	k.gable({ -2.4f, 0.9f, -3.5f }, { 2.4f, 2.9f, 3.5f }, false, 0.1f, Slot::Canvas, Slot::Canvas);
	k.far_gable({ -2.4f, 0.9f, -3.5f }, { 2.4f, 2.9f, 3.5f }, false, Slot::Canvas, Slot::Canvas);
	k.box(Slot::Canvas, { -2.4f, 0, -3.5f }, { 2.4f, 0.9f, 3.5f });
	k.plate(Slot::Dark, Side::Front, 3.5f, 0, 0.02f, 1, 1.9f, 0.04f);
	k.solid(Solid::Box, { -2.4f, 0, -3.5f }, { 2.4f, 0.9f, 3.5f });
	k.solid(Solid::RoofZ, { -2.4f, 0.9f, -3.5f }, { 2.4f, 2.9f, 3.5f });
	(void)r;
}
// Concrete, half in the ground. One can go in at the back; its gun is put in later (kGun in the book).
void bunker_of(Kit &k, Kit &r, float half_x, float half_z, float height, float slit_half, float slit_y, float slit_height) {
	constexpr float kThick = 0.7f;
	const float y1 = height - 0.6f;
	k.body({ -half_x, 0, -half_z }, { -half_x + kThick, y1, half_z }, Slot::Concrete);
	k.body({ half_x - kThick, 0, -half_z }, { half_x, y1, half_z }, Slot::Concrete);
	k.body({ -half_x + kThick, 0, half_z - kThick }, { half_x - kThick, slit_y, half_z }, Slot::Concrete); // the front, below and above its slit
	k.body({ -half_x + kThick, slit_y + slit_height, half_z - kThick }, { half_x - kThick, y1, half_z }, Slot::Concrete);
	if (slit_half < half_x - kThick) {
		k.body({ -half_x + kThick, slit_y, half_z - kThick }, { -slit_half, slit_y + slit_height, half_z }, Slot::Concrete);
		k.body({ slit_half, slit_y, half_z - kThick }, { half_x - kThick, slit_y + slit_height, half_z }, Slot::Concrete);
	}
	k.body({ -half_x + kThick, 0, -half_z }, { half_x - kThick - 1.3f, y1, -half_z + kThick }, Slot::Concrete); // the back, with a way in
	k.body({ -half_x - 0.35f, y1, -half_z - 0.3f }, { half_x + 0.35f, height, half_z + 0.45f }, Slot::Concrete);
	k.box(Slot::Earth, { -half_x, height, -half_z }, { half_x, height + 0.15f, half_z });
	k.far_box(Slot::Concrete, { -half_x, 0, -half_z }, { half_x, height, half_z }, Slot::Earth);
	r.far_box(Slot::Concrete, { -half_x, 0, -half_z }, { half_x, height * 0.55f, half_z }, Slot::Dark);
	r.body({ -half_x, 0, half_z - 0.8f }, { half_x, height * 0.5f, half_z }, Slot::Concrete, Slot::Dark);
	r.body({ -half_x, 0, -half_z }, { -half_x + 0.8f, height * 0.65f, half_z - 0.8f }, Slot::Concrete, Slot::Dark);
	r.begin_part(); // its lid, fallen in
	r.face(Slot::Concrete, { { -half_x + 0.4f, height * 0.6f, half_z }, { half_x, 0.1f, half_z }, { half_x, 0.1f, -half_z }, { -half_x + 0.4f, height * 0.6f, -half_z } });
	r.end_part();
	r.solid(Solid::RampDownX, { -half_x + 0.4f, 0, -half_z }, { half_x, height * 0.6f, half_z });
	r.heap(half_x * 0.4f, half_z + 0.6f, half_x * 0.6f, 1.4f, 0.8f, Slot::Concrete);
}
void bunker(Kit &k, Kit &r) { bunker_of(k, r, 3.5f, 3, 2.8f, 1.9f, 1.15f, 0.5f); }
void coast_bunker(Kit &k, Kit &r) {
	bunker_of(k, r, 5.5f, 5, 4.2f, 2.2f, 1.2f, 1.5f);
	k.body({ -7.4f, 0, 1 }, { -5.5f, 2.6f, 5 }, Slot::Concrete); // wings that guard its slit
	k.body({ 5.5f, 0, 1 }, { 7.4f, 2.6f, 5 }, Slot::Concrete);
}
void gun_pit(Kit &k, Kit &r) { // a ring of sandbags with the gun's place in the middle
	for (int i = 0; i < 10; ++i) {
		if (i == 5) {
			continue; // the way in, at the back
		}
		const float a = kTau * (float(i) - 0.5f) / 10, b = kTau * (float(i) + 0.5f) / 10;
		const V3 p{ 3.6f * std::sin(a), 0, 3.6f * std::cos(a) }, q{ 3.6f * std::sin(b), 0, 3.6f * std::cos(b) };
		k.begin_part();
		for (int row = 0; row < 3; ++row) {
			const float in = 0.06f * float(row);
			const V3 p2 = p * (1 - in * 0.3f), q2 = q * (1 - in * 0.3f);
			k.beam(Slot::Canvas, { p2.x, 0.18f + 0.33f * float(row), p2.z }, { q2.x, 0.18f + 0.33f * float(row), q2.z }, 0.62f - in * 2);
		}
		k.end_part();
		const V3 m = (p + q) * 0.5f;
		k.solid(Solid::Box, { m.x - 1, 0, m.z - 1 }, { m.x + 1, 1, m.z + 1 });
	}
	k.cylinder(Slot::Concrete, 0, 0, 0, 0.12f, 1.3f, 1.3f, 10); // what the gun is set on
	r.heap(-1.5f, 2.4f, 2.4f, 1.6f, 0.6f, Slot::Canvas);
}
constexpr float kTrenchDepth = 1.5f;
// The side of a trench: its wall of planks, sandbags on the edge and earth out to the ground around.
// The ground itself is dug out wider than this (ground_plan.cpp); the banks cover that.
void trench_side(Kit &k, float half_length, float side) {
	constexpr float kInner = 0.95f, kTop = 0.35f, kFoot = 7.5f, kOuter = 10.5f;
	const auto at = [&](float x, float y, float z) { return V3{ side * x, y, z }; };
	const auto put = [&](Slot slot, std::vector<V3> p) {
		if (side < 0) {
			std::reverse(p.begin(), p.end());
		}
		k.face(slot, p);
	};
	k.begin_part();
	put(Slot::Wood, { at(kInner, -kTrenchDepth - 0.3f, -half_length), at(kInner, -kTrenchDepth - 0.3f, half_length), at(kInner, kTop, half_length), at(kInner, kTop, -half_length) });
	k.end_part();
	for (float z = -half_length + 1; z < half_length; z += 2) {
		k.box(Slot::Wood, { side > 0 ? kInner - 0.1f : -kInner, -kTrenchDepth - 0.3f, z - 0.07f }, { side > 0 ? kInner : -kInner + 0.1f, kTop, z + 0.07f });
	}
	k.begin_part();
	put(Slot::Earth, { at(kInner, kTop, half_length), at(2.6f, kTop, half_length), at(2.6f, kTop, -half_length), at(kInner, kTop, -half_length) });
	put(Slot::Earth, { at(2.6f, kTop, half_length), at(kFoot, -0.05f, half_length), at(kFoot, -0.05f, -half_length), at(2.6f, kTop, -half_length) });
	put(Slot::Earth, { at(kFoot, -0.05f, half_length), at(kOuter, -1.3f, half_length), at(kOuter, -1.3f, -half_length), at(kFoot, -0.05f, -half_length) });
	k.end_part();
	k.begin_part();
	k.beam(Slot::Canvas, at(1.4f, kTop + 0.16f, -half_length), at(1.4f, kTop + 0.16f, half_length), 0.5f);
	k.end_part();
	const float x0 = side > 0 ? kInner : -2.6f, x1 = side > 0 ? 2.6f : -kInner;
	k.solid(Solid::Box, { x0, -kTrenchDepth - 0.6f, -half_length }, { x1, kTop, half_length });
	k.solid(side > 0 ? Solid::RampDownX : Solid::RampUpX, { side > 0 ? 2.6f : -kFoot, -0.05f, -half_length }, { side > 0 ? kFoot : -2.6f, kTop, half_length });
}
void trench(Kit &k, Kit &r) {
	trench_side(k, 4, -1);
	trench_side(k, 4, 1);
	k.begin_part(); // duckboards
	for (float z = -3.5f; z < 4; z += 1) {
		k.box(Slot::Wood, { -0.55f, -kTrenchDepth, z - 0.35f }, { 0.55f, -kTrenchDepth + 0.06f, z + 0.35f });
	}
	k.end_part();
	k.begin_part();
	k.face(Slot::Earth, { { -0.95f, -kTrenchDepth, 4 }, { 0.95f, -kTrenchDepth, 4 }, { 0.95f, -kTrenchDepth, -4 }, { -0.95f, -kTrenchDepth, -4 } });
	k.end_part();
	k.solid(Solid::Box, { -0.95f, -kTrenchDepth - 0.6f, -4 }, { 0.95f, -kTrenchDepth, 4 });
	// Filled in: what is there before it is dug and after it has fallen.
	const V3 over[5] = { { -10.5f, -1.3f, 0 }, { -7.5f, -0.05f, 0 }, { 0, 0.12f, 0 }, { 7.5f, -0.05f, 0 }, { 10.5f, -1.3f, 0 } };
	for (int i = 0; i < 4; ++i) {
		const V3 a = over[i], b = over[i + 1];
		r.face(Slot::Earth, { { a.x, a.y, 4 }, { b.x, b.y, 4 }, { b.x, b.y, -4 }, { a.x, a.y, -4 } });
	}
	r.solid(Solid::Box, { -7.5f, -0.9f, -4 }, { 7.5f, 0.03f, 4 });
}
void sandbags(Kit &k, Kit &r) {
	for (int row = 0; row < 3; ++row) {
		const float half = 2 - 0.25f * float(row);
		k.beam(Slot::Canvas, { -half, 0.18f + 0.34f * float(row), 0 }, { half, 0.18f + 0.34f * float(row), 0 }, 0.6f - 0.06f * float(row));
	}
	k.solid(Solid::Box, { -2, 0, -0.35f }, { 2, 1.05f, 0.35f });
	r.heap(0, 0, 1.8f, 0.8f, 0.35f, Slot::Canvas);
}
void barbed_wire(Kit &k, Kit &r) {
	for (const float x : { -3.0f, 0.0f, 3.0f }) {
		k.beam(Slot::Wood, { x - 0.5f, -0.3f, -0.5f }, { x + 0.3f, 1.1f, 0.4f }, 0.09f);
		k.beam(Slot::Wood, { x + 0.5f, -0.3f, -0.5f }, { x - 0.3f, 1.1f, 0.4f }, 0.09f);
	}
	k.begin_part(); // its coils
	for (int i = 0; i < 26; ++i) {
		const float a = kTau * float(i) / 6.5f, b = kTau * float(i + 1) / 6.5f;
		const float x0 = -4 + 8 * float(i) / 26, x1 = -4 + 8 * float(i + 1) / 26;
		k.beam(Slot::Metal, { x0, 0.5f + 0.45f * std::cos(a), 0.45f * std::sin(a) }, { x1, 0.5f + 0.45f * std::cos(b), 0.45f * std::sin(b) }, 0.025f);
	}
	for (const float y : { 0.3f, 0.95f }) {
		k.beam(Slot::Metal, { -4, y, 0 }, { 4, y, 0 }, 0.02f);
	}
	k.end_part();
	(void)r;
}
void hedgehog(Kit &k, Kit &r) {
	k.beam(Slot::Metal, { -0.9f, -0.1f, -0.7f }, { 0.9f, 1.4f, 0.7f }, 0.2f);
	k.beam(Slot::Metal, { 0.9f, -0.1f, -0.7f }, { -0.9f, 1.4f, 0.7f }, 0.2f);
	k.beam(Slot::Metal, { 0, -0.1f, 1.1f }, { 0, 1.4f, -1.1f }, 0.2f);
	k.solid(Solid::Box, { -0.75f, 0, -0.75f }, { 0.75f, 1.25f, 0.75f });
	r.beam(Slot::Metal, { -1, 0, -0.5f }, { 1, 0.25f, 0.4f }, 0.2f);
}
void dragon_teeth(Kit &k, Kit &r) { // three blocks of concrete in a row
	for (const float x : { -2.2f, 0.0f, 2.2f }) {
		k.cylinder(Slot::Concrete, x, 0, 0, 1.1f, 0.85f, 0.35f, 4);
		k.solid(Solid::Box, { x - 0.5f, 0, -0.5f }, { x + 0.5f, 1.05f, 0.5f });
		r.heap(x, 0, 0.8f, 0.7f, 0.35f, Slot::Concrete);
	}
}
void beach_stakes(Kit &k, Kit &r) { // logs that lean out to sea
	for (const float x : { -3.0f, 0.0f, 3.0f }) {
		k.beam(Slot::Wood, { x, -0.6f, -1.6f }, { x, 2, 1.4f }, 0.3f);
		k.beam(Slot::Wood, { x - 0.5f, -0.6f, 0.6f }, { x, 1.3f, 0.6f }, 0.2f);
		k.solid(Solid::RampUpZ, { x - 0.2f, 0, -1.2f }, { x + 0.2f, 1.9f, 1.3f });
	}
	(void)r;
}

// ------------------------------------------------------------------ streets and land

void street_lamp(Kit &k, Kit &r) {
	k.cylinder(Slot::Trim, 0, 0, 0, 0.7f, 0.16f, 0.12f, 6);
	k.cylinder(Slot::Trim, 0, 0, 0.7f, 5, 0.07f, 0.055f, 6);
	k.begin_part();
	k.beam(Slot::Trim, { 0, 4.95f, 0 }, { 0, 5.05f, 0.9f }, 0.08f);
	k.cylinder(Slot::Trim, 0, 0.9f, 4.85f, 5.1f, 0.34f, 0.1f, 8);
	k.cylinder(Slot::Lamp, 0, 0.9f, 4.72f, 4.85f, 0.16f, 0.2f, 6);
	k.end_part();
	k.far_box(Slot::Trim, { -0.06f, 0, -0.06f }, { 0.06f, 5, 0.06f }, Slot::Trim);
	k.solid(Solid::Box, { -0.12f, 0, -0.12f }, { 0.12f, 4.9f, 0.12f });
	r.cylinder(Slot::Trim, 0, 0, 0, 0.45f, 0.16f, 0.1f, 6, Slot::Dark); // a splinter of it
}
void power_pole(Kit &k, Kit &r) { // along z; its wires are drawn from pole to pole (structure_cell.cpp)
	k.cylinder(Slot::Wood, 0, 0, 0, 9, 0.17f, 0.11f, 7);
	for (const float y : { 7.6f, 8.5f }) {
		k.begin_part();
		k.beam(Slot::Wood, { -1.1f, y, 0 }, { 1.1f, y, 0 }, 0.14f);
		for (const float x : { -1.0f, -0.5f, 0.5f, 1.0f }) {
			k.cylinder(Slot::Glass, x, 0, y + 0.07f, y + 0.24f, 0.05f, 0.05f, 5);
		}
		k.end_part();
	}
	k.far_box(Slot::Wood, { -0.11f, 0, -0.11f }, { 0.11f, 9, 0.11f }, Slot::Wood);
	k.far_box(Slot::Wood, { -1.1f, 8.4f, -0.07f }, { 1.1f, 8.56f, 0.07f }, Slot::Wood);
	k.solid(Solid::Box, { -0.16f, 0, -0.16f }, { 0.16f, 9, 0.16f });
	r.cylinder(Slot::Wood, 0, 0, 0, 0.7f, 0.17f, 0.1f, 7, Slot::Wood);
}
void fence(Kit &k, Kit &r) { // 4 m of pickets along x
	k.begin_part();
	for (const float x : { -2.0f, 0.0f }) {
		k.box(Slot::Wood, { x - 0.06f, 0, -0.06f }, { x + 0.06f, 1.1f, 0.06f });
	}
	for (const float y : { 0.35f, 0.85f }) {
		k.beam(Slot::Wood, { -2, y, 0 }, { 2, y, 0 }, 0.07f);
	}
	k.end_part();
	for (float x = -1.7f; x < 1.9f; x += 0.4f) {
		k.face(Slot::Sign, { { x - 0.07f, 0.1f, 0.05f }, { x + 0.07f, 0.1f, 0.05f }, { x + 0.07f, 1, 0.05f }, { x - 0.07f, 1, 0.05f } });
		k.face(Slot::Sign, { { x + 0.07f, 0.1f, 0.05f }, { x - 0.07f, 0.1f, 0.05f }, { x - 0.07f, 1, 0.05f }, { x + 0.07f, 1, 0.05f } });
	}
	k.solid(Solid::Box, { -2, 0, -0.1f }, { 2, 1.05f, 0.1f });
	(void)r;
}
void field_wall(Kit &k, Kit &r) { // 4 m of dry stone along x
	k.box(Slot::Concrete, { -2, 0, -0.28f }, { -0.7f, 0.95f, 0.28f });
	k.box(Slot::Concrete, { -0.7f, 0, -0.3f }, { 0.8f, 1.05f, 0.26f });
	k.box(Slot::Concrete, { 0.8f, 0, -0.27f }, { 2, 0.92f, 0.3f });
	k.solid(Solid::Box, { -2, 0, -0.3f }, { 2, 1, 0.3f });
	r.heap(0, 0, 1.7f, 0.7f, 0.35f, Slot::Concrete);
}
void road_sign(Kit &k, Kit &r) { // ways and distances at a crossing
	k.cylinder(Slot::Trim, 0, 0, 0, 3, 0.06f, 0.06f, 6);
	k.sign(Side::Front, 0.06f, 0.55f, 2.4f, 1.9f, 0.38f);
	k.sign(Side::Front, 0.06f, -0.55f, 1.9f, 1.9f, 0.38f);
	(void)r;
}
void town_sign(Kit &k, Kit &r) { // its name, at the way in
	for (const float x : { -1.3f, 1.3f }) {
		k.box(Slot::Trim, { x - 0.06f, 0, -0.06f }, { x + 0.06f, 2.1f, 0.06f });
	}
	k.sign(Side::Front, 0.06f, 0, 1.2f, 2.7f, 0.8f);
	(void)r;
}
// A span of a road bridge, 12 m along z, its deck the floor.
void bridge(Kit &k, Kit &r) {
	k.box(Slot::Concrete, { -4.6f, -0.9f, -6 }, { 4.6f, -0.02f, 6 });
	for (const float s : { -1.0f, 1.0f }) {
		k.box(Slot::Trim, { s * 4.5f - 0.18f, -0.02f, -6 }, { s * 4.5f + 0.18f, 0.9f, 6 });
		k.solid(Solid::Box, { s * 4.5f - 0.2f, -0.02f, -6 }, { s * 4.5f + 0.2f, 0.9f, 6 });
		k.box(Slot::Metal, { s * 3 - 0.25f, -1.7f, -6 }, { s * 3 + 0.25f, -0.9f, 6 });
	}
	k.box(Slot::Concrete, { -4, -14, -0.7f }, { 4, -0.9f, 0.7f }); // its pier
	k.solid(Solid::Box, { -4.6f, -0.9f, -6 }, { 4.6f, 0, 6 });
	k.solid(Solid::Box, { -4, -14, -0.7f }, { 4, -0.9f, 0.7f });
	k.far_box(Slot::Concrete, { -4.6f, -1.5f, -6 }, { 4.6f, 0, 6 }, Slot::Concrete);
	r.box(Slot::Concrete, { -4, -14, -0.7f }, { 4, -1.6f, 0.7f }, Slot::Dark);
	r.solid(Solid::Box, { -4, -14, -0.7f }, { 4, -1.6f, 0.7f });
	r.beam(Slot::Metal, { -3, -1.8f, 0 }, { -3.4f, -5, 5.6f }, 0.4f);
	r.beam(Slot::Metal, { 3, -1.8f, 0 }, { 2.6f, -6, -5.4f }, 0.4f);
}

struct Entry {
	Info info;
	Build build;
};
using S = Strength;
constexpr float kOnPlinth = 0.15f;
constexpr Entry kBook[kKinds] = {
	{ { "Shack", S::Light, 0, 5, 6, 0.05f }, shack },
	{ { "Cottage", S::House, 0, 9, 9, kOnPlinth }, cottage },
	{ { "House", S::House, 0, 10.4f, 10.4f, kOnPlinth }, house },
	{ { "Row House", S::House, 0, 6, 12, kOnPlinth }, row_house },
	{ { "Apartment House", S::Heavy, 0, 20.5f, 17, kOnPlinth }, apartment_house },
	{ { "Desert House", S::Solid, 0, 9.4f, 9, 0.1f }, desert_house },
	{ { "Desert Block", S::Solid, 0, 14.4f, 14.6f, 0.1f }, desert_block },
	{ { "Stilt House", S::House, 0, 10, 13, 0 }, stilt_house },
	{ { "Long House", S::House, 0, 20, 14, 0 }, long_house },
	{ { "Shop House", S::House, 0, 9.2f, 16.8f, kOnPlinth }, shop_house },
	{ { "Desert Shop", S::Solid, 0, 9.2f, 15, 0.1f }, desert_shop },
	{ { "Corner Building", S::Solid, 0, 14.8f, 14.8f, kOnPlinth }, corner_building },
	{ { "Office Building", S::Heavy, 0, 24.6f, 20.6f, kOnPlinth }, office_low },
	{ { "Office Building", S::Heavy, 0, 24.6f, 20.6f, kOnPlinth }, office_high },
	{ { "Office Building", S::Heavy, 0, 24.6f, 20.6f, kOnPlinth }, office_tower },
	{ { "Town Hall", S::Solid, 0, 25.2f, 23.6f, kOnPlinth }, town_hall },
	{ { "Bell Tower", S::Solid, 0, 10, 20.4f, kOnPlinth }, bell_tower },
	{ { "Hospital", S::Solid, 0, 33, 24.4f, kOnPlinth }, hospital },
	{ { "Public Hall", S::Solid, 0, 20.6f, 31, kOnPlinth }, public_hall },
	{ { "Fire Station", S::Solid, 0, 14.6f, 14.6f, 0.06f }, fire_station },
	{ { "Filling Station", S::House, kLit, 11, 17.4f, 0.06f }, filling_station },
	{ { "Market Hall", S::House, kOpen, 18.4f, 26.4f, 0.0f }, market_hall },
	{ { "Exchange", S::Solid, kSparks, 10.6f, 10.6f, kOnPlinth }, exchange },
	{ { "Water Tower", S::House, 0, 8, 8, 0.0f }, water_tower },
	{ { "Substation", S::House, kSparks, 12.4f, 10.4f, 0.06f }, substation },
	{ { "Workshop", S::Light, kOpen, 7, 7.4f, 0.0f }, workshop },
	{ { "Motor Pool", S::Solid, kOpen, 25, 24, 0.0f }, motor_pool },
	{ { "Rural Hangar", S::Solid, kOpen, 23.4f, 18, 0.0f }, rural_hangar },
	{ { "Hangar", S::Solid, kOpen, 46, 38, 0.0f }, hangar },
	{ { "Works Hall", S::Heavy, 0, 32, 19, 0.06f }, works_hall },
	{ { "Warehouse", S::Solid, 0, 19, 29, 0.06f }, warehouse },
	{ { "Chimney", S::Solid, 0, 5, 5, 0.0f }, chimney_stack },
	{ { "Storage Tank", S::Solid, 0, 15, 15.4f, 0.0f }, storage_tank },
	{ { "Power Station", S::Heavy, kSparks, 38.6f, 29, 0.06f }, power_station },
	{ { "Blast Furnace", S::Heavy, kLit, 30, 17, 0.0f }, blast_furnace },
	{ { "Refinery Columns", S::Solid, kLit, 14.4f, 10.4f, 0.06f }, refinery_columns },
	{ { "Mine Headframe", S::Solid, 0, 11, 47, 0.06f }, mine_headframe },
	{ { "Oil Derrick", S::House, 0, 18.6f, 9, 0.0f }, oil_derrick },
	{ { "Barn", S::House, 0, 13, 19.2f, 0.06f }, barn },
	{ { "Silo", S::Solid, 0, 12.6f, 7.4f, 0.0f }, silo },
	{ { "Harbor Crane", S::House, 0, 10, 42, 0.0f }, harbor_crane },
	{ { "Lighthouse", S::Solid, kLit, 7.6f, 7.6f, 0.0f }, lighthouse },
	{ { "Jetty", S::Light, kOpen | kVanishes, 3.6f, 24, 0.0f }, jetty },
	{ { "Control Tower", S::Solid, 0, 9.6f, 8.6f, kOnPlinth }, control_tower },
	{ { "Lookout", S::Light, 0, 4.4f, 4.6f, 0.0f }, lookout },
	{ { "Command Post", S::Massive, 0, 11.4f, 14, 0.0f }, command_post },
	{ { "Barracks", S::Light, 0, 7.4f, 14.4f, 0.05f }, barracks },
	{ { "Tent", S::Flimsy, kKnockedOver | kVanishes, 5, 7.2f, 0.0f }, tent },
	{ { "Bunker", S::Massive, kOpen, 7.8f, 7, 0.0f }, bunker },
	{ { "Coast Bunker", S::Massive, kOpen, 15, 11, 0.0f }, coast_bunker },
	{ { "Gun Pit", S::Light, kOpen, 8.6f, 8.6f, 0.0f }, gun_pit },
	{ { "Trench", S::Heavy, kOpen | kDug, 17, 8, 0.0f }, trench },
	{ { "Sandbags", S::Light, kLies, 4.2f, 1, 0.0f }, sandbags },
	{ { "Barbed Wire", S::Flimsy, kLies | kKnockedOver | kVanishes, 8, 1.2f, 0.0f }, barbed_wire },
	{ { "Hedgehog", S::Solid, kLies, 2, 2.4f, 0.0f }, hedgehog },
	{ { "Dragon's Teeth", S::Heavy, kLies, 6.4f, 1.8f, 0.0f }, dragon_teeth },
	{ { "Beach Stakes", S::Light, kLies | kVanishes, 6.8f, 3.4f, 0.0f }, beach_stakes },
	{ { "Street Lamp", S::Flimsy, kLit | kSparks | kKnockedOver, 0.6f, 0.6f, 0.0f }, street_lamp },
	{ { "Power Pole", S::Flimsy, kSparks | kKnockedOver, 0.6f, 0.6f, 0.0f }, power_pole },
	{ { "Fence", S::Flimsy, kLies | kKnockedOver | kVanishes, 4, 0.3f, 0.0f }, fence },
	{ { "Field Wall", S::Light, kLies, 4, 0.6f, 0.0f }, field_wall },
	{ { "Road Sign", S::Flimsy, kKnockedOver | kVanishes, 1.2f, 0.4f, 0.0f }, road_sign },
	{ { "Town Sign", S::Flimsy, kKnockedOver | kVanishes, 3, 0.4f, 0.0f }, town_sign },
	{ { "Bridge", S::Heavy, kOpen, 9.6f, 12, 0.0f }, bridge },
};

// The slot that covers most of the faces that look up, or to the sides.
Slot most_of(const Mesh &mesh, bool up) {
	float area[int(Slot::Count)] = {};
	for (std::size_t t = 0; t + 2 < mesh.indices.size(); t += 3) {
		const auto at = [&](std::size_t i) { const std::size_t v = std::size_t(mesh.indices[i]) * 3; return V3{ mesh.positions[v], mesh.positions[v + 1], mesh.positions[v + 2] }; };
		const V3 n = cross(at(t + 2) - at(t), at(t + 1) - at(t));
		const float size = std::sqrt(dot(n, n));
		if (size > 1e-6f && (n.y / size > 0.3f) == up) {
			area[mesh.slots[std::size_t(mesh.indices[t])]] += size;
		}
	}
	return Slot(std::max_element(std::begin(area), std::end(area)) - std::begin(area));
}

std::vector<Block> blocks_of(const Shape &shape, bool open) {
	std::vector<Block> out;
	const Mesh &mesh = shape.far.indices.empty() ? shape.near : shape.far;
	if (mesh.indices.empty()) {
		return out;
	}
	const Slot wall = most_of(mesh, false), roof = most_of(mesh, true);
	V3 lo{ 1e9f, 0.0f, 1e9f }, hi{ -1e9f, 0.0f, -1e9f };
	bool sloped = false;
	for (std::size_t v = 0; v < mesh.positions.size(); v += 3) {
		lo.x = std::min(lo.x, mesh.positions[v]), lo.z = std::min(lo.z, mesh.positions[v + 2]);
		hi.x = std::max(hi.x, mesh.positions[v]), hi.y = std::max(hi.y, mesh.positions[v + 1]), hi.z = std::max(hi.z, mesh.positions[v + 2]);
		sloped = sloped || (mesh.normals[v + 1] > 0.3f && mesh.normals[v + 1] < 0.95f);
	}
	std::vector<const Solid *> boxes;
	for (const Solid &s : shape.solids) {
		if (s.kind == Solid::Box || s.kind == Solid::Cylinder) {
			boxes.push_back(&s);
		}
	}
	const auto volume = [](const Solid *s) { return (s->hi.x - s->lo.x) * (s->hi.z - s->lo.z) * std::max(0.0f, s->hi.y - std::max(0.0f, s->lo.y)); };
	std::sort(boxes.begin(), boxes.end(), [&](const Solid *a, const Solid *b) { return volume(a) > volume(b); });
	if (open || boxes.empty() || volume(boxes[0]) < 0.1f * (hi.x - lo.x) * (hi.z - lo.z) * hi.y) { // thin walls: all of it in one
		out.push_back({ (lo.x + hi.x) * 0.5f, (lo.z + hi.z) * 0.5f, (hi.x - lo.x) * 0.5f, (hi.z - lo.z) * 0.5f, sloped ? hi.y * 0.6f : hi.y, hi.y, hi.z - lo.z > hi.x - lo.x, wall, roof });
		return out;
	}
	for (const Solid *s : boxes) {
		if (out.size() == 3 || (volume(s) < 0.12f * volume(boxes[0]) && s->hi.y < out[0].ridge * 1.3f)) {
			break;
		}
		Block b{ (s->lo.x + s->hi.x) * 0.5f, (s->lo.z + s->hi.z) * 0.5f, (s->hi.x - s->lo.x) * 0.5f, (s->hi.z - s->lo.z) * 0.5f, s->hi.y, s->hi.y, false, wall, roof };
		for (const Solid &r : shape.solids) { // its roof
			if ((r.kind == Solid::RoofX || r.kind == Solid::RoofZ || r.kind == Solid::Heap) && std::fabs(r.lo.y - s->hi.y) < 0.7f && std::fabs((r.lo.x + r.hi.x) * 0.5f - b.x) < b.half_x && std::fabs((r.lo.z + r.hi.z) * 0.5f - b.z) < b.half_z) {
				b.ridge = std::max(b.ridge, r.hi.y);
				b.along_z = r.kind == Solid::RoofZ;
			}
		}
		out.push_back(b);
	}
	return out;
}
} // namespace

const Info &info(Kind kind) { return kBook[int(kind)].info; }

const Model &model(Kind kind) {
	static std::once_flag once[kKinds];
	static std::unique_ptr<const Model> models[kKinds];
	const int i = int(kind);
	std::call_once(once[i], [i] {
		auto made = std::make_unique<Model>();
		Kit whole(made->whole, 101u + std::uint32_t(i)), ruin(made->ruin, 701u + std::uint32_t(i));
		kBook[i].build(whole, ruin);
		whole.finish();
		ruin.finish();
		const bool open = has(Kind(i), kOpen);
		made->whole_blocks = blocks_of(made->whole, open);
		made->ruin_blocks = blocks_of(made->ruin, open);
		const V3 size = made->whole.hi - made->whole.lo;
		made->size = std::sqrt(std::max({ size.x * size.y, size.z * size.y, size.x * size.z * 0.6f }));
		models[i] = std::move(made);
	});
	return *models[i];
}

Reach reach_of(Kind kind) {
	const float size = model(kind).size;
	Reach out;
	out.near = std::clamp(size * 9.0f, 30.0f, 150.0f);
	out.middle = std::clamp(size * 75.0f, 130.0f, 800.0f);
	out.reach = size < 3.5f ? out.middle : std::clamp(size * 330.0f, out.middle, 9000.0f);
	return out;
}

} // namespace unp::structures
