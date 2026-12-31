#include <doctest/doctest.h>

#include "core/worldgen/forest.h"
#include "core/worldgen/noise.h"

#include <chrono>
#include <cmath>
#include <memory>
#include <thread>

using namespace unp;
using namespace unp::worldgen;

namespace {
std::shared_ptr<const WorldSurface> forest_surface() {
	static const auto surface = [] {
		WorldMapSettings settings;
		settings.seed = 77;
		settings.resolution = 512;
		return std::make_shared<const WorldSurface>(generate_world_map(settings));
	}();
	return surface;
}
} // namespace

TEST_CASE("trees follow from the place: each in its climate, none in the sea, on ice or on steep rock") {
	const auto surface = forest_surface();
	const double half = surface->size() * 0.5;
	Rng rng(3);
	int kinds[kTreeKinds] = {};
	int green_cells = 0, wooded = 0, steep = 0, trees = 0, plains_cells = 0, plains_trees = 0, plains_open = 0;
	for (int i = 0; i < 1500; ++i) {
		const ScatterKey key{ int(std::floor(rng.range(float(-half), float(half)) / ForestCell::kSide)), int(std::floor(rng.range(float(-half), float(half)) / ForestCell::kSide)) };
		const ForestCell cell = build_forest(*surface, key);
		const SurfacePoint middle = surface->sample((key.x + 0.5) * ForestCell::kSide, (key.z + 0.5) * ForestCell::kSide);
		if (middle.height > 10.0f && middle.desert + middle.arctic < 0.1f) {
			++green_cells;
			wooded += cell.trees > 300;
			if (middle.rugged < 0.08f) {
				++plains_cells;
				plains_trees += cell.trees;
				plains_open += cell.trees < 40;
			}
		}
		for (std::size_t n = 0; n < cell.items.size(); n += 7) {
			const TreeItem &t = cell.items[n];
			const double x = double(key.x) * ForestCell::kSide + t.x;
			const double z = double(key.z) * ForestCell::kSide + t.z;
			const SurfacePoint p = surface->sample(x, z);
			++kinds[int(t.kind)];
			CHECK(t.y >= 3.5f);
			CHECK(std::fabs(surface->height(x, z) - t.y) < 0.02f);   // on the ground one sees
			CHECK(is_bush(t.kind) == (int(n) >= cell.trees));
			CHECK((trunk_radius(t) > 0.0f) == (!is_bush(t.kind) || (t.kind == TreeKind::Dead && t.variant != kFallenBranch)));
			CHECK(t.under == (int(n) >= cell.sparse));
			CHECK((t.kind != TreeKind::Dead || trunk_radius(t) < 0.2f)); // small enough to drive round or over
			if (t.kind == TreeKind::Cactus) {
				CHECK(p.desert > 0.0f);
			}
			if (t.kind == TreeKind::Oak || t.kind == TreeKind::Maple) {
				CHECK(p.arctic < 0.7f);
			}
			if (!is_bush(t.kind)) {
				++trees;
				steep += std::fabs(surface->sample(x + 4.0, z).height - surface->sample(x - 4.0, z).height) > 8.0f;
			}
		}
	}
	MESSAGE("spruce ", kinds[0], " pine ", kinds[1], " oak ", kinds[2], " birch ", kinds[3], " maple ", kinds[4], " gnarly ", kinds[5], " cactus ", kinds[6],
			" bush ", kinds[7], " dry ", kinds[8], "; green cells ", green_cells, " wooded ", wooded, " steep ", steep, "/", trees);
	for (int kind = 0; kind < int(TreeKind::Palm); ++kind) { // palms: see test_waters.cpp
		CHECK(kinds[kind] > 0);
	}
	CHECK(wooded > green_cells / 12);   // woods are common
	CHECK(wooded < green_cells * 3 / 4); // but not everywhere
	CHECK(steep * 20 < trees);
	MESSAGE("plains: ", plains_cells, " cells, ", plains_trees / std::max(plains_cells, 1), " trees a cell, ", plains_open, " open");
}

TEST_CASE("rainforest is thick with its own tall trees, palms and ferns") {
	const auto surface = forest_surface();
	const double half = surface->size() * 0.5;
	Rng rng(21);
	int cells = 0, thick = 0, rainforest_trees = 0, palms = 0, ferns = 0, others = 0, broad = 0, dead = 0, crowded = 0;
	for (int i = 0; i < 6000 && cells < 60; ++i) {
		const ScatterKey key{ int(std::floor(rng.range(float(-half), float(half)) / ForestCell::kSide)), int(std::floor(rng.range(float(-half), float(half)) / ForestCell::kSide)) };
		const SurfacePoint middle = surface->sample((key.x + 0.5) * ForestCell::kSide, (key.z + 0.5) * ForestCell::kSide);
		if (middle.height < 20.0f || middle.rainforest < 0.9f || middle.rock > 0.2f) {
			continue;
		}
		++cells;
		const ForestCell cell = build_forest(*surface, key);
		thick += cell.trees > 600;
		for (const TreeItem &t : cell.items) {
			rainforest_trees += t.kind == TreeKind::Rainforest;
			palms += t.kind == TreeKind::Palm;
			ferns += t.kind == TreeKind::Fern;
			broad += t.kind == TreeKind::Jungle;
			dead += t.kind == TreeKind::Dead;
			others += !is_bush(t.kind) && t.kind != TreeKind::Rainforest && t.kind != TreeKind::Palm;
		}
		for (std::size_t n = 0; n < cell.items.size(); n += 37) { // none on top of another
			const TreeItem &a = cell.items[n];
			crowded += a.under && std::any_of(cell.items.begin(), cell.items.end(), [&](const TreeItem &b) { return &a != &b && std::hypot(a.x - b.x, a.z - b.z) < 0.5f; });
		}
	}
	MESSAGE("broad-leaved ", broad, " dead ", dead, " crowded ", crowded);
	CHECK(broad > cells * 400);
	CHECK(ferns > cells * 1500);
	CHECK(dead > cells * 40);
	CHECK(crowded <= cells);
	MESSAGE("rainforest cells ", cells, " thick ", thick, ": rainforest trees ", rainforest_trees, " palms ", palms, " ferns ", ferns, " others ", others);
	REQUIRE(cells > 10);
	CHECK(thick > cells * 2 / 3);
	CHECK(rainforest_trees > 4 * others);
	CHECK(palms > 0);
	CHECK(ferns > 0);
}

TEST_CASE("trees are the same for drawing and for physics, and once around the world") {
	const auto surface = forest_surface();
	const std::int64_t cells = std::int64_t(surface->size()) / ForestCell::kSide;
	int compared = 0;
	Rng rng(9);
	for (int i = 0; i < 400 && compared < 2000; ++i) {
		const ScatterKey key{ rng.range_int(int(-cells / 3), int(cells / 3)), rng.range_int(int(-cells / 3), int(cells / 3)) };
		const ForestCell cell = build_forest(*surface, key);
		std::vector<TreeItem> blocks;
		for (int j = 0; j < 8; ++j) {
			for (int k = 0; k < 8; ++k) {
				build_trees(*surface, key.x * 8 + k, key.z * 8 + j, float(k * kTreeBlock), float(j * kTreeBlock), blocks);
			}
		}
		REQUIRE(blocks.size() == cell.items.size());
		// One world further on both ways everything is the right way round again.
		std::vector<TreeItem> here, there;
		const std::int64_t around = std::int64_t(surface->size()) / kTreeBlock;
		build_trees(*surface, key.x * 8, key.z * 8, 0.0f, 0.0f, here);
		build_trees(*surface, key.x * 8 + around, key.z * 8 + around, 0.0f, 0.0f, there);
		REQUIRE(here.size() == there.size());
		for (std::size_t n = 0; n < here.size(); ++n) {
			CHECK(here[n].x == there[n].x);
			CHECK(here[n].y == doctest::Approx(there[n].y));
			CHECK(here[n].kind == there[n].kind);
		}
		compared += int(blocks.size());
	}
	CHECK(compared > 500);
}

TEST_CASE("forests load around the camera and are forgotten behind it") {
	const auto surface = forest_surface();
	Rng rng(4);
	double x = 0.0, z = 0.0;
	for (int i = 0; i < 20000 && forest_cover(*surface, x, z, surface->sample(x, z), 0.0f) < 0.7f; ++i) {
		x = rng.range(-0.4f, 0.4f) * surface->size();
		z = rng.range(-0.4f, 0.4f) * surface->size();
	}
	ForestStreamer streamer(surface, 4);
	const auto start = std::chrono::steady_clock::now();
	streamer.update(x, z, 1500.0);
	const int all = streamer.missing(1e9);
	CHECK(all > 100);
	ForestCell cell;
	int taken = 0;
	std::size_t items = 0;
	while (streamer.missing(1e9) > 0 && std::chrono::steady_clock::now() - start < std::chrono::seconds(60)) {
		if (streamer.take(cell)) {
			++taken;
			items += cell.items.size();
		} else {
			std::this_thread::sleep_for(std::chrono::milliseconds(1));
		}
	}
	const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
	MESSAGE(all, " forest cells with ", items, " trees and bushes in ", ms, " ms");
	CHECK(taken == all);
	CHECK(streamer.expired().empty());
	CHECK(items > 5000);
	streamer.update(x + 1e6, z, 1500.0);
	CHECK(int(streamer.expired().size()) == all);
}

TEST_CASE("forest: only what stands in a clearing goes") {
	const auto surface = forest_surface();
	const float reach = float(surface->size() * 0.5 / ForestCell::kSide);
	Rng rng(5);
	ForestCell cell;
	for (int i = 0; i < 3000 && cell.trees < 300; ++i) {
		cell = build_forest(*surface, { int(rng.range(-reach, reach)), int(rng.range(-reach, reach)) });
	}
	REQUIRE(cell.trees >= 300);
	const ForestCell before = cell;
	const double x0 = double(cell.key.x) * ForestCell::kSide, z0 = double(cell.key.z) * ForestCell::kSide;
	Clearing area{ x0 + 120.0, z0 + 130.0, 15.0, 60.0, 0.7 }; // long along (sin, cos) of its yaw
	REQUIRE(cell.clear(area));
	std::size_t kept = 0;
	int trees = 0;
	for (std::size_t i = 0; i < before.items.size(); ++i) {
		const TreeItem &t = before.items[i];
		const double dx = x0 + t.x - area.x, dz = z0 + t.z - area.z;
		const double along = dx * std::sin(0.7) + dz * std::cos(0.7), across = dx * std::cos(0.7) - dz * std::sin(0.7);
		if (std::fabs(along) <= 60.0 && std::fabs(across) <= 15.0) {
			continue;
		}
		REQUIRE(kept < cell.items.size());
		CHECK(cell.items[kept].x == t.x); // in the same order
		++kept;
		trees += int(i) < before.trees;
	}
	CHECK(kept == cell.items.size());
	CHECK(kept < before.items.size());
	CHECK(trees == cell.trees);
	CHECK_FALSE(cell.clear(area));
	area.x += 1000.0;
	CHECK_FALSE(cell.clear(area));
}
