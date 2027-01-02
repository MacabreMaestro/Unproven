#include "core/structures/places.h"

#include <algorithm>
#include <cmath>

namespace unp::structures {

namespace {

constexpr float kTrenchPiece = 7.4f;  // metres from one to the next: they are 8 long, so bends stay closed
constexpr float kDig = 2.4f;          // how deep the ground is taken out under them (structure_models.cpp: trench)

struct Bend {
	float x, z, y;
	bool good;
};

// A trench through these points, along the land.
void dig(Drafter &d, std::vector<Bend> bends, bool prepared) {
	std::size_t from = 0;
	while (from < bends.size()) {
		std::size_t to = from;
		while (to < bends.size() && bends[to].good) {
			++to;
		}
		if (to - from >= 2) {
			std::vector<float> heights, lengths;
			for (std::size_t k = from; k < to; ++k) {
				heights.push_back(bends[k].y);
				const Bend &next = bends[std::min(k + 1, to - 1)];
				lengths.push_back(std::max(1.0f, std::sqrt((next.x - bends[k].x) * (next.x - bends[k].x) + (next.z - bends[k].z) * (next.z - bends[k].z))));
			}
			even_out(heights, lengths, std::vector<std::uint8_t>(heights.size(), 0), 0.14f, 2);
			for (std::size_t k = 0; k + 1 < heights.size(); ++k) {
				const Bend &a = bends[from + k], &b = bends[from + k + 1];
				const float length = lengths[k], dx = (b.x - a.x) / length, dz = (b.z - a.z) / length, rise = (heights[k + 1] - heights[k]) / length;
				d.out.levels.push_back({ a.x, a.z, heights[k], b.x, b.z, heights[k + 1], 9.5f, kDig });
				d.take({ (a.x + b.x) * 0.5f, (a.z + b.z) * 0.5f, dx, dz, 8.0f, length * 0.5f });
				const int pieces = std::max(1, int(length / kTrenchPiece + 0.999f));
				for (int i = 0; i < pieces; ++i) {
					const float t = length * (float(i) + 0.5f) / float(pieces);
					Placed p;
					p.x = a.x + dx * t, p.z = a.z + dz * t, p.y = heights[k] + rise * t;
					p.sin = dx, p.cos = dz, p.pitch = rise;
					p.kind = Kind::Trench;
					p.row = std::uint8_t(palette_row(d.builder, d.region, 0));
					p.nation = std::uint8_t(d.nation);
					p.prepared = prepared;
					d.out.structures.push_back(p);
				}
			}
		}
		from = to + 1;
	}
}

} // namespace

void lay_front(Drafter &d, const FrontPlan &plan) {
	float ax = plan.x1 - plan.x0, az = plan.z1 - plan.z0;
	const float length = std::sqrt(ax * ax + az * az);
	if (length < 60.0f) {
		return;
	}
	ax /= length, az /= length;
	d.steepest = 2.2f;
	d.lowest = 2.0f;
	const int count = std::max(2, int(length / 34.0f) + 1);
	for (int side = 0; side < 2; ++side) {
		d.nation = plan.nations[side];
		d.builder = plan.builders[side];
		// The way back into its own land. +z is down the map: left of (ax, az) is (az, -ax).
		const float bx = side == 0 ? az : -az, bz = side == 0 ? -ax : ax;
		const auto at = [&](float t, float back) { return std::pair<float, float>{ plan.x0 + ax * t + bx * back, plan.z0 + az * t + bz * back }; };
		const auto line = [&](float back, bool prepared) {
			std::vector<Bend> bends;
			for (int k = 0; k <= count; ++k) {
				const float aside = (k % 2 == 0 ? -1.0f : 1.0f) * 4.5f + d.rng.range(-2.0f, 2.0f);
				const bool end = k == 0 || k == count; // the next piece of the front goes on from there
				const auto [x, z] = at(length * float(k) / float(count), back + (end ? 0.0f : aside));
				const Land::Spot &spot = d.land.spot(x, z);
				const float y = (d.land.height(x, z) * 2.0f + d.land.height(x + 10.0f, z) + d.land.height(x - 10.0f, z) + d.land.height(x, z + 10.0f) + d.land.height(x, z - 10.0f)) / 6.0f;
				const float across = std::fabs(d.land.height(x + bx * 9.0f, z + bz * 9.0f) - d.land.height(x - bx * 9.0f, z - bz * 9.0f)) / 18.0f;
				// Where a road goes through it stays open.
				bool clear = true;
				for (const float off : { -16.0f, -8.0f, 0.0f, 8.0f, 16.0f }) {
					clear = clear && d.clear_of_others({ x + ax * off, z + az * off, ax, az, 9.0f, 5.0f }, 1.0f);
				}
				bends.push_back({ x, z, y, clear && !spot.wet && spot.bad < 0.5f && across < 0.32f && y > d.lowest });
			}
			dig(d, bends, prepared);
		};
		line(125.0f, false);
		line(290.0f, true); // ground made ready behind it, for when the line moves
		// Each of these looks at the enemy.
		const auto post = [&](Kind kind, float t, float back) {
			const auto [x, z] = at(t, back);
			return d.put(kind, x, z, -bx, -bz, d.land.height(x, z), 1.0f);
		};
		const int bunkers = std::max(1, int(length / 230.0f + 0.5f));
		for (int k = 0; k < bunkers; ++k) {
			const float t = length * (float(k) + 0.5f) / float(bunkers);
			for (const float off : { 0.0f, 24.0f, -24.0f }) {
				if (post(Kind::Bunker, t + off, 142.0f) >= 0) {
					break;
				}
			}
			post(Kind::GunPit, t + length * 0.25f / float(bunkers), 185.0f + d.rng.range(0.0f, 30.0f));
			post(Kind::GunPit, t - length * 0.25f / float(bunkers), 190.0f + d.rng.range(0.0f, 30.0f));
		}
		post(Kind::CommandPost, length * 0.5f, 225.0f);
		post(Kind::Lookout, length * 0.2f, 160.0f);
		const float camp = length * d.rng.range(0.25f, 0.7f);
		for (int k = 0; k < 4; ++k) {
			post(k < 2 ? Kind::Barracks : Kind::Tent, camp + 11.0f * float(k), 340.0f);
			post(Kind::Tent, camp + 11.0f * float(k), 362.0f);
		}
		// Wire before the trench, obstacles before the wire, each with ways through. Loose things lie
		// along the front: their own x runs along it.
		const auto loose = [&](Kind kind, float t, float back, float gap) {
			const auto [x, z] = at(t, back);
			const Land::Spot &spot = d.land.spot(x, z);
			if (spot.wet || spot.bad > 0.6f || !d.is_free(Drafter::rect_of(info(kind), x, z, -bx, -bz), gap)) {
				return;
			}
			const int made = d.set(kind, x, z, -bx, -bz);
			d.out.structures[std::size_t(made)].chance = std::uint8_t(d.rng.range_int(0, 255));
		};
		const float pass = length * d.rng.range(0.2f, 0.8f);
		for (float t = 4.0f; t < length; t += 8.0f) {
			if (std::fabs(t - pass) > 9.0f) {
				loose(Kind::BarbedWire, t, 92.0f, -0.5f);
				loose(Kind::BarbedWire, t + 4.0f, 85.0f, -0.5f);
			}
		}
		const auto [mx, mz] = at(length * 0.5f, 60.0f);
		const auto [nx, nz] = at(length * 0.5f, 120.0f);
		const bool tank_country = std::fabs(d.land.height(mx, mz) - d.land.height(nx, nz)) < 5.0f; // nobody drives up a steep slope
		const bool teeth = d.rng.uniform() < 0.35f;
		for (float t = 3.0f; tank_country && t < length; t += teeth ? 7.0f : 6.0f) {
			if (std::fabs(t - pass) > 9.0f) {
				loose(teeth ? Kind::DragonTeeth : Kind::Hedgehog, t, 66.0f, 0.2f);
				loose(teeth ? Kind::DragonTeeth : Kind::Hedgehog, t + 3.0f, 58.0f, 0.2f);
			}
		}
		for (int k = 0; k < bunkers * 3; ++k) {
			loose(Kind::Sandbags, length * d.rng.uniform(), 150.0f + d.rng.range(0.0f, 60.0f), 1.0f);
		}
	}
}

void lay_beach(Drafter &d, float reach, float half_length) {
	// Along the shore: a step along it, then back to where the land comes out of the sea.
	constexpr float kShore = 0.9f, kStep = 12.0f;
	const auto slope = [&](float x, float z, float &gx, float &gz) { // uphill, rise per metre
		constexpr float kBy = 14.0f;
		gx = (d.land.height(x + kBy, z) - d.land.height(x - kBy, z)) / (2.0f * kBy);
		gz = (d.land.height(x, z + kBy) - d.land.height(x, z - kBy)) / (2.0f * kBy);
	};
	const auto settle = [&](float &x, float &z) {
		for (int pass = 0; pass < 4; ++pass) {
			float gx, gz;
			slope(x, z, gx, gz);
			const float steep = gx * gx + gz * gz;
			if (steep < 1e-5f) {
				return false;
			}
			const float off = std::clamp((kShore - d.land.height(x, z)) / std::sqrt(steep), -10.0f, 10.0f) / std::sqrt(steep);
			x += gx * off, z += gz * off;
		}
		return std::fabs(d.land.height(x, z) - kShore) < 0.6f;
	};
	float sx = 0.0f, sz = 0.0f, nearest = reach;
	for (int k = 0; k < 32; ++k) {
		const float u = float(k % 8) / 4.0f - 1.0f;
		float dx = k / 8 == 0 ? u : k / 8 == 1 ? 1.0f : k / 8 == 2 ? -u : -1.0f;
		float dz = k / 8 == 0 ? -1.0f : k / 8 == 1 ? u : k / 8 == 2 ? 1.0f : -u;
		const float length = std::sqrt(dx * dx + dz * dz);
		for (float away = 20.0f; away < nearest; away += d.land.step()) {
			if (d.land.height(dx / length * away, dz / length * away) < kShore) {
				nearest = away;
				sx = dx / length * away, sz = dz / length * away;
				break;
			}
		}
	}
	if (nearest >= reach || !settle(sx, sz)) {
		return;
	}
	struct Point {
		float x, z, in_x, in_z; // the way inland
		bool beach;
	};
	std::vector<Point> shore;
	for (const float way : { -1.0f, 1.0f }) {
		float x = sx, z = sz, before_x = 0.0f, before_z = 0.0f;
		std::vector<Point> part;
		for (float gone = 0.0f; gone < half_length; gone += kStep) {
			float gx, gz;
			slope(x, z, gx, gz);
			const float steep = std::sqrt(gx * gx + gz * gz);
			if (steep < 0.003f) {
				break;
			}
			const float ix = gx / steep, iz = gz / steep;
			if (!part.empty() && ix * before_x + iz * before_z < 0.3f) {
				break; // round a point
			}
			before_x = ix, before_z = iz;
			part.push_back({ x, z, ix, iz, steep < 0.22f && d.land.spot(x + ix * 30.0f, z + iz * 30.0f).bad < 0.4f });
			x += -iz * way * kStep, z += ix * way * kStep;
			if (!settle(x, z)) {
				break;
			}
		}
		if (way < 0.0f) {
			std::reverse(part.begin(), part.end());
			if (!part.empty()) {
				part.pop_back(); // where both parts begin
			}
		}
		shore.insert(shore.end(), part.begin(), part.end());
	}
	const float was = d.lowest;
	d.lowest = 2.0f;
	const auto loose = [&](Kind kind, const Point &p, float in, float deepest) {
		const float x = p.x + p.in_x * in, z = p.z + p.in_z * in, y = d.land.height(x, z);
		if (y > deepest && y < 9.0f && d.is_free(Drafter::rect_of(info(kind), x, z, -p.in_x, -p.in_z), 0.3f)) {
			d.set(kind, x, z, -p.in_x, -p.in_z);
		}
	};
	for (std::size_t k = 0; k < shore.size(); ++k) {
		const Point &p = shore[k];
		if (!p.beach) {
			continue;
		}
		if (k % 15 == 7) { // a bunker that looks along the beach, and the ground before it
			for (const float in : { 46.0f, 34.0f, 60.0f }) {
				const float x = p.x + p.in_x * in, z = p.z + p.in_z * in;
				if (d.put(Kind::CoastBunker, x, z, -p.in_x, -p.in_z, d.land.height(x, z), 1.0f) >= 0) {
					break;
				}
			}
		} else if (k % 15 == 0) {
			const float x = p.x + p.in_x * 62.0f, z = p.z + p.in_z * 62.0f;
			d.put(Kind::GunPit, x, z, -p.in_x, -p.in_z, d.land.height(x, z), 1.0f);
		}
		loose(Kind::BarbedWire, p, 20.0f, 0.6f);
		if (k % 2 == 0) {
			loose(Kind::BeachStakes, p, -16.0f, -2.2f);
		}
		loose(Kind::Hedgehog, p, k % 2 == 0 ? -4.0f : 2.0f, -1.2f);
	}
	d.lowest = was;
}

} // namespace unp::structures
