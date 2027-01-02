#include "core/structures/layout.h"

#include <algorithm>
#include <cmath>

namespace unp::structures {

using worldgen::SurfacePoint;

// ------------------------------------------------------------------ the finished plan of a place

void Layout::finish() {
	struct Box {
		float x0, z0, x1, z1;
	};
	std::vector<Box> level_boxes, structure_boxes;
	std::vector<std::pair<Box, std::uint32_t>> way_boxes;
	Box all{ 1e9f, 1e9f, -1e9f, -1e9f };
	const auto grow = [&all](const Box &b) { all = { std::min(all.x0, b.x0), std::min(all.z0, b.z0), std::max(all.x1, b.x1), std::max(all.z1, b.z1) }; };
	for (const Level &l : levels) {
		Box b;
		if (l.pad) {
			const float around = std::sqrt(l.x1 * l.x1 + l.dig * l.dig) + l.half + (l.bare ? 2.0f : kLevelReach);
			b = { l.x0 - around, l.z0 - around, l.x0 + around, l.z0 + around };
		} else {
			const float around = l.half + kLevelReach;
			b = { std::min(l.x0, l.x1) - around, std::min(l.z0, l.z1) - around, std::max(l.x0, l.x1) + around, std::max(l.z0, l.z1) + around };
		}
		level_boxes.push_back(b);
		grow(b);
	}
	for (const Placed &p : structures) {
		structure_boxes.push_back({ p.x, p.z, p.x, p.z });
		grow(structure_boxes.back());
	}
	for (std::size_t w = 0; w < ways.size(); ++w) {
		const Way &way = ways[w];
		const float around = way.half + way.walk + 0.5f;
		for (std::size_t k = 0; k < std::max<std::size_t>(1, way.points.size() - 1); ++k) {
			const WayPoint &a = way.points[k], &b = way.points[std::min(k + 1, way.points.size() - 1)];
			const Box box{ std::min(a.x, b.x) - around, std::min(a.z, b.z) - around, std::max(a.x, b.x) + around, std::max(a.z, b.z) + around };
			way_boxes.push_back({ box, std::uint32_t(w * 4096 + k) });
			grow(box);
		}
	}
	if (all.x1 < all.x0) {
		all = { 0.0f, 0.0f, 0.0f, 0.0f };
	}
	corner_x = std::floor(all.x0 / kSquare) * kSquare;
	corner_z = std::floor(all.z0 / kSquare) * kSquare;
	squares_x = int((all.x1 - corner_x) / kSquare) + 1;
	squares_z = int((all.z1 - corner_z) / kSquare) + 1;
	const auto fill = [&](Grid &grid, std::size_t count, const auto &box_of, const auto &value_of) {
		const std::size_t squares = std::size_t(squares_x) * std::size_t(squares_z);
		grid.first.assign(squares + 1, 0);
		for (int pass = 0; pass < 2; ++pass) {
			for (std::size_t n = 0; n < count; ++n) {
				const Box b = box_of(n);
				for (int j = int((b.z0 - corner_z) / kSquare); j <= std::min(squares_z - 1, int((b.z1 - corner_z) / kSquare)); ++j) {
					for (int i = int((b.x0 - corner_x) / kSquare); i <= std::min(squares_x - 1, int((b.x1 - corner_x) / kSquare)); ++i) {
						const std::size_t at = std::size_t(j) * std::size_t(squares_x) + std::size_t(i);
						if (pass == 0) {
							++grid.first[at + 1];
						} else {
							grid.items[grid.first[at]++] = value_of(n);
						}
					}
				}
			}
			if (pass == 0) {
				for (std::size_t i = 0; i < squares; ++i) {
					grid.first[i + 1] += grid.first[i];
				}
				grid.items.resize(grid.first[squares]);
			} else { // each was moved on to where the next begins
				for (std::size_t i = squares; i > 0; --i) {
					grid.first[i] = grid.first[i - 1];
				}
				grid.first[0] = 0;
			}
		}
	};
	fill(level_grid, level_boxes.size(), [&](std::size_t n) { return level_boxes[n]; }, [](std::size_t n) { return std::uint32_t(n); });
	fill(structure_grid, structure_boxes.size(), [&](std::size_t n) { return structure_boxes[n]; }, [](std::size_t n) { return std::uint32_t(n); });
	fill(way_grid, way_boxes.size(), [&](std::size_t n) { return way_boxes[n].first; }, [&](std::size_t n) { return way_boxes[n].second; });
}

void Layout::shape(float px, float pz, float natural, Change &change) const {
	const float fx = (px - corner_x) / kSquare, fz = (pz - corner_z) / kSquare;
	if (level_grid.items.empty()) {
		return;
	}
	if (fx < 0.0f || fz < 0.0f || fx >= float(squares_x) || fz >= float(squares_z)) {
		return;
	}
	const std::size_t at = std::size_t(fz) * std::size_t(squares_x) + std::size_t(fx);
	for (std::uint32_t k = level_grid.first[at]; k < level_grid.first[at + 1]; ++k) {
		const Level &l = levels[level_grid.items[k]];
		float away, target, near, axis = 0.0f;
		if (l.pad) {
			const float dx = px - l.x0, dz = pz - l.z0;
			const float ox = std::max(0.0f, std::fabs(dx * l.y1 - dz * l.z1) - l.x1);
			const float oz = std::max(0.0f, std::fabs(dx * l.z1 + dz * l.y1) - l.dig);
			const float from = std::sqrt(ox * ox + oz * oz);
			away = std::max(0.0f, from - l.half);
			near = 1.0f - std::min(1.0f, from / l.half);
			target = l.y0;
		} else {
			const float vx = l.x1 - l.x0, vz = l.z1 - l.z0;
			const float length = vx * vx + vz * vz;
			const float t = length > 1e-6f ? std::clamp(((px - l.x0) * vx + (pz - l.z0) * vz) / length, 0.0f, 1.0f) : 0.0f;
			const float dx = px - l.x0 - vx * t, dz = pz - l.z0 - vz * t;
			axis = std::sqrt(dx * dx + dz * dz);
			away = std::max(0.0f, axis - l.half);
			near = std::min(1.0f, (l.half - std::min(axis, l.half)) / 2.5f) * 0.6f;
			target = l.y0 + (l.y1 - l.y0) * t;
		}
		if (l.bare) {
			change.built = std::max(change.built, (l.open ? 0.12f : 0.5f) * std::clamp(1.0f - away / 1.5f, 0.0f, 1.0f));
			continue;
		}
		// The more there is to cut or fill, the further it runs out.
		const float run = std::min(kLevelReach, 5.0f + 2.4f * std::fabs(target - natural));
		if (away >= run) {
			continue;
		}
		const float t = 1.0f - away / run;
		const float w = t * t * (3.0f - 2.0f * t);
		// Where two are level, the one that is closer has its way: under a house, the house.
		const float pull = w / (1.0005f - w) * (1.0f + 60.0f * near * near * near);
		change.sum += pull * target;
		change.weight += pull;
		change.built = std::max(change.built, std::clamp(1.0f - away / 3.0f, 0.0f, 1.0f));
		if (!l.pad && l.dig > 0.0f) {
			change.dig = std::max(change.dig, l.dig * std::clamp((8.3f - axis) / 5.0f, 0.0f, 1.0f));
		}
	}
}

// ------------------------------------------------------------------ the land

const Land::Spot &Land::at(int i, int j) {
	const auto [entry, added] = m_spots.try_emplace((std::uint64_t(std::uint32_t(i)) << 32) | std::uint32_t(j));
	Spot &spot = entry->second;
	if (added) {
		const SurfacePoint p = m_surface.natural(m_x + double(float(i) * m_step), m_z + double(float(j) * m_step), 4.0);
		spot.height = p.height;
		spot.water = p.water > worldgen::kNoWater * 0.5f ? p.water : p.height < 0.3f ? 0.0f : worldgen::kNoWater;
		spot.bad = std::clamp(std::max({ p.cliff, p.ice, p.volcanic, p.rock * 0.35f }), 0.0f, 1.0f);
		spot.wet = spot.water > worldgen::kNoWater * 0.5f || p.wet > 0.3f || p.height < 1.4f;
	}
	return spot;
}

float Land::height(float x, float z) {
	const float fx = x / m_step, fz = z / m_step;
	const int i = int(std::floor(fx)), j = int(std::floor(fz));
	const float tx = fx - float(i), tz = fz - float(j);
	const float a = at(i, j).height, b = at(i + 1, j).height, c = at(i, j + 1).height, d = at(i + 1, j + 1).height;
	return (a * (1.0f - tx) + b * tx) * (1.0f - tz) + (c * (1.0f - tx) + d * tx) * tz;
}

// ------------------------------------------------------------------ putting things down

namespace {
constexpr float kTakenSquare = 24.0f;
constexpr float kUnset = -1e9f; // stands on the ground, wherever that will be
} // namespace

bool Drafter::overlap(const Rect &a, const Rect &b, float gap) {
	const float dx = b.x - a.x, dz = b.z - a.z;
	// Its own x lies along (cos, -sin), its z along (sin, cos).
	const auto apart = [&](float ax, float az) {
		const float ra = a.half_x * std::fabs(ax * a.cos - az * a.sin) + a.half_z * std::fabs(ax * a.sin + az * a.cos);
		const float rb = b.half_x * std::fabs(ax * b.cos - az * b.sin) + b.half_z * std::fabs(ax * b.sin + az * b.cos);
		return std::fabs(dx * ax + dz * az) >= ra + rb + gap;
	};
	return !(apart(a.cos, -a.sin) || apart(a.sin, a.cos) || apart(b.cos, -b.sin) || apart(b.sin, b.cos));
}

std::uint64_t Drafter::square_of(float x, float z) const {
	return (std::uint64_t(std::uint32_t(std::int32_t(std::floor(x / kTakenSquare)))) << 32) | std::uint32_t(std::int32_t(std::floor(z / kTakenSquare)));
}

bool Drafter::is_free(const Rect &rect, float gap) const {
	const float around = std::sqrt(rect.half_x * rect.half_x + rect.half_z * rect.half_z) + gap;
	for (float z = std::floor((rect.z - around) / kTakenSquare) * kTakenSquare; z <= rect.z + around; z += kTakenSquare) {
		for (float x = std::floor((rect.x - around) / kTakenSquare) * kTakenSquare; x <= rect.x + around; x += kTakenSquare) {
			const auto found = m_squares.find(square_of(x + 1.0f, z + 1.0f));
			if (found != m_squares.end() && std::any_of(found->second.begin(), found->second.end(), [&](std::uint32_t k) { return overlap(rect, m_taken[k], gap); })) {
				return false;
			}
		}
	}
	return others.empty() || clear_of_others(rect, std::max(gap, 0.5f));
}

bool Drafter::clear_of_others(const Rect &rect, float gap, bool of_ways) const {
	const float around = std::sqrt(rect.half_x * rect.half_x + rect.half_z * rect.half_z) + gap;
	constexpr float kLargest = 40.0f; // metres from a building's middle to its corner, at most
	for (const Other &other : others) {
		const Layout &l = *other.what;
		const Rect here{ (rect.x - other.x) * other.turn, (rect.z - other.z) * other.turn, rect.sin * other.turn, rect.cos * other.turn, rect.half_x, rect.half_z };
		bool hit = false;
		l.within(l.structure_grid, here.x - around - kLargest, here.z - around - kLargest, here.x + around + kLargest, here.z + around + kLargest, [&](std::uint32_t k) {
			const Placed &p = l.structures[k];
			hit = hit || overlap(here, rect_of(info(p.kind), p.x, p.z, p.sin, p.cos), gap);
		});
		if (of_ways && !hit) {
			l.within(l.way_grid, here.x - around, here.z - around, here.x + around, here.z + around, [&](std::uint32_t k) {
				const Way &way = l.ways[k / 4096u];
				const WayPoint &a = way.points[k % 4096u], &b = way.points[std::min<std::size_t>(k % 4096u + 1, way.points.size() - 1)];
				const float dx = b.x - a.x, dz = b.z - a.z, length = std::sqrt(dx * dx + dz * dz), half = way.half + way.walk;
				const Rect strip{ (a.x + b.x) * 0.5f, (a.z + b.z) * 0.5f, length > 0.01f ? dx / length : 0.0f, length > 0.01f ? dz / length : 1.0f, half, std::max(length * 0.5f, half) };
				hit = hit || overlap(here, strip, gap);
			});
		}
		if (hit) {
			return false;
		}
	}
	return true;
}

void Drafter::take(const Rect &rect) {
	const float around = std::sqrt(rect.half_x * rect.half_x + rect.half_z * rect.half_z);
	for (float z = std::floor((rect.z - around) / kTakenSquare) * kTakenSquare; z <= rect.z + around; z += kTakenSquare) {
		for (float x = std::floor((rect.x - around) / kTakenSquare) * kTakenSquare; x <= rect.x + around; x += kTakenSquare) {
			m_squares[square_of(x + 1.0f, z + 1.0f)].push_back(std::uint32_t(m_taken.size()));
		}
	}
	m_taken.push_back(rect);
}

bool Drafter::good_ground(const Rect &rect, float y) {
	const int across = std::max(1, int(std::ceil(rect.half_x / land.step()))), deep = std::max(1, int(std::ceil(rect.half_z / land.step())));
	for (int j = -deep; j <= deep; ++j) {
		for (int i = -across; i <= across; ++i) {
			const float u = rect.half_x * float(i) / float(across), v = rect.half_z * float(j) / float(deep);
			const float x = rect.x + u * rect.cos + v * rect.sin, z = rect.z - u * rect.sin + v * rect.cos;
			const Land::Spot &spot = land.spot(x, z);
			if (spot.wet || spot.bad > 0.55f || spot.height < lowest || std::fabs(land.height(x, z) - y) > steepest) {
				return false;
			}
		}
	}
	return true;
}

int Drafter::put(Kind kind, float x, float z, float sin, float cos, float y, float gap) {
	const Info &what = info(kind);
	const Rect rect = rect_of(what, x, z, sin, cos);
	if (!is_free(rect, gap) || !good_ground(rect, y)) {
		return -1;
	}
	take(rect);
	Level pad{};
	pad.pad = true;
	pad.x0 = x, pad.z0 = z, pad.y0 = y;
	pad.x1 = rect.half_x; // half its width; its depth goes where a bed keeps the depth of its trench
	pad.dig = rect.half_z;
	pad.z1 = sin, pad.y1 = cos;
	pad.half = 2.5f;
	out.levels.push_back(pad);
	Placed p;
	p.x = x, p.y = y + what.floor, p.z = z, p.sin = sin, p.cos = cos;
	p.kind = kind;
	p.row = std::uint8_t(palette_row(builder, region, rng.range_int(0, kWalls - 1)));
	p.nation = std::uint8_t(nation);
	p.chance = std::uint8_t(rng.range_int(0, 255));
	out.structures.push_back(p);
	return int(out.structures.size()) - 1;
}

int Drafter::set(Kind kind, float x, float z, float sin, float cos) {
	Placed p;
	p.x = x, p.y = kUnset, p.z = z, p.sin = sin, p.cos = cos;
	p.kind = kind;
	p.row = std::uint8_t(palette_row(builder, region, rng.range_int(0, kWalls - 1)));
	p.nation = std::uint8_t(nation);
	p.chance = std::uint8_t(rng.range_int(0, 255));
	m_loose.push_back(std::uint32_t(out.structures.size()));
	Level clear{};
	clear.pad = clear.bare = true;
	clear.x0 = x, clear.z0 = z;
	clear.x1 = info(kind).width * 0.5f, clear.dig = info(kind).depth * 0.5f;
	clear.z1 = sin, clear.y1 = cos;
	clear.half = 1.0f;
	out.levels.push_back(clear);
	out.structures.push_back(p);
	return int(out.structures.size()) - 1;
}

void Drafter::way(WayKind kind, float half, float walk, const std::vector<WayPoint> &points) {
	for (std::size_t k = 0; k + 1 < points.size(); ++k) {
		const WayPoint &a = points[k], &b = points[k + 1];
		const float dx = b.x - a.x, dz = b.z - a.z, length = std::max(0.01f, std::sqrt(dx * dx + dz * dz));
		take({ (a.x + b.x) * 0.5f, (a.z + b.z) * 0.5f, dx / length, dz / length, half + walk, length * 0.5f + 0.5f });
		if (a.bridge < 0) { // a bridge leaves the ground as it is
			out.levels.push_back({ a.x, a.z, a.y, b.x, b.z, b.y, half + walk + 2.5f });
		}
	}
	for (std::size_t from = 0; from + 1 < points.size(); from += 4000) { // way_grid counts to 4095
		Way one;
		one.kind = kind, one.half = half, one.walk = walk;
		one.points.assign(points.begin() + std::ptrdiff_t(from), points.begin() + std::ptrdiff_t(std::min(points.size(), from + 4001)));
		out.ways.push_back(std::move(one));
	}
}

void Drafter::patch(WayKind kind, float half, float x, float y, float z) {
	Way one;
	one.kind = kind, one.half = half;
	one.points.push_back({ x, y, z });
	out.ways.push_back(std::move(one));
}

void Drafter::finish() {
	out.finish();
	// The ground as it will be, at the corners of its triangles. What the land is like between the
	// points of `land` hardly matters where it was levelled; what stands elsewhere looks closely.
	std::unordered_map<std::uint64_t, float> corners[2];
	const auto corner = [&](std::int64_t i, std::int64_t j, bool closely) {
		const auto [entry, added] = corners[closely].try_emplace((std::uint64_t(std::uint32_t(i)) << 32) | std::uint32_t(j));
		if (added) {
			const double x = double(i * kGroundCell), z = double(j * kGroundCell);
			const float px = float(x - out.x), pz = float(z - out.z);
			const float natural = closely ? land.surface().natural(x, z, 2.0).height : land.height(px, pz);
			Layout::Change change;
			out.shape(px, pz, natural, change);
			entry->second = change.apply(natural);
		}
		return entry->second;
	};
	const auto cell_of = [&](float x, float z, std::int64_t &i, std::int64_t &j, float &tx, float &tz) {
		const double gx = (out.x + double(x)) / kGroundCell, gz = (out.z + double(z)) / kGroundCell;
		i = std::int64_t(std::floor(gx)), j = std::int64_t(std::floor(gz));
		tx = float(gx - double(i)), tz = float(gz - double(j));
	};
	const auto ground = [&](float x, float z, bool closely = true) {
		std::int64_t i, j;
		float tx, tz;
		cell_of(x, z, i, j, tx, tz);
		const float h[4] = { corner(i, j, closely), corner(i + 1, j, closely), corner(i, j + 1, closely), corner(i + 1, j + 1, closely) };
		return GroundSource::on_triangles(h, tx, tz);
	};
	// Floors: on the highest ground under them, as one builds on a slope; the foot of the walls goes
	// down to the lowest (kSkirt).
	std::vector<std::int32_t> moved(out.structures.size()); // where each went
	std::int32_t kept = 0;
	for (std::size_t k = 0; k < out.structures.size(); ++k) {
		Placed &p = out.structures[k];
		moved[k] = kept++;
		const Info &what = info(p.kind);
		if (p.y == kUnset || has(p.kind, kDug) || p.kind == Kind::Bridge || p.kind == Kind::Jetty) {
			continue;
		}
		const float base = p.y - what.floor;
		float top = base, lowest_under = base;
		const int across = std::max(1, int(what.width / 5.0f)), deep = std::max(1, int(what.depth / 5.0f));
		for (int v = 0; v <= deep; ++v) {
			for (int u = 0; u <= across; ++u) {
				const float x = (float(u) / float(across) - 0.5f) * what.width, z = (float(v) / float(deep) - 0.5f) * what.depth;
				const float here = ground(p.x + x * p.cos + z * p.sin, p.z - x * p.sin + z * p.cos, false);
				top = std::max(top, here);
				lowest_under = std::min(lowest_under, here);
			}
		}
		p.y = top + what.floor;
		if (top - lowest_under > kSkirt - 0.55f) { // nobody builds half in the air
			moved[k] = -1;
			--kept;
		}
	}
	for (std::size_t k = 0; k < out.structures.size(); ++k) {
		if (moved[k] >= 0) {
			Placed p = out.structures[k];
			p.next = p.next >= 0 ? moved[std::size_t(p.next)] : -1;
			out.structures[std::size_t(moved[k])] = p;
		}
	}
	out.structures.resize(std::size_t(kept));
	for (Way &w : out.ways) {
		for (WayPoint &p : w.points) {
			p.bridge = p.bridge >= 0 ? moved[std::size_t(p.bridge)] : -1;
		}
	}
	for (std::uint32_t &k : m_loose) {
		k = std::uint32_t(moved[k]);
	}
	for (const std::uint32_t k : m_loose) {
		Placed &p = out.structures[k];
		p.y = ground(p.x, p.z);
		const Info &what = info(p.kind);
		if (has(p.kind, kLies)) {
			const float u = std::max(1.0f, what.width * 0.5f), v = std::max(1.0f, what.depth * 0.5f);
			const float left = ground(p.x - p.cos * u, p.z + p.sin * u), right = ground(p.x + p.cos * u, p.z - p.sin * u);
			const float back = ground(p.x - p.sin * v, p.z - p.cos * v), front = ground(p.x + p.sin * v, p.z + p.cos * v);
			p.roll = std::clamp((right - left) / (2.0f * u), -0.7f, 0.7f);
			p.pitch = std::clamp((front - back) / (2.0f * v), -0.7f, 0.7f);
			p.y = (left + right + back + front + 2.0f * p.y) / 6.0f;
		}
	}
	out.finish(); // some are gone
}

void even_out(std::vector<float> &heights, const std::vector<float> &lengths, const std::vector<std::uint8_t> &fixed, float grade, int smooth) {
	const std::size_t n = heights.size();
	for (int pass = 0; pass < smooth; ++pass) {
		std::vector<float> was = heights;
		for (std::size_t i = 1; i + 1 < n; ++i) {
			if (!fixed[i]) {
				heights[i] = was[i - 1] * 0.25f + was[i] * 0.5f + was[i + 1] * 0.25f;
			}
		}
	}
	for (int pass = 0; pass < 60; ++pass) {
		bool good = true;
		for (std::size_t k = 0; k + 1 < n; ++k) {
			const std::size_t i = pass % 2 == 0 ? k : n - 2 - k;
			const float most = grade * lengths[i], rise = heights[i + 1] - heights[i];
			const float over = rise > most ? rise - most : rise < -most ? rise + most : 0.0f;
			if (over == 0.0f || (fixed[i] && fixed[i + 1])) {
				continue;
			}
			good = good && std::fabs(over) < 0.02f;
			const float share = fixed[i] ? 0.0f : fixed[i + 1] ? 1.0f : 0.5f;
			heights[i] += over * share;
			heights[i + 1] -= over * (1.0f - share);
		}
		if (good) {
			break;
		}
	}
}

} // namespace unp::structures
