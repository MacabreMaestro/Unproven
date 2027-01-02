#include "core/structures/places.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <queue>

namespace unp::structures {

namespace {

constexpr float kPiece = 12.0f; // metres from point to point of a finished road

struct Spot {
	float x, z;
};

float length_of(float x, float z) { return std::sqrt(x * x + z * z); }

// The easiest way from one end to the other over squares of `cell` metres.
std::vector<Spot> search(Drafter &d, const RoadPlan &plan, float cell) {
	float x0 = std::min(plan.from.x, plan.to.x), x1 = std::max(plan.from.x, plan.to.x);
	float z0 = std::min(plan.from.z, plan.to.z), z1 = std::max(plan.from.z, plan.to.z);
	for (std::size_t k = 0; k + 1 < plan.by.size(); k += 2) {
		x0 = std::min(x0, plan.by[k]), x1 = std::max(x1, plan.by[k]);
		z0 = std::min(z0, plan.by[k + 1]), z1 = std::max(z1, plan.by[k + 1]);
	}
	const float around = 480.0f;
	x0 -= around, z0 -= around, x1 += around, z1 += around;
	const int nx = int((x1 - x0) / cell) + 1, nz = int((z1 - z0) / cell) + 1;
	const auto index = [&](int i, int j) { return std::size_t(j) * std::size_t(nx) + std::size_t(i); };
	const auto x_of = [&](int i) { return x0 + (float(i) + 0.5f) * cell; };
	const auto z_of = [&](int j) { return z0 + (float(j) + 0.5f) * cell; };
	const int si = std::clamp(int((plan.from.x - x0) / cell), 0, nx - 1), sj = std::clamp(int((plan.from.z - z0) / cell), 0, nz - 1);
	const int gi = std::clamp(int((plan.to.x - x0) / cell), 0, nx - 1), gj = std::clamp(int((plan.to.z - z0) / cell), 0, nz - 1);
	const float gentle = plan.kind == WayKind::Track ? 0.085f : 0.06f;
	std::vector<float> spent(std::size_t(nx) * std::size_t(nz), std::numeric_limits<float>::infinity());
	std::vector<std::int32_t> back(spent.size(), -1);
	using Item = std::pair<float, std::int32_t>;
	std::priority_queue<Item, std::vector<Item>, std::greater<Item>> open;
	const auto guess = [&](int i, int j) { return length_of(float(i - gi), float(j - gj)) * cell; };
	constexpr int kWays[16][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 }, { 2, 1 }, { 2, -1 }, { -2, 1 }, { -2, -1 }, { 1, 2 }, { 1, -2 }, { -1, 2 }, { -1, -2 } };
	spent[index(si, sj)] = 0.0f;
	open.push({ guess(si, sj), std::int32_t(index(si, sj)) });
	while (!open.empty()) {
		const auto [total, at] = open.top();
		open.pop();
		const int i = int(at) % nx, j = int(at) / nx;
		if (total - guess(i, j) > spent[std::size_t(at)] + 1e-2f) {
			continue;
		}
		if (i == gi && j == gj) {
			break;
		}
		const float height = d.land.height(x_of(i), z_of(j));
		for (const auto &way : kWays) {
			const int ni = i + way[0], nj = j + way[1];
			if (ni < 0 || nj < 0 || ni >= nx || nj >= nz) {
				continue;
			}
			const float x = x_of(ni), z = z_of(nj), length = length_of(float(way[0]), float(way[1])) * cell;
			const Land::Spot &spot = d.land.spot(x, z);
			const float grade = std::fabs(d.land.height(x, z) - height) / length / gentle;
			float cost = 1.0f + 1.4f * grade * grade + 2.5f * spot.bad;
			if (spot.water > worldgen::kNoWater * 0.5f) {
				cost = 13.0f; // a bridge
			} else if (spot.wet) {
				cost += 1.5f;
			}
			for (const RoadPlan::Town &town : plan.around) {
				const float dx = x - town.x, dz = z - town.z;
				cost += dx * dx + dz * dz < town.radius * town.radius ? 6.0f : 0.0f;
			}
			// Round what stands there, also half way to it.
			for (const float t : { 0.5f, 1.0f }) {
				const float px = x + (x_of(i) - x) * (1.0f - t), pz = z + (z_of(j) - z) * (1.0f - t);
				cost += d.clear_of_others({ px, pz, 0.0f, 1.0f, 9.0f, 9.0f }, 0.0f, false) ? 0.0f : 20.0f;
			}
			const float s = spent[std::size_t(at)] + length * cost;
			if (s < spent[index(ni, nj)]) {
				spent[index(ni, nj)] = s;
				back[index(ni, nj)] = at;
				open.push({ s + guess(ni, nj), std::int32_t(index(ni, nj)) });
			}
		}
	}
	std::vector<Spot> out;
	if (!(spent[index(gi, gj)] < 1e30f)) {
		return out;
	}
	for (std::int32_t at = std::int32_t(index(gi, gj)); at >= 0; at = back[std::size_t(at)]) {
		out.push_back({ x_of(int(at) % nx), z_of(int(at) / nx) });
	}
	std::reverse(out.begin(), out.end());
	out.front() = { plan.from.x, plan.from.z };
	out.back() = { plan.to.x, plan.to.z };
	return out;
}

// The same line with points evenly apart.
std::vector<Spot> spaced(const std::vector<Spot> &in, float apart) {
	float total = 0.0f;
	for (std::size_t k = 1; k < in.size(); ++k) {
		total += length_of(in[k].x - in[k - 1].x, in[k].z - in[k - 1].z);
	}
	const int pieces = std::max(1, int(total / apart + 0.5f));
	std::vector<Spot> out{ in.front() };
	std::size_t at = 1;
	float gone = 0.0f; // up to point at - 1
	for (int k = 1; k < pieces; ++k) {
		const float want = total * float(k) / float(pieces);
		for (;;) {
			const float length = length_of(in[at].x - in[at - 1].x, in[at].z - in[at - 1].z);
			if (gone + length >= want || at + 1 >= in.size()) {
				const float t = length > 1e-3f ? std::clamp((want - gone) / length, 0.0f, 1.0f) : 0.0f;
				out.push_back({ in[at - 1].x + (in[at].x - in[at - 1].x) * t, in[at - 1].z + (in[at].z - in[at - 1].z) * t });
				break;
			}
			gone += length;
			++at;
		}
	}
	out.push_back(in.back());
	return out;
}

} // namespace

// A farm there might stand on another road, or in its farm.
bool RoadPlan::near_another(float x, float z) const {
	constexpr float kApart = 420.0f;
	for (const std::vector<float> &road : roads) {
		for (std::size_t k = 0; k + 3 < road.size(); k += 2) {
			const float dx = road[k + 2] - road[k], dz = road[k + 3] - road[k + 1], d2 = dx * dx + dz * dz;
			const float t = d2 > 0.0f ? std::clamp(((x - road[k]) * dx + (z - road[k + 1]) * dz) / d2, 0.0f, 1.0f) : 0.0f;
			if (length_of(x - road[k] - dx * t, z - road[k + 1] - dz * t) < kApart) {
				return true;
			}
		}
	}
	return false;
}

void lay_road(Drafter &d, const RoadPlan &plan) {
	std::vector<Spot> line = search(d, plan, 36.0f);
	if (line.size() < 2) {
		return;
	}
	line = spaced(line, 24.0f);
	const auto water_at = [&](float x, float z) { return d.land.spot(x, z).water > worldgen::kNoWater * 0.5f; };
	for (int pass = 0; pass < 7; ++pass) { // corners become bends
		const std::vector<Spot> was = line;
		for (std::size_t k = 1; k + 1 < line.size(); ++k) {
			const Spot to{ was[k - 1].x * 0.25f + was[k].x * 0.5f + was[k + 1].x * 0.25f, was[k - 1].z * 0.25f + was[k].z * 0.5f + was[k + 1].z * 0.25f };
			const auto clear = [&](const Spot &s) { return d.clear_of_others({ s.x, s.z, 0.0f, 1.0f, 7.0f, 7.0f }, 0.0f, false); };
			if (water_at(to.x, to.z) == water_at(was[k].x, was[k].z) && (clear(to) || !clear(was[k]))) {
				line[k] = to;
			}
		}
	}
	line = spaced(line, kPiece);
	const std::size_t n = line.size();
	// Where it still brushes against a house it steps aside, and its neighbours with it.
	const float needs = (plan.kind == WayKind::Track ? 2.2f : 3.4f) + 1.0f;
	for (int pass = 0; pass < 14; ++pass) {
		std::vector<Spot> moves(n, Spot{ 0.0f, 0.0f });
		bool any = false;
		for (std::size_t k = 1; k + 1 < n; ++k) {
			const float dx = line[k + 1].x - line[k - 1].x, dz = line[k + 1].z - line[k - 1].z, length = std::max(0.01f, length_of(dx, dz));
			const auto clear = [&](float off) { return d.clear_of_others({ line[k].x - dz / length * off, line[k].z + dx / length * off, dx / length, dz / length, needs, kPiece * 0.6f }, 0.0f, false); };
			if (clear(0.0f)) {
				continue;
			}
			for (const float off : { 2.0f, -2.0f, 4.0f, -4.0f, 7.0f, -7.0f, 11.0f, -11.0f, 16.0f, -16.0f, 22.0f, -22.0f, 30.0f, -30.0f }) {
				if (clear(off)) {
					moves[k] = { -dz / length * off, dx / length * off };
					any = true;
					break;
				}
			}
		}
		if (!any) {
			break;
		}
		for (std::size_t k = 1; k + 1 < n; ++k) { // the largest move near it, less the further away
			Spot most{ 0.0f, 0.0f };
			for (int by = -5; by <= 5; ++by) {
				const std::int64_t at = std::int64_t(k) + by;
				if (at > 0 && at + 1 < std::int64_t(n)) {
					const float share = 1.0f - float(std::abs(by)) / 6.0f;
					const Spot &m = moves[std::size_t(at)];
					if (length_of(m.x, m.z) * share > length_of(most.x, most.z)) {
						most = { m.x * share, m.z * share };
					}
				}
			}
			line[k] = { line[k].x + most.x, line[k].z + most.z };
		}
	}
	std::vector<std::uint8_t> wet(n, 0), fixed(n, 0);
	std::vector<float> heights(n), lengths(n, kPiece);
	for (std::size_t k = 0; k < n; ++k) {
		wet[k] = water_at(line[k].x, line[k].z) ? 1 : 0;
		heights[k] = d.land.height(line[k].x, line[k].z);
	}
	// Water is crossed straight, from bank to bank; what is too wide for a bridge ends the road.
	struct Crossing {
		std::size_t from, to;
		float deck;
	};
	std::vector<Crossing> bridges;
	std::vector<std::uint8_t> gap(n, 0);
	for (std::size_t k = 1; k + 1 < n; ++k) {
		if (!wet[k]) {
			continue;
		}
		std::size_t end = k;
		float level = -1e9f;
		for (; end + 1 < n && wet[end]; ++end) {
			level = std::max(level, d.land.spot(line[end].x, line[end].z).water);
		}
		const std::size_t from = k - 1, to = end;
		if (to - from > 34 || wet[to] || wet[from]) {
			for (std::size_t i = from; i < to; ++i) {
				gap[i] = 1;
			}
		} else {
			for (std::size_t i = from + 1; i < to; ++i) {
				const float t = float(i - from) / float(to - from);
				line[i] = { line[from].x + (line[to].x - line[from].x) * t, line[from].z + (line[to].z - line[from].z) * t };
			}
			const float deck = std::max({ level + 2.0f, std::min(heights[from], heights[to]), std::max(heights[from], heights[to]) - 2.5f });
			for (std::size_t i = from; i <= to; ++i) {
				heights[i] = deck;
				fixed[i] = 1;
			}
			bridges.push_back({ from, to, deck });
		}
		k = end;
	}
	// Hemmed in from all sides it stops before the house and goes on behind it.
	for (std::size_t k = 0; k + 1 < n; ++k) {
		const float dx = line[k + 1].x - line[k].x, dz = line[k + 1].z - line[k].z, length = std::max(0.01f, length_of(dx, dz));
		if (!gap[k] && !d.clear_of_others({ line[k].x + dx * 0.5f, line[k].z + dz * 0.5f, dx / length, dz / length, needs - 1.0f, length * 0.5f }, 0.0f, false)) {
			gap[k] = 1;
		}
	}
	for (const bool start : { true, false }) {
		const RoadEnd &end = start ? plan.from : plan.to;
		const std::size_t at = start ? 0 : n - 1;
		fixed[at] = 1;
		if (end.fixed) {
			heights[at] = end.y;
		} else { // the same for every road that ends there
			heights[at] = (d.land.height(end.x, end.z) * 2.0f + d.land.height(end.x + 14.0f, end.z) + d.land.height(end.x - 14.0f, end.z) + d.land.height(end.x, end.z + 14.0f) + d.land.height(end.x, end.z - 14.0f)) / 6.0f;
		}
	}
	for (std::size_t k = 0; k + 1 < n; ++k) {
		lengths[k] = std::max(1.0f, length_of(line[k + 1].x - line[k].x, line[k + 1].z - line[k].z));
	}
	even_out(heights, lengths, fixed, plan.kind == WayKind::Track ? 0.13f : 0.1f, 5);

	const bool track = plan.kind == WayKind::Track;
	const float half = track ? 2.2f : 3.4f;
	std::vector<std::int32_t> carried(n, -1);
	for (const Crossing &b : bridges) {
		const float dx = line[b.to].x - line[b.from].x, dz = line[b.to].z - line[b.from].z, length = std::max(1.0f, length_of(dx, dz));
		for (std::size_t i = b.from; i < b.to; ++i) {
			Placed p;
			p.x = (line[i].x + line[i + 1].x) * 0.5f, p.z = (line[i].z + line[i + 1].z) * 0.5f;
			p.y = b.deck;
			p.sin = dx / length, p.cos = dz / length;
			p.kind = Kind::Bridge;
			p.row = std::uint8_t(palette_row(d.builder, d.region, 0));
			p.nation = std::uint8_t(d.nation);
			carried[i] = std::int32_t(d.out.structures.size());
			d.out.structures.push_back(p);
		}
	}
	std::vector<WayPoint> points;
	const auto flush = [&] {
		if (points.size() > 1) {
			d.way(plan.kind, half, 0.0f, points);
		}
		points.clear();
	};
	for (std::size_t k = 0; k < n; ++k) {
		points.push_back({ line[k].x, heights[k], line[k].z, carried[k] });
		if (gap[k]) {
			flush();
			points.clear();
		}
	}
	flush();
	for (const RoadEnd *end : { &plan.from, &plan.to }) {
		if (end->crossing && !d.land.spot(end->x, end->z).wet) {
			d.patch(plan.kind, half, end->x, heights[end == &plan.from ? 0 : n - 1], end->z);
		}
	}

	// Poles carry power and telephone along the better roads.
	const auto way_at = [&](std::size_t k, float &x, float &z) {
		const std::size_t a = k > 0 ? k - 1 : 0, b = std::min(n - 1, k + 1);
		const float dx = line[b].x - line[a].x, dz = line[b].z - line[a].z, length = std::max(0.01f, length_of(dx, dz));
		x = dx / length, z = dz / length;
	};
	const float side = d.rng.uniform() < 0.5f ? 1.0f : -1.0f;
	if (!track) {
		std::int32_t before = -1;
		for (std::size_t k = 2; k + 2 < n; k += 4) {
			float x, z;
			way_at(k, x, z);
			const float px = line[k].x - z * side * (half + 3.2f), pz = line[k].z + x * side * (half + 3.2f);
			if (carried[k] >= 0 || gap[k] || d.land.spot(px, pz).wet || !d.is_free({ px, pz, x, z, 0.4f, 0.4f })) {
				continue; // the next one is further on: its wires span the river
			}
			const std::int32_t pole = d.set(Kind::PowerPole, px, pz, x, z);
			if (before >= 0) {
				const Placed &a = d.out.structures[std::size_t(before)];
				if (length_of(a.x - px, a.z - pz) < 130.0f) {
					d.out.structures[std::size_t(before)].next = pole;
				}
			}
			before = pole;
		}
	}
	// Signs where roads meet.
	for (const bool start : { true, false }) {
		const RoadEnd &end = start ? plan.from : plan.to;
		if (!end.crossing || track || n < 6) {
			continue;
		}
		float x, z;
		const std::size_t at = start ? 2 : n - 3;
		way_at(at, x, z);
		const float turn = start ? 1.0f : -1.0f; // it faces who comes along this road
		const float px = line[at].x - z * turn * (half + 1.6f), pz = line[at].z + x * turn * (half + 1.6f);
		if (!d.land.spot(px, pz).wet) {
			d.set(Kind::RoadSign, px, pz, x * turn, z * turn);
		}
	}
	// A farm now and then, on open ground beside the road.
	for (std::size_t k = 30; k + 30 < n; k += 50 + std::size_t(d.rng.range_int(0, 40))) {
		if (d.rng.uniform() < 0.45f || carried[k] >= 0 || gap[k]) {
			continue;
		}
		float x, z;
		way_at(k, x, z);
		const float s = d.rng.uniform() < 0.5f ? 1.0f : -1.0f;
		const float nx = -z * s, nz = x * s;
		const bool inhabited = std::any_of(plan.around.begin(), plan.around.end(), [&](const RoadPlan::Town &t) { return length_of(line[k].x - t.x, line[k].z - t.z) < t.radius + 60.0f; });
		if (inhabited || plan.near_another(line[k].x, line[k].z)) {
			continue;
		}
		const Kind home = d.region == Region::Desert ? Kind::DesertHouse : d.region == Region::Rainforest ? Kind::StiltHouse : d.rng.uniform() < 0.5f ? Kind::House : Kind::Cottage;
		const float out = half + 9.0f + info(home).depth * 0.5f;
		if (d.put(home, line[k].x + nx * out, line[k].z + nz * out, -nx, -nz, heights[k]) < 0 || d.region != Region::Temperate) {
			continue;
		}
		const float far = half + 12.0f + info(Kind::Barn).depth * 0.5f;
		if (d.put(Kind::Barn, line[k].x + nx * far + x * 20.0f, line[k].z + nz * far + z * 20.0f, -nx, -nz, heights[k]) >= 0 && d.rng.uniform() < 0.4f) {
			d.put(Kind::Silo, line[k].x + nx * far + x * 36.0f, line[k].z + nz * far + z * 36.0f, -nx, -nz, heights[k]);
		}
		for (int i = 0; i < 6; ++i) { // the side of a field along the road
			const float t = -12.0f - 4.0f * float(i), px = line[k].x + x * t + nx * (half + 3.0f), pz = line[k].z + z * t + nz * (half + 3.0f);
			if (d.is_free({ px, pz, -nx, -nz, 2.0f, 0.3f }) && !d.land.spot(px, pz).wet) {
				d.set(d.land.height(px, pz) > 140.0f ? Kind::FieldWall : Kind::Fence, px, pz, -nx, -nz);
			}
		}
	}
}

} // namespace unp::structures
