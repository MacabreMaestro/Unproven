#include <doctest/doctest.h>

#include "core/worldgen/forest.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <chrono>
#include <cmath>

using namespace unp;
using namespace unp::worldgen;

namespace {
const WorldMap &water_map() {
	static const WorldMap map = [] {
		WorldMapSettings settings;
		settings.seed = 4242;
		settings.resolution = 1024;
		return generate_world_map(settings);
	}();
	return map;
}

const WorldSurface &water_surface() {
	static const WorldSurface surface(water_map());
	return surface;
}

// A place in the middle of a river, `t` down a link.
void on_river(const Waters &w, const RiverLink &l, double t, double &x, double &z) {
	w.unbend(l.ax + (l.bx - l.ax) * t, l.az + (l.bz - l.az) * t, x, z);
}
} // namespace

TEST_CASE("rivers and lakes: there are some, they run downhill and hold their water") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	MESSAGE("river links: " << w.links().size() << ", lakes: " << w.lakes().size());
	CHECK(w.links().size() > 100);
	CHECK(w.lakes().size() > 5);
	int uphill = 0, deserts = 0, dry = 0, seen = 0, leaking = 0, banks = 0, carried = 0;
	for (std::size_t n = 0; n < w.links().size(); n += 3) {
		const RiverLink &l = w.links()[n];
		uphill += w.level(l, 0.0f) < w.level(l, 1.0f) - 1e-4f ? 1 : 0;
		for (const double t : { 0.2, 0.5, 0.8 }) {
			const float level = w.level(l, float(t));
			if (level < 1.0f) {
				continue;   // by the sea
			}
			double x = 0.0, z = 0.0;
			on_river(w, l, t, x, z);
			const SurfacePoint p = surface.sample(x, z);
			deserts += p.desert > 0.6f ? 1 : 0;
			++seen;
			InlandWater water;
			dry += (!surface.inland_water(x, z, water) || water.level < double(p.height)) && p.frozen < 0.5f ? 1 : 0;
			carried += std::fabs(water.flow_x) + std::fabs(water.flow_z) > 0.2f ? 1 : 0;
			// Just outside the bank the ground is at least as high as the water.
			const double dx = l.bx - l.ax, dz = l.bz - l.az;
			const double length = std::sqrt(dx * dx + dz * dz);
			const double half = l.from + (l.to - l.from) * t + 3.5;
			for (const double side : { -1.0, 1.0 }) {
				double bx = 0.0, bz = 0.0;
				w.unbend(l.ax + dx * t - dz / length * half * side, l.az + dz * t + dx / length * half * side, bx, bz);
				InlandWater other;
				if (surface.inland_water(bx, bz, other)) {
					continue;   // another river joins here
				}
				++banks;
				leaking += surface.sample(bx, bz).height < level ? 1 : 0;
			}
		}
	}
	CHECK(uphill == 0);
	CHECK(deserts * 50 <= seen);
	CHECK(dry * 100 <= seen);
	CHECK(carried * 10 > seen * 7);
	MESSAGE("banks under water: " << leaking << " of " << banks);
	CHECK(leaking * 30 <= banks);
}

TEST_CASE("rivers and lakes: lakes are level basins with a shore all round") {
	const WorldSurface &surface = water_surface();
	Rng rng(3);
	int low = 0, rims = 0, shallow = 0, clear = 0;
	for (const Lake &lake : surface.waters().lakes()) {
		const SurfacePoint middle = surface.sample(lake.x, lake.z);
		if (lake.kind == Lake::kFrozen) {
			CHECK(middle.frozen == 1.0f);
			CHECK(std::fabs(middle.height - lake.level) < 0.1f);
			InlandWater none;
			CHECK(!surface.inland_water(lake.x, lake.z, none));
			continue;
		}
		++clear;
		shallow += middle.height > lake.level - 0.6f * lake.depth ? 1 : 0;
		for (int i = 0; i < 16; ++i) {
			// Outward until the shore.
			const double dx = rng.range(-1.0f, 1.0f), dz = rng.range(-1.0f, 1.0f);
			const double length = std::sqrt(dx * dx + dz * dz) + 1e-6;
			InlandWater water;
			double r = 0.0;
			while (r < 2.0 * lake.radius && surface.inland_water(lake.x + dx / length * r, lake.z + dz / length * r, water)) {
				r += 1.0;
			}
			++rims;
			low += surface.sample(lake.x + dx / length * (r + 4.0), lake.z + dz / length * (r + 4.0)).height < lake.level ? 1 : 0;
		}
	}
	CHECK(shallow * 10 <= clear);
	// Palms stand round oases, and nowhere else.
	int oases = 0, palms = 0;
	for (const Lake &lake : surface.waters().lakes()) {
		if (lake.kind != Lake::kOasis) {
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
	MESSAGE("shores under the level: " << low << " of " << rims);
	CHECK(low * 15 <= rims);
}

TEST_CASE("rivers and lakes: the ground has no steps in it, and is the same in every copy of the map") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	Rng rng(9);
	double worst = 0.0;
	int steps = 0;
	const double side = surface.size();
	for (int i = 0; i < 4000; ++i) {
		const RiverLink &l = w.links()[rng.next() % w.links().size()];
		const double x = l.ax + rng.range(-2500.0f, 2500.0f);
		const double z = l.az + rng.range(-2500.0f, 2500.0f);
		const SurfacePoint a = surface.sample(x, z);
		const SurfacePoint b = surface.sample(x + 0.0005, z);
		const double jump = std::fabs(double(a.height - b.height));
		worst = std::max(worst, jump);
		steps += jump > 0.06 ? 1 : 0;
		CHECK(surface.sample(side - x, -z).height == doctest::Approx(a.height).epsilon(1e-3));
	}
	MESSAGE("largest difference over half a millimetre: " << worst);
	CHECK(steps == 0);
}

TEST_CASE("rivers and lakes: quick to work out, and to look up") {
	WorldMapSettings settings;
	settings.seed = 77;
	settings.resolution = 1024;
	settings.size_km = 40000.0f;
	const WorldMap map = generate_world_map(settings);
	const auto start = std::chrono::steady_clock::now();
	const WorldSurface surface(map);
	const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
	MESSAGE("Earth-sized world: " << seconds << " s, links " << surface.waters().links().size() << ", lakes " << surface.waters().lakes().size());
	CHECK(seconds < 60.0);
	float widest = 0.0f;
	for (const RiverLink &l : surface.waters().links()) {
		widest = std::max(widest, l.to);
	}
	float small = 0.0f;
	for (const RiverLink &l : water_surface().waters().links()) {
		small = std::max(small, l.to);
	}
	MESSAGE("widest river: " << 2.0f * widest << " m, on the small world " << 2.0f * small << " m");
	CHECK(widest > 2.0f * small);
	const auto &links = water_surface().waters().links();
	const auto from = std::chrono::steady_clock::now();
	float sum = 0.0f;
	for (int i = 0; i < 40000; ++i) {
		const RiverLink &l = links[std::size_t(i) % links.size()];
		sum += water_surface().sample(l.ax + i % 300, l.az + i % 700).height;
	}
	const double each = std::chrono::duration<double>(std::chrono::steady_clock::now() - from).count() / 40000.0 * 1e6;
	MESSAGE("one point near rivers: " << each << " us (" << sum << ")");
}

TEST_CASE("rivers and lakes: meshes of water lie where the water is") {
	const WorldSurface &surface = water_surface();
	const Waters &w = surface.waters();
	int triangles = 0, wrong = 0, points = 0, hanging = 0;
	float deepest = 0.0f;
	for (std::size_t n = 0; n < w.links().size(); n += w.links().size() / 40 + 1) {
		const double x0 = std::floor(w.links()[n].ax / 2048.0) * 2048.0;
		const double z0 = std::floor(w.links()[n].az / 2048.0) * 2048.0;
		const WaterMesh mesh = w.mesh(x0, z0, 2048.0, 8.0, 0.0f);
		triangles += int(mesh.indices.size() / 3);
		for (std::size_t i = 0; i < mesh.positions.size() / 3; i += 7) {
			if (mesh.flow[i * 4 + 3] > -0.5f) {
				continue;   // at the bank or beyond
			}
			++points;
			InlandWater water;
			const bool found = w.at(x0 + mesh.positions[i * 3], z0 + mesh.positions[i * 3 + 2], water);
			if (mesh.kind[i * 4] < 0.5f) {
				// A river stands on its bed, also above a waterfall.
				const float under = mesh.positions[i * 3 + 1] - surface.sample(x0 + mesh.positions[i * 3], z0 + mesh.positions[i * 3 + 2]).height;
				hanging += under > 6.0f ? 1 : 0;
				deepest = std::max(deepest, under);
			}
			wrong += !found || std::fabs(water.level - double(mesh.positions[i * 3 + 1])) > 1.5 ? 1 : 0;
		}
	}
	MESSAGE("triangles in 40 squares: " << triangles << ", wrong points " << wrong << " of " << points);
	CHECK(points > 100);
	MESSAGE("river points more than 6 m over the ground: " << hanging << ", most " << deepest << " m");
	CHECK(wrong * 20 <= points);
	CHECK(hanging * 200 <= points);
}
