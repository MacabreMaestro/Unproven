#include "wild_world.h"

#include <doctest/doctest.h>

#include "core/worldgen/map_painter.h"
#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/relief.h"
#include "core/worldgen/world_map.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <cmath>

using namespace unp::worldgen;

namespace {

WorldMap small_map(std::uint64_t seed, float size_km = 400.0f, int resolution = 256) {
	WorldMapSettings settings;
	settings.seed = seed;
	settings.size_km = size_km;
	settings.resolution = resolution;
	return generate_world_map(settings);
}

} // namespace

TEST_CASE("noise is deterministic and bounded") {
	for (int i = 0; i < 200; ++i) {
		const float x = float(i) * 0.37f;
		const float z = float(i) * -0.61f;
		const float a = fractal_noise(42, x, z, 5, 0.5f, 2.0f);
		CHECK(a == fractal_noise(42, x, z, 5, 0.5f, 2.0f));
		CHECK(a >= -1.0f);
		CHECK(a <= 1.0f);
		const float g = gradient_fbm(42, x, z, 6);
		CHECK(g == gradient_fbm(42, x, z, 6));
		CHECK(g >= -1.0f);
		CHECK(g <= 1.0f);
		const float r = ridged_fbm(42, x, z, 4);
		CHECK(r >= 0.0f);
		CHECK(r <= 1.0f);
	}
	CHECK(value_noise(1, 3.3f, 4.4f) != value_noise(2, 3.3f, 4.4f));
	CHECK(gradient_noise(1, 3.3f, 4.4f) != gradient_noise(2, 3.3f, 4.4f));
}

TEST_CASE("rng: same seed, same sequence; ranges hold") {
	Rng a(123);
	Rng b(123);
	for (int i = 0; i < 100; ++i) {
		CHECK(a.next() == b.next());
	}
	Rng r(9);
	for (int i = 0; i < 1000; ++i) {
		const float u = r.uniform();
		CHECK(u >= 0.0f);
		CHECK(u < 1.0f);
		const int n = r.range_int(3, 6);
		CHECK(n >= 3);
		CHECK(n <= 6);
	}
	// Known first value: guards against accidental changes that would alter every world.
	CHECK(Rng(0).next() == 0xE220A8397B1DCDAFull);
}

TEST_CASE("world map: deterministic, seed-dependent, right amount of water") {
	const WorldMap a = small_map(42);
	REQUIRE(a.resolution() == 256);
	CHECK(a.pack() == small_map(42).pack());
	CHECK(small_map(43).elevation() != a.elevation());

	for (std::uint64_t seed : { 1ull, 7ull, 1234567890ull }) {
		for (float size : { 200.0f, 400.0f, 1000.0f, 40000.0f }) {
			const MapStats stats = small_map(seed, size).stats();
			CHECK(stats.land_fraction == doctest::Approx(0.3f).epsilon(0.03));
			CHECK(stats.continents >= 1);
			CHECK(stats.continents <= 17);
		}
	}
	for (float e : a.elevation()) {
		CHECK(e >= -1.0f);
		CHECK(e <= 1.0f);
	}
}

TEST_CASE("world map: continent counts scale with world size") {
	for (std::uint64_t seed = 0; seed < 100; ++seed) {
		const int small = automatic_continent_count(seed, WorldMap::kMinSizeKm);
		CHECK(small >= 2);
		CHECK(small <= 3);
		const int medium = automatic_continent_count(seed, 1000.0f);
		CHECK(medium >= 3);
		CHECK(medium <= 5);
		const int large = automatic_continent_count(seed, WorldMap::kMaxSizeKm);
		CHECK(large >= 13);
		CHECK(large <= 17);
	}
}

TEST_CASE("world map: one seamless sphere without small enclosed seas") {
	for (std::uint64_t seed = 0; seed < 8; ++seed) {
		WorldMap map = small_map(seed);
		const int res = map.resolution();
		CHECK(fill_enclosed_seas(map.shape(), res) == 0);
		// Walking over an edge, nothing jumps more than it does anywhere else.
		float inside = 0.0f;
		float across = 0.0f;
		for (int i = 0; i < res; ++i) {
			const auto jump = [&](const std::vector<float> &layer, int x) {
				return std::fabs(layer[wrapped_index(x, i, res)] - layer[wrapped_index(x + 1, i, res)]);
			};
			for (const std::vector<float> *layer : { &map.shape(), &map.arctic(), &map.desert(), &map.rugged() }) {
				across = std::max(across, jump(*layer, res - 1));
				for (int x = 0; x < res - 1; x += 5) {
					inside = std::max(inside, jump(*layer, x));
				}
			}
		}
		CHECK(across <= inside * 1.1f);
		// The points the map folds about are out at sea.
		for (const std::size_t i : { wrapped_index(res / 2, 0, res), wrapped_index(0, res / 2, res) }) {
			CHECK(map.shape()[i] < 0.0f);
		}
	}
}

TEST_CASE("world map: coasts are smooth and stay put when the map is committed again") {
	WorldMap map = small_map(31, 400.0f, 512);
	const int res = map.resolution();
	// Beside a smooth coast the distance field changes by one pixel per pixel everywhere.
	const float pixel = 1.0f / (WorldMap::kShapeRange * float(res));
	int coast = 0;
	int rough = 0;
	for (int y = 2; y < res - 2; ++y) {
		for (int x = 2; x < res - 2; ++x) {
			const auto s = [&](int dx, int dy) { return map.shape()[std::size_t(y + dy) * res + x + dx]; };
			if (std::fabs(s(0, 0)) > 1.5f * pixel) {
				continue;
			}
			++coast;
			const float slope = std::hypot(s(1, 0) - s(-1, 0), s(0, 1) - s(0, -1)) / (2.0f * pixel);
			rough += slope < 0.75f ? 1 : 0; // a point, notch or speck
		}
	}
	CHECK(coast > 1000);
	CHECK(float(rough) / float(coast) < 0.08f);

	const std::vector<std::uint8_t> before = map.pack();
	commit_layers(map, ReliefNoise(map.settings()));
	CHECK(map.pack() == before);
}

TEST_CASE("world map: biomes have their share of the land, ice at the poles, without hard edges") {
	for (std::uint64_t seed : { 3ull, 50ull, 777ull }) {
		const WorldMap map = small_map(seed);
		const MapStats stats = map.stats();
		CHECK(stats.arctic_fraction == doctest::Approx(0.25f).epsilon(0.15));
		CHECK(stats.desert_fraction == doctest::Approx(0.25f).epsilon(0.15));
		CHECK(stats.rainforest_fraction == doctest::Approx(0.1f).epsilon(0.3));
		const int res = map.resolution();
		double arctic_y = 0.0, arctic = 0.0, desert_y = 0.0, desert_s = 0.0, desert = 0.0, rainforest_y = 0.0, rainforest = 0.0;
		float steepest = 0.0f;
		for (int y = 0; y < res; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				const double north = net_direction((x + 0.5) / res - 0.5, (y + 0.5) / res - 0.5).y;
				const double land = map.shape()[i] > 0.0f ? 1.0 : 0.0;
				arctic += land * map.arctic()[i];
				arctic_y += land * double(map.arctic()[i]) * std::fabs(north);
				desert += land * map.desert()[i];
				desert_y += land * double(map.desert()[i]) * std::fabs(north);
				desert_s += land * double(map.desert()[i]) * north;
				rainforest += land * map.rainforest()[i];
				rainforest_y += land * double(map.rainforest()[i]) * std::fabs(north);
				CHECK(map.arctic()[i] + map.desert()[i] + map.rainforest()[i] <= 1.0001f);
				if (map.rainforest()[i] > 0.05f) {
					CHECK(map.arctic()[i] < 0.01f); // never beside the ice
					CHECK(map.desert()[i] < 0.01f); // nor a desert
				}
				if (y > 0) {
					steepest = std::max(steepest, std::fabs(map.arctic()[i] - map.arctic()[i - res]));
				}
				if (map.desert()[i] > 0.9f) {
					CHECK(map.elevation()[i] < 0.4f); // no tall or snowcapped desert mountains
				}
			}
		}
		CHECK(arctic_y / arctic > desert_y / desert + 0.25);
		CHECK(desert_s / desert < 0.05); // mostly in the south
		CHECK(rainforest_y / rainforest < 0.3);  // in the tropics
		CHECK(steepest < 0.6f);
	}
	WorldMapSettings all;
	all.seed = 5;
	all.resolution = 128;
	all.arctic_fraction = 0.0f;
	all.desert_fraction = 1.0f;
	CHECK(generate_world_map(all).stats().desert_fraction == doctest::Approx(1.0f));
}

TEST_CASE("world map: pack and unpack restore it exactly") {
	const WorldMap map = small_map(8);
	const std::vector<std::uint8_t> bytes = map.pack();
	WorldMap copy(map.settings());
	REQUIRE(copy.unpack(bytes.data(), bytes.size()));
	CHECK(copy.shape() == map.shape());
	CHECK(copy.arctic() == map.arctic());
	CHECK(copy.desert() == map.desert());
	CHECK(copy.rugged() == map.rugged());
	CHECK(copy.rainforest() == map.rainforest());
	CHECK(copy.elevation() == map.elevation());
	CHECK(copy.nation() == map.nation());
	CHECK(copy.politics().nations.size() == map.politics().nations.size());
	CHECK(copy.politics().settlements.size() == map.politics().settlements.size());
	CHECK(copy.politics().routes.size() == map.politics().routes.size());
	CHECK(copy.pack() == bytes);
	CHECK_FALSE(copy.unpack(bytes.data(), bytes.size() - 1));
	// Maps saved before there was rainforest load with none, and before nations with none.
	const std::vector<std::uint8_t> old(bytes.begin(), bytes.begin() + std::ptrdiff_t(map.pixel_count() * WorldMap::kBytesBeforeRainforest));
	REQUIRE(copy.unpack(old.data(), old.size()));
	CHECK(copy.desert() == map.desert());
	CHECK(std::all_of(copy.rainforest().begin(), copy.rainforest().end(), [](float j) { return j == 0.0f; }));
	const std::vector<std::uint8_t> older(bytes.begin(), bytes.begin() + std::ptrdiff_t(map.pixel_count() * WorldMap::kBytesBeforeNations));
	REQUIRE(copy.unpack(older.data(), older.size()));
	CHECK(copy.rainforest() == map.rainforest());
	CHECK(copy.politics().nations.size() == 1);
	CHECK(std::all_of(copy.nation().begin(), copy.nation().end(), [](std::uint8_t n) { return n == 0; }));
	CHECK(copy.politics().settlements.empty());
}

TEST_CASE("map painter: brushes, undo, redo, ocean rules") {
	WorldMapSettings settings;
	settings.seed = 12;
	settings.resolution = 256;
	settings.blank = true;
	WorldMap map = generate_world_map(settings);
	CHECK(map.stats().land_fraction == 0.0f);
	const std::vector<std::uint8_t> blank = map.pack();
	MapPainter painter;
	const auto stroke = [&](Brush brush, float x0, float y0, float x1, float y1, float radius) {
		painter.begin_stroke(map, brush);
		for (int i = 0; i <= 40; ++i) {
			const float t = float(i) / 40.0f;
			painter.dab(map, net_direction((x0 + (x1 - x0) * t) / 256.0 - 0.5, (y0 + (y1 - y0) * t) / 256.0 - 0.5), radius / 256.0f * 3.54f, 1.0f);
		}
		return painter.end_stroke(map);
	};
	REQUIRE(stroke(Brush::Land, 100, 128, 160, 128, 30));
	CHECK(map.painted());
	CHECK(map.at(128, 128) > 0.0f);
	const float flat = map.at(128, 128);
	REQUIRE(stroke(Brush::Mountains, 110, 128, 150, 128, 20));
	float highest = 0.0f;
	for (int x = 110; x < 150; ++x) {
		highest = std::max(highest, map.at(x, 128));
	}
	CHECK(highest > flat + 0.2f);
	REQUIRE(stroke(Brush::Desert, 120, 128, 140, 128, 20));
	CHECK(map.desert()[128 * 256 + 130] > 0.95f);
	REQUIRE(stroke(Brush::Rainforest, 145, 128, 155, 128, 8));
	CHECK(map.rainforest()[128 * 256 + 150] > 0.95f);
	CHECK(map.desert()[128 * 256 + 150] < 0.05f);
	CHECK(map.desert()[128 * 256 + 130] > 0.95f); // left as it was
	const std::vector<std::uint8_t> painted = map.pack();

	// Loading what was saved gives the same heights as deriving them again.
	WorldMap reloaded(map.settings());
	REQUIRE(reloaded.unpack(painted.data(), painted.size()));
	commit_layers(reloaded, ReliefNoise(reloaded.settings()));
	CHECK(reloaded.pack() == painted);

	int undone = 0;
	while (painter.undo(map)) {
		++undone;
	}
	CHECK(undone == 4);
	CHECK(map.pack() == blank);
	CHECK_FALSE(map.painted());
	while (painter.redo(map)) {
	}
	CHECK(map.pack() == painted);

	// Painting over an edge goes on where the map does.
	stroke(Brush::Land, 250, 60, 262, 60, 16);
	CHECK(map.at(252, 60) > 0.0f);
	CHECK(map.at(252, 195) > 0.0f);
	// A ring of land leaves no small sea inside it.
	for (int k = 0; k < 4; ++k) {
		const float x[5] = { 100, 130, 130, 100, 100 };
		const float y[5] = { 190, 190, 215, 215, 190 };
		stroke(Brush::Land, x[k], y[k], x[k + 1], y[k + 1], 8);
	}
	CHECK(map.at(115, 202) > 0.0f);
	// Ocean cuts through to the open sea.
	stroke(Brush::Ocean, 115, 235, 115, 202, 8);
	CHECK(map.at(115, 202) < 0.0f);
	// A stroke that changes nothing leaves no undo step.
	CHECK_FALSE(stroke(Brush::Ocean, 25, 225, 26, 226, 3));
}

TEST_CASE("world map: spawn points are on land") {
	for (std::uint64_t seed : { 3ull, 99ull, 2024ull }) {
		const WorldMap map = small_map(seed);
		double x = 0.0;
		double y = 0.0;
		REQUIRE(map.find_spawn(0.0f, 0.0f, x, y));
		CHECK(map.elevation_m(x, y) > 0.0f);
		CHECK(std::fabs(x) <= map.side() / 2000.0);
	}
	const std::vector<std::uint8_t> picture = small_map(5).to_rgba();
	CHECK(picture.size() == std::size_t(256 * 256 * 4));
	CHECK(WorldMap::unrolled(picture, 256, 512).size() == std::size_t(512 * 256 * 4));
}

TEST_CASE("world map: full-size generation is fast enough for the menu") {
	WorldMapSettings settings;
	settings.seed = 77;
	settings.resolution = 1024;
	const auto start = std::chrono::steady_clock::now();
	const WorldMap map = generate_world_map(settings);
	const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
	MESSAGE("1024x1024 world map: " << seconds << " s");
	CHECK(map.resolution() == 1024);
	// The build server (it sets CI) is slow and shared.
	CHECK(seconds < (std::getenv("CI") ? 30.0 : 5.0));
	settings.size_km = WorldMap::kMaxSizeKm;
	settings.resolution = 2048;
	const auto large_start = std::chrono::steady_clock::now();
	generate_world_map(settings);
	MESSAGE("2048x2048, 40,000 km: " << std::chrono::duration<double>(std::chrono::steady_clock::now() - large_start).count() << " s");
	WorldMap painted = map;
	MapPainter painter;
	painter.begin_stroke(painted, Brush::Land);
	painter.refresh(painted); // the first call prepares the noise
	const auto paint_start = std::chrono::steady_clock::now();
	for (int i = 0; i < 10; ++i) {
		painter.dab(painted, direction_of(40.0, i * 2.0), 0.2f, 1.0f);
		painter.refresh(painted);
		CHECK(WorldMap::unrolled(painted.to_rgba(), 1024, 2048).size() == 2048u * 1024u * 4u);
	}
	const double frame = std::chrono::duration<double>(std::chrono::steady_clock::now() - paint_start).count() / 10.0;
	MESSAGE("painting, per update: " << frame * 1000.0 << " ms");
}

TEST_CASE("islands: plenty on large worlds, chains and archipelagos") {
	for (std::uint64_t seed : { 3ull, 11ull }) {
		for (float size : { 1000.0f, 40000.0f }) {
			WorldMapSettings s;
			s.seed = seed;
			s.size_km = size;
			s.resolution = size > 2000.0f ? 2048 : 1024;
			const MapStats stats = generate_world_map(s).stats();
			// On the map alone; islets too small for its pixels come on top (WorldSurface).
			CHECK(stats.islands >= (size > 2000.0f ? 50 : 15));
		}
	}
}

TEST_CASE("islets: small islands off the coasts, under the map's bound") {
	WorldMapSettings s;
	s.seed = 5;
	s.size_km = 4000.0f;
	s.resolution = 1024;
	const WorldMap map = generate_wild_map(s);
	const WorldSurface surface(map);
	int sea_on_map = 0;
	int islet_land = 0;
	const double half = surface.size() * 0.5;
	for (double z = -half; z < half; z += 2000.0) {
		for (double x = -half; x < half; x += 2000.0) {
			double xk = x / 1000.0;
			double zk = z / 1000.0;
			if (map.elevation_m(xk, zk) >= -5.0f) {
				continue;
			}
			++sea_on_map;
			const float h = surface.sample(x, z).height;
			CHECK(h <= surface.highest(x - 1000.0, z - 1000.0, 2000.0));
			islet_land += h > 0.0f ? 1 : 0;
		}
	}
	MESSAGE("islet land at ", islet_land, " of ", sea_on_map, " points where the map shows sea");
	CHECK(islet_land > 0);
	CHECK(islet_land < sea_on_map / 20);
}

// Players on different systems share a world, and saves move between them. These numbers come from
// the Windows build; they change if a compiler draws random numbers in another order. (Not compared
// to the last bit: the systems' sines and powers differ there.)
TEST_CASE("world map: the same world whichever compiler built the game") {
	const WorldMap map = small_map(3);
	const std::size_t res = std::size_t(map.resolution());
	float steepest = 0.0f;
	for (std::size_t i = res; i < map.arctic().size(); ++i) {
		steepest = std::max(steepest, std::fabs(map.arctic()[i] - map.arctic()[i - res]));
	}
	CHECK(steepest == doctest::Approx(0.5632f).epsilon(0.01));
}

TEST_CASE("mountains: a lone patch stays low, a great range stands high, and painting one lifts its surroundings") {
	WorldMapSettings settings;
	settings.seed = 7;
	settings.resolution = 512;
	settings.size_km = 800.0f;
	const auto highest = [&](int half) {
		WorldMap map(settings);
		const int res = map.resolution();
		for (std::size_t i = 0; i < map.pixel_count(); ++i) {
			map.shape()[i] = 1.0f;
			map.rugged()[i] = 0.03f;
		}
		for (int y = 200 - half; y <= 200 + half; ++y) {
			for (int x = 200 - half; x <= 200 + half; ++x) {
				map.rugged()[std::size_t(y) * res + x] = 1.0f;
			}
		}
		derive_elevation(map, ReliefNoise(map.settings()));
		const std::vector<float> all = mountain_ranges(map, 0, 0, res, res);
		const std::vector<float> part = mountain_ranges(map, 190, 180, 215, 220);
		for (int y = 180; y < 220; ++y) {
			for (int x = 190; x < 215; ++x) {
				REQUIRE(part[std::size_t(y - 180) * 25 + (x - 190)] == all[std::size_t(y) * res + x]);
			}
		}
		return *std::max_element(map.elevation().begin(), map.elevation().end()) * WorldMap::kMaxLandMeters;
	};
	const float lone = highest(2), some = highest(8), great = highest(40);
	MESSAGE("highest: patch " << lone << " m, range " << some << " m, great range " << great << " m");
	CHECK(lone < 1100.0f);
	CHECK(some > lone * 1.3f);
	CHECK(great > some * 1.2f);

	// Generated worlds: how much of their mountains belong to large ranges.
	for (std::uint64_t seed : { 1ull, 4ull, 9ull }) {
		settings.seed = seed;
		const WorldMap map = generate_world_map(settings);
		const std::vector<float> all = mountain_ranges(map, 0, 0, map.resolution(), map.resolution());
		std::vector<float> on;
		for (std::size_t i = 0; i < all.size(); ++i) {
			if (map.shape()[i] > 0.0f && map.rugged()[i] > 0.6f) {
				on.push_back(all[i]);
			}
		}
		std::sort(on.begin(), on.end());
		MESSAGE("share around mountains: " << on[on.size() / 10] << " " << on[on.size() / 2] << " " << on[on.size() * 9 / 10] << ", highest "
				<< *std::max_element(map.elevation().begin(), map.elevation().end()) * WorldMap::kMaxLandMeters << " m, pixel " << map.km_per_pixel() << " km");
	}
}
