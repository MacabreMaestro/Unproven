#include "wild_world.h"

#include <doctest/doctest.h>

#include "core/worldgen/map_painter.h"

#include "core/worldgen/forest.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/shore.h"
#include "core/worldgen/waterside.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <chrono>
#include <cmath>

using namespace unp;
using namespace unp::worldgen;

namespace {
WorldMap make_map(std::uint64_t seed, float size_km, bool nations = false) {
	WorldMapSettings settings;
	settings.seed = seed;
	settings.resolution = 1024;
	settings.size_km = size_km;
	return nations ? generate_world_map(settings) : generate_wild_map(settings);
}

// Large enough for real rivers.
const WorldSurface &water_surface() {
	static const WorldSurface surface(make_map(4242, 1500.0f));
	return surface;
}
double seconds_since(std::chrono::steady_clock::time_point start) {
	return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}
} // namespace

TEST_CASE("rivers and lakes: rivers run downhill, hold their water and leave the land whole") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	MESSAGE("rivers: " << w.rivers().size() << ", lakes: " << w.lakes().size());
	CHECK(w.rivers().size() > 30);
	CHECK(w.lakes().size() > 5);
	int uphill = 0, seen = 0, dry = 0, carried = 0, banks = 0, leaking = 0, mouths = 0, dry_mouths = 0;
	double length = 0.0, cut = 0.0, deepest = 0.0;
	const std::size_t every = w.rivers().size() / 60 + 1;
	for (std::size_t r = 0; r < w.rivers().size(); r += every) {
		const River &river = w.rivers()[r];
		const Course &c = w.course(r);
		REQUIRE(c.points.size() >= 2);
		length += c.points[c.main - 1].along;
		if (river.mouth) {
			++mouths;
			dry_mouths += surface.sample(c.bay_x, c.bay_z).height > -0.3f ? 1 : 0;
		}
		for (std::size_t i = 0; i + 1 < c.main; ++i) {
			const Course::Point &p = c.points[i];
			const Course::Point &q = c.points[i + 1];
			uphill += q.level > p.level + 1e-4f ? 1 : 0;
			cut += double(p.ground - p.level);
			deepest = std::max(deepest, double(p.ground - p.level));
			if (i % 7 != 3 || p.level < 1.0f || p.last || c.points[i - 1].last) {
				continue;
			}
			++seen;
			const SurfacePoint here = surface.sample(p.x, p.z);
			InlandWater water;
			const bool found = surface.inland_water(p.x, p.z, water);
			dry += (!found || water.level < double(here.height)) && here.frozen < 0.5f ? 1 : 0;
			carried += std::fabs(water.flow_x) + std::fabs(water.flow_z) > 0.2f ? 1 : 0;
			const double dx = (q.x - p.x) / double(q.along - p.along);
			const double dz = (q.z - p.z) / double(q.along - p.along);
			for (const double side : { -1.0, 1.0 }) {
				const double bx = p.x - dz * side * (double(p.half) + 2.0);
				const double bz = p.z + dx * side * (double(p.half) + 2.0);
				if (!surface.inland_water(bx, bz, water)) { // else another one joins here
					++banks;
					leaking += surface.sample(bx, bz).height < p.level ? 1 : 0;
				}
			}
		}
	}
	MESSAGE("looked at " << length / 1000.0 << " km, cut on average " << cut / std::max(1.0, double(seen) * 7.0) << " m, at most " << deepest);
	MESSAGE("dry " << dry << ", leaking banks " << leaking << " of " << banks << ", mouths " << mouths << " (dry: " << dry_mouths << ")");
	CHECK(uphill == 0);
	CHECK(dry * 100 <= seen);
	CHECK(carried * 10 > seen * 6);
	CHECK(leaking * 30 <= banks);
	CHECK(deepest < 95.0); // a gorge through a hill, now and then
	CHECK(dry_mouths * 10 <= mouths);
}

TEST_CASE("rivers and lakes: sizes follow from the land") {
	// Islands and the small continents of small worlds have no broad rivers.
	const WorldSurface small(make_map(11, 400.0f));
	float widest = 0.0f;
	for (const River &r : small.waters().rivers()) {
		widest = std::max(widest, r.to);
	}
	MESSAGE("small world: " << small.waters().rivers().size() << " rivers, widest " << 2.0f * widest << " m");
	CHECK(widest < 30.0f);
	const WorldMap map = make_map(77, 40000.0f);
	const auto start = std::chrono::steady_clock::now();
	const WorldSurface large(map);
	const double seconds = seconds_since(start);
	float broad = 0.0f;
	for (const River &r : large.waters().rivers()) {
		broad = std::max(broad, r.to);
	}
	MESSAGE("Earth-sized world: " << seconds << " s, rivers " << large.waters().rivers().size() << ", lakes " << large.waters().lakes().size() << ", widest " << 2.0f * broad << " m");
	CHECK(seconds < 30.0);
	// However large the land: a few tens of metres at most, and most of them in between.
	CHECK(broad > 18.0f);
	CHECK(broad <= 30.0f);
	std::size_t medium = 0, springs = 0, flat = 0;
	for (const River &r : large.waters().rivers()) {
		medium += r.to > 9.0f && r.to < 24.0f ? 1 : 0;
		springs += r.spring ? 1 : 0;
	}
	for (std::size_t n = 0; n < large.waters().rivers().size(); n += 97) {
		const River &r = large.waters().rivers()[n];
		const RiverNode &a = large.waters().nodes(r)[0];
		flat += r.spring && large.sample(a.x, a.z).rugged < 0.2f && a.level < 90.0f ? 1 : 0;
	}
	MESSAGE("medium: " << medium << ", springs: " << springs << ", of some springs on plains: " << flat);
	CHECK(medium * 10 > large.waters().rivers().size() * 6);
	CHECK(flat * 97 * 8 < springs);
}

TEST_CASE("rivers and lakes: a continent of a world of the usual size has a few rivers, most with lakes") {
	// Land masses of the map, and the rivers that reach the sea from each.
	int continents = 0, rivers = 0, with_lakes = 0, fewest = 1 << 20;
	for (const std::uint64_t seed : { 5ull, 23ull, 71ull }) {
		const WorldMap map = make_map(seed, 800.0f);
		const WorldSurface surface(map);
		const Waters &w = surface.waters();
		const int res = map.resolution();
		const double pixel = map.side() / res;
		std::vector<int> mass(std::size_t(res) * res, -1);
		std::vector<double> km2;
		for (int start = 0; start < res * res; ++start) {
			if (mass[std::size_t(start)] >= 0 || map.shape()[std::size_t(start)] <= 0.0f) {
				continue;
			}
			std::vector<int> open{ start };
			mass[std::size_t(start)] = int(km2.size());
			double area = 0.0;
			while (!open.empty()) {
				const int i = open.back();
				open.pop_back();
				area += pixel * pixel / 1e6;
				for (const int d : { 1, -1, res, -res }) {
					const int n = i + d;
					if (n >= 0 && n < res * res && std::abs(n % res - i % res) <= 1 && mass[std::size_t(n)] < 0 && map.shape()[std::size_t(n)] > 0.0f) {
						mass[std::size_t(n)] = int(km2.size());
						open.push_back(n);
					}
				}
			}
			km2.push_back(area);
		}
		std::vector<int> mouths(km2.size(), 0), fed(km2.size(), 0);
		const auto mass_at = [&](double x, double z) {
			const int px = std::clamp(int((x / map.side() + 0.5) * res), 0, res - 1);
			const int pz = std::clamp(int((z / map.side() + 0.5) * res), 0, res - 1);
			for (int r = 0; r < 4; ++r) {
				for (int dz = -r; dz <= r; ++dz) {
					for (int dx = -r; dx <= r; ++dx) {
						const int x2 = std::clamp(px + dx, 0, res - 1), z2 = std::clamp(pz + dz, 0, res - 1);
						if (mass[std::size_t(z2) * res + x2] >= 0) {
							return mass[std::size_t(z2) * res + x2];
						}
					}
				}
			}
			return -1;
		};
		// Which rivers have a lake somewhere upstream: follow every river down, marking.
		std::vector<std::uint8_t> lake_above(w.rivers().size(), 0);
		const auto near_lake = [&](const RiverNode &n) {
			for (const Lake &l : w.lakes()) {
				if (l.kind != Lake::kOasis && std::hypot(l.x - n.x, l.z - n.z) < double(l.radius) * 1.6 + 300.0) {
					return true;
				}
			}
			return false;
		};
		for (std::size_t r = 0; r < w.rivers().size(); ++r) {
			const River &river = w.rivers()[r];
			const RiverNode *nodes = w.nodes(river);
			for (int k = 0; k < river.nodes && !lake_above[r]; ++k) {
				lake_above[r] = near_lake(nodes[k]) ? 1 : 0;
			}
		}
		// Rivers are listed from their springs down: what feeds one comes before it.
		for (std::size_t r = 0; r < w.rivers().size(); ++r) {
			const River &a = w.rivers()[r];
			const RiverNode &end = w.nodes(a)[a.nodes - 1];
			for (std::size_t q = r + 1; q < w.rivers().size() && lake_above[r]; ++q) {
				const RiverNode &start = w.nodes(w.rivers()[q])[0];
				if (std::hypot(start.x - end.x, start.z - end.z) < 1.0) {
					lake_above[q] = 1;
				}
			}
		}
		// Kilometres of river that drain through each, with what runs into it.
		std::vector<double> system(w.rivers().size(), 0.0);
		for (std::size_t r = 0; r < w.rivers().size(); ++r) {
			const River &a = w.rivers()[r];
			const RiverNode *n = w.nodes(a);
			for (int k = 0; k + 1 < a.nodes; ++k) {
				system[r] += std::hypot(n[k + 1].x - n[k].x, n[k + 1].z - n[k].z) / 1000.0;
			}
			for (std::size_t q = r + 1; q < w.rivers().size(); ++q) {
				const RiverNode &start = w.nodes(w.rivers()[q])[0];
				if (std::hypot(start.x - n[a.nodes - 1].x, start.z - n[a.nodes - 1].z) < 1.0) {
					system[q] += system[r];
					break;
				}
			}
		}
		for (std::size_t r = 0; r < w.rivers().size(); ++r) {
			const River &river = w.rivers()[r];
			if (!river.mouth) {
				continue;
			}
			const RiverNode &end = w.nodes(river)[river.nodes - 1];
			const int m = mass_at(end.x, end.z);
			if (m >= 0 && system[r] >= 8.0) { // a river one would call one, not a brook down to the coast
				++mouths[std::size_t(m)];
				fed[std::size_t(m)] += lake_above[r];
			}
		}
		for (std::size_t m = 0; m < km2.size(); ++m) {
			if (km2[m] > 20000.0 && km2[m] < 150000.0) { // a medium continent
				MESSAGE("seed " << seed << ": continent of " << int(km2[m]) << " km2, rivers of 8 km or more to the sea " << mouths[m] << ", from lakes " << fed[m]);
				++continents;
				rivers += mouths[m];
				with_lakes += fed[m];
				fewest = std::min(fewest, mouths[m]);
			}
		}
	}
	MESSAGE("medium continents " << continents << ", rivers " << rivers << ", from lakes " << with_lakes);
	REQUIRE(continents > 0);
	CHECK(rivers >= 4 * continents);
	CHECK(fewest >= 3);
	CHECK(with_lakes * 2 >= rivers);
}

TEST_CASE("rivers and lakes: lakes lie level in their hollows") {
	const WorldSurface &surface = water_surface();
	Rng rng(3);
	int low = 0, rims = 0;
	for (const Lake &lake : surface.waters().lakes()) {
		const SurfacePoint middle = surface.sample(lake.x, lake.z);
		InlandWater water;
		if (lake.kind == Lake::kFrozen) {
			CHECK(middle.frozen == 1.0f);
			CHECK(std::fabs(middle.height - lake.level) < 0.3f);
			CHECK(!surface.inland_water(lake.x, lake.z, water));
			continue;
		}
		CHECK(middle.height < lake.level - 0.4f);
		for (int i = 0; i < 12; ++i) {
			// Outward until the shore: there the ground comes out of the water, and water never
			// simply ends with nothing to hold it.
			const double dx = rng.range(-1.0f, 1.0f), dz = rng.range(-1.0f, 1.0f);
			const double length = std::sqrt(dx * dx + dz * dz) + 1e-6;
			double r = 0.0;
			float ground = 0.0f;
			do {
				r += 1.0;
				ground = surface.sample(lake.x + dx / length * r, lake.z + dz / length * r).height;
			} while (r < 60000.0 && ground < lake.level && surface.inland_water(lake.x + dx / length * r, lake.z + dz / length * r, water));
			++rims;
			low += ground < lake.level - 0.05f ? 1 : 0;
		}
	}
	MESSAGE("shores under the level: " << low << " of " << rims);
	CHECK(low * 20 <= rims);
	// Palms stand round oases, and nowhere else.
	int oases = 0, palms = 0;
	for (const Lake &lake : surface.waters().lakes()) {
		if (lake.kind != Lake::kOasis || oases > 40) {
			continue;
		}
		++oases;
		std::vector<TreeItem> trees;
		const auto bx = std::int64_t(std::floor(lake.x / kTreeBlock)), bz = std::int64_t(std::floor(lake.z / kTreeBlock));
		for (int j = -3; j <= 3; ++j) {
			for (int i = -3; i <= 3; ++i) {
				build_trees(surface, bx + i, bz + j, float(i * kTreeBlock), float(j * kTreeBlock), trees);
			}
		}
		for (const TreeItem &t : trees) {
			palms += t.kind == TreeKind::Palm ? 1 : 0;
			InlandWater water;
			CHECK((!surface.inland_water(double(bx) * kTreeBlock + t.x, double(bz) * kTreeBlock + t.z, water) || water.level < double(t.y)));
		}
	}
	MESSAGE("oases: " << oases << ", palms " << palms);
	CHECK(palms >= 3 * oases);
}

TEST_CASE("rivers and lakes: no tree stands in a lake's water, on its banks either") {
	const WorldSurface &surface = water_surface();
	const Waters &waters = surface.waters();
	int lakes = 0, near = 0, wet = 0;
	for (const Lake &lake : waters.lakes()) {
		if (lake.kind != Lake::kClear || lakes >= 60) {
			continue;
		}
		++lakes;
		std::vector<TreeItem> trees;
		const int reach = std::clamp(int(lake.radius / kTreeBlock) + 2, 2, 8);
		const auto bx = std::int64_t(std::floor(lake.x / kTreeBlock)), bz = std::int64_t(std::floor(lake.z / kTreeBlock));
		for (int j = -reach; j <= reach; ++j) {
			for (int i = -reach; i <= reach; ++i) {
				build_trees(surface, bx + i, bz + j, float(i * kTreeBlock), float(j * kTreeBlock), trees);
			}
		}
		for (const TreeItem &t : trees) {
			const double x = double(bx) * kTreeBlock + t.x, z = double(bz) * kTreeBlock + t.z;
			const float in = waters.in_hollow(lake, x, z);
			near += in > 0.3f ? 1 : 0;
			if (in > Waters::kShownFrom && t.y < lake.level) {
				++wet;
			}
		}
	}
	MESSAGE("lakes " << lakes << ", trees by them " << near << ", in their water " << wet);
	CHECK(lakes > 5);
	CHECK(wet == 0);
}

TEST_CASE("rivers and lakes: the ground has no steps in it, and is the same in every copy of the map") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	Rng rng(9);
	double worst = 0.0;
	int steps = 0;
	const double side = surface.size();
	const auto start = std::chrono::steady_clock::now();
	for (int i = 0; i < 6000; ++i) {
		double x, z;
		if (i % 4 == 0 && !w.lakes().empty()) {
			const Lake &lake = w.lakes()[rng.next() % w.lakes().size()];
			x = lake.x + double(rng.range(-1.3f, 1.3f) * lake.radius);
			z = lake.z + double(rng.range(-1.3f, 1.3f) * lake.radius);
		} else {
			const std::size_t r = (rng.next() % 40) * (w.rivers().size() / 40);
			const Course &c = w.course(r);
			const Course::Point &p = c.points[rng.next() % c.points.size()];
			const float far = i % 4 == 1 ? 400.0f : 3.0f * p.half + 8.0f;
			x = p.x + double(rng.range(-far, far));
			z = p.z + double(rng.range(-far, far));
		}
		const SurfacePoint a = surface.sample(x, z);
		const SurfacePoint b = surface.sample(x + 0.0005, z);
		const double jump = std::fabs(double(a.height - b.height));
		worst = std::max(worst, jump);
		steps += jump > 0.06 ? 1 : 0;
		CHECK(surface.sample(side - x, -z).height == doctest::Approx(a.height).epsilon(1e-3));
	}
	MESSAGE("largest difference over half a millimetre: " << worst << ", steps " << steps << ", " << seconds_since(start) << " s");
	CHECK(steps == 0);
}

TEST_CASE("rivers and lakes: quick to look up") {
	const Waters &w = water_surface().waters();
	const std::size_t count = std::min<std::size_t>(w.rivers().size(), 40);
	auto from = std::chrono::steady_clock::now();
	for (std::size_t r = 0; r < count; ++r) {
		w.course(w.rivers().size() - 1 - r);
	}
	MESSAGE("one course: " << seconds_since(from) / double(count) * 1000.0 << " ms");
	from = std::chrono::steady_clock::now();
	float sum = 0.0f;
	for (int i = 0; i < 40000; ++i) {
		const Course &c = w.course(w.rivers().size() - 1 - std::size_t(i) % count);
		const Course::Point &p = c.points[std::size_t(i / 40) % c.points.size()];
		sum += water_surface().sample(p.x + i % 100, p.z + i % 70).height;
	}
	MESSAGE("one point near rivers: " << seconds_since(from) / 40000.0 * 1e6 << " us (" << sum << ")");
}

TEST_CASE("rivers and lakes: meshes of water lie where the water is") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	int triangles = 0, wrong = 0, points = 0, hanging = 0;
	for (std::size_t n = 0; n < w.rivers().size(); n += w.rivers().size() / 40 + 1) {
		const RiverNode &a = w.nodes(w.rivers()[n])[0];
		const double x0 = std::floor(a.x / 2048.0) * 2048.0;
		const double z0 = std::floor(a.z / 2048.0) * 2048.0;
		const WaterMesh mesh = w.mesh(x0, z0, 2048.0, 8.0, 0.0f);
		triangles += int(mesh.indices.size() / 3);
		for (std::size_t i = 0; i < mesh.positions.size() / 3; i += 7) {
			if (mesh.flow[i * 4 + 3] > -0.5f || mesh.kind[i * 4] > 0.5f || mesh.kind[i * 4 + 3] > 0.5f) {
				continue; // at the bank or beyond; lakes
			}
			++points;
			InlandWater water;
			const double x = x0 + double(mesh.positions[i * 3]), z = z0 + double(mesh.positions[i * 3 + 2]);
			const bool found = w.at(x, z, water);
			const float under = mesh.positions[i * 3 + 1] - surface.sample(x, z).height;
			hanging += under > 12.0f ? 1 : 0;
			wrong += !found || std::fabs(water.level - double(mesh.positions[i * 3 + 1])) > 1.0 ? 1 : 0;
		}
	}
	MESSAGE("triangles in 40 squares: " << triangles << ", wrong points " << wrong << " of " << points << ", more than 12 m over the ground: " << hanging);
	CHECK(points > 100);
	CHECK(wrong * 20 <= points);
	CHECK(hanging * 200 <= points);

	// Divided for waves to move, it covers as much, in pieces no larger than asked for, each knowing which
	// way the river runs there.
	const RiverNode &a = w.nodes(w.rivers()[0])[0];
	const double x0 = std::floor(a.x / 512.0) * 512.0, z0 = std::floor(a.z / 512.0) * 512.0;
	const WaterMesh coarse = w.mesh(x0, z0, 512.0, 8.0, 0.0f), fine = w.mesh(x0, z0, 512.0, 8.0, 0.0f, {}, 1.6f);
	const auto covered = [](const WaterMesh &mesh, float &longest) {
		double sum = 0.0;
		for (std::size_t i = 0; i + 2 < mesh.indices.size(); i += 3) {
			const float *p = &mesh.positions[std::size_t(mesh.indices[i]) * 3], *q = &mesh.positions[std::size_t(mesh.indices[i + 1]) * 3], *r = &mesh.positions[std::size_t(mesh.indices[i + 2]) * 3];
			sum += 0.5 * std::fabs(double(q[0] - p[0]) * double(r[2] - p[2]) - double(q[2] - p[2]) * double(r[0] - p[0]));
			if (mesh.kind[std::size_t(mesh.indices[i]) * 4] < 0.5f) {
				longest = std::max({ longest, std::hypot(q[0] - p[0], q[2] - p[2]), std::hypot(r[0] - p[0], r[2] - p[2]) });
			}
		}
		return sum;
	};
	float longest_coarse = 0.0f, longest_fine = 0.0f;
	const double area = covered(coarse, longest_coarse);
	CHECK(area > 100.0);
	CHECK(covered(fine, longest_fine) == doctest::Approx(area).epsilon(0.03));
	CHECK(longest_fine < 0.6f * longest_coarse);
	CHECK(fine.way.size() == fine.kind.size());
	for (std::size_t i = 0; i < fine.way.size(); i += 4) {
		if (fine.kind[i] < 0.5f) {
			CHECK(std::hypot(fine.way[i], fine.way[i + 1]) > 0.5f);
			CHECK(fine.way[i + 2] > 0.0f);
		}
	}
}

TEST_CASE("rivers, lakes and volcanoes drawn on the map take shape on the ground") {
	WorldMap map = make_map(77, 400.0f, true); // only a world with nations can be saved
	const int res = map.resolution();
	// Land well away from the coast, not iced over.
	const auto find = [&](float desert_from, float desert_to, int skip, float most_rugged = 0.3f) {
		for (std::size_t i = 7 * std::size_t(skip) * res; i < map.pixel_count(); ++i) {
			const int x = int(i % res);
			const int y = int(i / res);
			if (x > res / 5 && y > res / 5 && x < res * 4 / 5 && y < res * 4 / 5 && map.shape()[i] > 0.25f && map.shape()[i] < 0.5f && map.arctic()[i] < 0.1f &&
					map.desert()[i] >= desert_from && map.desert()[i] <= desert_to && map.rugged()[i] < most_rugged) {
				return i;
			}
		}
		return std::size_t(0);
	};
	const auto direction = [&](std::size_t i) {
		double x, z;
		map.pixel_to_km(int(i % res), int(i / res), x, z);
		return map.direction_at(x, z);
	};
	MapPainter painter;
	const auto dab = [&](Brush brush, std::size_t pixel, float pixels) {
		painter.begin_stroke(map, brush);
		painter.dab(map, direction(pixel), pixels * 3.5f / float(res), 1.0f);
		CHECK(painter.end_stroke(map));
	};
	const std::size_t in_desert = find(0.8f, 1.0f, 1);
	const std::size_t in_green = find(0.0f, 0.1f, 1, 0.06f);
	// The most rugged mountain away from the edges.
	std::size_t cone = 0;
	for (std::size_t i = 0; i < map.pixel_count(); ++i) {
		const int x = int(i % res);
		const int y = int(i / res);
		if (x > res / 5 && y > res / 5 && x < res * 4 / 5 && y < res * 4 / 5 && map.mountain(i) && map.arctic()[i] < 0.3f &&
				(cone == 0 || map.rugged()[i] > map.rugged()[cone])) {
			cone = i;
		}
	}
	const std::size_t plain = find(0.0f, 0.1f, res / 9, 0.06f);
	REQUIRE(in_desert != 0);
	REQUIRE(in_green != 0);
	REQUIRE(cone != 0);
	const auto place = [&](std::size_t i) { return std::pair<double, double>{ (double(i % res) + 0.5) / res * map.side() - 0.5 * map.side(), (double(i / res) + 0.5) / res * map.side() - 0.5 * map.side() }; };
	const WorldSurface before(map);
	dab(Brush::River, in_desert, 1.0f);
	dab(Brush::Lake, in_green, 5.0f);
	dab(Brush::Volcano, cone, 8.0f);
	const WorldSurface after(map);
	const auto near_river = [&](const WorldSurface &s, std::size_t pixel) {
		const auto at = place(pixel);
		double nearest = 1e9;
		for (const River &r : s.waters().rivers()) {
			for (std::uint32_t k = 0; k < r.traced; ++k) {
				nearest = std::min(nearest, std::hypot(double(s.waters().trace(r)[k * 2]) - at.first, double(s.waters().trace(r)[k * 2 + 1]) - at.second));
			}
		}
		return nearest;
	};
	const double pixel = map.side() / res;
	CHECK(near_river(before, in_desert) > 2.0 * pixel); // none in a desert by itself
	CHECK(near_river(after, in_desert) < 1.5 * pixel);
	const auto lake_at = place(in_green);
	InlandWater water;
	// Most of what was drawn is under water; hills in it may stand out.
	int wet = 0, deep = 0;
	for (int k = 0; k < 49; ++k) {
		const double x = lake_at.first + (k % 7 - 3) * pixel;
		const double z = lake_at.second + (k / 7 - 3) * pixel;
		const bool there = after.inland_water(x, z, water) && water.level > after.height(x, z);
		wet += there;
		deep += there && water.level > after.height(x, z) + 2.0;
	}
	MESSAGE("of 49 places in a drawn lake " << wet << " are wet, " << deep << " deep");
	CHECK(wet > 20);
	CHECK(deep > 12);
	// The volcano: a crater in the top of the mountain drawn on, its rim no higher than the
	// mountain was, its flanks the mountain's.
	// (The world may have volcanoes of its own on its large mountain ranges; drawn ones come first.)
	const auto cone_at = place(cone);
	const auto drawn_near = [&](const WorldSurface &s) {
		const Volcano *nearest = nullptr;
		for (const Volcano &o : s.volcanoes()) {
			if (std::hypot(o.x - cone_at.first, o.z - cone_at.second) < 10.0 * pixel && (nearest == nullptr || std::hypot(o.x - cone_at.first, o.z - cone_at.second) < std::hypot(nearest->x - cone_at.first, nearest->z - cone_at.second))) {
				nearest = &o;
			}
		}
		return nearest;
	};
	REQUIRE(drawn_near(before) == nullptr);
	REQUIRE(drawn_near(after) != nullptr);
	const Volcano &v = *drawn_near(after);
	const float top = before.height(v.x, v.z);
	for (int k = 0; k < 8; ++k) {
		const double a = k * 0.785398;
		CHECK(top >= before.height(v.x + std::cos(a) * v.crater, v.z + std::sin(a) * v.crater) - 5.0f);   // the mountain's top
		const float rim = after.height(v.x + std::cos(a) * v.crater, v.z + std::sin(a) * v.crater);
		CHECK(rim > after.height(v.x, v.z) + 0.5f * v.depth);                                               // a crater
		CHECK(rim <= std::max(top, v.base + v.height) + 2.0f);
		const double far = 1.02 * v.radius;
		CHECK(after.height(v.x + std::cos(a) * far, v.z + std::sin(a) * far) == doctest::Approx(before.height(v.x + std::cos(a) * far, v.z + std::sin(a) * far)).epsilon(0.02));
	}
	CHECK(v.crater > 0.05f * v.radius);
	CHECK(v.crater < 0.45f * v.radius);
	MESSAGE("volcano: radius ", v.radius, " m, crater ", v.crater, " m, ", v.depth, " m deep, rim ", v.base + v.height, " m, top was ", top, " m");
	// None on flat land.
	REQUIRE(plain != 0);
	painter.begin_stroke(map, Brush::Volcano);
	painter.dab(map, direction(plain), 8.0f * 3.5f / float(res), 1.0f);
	CHECK(!painter.end_stroke(map));
	// And taken away again.
	dab(Brush::Bare, in_desert, 3.0f);
	dab(Brush::Bare, in_green, 9.0f);
	dab(Brush::Bare, cone, 10.0f);
	const WorldSurface bare(map);
	CHECK(near_river(bare, in_desert) > 1.5 * pixel);
	for (int k = 0; k < 49; ++k) {
		const double x = lake_at.first + (k % 7 - 3) * pixel;
		const double z = lake_at.second + (k / 7 - 3) * pixel;
		CHECK(!(bare.inland_water(x, z, water) && water.level > bare.height(x, z)));
	}
	CHECK(drawn_near(bare) == nullptr);
	for (int k = 0; k < 6; ++k) {
		CHECK(painter.undo(map));
	}
	CHECK(!map.painted());
	// Saved and loaded with everything else.
	REQUIRE(painter.redo(map));
	WorldMap copy(map.settings());
	const std::vector<std::uint8_t> bytes = map.pack();
	REQUIRE(copy.unpack(bytes.data(), bytes.size()));
	CHECK(copy.features() == map.features());
}

TEST_CASE("water's edge: found where wet meets dry, pointing at the water") {
	const WorldSurface &surface = water_surface();
	const auto wet = [&](double x, double z) {
		InlandWater water;
		const float height = surface.height(x, z);
		return (surface.inland_water(x, z, water) && water.level > height) || (height < 0.0f && surface.sea_possible(x, z));
	};
	int edges = 0, rivers = 0, lakes = 0, narrow = 0, puddles = 0;
	const auto look = [&](double x, double z) {
		for (const unp::worldgen::Waterside &edge : unp::worldgen::find_waterside(surface, x, z, 1500.0f, 24)) {
			++edges;
			rivers += edge.kind == unp::worldgen::Waterside::kRiver;
			lakes += edge.kind == unp::worldgen::Waterside::kLake;
			CHECK(wet(edge.x, edge.z));
			CHECK(std::hypot(edge.x - x, edge.z - z) <= 1560.0);
			CHECK(std::hypot(edge.out_x, edge.out_z) == doctest::Approx(1.0).epsilon(0.001));
			puddles += wet(edge.x - 1.0 * edge.out_x, edge.z - 1.0 * edge.out_z);   // dry a step back, but for a puddle on the beach
			narrow += wet(edge.x - 3.0 * edge.out_x, edge.z - 3.0 * edge.out_z);   // or a spit of land between two waters
		}
	};
	const auto &all = surface.waters().rivers();
	for (std::size_t i = 0; i < all.size() && i < 12; ++i) {
		const auto &course = surface.waters().course(i);
		const auto &middle = course.points[course.main / 2];
		look(middle.x + middle.half * 3.0, middle.z);
	}
	for (std::size_t i = 0; i < surface.waters().lakes().size() && i < 12; ++i) {
		look(surface.waters().lakes()[i].x, surface.waters().lakes()[i].z);
	}
	CHECK(edges > 100);
	CHECK(puddles * 100 < edges);
	CHECK(narrow * 50 < edges);
	CHECK(rivers > 20);
	CHECK(lakes > 20);
}

TEST_CASE("the shore: how far it is, on both sides") {
	const WorldSurface &surface = water_surface();
	const double half = surface.size() * 0.4;
	unp::worldgen::Rng rng(12);
	int beaches = 0, checked = 0, off = 0;
	for (int i = 0; i < 20000 && beaches < 12; ++i) {
		const double x = rng.range(float(-half), float(half)), z = rng.range(float(-half), float(half));
		const float here = surface.height(x, z);
		if (here < 0.2f || here > 3.0f) {
			continue;
		}
		constexpr int kSide = 96;
		constexpr double kStep = 2.0;
		const std::vector<unp::worldgen::ShorePoint> points = unp::worldgen::measure_shore(surface, x, z, kStep, kSide);
		REQUIRE(points.size() == std::size_t(kSide) * kSide);
		int wet = 0;
		for (const auto &p : points) {
			CHECK((p.out < 0.0f) == (p.height >= 0.0f && p.out != 0.0f));
			wet += p.height < 0.0f;
		}
		if (wet < 500 || wet > 8500) {
			continue;
		}
		++beaches;
		// Never further than the nearest point on the other side, and not much nearer.
		for (std::size_t n = 0; n < points.size(); n += 211) {
			double nearest = 1e9;
			for (std::size_t m = 0; m < points.size(); ++m) {
				if ((points[m].height < 0.0f) != (points[n].height < 0.0f)) {
					nearest = std::min(nearest, kStep * std::hypot(double(m % kSide) - double(n % kSide), double(m / kSide) - double(n / kSide)));
				}
			}
			const double found = std::fabs(points[n].out);
			++checked;
			off += found > nearest * 1.1 + 0.1 || found < nearest - 3.0;
		}
	}
	MESSAGE("beaches " << beaches << ", points " << checked << ", off " << off);
	CHECK(beaches > 3);
	CHECK(off * 50 < checked);
}

TEST_CASE("rivers: what is drawn follows the ground on hills, and fades where a river begins or meets a lake") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	const auto ground = [&](double x, double z) { return surface.height(x, z); };
	int inner = 0, buried = 0, edges = 0, hanging = 0, starts = 0, sudden = 0;
	const auto start = std::chrono::steady_clock::now();
	for (std::size_t n = 0; n < w.rivers().size(); n += w.rivers().size() / 40 + 1) {
		const River &river = w.rivers()[n];
		const RiverNode &a = w.nodes(river)[0];
		const double x0 = std::floor(a.x / 2048.0) * 2048.0;
		const double z0 = std::floor(a.z / 2048.0) * 2048.0;
		const WaterMesh mesh = w.mesh(x0, z0, 2048.0, 8.0, 0.0f, ground);
		for (std::size_t i = 0; i < mesh.positions.size() / 3; i += 3) {
			if (mesh.kind[i * 4] > 0.5f || mesh.positions[i * 3 + 1] < 1.0f) {
				continue; // lakes; by the sea
			}
			const float outside = mesh.flow[i * 4 + 3], share = mesh.kind[i * 4 + 2];
			const float over = mesh.positions[i * 3 + 1] - ground(x0 + double(mesh.positions[i * 3]), z0 + double(mesh.positions[i * 3 + 2]));
			if (outside > 1.9f) {
				++edges;
				hanging += share > 0.99f && over > 0.1f ? 1 : 0;
			} else {
				++inner;
				buried += over < -0.01f ? 1 : 0;
			}
			if (river.spring && mesh.flow[i * 4] <= 0.0f) {
				++starts;
				sudden += share > 0.01f && share < 0.99f ? 1 : 0;
			}
		}
	}
	MESSAGE("inner points " << inner << ", under the ground " << buried << "; at the edge " << edges << ", in the air " << hanging << "; 40 squares in " << seconds_since(start) << " s");
	CHECK(inner > 1000);
	CHECK(buried * 200 <= inner);
	CHECK(hanging * 50 <= edges);
	CHECK(starts > 0);
	CHECK(sudden * 4 <= starts);
}
