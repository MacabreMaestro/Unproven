#include "core/structures/places.h"

#include <algorithm>
#include <cmath>

namespace unp::structures {

using worldgen::SiteKind;

namespace {

// A straight strip whose ground is made even; false (and nothing done) if the land doesn't allow it.
bool lay_runway(Drafter &d, float ax, float az, float half_length, float half, WayKind kind) {
	const int pieces = std::max(2, int(half_length * 2.0f / 24.0f));
	std::vector<float> heights, lengths(std::size_t(pieces) + 1, half_length * 2.0f / float(pieces));
	for (int k = 0; k <= pieces; ++k) {
		const float t = -half_length + 2.0f * half_length * float(k) / float(pieces);
		float sum = 0.0f;
		for (const float aside : { -half, 0.0f, half }) {
			const Land::Spot &spot = d.land.spot(ax * t - az * aside, az * t + ax * aside);
			if (spot.wet || spot.bad > 0.6f) {
				return false;
			}
			sum += d.land.height(ax * t - az * aside, az * t + ax * aside);
		}
		heights.push_back(sum / 3.0f);
	}
	if (!d.clear_of_others({ 0.0f, 0.0f, ax, az, half + 70.0f, half_length + 30.0f }, 0.0f)) {
		return false;
	}
	std::vector<float> was = heights;
	even_out(heights, lengths, std::vector<std::uint8_t>(heights.size(), 0), 0.018f, 8);
	for (std::size_t k = 0; k < heights.size(); ++k) {
		if (std::fabs(heights[k] - was[k]) > 7.0f) {
			return false;
		}
	}
	std::vector<WayPoint> points;
	for (int k = 0; k <= pieces; ++k) {
		const float t = -half_length + 2.0f * half_length * float(k) / float(pieces);
		points.push_back({ ax * t, heights[std::size_t(k)], az * t });
	}
	d.way(kind, half, 0.0f, points);
	return true;
}

void airfield(Drafter &d, const SitePlan &plan) {
	// The longest runway that fits, on the levellest of eight ways.
	constexpr float kWays[8][2] = { { 1.0f, 0.0f }, { 0.92388f, 0.38268f }, { 0.70711f, 0.70711f }, { 0.38268f, 0.92388f }, { 0.0f, 1.0f }, { -0.38268f, 0.92388f }, { -0.70711f, 0.70711f }, { -0.92388f, 0.38268f } };
	for (const float half_length : { plan.large ? 520.0f : 380.0f, 300.0f, 220.0f }) {
		std::vector<std::pair<float, int>> order;
		for (int k = 0; k < 8; ++k) {
			float low = 1e9f, high = -1e9f;
			for (float t = -half_length; t <= half_length; t += 30.0f) {
				const float y = d.land.height(kWays[k][0] * t, kWays[k][1] * t);
				low = std::min(low, y), high = std::max(high, y);
			}
			order.push_back({ high - low, k });
		}
		std::sort(order.begin(), order.end());
		for (const auto &[rough, k] : order) {
			const float ax = kWays[k][0], az = kWays[k][1];
			if (rough > 24.0f || !lay_runway(d, ax, az, half_length, plan.large ? 18.0f : 14.0f, WayKind::Concrete)) {
				continue;
			}
			// Hangars and huts along the side where the road comes from.
			const float side = plan.arrival.road >= 0 && -az * plan.arrival.x + ax * plan.arrival.z < 0.0f ? -1.0f : 1.0f;
			const float nx = -az * side, nz = ax * side;
			// No trees between the runway and the hangars, nor where planes come in low.
			Level field{};
			field.pad = field.bare = field.open = true;
			field.x0 = nx * 30.0f, field.z0 = nz * 30.0f;
			field.x1 = 90.0f, field.dig = half_length + 120.0f;
			field.z1 = ax, field.y1 = az;
			field.half = 1.0f;
			d.out.levels.push_back(field);
			const float apron = (plan.large ? 18.0f : 14.0f) + 38.0f;
			std::vector<WayPoint> taxi;
			for (float t = -150.0f; t <= 150.1f; t += 25.0f) {
				const float x = ax * t + nx * apron, z = az * t + nz * apron;
				taxi.push_back({ x, d.land.height(x, z), z });
			}
			std::vector<float> heights, lengths(taxi.size(), 25.0f);
			for (const WayPoint &p : taxi) {
				heights.push_back(p.y);
			}
			even_out(heights, lengths, std::vector<std::uint8_t>(heights.size(), 0), 0.02f, 8);
			for (std::size_t i = 0; i < taxi.size(); ++i) {
				taxi[i].y = heights[i];
			}
			d.way(WayKind::Concrete, 9.0f, 0.0f, taxi);
			const Level runway = d.out.levels[std::size_t(std::max(0, int(half_length * 2.0f / 24.0f) / 2))];
			for (const float end : { -150.0f, 150.0f }) { // to the runway
				const WayPoint &from = end < 0.0f ? taxi.front() : taxi.back();
				const float mx = ax * end, mz = az * end;
				float y = runway.y0;
				float best = 1e9f;
				for (const Level &l : d.out.levels) {
					const float away = (l.x0 - mx) * (l.x0 - mx) + (l.z0 - mz) * (l.z0 - mz);
					if (away < best && l.half > 12.0f && !l.pad) {
						best = away;
						y = l.y0;
					}
				}
				d.way(WayKind::Concrete, 6.0f, 0.0f, { from, { mx, y, mz } });
			}
			const float was = d.steepest;
			d.steepest = 5.0f;
			const auto along = [&](Kind kind, float t, float gap) {
				const float out = apron + 9.0f + 4.0f + info(kind).depth * 0.5f;
				const float at = std::clamp((t + 150.0f) / 25.0f, 0.0f, float(heights.size() - 1));
				const float y = heights[std::size_t(at + 0.5f)];
				return d.put(kind, ax * t + nx * out, az * t + nz * out, -nx, -nz, y, gap);
			};
			const int hangars = plan.large ? 3 : 2;
			for (int i = 0; i < hangars; ++i) {
				along(plan.large ? Kind::Hangar : Kind::RuralHangar, -118.0f + 54.0f * float(i), 3.0f);
			}
			along(Kind::ControlTower, 42.0f, 3.0f);
			for (int i = 0; i < 3; ++i) {
				along(Kind::Barracks, 60.0f + 13.0f * float(i), 2.0f);
			}
			along(Kind::StorageTank, 106.0f, 3.0f);
			along(Kind::MotorPool, 134.0f, 3.0f);
			d.steepest = was;
			if (plan.arrival.road >= 0) {
				const WayPoint &gate = taxi.back();
				d.out.gates.push_back({ plan.arrival.road, gate.x, gate.y, gate.z, plan.arrival.x, plan.arrival.z });
			}
			return;
		}
	}
}

void works_yard(Drafter &d, const SitePlan &plan, const std::vector<Kind> &kinds) {
	// A short lane that the road comes in by, and what belongs there on both sides of it.
	const float ax = plan.arrival.road >= 0 ? plan.arrival.x : 1.0f, az = plan.arrival.road >= 0 ? plan.arrival.z : 0.0f;
	std::vector<WayPoint> lane;
	std::vector<float> heights, lengths;
	for (float t = -110.0f; t <= 70.1f; t += 15.0f) {
		if (d.land.spot(ax * t, az * t).wet) {
			if (t < 0.0f) {
				lane.clear();
				heights.clear();
				continue;
			}
			break;
		}
		lane.push_back({ ax * t, 0.0f, az * t });
		heights.push_back(d.land.height(ax * t, az * t));
	}
	if (lane.size() < 4) {
		return;
	}
	lengths.assign(heights.size(), 15.0f);
	even_out(heights, lengths, std::vector<std::uint8_t>(heights.size(), 0), 0.09f, 4);
	for (std::size_t k = 0; k < lane.size(); ++k) {
		lane[k].y = heights[k];
	}
	d.way(WayKind::Track, 3.0f, 0.0f, lane);
	const float was = d.steepest;
	d.steepest = 4.5f;
	for (const Kind kind : kinds) {
		bool done = false;
		for (std::size_t k = 0; k < lane.size() && !done; ++k) {
			for (const float side : { 1.0f, -1.0f }) {
				const float nx = -az * side, nz = ax * side, out = 3.0f + 3.0f + info(kind).depth * 0.5f;
				if (!done && d.put(kind, lane[k].x + nx * out, lane[k].z + nz * out, -nx, -nz, lane[k].y, 2.5f) >= 0) {
					done = true;
				}
			}
		}
	}
	d.steepest = was;
	if (plan.arrival.road >= 0) {
		d.out.gates.push_back({ plan.arrival.road, lane.back().x, lane.back().y, lane.back().z, ax, az });
	}
}

} // namespace

void lay_site(Drafter &d, const SitePlan &plan) {
	switch (plan.kind) {
		case SiteKind::Airfield: airfield(d, plan); break;
		case SiteKind::Mine: works_yard(d, plan, { Kind::MineHeadframe, Kind::WorksHall, Kind::Warehouse, Kind::Silo, Kind::Barracks, Kind::Barracks }); break;
		case SiteKind::OilField:
			works_yard(d, plan, { Kind::OilDerrick, Kind::OilDerrick, Kind::StorageTank, Kind::OilDerrick, Kind::StorageTank, Kind::OilDerrick, Kind::Workshop, Kind::OilDerrick, Kind::OilDerrick });
			break;
		default: break;
	}
}

} // namespace unp::structures
