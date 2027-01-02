// Nations, towns, routes and fronts made with the map (core/worldgen/politics.h).

#include "core/worldgen/map_painter.h"
#include "core/worldgen/politics.h"
#include "core/worldgen/world_map.h"

#include <doctest/doctest.h>

#include <algorithm>
#include <chrono>
#include <cstdio>

using namespace unp::worldgen;

namespace {

WorldMap made(std::uint64_t seed, WorldKind kind, float size_km = 800.0f, int resolution = 512, Difficulty difficulty = Difficulty::Normal) {
	WorldMapSettings s;
	s.seed = seed;
	s.resolution = resolution;
	s.size_km = size_km;
	s.kind = int(kind);
	s.difficulty = int(difficulty);
	return generate_world_map(s);
}

std::string problems_of(const WorldMap &map) {
	std::string out;
	for (const std::string &p : map.politics().problems) {
		out += p + " ";
	}
	return out;
}

} // namespace

TEST_CASE("politics: timing of one map") {
	WorldMapSettings s;
	s.seed = 77;
	s.resolution = 1024;
	s.kind = int(WorldKind::War);
	const auto t0 = std::chrono::steady_clock::now();
	WorldMap map = generate_world_map(s);
	const auto t1 = std::chrono::steady_clock::now();
	generate_politics(map, WorldKind::War, Difficulty::Normal, 77);
	const auto t2 = std::chrono::steady_clock::now();
	derive_politics(map);
	const auto t3 = std::chrono::steady_clock::now();
	MESSAGE("map ", std::chrono::duration<double>(t1 - t0).count(), " s, politics ", std::chrono::duration<double>(t2 - t1).count(),
			" s, derive ", std::chrono::duration<double>(t3 - t2).count(), " s; problems: ", problems_of(map));
	int kinds[4] = {};
	for (const Settlement &one : map.politics().settlements) {
		++kinds[one.kind];
	}
	MESSAGE("villages ", kinds[0], " towns ", kinds[1], " cities ", kinds[2], " capitals ", kinds[3], " side km ", map.side() / 1000.0);
	MESSAGE("settlements ", map.politics().settlements.size(), " sites ", map.politics().sites.size(), " routes ", map.politics().routes.size(),
			" fronts ", map.politics().fronts.size(), " nations ", map.politics().nations.size());
}

TEST_CASE("politics: every kind of world, on many seeds, comes out right") {
	int failed = 0;
	for (int kind = 0; kind < int(WorldKind::Count); ++kind) {
		for (std::uint64_t seed = 1; seed <= 12; ++seed) {
			const float size = kind == int(WorldKind::WorldWar) ? 800.0f : 400.0f + 400.0f * float(seed % 3);
			const WorldMap map = made(seed * 7919u + std::uint64_t(kind), WorldKind(kind), size, 256);
			const Politics &p = map.politics();
			if (!p.problems.empty()) {
				++failed;
				MESSAGE("kind ", kind, " seed ", seed, " size ", size, ": ", problems_of(map));
			}
			CHECK(p.nations.size() >= 5);
			CHECK(p.player > 0);
			CHECK(p.nations[std::size_t(p.player)].great >= 0);
			if (has_war(WorldKind(kind))) {
				CHECK(p.nations[std::size_t(p.player)].side != 0);
			}
		}
	}
	CHECK(failed == 0);
}
TEST_CASE("politics: balanced great powers, the war on land, peace without fronts") {
	const WorldMap war = made(31, WorldKind::War);
	const Politics &p = war.politics();
	CHECK(p.problems.empty());
	float most = 0.0f, least = 1e30f;
	int at_war = 0;
	for (const Nation &n : p.nations) {
		if (n.great >= 0) {
			most = std::max(most, n.area_km2);
			least = std::min(least, n.area_km2);
			at_war += n.side != 0 ? 1 : 0;
		}
	}
	CHECK(least > 0.0f);
	CHECK(most / least <= 1.25f);
	CHECK(at_war == 2);
	REQUIRE_FALSE(p.fronts.empty());
	CHECK(std::any_of(p.areas.begin(), p.areas.end(), [](const Area &a) { return a.kind == std::uint8_t(AreaKind::Front); }));

	const WorldMap world_war = made(31, WorldKind::WorldWar);
	int sides[3] = { 0, 0, 0 };
	for (const Nation &n : world_war.politics().nations) {
		if (n.great >= 0) {
			++sides[n.side];
		}
	}
	CHECK(sides[0] == 0);
	CHECK(sides[1] == 2);
	CHECK(sides[2] == 2);

	const WorldMap peace = made(31, WorldKind::Peace);
	CHECK(peace.politics().problems.empty());
	CHECK(peace.politics().fronts.empty());
	for (const Nation &n : peace.politics().nations) {
		CHECK(n.side == 0);
	}
}

TEST_CASE("politics: towns, sites and routes where they belong") {
	const WorldMap map = made(58, WorldKind::War, 800.0f, 512);
	const Politics &p = map.politics();
	REQUIRE(p.problems.empty());
	int capitals = 0, cities = 0, docks = 0, rails = 0, roads = 0, dirt = 0;
	for (const Settlement &s : p.settlements) {
		CHECK(map.is_land(s.x_km, s.y_km));
		CHECK(s.nation > 0);
		CHECK(s.radius_km >= 0.07f);
		capitals += s.kind == std::uint8_t(SettlementKind::Capital) ? 1 : 0;
		cities += s.kind == std::uint8_t(SettlementKind::City) ? 1 : 0;
		if (s.kind == std::uint8_t(SettlementKind::Capital)) {
			CHECK(s.population >= 18000.0f);
		}
	}
	for (const Site &site : p.sites) {
		CHECK((site.settlement >= 0) != (site.kind == std::uint8_t(SiteKind::Mine) || site.kind == std::uint8_t(SiteKind::OilField)));
		CHECK(site.settlement < int(p.settlements.size()));
		docks += site.kind == std::uint8_t(SiteKind::Dock) ? 1 : 0;
	}
	for (const Route &r : p.routes) {
		CHECK(r.points.size() >= 4);
		CHECK(r.points.size() % 2 == 0);
		rails += r.kind == std::uint8_t(RouteKind::Rail) ? 1 : 0;
		roads += r.kind == std::uint8_t(RouteKind::Road) ? 1 : 0;
		dirt += r.kind == std::uint8_t(RouteKind::DirtRoad) ? 1 : 0;
		if (r.kind != std::uint8_t(RouteKind::Rail)) { // joins two crossings, and begins and ends right at them
			REQUIRE(r.from >= 0);
			REQUIRE(r.to < int(p.crossings.size()));
			const Crossing &a = p.crossings[std::size_t(r.from)], &b = p.crossings[std::size_t(r.to)];
			CHECK(std::fabs(a.x_km - r.points[0]) + std::fabs(a.y_km - r.points[1]) < 1e-3f);
			CHECK(std::fabs(b.x_km - r.points[r.points.size() - 2]) + std::fabs(b.y_km - r.points[r.points.size() - 1]) < 1e-3f);
		}
	}
	// No town or city is right beside another.
	for (const Settlement &a : p.settlements) {
		for (const Settlement &b : p.settlements) {
			if (&a != &b && a.kind >= std::uint8_t(SettlementKind::City) && b.kind >= std::uint8_t(SettlementKind::City)) {
				CHECK(std::hypot(a.x_km - b.x_km, a.y_km - b.y_km) > 6.0f);
			}
		}
	}
	for (const Front &f : p.fronts) {
		CHECK(f.lines.size() >= 4);
	}
	CHECK(capitals == int(p.nations.size()) - 1 - int(std::count_if(p.nations.begin() + 1, p.nations.end(), [](const Nation &n) { return n.area_km2 < 200.0f; })));
	CHECK(cities >= 8); // each great power has at least two
	CHECK(docks > 0);
	CHECK(rails > 0);
	CHECK(roads > 0);
	CHECK(dirt > 0);
}

TEST_CASE("politics: the same from the same seed, and after saving") {
	const WorldMap a = made(91, WorldKind::War, 800.0f, 256, Difficulty::Hard);
	const WorldMap b = made(91, WorldKind::War, 800.0f, 256, Difficulty::Hard);
	CHECK(a.nation() == b.nation());
	CHECK(a.politics().player == b.politics().player);
	CHECK(a.politics().settlements.size() == b.politics().settlements.size());
	const std::vector<std::uint8_t> bytes = a.pack();
	WorldMap c(a.settings());
	REQUIRE(c.unpack(bytes.data(), bytes.size()));
	CHECK(c.nation() == a.nation());
	CHECK(c.politics().player == a.politics().player);
	REQUIRE(c.politics().settlements.size() == a.politics().settlements.size());
	for (std::size_t k = 0; k < a.politics().settlements.size(); ++k) {
		CHECK(c.politics().settlements[k].x_km == a.politics().settlements[k].x_km);
		CHECK(c.politics().settlements[k].name == a.politics().settlements[k].name);
	}
	CHECK(c.politics().routes.size() == a.politics().routes.size());
	// Easy and hard give the player different nations here (the best placed and the worst).
	const WorldMap easy = made(91, WorldKind::War, 800.0f, 256, Difficulty::Easy);
	CHECK(easy.politics().nations[std::size_t(easy.politics().player)].side != 0);
	// A broken nations block is refused.
	std::vector<std::uint8_t> broken = bytes;
	broken.back() ^= 0xFFu;
	broken.push_back(7);
	WorldMap d(a.settings());
	CHECK_FALSE(d.unpack(broken.data(), broken.size()));
}

TEST_CASE("politics: painting nations, with undo") {
	WorldMap map = made(44, WorldKind::Peace, 800.0f, 256);
	const std::vector<std::uint8_t> before = map.nation();
	MapPainter painter;
	painter.set_nation(1);
	painter.begin_stroke(map, Brush::Nation);
	for (int i = 0; i <= 20; ++i) {
		painter.dab(map, net_direction(-0.3 + 0.6 * i / 20.0, 0.05), 0.4f, 1.0f);
	}
	REQUIRE(painter.end_stroke(map));
	CHECK(map.nation() != before);
	for (std::size_t i = 0; i < map.pixel_count(); ++i) {
		if (map.shape()[i] <= 0.0f) {
			CHECK(map.nation()[i] == 0); // never the sea
		}
	}
	derive_politics(map);
	CHECK_FALSE(map.politics().settlements.empty());
	REQUIRE(painter.undo(map));
	CHECK(map.nation() == before);
}

TEST_CASE("politics: a blank map has no nations, and says so") {
	WorldMapSettings s;
	s.seed = 3;
	s.resolution = 128;
	s.blank = true;
	const WorldMap map = generate_world_map(s);
	CHECK(map.politics().nations.size() <= 1);
	CHECK(std::all_of(map.nation().begin(), map.nation().end(), [](std::uint8_t n) { return n == 0; }));
}

TEST_CASE("politics: as many nations as asked for") {
	// The sea of the war presets, at their smallest sizes.
	int failed = 0;
	for (std::uint64_t seed = 1; seed <= 12; ++seed) {
		for (const WorldKind kind : { WorldKind::War, WorldKind::WorldWar, WorldKind::Peace }) {
			WorldMapSettings s;
			s.seed = seed * 104729u;
			s.resolution = 256;
			s.kind = int(kind);
			s.size_km = kind == WorldKind::War ? 400.0f : 800.0f;
			s.water_fraction = kind == WorldKind::Peace ? 0.7f : 0.55f;
			const WorldMap map = generate_world_map(s);
			if (!map.politics().problems.empty()) {
				++failed;
				MESSAGE("seed ", s.seed, " kind ", s.kind, ": ", problems_of(map));
			}
		}
	}
	CHECK(failed == 0);

	for (const int powers : { 2, 3, 4 }) {
		for (const int minor : { 0, 1, 6, 30 }) {
			WorldMapSettings s;
			s.seed = 4242;
			s.resolution = 512;
			s.size_km = 800.0f;
			s.kind = int(WorldKind::War);
			s.great_powers = powers;
			s.minor_nations = minor;
			WorldMap map = generate_world_map(s);
			const Politics &p = map.politics();
			INFO("powers ", powers, " minor ", minor, " ", problems_of(map));
			CHECK(p.problems.empty());
			const int great = int(std::count_if(p.nations.begin(), p.nations.end(), [](const Nation &n) { return n.great >= 0; }));
			CHECK(great == powers);
			CHECK(int(p.nations.size()) - 1 - great <= minor);
			if (minor <= 6) {
				CHECK(int(p.nations.size()) - 1 - great == minor);
			}
			for (std::size_t i = 1; i < p.nations.size(); ++i) {
				CHECK(p.nations[i].area_km2 > 0.0f);
			}
			// Borders are mutual, and the two at war have one.
			const std::vector<std::vector<int>> borders = nation_borders(map);
			REQUIRE(borders.size() == p.nations.size());
			for (std::size_t i = 1; i < borders.size(); ++i) {
				for (const int j : borders[i]) {
					CHECK(std::count(borders[std::size_t(j)].begin(), borders[std::size_t(j)].end(), int(i)) == 1);
				}
			}
			CHECK(std::count(borders[1].begin(), borders[1].end(), 2) == 1);
			// Few nations leave land to nobody.
			long unclaimed = 0;
			for (std::size_t i = 0; i < map.nation().size(); ++i) {
				unclaimed += map.shape()[i] > 0.0f && map.nation()[i] == 0 ? 1 : 0;
			}
			if (minor == 0) {
				CHECK(unclaimed > 0);
			}
		}
	}
	WorldMapSettings s;
	s.kind = int(WorldKind::WorldWar);
	s.great_powers = 2;
	CHECK(s.sanitized().great_powers == 4);
}
