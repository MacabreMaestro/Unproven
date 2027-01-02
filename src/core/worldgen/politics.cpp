// Nations, towns, key sites, routes and fronts (politics.h). Worked out on a grid of cells, each
// kCell x kCell pixels of the map, which is fine enough for borders and routes and cheap.

#include "core/worldgen/politics.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/world_map.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <numeric>
#include <map>
#include <queue>
#include <set>
#include <utility>

namespace unp::worldgen {

namespace {

constexpr int kCell = 4;            // map pixels per cell side
constexpr int kMinCells = 64;       // cells per side, however small the map
constexpr float kInf = std::numeric_limits<float>::infinity();
constexpr int kDx[8] = { 1, -1, 0, 0, 1, 1, -1, -1 };
constexpr int kDy[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
constexpr float kStep[8] = { 1.0f, 1.0f, 1.0f, 1.0f, 1.41421356f, 1.41421356f, 1.41421356f, 1.41421356f };

// ------------------------------------------------------------------ the grid of cells

struct Grid {
	int res = 0;        // map pixels per side
	int cells = 0;      // cells per side
	int per = kCell;    // pixels per cell side
	double side_km = 0.0;
	double cell_km = 0.0;
	std::vector<std::uint8_t> land;
	std::vector<float> rugged, height, grass, desert, arctic, rainforest;
	std::vector<int> coast;     // cells to the nearest sea (0 at sea), up to kFar
	std::vector<int> mass;      // landmass, -1 at sea
	std::vector<int> mass_size;
	std::vector<SphereGrid::Dir> dir; // centre of each cell on the sphere
	static constexpr int kFar = 64;

	std::size_t count() const { return std::size_t(cells) * cells; }
	std::size_t at(std::int64_t x, std::int64_t y) const { return wrapped_index(x, y, cells); }
	std::size_t neighbour(std::size_t i, int k) const {
		return at(std::int64_t(i % cells) + kDx[k], std::int64_t(i / cells) + kDy[k]);
	}
	void centre_km(std::size_t i, float &x, float &y) const {
		x = float(((double(i % cells) + 0.5) / cells - 0.5) * side_km);
		y = float(((double(i / cells) + 0.5) / cells - 0.5) * side_km);
	}
	// The cell a place is in (any place: it comes round).
	std::size_t cell_of(double x_km, double y_km) const {
		const std::int64_t x = std::int64_t(std::floor((x_km / side_km + 0.5) * cells));
		const std::int64_t y = std::int64_t(std::floor((y_km / side_km + 0.5) * cells));
		return at(x, y);
	}
	float cell_angle() const { return float(cell_km / side_km * 2.0 * std::sqrt(kPi)); } // radians, about: net and sphere have the same area
};

Grid make_grid(const WorldMap &map) {
	Grid g;
	g.res = map.resolution();
	g.cells = std::max(kMinCells, g.res / kCell);
	g.per = std::max(1, g.res / g.cells);
	g.cells = g.res / g.per;
	g.side_km = map.side() / 1000.0;
	g.cell_km = g.side_km / g.cells;
	const std::size_t n = g.count();
	g.land.assign(n, 0);
	g.rugged.assign(n, 0.0f);
	g.height.assign(n, 0.0f);
	g.grass.assign(n, 0.0f);
	g.desert.assign(n, 0.0f);
	g.arctic.assign(n, 0.0f);
	g.rainforest.assign(n, 0.0f);
	g.dir.resize(n);
	parallel_rows(g.cells, [&](int begin, int end) {
		for (int cy = begin; cy < end; ++cy) {
			for (int cx = 0; cx < g.cells; ++cx) {
				const std::size_t c = std::size_t(cy) * g.cells + cx;
				int land = 0;
				float r = 0, h = 0, a = 0, d = 0, f = 0;
				for (int y = cy * g.per; y < (cy + 1) * g.per; ++y) {
					for (int x = cx * g.per; x < (cx + 1) * g.per; ++x) {
						const std::size_t i = std::size_t(y) * g.res + x;
						if (map.shape()[i] > 0.0f) {
							++land;
							r += map.rugged()[i];
							h += std::max(0.0f, map.elevation()[i]);
							a += map.arctic()[i];
							d += map.desert()[i];
							f += map.rainforest()[i];
						}
					}
				}
				if (land * 2 >= g.per * g.per) {
					const float k = 1.0f / float(land);
					g.land[c] = 1;
					g.rugged[c] = r * k;
					g.height[c] = h * k;
					g.arctic[c] = a * k;
					g.desert[c] = d * k;
					g.rainforest[c] = f * k;
					g.grass[c] = std::max(0.0f, 1.0f - g.arctic[c] - g.desert[c] - g.rainforest[c]);
				}
				g.dir[c] = to_dir(net_direction((cx + 0.5) / g.cells - 0.5, (cy + 0.5) / g.cells - 0.5));
			}
		}
	});
	// Distance to the sea, in cells.
	g.coast.assign(n, Grid::kFar);
	std::vector<std::size_t> front;
	for (std::size_t i = 0; i < n; ++i) {
		if (!g.land[i]) {
			g.coast[i] = 0;
			front.push_back(i);
		}
	}
	for (int d = 1; d < Grid::kFar && !front.empty(); ++d) {
		std::vector<std::size_t> next;
		for (const std::size_t i : front) {
			for (int k = 0; k < 8; ++k) {
				const std::size_t j = g.neighbour(i, k);
				if (g.coast[j] > d) {
					g.coast[j] = d;
					next.push_back(j);
				}
			}
		}
		front.swap(next);
	}
	// Landmasses.
	g.mass.assign(n, -1);
	for (std::size_t i = 0; i < n; ++i) {
		if (!g.land[i] || g.mass[i] >= 0) {
			continue;
		}
		const int id = int(g.mass_size.size());
		int size = 0;
		std::vector<std::size_t> stack{ i };
		g.mass[i] = id;
		while (!stack.empty()) {
			const std::size_t c = stack.back();
			stack.pop_back();
			++size;
			for (int k = 0; k < 8; ++k) {
				const std::size_t j = g.neighbour(c, k);
				if (g.land[j] && g.mass[j] < 0) {
					g.mass[j] = id;
					stack.push_back(j);
				}
			}
		}
		g.mass_size.push_back(size);
	}
	return g;
}

// How hard it is to cross a cell: mountains and high ground make borders.
float border_cost(const Grid &g, std::size_t c) { return 1.0f + 3.0f * g.rugged[c] + 2.0f * g.height[c]; }

// Unweighted distances over land (or `allowed` cells), from `from`. -1 where it can't reach.
std::vector<int> land_steps(const Grid &g, const std::vector<std::size_t> &from, const std::vector<std::uint8_t> &allowed) {
	std::vector<int> out(g.count(), -1);
	std::vector<std::size_t> front;
	for (const std::size_t f : from) {
		out[f] = 0;
		front.push_back(f);
	}
	for (int d = 1; !front.empty(); ++d) {
		std::vector<std::size_t> next;
		for (const std::size_t c : front) {
			for (int k = 0; k < 8; ++k) {
				const std::size_t j = g.neighbour(c, k);
				if (allowed[j] && out[j] < 0) {
					out[j] = d;
					next.push_back(j);
				}
			}
		}
		front.swap(next);
	}
	return out;
}

// Seeds spread as far apart as they can be within `allowed` cells: the first is the farthest
// from a random one, each next one the farthest from all before it.
std::vector<std::size_t> spread_seeds(const Grid &g, const std::vector<std::uint8_t> &allowed, std::size_t start, int count) {
	std::vector<std::size_t> seeds;
	std::vector<int> d = land_steps(g, { start }, allowed);
	std::vector<int> nearest(g.count(), std::numeric_limits<int>::max());
	for (int s = 0; s < count; ++s) {
		std::size_t best = start;
		int far = -1;
		for (std::size_t i = 0; i < d.size(); ++i) {
			const int v = s == 0 ? d[i] : nearest[i];
			if (allowed[i] && d[i] >= 0 && v > far) {
				far = v;
				best = i;
			}
		}
		if (s > 0 && far <= 0) {
			break;
		}
		seeds.push_back(best);
		const std::vector<int> from = land_steps(g, { best }, allowed);
		for (std::size_t i = 0; i < from.size(); ++i) {
			if (from[i] >= 0) {
				nearest[i] = std::min(nearest[i], from[i]);
			}
		}
	}
	return seeds;
}

// Grows owners out from their seeds over `allowed` land, cheapest first, each up to its quota
// (cells; <= 0: no limit). Cells already owned stay as they are.
void grow(const Grid &g, std::vector<int> &owner, const std::vector<std::pair<std::size_t, int>> &seeds,
		const std::vector<int> &quota, const std::vector<std::uint8_t> &allowed) {
	using Item = std::pair<float, std::pair<std::uint32_t, int>>;
	std::priority_queue<Item, std::vector<Item>, std::greater<Item>> open;
	std::vector<int> have(quota.size(), 0);
	for (const auto &[cell, who] : seeds) {
		open.push({ 0.0f, { std::uint32_t(cell), who } });
	}
	while (!open.empty()) {
		const auto [cost, what] = open.top();
		open.pop();
		const std::size_t c = what.first;
		const int who = what.second;
		if (owner[c] != 0 || (quota[std::size_t(who)] > 0 && have[std::size_t(who)] >= quota[std::size_t(who)])) {
			continue;
		}
		owner[c] = who;
		++have[std::size_t(who)];
		for (int k = 0; k < 8; ++k) {
			const std::size_t j = g.neighbour(c, k);
			if (allowed[j] && owner[j] == 0) {
				open.push({ cost + kStep[k] * border_cost(g, j), { std::uint32_t(j), who } });
			}
		}
	}
}

// ------------------------------------------------------------------ names

std::string capitalised(std::string s) {
	if (!s.empty() && s[0] >= 'a' && s[0] <= 'z') {
		s[0] = char(s[0] - 'a' + 'A');
	}
	return s;
}

// Each great power names its places in its own style; minor nations take any of them.
struct NameStyle {
	std::vector<const char *> first, last;
};
const NameStyle &style_of(int great) {
	static const NameStyle kStyles[5] = {
		{ { "hal", "ber", "vik", "ost", "sund", "eld", "grim", "har", "torn", "brek", "lund", "ask" },
			{ "stad", "holm", "berg", "dal", "by", "vik", "ness", "mark", "ford", "fjell", "havn", "lund" } },
		{ { "san", "mira", "cas", "por", "val", "ter", "ala", "cor", "ves", "lu", "sera", "mon" },
			{ "ana", "ora", "ville", "esta", "ino", "ella", "ar", "osa", "ento", "ia", "ona", "al" } },
		{ { "vost", "kras", "bel", "mir", "dob", "zar", "slav", "gor", "tver", "rad", "ost", "vol" },
			{ "grad", "ovo", "insk", "ava", "bor", "ets", "ino", "ograd", "ensk", "itsa", "any", "ov" } },
		{ { "ao", "ka", "shi", "ta", "mi", "hi", "ko", "sa", "na", "yo", "fu", "ri" },
			{ "mura", "hara", "yama", "kawa", "zaki", "no", "shima", "tani", "oka", "da", "ura", "be" } },
		{ { "tar", "esk", "kel", "dor", "bre", "len", "gal", "rin", "cor", "vel", "mar", "sol" },
			{ "any", "ia", "en", "ar", "or", "is", "ova", "eth", "un", "ara", "esh", "el" } },
	};
	return kStyles[std::clamp(great, 0, 4)];
}

std::string make_name(Rng &rng, int great) {
	const NameStyle &s = style_of(great);
	std::string out = s.first[std::size_t(rng.range_int(0, int(s.first.size()) - 1))];
	out += s.last[std::size_t(rng.range_int(0, int(s.last.size()) - 1))];
	return capitalised(out);
}

std::string minor_name(Rng &rng, const std::vector<Nation> &taken) {
	for (int attempt = 0; attempt < 40; ++attempt) {
		const std::string name = make_name(rng, attempt < 30 ? 4 : rng.range_int(0, 4));
		if (std::none_of(taken.begin(), taken.end(), [&](const Nation &n) { return n.name == name; })) {
			return name;
		}
	}
	return "Free State " + std::to_string(taken.size());
}

// ------------------------------------------------------------------ routes

// A* over land cells. `cost(c)`: what crossing cell c costs per step (kInf: never). Stops at the
// goal or, with `goal_any`, at the first cell it accepts. Returns the cells, from start to end.
template <typename Cost, typename Goal>
std::vector<std::size_t> find_path(const Grid &g, std::size_t start, std::size_t goal, Cost cost, Goal goal_any, std::size_t most_cells) {
	using Item = std::pair<float, std::uint32_t>;
	std::priority_queue<Item, std::vector<Item>, std::greater<Item>> open;
	std::vector<float> spent(g.count(), kInf);
	std::vector<std::uint32_t> from(g.count(), std::numeric_limits<std::uint32_t>::max());
	const float per_angle = 1.0f / std::max(1e-9f, g.cell_angle());
	const bool directed = goal != std::size_t(-1);
	const auto guess = [&](std::size_t c) { return directed ? angle_between(g.dir[c], g.dir[goal]) * per_angle * 0.98f : 0.0f; };
	spent[start] = 0.0f;
	open.push({ guess(start), std::uint32_t(start) });
	std::size_t seen = 0;
	std::size_t end = std::size_t(-1);
	while (!open.empty()) {
		const auto [f, cell] = open.top();
		open.pop();
		const std::size_t c = cell;
		if (f - guess(c) > spent[c] + 1e-4f) {
			continue;
		}
		if ((directed && c == goal) || (!directed && c != start && goal_any(c))) {
			end = c;
			break;
		}
		if (++seen > most_cells) {
			break;
		}
		for (int k = 0; k < 8; ++k) {
			const std::size_t j = g.neighbour(c, k);
			const float step = cost(j);
			if (!(step < kInf)) {
				continue;
			}
			const float s = spent[c] + kStep[k] * step;
			if (s < spent[j]) {
				spent[j] = s;
				from[j] = std::uint32_t(c);
				open.push({ s + guess(j), std::uint32_t(j) });
			}
		}
	}
	std::vector<std::size_t> path;
	if (end == std::size_t(-1)) {
		return path;
	}
	for (std::size_t c = end; c != start; c = from[c]) {
		path.push_back(c);
	}
	path.push_back(start);
	std::reverse(path.begin(), path.end());
	return path;
}

// Douglas-Peucker on x, y pairs.
void simplify(const std::vector<float> &in, float tolerance, std::vector<float> &out) {
	const std::size_t n = in.size() / 2;
	if (n <= 2) {
		out = in;
		return;
	}
	std::vector<std::uint8_t> keep(n, 0);
	keep[0] = keep[n - 1] = 1;
	std::vector<std::pair<std::size_t, std::size_t>> stack{ { 0, n - 1 } };
	while (!stack.empty()) {
		const auto [a, b] = stack.back();
		stack.pop_back();
		const float ax = in[a * 2], ay = in[a * 2 + 1], bx = in[b * 2], by = in[b * 2 + 1];
		const float dx = bx - ax, dy = by - ay;
		const float len = std::max(1e-6f, std::sqrt(dx * dx + dy * dy));
		float far = 0.0f;
		std::size_t at = a;
		for (std::size_t i = a + 1; i < b; ++i) {
			const float d = std::fabs((in[i * 2] - ax) * dy - (in[i * 2 + 1] - ay) * dx) / len;
			if (d > far) {
				far = d;
				at = i;
			}
		}
		if (far > tolerance) {
			keep[at] = 1;
			stack.push_back({ a, at });
			stack.push_back({ at, b });
		}
	}
	out.clear();
	for (std::size_t i = 0; i < n; ++i) {
		if (keep[i]) {
			out.push_back(in[i * 2]);
			out.push_back(in[i * 2 + 1]);
		}
	}
}

// A path of cells as routes: split where it goes over an edge of the map, ends at the given places.
void add_route(const Grid &g, Politics &p, RouteKind kind, const std::vector<std::size_t> &cells, float x0, float y0, float x1, float y1) {
	if (cells.size() < 2) {
		return;
	}
	std::vector<float> run;
	const auto flush = [&]() {
		if (run.size() >= 4) {
			Route r;
			r.kind = std::uint8_t(kind);
			simplify(run, float(g.cell_km) * 0.45f, r.points);
			p.routes.push_back(std::move(r));
		}
		run.clear();
	};
	for (std::size_t k = 0; k < cells.size(); ++k) {
		float x, y;
		g.centre_km(cells[k], x, y);
		if (k == 0) {
			x = x0;
			y = y0;
		} else if (k + 1 == cells.size()) {
			x = x1;
			y = y1;
		}
		if (!run.empty()) {
			const float px = run[run.size() - 2], py = run[run.size() - 1];
			if (std::fabs(px - x) > 3.0f * float(g.cell_km) || std::fabs(py - y) > 3.0f * float(g.cell_km)) {
				flush(); // over the edge: the map goes on mirrored there
			}
		}
		run.push_back(x);
		run.push_back(y);
	}
	flush();
}

float distance_km(float ax, float ay, float bx, float by) { return std::sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by)); }

// ------------------------------------------------------------------ the derived parts

// e^x from additions and multiplications alone, so it is the same on every computer.
float exp_of(float x) {
	double y = double(std::clamp(x, -20.0f, 20.0f)) / 256.0;
	double sum = 1.0 + y * (1.0 + y * (0.5 + y * (1.0 / 6.0 + y * (1.0 / 24.0))));
	for (int i = 0; i < 8; ++i) {
		sum *= sum;
	}
	return float(sum);
}

struct Derive {
	WorldMap &map;
	Politics &p;
	Grid g;
	std::vector<int> owner;     // per cell
	std::vector<float> density; // people per cell, relative
	std::vector<float> ore, oil;
	Rng rng;

	Derive(WorldMap &m) : map(m), p(m.politics()), g(make_grid(m)), rng(m.settings().seed ^ 0xD3B1A7C5E2F40917ull) {}

	// The owner of each cell: whoever owns most of its land.
	void cell_owners() {
		owner.assign(g.count(), 0);
		const std::size_t nations = p.nations.size();
		parallel_rows(g.cells, [&](int begin, int end) {
			std::vector<int> votes(nations, 0);
			for (int cy = begin; cy < end; ++cy) {
				for (int cx = 0; cx < g.cells; ++cx) {
					const std::size_t c = std::size_t(cy) * g.cells + cx;
					if (!g.land[c]) {
						continue;
					}
					std::fill(votes.begin(), votes.end(), 0);
					for (int y = cy * g.per; y < (cy + 1) * g.per; ++y) {
						for (int x = cx * g.per; x < (cx + 1) * g.per; ++x) {
							const std::size_t i = std::size_t(y) * g.res + x;
							if (map.shape()[i] > 0.0f && map.nation()[i] < nations) {
								++votes[map.nation()[i]];
							}
						}
					}
					int best = 0;
					for (std::size_t k = 1; k < nations; ++k) {
						best = votes[k] > votes[std::size_t(best)] ? int(k) : best;
					}
					owner[c] = votes[std::size_t(best)] > 0 ? best : 0;
				}
			}
		});
	}

	void resources() {
		const std::uint32_t ore_seed = rng.next_u32();
		const std::uint32_t oil_seed = rng.next_u32();
		const std::uint32_t people_seed = rng.next_u32();
		const int waves = net_cells(std::max(4.0, g.side_km / 180.0));
		density.assign(g.count(), 0.0f);
		ore.assign(g.count(), 0.0f);
		oil.assign(g.count(), 0.0f);
		for (std::size_t c = 0; c < g.count(); ++c) {
			if (!g.land[c]) {
				continue;
			}
			const double u = (double(c % g.cells) + 0.5) / g.cells - 0.5;
			const double v = (double(c / g.cells) + 0.5) / g.cells - 0.5;
			const float r = g.rugged[c];
			// The cold is rich in ore, and hardly anybody lives there; oil lies under deserts and off coasts.
			ore[c] = (1.0f + 0.35f * g.arctic[c]) * smoothstep(0.25f, 0.55f, r) * (1.0f - smoothstep(0.8f, 1.0f, r)) * smoothstep(0.0f, 0.6f, net_fbm(ore_seed, u, v, waves, 3) + 0.25f);
			const float coastal = exp_of(-float(g.coast[c]) / 3.0f);
			oil[c] = (0.8f * g.desert[c] + 0.35f * coastal + 0.15f * g.grass[c]) * smoothstep(0.15f, 0.65f, net_fbm(oil_seed, u, v, waves, 3) + 0.2f);
			if (under_ice(c)) {
				ore[c] = oil[c] = 0.0f;
			}
			const float suits = g.grass[c] + 0.35f * g.rainforest[c] + 0.12f * g.desert[c] + 0.03f * g.arctic[c];
			const float flat = (1.0f - r) * (1.0f - r);
			const float low = 1.0f - smoothstep(0.15f, 0.55f, g.height[c]);
			const float wobble = 0.7f + 0.3f * net_fbm(people_seed, u, v, waves * 2, 2);
			density[c] = under_ice(c) ? 0.0f : std::max(0.0f, suits * flat * low * (1.0f + 0.9f * coastal) * wobble);
		}
	}

	// Ore and oil gather in hubs: the best spots of each nation, spaced apart. Towns grow there.
	struct Hub {
		std::size_t cell;
		int nation;
		bool oil;
	};
	std::vector<Hub> hubs;
	void find_hubs() {
		const float spacing = 8.0f;
		for (int pass = 0; pass < 2; ++pass) {
			const std::vector<float> &field = pass == 0 ? ore : oil;
			std::vector<std::size_t> order;
			for (std::size_t c = 0; c < g.count(); ++c) {
				if (owner[c] > 0 && field[c] > 0.35f) {
					order.push_back(c);
				}
			}
			std::sort(order.begin(), order.end(), [&](std::size_t a, std::size_t b) { return field[a] != field[b] ? field[a] > field[b] : a < b; });
			std::vector<int> taken(p.nations.size(), 0);
			for (const std::size_t c : order) {
				const int n = owner[c];
				const int most = p.nations[std::size_t(n)].great >= 0 ? (pass == 0 ? 3 : 2) : 1;
				if (taken[std::size_t(n)] >= most) {
					continue;
				}
				const bool clear = std::all_of(hubs.begin(), hubs.end(), [&](const Hub &h) {
					return angle_between(g.dir[h.cell], g.dir[c]) / g.cell_angle() >= spacing;
				});
				if (clear) {
					hubs.push_back({ c, n, pass == 1 });
					++taken[std::size_t(n)];
				}
			}
		}
		// People follow the work.
		for (const Hub &h : hubs) {
			for (int dy = -6; dy <= 6; ++dy) {
				for (int dx = -6; dx <= 6; ++dx) {
					const std::size_t c = g.at(std::int64_t(h.cell % g.cells) + dx, std::int64_t(h.cell / g.cells) + dy);
					if (g.land[c] && !under_ice(c)) {
						const float level = 1.0f - smoothstep(0.2f, 0.7f, g.rugged[c]); // a few miners live up there, the rest below
						density[c] += (0.04f + 0.86f * level) * exp_of(-float(dx * dx + dy * dy) / 18.0f);
					}
				}
			}
		}
	}

	float local_density(std::size_t c) const {
		float sum = 0.0f;
		for (int dy = -2; dy <= 2; ++dy) {
			for (int dx = -2; dx <= 2; ++dx) {
				sum += density[g.at(std::int64_t(c % g.cells) + dx, std::int64_t(c / g.cells) + dy)];
			}
		}
		return sum / 25.0f;
	}

	bool owned_land(float x_km, float y_km, int nation) const {
		if (!map.is_land(x_km, y_km)) {
			return false;
		}
		const double side = map.side() / 1000.0;
		double x = x_km, y = y_km;
		wrap_place(x, y, side);
		const int px = std::clamp(int((x / side + 0.5) * g.res), 0, g.res - 1);
		const int py = std::clamp(int((y / side + 0.5) * g.res), 0, g.res - 1);
		return map.nation()[std::size_t(py) * g.res + px] == nation;
	}

	// The point of the nation's land nearest (x, y) within about a cell, that is clearly above the
	// sea (a few metres up). False if there is none.
	bool land_spot(float x, float y, int nation, float &out_x, float &out_y) const {
		if (owned_land(x, y, nation) && map.elevation_m(x, y) > 3.0f) {
			out_x = x;
			out_y = y;
			return true;
		}
		const double side = map.side() / 1000.0;
		const double pixel = side / g.res;
		const int reach = g.per + 1;
		float far = kInf;
		for (int dy = -reach; dy <= reach; ++dy) {
			for (int dx = -reach; dx <= reach; ++dx) {
				const float tx = x + float(dx * pixel);
				const float ty = y + float(dy * pixel);
				const float d = float(dx * dx + dy * dy);
				if (d < far && owned_land(tx, ty, nation) && map.elevation_m(tx, ty) > 3.0f) {
					far = d;
					out_x = tx;
					out_y = ty;
				}
			}
		}
		return far < kInf;
	}

	// A place near (x, y) on the nation's land, `away` km off in a random direction if it can.
	void place_near(float x, float y, float away, int nation, float &out_x, float &out_y) {
		for (int attempt = 0; attempt < 8; ++attempt) {
			float dx = rng.range(-1.0f, 1.0f);
			float dy = rng.range(-1.0f, 1.0f);
			const float length = std::max(0.05f, std::sqrt(dx * dx + dy * dy));
			const float tx = x + dx / length * away;
			const float ty = y + dy / length * away;
			if (owned_land(tx, ty, nation) && map.elevation_m(tx, ty) > 3.0f) {
				out_x = tx;
				out_y = ty;
				return;
			}
		}
		out_x = x;
		out_y = y;
	}

	void settlements() {
		double land_km2 = 0.0;
		std::vector<double> people(p.nations.size(), 0.0);
		std::vector<std::vector<std::size_t>> cells(p.nations.size());
		for (std::size_t c = 0; c < g.count(); ++c) {
			if (owner[c] > 0) {
				land_km2 += g.cell_km * g.cell_km;
				people[std::size_t(owner[c])] += density[c];
				cells[std::size_t(owner[c])].push_back(c);
			}
		}
		double all_people = 0.0;
		for (const double v : people) {
			all_people += v;
		}
		if (all_people <= 0.0) {
			return;
		}
		const int total = std::clamp(int(land_km2 / 38.0), 12, 2500);
		for (std::size_t n = 1; n < p.nations.size(); ++n) {
			Nation &nation = p.nations[n];
			const std::vector<std::size_t> &mine = cells[n];
			if (mine.size() < 2) {
				continue;
			}
			const double area = double(mine.size()) * g.cell_km * g.cell_km;
			int want = int(std::lround(total * people[n] / all_people));
			want = std::max(want, nation.great >= 0 ? 6 : 2);
			want = std::min<int>(want, int(mine.size()) / 2 + 1);
			const float spacing = float(0.5 * std::sqrt(area / want));
			const float per_town_km2 = float(area / want);
			// The capital first, where many live, well inside the country and on open land: ore draws people
			// into the mountains, but no great city has room there.
			std::vector<std::uint8_t> inside(g.count(), 0);
			std::vector<std::size_t> edge;
			for (const std::size_t c : mine) {
				inside[c] = 1;
			}
			for (const std::size_t c : mine) {
				for (int k = 0; k < 4; ++k) {
					if (!inside[g.neighbour(c, k)]) {
						edge.push_back(c);
						break;
					}
				}
			}
			const std::vector<int> depth = land_steps(g, edge, inside);
			std::size_t capital = mine.front();
			float best = -1.0f;
			for (const std::size_t c : mine) {
				const float score = (0.2f + local_density(c)) * std::min(1.0f, float(std::max(0, depth[c])) / 6.0f + 0.05f) * room_for_a_city(c);
				if (score > best) {
					best = score;
					capital = c;
				}
			}
			struct Pick {
				std::size_t cell;
				float key;
			};
			std::vector<Pick> picks;
			for (const std::size_t c : mine) {
				picks.push_back({ c, density[c] * (0.3f + 0.7f * rng.uniform()) });
			}
			std::sort(picks.begin(), picks.end(), [](const Pick &a, const Pick &b) { return a.key != b.key ? a.key > b.key : a.cell < b.cell; });
			std::vector<std::size_t> chosen{ capital };
			for (const Pick &pick : picks) {
				if (int(chosen.size()) >= want || pick.key <= 0.0f) {
					break;
				}
				float px, py;
				g.centre_km(pick.cell, px, py);
				const bool clear = std::all_of(chosen.begin(), chosen.end(), [&](std::size_t c) {
					return angle_between(g.dir[c], g.dir[pick.cell]) / g.cell_angle() * float(g.cell_km) >= spacing;
				});
				if (clear) {
					chosen.push_back(pick.cell);
				}
			}
			const std::size_t first = p.settlements.size();
			float most = 0.0f;
			for (std::size_t k = 0; k < chosen.size(); ++k) {
				const std::size_t c = chosen[k];
				Settlement s;
				s.nation = std::uint8_t(n);
				s.seed = rng.next_u32();
				float x, y;
				g.centre_km(c, x, y);
				const float jx = x + rng.range(-0.4f, 0.4f) * float(g.cell_km);
				const float jy = y + rng.range(-0.4f, 0.4f) * float(g.cell_km);
				if (!land_spot(jx, jy, int(n), s.x_km, s.y_km) && !land_spot(x, y, int(n), s.x_km, s.y_km)) {
					if (k == 0) {
						break; // no capital, no towns: the checks will say so
					}
					continue;
				}
				const float spread = rng.range(-1.0f, 1.0f) + rng.range(-1.0f, 1.0f) + rng.range(-1.0f, 1.0f);
				s.population = local_density(c) * per_town_km2 * 60.0f * exp_of(0.75f * spread) * (g.coast[c] <= 1 ? 1.4f : 1.0f);
				for (const Hub &h : hubs) {
					if (h.nation == int(n) && angle_between(g.dir[h.cell], g.dir[c]) / g.cell_angle() < 5.0f) {
						s.population *= 2.2f;
						s.flags |= kHub;
					}
				}
				s.population = std::clamp(s.population, 90.0f, people_within(widest(c)));
				if (g.coast[c] <= 1) {
					s.flags |= kPort;
				}
				most = std::max(most, s.population);
				Rng names(s.seed);
				s.name = make_name(names, nation.great >= 0 ? nation.great : 4);
				p.settlements.push_back(s);
			}
			if (p.settlements.size() == first) {
				continue;
			}
			// Kinds from the size; the capital is the largest, and a great power has cities.
			Settlement &cap = p.settlements[first];
			cap.population = std::clamp(most * 1.6f, nation.great >= 0 ? 120000.0f : 18000.0f, people_within(3.2f));
			cap.kind = std::uint8_t(SettlementKind::Capital);
			nation.capital_x_km = cap.x_km;
			nation.capital_y_km = cap.y_km;
			std::vector<std::size_t> by_size;
			for (std::size_t k = first + 1; k < p.settlements.size(); ++k) {
				by_size.push_back(k);
			}
			std::sort(by_size.begin(), by_size.end(), [&](std::size_t a, std::size_t b) { return p.settlements[a].population > p.settlements[b].population; });
			std::vector<std::size_t> cities{ g.cell_of(cap.x_km, cap.y_km) };
			for (const std::size_t at : by_size) {
				Settlement &s = p.settlements[at];
				const std::size_t c = g.cell_of(s.x_km, s.y_km);
				// Cities stand well apart, on open ground that can feed them.
				const bool apart = std::all_of(cities.begin(), cities.end(), [&](std::size_t o) {
					return angle_between(g.dir[o], g.dir[c]) / g.cell_angle() * float(g.cell_km) >= 11.0f;
				});
				const bool can = apart && people_within(widest(c)) >= 40000.0f;
				if (nation.great >= 0 && cities.size() < 3 && can) {
					s.population = std::max(s.population, 40000.0f);
				}
				if (!can) {
					s.population = std::min(s.population, 15000.0f);
				}
				s.kind = std::uint8_t(s.population >= 40000.0f ? SettlementKind::City : (s.population >= 2500.0f ? SettlementKind::Town : SettlementKind::Village));
				if (s.population >= 40000.0f) {
					cities.push_back(c);
				}
				if (s.kind == std::uint8_t(SettlementKind::Village)) {
					s.flags &= std::uint8_t(~kPort); // a village has a jetty at most
				}
			}
			for (std::size_t k = first; k < p.settlements.size(); ++k) {
				Settlement &s = p.settlements[k];
				s.radius_km = std::clamp(0.22f * std::sqrt(s.population / 1000.0f), 0.07f, 3.2f);
			}
		}
	}

	// Cold coasts lie under an ice shelf for some kilometres inland (WorldSurface::ice_shelf).
	bool under_ice(std::size_t c) const { return g.arctic[c] > 0.55f && float(g.coast[c]) * float(g.cell_km) * 1000.0f < 0.8f * kShelfReach; }

	// 0..1: how open the land is over the few kilometres that a city takes up. Never quite 0, and
	// still more where it is calmer: a country all of mountains has its capital in the widest valley.
	float room_for_a_city(std::size_t c) const {
		float rugged = 0.0f, most = 0.0f;
		int dry = 0;
		for (int dy = -1; dy <= 1; ++dy) {
			for (int dx = -1; dx <= 1; ++dx) {
				const std::size_t at = g.at(std::int64_t(c % g.cells) + dx, std::int64_t(c / g.cells) + dy);
				rugged += g.rugged[at] / 9.0f;
				most = std::max(most, g.rugged[at]);
				dry += g.land[at] ? 1 : 0;
			}
		}
		const float rough = 0.6f * rugged + 0.4f * most, calm = std::max(0.02f, 1.0f - rough);
		const float open = 1.0f - smoothstep(0.08f, 0.45f, rough);
		return (0.04f * calm * calm * calm * calm + open) * (float(dry) / 9.0f) * (1.0f - 0.8f * g.arctic[c]) * (under_ice(c) ? 0.001f : 1.0f);
	}

	// How far from its middle a settlement may reach there, in km: the land feeds and carries only so many.
	float widest(std::size_t c) const {
		float most = g.desert[c] > 0.5f ? 2.0f : 3.2f;
		most = g.rainforest[c] > 0.5f ? 1.25f : most;
		most = g.arctic[c] > 0.5f ? 1.0f : most;
		return g.rugged[c] > 0.45f ? std::min(most, 0.8f) : most;
	}
	static float people_within(float radius_km) { return radius_km * radius_km / (0.22f * 0.22f) * 1000.0f; }

	bool rail = false; // what route_cost() is for
	std::vector<std::uint8_t> on_road, on_rail;
	float route_cost(std::size_t c, int nation_of_start) const {
		if (!g.land[c]) {
			return kInf;
		}
		// Steepness: how much the ground rises toward the next cells, as a grade.
		float rise = 0.0f;
		for (int k = 0; k < 4; ++k) {
			rise = std::max(rise, std::fabs(g.height[c] - g.height[g.neighbour(c, k)]));
		}
		const float grade = rise * WorldMap::kMaxLandMeters / float(g.cell_km * 1000.0);
		float cost = 1.0f + (rail ? 9.0f : 4.0f) * g.rugged[c] + (rail ? 90.0f : 30.0f) * grade;
		if (owner[c] != nation_of_start) {
			cost += rail ? 3.0f : 1.0f;
		}
		if ((rail ? on_rail : on_road)[c]) {
			cost *= 0.35f; // join what is there
		}
		return cost;
	}

	void mark(const std::vector<std::size_t> &cells, std::vector<std::uint8_t> &on) {
		for (const std::size_t c : cells) {
			on[c] = 1;
		}
	}

	// Joins places with a minimum spanning tree (within a landmass) and a few more links, then
	// lays each link over the ground.
	void network(const std::vector<int> &places, bool rails, RouteKind kind) {
		rail = rails;
		const std::size_t n = places.size();
		if (n < 2) {
			return;
		}
		std::vector<std::size_t> cell(n);
		for (std::size_t i = 0; i < n; ++i) {
			const Settlement &s = p.settlements[std::size_t(places[i])];
			cell[i] = g.cell_of(s.x_km, s.y_km);
		}
		const auto apart = [&](std::size_t a, std::size_t b) { return angle_between(g.dir[cell[a]], g.dir[cell[b]]); };
		const auto same_mass = [&](std::size_t a, std::size_t b) { return g.mass[cell[a]] >= 0 && g.mass[cell[a]] == g.mass[cell[b]]; };
		// Prim's tree per landmass.
		std::vector<std::pair<std::size_t, std::size_t>> links;
		std::vector<std::uint8_t> in(n, 0);
		for (std::size_t root = 0; root < n; ++root) {
			if (in[root]) {
				continue;
			}
			in[root] = 1;
			std::vector<float> best(n, kInf);
			std::vector<std::size_t> via(n, root);
			for (std::size_t i = 0; i < n; ++i) {
				if (!in[i] && same_mass(root, i)) {
					best[i] = apart(root, i);
				}
			}
			for (;;) {
				std::size_t next = n;
				for (std::size_t i = 0; i < n; ++i) {
					if (!in[i] && best[i] < kInf && (next == n || best[i] < best[next])) {
						next = i;
					}
				}
				if (next == n) {
					break;
				}
				in[next] = 1;
				links.push_back({ via[next], next });
				for (std::size_t i = 0; i < n; ++i) {
					if (!in[i] && same_mass(next, i) && apart(next, i) < best[i]) {
						best[i] = apart(next, i);
						via[i] = next;
					}
				}
			}
		}
		// A few loops: each place also to its second nearest, if that is not much further.
		if (!rails) {
			for (std::size_t i = 0; i < n; ++i) {
				std::vector<std::pair<float, std::size_t>> near;
				for (std::size_t j = 0; j < n; ++j) {
					if (j != i && same_mass(i, j)) {
						near.push_back({ apart(i, j), j });
					}
				}
				std::sort(near.begin(), near.end());
				if (near.size() >= 2 && near[1].first < near[0].first * 1.6f) {
					const auto link = std::make_pair(std::min(i, near[1].second), std::max(i, near[1].second));
					const bool known = std::any_of(links.begin(), links.end(), [&](const auto &l) {
						return std::min(l.first, l.second) == link.first && std::max(l.first, l.second) == link.second;
					});
					if (!known) {
						links.push_back(link);
					}
				}
			}
		}
		std::vector<std::uint8_t> &on = rails ? on_rail : on_road;
		for (const auto &[a, b] : links) {
			const Settlement &sa = p.settlements[std::size_t(places[a])];
			const Settlement &sb = p.settlements[std::size_t(places[b])];
			const int from_nation = sa.nation;
			const std::size_t limit = std::size_t(std::min<double>(double(g.count()), 40.0 * (apart(a, b) / g.cell_angle() + 10.0) * (apart(a, b) / g.cell_angle() + 10.0)));
			const std::vector<std::size_t> path = find_path(g, cell[a], cell[b], [&](std::size_t c) { return route_cost(c, from_nation); },
					[](std::size_t) { return false; }, limit);
			if (path.empty()) {
				continue;
			}
			mark(path, on);
			if (rails) {
				add_route(g, p, kind, path, sa.x_km, sa.y_km, sb.x_km, sb.y_km);
			} else {
				join(path, kind);
			}
			p.settlements[std::size_t(places[a])].flags |= rails ? kRail : kRoad;
			p.settlements[std::size_t(places[b])].flags |= rails ? kRail : kRoad;
		}
	}

	// The roads as a net: which cells are joined to which, and by what. Ways that run together are one.
	std::map<std::uint32_t, std::vector<std::pair<std::uint32_t, RouteKind>>> joined;
	void join(const std::vector<std::size_t> &cells, RouteKind kind) {
		const auto put = [&](std::size_t a, std::size_t b) {
			auto &to = joined[std::uint32_t(a)];
			for (auto &[cell, as] : to) {
				if (cell == b) {
					as = std::min(as, kind); // the better road
					return;
				}
			}
			to.push_back({ std::uint32_t(b), kind });
		};
		for (std::size_t k = 1; k < cells.size(); ++k) {
			put(cells[k - 1], cells[k]);
			put(cells[k], cells[k - 1]);
		}
	}

	// A road from each crossing or settlement to the next.
	void lay_roads() {
		std::map<std::uint32_t, int> lives; // the largest settlement of a cell
		for (std::size_t k = 0; k < p.settlements.size(); ++k) {
			const std::uint32_t c = std::uint32_t(g.cell_of(p.settlements[k].x_km, p.settlements[k].y_km));
			const auto [entry, added] = lives.try_emplace(c, int(k));
			if (!added) { // a second one there: a lane from the one to the other
				Settlement &s = p.settlements[k];
				const Settlement &o = p.settlements[std::size_t(entry->second)];
				Route r;
				r.kind = std::uint8_t(RouteKind::DirtRoad);
				r.points = { s.x_km, s.y_km, o.x_km, o.y_km };
				r.from = int(p.crossings.size());
				p.crossings.push_back({ s.x_km, s.y_km, int(k) });
				r.to = crossing(std::uint32_t(c), entry->second);
				p.routes.push_back(std::move(r));
				s.flags |= kRoad;
			}
		}
		const auto ends = [&](std::uint32_t c) {
			const auto &to = joined[c];
			return to.size() != 2 || to[0].second != to[1].second || lives.count(c) > 0;
		};
		std::set<std::pair<std::uint32_t, std::uint32_t>> done;
		for (const auto &[start, to] : joined) {
			if (!ends(start)) {
				continue;
			}
			for (const auto &[second, kind] : to) {
				if (done.count({ start, second }) > 0) {
					continue;
				}
				std::vector<std::uint32_t> cells{ start, second };
				while (!ends(cells.back()) && cells.back() != start) {
					const auto &next = joined[cells.back()];
					cells.push_back(next[0].first == cells[cells.size() - 2] ? next[1].first : next[0].first);
				}
				for (std::size_t k = 1; k < cells.size(); ++k) {
					done.insert({ cells[k - 1], cells[k] });
					done.insert({ cells[k], cells[k - 1] });
				}
				lay_road(cells, kind, lives);
			}
		}
	}
	std::map<std::uint32_t, int> crossing_of;
	int crossing(std::uint32_t cell, int settlement) {
		const auto [entry, added] = crossing_of.try_emplace(cell, int(p.crossings.size()));
		if (added) {
			Crossing c;
			c.settlement = settlement;
			if (settlement >= 0) {
				c.x_km = p.settlements[std::size_t(settlement)].x_km;
				c.y_km = p.settlements[std::size_t(settlement)].y_km;
			} else {
				g.centre_km(cell, c.x_km, c.y_km);
			}
			p.crossings.push_back(c);
		}
		return entry->second;
	}
	void lay_road(const std::vector<std::uint32_t> &cells, RouteKind kind, const std::map<std::uint32_t, int> &lives) {
		std::vector<std::uint32_t> run;
		const auto flush = [&]() {
			if (run.size() >= 2) {
				const auto node = [&](std::uint32_t c) {
					const auto found = lives.find(c);
					return crossing(c, found != lives.end() ? found->second : -1);
				};
				Route r;
				r.kind = std::uint8_t(kind);
				r.from = node(run.front());
				r.to = node(run.back());
				std::vector<float> points;
				for (std::size_t k = 0; k < run.size(); ++k) {
					float x, y;
					g.centre_km(run[k], x, y);
					if (k == 0 || k + 1 == run.size()) {
						const Crossing &c = p.crossings[std::size_t(k == 0 ? r.from : r.to)];
						x = c.x_km;
						y = c.y_km;
					}
					points.insert(points.end(), { x, y });
				}
				simplify(points, float(g.cell_km) * 0.45f, r.points);
				p.routes.push_back(std::move(r));
			}
			run.clear();
		};
		for (const std::uint32_t c : cells) {
			if (!run.empty()) { // over the edge: the map goes on mirrored there
				const int dx = int(c % std::uint32_t(g.cells)) - int(run.back() % std::uint32_t(g.cells));
				const int dy = int(c / std::uint32_t(g.cells)) - int(run.back() / std::uint32_t(g.cells));
				if (std::abs(dx) > 1 || std::abs(dy) > 1) {
					flush();
				}
			}
			run.push_back(c);
		}
		flush();
	}

	void routes() {
		joined.clear();
		crossing_of.clear();
		on_road.assign(g.count(), 0);
		on_rail.assign(g.count(), 0);
		// Rails: cities, capitals and the towns at the hubs and harbours, all over each landmass.
		std::vector<int> rail_places, road_places, villages;
		for (std::size_t k = 0; k < p.settlements.size(); ++k) {
			const Settlement &s = p.settlements[k];
			if (s.kind >= std::uint8_t(SettlementKind::City) || (s.kind == std::uint8_t(SettlementKind::Town) && (s.flags & (kHub | kPort)))) {
				rail_places.push_back(int(k));
			}
			if (s.kind >= std::uint8_t(SettlementKind::Town)) {
				road_places.push_back(int(k));
			} else {
				villages.push_back(int(k));
			}
		}
		network(rail_places, true, RouteKind::Rail);
		network(road_places, false, RouteKind::Road);
		// Dirt roads: each village to the nearest road (or town) close by.
		rail = false;
		std::vector<std::uint8_t> town(g.count(), 0);
		for (const int k : road_places) {
			town[g.cell_of(p.settlements[std::size_t(k)].x_km, p.settlements[std::size_t(k)].y_km)] = 1;
		}
		std::vector<std::uint8_t> dirt(g.count(), 0);
		for (const int k : villages) {
			Settlement &s = p.settlements[std::size_t(k)];
			const std::size_t start = g.cell_of(s.x_km, s.y_km);
			if (on_road[start] || dirt[start] || town[start]) {
				s.flags |= kRoad;
				continue;
			}
			const int nation = s.nation;
			const std::vector<std::size_t> path = find_path(g, start, std::size_t(-1), [&](std::size_t c) { return route_cost(c, nation); },
					[&](std::size_t c) { return on_road[c] || dirt[c] || town[c]; }, 900);
			if (path.empty()) {
				continue;
			}
			mark(path, dirt);
			join(path, RouteKind::DirtRoad);
			s.flags |= kRoad;
		}
		lay_roads();
	}

	void add_site(SiteKind kind, int settlement, float away) {
		const Settlement &s = p.settlements[std::size_t(settlement)];
		Site site;
		site.kind = std::uint8_t(kind);
		site.nation = s.nation;
		site.settlement = settlement;
		place_near(s.x_km, s.y_km, away, s.nation, site.x_km, site.y_km);
		if (kind == SiteKind::Dock || kind == SiteKind::Shipyard) { // at the water
			const std::size_t c = g.cell_of(s.x_km, s.y_km);
			float bx = s.x_km, by = s.y_km, far = kInf;
			for (int dy = -3; dy <= 3; ++dy) {
				for (int dx = -3; dx <= 3; ++dx) {
					const std::size_t j = g.at(std::int64_t(c % g.cells) + dx, std::int64_t(c / g.cells) + dy);
					if (g.land[j] && g.coast[j] == 1 && owner[j] == s.nation) {
						float x, y;
						g.centre_km(j, x, y);
						const float d = distance_km(x, y, s.x_km, s.y_km);
						if (d < far && d < 4.0f * float(g.cell_km)) {
							far = d;
							bx = x;
							by = y;
						}
					}
				}
			}
			site.x_km = bx;
			site.y_km = by;
		}
		p.sites.push_back(site);
	}

	void sites() {
		for (std::size_t n = 1; n < p.nations.size(); ++n) {
			const bool great = p.nations[n].great >= 0;
			std::vector<int> mine;
			for (std::size_t k = 0; k < p.settlements.size(); ++k) {
				if (p.settlements[k].nation == n) {
					mine.push_back(int(k));
				}
			}
			if (mine.empty()) {
				continue;
			}
			std::sort(mine.begin(), mine.end(), [&](int a, int b) { return p.settlements[std::size_t(a)].population > p.settlements[std::size_t(b)].population; });
			const auto kind_of = [&](int k) { return SettlementKind(p.settlements[std::size_t(k)].kind); };
			const auto radius = [&](int k) { return p.settlements[std::size_t(k)].radius_km; };
			const auto cell = [&](int k) { return g.cell_of(p.settlements[std::size_t(k)].x_km, p.settlements[std::size_t(k)].y_km); };
			// Harbours: the largest ports; the first of them build ships.
			int shipyards = 0, docks = 0;
			for (const int k : mine) {
				if ((p.settlements[std::size_t(k)].flags & kPort) && docks < (great ? 10 : 3)) {
					add_site(SiteKind::Dock, k, 0.0f);
					++docks;
					if (shipyards < (great ? 2 : 1) && kind_of(k) >= SettlementKind::City) {
						add_site(SiteKind::Shipyard, k, 0.0f);
						++shipyards;
					}
				}
			}
			// Research in the capital and the largest city.
			if (great) {
				add_site(SiteKind::Research, mine[0], radius(mine[0]) * 0.6f);
				if (mine.size() > 1) {
					add_site(SiteKind::Research, mine[1], radius(mine[1]) * 0.6f);
				}
			}
			// Things are made where many people live in a mild climate; in hot, wet or frozen land there is
			// less of it, and more of what comes out of the ground.
			float turn = 0.5f;
			int factories = 0;
			for (const int k : mine) {
				if (kind_of(k) == SettlementKind::Village || factories >= (great ? 14 : 4)) {
					break;
				}
				const std::size_t c = cell(k);
				const float suits = std::clamp(1.0f - 0.6f * g.rainforest[c] - 0.7f * g.arctic[c] - 0.45f * g.desert[c], 0.15f, 1.0f);
				turn += suits * (kind_of(k) >= SettlementKind::City ? 1.0f : 0.5f);
				if (turn >= 1.0f || (factories == 0 && k == mine[0])) {
					turn = std::max(0.0f, turn - 1.0f);
					add_site(SiteKind::Factory, k, radius(k) * 1.1f);
					++factories;
				}
			}
			// What the ground gives, where it lies; steelworks and refineries in the nearest town.
			for (const Hub &h : hubs) {
				if (h.nation != int(n)) {
					continue;
				}
				Site pit;
				pit.kind = std::uint8_t(h.oil ? SiteKind::OilField : SiteKind::Mine);
				pit.nation = std::uint8_t(n);
				float hx, hy;
				g.centre_km(h.cell, hx, hy);
				if (land_spot(hx, hy, int(n), pit.x_km, pit.y_km)) {
					p.sites.push_back(pit);
				}
				int nearest = -1;
				float far = kInf;
				for (const int k : mine) {
					if (kind_of(k) == SettlementKind::Village) {
						continue;
					}
					const float d = angle_between(g.dir[cell(k)], g.dir[h.cell]);
					if (d < far) {
						far = d;
						nearest = k;
					}
				}
				if (nearest >= 0) {
					add_site(h.oil ? SiteKind::Refinery : SiteKind::Steelworks, nearest, radius(nearest) * 1.3f);
				}
			}
			// Airfields at the capital and the cities; power where the cities are.
			int airfields = 0, cities = 0;
			for (const int k : mine) {
				if (kind_of(k) < SettlementKind::City && !(k == mine[0])) {
					continue;
				}
				if (airfields < (great ? 4 : 1)) {
					add_site(SiteKind::Airfield, k, radius(k) + 1.5f);
					++airfields;
				}
				if (cities++ % 2 == 0) {
					add_site(SiteKind::PowerStation, k, radius(k) * 1.4f);
				}
			}
			for (const int k : mine) {
				if (kind_of(k) >= SettlementKind::City && (p.settlements[std::size_t(k)].flags & kRail)) {
					add_site(SiteKind::RailYard, k, radius(k) * 0.8f);
				}
			}
		}
	}

	void fronts() {
		std::vector<std::vector<std::size_t>> between(p.nations.size() * p.nations.size());
		for (std::size_t c = 0; c < g.count(); ++c) {
			const int a = owner[c];
			if (a <= 0 || p.nations[std::size_t(a)].side == 0) {
				continue;
			}
			for (int k = 0; k < 4; ++k) {
				const int b = owner[g.neighbour(c, k)];
				if (b > a && p.nations[std::size_t(b)].side != 0 && p.nations[std::size_t(b)].side != p.nations[std::size_t(a)].side) {
					between[std::size_t(a) * p.nations.size() + std::size_t(b)].push_back(c);
					break;
				}
			}
		}
		// The line itself: from the middle of each side of a cell where they meet to that of the next one.
		// Around each corner between four cells there are four such sides.
		std::map<std::pair<int, int>, std::vector<float>> lines;
		for (int cy = 1; cy < g.cells; ++cy) {
			for (int cx = 1; cx < g.cells; ++cx) {
				// Clockwise around the corner, and where the middle of the side between each and the next is.
				const int who[4] = { owner[std::size_t(cy - 1) * g.cells + cx - 1], owner[std::size_t(cy - 1) * g.cells + cx],
					owner[std::size_t(cy) * g.cells + cx], owner[std::size_t(cy) * g.cells + cx - 1] };
				constexpr float kMiddle[4][2] = { { 0.0f, -0.5f }, { 0.5f, 0.0f }, { 0.0f, 0.5f }, { -0.5f, 0.0f } };
				int sides[4], count = 0;
				for (int k = 0; k < 4; ++k) {
					const int a = who[k], b = who[(k + 1) % 4];
					const auto side_of = [&](int n) { return n > 0 ? p.nations[std::size_t(n)].side : 0; };
					if (side_of(a) != 0 && side_of(b) != 0 && side_of(a) != side_of(b)) {
						sides[count++] = k;
					}
				}
				if (count != 2) {
					continue;
				}
				// Going from the first to the second, who comes after the first side (clockwise) is on the left
				// where y points down... so the ends are swapped when that isn't the lower number.
				const int after = who[(sides[0] + 1) % 4], before = who[sides[0]];
				const int from = after < before ? sides[0] : sides[1], to = after < before ? sides[1] : sides[0];
				const auto at = [&](float offset, int corner) { return float((double(corner + offset) / g.cells - 0.5) * g.side_km); };
				std::vector<float> &out = lines[{ std::min(after, before), std::max(after, before) }];
				out.insert(out.end(), { at(kMiddle[from][0], cx), at(kMiddle[from][1], cy), at(kMiddle[to][0], cx), at(kMiddle[to][1], cy) });
			}
		}
		const float band = std::clamp(float(g.cell_km) * 3.0f, 3.0f, 25.0f);
		for (std::size_t a = 1; a < p.nations.size(); ++a) {
			for (std::size_t b = a + 1; b < p.nations.size(); ++b) {
				const std::vector<std::size_t> &cells = between[a * p.nations.size() + b];
				if (cells.empty()) {
					continue;
				}
				Front f;
				f.a = std::uint8_t(a);
				f.b = std::uint8_t(b);
				f.length_km = float(cells.size() * g.cell_km);
				const std::size_t every = std::max<std::size_t>(1, cells.size() / 400);
				for (std::size_t k = 0; k < cells.size(); k += every) {
					float x, y;
					g.centre_km(cells[k], x, y);
					f.points.push_back(x);
					f.points.push_back(y);
				}
				f.lines = lines[{ int(a), int(b) }];
				// The ground for trenches and battle lines: a band along it.
				const std::size_t step = std::max<std::size_t>(1, std::size_t(band * 0.8f / float(g.cell_km)));
				for (std::size_t k = 0; k < cells.size(); k += step) {
					float x, y;
					g.centre_km(cells[k], x, y);
					p.areas.push_back({ x, y, band, std::uint8_t(AreaKind::Front), std::uint8_t(a) });
				}
				p.fronts.push_back(std::move(f));
			}
		}
	}

	void areas() {
		for (const Settlement &s : p.settlements) {
			p.areas.push_back({ s.x_km, s.y_km, s.radius_km, std::uint8_t(AreaKind::Urban), s.nation });
		}
		for (const Site &site : p.sites) {
			AreaKind kind = AreaKind::Industrial;
			float radius = 0.5f;
			switch (SiteKind(site.kind)) {
				case SiteKind::Dock: kind = AreaKind::Port; radius = 0.5f; break;
				case SiteKind::Shipyard: kind = AreaKind::Port; radius = 0.9f; break;
				case SiteKind::Airfield: kind = AreaKind::Airfield; radius = 1.2f; break;
				case SiteKind::RailYard: kind = AreaKind::Rail; radius = 0.5f; break;
				case SiteKind::Steelworks: case SiteKind::Refinery: case SiteKind::Mine: case SiteKind::OilField: radius = 0.8f; break;
				default: break;
			}
			p.areas.push_back({ site.x_km, site.y_km, radius, std::uint8_t(kind), site.nation });
		}
	}

	void strength() {
		for (Nation &n : p.nations) {
			n.area_km2 = n.population = n.strength = 0.0f;
			n.coast_cells = 0;
		}
		const float cell_area = float(g.cell_km * g.cell_km);
		for (std::size_t c = 0; c < g.count(); ++c) {
			if (owner[c] > 0) {
				Nation &n = p.nations[std::size_t(owner[c])];
				n.area_km2 += cell_area;
				n.coast_cells += g.coast[c] == 1 ? 1 : 0;
			}
		}
		for (const Settlement &s : p.settlements) {
			p.nations[s.nation].population += s.population;
		}
		std::vector<int> hub_count(p.nations.size(), 0);
		for (const Hub &h : hubs) {
			++hub_count[std::size_t(h.nation)];
		}
		double total = 0.0;
		for (const Nation &n : p.nations) {
			total += n.area_km2;
		}
		for (std::size_t i = 1; i < p.nations.size(); ++i) {
			Nation &n = p.nations[i];
			n.coastal = n.coast_cells > 0;
			const float share = total > 0.0 ? float(n.area_km2 / total) : 0.0f;
			n.strength = 100.0f * share + 0.6f * std::min(20.0f, float(n.coast_cells) * float(g.cell_km) / 20.0f) + 3.0f * float(hub_count[i]);
		}
	}

	void run() {
		p.settlements.clear();
		p.sites.clear();
		p.routes.clear();
		p.crossings.clear();
		p.fronts.clear();
		p.areas.clear();
		cell_owners();
		resources();
		find_hubs();
		settlements();
		routes();
		sites();
		fronts();
		areas();
		strength();
	}
};

// The nation suggested to the player: the kind of world says which ones may be, the difficulty which of them.
int choose_player(const Politics &p, Rng &rng) {
	std::vector<int> options;
	for (std::size_t i = 1; i < p.nations.size(); ++i) {
		const Nation &n = p.nations[i];
		if (n.great >= 0 && n.area_km2 > 0.0f && (!has_war(p.kind) || n.side != 0)) {
			options.push_back(int(i));
		}
	}
	if (options.empty()) {
		return 0;
	}
	// How well placed each is: its strength, less for every enemy it borders on land and for being
	// cut off from its allies.
	std::vector<std::pair<float, int>> ranked;
	for (const int i : options) {
		float score = p.nations[std::size_t(i)].strength;
		for (const Front &f : p.fronts) {
			if (f.a == i || f.b == i) {
				score -= std::min(15.0f, f.length_km / 40.0f);
			}
		}
		if (!p.nations[std::size_t(i)].coastal) {
			score -= 5.0f;
		}
		ranked.push_back({ score, i });
	}
	std::sort(ranked.begin(), ranked.end());
	switch (p.difficulty) {
		case Difficulty::Easy: return ranked.back().second;
		case Difficulty::Hard: return ranked.front().second;
		default: return ranked[std::size_t(rng.range_int(0, int(ranked.size()) - 1))].second;
	}
}

void put_u32(std::vector<std::uint8_t> &out, std::uint32_t v) {
	for (int k = 0; k < 4; ++k) {
		out.push_back(std::uint8_t(v >> (8 * k)));
	}
}
void put_f32(std::vector<std::uint8_t> &out, float f) {
	std::uint32_t v;
	std::memcpy(&v, &f, 4);
	put_u32(out, v);
}

constexpr std::uint32_t kPoliticsMagic = 0x3154414Eu; // "NAT1"

} // namespace

std::vector<std::uint8_t> Politics::pack() const {
	std::vector<std::uint8_t> out;
	put_u32(out, kPoliticsMagic);
	out.push_back(std::uint8_t(kind));
	out.push_back(std::uint8_t(difficulty));
	out.push_back(std::uint8_t(std::clamp(player, 0, 255)));
	out.push_back(std::uint8_t(nations.size()));
	for (const Nation &n : nations) {
		out.push_back(std::uint8_t(std::int8_t(n.great)));
		out.push_back(std::uint8_t(n.side));
		put_u32(out, n.color);
		put_f32(out, n.capital_x_km);
		put_f32(out, n.capital_y_km);
		const std::size_t len = std::min<std::size_t>(n.name.size(), 64);
		out.push_back(std::uint8_t(len));
		out.insert(out.end(), n.name.begin(), n.name.begin() + std::ptrdiff_t(len));
	}
	return out;
}

bool Politics::unpack(const std::uint8_t *bytes, std::size_t size) {
	std::size_t at = 0;
	const auto u8 = [&](std::uint8_t &v) {
		if (at + 1 > size) {
			return false;
		}
		v = bytes[at++];
		return true;
	};
	const auto u32 = [&](std::uint32_t &v) {
		if (at + 4 > size) {
			return false;
		}
		v = std::uint32_t(bytes[at]) | (std::uint32_t(bytes[at + 1]) << 8) | (std::uint32_t(bytes[at + 2]) << 16) | (std::uint32_t(bytes[at + 3]) << 24);
		at += 4;
		return true;
	};
	const auto f32 = [&](float &f) {
		std::uint32_t v;
		if (!u32(v)) {
			return false;
		}
		std::memcpy(&f, &v, 4);
		return std::isfinite(f);
	};
	std::uint32_t magic = 0;
	std::uint8_t k = 0, d = 0, pl = 0, count = 0;
	if (!u32(magic) || magic != kPoliticsMagic || !u8(k) || !u8(d) || !u8(pl) || !u8(count) || k >= std::uint8_t(WorldKind::Count) ||
			d >= std::uint8_t(Difficulty::Count) || count == 0 || count > kMaxNations) {
		return false;
	}
	Politics out;
	out.kind = WorldKind(k);
	out.difficulty = Difficulty(d);
	out.player = pl < count ? pl : 0;
	for (int i = 0; i < count; ++i) {
		Nation n;
		std::uint8_t great = 0, side = 0, len = 0;
		if (!u8(great) || !u8(side) || !u32(n.color) || !f32(n.capital_x_km) || !f32(n.capital_y_km) || !u8(len) || at + len > size || side > 2) {
			return false;
		}
		n.great = std::int8_t(great) < 0 || std::int8_t(great) >= int(kGreatPowers.size()) ? -1 : std::int8_t(great);
		n.side = side;
		n.color &= 0xFFFFFFu;
		n.name.assign(reinterpret_cast<const char *>(bytes + at), len);
		at += len;
		out.nations.push_back(std::move(n));
	}
	if (at != size) {
		return false;
	}
	*this = std::move(out);
	return true;
}

void generate_politics(WorldMap &map, WorldKind kind, Difficulty difficulty, std::uint64_t seed) {
	Politics &p = map.politics();
	p = Politics();
	p.kind = kind;
	p.difficulty = difficulty;
	p.nations.push_back(Nation{ "", -1, 0, kNeutralColor });
	std::fill(map.nation().begin(), map.nation().end(), std::uint8_t(0));
	if (map.empty()) {
		return;
	}
	const Grid g = make_grid(map);
	const int powers = map.settings().great_powers;
	Rng rng(seed ^ 0x6F7C2B1E5A9D3C47ull);
	std::vector<int> masses(g.mass_size.size());
	std::iota(masses.begin(), masses.end(), 0);
	std::sort(masses.begin(), masses.end(), [&](int a, int b) { return g.mass_size[std::size_t(a)] != g.mass_size[std::size_t(b)] ? g.mass_size[std::size_t(a)] > g.mass_size[std::size_t(b)] : a < b; });
	long total = 0;
	for (const int s : g.mass_size) {
		total += s;
	}
	if (masses.empty() || g.mass_size[std::size_t(masses[0])] < 8) {
		derive_politics(map);
		p.problems = check_politics(map);
		return;
	}
	// The great powers, in a random order (with fewer than four, the first ones of it): the first two are at war with each other in a war, the
	// first and third against the second and fourth in a world war.
	std::array<int, 4> order{ 0, 1, 2, 3 };
	for (int i = 3; i > 0; --i) {
		std::swap(order[std::size_t(i)], order[std::size_t(rng.range_int(0, i))]);
	}
	for (int i = 0; i < powers; ++i) {
		const GreatPower &gp = kGreatPowers[std::size_t(order[std::size_t(i)])];
		Nation n;
		n.name = gp.name;
		n.great = order[std::size_t(i)];
		n.color = gp.color;
		n.side = kind == WorldKind::War ? (i < 2 ? i + 1 : 0) : (kind == WorldKind::WorldWar ? 1 + i % 2 : 0);
		p.nations.push_back(n);
	}
	// Where each great power is: on the largest landmass the first two (who meet there in a war),
	// the others wherever there is the most room. Each gets the same share of land.
	const float largest = float(g.mass_size[std::size_t(masses[0])]);
	float quota = std::min(has_war(kind) ? 0.42f * largest : 0.8f * largest, 0.2f * float(total));
	std::array<int, 4> mass_of{};
	for (int tries = 0; tries < 60; ++tries) {
		std::vector<int> on(g.mass_size.size(), 0);
		bool fits = true;
		for (int i = 0; i < powers; ++i) {
			int m = -1;
			if (has_war(kind) && i < 2) {
				m = masses[0];
			} else {
				float most = -kInf;
				for (const int c : masses) {
					const float left = 0.85f * float(g.mass_size[std::size_t(c)]) - float(on[std::size_t(c)] + 1) * quota;
					if (left >= 0.0f && left > most) {
						most = left;
						m = c;
					}
				}
			}
			if (m < 0 || 0.85f * float(g.mass_size[std::size_t(m)]) < float(on[std::size_t(m)] + 1) * quota) {
				fits = false;
				break;
			}
			mass_of[std::size_t(i)] = m;
			++on[std::size_t(m)];
		}
		if (fits) {
			break;
		}
		quota *= 0.92f;
		if (quota < 4.0f) {
			for (int i = 0; i < powers; ++i) {
				mass_of[std::size_t(i)] = masses[0];
			}
			break;
		}
	}
	// Capitals spread out over each landmass; the two at war on the largest at its far ends.
	std::vector<int> owner(g.count(), 0);
	std::vector<std::pair<std::size_t, int>> seeds;
	for (const int m : masses) {
		std::vector<int> here;
		for (int i = 0; i < powers; ++i) {
			if (mass_of[std::size_t(i)] == m) {
				here.push_back(i);
			}
		}
		if (here.empty()) {
			continue;
		}
		std::vector<std::uint8_t> allowed(g.count(), 0);
		std::size_t start = 0;
		std::vector<std::size_t> cells;
		for (std::size_t c = 0; c < g.count(); ++c) {
			if (g.mass[c] == m) {
				allowed[c] = 1;
				cells.push_back(c);
			}
		}
		start = cells[std::size_t(rng.range_int(0, int(cells.size()) - 1))];
		std::vector<std::size_t> spots = spread_seeds(g, allowed, start, int(here.size()));
		if (has_war(kind) && m == masses[0] && spots.size() >= 2) {
			// The two at war start either side of the middle of the land between them, so that
			// they meet there (the front), however much land is left over for others.
			const std::vector<int> steps = land_steps(g, { spots[0] }, allowed);
			std::vector<std::size_t> path{ spots[1] };
			while (steps[path.back()] > 0) {
				std::size_t next = path.back();
				for (int k = 0; k < 8; ++k) {
					const std::size_t j = g.neighbour(path.back(), k);
					if (allowed[j] && steps[j] >= 0 && steps[j] < steps[next]) {
						next = j;
					}
				}
				if (next == path.back()) {
					break;
				}
				path.push_back(next);
			}
			const int middle = int(path.size()) / 2;
			const int away = std::clamp(int(0.5f * std::sqrt(quota)), 1, std::max(1, middle));
			spots[1] = path[std::size_t(std::max(0, middle - away))];
			spots[0] = path[std::size_t(std::min(int(path.size()) - 1, middle + away))];
			// Anyone else here: as far from those two (and each other) as the land allows.
			for (std::size_t k = 2; k < spots.size(); ++k) {
				const std::vector<std::size_t> taken(spots.begin(), spots.begin() + std::ptrdiff_t(k));
				const std::vector<int> d = land_steps(g, taken, allowed);
				std::size_t far = spots[k];
				for (std::size_t c = 0; c < d.size(); ++c) {
					if (d[c] > d[far]) {
						far = c;
					}
				}
				spots[k] = far;
			}
		}
		for (std::size_t k = 0; k < here.size(); ++k) {
			seeds.push_back({ spots[std::min(k, spots.size() - 1)], here[k] + 1 });
		}
	}
	std::vector<std::uint8_t> land = g.land;
	// Even: whoever is boxed in sets the share for all (twice, as a smaller share may free others).
	std::vector<int> quotas(p.nations.size(), int(quota));
	quotas[0] = 0;
	for (int round = 0; round < 3; ++round) {
		std::fill(owner.begin(), owner.end(), 0);
		grow(g, owner, seeds, quotas, land);
		std::vector<int> have(p.nations.size(), 0);
		for (const int o : owner) {
			++have[std::size_t(o)];
		}
		int least = std::numeric_limits<int>::max();
		for (int i = 1; i <= powers; ++i) {
			least = std::min(least, have[std::size_t(i)]);
		}
		if (least >= int(float(quotas[1]) * 0.93f) || least <= 0) {
			break;
		}
		for (int i = 1; i <= powers; ++i) {
			quotas[std::size_t(i)] = least;
		}
	}
	// Minor nations on the rest: large stretches split into several, small ones join a neighbour.
	// With a number of them asked for, the largest stretches get them; the others stay nobody's.
	std::vector<std::uint8_t> free(g.count(), 0);
	for (std::size_t c = 0; c < g.count(); ++c) {
		free[c] = g.land[c] && owner[c] == 0;
	}
	const int minor_size = std::max(6, int(0.4f * float(quotas[1])));
	const int least = std::max(6, minor_size / 4); // cells of land a minor nation needs
	std::vector<std::vector<std::size_t>> parts;
	std::vector<std::uint8_t> seen(g.count(), 0);
	for (std::size_t c0 = 0; c0 < g.count(); ++c0) {
		if (!free[c0] || seen[c0]) {
			continue;
		}
		std::vector<std::size_t> part{ c0 };
		seen[c0] = 1;
		for (std::size_t k = 0; k < part.size(); ++k) {
			for (int d = 0; d < 8; ++d) {
				const std::size_t j = g.neighbour(part[k], d);
				if (free[j] && !seen[j]) {
					seen[j] = 1;
					part.push_back(j);
				}
			}
		}
		if (int(part.size()) >= least) { // smaller: joins whoever is nearest, below
			parts.push_back(std::move(part));
		}
	}
	const int asked = map.settings().minor_nations;
	std::vector<int> shares(parts.size(), 0);
	for (int n = 0; n < asked; ++n) { // one after the other to where each gets the most land
		std::size_t to = parts.size();
		std::size_t most = 5;
		for (std::size_t k = 0; k < parts.size(); ++k) {
			const std::size_t each = parts[k].size() / std::size_t(shares[k] + 1);
			if (each > most) {
				most = each;
				to = k;
			}
		}
		if (to == parts.size()) {
			break; // no room for more
		}
		++shares[to];
	}
	std::vector<std::size_t> unclaimed;
	for (std::size_t k = 0; k < parts.size(); ++k) {
		const std::vector<std::size_t> &part = parts[k];
		const int room = kMaxNations - int(p.nations.size());
		if (asked < 0 && room <= 0) {
			continue; // joins whoever is nearest, below
		}
		const int count = asked < 0 ? std::clamp(int(std::lround(float(part.size()) / float(minor_size))), 1, room) : shares[k];
		if (count == 0) {
			unclaimed.insert(unclaimed.end(), part.begin(), part.end());
			continue;
		}
		std::vector<std::uint8_t> allowed(g.count(), 0);
		for (const std::size_t c : part) {
			allowed[c] = 1;
		}
		const std::vector<std::size_t> spots = spread_seeds(g, allowed, part[std::size_t(rng.range_int(0, int(part.size()) - 1))], count);
		std::vector<std::pair<std::size_t, int>> minor_seeds;
		for (const std::size_t s : spots) {
			Nation n;
			n.name = minor_name(rng, p.nations);
			const float shade = rng.range(-0.08f, 0.08f);
			const auto grey = [shade](int v) { return std::uint32_t(std::clamp(int(float(v) * (1.0f + shade)), 0, 255)); };
			n.color = (grey(0x9A) << 16) | (grey(0x9C) << 8) | grey(0x9E);
			minor_seeds.push_back({ s, int(p.nations.size()) });
			p.nations.push_back(n);
		}
		std::vector<int> no_limit(p.nations.size(), 0);
		grow(g, owner, minor_seeds, no_limit, allowed);
	}
	// What is left (small islands, slivers): the nearest owner within a few cells, over sea too.
	{
		std::vector<std::size_t> frontier;
		std::vector<int> spread = owner; // -1: nobody's, and stays so
		for (const std::size_t c : unclaimed) {
			spread[c] = -1;
		}
		for (std::size_t c = 0; c < g.count(); ++c) {
			if (spread[c] != 0) {
				frontier.push_back(c);
			}
		}
		for (int d = 0; d < 14 && !frontier.empty(); ++d) {
			std::vector<std::size_t> next;
			for (const std::size_t c : frontier) {
				for (int k = 0; k < 8; ++k) {
					const std::size_t j = g.neighbour(c, k);
					if (spread[j] == 0) {
						spread[j] = spread[c];
						next.push_back(j);
					}
				}
			}
			frontier.swap(next);
		}
		for (std::size_t c = 0; c < g.count(); ++c) {
			if (g.land[c] && owner[c] == 0) {
				owner[c] = std::max(0, spread[c]);
			}
		}
		// The map's pixels: from their cell, with borders that wander by a cell or so. Coast pixels
		// in cells that are mostly sea take the owner of the sea there (spread above).
		const std::uint32_t wander = rng.next_u32();
		const int waves = net_cells(double(g.cells) / 3.0);
		parallel_rows(g.res, [&](int begin, int end) {
			for (int y = begin; y < end; ++y) {
				for (int x = 0; x < g.res; ++x) {
					const std::size_t i = std::size_t(y) * g.res + x;
					if (map.shape()[i] <= 0.0f) {
						map.nation()[i] = 0;
						continue;
					}
					const double u = (x + 0.5) / g.res - 0.5;
					const double v = (y + 0.5) / g.res - 0.5;
					const float jx = 1.4f * net_noise(wander, u, v, waves);
					const float jy = 1.4f * net_noise(wander + 1u, u, v, waves);
					const std::size_t own = g.at(x / g.per, y / g.per);
					const std::size_t near = g.at(std::int64_t(std::floor((x + 0.5) / g.per + jx)), std::int64_t(std::floor((y + 0.5) / g.per + jy)));
					int who = g.land[near] ? owner[near] : 0;
					if (who == 0) {
						who = g.land[own] ? owner[own] : spread[own];
					}
					map.nation()[i] = std::uint8_t(std::clamp(who, 0, int(p.nations.size()) - 1));
				}
			}
		});
	}
	derive_politics(map);
	p.player = choose_player(p, rng);
	p.problems = check_politics(map);
}

void derive_politics(WorldMap &map) {
	Politics &p = map.politics();
	if (map.empty() || p.nations.empty()) {
		p.settlements.clear();
		p.sites.clear();
		p.routes.clear();
		p.crossings.clear();
		p.fronts.clear();
		p.areas.clear();
		return;
	}
	Derive d(map);
	d.run();
}

std::vector<std::string> check_politics(const WorldMap &map) {
	std::vector<std::string> out;
	const Politics &p = map.politics();
	if (map.empty()) {
		out.push_back("There is no map.");
		return out;
	}
	if (map.stats().land_fraction <= 0.0f) {
		out.push_back("The map has no land.");
		return out;
	}
	if (p.empty()) {
		out.push_back("The map has no nations.");
		return out;
	}
	float most = 0.0f, least = kInf;
	int great = 0;
	for (std::size_t i = 1; i < p.nations.size(); ++i) {
		const Nation &n = p.nations[i];
		if (n.great < 0) {
			continue;
		}
		++great;
		most = std::max(most, n.area_km2);
		least = std::min(least, n.area_km2);
		if (n.area_km2 <= 0.0f) {
			out.push_back(n.name + " has no land.");
			continue;
		}
		const bool capital = std::any_of(p.settlements.begin(), p.settlements.end(), [&](const Settlement &s) {
			return s.nation == i && s.kind == std::uint8_t(SettlementKind::Capital);
		});
		if (!capital) {
			out.push_back(n.name + " has no capital.");
		}
	}
	if (great < map.settings().great_powers) {
		out.push_back("Not every great power has land.");
	} else if (least > 0.0f && most / least > 1.25f) {
		out.push_back("The great powers are not evenly matched in land.");
	}
	if (has_war(p.kind)) {
		const float min_front = 6.0f * float(map.side() / 1000.0 / std::max(kMinCells, map.resolution() / kCell));
		float longest = 0.0f;
		for (const Front &f : p.fronts) {
			longest = std::max(longest, f.length_km);
		}
		if (longest < min_front) {
			out.push_back("The sides at war have no front on land.");
		}
	}
	for (const Settlement &s : p.settlements) {
		if (!std::isfinite(s.x_km) || !std::isfinite(s.y_km) || !map.is_land(s.x_km, s.y_km)) {
			out.push_back("A town lies in the sea.");
			break;
		}
	}
	const bool towns = std::count_if(p.settlements.begin(), p.settlements.end(), [](const Settlement &s) {
		return s.kind >= std::uint8_t(SettlementKind::Town);
	}) >= 2;
	if (towns && std::none_of(p.routes.begin(), p.routes.end(), [](const Route &r) { return r.kind == std::uint8_t(RouteKind::Road); })) {
		out.push_back("No roads join the towns.");
	}
	return out;
}

std::vector<std::vector<int>> nation_borders(const WorldMap &map) {
	const std::size_t count = map.politics().nations.size();
	const int res = map.resolution();
	std::vector<std::uint8_t> touch(count * count, 0);
	for (int y = 0; y < res && !map.empty(); ++y) {
		for (int x = 0; x < res; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			const std::size_t a = map.nation()[i];
			for (const std::size_t j : { wrapped_index(x + 1, y, res), wrapped_index(x, y + 1, res) }) {
				const std::size_t b = map.nation()[j];
				if (a != b && a > 0 && b > 0 && a < count && b < count && map.shape()[i] > 0.0f && map.shape()[j] > 0.0f) {
					touch[a * count + b] = touch[b * count + a] = 1;
				}
			}
		}
	}
	std::vector<std::vector<int>> out(count);
	for (std::size_t i = 0; i < touch.size(); ++i) {
		if (touch[i]) {
			out[i / count].push_back(int(i % count));
		}
	}
	return out;
}

std::vector<std::uint8_t> politics_rgba(const WorldMap &map) {
	const int res = map.resolution();
	std::vector<std::uint8_t> out(std::size_t(res) * res * 4, 0);
	const Politics &p = map.politics();
	if (map.empty() || p.nations.empty()) {
		return out;
	}
	const auto colour = [&](int n, std::uint8_t &r, std::uint8_t &g, std::uint8_t &b) {
		const std::uint32_t c = n > 0 && std::size_t(n) < p.nations.size() ? p.nations[std::size_t(n)].color : 0xB4B6B8u;
		r = std::uint8_t(c >> 16);
		g = std::uint8_t(c >> 8);
		b = std::uint8_t(c);
	};
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				if (map.shape()[i] <= 0.0f) {
					continue;
				}
				const int n = map.nation()[i];
				bool border = false;
				for (int k = 0; k < 4 && !border; ++k) {
					const std::size_t j = wrapped_index(x + kDx[k], y + kDy[k], res);
					border = map.shape()[j] > 0.0f && map.nation()[j] != n;
				}
				std::uint8_t r, g, b;
				colour(n, r, g, b);
				const float dark = border ? 0.45f : 1.0f;
				out[i * 4 + 0] = std::uint8_t(float(r) * dark);
				out[i * 4 + 1] = std::uint8_t(float(g) * dark);
				out[i * 4 + 2] = std::uint8_t(float(b) * dark);
				out[i * 4 + 3] = border ? 235 : (n > 0 ? 165 : 90);
			}
		}
	});
	const double side = map.side() / 1000.0;
	const auto to_pixel = [&](float x_km, float y_km, double &px, double &py) {
		double x = x_km, y = y_km;
		wrap_place(x, y, side);
		px = (x / side + 0.5) * res;
		py = (y / side + 0.5) * res;
	};
	const auto put = [&](std::int64_t x, std::int64_t y, std::uint8_t r, std::uint8_t g, std::uint8_t b, std::uint8_t a) {
		const std::size_t i = wrapped_index(x, y, res);
		out[i * 4 + 0] = r;
		out[i * 4 + 1] = g;
		out[i * 4 + 2] = b;
		out[i * 4 + 3] = std::max(out[i * 4 + 3], a);
	};
	const auto line = [&](double ax, double ay, double bx, double by, std::uint8_t r, std::uint8_t g, std::uint8_t b, int dash) {
		const int steps = int(std::ceil(std::max(std::fabs(bx - ax), std::fabs(by - ay)))) + 1;
		if (steps > res / 4) {
			return; // over an edge
		}
		for (int k = 0; k <= steps; ++k) {
			if (dash > 0 && (k / dash) % 2 == 1) {
				continue;
			}
			const double t = double(k) / double(steps);
			put(std::int64_t(std::floor(ax + (bx - ax) * t)), std::int64_t(std::floor(ay + (by - ay) * t)), r, g, b, 255);
		}
	};
	// Dirt roads under roads under rails.
	for (int pass = 0; pass < 3; ++pass) {
		const RouteKind kind = pass == 0 ? RouteKind::DirtRoad : (pass == 1 ? RouteKind::Road : RouteKind::Rail);
		for (const Route &route : p.routes) {
			if (route.kind != std::uint8_t(kind)) {
				continue;
			}
			for (std::size_t k = 2; k + 1 < route.points.size(); k += 2) {
				double ax, ay, bx, by;
				to_pixel(route.points[k - 2], route.points[k - 1], ax, ay);
				to_pixel(route.points[k], route.points[k + 1], bx, by);
				if (kind == RouteKind::DirtRoad) {
					line(ax, ay, bx, by, 150, 118, 80, 0);
				} else if (kind == RouteKind::Road) {
					line(ax, ay, bx, by, 246, 240, 222, 0);
				} else {
					line(ax, ay, bx, by, 34, 34, 40, 2);
				}
			}
		}
	}
	for (const Front &f : p.fronts) {
		for (std::size_t k = 0; k + 1 < f.points.size(); k += 2) {
			double px, py;
			to_pixel(f.points[k], f.points[k + 1], px, py);
			for (int dy = -1; dy <= 1; ++dy) {
				for (int dx = -1; dx <= 1; ++dx) {
					put(std::int64_t(px) + dx, std::int64_t(py) + dy, 214, 38, 30, 255);
				}
			}
		}
	}
	for (const Settlement &s : p.settlements) {
		double px, py;
		to_pixel(s.x_km, s.y_km, px, py);
		const int size = s.kind == std::uint8_t(SettlementKind::Capital) ? 3 : (s.kind == std::uint8_t(SettlementKind::City) ? 2 : (s.kind == std::uint8_t(SettlementKind::Town) ? 1 : 0));
		for (int dy = -size - 1; dy <= size + 1; ++dy) {
			for (int dx = -size - 1; dx <= size + 1; ++dx) {
				const bool ring = std::max(std::abs(dx), std::abs(dy)) == size + 1;
				if (ring && size == 0) {
					continue;
				}
				if (ring) {
					put(std::int64_t(px) + dx, std::int64_t(py) + dy, 20, 20, 24, 255);
				} else {
					const bool capital = s.kind == std::uint8_t(SettlementKind::Capital);
					put(std::int64_t(px) + dx, std::int64_t(py) + dy, capital ? 255 : 250, capital ? 214 : 250, capital ? 64 : 250, 255);
				}
			}
		}
	}
	return out;
}

const char *settlement_kind_name(SettlementKind kind) {
	static const char *kNames[] = { "Village", "Town", "City", "Capital" };
	return kNames[std::min(int(kind), int(SettlementKind::Count) - 1)];
}
const char *site_kind_name(SiteKind kind) {
	static const char *kNames[] = { "Dock", "Shipyard", "Factory", "Steelworks", "Refinery", "Airfield", "Rail Yard", "Power Station", "Research Site", "Mine", "Oil Field" };
	return kNames[std::min(int(kind), int(SiteKind::Count) - 1)];
}
const char *route_kind_name(RouteKind kind) {
	static const char *kNames[] = { "Rail Line", "Two-Lane Road", "Dirt Road" };
	return kNames[std::min(int(kind), int(RouteKind::Count) - 1)];
}
const char *area_kind_name(AreaKind kind) {
	static const char *kNames[] = { "Urban", "Industrial", "Port", "Airfield", "Rail", "Front" };
	return kNames[std::min(int(kind), int(AreaKind::Count) - 1)];
}

} // namespace unp::worldgen
