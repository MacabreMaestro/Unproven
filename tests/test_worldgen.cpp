#include <doctest/doctest.h>

#include "core/worldgen/local_terrain.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/terrain_mesh.h"
#include "core/worldgen/world_map.h"

#include <chrono>
#include <cmath>

using namespace sw::worldgen;

namespace {

WorldMap small_map(std::uint64_t seed, float size_km = 1500.0f, int resolution = 256) {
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
	const WorldMap b = small_map(42);
	REQUIRE(a.resolution() == 256);
	CHECK(a.data() == b.data());
	CHECK(small_map(43).data() != a.data());

	for (std::uint64_t seed : { 1ull, 7ull, 1234567890ull }) {
		for (float size : { 400.0f, 1500.0f, 40000.0f }) {
			const LandmassStats stats = small_map(seed, size).landmass_stats();
			CHECK(stats.land_fraction == doctest::Approx(0.3f).epsilon(0.1)); // 0.27 .. 0.33
			CHECK(stats.continents >= 1);
		}
	}
	// Elevation stays normalised.
	for (float e : a.data()) {
		CHECK(e >= -1.0f);
		CHECK(e <= 1.0f);
	}
}

TEST_CASE("world map: continent counts scale with world size") {
	for (std::uint64_t seed = 0; seed < 60; ++seed) {
		const int small = automatic_continent_count(seed, 400.0f);
		CHECK(small >= 2);
		CHECK(small <= 3);
		const int large = automatic_continent_count(seed, 40000.0f);
		CHECK(large >= 6);
		CHECK(large <= 8);
	}
	// Small worlds really end up with only a few large landmasses.
	for (std::uint64_t seed = 0; seed < 6; ++seed) {
		const LandmassStats stats = small_map(seed, 400.0f).landmass_stats();
		CHECK(stats.continents <= 4);
	}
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
