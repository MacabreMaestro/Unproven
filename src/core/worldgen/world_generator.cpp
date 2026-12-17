// Generates a world map from its settings: land first, then biomes, then ruggedness. Heights
// follow from those (relief.cpp). Only Rng and the hash noise are used, so a seed always gives
// the same world.

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/relief.h"
#include "core/worldgen/world_map.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

constexpr float kPi = 3.14159265358979f;

// A round, smooth bump in map units (0..1). Fields combine bumps with a smooth union
// (1 - (1 - a)(1 - b)), so overlapping lobes merge into one landmass without seams.
struct Bump {
	float x = 0.0f;
	float y = 0.0f;
	float radius = 0.0f;
	float peak = 1.0f;
};

void splat(std::vector<float> &field, int res, const Bump &b) {
	const float cx = b.x * float(res);
	const float cy = b.y * float(res);
	const float r = std::max(b.radius * float(res), 0.5f);
	const int x0 = std::max(0, int(std::floor(cx - r)));
	const int x1 = std::min(res - 1, int(std::ceil(cx + r)));
	const int y0 = std::max(0, int(std::floor(cy - r)));
	const int y1 = std::min(res - 1, int(std::ceil(cy + r)));
	for (int y = y0; y <= y1; ++y) {
		for (int x = x0; x <= x1; ++x) {
			const float dx = (float(x) + 0.5f - cx) / r;
			const float dy = (float(y) + 0.5f - cy) / r;
			const float d2 = dx * dx + dy * dy;
			if (d2 >= 1.0f) {
				continue;
			}
			const float f = (1.0f - d2) * (1.0f - d2) * b.peak;
			float &v = field[std::size_t(y) * res + x];
			v = 1.0f - (1.0f - v) * (1.0f - f);
		}
	}
}

struct Continent {
	float x = 0.5f;
	float y = 0.5f;
	float radius = 0.1f;
	float weight = 1.0f;
	float angle = 0.0f;     // direction the continent's spine grows in
	int group = 0;          // continents of one group may grow into each other
};

struct Lobe {
	Bump bump;
	int group = 0;
};

// The value below which `fraction` of `values` lie.
float quantile(std::vector<float> values, float fraction) {
	const std::size_t i = std::min(values.size() - 1, std::size_t(std::max(0.0f, fraction) * float(values.size())));
	std::nth_element(values.begin(), values.begin() + std::ptrdiff_t(i), values.end());
	return values[i];
}

// 1. Continents: where land wants to be, 0..1.
std::vector<float> continent_field(const WorldMapSettings &s, Rng &rng, std::vector<Continent> &continents) {
	const int res = s.resolution;
	const int count = s.continent_count > 0 ? s.continent_count : automatic_continent_count(s.seed, s.size_km);
	const float land = 1.0f - s.water_fraction;

	continents.resize(std::size_t(count));
	float total_weight = 0.0f;
	for (Continent &c : continents) {
		c.weight = rng.range(0.6f, 1.4f);
		total_weight += c.weight;
	}
	for (Continent &c : continents) {
		c.radius = std::sqrt(land * 0.88f * c.weight / total_weight / kPi);
	}
	std::sort(continents.begin(), continents.end(),
			[](const Continent &a, const Continent &b) { return a.radius > b.radius; });

	// Positions: oceans separate most continents (closer together if they don't fit), but some
	// are placed against an earlier one and merge with it.
	for (std::size_t i = 0; i < continents.size(); ++i) {
		Continent &c = continents[i];
		c.group = int(i);
		const Continent *partner = nullptr;
		if (i > 0 && rng.uniform() < 0.3f) {
			partner = &continents[std::size_t(rng.range_int(0, int(i) - 1))];
			c.group = partner->group;
		}
		float separation = 1.3f;
		const float margin = std::min(0.45f, c.radius * 0.75f + 0.07f);
		for (int attempt = 0; attempt < 600; ++attempt) {
			if (attempt > 0 && attempt % 150 == 0) {
				separation *= 0.8f;
			}
			if (partner) {
				const float a = rng.range(0.0f, 2.0f * kPi);
				const float d = (c.radius + partner->radius) * rng.range(0.8f, 1.0f);
				c.x = std::clamp(partner->x + std::cos(a) * d, margin, 1.0f - margin);
				c.y = std::clamp(partner->y + std::sin(a) * d, margin, 1.0f - margin);
			} else {
				c.x = rng.range(margin, 1.0f - margin);
				c.y = rng.range(margin, 1.0f - margin);
			}
			bool clear = true;
			for (std::size_t j = 0; j < i && clear; ++j) {
				const float d = std::hypot(c.x - continents[j].x, c.y - continents[j].y);
				clear = d >= (c.radius + continents[j].radius) * (continents[j].group == c.group ? 0.7f : separation);
			}
			if (clear) {
				break;
			}
		}
		c.angle = rng.range(0.0f, 2.0f * kPi);
	}

	// Each continent is a chain of overlapping lobes: a winding "spine" grown from both ends of
	// a core lobe, plus a side branch or two. That gives irregular landmasses with peninsulas
	// and gulfs. A bump only rises above sea level over roughly a third of its disc, so lobes
	// are drawn larger than the continent's nominal radius.
	constexpr float kLobeScale = 1.7f;
	std::vector<float> field(std::size_t(res) * res, 0.0f);
	// Cores first, so spines can steer around continents that haven't grown yet.
	std::vector<Lobe> lobes;
	for (const Continent &c : continents) {
		lobes.push_back({ { c.x, c.y, c.radius * kLobeScale * rng.range(0.6f, 0.75f), 1.0f }, c.group });
	}
	for (std::size_t ci = 0; ci < continents.size(); ++ci) {
		const Continent &c = continents[ci];
		const Bump core = lobes[ci].bump;
		std::vector<Bump> chain{ core };
		const auto clear = [&](const Bump &b) {
			if (b.x < 0.12f || b.y < 0.12f || b.x > 0.88f || b.y > 0.88f) {
				return false;
			}
			for (const Lobe &o : lobes) {
				if (o.group != c.group && std::hypot(b.x - o.bump.x, b.y - o.bump.y) < (b.radius + o.bump.radius) * 0.95f) {
					return false;
				}
			}
			return true;
		};
		const auto grow = [&](Bump from, float heading, int steps) {
			for (int k = 0; k < steps; ++k) {
				const float radius = c.radius * kLobeScale * rng.range(0.35f, 0.55f);
				const float step = 0.55f * std::min(from.radius, radius) + 0.25f * std::max(from.radius, radius);
				bool placed = false;
				for (int attempt = 0; attempt < 6 && !placed; ++attempt) {
					const float h = heading + (attempt < 3 ? rng.range(-0.7f, 0.7f) : rng.range(-kPi, kPi));
					const Bump next{ from.x + std::cos(h) * step, from.y + std::sin(h) * step, radius, 1.0f };
					if (clear(next)) {
						chain.push_back(next);
						from = next;
						heading = h;
						placed = true;
					}
				}
				if (!placed) {
					return; // boxed in: this arm ends here
				}
			}
		};
		const int length = rng.range_int(2, 5);
		grow(core, c.angle, (length + 1) / 2);
		grow(core, c.angle + kPi, length / 2);
		const int branches = rng.range_int(0, 2);
		for (int b = 0; b < branches; ++b) {
			grow(chain[std::size_t(rng.range_int(0, int(chain.size()) - 1))], rng.range(0.0f, 2.0f * kPi), rng.range_int(1, 2));
		}
		for (std::size_t k = 1; k < chain.size(); ++k) {
			lobes.push_back({ chain[k], c.group }); // later continents keep clear of this one
		}
		for (const Bump &lobe : chain) {
			splat(field, res, lobe);
		}
	}
	return field;
}

// 2. Islands: clusters and arcs just off the coasts, plus the odd chain in the open ocean.
std::vector<float> island_field(const WorldMapSettings &s, Rng &rng, const std::vector<Continent> &continents) {
	const int res = s.resolution;
	std::vector<float> islands(std::size_t(res) * res, 0.0f);
	const float max_island = 0.28f * std::sqrt(s.size_km) / s.size_km; // radius in map widths
	const auto island_radius = [&]() {
		const float u = rng.uniform();
		return max_island * (0.4f + 0.75f * u * u); // mostly small, a few medium
	};
	if (s.island_amount > 0.0f) {
		for (const Continent &c : continents) {
			const int clusters = int(std::lround(rng.range(0.5f, 2.5f) * s.island_amount));
			for (int k = 0; k < clusters; ++k) {
				const float phi = rng.range(0.0f, 2.0f * kPi);
				const float dist = c.radius * rng.range(1.05f, 1.6f);
				const float cx = c.x + std::cos(phi) * dist;
				const float cy = c.y + std::sin(phi) * dist;
				const float arc = c.radius * rng.range(0.25f, 0.7f);
				const float tangent = phi + 0.5f * kPi;
				const int n = rng.range_int(3, 9);
				for (int i = 0; i < n; ++i) {
					const float along = rng.range(-1.0f, 1.0f) * arc;
					const float across = rng.range(-0.25f, 0.25f) * arc;
					splat(islands, res, { cx + std::cos(tangent) * along + std::cos(phi) * across,
										cy + std::sin(tangent) * along + std::sin(phi) * across,
										island_radius(), rng.range(0.75f, 1.0f) });
				}
			}
		}
		const int chains = rng.range_int(0, 2);
		for (int k = 0; k < chains; ++k) {
			float x = rng.range(0.1f, 0.9f);
			float y = rng.range(0.1f, 0.9f);
			const float dir = rng.range(0.0f, 2.0f * kPi);
			const int n = rng.range_int(3, 6);
			for (int i = 0; i < n; ++i) {
				splat(islands, res, { x, y, max_island * rng.range(0.15f, 0.5f), rng.range(0.8f, 1.0f) });
				x += std::cos(dir) * max_island * 3.0f;
				y += std::sin(dir) * max_island * 3.0f;
			}
		}
	}
	return islands;
}

// 3. The coastline: warped continents and islands plus fractal detail, cut at the sea level
//    that leaves the wanted share of water.
void make_shape(WorldMap &map, Rng &rng) {
	const WorldMapSettings &s = map.settings();
	const int res = s.resolution;
	std::vector<Continent> continents;
	const std::vector<float> base = continent_field(s, rng, continents);
	const std::vector<float> islands = island_field(s, rng, continents);
	const std::uint32_t warp_seed = rng.next_u32();
	const std::uint32_t detail_seed = rng.next_u32();
	const std::uint32_t crag_seed = rng.next_u32();
	std::vector<float> raw(std::size_t(res) * res);
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			const float v = (float(y) + 0.5f) / float(res);
			for (int x = 0; x < res; ++x) {
				const float u = (float(x) + 0.5f) / float(res);
				// The warp bends whole coastlines, so lobes never show as circles.
				const float wx = gradient_fbm(warp_seed, u * 3.0f, v * 3.0f, 3) * 0.14f;
				const float wy = gradient_fbm(warp_seed ^ 0x68E31DA4u, u * 3.0f + 5.2f, v * 3.0f + 1.3f, 3) * 0.14f;
				const float b = sample_field(base, res, u + wx, v + wy);
				const float i = sample_field(islands, res,
						u + wx * 0.12f + gradient_fbm(warp_seed ^ 0x7F4A7C15u, u * 30.0f, v * 30.0f, 2) * 0.012f,
						v + wy * 0.12f + gradient_fbm(warp_seed ^ 0x94D049BBu, u * 30.0f, v * 30.0f, 2) * 0.012f);
				const float l = 1.0f - (1.0f - b) * (1.0f - i);
				// Bays and peninsulas: strong near and on land, faint in open ocean, and tapering
				// inland so continents don't fill with holes. Few octaves keep coasts smooth.
				const float d = gradient_fbm(detail_seed, u * 5.0f, v * 5.0f, 5, 0.52f);
				// Land fades out toward the map edge: open ocean rings every map (with the
				// shores it wears back, a little over a fifth of the map).
				const float edge = std::min(std::min(u, 1.0f - u), std::min(v, 1.0f - v));
				const float inside = smoothstep(WorldMap::kOceanMargin, 0.1f, edge + d * 0.02f);
				float value = (l + d * (0.05f + 3.5f * l * (1.0f - 0.7f * l))) * inside - (1.0f - inside) * 0.5f;
				raw[std::size_t(y) * res + x] = edge <= WorldMap::kOceanMargin ? -1.0f : value;
			}
		}
	});
	raw = blurred(raw, res, 0.0022f); // rounds off sharp points and drops specks of land
	// Filling enclosed seas adds land, so raise the sea until the total is right.
	float target = s.water_fraction;
	for (int round = 0; round < 4; ++round) {
		const float sea = quantile(raw, target);
		for (std::size_t i = 0; i < raw.size(); ++i) {
			map.shape()[i] = raw[i] - sea;
		}
		fill_enclosed_seas(map.shape(), res);
		const auto water = std::count_if(map.shape().begin(), map.shape().end(), [](float v) { return v <= 0.0f; });
		const float error = s.water_fraction - float(water) / float(raw.size());
		if (std::fabs(error) < 0.001f) {
			break;
		}
		target = std::clamp(target + error, 0.0f, 0.999f);
	}
	// A hint of cragginess: coasts wander by about a pixel either way.
	measure_coast(map.shape(), res);
	map.shape() = coast_distance(map.shape(), res);
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			const double u = (double(x) + 0.5) / double(res);
			const double v = (double(y) + 0.5) / double(res);
			const double edge = std::min(std::min(u, 1.0 - u), std::min(v, 1.0 - v));
			float &d = map.shape()[std::size_t(y) * res + x];
			d = edge <= WorldMap::kOceanMargin ? -std::fabs(d) : d + gradient_fbm(crag_seed, u * 55.0, v * 55.0, 2) * 0.0015f;
		}
	}
	measure_coast(map.shape(), res);
}

// 4. Biomes by climate: arctic in the north, desert in the south, grassland between. Borders
//    wander and bend along the coasts, and each biome gets its exact share of the land.
void make_biomes(WorldMap &map, const std::vector<float> &coast, Rng &rng) {
	const WorldMapSettings &s = map.settings();
	const int res = s.resolution;
	const std::uint32_t climate_seed = rng.next_u32();
	std::vector<float> climate(map.pixel_count()); // ~0 far north .. ~1 far south
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			const float v = (float(y) + 0.5f) / float(res);
			for (int x = 0; x < res; ++x) {
				const float u = (float(x) + 0.5f) / float(res);
				const std::size_t i = std::size_t(y) * res + x;
				const float wander = gradient_fbm(climate_seed, u * 3.0f, v * 3.0f, 3) * 0.2f +
						gradient_fbm(climate_seed ^ 0x2545F491u, u * 16.0f, v * 16.0f, 4) * 0.07f;
				// The sea keeps coasts mild, so extremes reach further inland than along shores.
				const float shore = std::exp(-std::max(0.0f, coast[i]) / 0.03f);
				climate[i] = v + std::clamp(wander, -0.1f, 0.1f) + (0.5f - v) * 0.16f * shore;
			}
		}
	});
	std::vector<float> on_land;
	for (std::size_t i = 0; i < climate.size(); ++i) {
		if (map.shape()[i] > 0.0f) {
			on_land.push_back(climate[i]);
		}
	}
	const std::vector<float> &basis = on_land.empty() ? climate : on_land; // blank map: all of it
	constexpr float kBlend = 0.045f; // half the width of a transition
	const float north = s.arctic_fraction > 0.0f ? quantile(basis, s.arctic_fraction) : -10.0f;
	const float south = s.desert_fraction > 0.0f ? quantile(basis, 1.0f - s.desert_fraction) : 10.0f;
	const float north_edge = s.arctic_fraction >= 1.0f ? 10.0f : north;
	const float south_edge = s.desert_fraction >= 1.0f ? -10.0f : south;
	for (std::size_t i = 0; i < climate.size(); ++i) {
		const float arctic = 1.0f - smoothstep(north_edge - kBlend, north_edge + kBlend, climate[i]);
		const float desert = smoothstep(south_edge - kBlend, south_edge + kBlend, climate[i]);
		const float sum = std::max(1.0f, arctic + desert);
		map.arctic()[i] = arctic / sum;
		map.desert()[i] = desert / sum;
	}
}

// 5. Ruggedness: patches of plains, clumps of hills and ranges of mountains. How common each
//    is depends on the biome: the arctic is the most mountainous, the desert mostly dunes.
void make_rugged(WorldMap &map, const std::vector<float> &coast, Rng &rng) {
	const int res = map.resolution();
	const std::uint32_t clump_seed = rng.next_u32();
	const std::uint32_t range_seed = rng.next_u32();
	const std::uint32_t coast_seed = rng.next_u32();
	std::vector<float> wild(map.pixel_count());
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			const float v = (float(y) + 0.5f) / float(res);
			for (int x = 0; x < res; ++x) {
				const float u = (float(x) + 0.5f) / float(res);
				const std::size_t i = std::size_t(y) * res + x;
				const float clumps = gradient_fbm(clump_seed, u * 8.0f, v * 8.0f, 4);
				const float ranges = ridged_fbm(range_seed, u * 3.5f, v * 3.5f, 2) - 0.6f; // long lines
				// Some stretches of coast are lined with mountains.
				const float along = std::exp(-std::max(0.0f, coast[i]) / 0.025f);
				const float coastal = smoothstep(0.0f, 0.25f, gradient_fbm(coast_seed, u * 4.0f, v * 4.0f, 2)) - 0.45f;
				wild[i] = clumps + 0.45f * ranges + 0.4f * along * coastal;
			}
		}
	});
	// Rank 0..1: what share of the map is calmer than this. Makes coverage independent of the seed.
	std::vector<float> ranked;
	for (std::size_t i = 0; i < wild.size(); i += 61) {
		ranked.push_back(wild[i]);
	}
	std::sort(ranked.begin(), ranked.end());
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const auto above = std::upper_bound(ranked.begin(), ranked.end(), wild[i]);
			float rank = float(above - ranked.begin());
			if (above != ranked.begin() && above != ranked.end()) {
				rank += (wild[i] - *(above - 1)) / std::max(*above - *(above - 1), 1e-9f) - 1.0f;
			}
			rank /= float(ranked.size());
			const float grass = 0.03f + 0.37f * smoothstep(0.42f, 0.66f, rank) + 0.58f * smoothstep(0.8f, 0.98f, rank);
			const float arctic = 0.06f + 0.34f * smoothstep(0.2f, 0.45f, rank) + 0.6f * smoothstep(0.5f, 0.85f, rank);
			const float desert = 0.02f + 0.24f * smoothstep(0.34f, 0.44f, rank) + 0.4f * smoothstep(0.92f, 1.0f, rank); // dunes cover about 3/4
			const float a = map.arctic()[i];
			const float d = map.desert()[i];
			map.rugged()[i] = arctic * a + desert * d + grass * std::max(0.0f, 1.0f - a - d);
		}
	});
}

} // namespace

int automatic_continent_count(std::uint64_t seed, float size_km) {
	const float size = std::clamp(size_km, WorldMap::kMinSizeKm, WorldMap::kMaxSizeKm);
	const float t = std::log(size / WorldMap::kMinSizeKm) / std::log(WorldMap::kMaxSizeKm / WorldMap::kMinSizeKm);
	Rng rng(seed ^ 0xC0471E475ull);
	return int(std::lround(2.5f + 1.5f * t + rng.range(-1.0f, 1.0f) * (0.49f + 0.95f * t)));
}

WorldMap generate_world_map(const WorldMapSettings &settings) {
	WorldMap map(settings);
	Rng rng(map.settings().seed);
	const std::uint64_t shape_seed = rng.next();
	const std::uint64_t biome_seed = rng.next();
	const std::uint64_t rugged_seed = rng.next();
	if (!map.settings().blank) {
		Rng shape_rng(shape_seed);
		make_shape(map, shape_rng);
	}
	const std::vector<float> coast = coast_distance(map.shape(), map.resolution());
	Rng biome_rng(biome_seed);
	make_biomes(map, coast, biome_rng);
	if (!map.settings().blank) { // a blank canvas starts flat
		Rng rugged_rng(rugged_seed);
		make_rugged(map, coast, rugged_rng);
	}
	commit_layers(map, ReliefNoise(map.settings()));
	return map;
}

} // namespace unp::worldgen
