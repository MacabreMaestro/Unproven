#include <doctest/doctest.h>

#include "core/worldgen/heightmap.h"
#include "core/worldgen/terrain_mesh.h"

#include <cmath>

using namespace sw::worldgen;

TEST_CASE("noise is deterministic and bounded") {
	for (int i = 0; i < 200; ++i) {
		const float x = float(i) * 0.37f;
		const float z = float(i) * -0.61f;
		const float a = fractal_noise(42, x, z, 5, 0.5f, 2.0f);
		CHECK(a == fractal_noise(42, x, z, 5, 0.5f, 2.0f));
		CHECK(a >= -1.0f);
		CHECK(a <= 1.0f);
	}
	CHECK(value_noise(1, 3.3f, 4.4f) != value_noise(2, 3.3f, 4.4f));
}

TEST_CASE("heightmap: same seed, same world; plateau is flat; edges are high") {
	TerrainSettings settings;
	settings.seed = 7;
	settings.sample_count = 128;
	const Heightmap a = generate_heightmap(settings);
	const Heightmap b = generate_heightmap(settings);
	REQUIRE(a.heights().size() == std::size_t(128 * 128));
	CHECK(a.heights() == b.heights());

	settings.seed = 8;
	CHECK(generate_heightmap(settings).heights() != a.heights());

	// Central build plateau.
	CHECK(a.sample(0.0f, 0.0f) == doctest::Approx(settings.plateau_height).epsilon(0.001));
	CHECK(a.sample(10.0f, -12.0f) == doctest::Approx(settings.plateau_height).epsilon(0.001));
	// Mountains toward the border are well above the plateau on average.
	float edge_sum = 0.0f;
	for (int i = 0; i < 128; ++i) {
		edge_sum += a.at(i, 0) + a.at(0, i);
	}
	CHECK(edge_sum / 256.0f > settings.plateau_height + 10.0f);
}

TEST_CASE("terrain mesh matches the heightmap") {
	TerrainSettings settings;
	settings.sample_count = 32;
	const Heightmap map = generate_heightmap(settings);
	const TerrainMesh mesh = build_terrain_mesh(map, 0.0f);
	CHECK(mesh.vertex_count() == 32u * 32u);
	CHECK(mesh.normals.size() == mesh.positions.size());
	CHECK(mesh.weights.size() == mesh.vertex_count() * 4);
	CHECK(mesh.indices.size() == std::size_t(31 * 31 * 6));
	// Vertex (x=5, z=9) is at the heightmap sample.
	const std::size_t v = 9 * 32 + 5;
	CHECK(mesh.positions[v * 3 + 1] == map.at(5, 9));
	CHECK(mesh.positions[v * 3 + 0] == doctest::Approx(map.origin() + 5.0f));
	// Normals are unit length and point up-ish; weights sum to 1.
	for (std::size_t i = 0; i < mesh.vertex_count(); ++i) {
		const float nx = mesh.normals[i * 3], ny = mesh.normals[i * 3 + 1], nz = mesh.normals[i * 3 + 2];
		CHECK(std::sqrt(nx * nx + ny * ny + nz * nz) == doctest::Approx(1.0f).epsilon(0.001));
		CHECK(ny > 0.0f);
		const float sum = mesh.weights[i * 4] + mesh.weights[i * 4 + 1] + mesh.weights[i * 4 + 2];
		CHECK(sum == doctest::Approx(1.0f).epsilon(0.001));
	}
	// First triangle is clockwise seen from above (Godot's front face): (a, b, c) with
	// b = +x and c = +z gives cross((b-a), (c-a)) pointing -y... i.e. CW looking down.
	CHECK(mesh.indices[0] == 0);
	CHECK(mesh.indices[1] == 1);
	CHECK(mesh.indices[2] == 32);
}
