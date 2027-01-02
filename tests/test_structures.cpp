// Buildings, streets, roads and war works: what stands where, and how it meets the ground.
#include "core/structures/structure_plan.h"
#include "core/worldgen/net.h"
#include "core/worldgen/world_map.h"
#include "core/worldgen/world_surface.h"

#include <doctest/doctest.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <map>
#include <mutex>
#include <thread>

using namespace unp;
using namespace unp::structures;

namespace {
struct World {
	worldgen::WorldMap map;
	worldgen::WorldSurface surface;
	explicit World(std::uint64_t seed, int resolution = 1024) : map(make(seed, resolution)), surface(map) {}
	static worldgen::WorldMap make(std::uint64_t seed, int resolution) {
		worldgen::WorldMapSettings settings;
		settings.seed = seed;
		settings.resolution = resolution;
		return worldgen::generate_world_map(settings);
	}
};
const World &world() {
	static const World one(7);
	return one;
}
// The ground as it is drawn and collided with.
float ground(const worldgen::WorldSurface &s, double x, double z) {
	const std::int64_t i = std::int64_t(std::floor(x / kGroundCell)), j = std::int64_t(std::floor(z / kGroundCell));
	float h[4];
	s.heights(i * kGroundCell, j * kGroundCell, 2, h);
	return GroundSource::on_triangles(h, float(x / kGroundCell - double(i)), float(z / kGroundCell - double(j)));
}
} // namespace

TEST_CASE("structures: every model is closed, lies within its plot and has something to bump into") {
	for (int k = 0; k < kKinds; ++k) {
		const Kind kind = Kind(k);
		const Info &what = info(kind);
		const Model &m = model(kind);
		const std::string name = what.name;
		CAPTURE(name);
		CHECK(m.whole.near.triangles() > 0);
		CHECK(m.whole.far.triangles() < 420);
		CHECK(m.whole.near.triangles() < 2600);
		CHECK((has(kind, kKnockedOver) || !m.whole.solids.empty()));
		if (kind != Kind::HarborCrane && kind != Kind::Trench) {
			CHECK(m.whole.hi.x <= what.width * 0.5f + 1.2f);
			CHECK(m.whole.lo.x >= -what.width * 0.5f - 1.2f);
			CHECK(m.whole.hi.z <= what.depth * 0.5f + 1.2f);
			CHECK(m.whole.lo.z >= -what.depth * 0.5f - 1.2f);
		}
		for (const Mesh *mesh : { &m.whole.near, &m.whole.far, &m.ruin.near, &m.ruin.far }) {
			CHECK(mesh->positions.size() == mesh->normals.size());
			bool good = true;
			for (std::size_t t = 0; t + 2 < mesh->indices.size(); t += 3) { // front faces are clockwise, their normals the other way round
				const auto at = [&](std::size_t i) { const std::size_t v = std::size_t(mesh->indices[i]) * 3; return V3{ mesh->positions[v], mesh->positions[v + 1], mesh->positions[v + 2] }; };
				const std::size_t v = std::size_t(mesh->indices[t]) * 3;
				const V3 n{ mesh->normals[v], mesh->normals[v + 1], mesh->normals[v + 2] };
				good = good && dot(cross(at(t + 1) - at(t), at(t + 2) - at(t)), n) < 1e-4f;
			}
			CHECK(good);
		}
		if (!has(kind, kVanishes)) {
			CHECK(m.ruin.near.triangles() > 0);
		}
	}
}

TEST_CASE("structures: places are laid out on the land, buildings level with the ground around them") {
	const World &w = world();
	const StructurePlan &plan = w.surface.structures();
	REQUIRE(plan.place_count() > 100);
	std::map<Kind, int> count;
	double total_ms = 0.0, slowest = 0.0;
	int towns = 0, empty = 0, buildings = 0, sunk = 0, floating = 0, wet = 0, crooked = 0;
	float worst_up = 0.0f, worst_down = 0.0f;
	std::map<PlaceKind, int> looked;
	for (std::size_t i = 0; i < plan.place_count(); ++i) {
		const auto &place = plan.place(i);
		const int limit = place.kind == PlaceKind::Town ? 40 : place.kind == PlaceKind::Site ? 30 : 40;
		if (looked[place.kind] >= limit || (place.kind != PlaceKind::Front && i % 5 != 0)) {
			continue;
		}
		++looked[place.kind];
		const auto before = std::chrono::steady_clock::now();
		const Layout &l = plan.layout(i);
		const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - before).count();
		total_ms += ms;
		if (ms > slowest) {
			slowest = ms;
			std::printf("  place %d kind %d: %.0f ms, %d structures, %d levels\n", int(i), int(place.kind), ms, int(l.structures.size()), int(l.levels.size()));
		}
		towns += place.kind == PlaceKind::Town;
		empty += l.structures.empty() && place.kind != PlaceKind::Road;
		int n = 0;
		for (const Placed &p : l.structures) {
			++count[p.kind];
			CHECK(std::fabs(l.x + p.x - place.x) < place.reach);
			CHECK(std::fabs(l.z + p.z - place.z) < place.reach);
			if (++n % 7 != 0 || p.kind == Kind::Bridge || p.kind == Kind::Jetty || p.kind == Kind::Trench || p.kind == Kind::BeachStakes) {
				continue;
			}
			const Info &what = info(p.kind);
			if (what.width < 3.0f && what.depth < 3.0f) {
				const float g = ground(w.surface, l.x + p.x, l.z + p.z);
				crooked += std::fabs(g - p.y) > 0.25f;
				continue;
			}
			if (has(p.kind, kLies)) {
				continue;
			}
			++buildings;
			const float floor = p.y - what.floor;
			for (const float u : { -0.5f, 0.0f, 0.5f }) {
				for (const float v : { -0.5f, 0.0f, 0.5f }) {
					const float x = u * what.width, z = v * what.depth;
					const double px = l.x + p.x + x * p.cos + z * p.sin, pz = l.z + p.z - x * p.sin + z * p.cos;
					const float g = ground(w.surface, px, pz) - floor;
					if (g > worst_up && g > 0.3f) {
						std::printf("  %.2f above the floor of %s, place %d (kind %d), at %.0f %.0f, corner %.1f %.1f\n", g, what.name, int(i), int(place.kind), p.x, p.z, u, v);
					}
					if (g < -kSkirt) {
						std::printf("  %.2f below the floor of %s, place %d (kind %d), at %.0f %.0f, corner %.1f %.1f\n", -g, what.name, int(i), int(place.kind), p.x, p.z, u, v);
					}
					worst_up = std::max(worst_up, g), worst_down = std::min(worst_down, g);
					sunk += g > 0.35f;
					floating += g < -kSkirt;
					wet += w.surface.sample(px, pz).water > worldgen::kNoWater * 0.5f;
				}
			}
		}
	}
	std::printf("  %d places, %d towns, %d empty; %.0f ms in all, slowest %.0f ms; %d buildings looked at\n", int(plan.place_count()), towns, empty, total_ms, slowest, buildings);
	std::printf("  corners above the floor: %d (most %.2f m), far below: %d (most %.2f m), wet %d, small things off the ground: %d\n", sunk, worst_up, floating, -worst_down, wet, crooked);
	for (const auto &[kind, n] : count) {
		std::printf("  %s %d;", info(kind).name, n);
	}
	std::printf("\n");
	CHECK(empty <= towns / 6);
	CHECK(sunk < buildings / 50);
	CHECK(floating == 0);
	CHECK(wet == 0);
}

TEST_CASE("structures: every capital is a city, on open land") {
	for (const std::uint64_t seed : { 11, 5 }) {
		const World w(seed);
		const StructurePlan &plan = w.surface.structures();
		const worldgen::Politics &politics = w.map.politics();
		for (std::size_t i = 0; i < plan.place_count(); ++i) {
			const StructurePlan::Place &place = plan.place(i);
			if (place.kind != PlaceKind::Town || politics.settlements[std::size_t(place.settlement)].kind != std::uint8_t(worldgen::SettlementKind::Capital)) {
				continue;
			}
			const Layout &l = plan.layout(i);
			int houses = 0, hall = 0, middle = 0;
			for (const Placed &p : l.structures) {
				const bool home = p.kind <= Kind::OfficeTower;
				houses += home;
				hall += p.kind == Kind::TownHall || p.kind == Kind::LongHouse;
				middle += home && p.x * p.x + p.z * p.z < place.radius * place.radius * 0.16f;
			}
			const float per_km2 = float(houses) / (3.1416f * place.radius * place.radius * 1e-6f);
			std::printf("  seed %d nation %d: radius %.0f m at %.0f m, %d buildings, %.0f for each km2, %d in the middle\n", int(seed), int(place.nation), double(place.radius),
					double(w.surface.natural(place.town_x, place.town_z, 16.0).height), houses, double(per_km2), middle);
			CHECK(hall > 0);
			CHECK(per_km2 > 250.0f);
			CHECK(middle > 40);
		}
	}
}

TEST_CASE("structures: towns have houses, ports reach the water, beaches are defended") {
	worldgen::WorldMapSettings settings;
	settings.seed = 7;
	settings.resolution = 1024;
	settings.kind = int(worldgen::WorldKind::War);
	const worldgen::WorldMap map = worldgen::generate_world_map(settings);
	const worldgen::WorldSurface surface(map);
	const StructurePlan &plan = surface.structures();
	const worldgen::Politics &politics = map.politics();
	struct Found {
		int towns = 0, empty = 0, ports = 0, no_jetty = 0, defended = 0, dry_end = 0, outside = 0;
	} all;
	std::mutex lock;
	std::atomic<std::size_t> next{ 0 };
	const auto work = [&] {
		Found f;
		for (std::size_t i = next++; i < plan.place_count(); i = next++) {
			const StructurePlan::Place &place = plan.place(i);
			const Layout &l = plan.layout(i);
			int houses = 0, jetties = 0, bunkers = 0;
			for (const Placed &p : l.structures) {
				houses += p.kind <= Kind::OfficeTower;
				jetties += p.kind == Kind::Jetty;
				bunkers += p.kind == Kind::CoastBunker;
				f.outside += std::fabs(l.x + p.x - place.x) > place.reach || std::fabs(l.z + p.z - place.z) > place.reach;
			}
			if (place.kind != PlaceKind::Town) {
				continue;
			}
			++f.towns;
			f.empty += houses == 0;
			f.defended += bunkers > 0;
			if (politics.settlements[std::size_t(place.settlement)].flags & worldgen::kPort) {
				++f.ports;
				f.no_jetty += jetties == 0;
				double deepest = 0.0;
				for (const Placed &p : l.structures) {
					if (p.kind == Kind::Jetty) {
						deepest = std::min(deepest, double(surface.height(l.x + p.x + p.sin * 11.0f, l.z + p.z + p.cos * 11.0f)));
					}
				}
				f.dry_end += jetties > 0 && deepest > -0.8;
			}
		}
		const std::lock_guard<std::mutex> hold(lock);
		all.towns += f.towns, all.empty += f.empty, all.ports += f.ports, all.no_jetty += f.no_jetty;
		all.defended += f.defended, all.dry_end += f.dry_end, all.outside += f.outside;
	};
	std::vector<std::thread> workers;
	for (unsigned k = 0; k < std::max(2u, std::thread::hardware_concurrency() / 2u); ++k) {
		workers.emplace_back(work);
	}
	for (std::thread &one : workers) {
		one.join();
	}
	std::printf("  %d towns, %d empty; %d ports, %d without a jetty, %d end on land; %d beaches defended; %d beyond their place\n", all.towns, all.empty, all.ports, all.no_jetty, all.dry_end, all.defended, all.outside);
	CHECK(all.empty * 100 <= all.towns);
	CHECK(all.ports > 5);
	CHECK(all.no_jetty * 10 <= all.ports);
	CHECK(all.dry_end == 0);
	CHECK(all.defended > 3);
	CHECK(all.outside == 0);
}

TEST_CASE("structures: nothing from one place stands on what belongs to another") {
	const World &w = world();
	const StructurePlan &plan = w.surface.structures();
	int looked = 0, on_road = 0, in_each_other = 0, roads = 0;
	std::map<std::string, int> pairs;
	const char *kinds[] = { "town", "site", "road", "front" };
	for (std::size_t i = 0; i < plan.place_count(); i += 2) {
		const StructurePlan::Place &place = plan.place(i);
		if (place.reach > 3000.0f && place.kind == PlaceKind::Town) {
			continue;
		}
		const Layout &l = plan.layout(i);
		for (const StructurePlan::Near &near : plan.places_in(place.x - place.reach, place.z - place.reach, 2.0 * place.reach)) {
			const StructurePlan::Place &other = plan.place(near.place);
			if (near.place == i || (other.kind == PlaceKind::Town && other.reach > 3000.0f)) {
				continue;
			}
			const Layout &o = plan.layout(near.place);
			const double turn = near.turned ? -1.0 : 1.0;
			const double ox = near.x + (o.x - other.x) * turn, oz = near.z + (o.z - other.z) * turn;
			++roads;
			for (const Placed &p : l.structures) {
				const Info &what = info(p.kind);
				if (what.width < 3.0f || what.depth < 3.0f || p.kind == Kind::Bridge || p.kind == Kind::Trench) {
					continue;
				}
				++looked;
				const float x = float((l.x + p.x - ox) * turn), z = float((l.z + p.z - oz) * turn);
				const float half = 0.5f * std::min(what.width, what.depth);
				bool hit = false, bumped = false;
				o.within(o.way_grid, x - half, z - half, x + half, z + half, [&](std::uint32_t k) {
					const Way &way = o.ways[k / 4096u];
					const WayPoint &a = way.points[k % 4096u], &b = way.points[std::min<std::size_t>(k % 4096u + 1, way.points.size() - 1)];
					const float dx = b.x - a.x, dz = b.z - a.z, d2 = dx * dx + dz * dz;
					const float t = d2 > 0.0f ? std::clamp(((x - a.x) * dx + (z - a.z) * dz) / d2, 0.0f, 1.0f) : 0.0f;
					const float ex = x - a.x - dx * t, ez = z - a.z - dz * t;
					hit = hit || std::sqrt(ex * ex + ez * ez) < way.half + half;
				});
				o.within(o.structure_grid, x - half, z - half, x + half, z + half, [&](std::uint32_t k) {
					const Placed &q = o.structures[k];
					const Info &its = info(q.kind);
					const float ex = q.x - x, ez = q.z - z;
					bumped = bumped || (its.width >= 3.0f && its.depth >= 3.0f && std::sqrt(ex * ex + ez * ez) < half + 0.5f * std::min(its.width, its.depth));
				});
				if (hit) {
					std::printf("    %s of place %d, %.0f from its middle (radius %.0f), on place %d from %d to there\n", what.name, int(i), std::sqrt(double(p.x * p.x + p.z * p.z)), double(place.radius), int(near.place), int(other.kind));
				}
				on_road += hit;
				in_each_other += bumped;
				if (hit || bumped) {
					++pairs[std::string(hit ? "on the way of a " : "in a building of a ") + kinds[int(other.kind)] + ": " + what.name + " of a " + kinds[int(place.kind)]];
				}
			}
		}
	}
	std::printf("  %d looked at, %d on a way, %d in another\n", looked, on_road, in_each_other);
	for (const auto &[name, n] : pairs) {
		std::printf("    %d  %s\n", n, name.c_str());
	}
	CHECK(on_road == 0);
	CHECK(in_each_other == 0);
}

TEST_CASE("structures: levelled ground stays under the bound the land is culled by") {
	const World &w = world();
	const StructurePlan &plan = w.surface.structures();
	int looked = 0, above = 0;
	for (std::size_t i = 0; i < plan.place_count(); i += 9) {
		const StructurePlan::Place &p = plan.place(i);
		for (int k = 0; k < 1600; ++k) {
			const double x = p.x + double(p.reach) * (double(k % 40) / 19.5 - 1.0), z = p.z + double(p.reach) * (double(k / 40) / 19.5 - 1.0);
			++looked;
			above += w.surface.height(x, z) > w.surface.highest(x - 8.0, z - 8.0, 16.0);
		}
	}
	std::printf("  %d looked at, %d above\n", looked, above);
	CHECK(above == 0);
}

TEST_CASE("structures: the towns of the largest world find their ground fast enough") {
	worldgen::WorldMapSettings settings;
	settings.seed = 77;
	settings.resolution = 1024;
	settings.size_km = 40000.0f;
	const worldgen::WorldMap map = worldgen::generate_world_map(settings);
	const auto start = std::chrono::steady_clock::now();
	const worldgen::WorldSurface surface(map);
	const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
	std::printf("  %d places in %.1f s\n", int(surface.structures().place_count()), seconds);
	CHECK(seconds < 45.0);
}
