#include <doctest/doctest.h>

#include "core/worldgen/local_terrain.h"
#include "core/worldgen/map_painter.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/relief.h"
#include "core/worldgen/terrain_mesh.h"
#include "core/worldgen/world_map.h"

#include <algorithm>
#include <chrono>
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
		for (float size : { 200.0f, 400.0f, 1000.0f }) {
			const MapStats stats = small_map(seed, size).stats();
			CHECK(stats.land_fraction == doctest::Approx(0.3f).epsilon(0.03));
			CHECK(stats.continents >= 1);
			CHECK(stats.continents <= 6);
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
		const int large = automatic_continent_count(seed, WorldMap::kMaxSizeKm);
		CHECK(large >= 3);
		CHECK(large <= 5);
	}
}

TEST_CASE("world map: ocean surrounds the land and has no enclosed seas") {
	for (std::uint64_t seed = 0; seed < 8; ++seed) {
		WorldMap map = small_map(seed);
		const int res = map.resolution();
		const int margin = int(WorldMap::kOceanMargin * float(res));
		for (int i = 0; i < res; ++i) {
			for (int k = 0; k < margin; ++k) {
				CHECK(map.at(i, k) < 0.0f);
				CHECK(map.at(i, res - 1 - k) < 0.0f);
				CHECK(map.at(k, i) < 0.0f);
				CHECK(map.at(res - 1 - k, i) < 0.0f);
			}
		}
		CHECK(fill_enclosed_seas(map.shape(), res) == 0);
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
	CHECK(float(rough) / float(coast) < 0.06f);

	const std::vector<std::uint8_t> before = map.pack();
	commit_layers(map, ReliefNoise(map.settings()));
	CHECK(map.pack() == before);
}

TEST_CASE("world map: biomes have their share of the land, north to south, without hard edges") {
	for (std::uint64_t seed : { 3ull, 50ull, 777ull }) {
		const WorldMap map = small_map(seed);
		const MapStats stats = map.stats();
		CHECK(stats.arctic_fraction == doctest::Approx(0.25f).epsilon(0.15));
		CHECK(stats.desert_fraction == doctest::Approx(0.25f).epsilon(0.15));
		const int res = map.resolution();
		double arctic_y = 0.0, arctic = 0.0, desert_y = 0.0, desert = 0.0;
		float steepest = 0.0f;
		for (int y = 0; y < res; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				arctic += map.arctic()[i];
				arctic_y += double(map.arctic()[i]) * y;
				desert += map.desert()[i];
				desert_y += double(map.desert()[i]) * y;
				CHECK(map.arctic()[i] + map.desert()[i] <= 1.0001f);
				if (y > 0) {
					steepest = std::max(steepest, std::fabs(map.arctic()[i] - map.arctic()[i - res]));
				}
				if (map.desert()[i] > 0.9f) {
					CHECK(map.elevation()[i] < 0.4f); // no tall or snowcapped desert mountains
				}
			}
		}
		CHECK(arctic_y / arctic < desert_y / desert);
		CHECK(steepest < 0.35f);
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
	CHECK(copy.elevation() == map.elevation());
	CHECK_FALSE(copy.unpack(bytes.data(), bytes.size() - 1));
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
			painter.dab(map, x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, radius, 1.0f);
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
	CHECK(undone == 3);
	CHECK(map.pack() == blank);
	CHECK_FALSE(map.painted());
	while (painter.redo(map)) {
	}
	CHECK(map.pack() == painted);

	// Land can't reach the map edge, and a ring of land leaves no sea inside it.
	stroke(Brush::Land, 0, 60, 255, 60, 20);
	CHECK(map.at(0, 60) < 0.0f);
	CHECK(map.at(255, 60) < 0.0f);
	stroke(Brush::Land, 60, 170, 200, 170, 12);
	stroke(Brush::Land, 200, 170, 200, 230, 12);
	stroke(Brush::Land, 200, 230, 60, 230, 12);
	stroke(Brush::Land, 60, 230, 60, 170, 12);
	CHECK(map.at(130, 200) > 0.0f);
	// Ocean cuts through to the open sea.
	stroke(Brush::Ocean, 130, 255, 130, 200, 14);
	CHECK(map.at(130, 200) < 0.0f);
	// A stroke that changes nothing leaves no undo step.
	CHECK_FALSE(stroke(Brush::Ocean, 5, 5, 6, 6, 3));
}

TEST_CASE("world map: spawn points are on land") {
	for (std::uint64_t seed : { 3ull, 99ull, 2024ull }) {
		const WorldMap map = small_map(seed);
		float x = 0.0f;
		float y = 0.0f;
		REQUIRE(map.find_spawn(0.0f, 0.0f, x, y));
		CHECK(map.elevation_m(x, y) > 0.0f);
		CHECK(std::fabs(x) <= map.size_km() * 0.5f);
		REQUIRE(map.random_spawn(seed, x, y));
		CHECK(map.elevation_m(x, y) > 0.0f);
		float x2 = 0.0f;
		float y2 = 0.0f;
		map.random_spawn(seed, x2, y2);
		CHECK(x == x2); // deterministic for a given seed
	}
	CHECK(small_map(5).to_rgba().size() == std::size_t(256 * 256 * 4));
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
	CHECK(seconds < 5.0);
	WorldMap painted = map;
	MapPainter painter;
	painter.begin_stroke(painted, Brush::Land);
	painter.refresh(painted); // the first call prepares the noise
	const auto paint_start = std::chrono::steady_clock::now();
	for (int i = 0; i < 10; ++i) {
		painter.dab(painted, 500.0f + float(i) * 8.0f, 500.0f, 60.0f, 1.0f);
		painter.refresh(painted);
		CHECK(painted.to_rgba().size() == painted.pixel_count() * 4);
	}
	const double frame = std::chrono::duration<double>(std::chrono::steady_clock::now() - paint_start).count() / 10.0;
	MESSAGE("painting, per update: " << frame * 1000.0 << " ms");
}

TEST_CASE("local terrain follows the map and meets its surroundings without a seam") {
	const WorldMap map = small_map(11);
	LocalTerrainSettings s;
	s.seed = 11;
	REQUIRE(map.find_spawn(0.0f, 0.0f, s.center_x_km, s.center_y_km));
	s.sample_count = 64;
	const Heightmap near = generate_local_terrain(map, s);
	CHECK(near.heights() == generate_local_terrain(map, s).heights());
	// Centre ~ map elevation (plus a little relief); spawn is on land.
	CHECK(near.sample(0.0f, 0.0f) == doctest::Approx(map.elevation_m(s.center_x_km, s.center_y_km)).epsilon(0.02));
	CHECK(near.sample(0.0f, 0.0f) > 0.0f);
	// The edge is exactly the map height (no relief).
	const float edge = near.origin();
	CHECK(near.at(0, 10) == doctest::Approx(map.elevation_m(s.center_x_km + edge * 0.001f,
										 s.center_y_km + (near.origin() + 10.0f) * 0.001f)));
	// Surroundings: cells of 31.5 m put a vertex exactly on the playable edge (63 * 0.5 m).
	const Heightmap far = generate_surroundings(map, s, 33, 31.5f);
	CHECK(far.at(16, 16) < local_height(map, s, 0.0f, 0.0f) - 3.0f);              // centre: hidden below
	CHECK(far.at(15, 16) == doctest::Approx(near.sample(-31.5f, 0.0f)).epsilon(0.001)); // edge: identical
	CHECK(far.at(14, 16) == doctest::Approx(local_height(map, s, -63.0f, 0.0f)));    // outside: true height
}

TEST_CASE("terrain mesh matches the heightmap") {
	const WorldMap map = small_map(21);
	LocalTerrainSettings s;
	REQUIRE(map.find_spawn(0.0f, 0.0f, s.center_x_km, s.center_y_km));
	s.sample_count = 32;
	const Heightmap terrain = generate_local_terrain(map, s);
	const TerrainMesh mesh = build_terrain_mesh(terrain, 0.0f);
	CHECK(mesh.vertex_count() == 32u * 32u);
	CHECK(mesh.normals.size() == mesh.positions.size());
	CHECK(mesh.weights.size() == mesh.vertex_count() * 4);
	CHECK(mesh.indices.size() == std::size_t(31 * 31 * 6));
	// Vertex (x=5, z=9) is at the heightmap sample.
	const std::size_t v = 9 * 32 + 5;
	CHECK(mesh.positions[v * 3 + 1] == terrain.at(5, 9));
	CHECK(mesh.positions[v * 3 + 0] == doctest::Approx(terrain.origin() + 5.0f));
	// Normals are unit length and point up-ish; weights sum to 1.
	for (std::size_t i = 0; i < mesh.vertex_count(); ++i) {
		const float nx = mesh.normals[i * 3], ny = mesh.normals[i * 3 + 1], nz = mesh.normals[i * 3 + 2];
		CHECK(std::sqrt(nx * nx + ny * ny + nz * nz) == doctest::Approx(1.0f).epsilon(0.001));
		CHECK(ny > 0.0f);
		const float sum = mesh.weights[i * 4] + mesh.weights[i * 4 + 1] + mesh.weights[i * 4 + 2];
		CHECK(sum == doctest::Approx(1.0f).epsilon(0.001));
	}
	// First triangle is clockwise seen from above (Godot's front face).
	CHECK(mesh.indices[0] == 0);
	CHECK(mesh.indices[1] == 1);
	CHECK(mesh.indices[2] == 32);
}
