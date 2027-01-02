#include "core/worldgen/forest.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr int kTreesAcross = 5;   // places tried along a block's side: one tree per 6.4 x 6.4 m at most
constexpr int kBushesAcross = 4;
constexpr int kUndergrowthAcross = 10; // in rainforest, on top of those
constexpr int kDeadAcross = 3;
constexpr int kStep = 8;          // metres between the points a block looks at the ground
constexpr int kPoints = kTreeBlock / kStep + 1;
constexpr std::uint32_t kSeedOffset = 900u;   // apart from grass, shrubs and stones (scatter.cpp)

struct Model {
	float lowest, highest; // metres tall
	float trunk;           // radius, as a share of the height
};
constexpr Model kModels[kTreeKinds] = {
	{ 8.0f, 19.0f, 0.016f },  // spruce
	{ 10.0f, 20.0f, 0.017f }, // pine
	{ 8.0f, 15.0f, 0.032f },  // oak
	{ 8.0f, 15.0f, 0.014f },  // birch
	{ 7.0f, 14.0f, 0.024f },  // maple
	{ 2.8f, 5.5f, 0.045f },   // gnarly
	{ 1.8f, 6.0f, 0.055f },   // cactus (kCacti)
	{ 0.8f, 2.1f, 0.0f },     // bush
	{ 0.6f, 1.6f, 0.0f },     // dry bush
	{ 5.0f, 10.0f, 0.022f },  // palm
	{ 15.0f, 30.0f, 0.017f }, // rainforest tree
	{ 1.1f, 2.4f, 0.0f },     // fern (its fronds reach about 0.6 of it up)
	{ 1.0f, 2.6f, 0.0f },     // broad-leaved bush of rainforest
	{ 3.0f, 6.5f, 0.028f },   // dead wood (kDead)
};
// Cacti of all shapes (TreeMeshes): columns with 0 to 5 arms, organ pipes, prickly pears, barrels.
constexpr Model kCacti[kTreeVariants[int(TreeKind::Cactus)]] = {
	{ 1.6f, 4.5f, 0.06f },
	{ 2.5f, 5.5f, 0.055f },
	{ 3.5f, 7.0f, 0.052f },
	{ 4.0f, 8.0f, 0.05f },
	{ 5.0f, 9.0f, 0.048f },
	{ 2.0f, 4.0f, 0.12f },
	{ 0.8f, 1.7f, 0.3f },
	{ 0.45f, 1.0f, 0.42f },
};
// Dead wood: nothing a vehicle couldn't drive round.
constexpr Model kDead[kTreeVariants[int(TreeKind::Dead)]] = {
	{ 3.0f, 6.5f, 0.028f }, // lying, so many metres long
	{ 2.5f, 6.0f, 0.03f },  // standing
	{ 1.4f, 2.8f, 0.0f },   // a branch
	{ 5.0f, 10.0f, 0.036f }, // an old log
	{ 0.5f, 1.0f, 0.36f },  // a stump
	{ 1.8f, 3.6f, 0.06f },  // a broken piece
	{ 5.0f, 9.0f, 0.03f },  // uprooted
};
const Model &model_of(TreeKind kind, int variant) {
	return kind == TreeKind::Cactus ? kCacti[variant] : kind == TreeKind::Dead ? kDead[variant] : kModels[int(kind)];
}

float noise_at(const WorldSurface &surface, std::uint32_t salt, double x, double z, double metres) {
	wrap_place(x, z, surface.size());
	return net_noise(std::uint32_t(surface.scatter_seed()) + kSeedOffset + salt, x / surface.size(), z / surface.size(), net_cells(surface.size() / metres));
}

float mix(float a, float b, float t) { return a + (b - a) * t; }
} // namespace

float trunk_radius(const TreeItem &tree) {
	return model_of(tree.kind, tree.variant).trunk * tree.height;
}

namespace {
// Ground more desert than this has nothing with leaves on it, but cacti (and palms at an oasis).
constexpr float kLeavesUpTo = 0.45f;

struct Cover {
	float trees = 0.0f;  // what forest_cover() gives
	float desert = 0.0f; // share of it that is cacti
};

Cover cover_at(const WorldSurface &surface, double x, double z, const SurfacePoint &p, float slope) {
	if (p.height < 3.0f || p.ice > 0.5f || p.water > p.height - 0.2f) {
		return {};
	}
	const float green = std::clamp(1.0f - p.desert - p.arctic, 0.0f, 1.0f);
	// The treeline: lower in the cold.
	const float line = mix(1250.0f, 650.0f, p.arctic);
	const float ground = smoothstep(4.0f, 9.0f, p.height) * (1.0f - smoothstep(0.05f, 0.5f, p.wet)) * (1.0f - smoothstep(line - 350.0f, line + 250.0f, p.height)) *
			(1.0f - 0.8f * p.rock) * (1.0f - p.cliff) * (1.0f - smoothstep(0.3f, 0.95f, slope));
	if (ground <= 0.0f) {
		return {};
	}
	const float wide = noise_at(surface, 0u, x, z, 3200.0);
	// Woods of a few kilometres more than ones of tens: the broadest noise counts least.
	const float n = 0.55f * wide + 0.6f * noise_at(surface, 1u, x, z, 760.0) + 0.3f * noise_at(surface, 2u, x, z, 210.0);
	const float mountains = smoothstep(0.1f, 0.38f, p.rugged);
	const float from = mix(0.42f, -0.1f, mountains);
	// No edge anywhere: from open land over single trees and loose groves into deep woods takes
	// kilometres.
	const float dense = smoothstep(from - 0.3f, from + 0.62f, n);
	// On plains half as many as in hills, apart from groves: small clumps of trees out in the open,
	// commoner in some stretches of country than in others.
	const float plains = 1.0f - mountains;
	const float grove = 0.4f * plains * smoothstep(0.56f, 0.76f, noise_at(surface, 8u, x, z, 170.0)) * smoothstep(-0.3f, 0.3f, noise_at(surface, 9u, x, z, 1400.0));
	// Room between the trees even in deep woods (0.7: a third fewer than they once had).
	const float woods = 0.7f * std::max(0.9f * dense * std::sqrt(dense) * (1.0f - 0.5f * plains), grove) * (0.75f + 0.25f * smoothstep(-0.3f, 0.3f, noise_at(surface, 3u, x, z, 75.0)));
	// Nothing with leaves grows out in a desert: the woods give out where it begins.
	// Out on open land only a tree here and there.
	const float lone = mix(0.005f, 0.0025f, plains);
	// Rainforest: thick everywhere, with a few lighter stretches. Where it meets other land the two give
	// way to each other, and thin out between them rather than both growing there. 0.69: the trees
	// about a fifth further apart than they once were (1 / 1.2^2), so that light gets between them.
	const float in_rainforest = smoothstep(0.05f, 0.95f, p.rainforest);
	const float rainforest = 0.69f * (0.62f + 0.38f * smoothstep(-0.45f, 0.2f, n));
	const float between = 1.0f - 0.82f * 4.0f * in_rainforest * (1.0f - in_rainforest);
	const float growth = std::max(mix(woods, rainforest, in_rainforest) * between, lone);
	const float wooded = (growth * green * green + std::max(0.6f * woods, 0.004f) * p.arctic) * (1.0f - smoothstep(kLeavesUpTo - 0.2f, kLeavesUpTo, p.desert));
	// Deserts: one or two to be seen, now and then a few together.
	const float dry = p.desert * (0.00022f + 0.0016f * smoothstep(0.3f, 0.65f, n));
	// Round an oasis few enough stand that it shows between them.
	const float all = (wooded + dry) * (1.0f - p.oasis) + 0.07f * p.oasis;
	// Among houses only a few are left in the gardens, more in the rainforest; none where something was built.
	const float room = (1.0f - mix(0.9f, 0.6f, in_rainforest) * p.settled) * (1.0f - smoothstep(0.0f, 0.3f, p.built));
	return { std::clamp(all * ground * room, 0.0f, 1.0f), dry / std::max(wooded + dry, 1e-6f) };
}
} // namespace

float forest_cover(const WorldSurface &surface, double x, double z, const SurfacePoint &p, float slope) {
	return cover_at(surface, x, z, p, slope).trees;
}

void build_trees(const WorldSurface &surface, std::int64_t block_x, std::int64_t block_z, float offset_x, float offset_z, std::vector<TreeItem> &out) {
	if (surface.highest(double(block_x) * kTreeBlock, double(block_z) * kTreeBlock, kTreeBlock) < 3.0f) {
		return;
	}
	// Past the edge of the map it is the same block as on it, perhaps turned half way round.
	const std::int64_t blocks = std::int64_t(surface.size()) / kTreeBlock; // even, see net_side()
	std::int64_t kx = block_x + blocks / 2;
	std::int64_t kz = block_z + blocks / 2;
	const bool turned = wrap_cell(kx, kz, blocks);
	const std::int64_t x0 = (kx - blocks / 2) * kTreeBlock;
	const std::int64_t z0 = (kz - blocks / 2) * kTreeBlock;
	const std::size_t before = out.size();
	SurfacePoint ground[kPoints * kPoints];
	surface.lattice(x0, z0, kStep, kPoints, kPoints, ground);
	float cover[kPoints * kPoints];
	float arid[kPoints * kPoints]; // share of them that grow in deserts
	float most = 0.0f;
	bool land = false;
	for (int j = 0; j < kPoints; ++j) {
		for (int i = 0; i < kPoints; ++i) {
			const int at = j * kPoints + i;
			const int right = j * kPoints + std::min(i + 1, kPoints - 1);
			const int left = j * kPoints + std::max(i - 1, 0);
			const int down = std::min(j + 1, kPoints - 1) * kPoints + i;
			const int top = std::max(j - 1, 0) * kPoints + i;
			const float sx = (ground[right].height - ground[left].height) / float((std::min(i + 1, kPoints - 1) - std::max(i - 1, 0)) * kStep);
			const float sz = (ground[down].height - ground[top].height) / float((std::min(j + 1, kPoints - 1) - std::max(j - 1, 0)) * kStep);
			const Cover here = cover_at(surface, double(x0 + i * kStep), double(z0 + j * kStep), ground[at], std::max(std::fabs(sx), std::fabs(sz)));
			cover[at] = here.trees;
			arid[at] = here.desert;
			most = std::max(most, cover[at]);
			land = land || ground[at].height > 3.0f;
		}
	}
	if (!land) {
		return;
	}
	Rng rng((std::uint64_t(std::uint32_t(kx)) << 32 | std::uint32_t(kz)) ^ surface.scatter_seed() ^ 0x7F4A7C159E3779B9ull);
	const double mx = double(x0) + kTreeBlock * 0.5;
	const double mz = double(z0) + kTreeBlock * 0.5;
	// Stands: stretches where one sort prevails.
	const float stand = noise_at(surface, 5u, mx, mz, 900.0);
	const float stand_kind = noise_at(surface, 6u, mx, mz, 500.0);
	const float thicket = smoothstep(0.0f, 0.4f, noise_at(surface, 7u, mx, mz, 130.0));

	// They stand on the ground's triangles: their corners, once there is a tree.
	constexpr int kCorners = kTreeBlock / kGroundCell + 1;
	SurfacePoint corners[kCorners * kCorners];
	bool known = false;
	const auto add = [&](TreeItem item) {
		if (!known) {
			known = true;
			surface.lattice(x0, z0, kGroundCell, kCorners, kCorners, corners);
		}
		const float gx = item.x / kGroundCell;
		const float gz = item.z / kGroundCell;
		const int cx = std::min(int(gx), kCorners - 2);
		const int cz = std::min(int(gz), kCorners - 2);
		const SurfacePoint *c = &corners[cz * kCorners + cx];
		SurfacePoint here = surface.sample(double(x0) + item.x, double(z0) + item.z);
		here.height = GroundSource::on_triangles({ c[0].height, c[1].height, c[kCorners].height, c[kCorners + 1].height }, gx - float(cx), gz - float(cz));
		item.y = here.height;
		item.arctic = here.arctic;
		item.desert = here.desert;
		item.damp = here.rainforest;
		if (here.height < 3.5f || here.water > here.height || here.wet > 0.5f || here.frozen > 0.0f || here.built > 0.0f) {
			return;
		}
		// Nor on a triangle of ground that dips into water at a corner: by a shore its slope may
		// lie under the water where the ground beneath, sampled finely, is just above it.
		for (const SurfacePoint *corner : { &c[0], &c[1], &c[kCorners], &c[kCorners + 1] }) {
			if (corner->water > corner->height - 0.05f) {
				return;
			}
		}
		if (turned) {
			item.x = float(kTreeBlock) - item.x;
			item.z = float(kTreeBlock) - item.z;
			item.yaw += 3.14159265f;
		}
		item.x += offset_x;
		item.z += offset_z;
		out.push_back(item);
	};
	float look = 0.0f; // which of its kind's models
	const auto place = [&](int across, int i, int j) {
		const float gap = float(kTreeBlock) / float(across);
		TreeItem item{};
		item.x = (float(i) + 0.5f + 0.82f * (rng.uniform() - 0.5f)) * gap;
		item.z = (float(j) + 0.5f + 0.82f * (rng.uniform() - 0.5f)) * gap;
		item.yaw = rng.uniform() * 6.2831853f;
		item.chance = rng.uniform();
		item.width = 0.85f + 0.35f * rng.uniform();
		look = rng.uniform();
		return item;
	};
	const auto near_point = [](const TreeItem &item) {
		return int(item.z / kStep + 0.5f) * kPoints + int(item.x / kStep + 0.5f);
	};
	const auto sized = [&look](TreeItem &item, float size) {
		const int models = kTreeVariants[int(item.kind)];
		item.variant = std::uint8_t(std::min(int(look * float(models)), models - 1));
		const Model &m = model_of(item.kind, item.variant);
		item.height = mix(m.lowest, m.highest, size);
	};

	for (int j = 0; j < kTreesAcross; ++j) {
		for (int i = 0; i < kTreesAcross; ++i) {
			TreeItem item = place(kTreesAcross, i, j);
			// The same numbers are drawn whatever comes of them, so neighbours never change each other.
			const float keep = rng.uniform();
			const float size = rng.uniform();
			const float sort = rng.uniform();
			const float odd = rng.uniform();
			if (most <= 0.0f) {
				continue;
			}
			const float gx = std::min(item.x / kStep, kPoints - 1.001f);
			const float gz = std::min(item.z / kStep, kPoints - 1.001f);
			const int cx = int(gx);
			const int cz = int(gz);
			const float *c = &cover[cz * kPoints + cx];
			const float density = mix(mix(c[0], c[1], gx - cx), mix(c[kPoints], c[kPoints + 1], gx - cx), gz - cz);
			if (keep >= density) {
				continue;
			}
			const SurfacePoint &p = ground[near_point(item)];
			if (p.oasis > 0.1f) {
				item.kind = odd < 0.75f ? TreeKind::Palm : TreeKind::Cactus;
			} else if (odd < arid[near_point(item)]) {
				item.kind = TreeKind::Cactus;
			} else if (p.desert > kLeavesUpTo) {
				continue;   // nothing with leaves in a desert, also where the woods' edge reaches into one
			} else if (p.arctic > 0.3f && odd < smoothstep(0.2f, 0.6f, p.arctic)) {
				item.kind = TreeKind::Spruce;
			} else if (odd < 0.98f * smoothstep(0.25f, 0.45f, p.rainforest)) {
				// Rainforest has its own trees, hardly any others, and they stop where it ends. Palms
				// along its shores and here and there among the tall trees.
				item.kind = (p.height < 14.0f && sort < 0.55f) || sort < 0.08f ? TreeKind::Palm : TreeKind::Rainforest;
			} else if (odd > 0.998f && density < 0.3f) {
				item.kind = TreeKind::Gnarly;   // now and then in the open
			} else {
				const float conifers = std::clamp(0.36f + 0.95f * stand + p.height / 1100.0f + p.arctic, 0.03f, 0.97f);
				const float aside = 2.0f * sort - 1.0f;
				const float which = stand_kind + 0.45f * aside * std::fabs(aside);   // mostly what the stand is
				if (odd < conifers) {
					item.kind = which < 0.12f ? TreeKind::Spruce : TreeKind::Pine;
				} else {
					item.kind = which < -0.1f ? TreeKind::Birch : which < 0.18f ? TreeKind::Oak : TreeKind::Maple;
				}
			}
			sized(item, size);
			// Higher up and in the far north they stay small.
			item.height *= 1.0f - 0.35f * smoothstep(500.0f, 1300.0f, p.height) - 0.25f * p.arctic;
			add(item);
		}
	}
	for (int j = 0; j < kBushesAcross; ++j) {
		for (int i = 0; i < kBushesAcross; ++i) {
			TreeItem item = place(kBushesAcross, i, j);
			const float keep = rng.uniform();
			const float size = rng.uniform();
			const float bare = rng.uniform();
			const int at = near_point(item);
			const SurfacePoint &p = ground[at];
			if (p.ice > 0.5f || p.height < 4.5f) {
				continue;
			}
			const int right = at + (at % kPoints < kPoints - 1 ? 1 : -1);
			const int down = at + (at / kPoints < kPoints - 1 ? kPoints : -kPoints);
			const float slope = std::max(std::fabs(ground[right].height - p.height), std::fabs(ground[down].height - p.height)) / kStep;
			const float green = std::clamp(1.0f - p.desert - p.arctic, 0.0f, 1.0f);
			const float edge = 4.0f * cover[at] * (1.0f - cover[at]);   // most of all along the edges of woods
			if (p.desert > kLeavesUpTo - 0.15f && p.oasis < 0.1f) {
				continue;   // no bushes in a desert
			}
			// Scrub out on the plains, undergrowth in the woods, the most in rainforest; few in the cold.
			const float woods = std::min(cover[at] * 2.5f, 1.0f);
			const float plains = (1.0f - smoothstep(0.1f, 0.38f, p.rugged)) * (1.0f - woods);
			const float density = (1.0f - p.wet) * (green * (0.05f + 0.22f * thicket + 0.2f * edge + 0.07f * plains + 0.06f * woods) + 0.015f * p.arctic + 0.04f * p.oasis + 0.45f * p.rainforest) *
					(1.0f - p.rock) * (1.0f - p.cliff) * (1.0f - smoothstep(0.35f, 0.8f, slope)) * (1.0f - smoothstep(1100.0f, 1600.0f, p.height));
			if (keep >= density) {
				continue;
			}
			// Ferns among the bushes: a few in the open, more in the woods, a little over half in rainforest.
			const float ferns = std::min(0.04f + 0.12f * woods * green + 0.5f * p.rainforest, 0.58f);
			const float which = bare * 7.31f - std::floor(bare * 7.31f);   // its own draw, from the same number
			item.kind = bare > green * 0.95f ? TreeKind::DryBush : which < ferns ? TreeKind::Fern : TreeKind::Bush;   // in the cold: no leaves
			sized(item, size * size);
			// Small scrub out on the plains, full bushes in the woods.
			if (item.kind == TreeKind::Bush) {
				item.height *= mix(1.0f, 0.62f, plains) * mix(1.0f, 1.2f, woods * (1.0f - p.rainforest));
			}
			add(item);
		}
	}

	// What follows draws from numbers of its own, so the trees and bushes above are as they were before
	// it was there.
	rng = Rng((std::uint64_t(std::uint32_t(kx)) << 32 | std::uint32_t(kz)) ^ surface.scatter_seed() ^ 0x3AC5D1B74E8F9627ull);
	const auto slope_at = [&](int at) {
		const int right = at + (at % kPoints < kPoints - 1 ? 1 : -1);
		const int down = at + (at / kPoints < kPoints - 1 ? kPoints : -kPoints);
		return std::max(std::fabs(ground[right].height - ground[at].height), std::fabs(ground[down].height - ground[at].height)) / kStep;
	};
	// Nothing else stands within `room` metres. (Places on the block, before add() turns them.)
	const auto free = [&](const TreeItem &item, float room) {
		const float x = turned ? float(kTreeBlock) - item.x : item.x;
		const float z = turned ? float(kTreeBlock) - item.z : item.z;
		return std::none_of(out.begin() + std::ptrdiff_t(before), out.end(), [&](const TreeItem &o) {
			const float dx = o.x - offset_x - x, dz = o.z - offset_z - z;
			return dx * dx + dz * dz < room * room;
		});
	};
	// No trunk stands where a log would lie (as `free`, along all of it).
	const auto fits = [&](const TreeItem &log) {
		const float x = turned ? float(kTreeBlock) - log.x : log.x;
		const float z = turned ? float(kTreeBlock) - log.z : log.z;
		const float ax = std::cos(log.yaw), az = -std::sin(log.yaw);
		const float thick = trunk_radius(log);
		return std::none_of(out.begin() + std::ptrdiff_t(before), out.end(), [&](const TreeItem &o) {
			const float dx = o.x - offset_x - x, dz = o.z - offset_z - z;
			const float beyond = std::max(std::fabs(dx * ax + dz * az) - 0.5f * log.height, 0.0f);
			const float aside = dx * az - dz * ax;
			const float room = trunk_radius(o) + thick + 0.15f;
			return trunk_radius(o) > 0.0f && beyond * beyond + aside * aside < room * room;
		});
	};
	// Dead wood: a fair amount of it in the woods, all over the place in rainforest.
	for (int j = 0; j < kDeadAcross; ++j) {
		for (int i = 0; i < kDeadAcross; ++i) {
			TreeItem item = place(kDeadAcross, i, j);
			const float keep = rng.uniform();
			const float size = rng.uniform();
			const int at = near_point(item);
			const SurfacePoint &p = ground[at];
			const float woods = smoothstep(0.12f, 0.45f, cover[at]) * (1.0f - arid[at]);
			if (keep >= woods * mix(0.17f, 0.66f, p.rainforest) || slope_at(at) > 0.32f || p.height < 4.5f || p.desert > 0.2f || !free(item, 1.6f)) {
				continue;
			}
			item.kind = TreeKind::Dead;
			// Three in five of them trunks that lie there.
			const int sort = look < 0.26f ? kFallenTrunk : look < 0.38f ? kOldLog : look < 0.52f ? kBrokenLog : look < 0.62f ? kUprooted
					: look < 0.75f ? kStump : look < 0.86f ? kStandingTrunk : kFallenBranch;
			look = (float(sort) + 0.5f) / float(kTreeVariants[int(TreeKind::Dead)]);
			sized(item, size);
			if (is_log(item.kind, item.variant)) { // it lies between the trees, whichever way it fits
				item.height *= 1.0f + 0.7f * p.rainforest; // from trees as tall as those there
				int turns = 0;
				for (; turns < 8 && !fits(item); ++turns) {
					item.yaw += 0.3926991f;
				}
				if (turns == 8) {
					continue;
				}
			}
			if (sort != kStandingTrunk && sort != kStump) { // lies on the slope there is
				const double x = double(x0) + item.x, z = double(z0) + item.z;
				const double ex = std::cos(item.yaw) * item.height * 0.4, ez = -std::sin(item.yaw) * item.height * 0.4;
				item.tilt = std::atan2(surface.height(x + ex, z + ez) - surface.height(x - ex, z - ez), item.height * 0.8f);
			}
			add(item);
		}
	}
	// Rainforest: a thick undergrowth of ferns and broad-leaved bushes, small ones and tall ones, close
	// together but none on top of another.
	for (int j = 0; j < kUndergrowthAcross; ++j) {
		for (int i = 0; i < kUndergrowthAcross; ++i) {
			TreeItem item = place(kUndergrowthAcross, i, j);
			const float keep = rng.uniform();
			const float size = rng.uniform();
			const float sort = rng.uniform();
			const int at = near_point(item);
			const SurfacePoint &p = ground[at];
			if (keep >= 0.86f * smoothstep(0.15f, 0.7f, p.rainforest) * (1.0f - p.wet) * (1.0f - p.rock) * (1.0f - p.cliff) || p.height < 4.5f || slope_at(at) > 0.75f || !free(item, 0.9f)) {
				continue;
			}
			item.kind = sort < 0.62f ? TreeKind::Fern : TreeKind::Jungle;
			item.under = true;
			sized(item, size * size);
			if (item.kind == TreeKind::Fern) { // from knee-high ones to some taller than a man
				item.height *= mix(0.5f, 1.35f, size);
			}
			add(item);
		}
	}
}

bool Clearing::holds(double px, double pz) const {
	const double dx = px - x, dz = pz - z;
	const double c = std::cos(yaw), s = std::sin(yaw);
	return std::fabs(dx * c - dz * s) <= half_x && std::fabs(dx * s + dz * c) <= half_z;
}

double Clearing::radius() const { return std::hypot(half_x, half_z); }

bool ForestCell::clear(const Clearing &area) {
	const double x0 = double(key.x) * kSide, z0 = double(key.z) * kSide;
	if (area.x + area.radius() < x0 || area.x - area.radius() > x0 + kSide || area.z + area.radius() < z0 || area.z - area.radius() > z0 + kSide) {
		return false;
	}
	const auto stands_in = [&](const TreeItem &tree) { return area.holds(x0 + double(tree.x), z0 + double(tree.z)); };
	const std::size_t before = items.size();
	sparse -= int(std::count_if(items.begin(), items.begin() + sparse, stands_in));
	trees -= int(std::count_if(items.begin(), items.begin() + trees, stands_in));
	items.erase(std::remove_if(items.begin(), items.end(), stands_in), items.end());
	return items.size() != before;
}

ForestCell build_forest(const WorldSurface &surface, const ScatterKey &key) {
	constexpr int kBlocks = ForestCell::kSide / kTreeBlock;
	ForestCell cell;
	cell.key = key;
	if (surface.highest(double(key.x) * ForestCell::kSide, double(key.z) * ForestCell::kSide, ForestCell::kSide) < 3.0f) {
		return cell; // open sea
	}
	for (int j = 0; j < kBlocks; ++j) {
		for (int i = 0; i < kBlocks; ++i) {
			build_trees(surface, std::int64_t(key.x) * kBlocks + i, std::int64_t(key.z) * kBlocks + j, float(i * kTreeBlock), float(j * kTreeBlock), cell.items);
		}
	}
	// Only the order of drawing: any shuffle will do.
	Rng rng(std::uint64_t(ScatterKeyHash()(key)));
	for (std::size_t i = cell.items.size(); i > 1; --i) {
		std::swap(cell.items[i - 1], cell.items[std::size_t(rng.next() % i)]);
	}
	const auto bushes = std::stable_partition(cell.items.begin(), cell.items.end(), [](const TreeItem &t) { return !is_bush(t.kind); });
	cell.trees = int(bushes - cell.items.begin());
	const auto under = std::stable_partition(bushes, cell.items.end(), [](const TreeItem &t) { return !t.under; });
	cell.sparse = int(under - cell.items.begin());
	for (std::size_t i = 0; i < cell.items.size(); ++i) {
		const TreeItem &t = cell.items[i];
		cell.lowest = i == 0 ? t.y : std::min(cell.lowest, t.y);
		cell.highest = i == 0 ? t.y + t.height * 1.2f : std::max(cell.highest, t.y + t.height * 1.2f);
	}
	cell.items.shrink_to_fit();
	return cell;
}

ForestStreamer::ForestStreamer(std::shared_ptr<const WorldSurface> surface, int threads) :
		m_surface(std::move(surface)), m_queue(threads, [this](const ScatterKey &key) { return build_forest(*m_surface, key); }) {}

double ForestStreamer::away(const ScatterKey &key) const {
	constexpr double kSide = ForestCell::kSide;
	const double dx = std::max({ key.x * kSide - m_x, m_x - (key.x + 1) * kSide, 0.0 });
	const double dz = std::max({ key.z * kSide - m_z, m_z - (key.z + 1) * kSide, 0.0 });
	return std::sqrt(dx * dx + dz * dz);
}

void ForestStreamer::update(double x, double z, double reach) {
	// Cells are large: nothing changes for the first metres.
	if (reach == m_reach && std::fabs(x - m_x) < 32.0 && std::fabs(z - m_z) < 32.0) {
		return;
	}
	m_x = x;
	m_z = z;
	m_reach = reach;
	constexpr double kSide = ForestCell::kSide;
	std::vector<std::pair<double, ScatterKey>> wanted;
	if (reach > 0.0) {
		for (int cz = int(std::floor((z - reach) / kSide)); cz <= int(std::floor((z + reach) / kSide)); ++cz) {
			for (int cx = int(std::floor((x - reach) / kSide)); cx <= int(std::floor((x + reach) / kSide)); ++cx) {
				const ScatterKey key{ cx, cz };
				const double distance = away(key);
				if (distance <= reach && !m_cells.try_emplace(key, false).first->second) {
					wanted.push_back({ distance, key });
				}
			}
		}
	}
	std::sort(wanted.begin(), wanted.end(), [](const auto &a, const auto &b) { return a.first > b.first; });   // nearest last: taken first
	std::vector<ScatterKey> keys;
	keys.reserve(wanted.size());
	for (const auto &w : wanted) {
		keys.push_back(w.second);
	}
	m_queue.request(std::move(keys));
}

bool ForestStreamer::take(ForestCell &out) {
	while (m_queue.take(out)) {
		const auto found = m_cells.find(out.key);
		if (found != m_cells.end()) { // else: no longer wanted
			found->second = true;
			return true;
		}
	}
	return false;
}

std::vector<ScatterKey> ForestStreamer::expired() {
	std::vector<ScatterKey> out;
	for (auto it = m_cells.begin(); it != m_cells.end();) {
		if (away(it->first) > m_reach + ForestCell::kSide) {
			if (it->second) {
				out.push_back(it->first);
			}
			it = m_cells.erase(it);
		} else {
			++it;
		}
	}
	return out;
}

int ForestStreamer::missing(double distance) const {
	int count = 0;
	for (const auto &entry : m_cells) {
		count += !entry.second && away(entry.first) <= std::min(distance, m_reach);
	}
	return count;
}

} // namespace unp::worldgen
