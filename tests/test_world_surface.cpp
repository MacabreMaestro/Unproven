#include "wild_world.h"

#include <doctest/doctest.h>

#include "core/common/planet.h"
#include "core/common/waves.h"
#include "core/worldgen/clouds.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/scatter.h"
#include "core/worldgen/terrain_chunk.h"
#include "core/worldgen/terrain_streamer.h"
#include "core/worldgen/weather.h"
#include "core/worldgen/world_surface.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <memory>

using namespace unp;
using namespace unp::worldgen;

namespace {

const WorldMap &test_map() {
	static const WorldMap map = [] {
		WorldMapSettings settings;
		settings.seed = 4242;
		settings.resolution = 512;
		return generate_wild_map(settings);
	}();
	return map;
}

std::shared_ptr<const WorldSurface> test_surface() {
	static const auto surface = std::make_shared<const WorldSurface>(test_map());
	return surface;
}

struct Spot {
	double x, z;
};

// Random places whose map pixel satisfies `ok(shape, arctic, desert, rugged)`.
template <typename Fn>
std::vector<Spot> places(int count, const Fn &ok) {
	const WorldMap &map = test_map();
	const int res = map.resolution();
	std::vector<Spot> out;
	Rng rng(5);
	for (int attempt = 0; attempt < 400000 && int(out.size()) < count; ++attempt) {
		const int px = rng.range_int(2, res - 3);
		const int py = rng.range_int(2, res - 3);
		bool all = true;
		for (int dy = -2; dy <= 2 && all; ++dy) {
			for (int dx = -2; dx <= 2 && all; ++dx) {
				const std::size_t i = std::size_t(py + dy) * res + px + dx;
				all = ok(map.shape()[i], map.arctic()[i], map.desert()[i], map.rugged()[i]);
			}
		}
		if (all) {
			double x = 0.0, y = 0.0;
			map.pixel_to_km(px, py, x, y);
			out.push_back({ double(x) * 1000.0, double(y) * 1000.0 });
		}
	}
	return out;
}

// How bumpy the ground is underfoot: mean difference from the average of the surroundings.
double bumpiness(const std::vector<Spot> &where, const WorldSurface &surface = *test_surface()) {
	double sum = 0.0;
	for (const Spot &p : where) {
		for (int i = 0; i < 12; ++i) {
			const double x = p.x + i * 9.0;
			const auto h = [&](double dx, double dz) { return double(surface.sample(x + dx, p.z + dz).height); };
			sum += std::fabs(h(0, 0) - 0.25 * (h(4, 0) + h(-4, 0) + h(0, 4) + h(0, -4)));
		}
	}
	return sum / double(where.size() * 12);
}

} // namespace

TEST_CASE("world surface: the same for everyone, and lands where the map says") {
	const auto surface = test_surface();
	const WorldSurface again(test_map());
	int wrong = 0;
	// Not arctic: there ice shelves stand above what the map shows (WorldSurface::ice_shelf). Nor
	// desert, where mesas do.
	const std::vector<Spot> inland = places(300, [](float s, float a, float d, float) { return s > 0.05f && a < 0.5f && d < 0.3f; });
	const std::vector<Spot> sea = places(300, [](float s, float, float, float) { return s < -0.05f; });
	REQUIRE(inland.size() == 300);
	for (const Spot &p : inland) {
		const SurfacePoint a = surface->sample(p.x, p.z);
		CHECK(a.height == again.sample(p.x, p.z).height);
		CHECK(a.height <= surface->highest(p.x - 1.0, p.z - 1.0, 2.0));
		wrong += a.height <= 0.5f ? 1 : 0;
		// The map shows the same ground, up to the detail it can't show.
		const float on_map = test_map().elevation_m(p.x * 0.001, p.z * 0.001);
		CHECK(std::fabs(a.height - on_map) < 12.0f + 0.35f * std::max(on_map, a.height));
	}
	CHECK(wrong == 0);
	// At sea only islets stand above the water (WorldSurface::islets): a few places, not many.
	int islets = 0;
	for (const Spot &p : sea) {
		islets += surface->sample(p.x, p.z).height >= -0.5f ? 1 : 0;
	}
	CHECK(islets < int(sea.size()) / 10);
	// Past the edge the same world comes round again, turned half way, and back once more.
	const double side = surface->size();
	for (const Spot &p : inland) {
		const float h = surface->sample(p.x, p.z).height;
		CHECK(surface->sample(side - p.x, -p.z).height == doctest::Approx(h).epsilon(1e-4));
		CHECK(surface->sample(p.x + side, p.z - side).height == doctest::Approx(h).epsilon(1e-4));
	}
	Rng rng(8);
	for (int i = 0; i < 400; ++i) { // and there is no step at the edge itself
		const double z = (rng.uniform() - 0.5) * side;
		CHECK(std::fabs(surface->sample(side * 0.5 - 0.01, z).height - surface->sample(side * 0.5 + 0.01, z).height) < 0.3f);
	}
}

TEST_CASE("world surface: coasts are gentle beaches or sheer cliffs, the open ocean is deep") {
	const auto surface = test_surface();
	const WorldMap &map = test_map();
	const int res = map.resolution();
	int beaches = 0;
	int cliffs = 0;
	float deepest = 0.0f;
	for (int y = 3; y < res - 3; ++y) {
		for (int x = 3; x < res - 3; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			if (!(map.shape()[i] > 0.0f && map.shape()[i + 1] <= 0.0f && map.shape()[i + 2] < map.shape()[i + 1])) {
				continue;
			}
			double kx = 0.0, ky = 0.0;
			map.pixel_to_km(x, y, kx, ky);
			// From this land pixel east into the sea, a metre at a time.
			const double pixel = map.km_per_pixel() * 1000.0;
			float last = surface->natural(kx * 1000.0, ky * 1000.0).height;
			float steepest = 0.0f;
			bool rock = false;
			bool river = false; // its banks are no beach
			InlandWater water;
			for (double d = 1.0; d < pixel * 1.5; d += 1.0) {
				const SurfacePoint p = surface->natural(kx * 1000.0 + d, ky * 1000.0); // without quays and bunkers
				steepest = std::max(steepest, std::fabs(p.height - last));
				rock = rock || p.rock > 0.0f || p.cliff > 0.0f;   // rock or ice cliffs
				river = river || (p.height > 0.5f && surface->inland_water(kx * 1000.0 + d, ky * 1000.0, water));
				last = p.height;
			}
			if (river) {
				continue;
			}
			if (!rock) {
				++beaches;
				if (steepest >= 0.45f) {
					MESSAGE("steep at " << kx * 1000.0 << ", " << ky * 1000.0 << " last " << last << " " << steepest);
				}
				CHECK(steepest < 0.45f);
			} else if (steepest > 2.0f) {
				++cliffs;
				deepest = std::min(deepest, last);
				CHECK(last > -125.0f); // never below the sea floor
			}
		}
	}
	CHECK(beaches > 50);
	CHECK(cliffs > 3);
	CHECK(deepest < -35.0f);
	// As deep as the distance to the next coast makes it, apart from banks and islets.
	int level = 0;
	float total = 0.0f;
	const std::vector<Spot> far_out = places(100, [](float s, float, float, float) { return s < -0.4f; });
	for (const Spot &p : far_out) {
		const float h = surface->sample(p.x, p.z).height;
		CHECK(h > -9500.0f);
		total += h;
		level += h < -100.0f ? 1 : 0;
	}
	MESSAGE("far out " << -total / float(far_out.size()) << " m deep on average, size " << surface->size());
	CHECK(level > int(far_out.size()) * 5 / 10);
}

TEST_CASE("world surface: arctic ground is the roughest away from its ice shelves, deserts are mostly dunes") {
	const auto flat = [](float rugged) { return rugged < 0.065f; };
	const double grass = bumpiness(places(60, [&](float s, float a, float d, float r) { return s > 0.1f && a < 0.01f && d < 0.01f && flat(r); }));
	WorldMapSettings icy;
	icy.seed = 9;
	icy.size_km = 2000.0f;
	icy.resolution = 512;
	icy.arctic_fraction = 0.6f;
	const WorldSurface cold_world(generate_wild_map(icy));
	std::vector<Spot> cold; // off the ice shelves: those are smooth on top
	Rng rng(6);
	for (int i = 0; i < 60000 && cold.size() < 60; ++i) {
		const Spot at{ (rng.uniform() - 0.5) * cold_world.size(), (rng.uniform() - 0.5) * cold_world.size() };
		const SurfacePoint p = cold_world.sample(at.x, at.z);
		if (p.arctic > 0.99f && p.height > 20.0f && p.ice < 0.01f && p.rugged < 0.09f && p.wet < 0.01f) {
			cold.push_back(at);
		}
	}
	REQUIRE(cold.size() > 10);
	const double arctic = bumpiness(cold, cold_world);
	CHECK(grass > 0.02); // never perfectly flat
	CHECK(arctic > grass * 1.5);

	int all = 0;
	int dunes = 0;
	for (std::uint64_t seed = 1; seed <= 12; ++seed) {
		WorldMapSettings settings;
		settings.seed = seed;
		settings.resolution = 256;
		const WorldMap map = generate_wild_map(settings);
		for (std::size_t i = 0; i < map.pixel_count(); ++i) {
			if (map.shape()[i] > 0.05f && map.desert()[i] > 0.9f) {
				++all;
				dunes += map.rugged()[i] > 0.13f ? 1 : 0;
			}
		}
	}
	const float share = float(dunes) / float(all);
	MESSAGE("dunes cover " << share * 100.0f << "% of the desert");
	CHECK(share > 0.6f);
	CHECK(share < 0.9f);
}

TEST_CASE("world surface: what tires stand on is as it looks") {
	const WorldSurface &surface = *test_surface();
	const auto at = [&](double x, double z) {
		const GroundMix mix = surface.mix(x, z);
		CHECK(mix.hard + mix.soil + mix.sand + mix.snow + mix.mud + mix.ice == doctest::Approx(1.0));
		CHECK(std::min({ mix.hard, mix.soil, mix.sand, mix.snow, mix.mud, mix.ice }) >= 0.0f);
		return mix;
	};
	int snow = 0, sand = 0, soil = 0;
	const double side = surface.size();
	for (int i = 0; i < 60; ++i) {
		for (int j = 0; j < 60; ++j) {
			const double x = (double(i) / 60.0 - 0.5) * side, z = (double(j) / 60.0 - 0.5) * side;
			const SurfacePoint p = surface.sample(x, z);
			if (p.height < 6.0f || p.rock > 0.05f || p.wet > 0.05f || p.frozen > 0.0f || p.oasis > 0.0f || p.volcanic > 0.0f || p.height > 800.0f) {
				continue;
			}
			const GroundMix mix = at(x, z);
			if (p.arctic > 0.95f) {
				++snow;
				CHECK(mix.snow > 0.9f);
			} else if (p.desert > 0.95f && p.arctic < 0.05f) {
				++sand;
				CHECK(mix.sand > 0.9f);
			} else if (p.desert < 0.05f && p.arctic < 0.05f) {
				++soil;
				CHECK(mix.soil > 0.85f);
			}
		}
	}
	CHECK(snow > 0);
	CHECK(soil > 0);
	CHECK(sand + snow + soil > 100);
}

TEST_CASE("terrain chunks: neighbours and levels meet, triangles face up") {
	const auto surface = test_surface();
	const int cells = 16;
	const Spot p = places(1, [](float s, float, float, float r) { return s > 0.05f && r > 0.6f; }).at(0); // mountains
	const int finest = TerrainStreamer::kFinest;
	const double wide = double(cells * unp::kGroundCell);
	const ChunkKey key{ finest, int(std::floor(p.x / wide)) & ~1, int(std::floor(p.z / wide)) & ~1 };
	const ChunkMesh a = build_chunk(*surface, key, cells);
	const ChunkMesh east = build_chunk(*surface, { finest, key.x + 1, key.z }, cells);
	const ChunkMesh parent = build_chunk(*surface, { finest + 1, key.x >> 1, key.z >> 1 }, cells);
	const int n = cells + 1;
	REQUIRE(a.positions.size() == std::size_t(n * n) * 3);
	const auto height = [&](const ChunkMesh &m, int x, int z) { return m.positions[std::size_t(z * n + x) * 3 + 1]; };
	const auto coarse = [&](const ChunkMesh &m, int x, int z) { return m.morph[std::size_t(z * n + x) * 4]; };
	for (int z = 0; z < n; ++z) {
		CHECK(height(a, cells, z) == height(east, 0, z));
		CHECK(coarse(a, cells, z) == coarse(east, 0, z));
	}
	// Even points exist in the parent, and are what the tile turns into.
	for (int z = 0; z < n; z += 2) {
		for (int x = 0; x < n; x += 2) {
			CHECK(height(a, x, z) == height(parent, x / 2, z / 2));
			CHECK(coarse(a, x, z) == height(a, x, z));
		}
	}
	// The mesh is the ground that everything stands on.
	const double corner_x = double(key.x) * wide;
	const double corner_z = double(key.z) * wide;
	CHECK(surface->height(corner_x + 5.0 * unp::kGroundCell, corner_z + 9.0 * unp::kGroundCell) == height(a, 5, 9));
	CHECK(surface->height(corner_x + 5.5 * unp::kGroundCell, corner_z + 9.5 * unp::kGroundCell) == doctest::Approx(0.5f * (height(a, 5, 9) + height(a, 6, 10))));
	float flat[9];
	surface->heights(std::int64_t(corner_x) + 5 * unp::kGroundCell, std::int64_t(corner_z) + 9 * unp::kGroundCell, 3, flat);
	CHECK(flat[4] == height(a, 6, 10));

	const std::vector<std::int32_t> indices = chunk_indices(cells);
	CHECK(indices.size() == std::size_t(cells * cells * 6));
	for (std::size_t t = 0; t < std::size_t(cells * cells * 6); t += 3) {
		const auto v = [&](int k, int axis) { return a.positions[std::size_t(indices[t + std::size_t(k)]) * 3 + std::size_t(axis)]; };
		const float cross = (v(1, 0) - v(0, 0)) * (v(2, 2) - v(0, 2)) - (v(1, 2) - v(0, 2)) * (v(2, 0) - v(0, 0));
		CHECK(cross > 0.0f); // clockwise from above
	}
	for (std::int32_t i : indices) {
		CHECK(std::size_t(i) < a.positions.size() / 3);
	}
}

TEST_CASE("terrain streamer: loads a complete, gapless view and keeps it while moving") {
	const auto surface = test_surface();
	TerrainStreamer streamer(surface, 32, 4);
	const Spot p = places(1, [](float s, float, float, float r) { return s > 0.1f && r < 0.1f; }).at(0);
	TerrainView view;
	view.x = p.x;
	view.z = p.z;
	view.eye = surface->height(p.x, p.z) + 1.7;
	view.above_ground = 1.7;
	view.view_distance = 10000.0;
	const auto settle = [&] {
		streamer.update(view);
		const auto start = std::chrono::steady_clock::now();
		ChunkMesh mesh;
		while (streamer.missing() > 0) {
			if (!streamer.take(mesh)) {
				std::this_thread::sleep_for(std::chrono::milliseconds(1));
			}
			REQUIRE(std::chrono::steady_clock::now() - start < std::chrono::seconds(60));
		}
		return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
	};
	// Exactly one drawn tile covers every point of land within the view distance.
	const auto check_cover = [&] {
		const std::vector<ChunkKey> drawn = streamer.drawn();
		Rng rng(3);
		for (int k = 0; k < 400; ++k) {
			const double x = view.x + double(rng.range(-1.0f, 1.0f)) * 3000.0;
			const double z = view.z + double(rng.range(-1.0f, 1.0f)) * 3000.0;
			if (surface->height(x, z) < -20.0f) {
				continue;
			}
			int covering = 0;
			for (const ChunkKey &c : drawn) {
				const double side = double(c.side(32));
				covering += x >= c.x * side && x < (c.x + 1) * side && z >= c.z * side && z < (c.z + 1) * side ? 1 : 0;
			}
			REQUIRE(covering == 1);
		}
	};
	const double seconds = settle();
	MESSAGE("10 km view, 32-cell tiles: " << streamer.drawn().size() << " tiles in " << seconds << " s");
	check_cover();
	// The sea: squares that don't overlap, over all water in sight.
	const std::vector<ChunkKey> sea = streamer.sea(16);
	int under_land = 0; // where the ground is well above the waves
	Rng rng(4);
	for (int k = 0; k < 400; ++k) {
		const double x = view.x + double(rng.range(-1.0f, 1.0f)) * 4000.0;
		const double z = view.z + double(rng.range(-1.0f, 1.0f)) * 4000.0;
		int covering = 0;
		for (const ChunkKey &c : sea) {
			const double s = double(c.side(16));
			covering += x >= c.x * s && x < (c.x + 1) * s && z >= c.z * s && z < (c.z + 1) * s ? 1 : 0;
		}
		REQUIRE(covering <= 1);
		under_land += surface->height(x, z) > 12.0f ? covering : 0;
		REQUIRE(covering >= (surface->height(x, z) < 0.0f && std::hypot(x - view.x, z - view.z) < 4000.0 ? 1 : 0));
	}
	CHECK(under_land < 20);
	const bool finest = std::any_of(streamer.drawn().begin(), streamer.drawn().end(), [](const ChunkKey &k) { return k.level == TerrainStreamer::kFinest; });
	CHECK(finest);
	// A step further, before anything new has arrived: coarser tiles fill in, without holes.
	view.x += 900.0;
	streamer.update(view);
	CHECK(streamer.missing() > 0);
	check_cover();
	settle();
	check_cover();
	// Zooming in asks for more detail, but only ahead.
	const int before = int(streamer.drawn().size());
	view.zoom = 3.0;
	view.half_angle = 0.3;
	settle();
	CHECK(int(streamer.drawn().size()) > before);
	CHECK(int(streamer.drawn().size()) < before * 4);
	// Old tiles are given back.
	view.zoom = 1.0;
	view.x += 30000.0;
	for (int i = 0; i < 300; ++i) {
		streamer.update(view);
	}
	CHECK(streamer.expired().size() > 20);
}

TEST_CASE("horizon: plains sink out of sight, mountains don't") {
	CHECK(hidden_height(3000.0, 1.7) == 0.0);              // the sea horizon is 4.7 km away
	CHECK(hidden_height(10000.0, 1.7) == doctest::Approx(2.25).epsilon(0.06));
	CHECK(hidden_height(100000.0, 1.7) == doctest::Approx(713.0).epsilon(0.01));
	CHECK(hidden_height(100000.0, 1000.0) < 20.0);         // from a plane you see much further
}

TEST_CASE("scatter: the same for everyone, on the ground, loaded only where the camera looks") {
	const auto surface = test_surface();
	const Spot p = places(1, [](float s, float a, float d, float r) { return s > 0.1f && a + d < 0.01f && r < 0.1f; }).at(0);
	const ScatterKey key{ int(p.x / 32.0), int(p.z / 32.0) };
	int grass = 0;
	for (int i = 0; i < 20; ++i) {
		const ScatterKey k{ key.x + i, key.z };
		const ScatterCell a = build_scatter(*surface, k);
		const ScatterCell b = build_scatter(*surface, k);
		for (int kind = 0; kind < kScatterKinds; ++kind) {
			REQUIRE(a.items[kind].size() == b.items[kind].size());
			for (std::size_t n = 0; n < a.items[kind].size(); ++n) {
				const ScatterItem &item = a.items[kind][n];
				CHECK(item.x == b.items[kind][n].x);
				CHECK(item.y == doctest::Approx(surface->height(k.x * 32.0 + item.x, k.z * 32.0 + item.z)).epsilon(0.001));
			}
		}
		grass += int(a.items[int(ScatterKind::Grass)].size());
	}
	CHECK(grass > 500);
	// Past the edge of the map the same cell comes round again, turned half way.
	const int across = int(surface->size() / 32.0);
	const ScatterCell here = build_scatter(*surface, key);
	const ScatterCell there = build_scatter(*surface, { across - 1 - key.x, -1 - key.z });
	REQUIRE(here.items[0].size() == there.items[0].size());
	for (std::size_t n = 0; n < here.items[0].size(); ++n) {
		CHECK(there.items[0][n].x == doctest::Approx(32.0f - here.items[0][n].x));
		CHECK(there.items[0][n].y == here.items[0][n].y);
	}

	ScatterStreamer streamer(surface, 2);
	TerrainView view;
	view.x = p.x;
	view.z = p.z;
	streamer.update(view, 400.0);
	const int all_around = streamer.missing();
	view.half_angle = 0.6;
	streamer.update(view, 400.0);
	CHECK(streamer.missing() < all_around * 2 / 3);
	ScatterCell cell;
	const auto start = std::chrono::steady_clock::now();
	while (streamer.missing() > 0) {
		if (!streamer.take(cell)) {
			std::this_thread::sleep_for(std::chrono::milliseconds(1));
		}
		REQUIRE(std::chrono::steady_clock::now() - start < std::chrono::seconds(60));
	}
	view.above_ground = 1000.0; // far above: nothing is close enough
	streamer.update(view, 400.0);
	CHECK(streamer.missing() == 0);
}

TEST_CASE("clouds: the same for everyone, the same turned half way round, and they repeat") {
	const int res = 64;
	const std::vector<std::uint8_t> cover = cloud_cover(9, res);
	CHECK(cover == cloud_cover(9, res));
	CHECK(cover != cloud_cover(10, res));
	const std::vector<std::uint8_t> billows = cloud_billows(9, 32);
	int below = 0;
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			const int here = cover[std::size_t(y) * res + x];
			CHECK(std::abs(here - int(cover[std::size_t((res - y) % res) * res + (res - x) % res])) <= 1);
			below += here < 77 ? 1 : 0;
		}
	}
	CHECK(below / double(res * res) == doctest::Approx(0.3).epsilon(0.02));
	for (int i = 0; i < 32 * 32; ++i) {
		const int x = i % 32, z = i / 32;
		CHECK(std::abs(int(billows[std::size_t(7 * 1024 + i)]) - int(billows[std::size_t(7 * 1024 + ((32 - z) % 32) * 32 + (32 - x) % 32)])) <= 1);
	}
}

TEST_CASE("weather: the same for everyone, smooth in time, goes by the climate and by what is set around a place") {
	WorldMapSettings settings;
	settings.seed = 7;
	settings.resolution = 512;
	settings.size_km = 700.0f;
	const WorldMap map = generate_wild_map(settings);
	const double side = map.side();
	const Weather weather(7, side, &map);
	const Weather again(7, side, &map);
	const Weather fair(7, side, &map, false);
	Rng rng(3);
	int wet = 0;
	int dry = 0;
	int foggy_mornings = 0;
	int foggy_noons = 0;
	int fog_sea[4] = {}, fog_land[4] = {}, fog_thick = 0; // at 6:30, noon, 20:00 and 1:00
	float windiest = 0.0f;
	double rain_desert = 0.0, rain_sea = 0.0, wind_land = 0.0, wind_sea = 0.0;
	int deserts = 0, seas = 0, lands = 0;
	int calm = 0, breezy = 0;
	double rain_rainforest = 0.0, rain_grass = 0.0;
	int rainforests = 0, grasses = 0;
	for (int i = 0; i < 3000; ++i) {
		const double x = (double(rng.uniform()) - 0.5) * side;
		const double z = (double(rng.uniform()) - 0.5) * side;
		const WeatherMoment now{ double(rng.uniform()) * 200000.0, 0.27, {} };
		const WeatherSample a = weather.sample(x, z, now);
		const WeatherSample b = again.sample(x, z, now);
		REQUIRE(a.rain == b.rain);
		REQUIRE(a.wind_x == b.wind_x);
		REQUIRE(a.fog == b.fog);
		const float speed = std::hypot(a.wind_x, a.wind_z);
		wet += a.rain > 0.2f ? 1 : 0;
		dry += a.rain < 0.01f && a.cloud < 0.5f ? 1 : 0;
		foggy_mornings += a.fog > 0.15f ? 1 : 0;
		foggy_noons += weather.sample(x, z, { now.clock, 0.5, {} }).fog > 0.15f ? 1 : 0;
		const bool at_sea = map.shape()[std::size_t((z / side + 0.5) * 512) * 512 + std::size_t((x / side + 0.5) * 512)] < 0.0f;
		for (int t = 0; t < 4; ++t) {
			constexpr double kTimes[] = { 0.27, 0.5, 0.833, 0.042 };
			const float fog = weather.sample(x, z, { now.clock, kTimes[t], {} }).fog;
			(at_sea ? fog_sea : fog_land)[t] += fog > 0.15f ? 1 : 0;
			fog_thick += fog > 0.5f ? 1 : 0;
		}
		windiest = std::max(windiest, speed);
		calm += speed < 0.85f ? 1 : 0;   // about 3 km/h
		breezy += speed > 6.0f ? 1 : 0;
		const std::size_t pixel = std::size_t((z / side + 0.5) * 512) * 512 + std::size_t((x / side + 0.5) * 512);
		if (map.shape()[pixel] < 0.0f) {
			rain_sea += a.rain;
			wind_sea += speed;
			++seas;
		} else {
			wind_land += speed;
			++lands;
			if (map.desert()[pixel] > 0.8f) {
				rain_desert += a.rain;
				++deserts;
			} else if (map.rainforest()[pixel] > 0.8f) {
				rain_rainforest += a.rain;
				++rainforests;
			} else if (map.arctic()[pixel] < 0.2f && map.desert()[pixel] < 0.2f && map.rainforest()[pixel] < 0.2f) {
				rain_grass += a.rain;
				++grasses;
			}
		}
		// A second later and ten metres on it has hardly changed.
		const WeatherSample c = weather.sample(x + 10.0, z, { now.clock + 1.0, now.time_of_day, {} });
		REQUIRE(std::fabs(c.rain - a.rain) < 0.06f);
		REQUIRE(std::fabs(c.cloud - a.cloud) < 0.06f);
		REQUIRE(std::fabs(c.fog - a.fog) < 0.06f);
		REQUIRE(std::hypot(c.wind_x - a.wind_x, c.wind_z - a.wind_z) < 1.5f);
		CHECK(fair.sample(x, z, now).rain == 0.0f);
		// Weather set around a place: all of it there, nothing of it elsewhere, and a moment later
		// it is gone again.
		WeatherMoment wild = now;
		wild.local.push_back({ x, z, now.clock - 100.0, 1e18, 50.0f, 1.0f, 1.0f, 0.7f, 1.0f, 1.0f });
		const WeatherSample all = weather.sample(x + 500.0, z, wild);
		CHECK(all.rain == doctest::Approx(1.0f));
		CHECK(all.tower > 0.95f);
		CHECK(all.fog == doctest::Approx(0.7f));
		CHECK(all.fog_top > 130.0f);
		CHECK(std::hypot(all.wind_x, all.wind_z) == doctest::Approx(kFullWind));
		CHECK(std::atan2(all.wind_z, all.wind_x) == doctest::Approx(1.0f));
		const WeatherSample away = weather.sample(x + 13000.0, z, wild);
		if (std::max(std::fabs(x), std::fabs(z)) < 0.5 * side - 30000.0) { // at the edges the place may meet itself
			CHECK(away.rain == weather.sample(x + 13000.0, z, now).rain);
		}
		wild.local[0].until = now.clock - 50.0;
		CHECK(weather.sample(x, z, wild).rain == a.rain);
		// Only what is set changes; and seen from the other side of the map's edge it is the same.
		WeatherMoment windy = now;
		windy.local.push_back({ x, z, now.clock - 100.0, 1e18, 50.0f, -1.0f, -1.0f, -1.0f, -1.0f, 2.0f });
		const WeatherSample turned = weather.sample(x, z, windy);
		CHECK(turned.rain == a.rain);
		CHECK(turned.cloud == a.cloud);
		CHECK(std::hypot(turned.wind_x, turned.wind_z) == doctest::Approx(speed));
		const WeatherSample copy = weather.sample(side - x, -z, windy);
		CHECK(std::hypot(copy.wind_x + turned.wind_x, copy.wind_z + turned.wind_z) < 0.2f);
	}
	MESSAGE("raining in " << wet / 30.0 << "% of places, clear in " << dry / 30.0 << "%, fog in " << foggy_mornings / 30.0 << "% in the morning, "
						  << foggy_noons / 30.0 << "% at noon, strongest wind " << windiest << " m/s, calm in " << calm / 30.0 << "%, over 6 m/s in " << breezy / 30.0 << "%");
	MESSAGE("rain in deserts " << rain_desert / deserts << ", at sea " << rain_sea / seas << "; wind on land " << wind_land / lands << ", at sea " << wind_sea / seas
						  << "; rain in rainforest " << rain_rainforest / std::max(rainforests, 1) << " (" << rainforests << " places), in grassland " << rain_grass / std::max(grasses, 1));
	CHECK(wet > 120);
	CHECK(wet < 900);
	CHECK(dry > 600);
	CHECK(windiest > 15.0f);
	CHECK(calm > 60);     // spells without wind
	CHECK(calm < 900);
	CHECK(breezy > 300);
	CHECK(foggy_mornings > 120);
	CHECK(foggy_mornings < 960);
	CHECK(foggy_noons < foggy_mornings);
	const auto percent = [](int count, int of) { return 100.0 * count / std::max(of, 1); };
	MESSAGE("fog at sea in the morning, at noon, in the evening, at night: " << percent(fog_sea[0], seas) << ", " << percent(fog_sea[1], seas) << ", " << percent(fog_sea[2], seas) << ", "
			<< percent(fog_sea[3], seas) << "%; on land " << percent(fog_land[0], lands) << ", " << percent(fog_land[1], lands) << ", " << percent(fog_land[2], lands) << ", "
			<< percent(fog_land[3], lands) << "%; thick in " << fog_thick / 120.0 << "%");
	for (int t = 0; t < 4; ++t) { // a good part of the sea at any hour, never most of it
		CHECK(percent(fog_sea[t], seas) > 20.0);
		CHECK(percent(fog_sea[t], seas) < 50.0);
	}
	CHECK(fog_land[0] > fog_land[2]); // the most in the morning, then the evening, then the night, hardly any by day
	CHECK(fog_land[2] > fog_land[3]);
	CHECK(fog_land[3] > fog_land[1]);
	CHECK(percent(fog_land[0], lands) > 12.0);
	CHECK(percent(fog_land[0], lands) < 35.0);
	CHECK(percent(fog_land[1], lands) < 8.0);
	CHECK(rain_desert / deserts < 0.5 * rain_sea / seas);
	CHECK(wind_sea / seas > wind_land / lands);
	// Across the edge of the map, where the world comes round turned half way, it is the same.
	for (int i = 0; i < 300; ++i) {
		const double x = (double(rng.uniform()) - 0.5) * side;
		const double z = (double(rng.uniform()) - 0.5) * side;
		const WeatherMoment now{ double(rng.uniform()) * 50000.0, 0.3, {} };
		const WeatherSample a = weather.sample(x, z, now);
		const WeatherSample b = weather.sample(side - x, -z, now);
		CHECK(b.rain == doctest::Approx(a.rain).epsilon(0.02));
		CHECK(std::hypot(b.wind_x + a.wind_x, b.wind_z + a.wind_z) < 0.2f);
		// And nothing jumps at the edge itself.
		const WeatherSample in = weather.sample(0.5 * side - 1.0, z, now);
		const WeatherSample out = weather.sample(0.5 * side + 1.0, z, now);
		CHECK(std::hypot(in.wind_x - out.wind_x, in.wind_z - out.wind_z) < 0.3f);
		CHECK(std::fabs(in.fog - out.fog) < 0.02f);
	}
	auto start = std::chrono::steady_clock::now();
	WeatherMoment moment{ 5000.0, 0.3, { { 0.0, 0.0, 0.0 }, { 9000.0, 0.0, 0.0 } } };
	const std::vector<std::uint8_t> picture = weather.picture(0.0, 0.0, 192000.0, 160, moment);
	MESSAGE("weather picture: " << std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() << " ms");
	CHECK(picture.size() == 160u * 160u * 4u);
	start = std::chrono::steady_clock::now();
	const std::vector<float> air = weather.air_picture(0.0, 0.0, 192000.0, 112, moment);
	MESSAGE("air picture: " << std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() << " ms");
	CHECK(air.size() == 112u * 112u * 4u);
}

TEST_CASE("waves: none on the beach, low by the shore, a ripple in still air, a metre or two in a breeze, metres high in a storm") {
	double calm = 0.0;
	double breeze = 0.0;
	double storm = 0.0;
	double highest = 0.0;
	Rng rng(4);
	for (int i = 0; i < 20000; ++i) {
		const double x = double(rng.uniform()) * 4096.0;
		const double z = double(rng.uniform()) * 4096.0;
		const double t = double(rng.uniform()) * 3600.0;
		const double h = wave_height(x, z, t, 60.0, 0.0);
		calm += h * h;
		breeze += std::pow(wave_height(x, z, t, 60.0, 0.4), 2.0);
		storm += std::pow(wave_height(x, z, t, 60.0, 1.0), 2.0);
		highest = std::max(highest, wave_height(x, z, t, 60.0, 1.0));
		CHECK(wave_height(x, z, t, 0.3, 1.0) == 0.0);
		CHECK(wave_height(x + 4096.0, z, t + 3600.0, 60.0, 0.0) == doctest::Approx(h).epsilon(0.001));
	}
	// How people judge the height of waves: four times the spread of the surface.
	const double usual = 4.0 * std::sqrt(calm / 20000.0);
	const double windy = 4.0 * std::sqrt(breeze / 20000.0);
	const double stormy = 4.0 * std::sqrt(storm / 20000.0);
	MESSAGE("waves " << usual << " m high in still air, " << windy << " m in a breeze, " << stormy << " m in a storm, highest " << highest << " m");
	CHECK(usual > 0.03);
	CHECK(usual < 0.4);
	CHECK(windy > 0.6);
	CHECK(windy < 2.5);
	CHECK(stormy > 3.5);
	CHECK(stormy < 9.0);
	// By the shore about as high as the water is deep, at most a metre or so.
	double shore = 0.0;
	for (int i = 0; i < 4000; ++i) {
		const double x = double(rng.uniform()) * 4096.0;
		const double z = double(rng.uniform()) * 4096.0;
		const double t = double(rng.uniform()) * 3600.0;
		shore += std::pow(wave_height(x, z, t, 1.0, 1.0), 2.0);
		CHECK(std::fabs(wave_height(x, z, t, 1.0, 1.0)) < 1.0);
	}
	MESSAGE("by the shore, 1 m deep, in a storm: " << 4.0 * std::sqrt(shore / 4000.0) << " m");
	CHECK(4.0 * std::sqrt(shore / 4000.0) > 0.15);
	CHECK(storm > calm * 1.5);
	CHECK(highest < double(kHighestWave));
}

TEST_CASE("world surface: wherever the ground is under the sea, the sea is drawn") {
	// Physics has water everywhere below sea level; only where has_sea() says so is it drawn.
	// Ground below the sea without it would be dry-looking land you swim over in the air.
	const auto surface = test_surface();
	Rng rng(11);
	const double side = surface->size();
	int under = 0, missing = 0;
	double worst = 0.0;
	for (int i = 0; i < 400000; ++i) {
		const double x = double(rng.range(-0.5f, 0.5f)) * side;
		const double z = double(rng.range(-0.5f, 0.5f)) * side;
		const SurfacePoint p = surface->sample(x, z);
		const float h = p.height;
		if (h < -0.2f && p.water < 0.5f) { // else it is the bed of a lake
			++under;
			if (!surface->has_sea(std::floor(x / 64.0) * 64.0, std::floor(z / 64.0) * 64.0, 64.0)) {
				++missing;
				worst = std::min(worst, double(h));
			}
		}
	}
	MESSAGE("below sea level: " << under << ", without water drawn: " << missing << ", lowest " << worst);
	CHECK(missing == 0);
}

TEST_CASE("world surface: arctic coasts have ice shelves and crevasses, and never jump") {
	WorldMapSettings s;
	s.seed = 9;
	s.size_km = 2000.0f;
	s.resolution = 512;
	s.arctic_fraction = 0.6f;
	const WorldMap map = generate_wild_map(s);
	const WorldSurface surface(map);
	int shelf = 0, ice_cliffs = 0, cracks = 0, land = 0;
	float worst_step = 0.0f;
	Rng rng(3);
	for (int i = 0; i < 4000; ++i) {
		const double x = (rng.uniform() - 0.5) * surface.size();
		const double z = (rng.uniform() - 0.5) * surface.size();
		const SurfacePoint p = surface.sample(x, z);
		if (p.arctic < 0.8f) {
			continue;
		}
		const float on_map = map.elevation_m(x * 0.001, z * 0.001);
		land += on_map > 0.0f ? 1 : 0;
		shelf += on_map > 0.0f && on_map < 30.0f && p.height > 38.0f ? 1 : 0;
		// Walk a few hundred metres, a metre at a time: steep (ice cliffs), but no jumps.
		float last = p.height;
		bool face = false;
		for (int k = 1; k < 300; ++k) {
			const SurfacePoint q = surface.sample(x + k, z);
			const float step = std::fabs(q.height - last);
			face = face || q.cliff > 0.3f;
			if (q.rock < 0.1f && q.cliff < 0.05f) {
				worst_step = std::max(worst_step, step);   // not on a cliff: smooth ground
			}
			cracks += q.height < last - 3.0f && q.cliff < 0.05f ? 1 : 0;
			last = q.height;
		}
		ice_cliffs += face ? 1 : 0;
		CHECK(p.height <= surface.highest(x - 1.0, z - 1.0, 2.0));
	}
	MESSAGE("arctic land ", land, ", on a shelf ", shelf, ", walks past an ice cliff ", ice_cliffs, ", crevasse walls ", cracks,
			", steepest step off cliffs ", worst_step, " m");
	CHECK(shelf > 0);
	CHECK(ice_cliffs > 0);
	CHECK(worst_step < 8.0f);   // crevasse walls are steep, but the ground never jumps
}

TEST_CASE("world surface: fjords are short, on low arctic coasts, and open to the sea") {
	WorldMapSettings s;
	s.seed = 9;
	s.size_km = 600.0f;
	s.resolution = 1024;
	s.arctic_fraction = 0.4f;
	const WorldMap map = generate_wild_map(s);
	const WorldSurface surface(map);
	double longest = 0.0;
	int blocked = 0, high = 0, dry_sea = 0, jumps = 0;
	for (const Fjords::Arm &arm : surface.fjords().arms()) {
		double length = 0.0;
		CHECK(surface.sample(arm.points.front().x, arm.points.front().z).height < 0.0f);
		for (std::size_t i = 0; i + 1 < arm.points.size(); ++i) {
			const Fjords::Point &a = arm.points[i], &b = arm.points[i + 1];
			const double way = std::hypot(b.x - a.x, b.z - a.z);
			length += way;
			for (double t = 0.0; t < 1.0; t += 0.1) { // water all along its middle
				const double x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t;
				const SurfacePoint p = surface.sample(x, z);
				blocked += p.height > -0.2f ? 1 : 0;
				high += p.rugged > 0.36f ? 1 : 0;
				dry_sea += surface.has_sea(x, z, 1.0) ? 0 : 1;
			}
			// Across it: steep at most, never a jump.
			float last = surface.sample(a.x, a.z).height, cliff = 1.0f;
			for (int k = 1; k < 500; ++k) {
				const SurfacePoint q = surface.sample(a.x - (b.z - a.z) / way * k, a.z + (b.x - a.x) / way * k);
				jumps += std::fabs(q.height - last) > 12.0f && q.cliff < 0.01f && cliff < 0.01f ? 1 : 0; // walls of ice are steep
				cliff = q.cliff;
				last = q.height;
			}
		}
		longest = std::max(longest, length);
	}
	MESSAGE(surface.fjords().arms().size() << " fjords, the longest " << longest << " m; blocked " << blocked << ", in mountains " << high << ", not known as sea " << dry_sea << ", jumps " << jumps);
	CHECK(surface.fjords().arms().size() > 10);
	CHECK(longest < 6000.0);
	CHECK(blocked == 0);
	CHECK(high == 0);
	CHECK(dry_sea == 0);
	CHECK(jumps == 0);
}

TEST_CASE("world surface: a volcano or two on the large mountain ranges of most worlds") {
	int worlds = 0, total = 0, none = 0, most = 0;
	float widest = 0.0f, sum_radius = 0.0f;
	for (std::uint64_t seed : { 2ull, 5ull, 11ull, 23ull, 37ull, 71ull }) {
		WorldMapSettings s;
		s.seed = seed;
		s.size_km = 800.0f;
		s.resolution = 1024;
		const WorldMap map = generate_wild_map(s);
		const WorldSurface surface(map);
		const int n = int(surface.volcanoes().size());
		MESSAGE("seed " << seed << ": " << n << " volcanoes");
		++worlds;
		total += n;
		none += n == 0 ? 1 : 0;
		most = std::max(most, n);
		for (const Volcano &v : surface.volcanoes()) {
			MESSAGE("  radius " << v.radius << " m, crater " << v.crater << " m, " << v.height << " m tall");
			widest = std::max(widest, v.radius);
			sum_radius += v.radius;
			// On a mountain, and its crater cut into the top.
			double km_x = v.x / 1000.0, km_z = v.z / 1000.0;
			CHECK(map.elevation_m(km_x, km_z) >= 250.0f);
			CHECK(surface.height(v.x, v.z) < surface.height(v.x + v.crater, v.z));
		}
	}
	MESSAGE(total << " volcanoes on " << worlds << " worlds; widest " << widest << " m");
	CHECK(total >= worlds);          // a volcano or two on most
	CHECK(none * 3 <= worlds);
	CHECK(most <= 2);                // seldom more
	CHECK(widest <= 5000.0f);        // smaller than most drawn ones
	if (total > 0) {
		CHECK(sum_radius / float(total) < 4000.0f);
	}
}

TEST_CASE("deserts: more dunes than flats, and mesas and pillars of rock standing in groups") {
	int desert = 0, dunes = 0, rock = 0, upright = 0;
	float tallest = 0.0f;
	for (std::uint64_t seed : { 3ull, 8ull }) {
		WorldMapSettings settings;
		settings.seed = seed;
		settings.resolution = 512;
		settings.desert_fraction = 0.5f;
		const WorldMap map = generate_wild_map(settings);
		const WorldSurface surface(map);
		Rng rng(5);
		for (int i = 0; i < 60000; ++i) {
			const double x = (rng.uniform() - 0.5) * surface.size();
			const double z = (rng.uniform() - 0.5) * surface.size();
			const SurfacePoint p = surface.sample(x, z);
			if (p.desert < 0.9f || p.height < 8.0f || p.rugged > 0.36f) {
				continue;
			}
			++desert;
			CHECK(p.height <= surface.highest(x - 1.0, z - 1.0, 2.0));
			if (p.rock > 0.5f) {
				++rock;
				upright += p.cliff > 0.5f ? 1 : 0;
				tallest = std::max(tallest, p.height - surface.sample(x + 700.0, z).height);
				continue;
			}
			float low = p.height, high = p.height;
			for (int k = 1; k < 16; ++k) {
				for (const bool across : { true, false }) {
					const float h = surface.sample(x + (across ? k * 16.0 : 0.0), z + (across ? 0.0 : k * 16.0)).height;
					low = std::min(low, h);
					high = std::max(high, h);
				}
			}
			dunes += high - low > 5.5f ? 1 : 0;
		}
	}
	MESSAGE("of the desert " << 100.0f * dunes / desert << "% dunes, " << 100.0f * rock / desert << "% bare rock (" << 100.0f * upright / desert << "% faces), standing up to " << tallest << " m");
	CHECK(dunes > desert * 0.7f);
	CHECK(rock > desert * 0.01f);
	CHECK(rock < desert * 0.12f);
	CHECK(tallest > 60.0f);
}
