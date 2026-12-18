#include "core/worldgen/forest.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr int kTreesAcross = 5;   // places tried along a block's side: one tree per 6.4 x 6.4 m at most
constexpr int kBushesAcross = 4;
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
	{ 1.8f, 6.0f, 0.055f },   // cactus
	{ 0.8f, 2.1f, 0.0f },     // bush
	{ 0.6f, 1.6f, 0.0f },     // dry bush
	{ 5.0f, 10.0f, 0.022f },  // palm
};

float noise_at(const WorldSurface &surface, std::uint32_t salt, double x, double z, double metres) {
	wrap_place(x, z, surface.size());
	return net_noise(std::uint32_t(surface.scatter_seed()) + kSeedOffset + salt, x / surface.size(), z / surface.size(), net_cells(surface.size() / metres));
}

float mix(float a, float b, float t) { return a + (b - a) * t; }
} // namespace

float trunk_radius(const TreeItem &tree) {
	return kModels[int(tree.kind)].trunk * tree.height;
}

float forest_cover(const WorldSurface &surface, double x, double z, const SurfacePoint &p, float slope) {
	if (p.height < 3.0f || p.ice > 0.5f || p.water > p.height - 0.2f) {
		return 0.0f;
	}
	const float green = std::clamp(1.0f - p.desert - p.arctic, 0.0f, 1.0f);
	// The treeline: lower in the cold.
	const float line = mix(1250.0f, 650.0f, p.arctic);
	const float ground = smoothstep(4.0f, 9.0f, p.height) * (1.0f - smoothstep(0.05f, 0.5f, p.wet)) * (1.0f - smoothstep(line - 350.0f, line + 250.0f, p.height)) *
			(1.0f - 0.8f * p.rock) * (1.0f - p.cliff) * (1.0f - smoothstep(0.3f, 0.95f, slope));
	if (ground <= 0.0f) {
		return 0.0f;
	}
	const float wide = noise_at(surface, 0u, x, z, 3200.0);
	const float n = 0.75f * wide + 0.5f * noise_at(surface, 1u, x, z, 760.0) + 0.25f * noise_at(surface, 2u, x, z, 210.0);
	const float mountains = smoothstep(0.1f, 0.38f, p.rugged);
	const float from = mix(0.26f, -0.22f, mountains);
	const float woods = smoothstep(from, from + 0.26f, n);
	const float wooded = std::max(woods, 0.018f) * green + std::max(0.62f * woods, 0.01f) * p.arctic;
	// Deserts never have woods, only scattered stands.
	const float dry = p.desert * (0.012f + 0.05f * smoothstep(0.0f, 0.5f, n));
	return std::clamp((wooded + dry + 0.4f * p.oasis) * ground, 0.0f, 1.0f);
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
	SurfacePoint ground[kPoints * kPoints];
	surface.lattice(x0, z0, kStep, kPoints, kPoints, ground);
	float cover[kPoints * kPoints];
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
			cover[at] = forest_cover(surface, double(x0 + i * kStep), double(z0 + j * kStep), ground[at], std::max(std::fabs(sx), std::fabs(sz)));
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

	const auto add = [&](TreeItem item) {
		const SurfacePoint here = surface.sample(double(x0) + item.x, double(z0) + item.z);
		item.y = here.height;
		item.arctic = here.arctic;
		item.desert = here.desert;
		if (here.height < 3.5f || here.water > here.height || here.wet > 0.5f || here.frozen > 0.0f) {
			return;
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
	const auto place = [&](int across, int i, int j) {
		const float gap = float(kTreeBlock) / float(across);
		TreeItem item{};
		item.x = (float(i) + 0.5f + 0.82f * (rng.uniform() - 0.5f)) * gap;
		item.z = (float(j) + 0.5f + 0.82f * (rng.uniform() - 0.5f)) * gap;
		item.yaw = rng.uniform() * 6.2831853f;
		item.chance = rng.uniform();
		item.width = 0.85f + 0.35f * rng.uniform();
		item.variant = std::uint8_t(rng.uniform() < 0.5f ? 0 : 1);
		return item;
	};
	const auto near_point = [](const TreeItem &item) {
		return int(item.z / kStep + 0.5f) * kPoints + int(item.x / kStep + 0.5f);
	};
	const auto sized = [](TreeItem &item, float size) {
		const Model &m = kModels[int(item.kind)];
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
			} else if (p.desert > 0.2f && odd < smoothstep(0.2f, 0.7f, p.desert)) {
				item.kind = sort < 0.6f && p.desert > 0.5f ? TreeKind::Cactus : TreeKind::Gnarly;
			} else if (p.arctic > 0.3f && odd < smoothstep(0.2f, 0.6f, p.arctic)) {
				item.kind = TreeKind::Spruce;
			} else if (odd > 0.97f && density < 0.3f) {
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
			const float density = (1.0f - p.wet) * (green * (0.05f + 0.3f * thicket + 0.25f * edge) + 0.05f * p.arctic + 0.07f * p.desert) *
					(1.0f - p.rock) * (1.0f - p.cliff) * (1.0f - smoothstep(0.35f, 0.8f, slope)) * (1.0f - smoothstep(1100.0f, 1600.0f, p.height));
			if (keep >= density) {
				continue;
			}
			item.kind = bare > green * 0.95f ? TreeKind::DryBush : TreeKind::Bush;   // in the cold and in deserts: no leaves
			sized(item, size * size);
			add(item);
		}
	}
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

// ------------------------------------------------------------------ leaves

namespace {
struct Leaf {
	float x, y, dir_x, dir_y, length, width, shade;
	bool needle;
};

// Brightness of the leaf where it covers the point, or a negative number.
float leaf_at(const Leaf &leaf, float x, float y) {
	const float dx = x - leaf.x;
	const float dy = y - leaf.y;
	const float along = (dx * leaf.dir_x + dy * leaf.dir_y) / leaf.length;
	if (along < 0.0f || along > 1.0f) {
		return -1.0f;
	}
	const float across = (dy * leaf.dir_x - dx * leaf.dir_y) / leaf.width;
	const float outline = leaf.needle ? 1.0f - along * 0.7f : 4.0f * along * (1.0f - along) * (1.15f - 0.3f * along);
	if (std::fabs(across) > outline) {
		return -1.0f;
	}
	const float rib = leaf.needle ? 1.0f : 0.82f + 0.18f * std::min(1.0f, std::fabs(across) * 6.0f);
	return leaf.shade * rib * (across > 0.0f ? 1.0f : 0.9f);
}
} // namespace

std::vector<std::uint8_t> leaf_picture(LeafPicture which, int side) {
	Rng rng(0x1EAFull + std::uint64_t(which));
	std::vector<Leaf> leaves;
	const auto add = [&](float x, float y, float angle, float length, float width, bool needle) {
		leaves.push_back({ x, y, std::cos(angle), std::sin(angle), length, width, rng.range(0.4f, 1.0f), needle });
	};
	switch (which) {
		case LeafPicture::Broad:   // a twig's end with leaves all over
		case LeafPicture::Small: {
			// Twigs of different lengths from the middle, leaves on both sides of each, so that the
			// outline is ragged.
			const bool small = which == LeafPicture::Small;
			const int twigs = small ? 10 : 9;
			for (int twig = 0; twig < twigs; ++twig) {
				const float a = (float(twig) + rng.range(-0.35f, 0.35f)) * 6.2831853f / float(twigs);
				const float reach = rng.range(0.2f, 0.4f);
				const int count = int(reach * (small ? 75.0f : 56.0f));
				for (int i = 0; i < count; ++i) {
					const float t = (float(i) + rng.uniform()) / float(count);
					const float r = reach * t;
					const float bend = a + 0.5f * t * (twig % 2 ? 1.0f : -1.0f);
					const float length = (small ? rng.range(0.065f, 0.095f) : rng.range(0.09f, 0.135f)) * (1.1f - 0.35f * t);
					add(0.5f + r * std::cos(bend), 0.5f + r * std::sin(bend), bend + (i % 2 ? 1.0f : -1.0f) * rng.range(0.4f, 1.15f), length, length * (small ? 0.36f : 0.3f), false);
				}
			}
			break;
		}
		case LeafPicture::Needles:   // tufts: needles all round a few points
			for (int tuft = 0; tuft < 11; ++tuft) {
				const float a = rng.uniform() * 6.2831853f;
				const float r = tuft == 0 ? 0.0f : 0.3f * std::sqrt(rng.uniform());
				const float x = 0.5f + r * std::cos(a);
				const float y = 0.5f + r * std::sin(a);
				for (int i = 0; i < 40; ++i) {
					add(x, y, rng.uniform() * 6.2831853f, rng.range(0.12f, 0.2f), 0.0065f, true);
				}
			}
			break;
		default:   // a branch of a spruce along +x: side twigs, each thick with needles
			for (int i = 0; i < 30; ++i) {
				const float t = float(i) / 30.0f;
				const float out = 0.46f * (1.0f - 0.8f * t) * (0.75f + 0.25f * rng.uniform());
				for (const float way : { -1.0f, 1.0f }) {
					const float angle = way * rng.range(0.75f, 1.0f);
					const float x = t * 0.94f;
					const int needles = 4 + int(out * 42.0f);
					for (int n = 0; n < needles; ++n) {
						const float s = out * float(n) / float(needles);
						add(x + s * std::cos(angle), 0.5f + s * std::sin(angle), angle + (n % 2 ? 0.55f : -0.55f), rng.range(0.04f, 0.06f), 0.0075f, true);
					}
				}
			}
			break;
	}
	std::vector<float> light(std::size_t(side) * side, -1.0f);
	for (const Leaf &leaf : leaves) {   // later ones lie on top
		const float reach = leaf.length + leaf.width;
		const int x0 = std::max(0, int((leaf.x - reach) * side));
		const int x1 = std::min(side - 1, int((leaf.x + reach) * side));
		const int y0 = std::max(0, int((leaf.y - reach) * side));
		const int y1 = std::min(side - 1, int((leaf.y + reach) * side));
		for (int y = y0; y <= y1; ++y) {
			for (int x = x0; x <= x1; ++x) {
				const float v = leaf_at(leaf, (x + 0.5f) / side, (y + 0.5f) / side);
				if (v >= 0.0f) {
					light[std::size_t(y) * side + x] = v;
				}
			}
		}
	}
	std::vector<std::uint8_t> out(light.size() * 2);
	for (std::size_t i = 0; i < light.size(); ++i) {
		out[i * 2] = std::uint8_t((light[i] < 0.0f ? 0.75f : light[i]) * 255.0f);   // no dark fringe in the mipmaps
		out[i * 2 + 1] = light[i] < 0.0f ? 0 : 255;
	}
	return out;
}

} // namespace unp::worldgen
