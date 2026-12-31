// Generates a world map from its settings: land first, then biomes, then ruggedness. Heights
// follow from those (relief.cpp). Everything is worked out with directions on the sphere, so no
// place is special and nothing is stretched. Only Rng and the hash noise are used, so a seed
// always gives the same world.

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/relief.h"
#include "core/worldgen/world_map.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

using Dir = SphereGrid::Dir;

// A round, smooth bump on the sphere (0..1). Fields combine bumps with a smooth union
// (1 - (1 - a)(1 - b)), so overlapping lobes merge into one landmass without seams.
struct Bump {
	Vec3d at;
	float radius = 0.0f; // radians
	float peak = 1.0f;
};

double angle(const Vec3d &a, const Vec3d &b) { return std::atan2(a.cross(b).length(), a.dot(b)); }

Vec3d random_direction(Rng &rng) {
	const double y = rng.range(-1.0f, 1.0f);
	const double a = rng.range(0.0f, float(2.0 * kPi));
	const double r = std::sqrt(std::max(0.0, 1.0 - y * y));
	return { r * std::cos(a), y, r * std::sin(a) };
}

// The place `distance` radians from `from` in the direction `heading` (0 = north).
Vec3d walk(const Vec3d &from, double heading, double distance) {
	const Vec3d axis = std::fabs(from.y) < 0.99 ? Vec3d{ 0, 1, 0 } : Vec3d{ 1, 0, 0 };
	const Vec3d east = axis.cross(from).normalized();
	const Vec3d north = from.cross(east);
	return (from * std::cos(distance) + (north * std::cos(heading) + east * std::sin(heading)) * std::sin(distance)).normalized();
}

std::vector<float> draw(const std::vector<Bump> &bumps, const SphereGrid &grid) {
	std::vector<float> field(grid.directions.size(), 0.0f);
	parallel_rows(grid.blocks * grid.blocks, [&](int begin, int end) {
		std::vector<const Bump *> near;
		for (int b = begin; b < end; ++b) {
			const SphereGrid::Block &block = grid.block[std::size_t(b)];
			near.clear();
			for (const Bump &bump : bumps) {
				if (angle_between(block.centre, to_dir(bump.at)) < block.radius + bump.radius) {
					near.push_back(&bump);
				}
			}
			const int x0 = b % grid.blocks * SphereGrid::kBlock;
			const int y0 = b / grid.blocks * SphereGrid::kBlock;
			for (int y = y0; y < std::min(y0 + SphereGrid::kBlock, grid.res); ++y) {
				for (int x = x0; x < std::min(x0 + SphereGrid::kBlock, grid.res); ++x) {
					float rest = 1.0f;
					for (const Bump *bump : near) {
						const float d = angle_between(grid.at(x, y), to_dir(bump->at)) / bump->radius;
						if (d < 1.0f) {
							const float f = 1.0f - d * d;
							rest *= 1.0f - f * f * bump->peak;
						}
					}
					field[std::size_t(y) * grid.res + x] = 1.0f - rest;
				}
			}
		}
	});
	return field;
}

struct Continent {
	Vec3d at;
	float radius = 0.1f;  // radians
	float weight = 1.0f;
	float heading = 0.0f; // the continent's spine grows this way
	int group = 0;        // continents of one group may grow into each other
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

// How much larger than the smallest worlds' a feature may be repeated: worlds from about
// 1,000 km on get more and more features of their own instead of larger ones. 1 at 1,000 km and
// below, 6 at 40,000 km.
float richness(float size_km) { return std::pow(std::max(size_km, 1000.0f) / 1000.0f, 0.485f); }

// 1. Continents: where land wants to be.
std::vector<Bump> grow_continents(const WorldMapSettings &s, Rng &rng, std::vector<Continent> &continents) {
	int count = s.continent_count > 0 ? s.continent_count : automatic_continent_count(s.seed, s.size_km);
	// A war needs a front on land: the two largest continents grow into each other.
	const bool front = has_war(WorldKind(s.kind));
	if (front && s.continent_count == 0) {
		count = std::max(count, 2);
	}
	const float land = 1.0f - s.water_fraction;
	constexpr float kTau = float(2.0 * kPi);

	continents.resize(std::size_t(count));
	float total_weight = 0.0f;
	for (Continent &c : continents) {
		c.weight = rng.range(0.45f, 1.55f);
		c.weight *= c.weight; // from New Guinea to Asia
		total_weight += c.weight;
	}
	for (Continent &c : continents) {
		c.radius = std::acos(1.0f - 2.0f * land * 0.88f * c.weight / total_weight); // of a cap with that area
	}
	std::sort(continents.begin(), continents.end(),
			[](const Continent &a, const Continent &b) { return a.radius > b.radius; });
	if (front && continents.size() >= 2) { // the two that meet: about as large as each other
		const float even = 0.5f * (continents[0].radius + continents[1].radius);
		continents[0].radius = continents[1].radius = even;
	}

	// Positions: oceans separate most continents (closer together if they don't fit), but many
	// are placed against an earlier one and merge with it.
	for (std::size_t i = 0; i < continents.size(); ++i) {
		Continent &c = continents[i];
		c.group = int(i);
		const Continent *partner = nullptr;
		if (front && i == 1) {
			partner = &continents[0];
			c.group = partner->group;
		} else if (i > 0 && rng.uniform() < 0.45f) {
			partner = &continents[std::size_t(rng.range_int(0, int(i) - 1))];
			c.group = partner->group;
		}
		float separation = 1.3f;
		for (int attempt = 0; attempt < 600; ++attempt) {
			if (attempt > 0 && attempt % 150 == 0) {
				separation *= 0.8f;
			}
			// (Random numbers are drawn one statement at a time: C++ leaves the order of arguments open.)
			const float bearing = rng.range(0.0f, kTau);
			float apart = rng.range(0.8f, 1.0f);
			if (front && i == 1) {
				apart = 0.7f + 0.5f * (apart - 0.8f); // overlapping well: one landmass
			}
			c.at = partner ? walk(partner->at, bearing, (c.radius + partner->radius) * apart) : random_direction(rng);
			bool clear = true;
			for (std::size_t j = 0; j < i && clear; ++j) {
				clear = angle(c.at, continents[j].at) >= (c.radius + continents[j].radius) * (continents[j].group == c.group ? 0.7f : separation);
			}
			if (clear) {
				break;
			}
		}
		c.heading = rng.range(0.0f, kTau);
	}

	// Each continent is a chain of overlapping lobes: a winding "spine" grown from both ends of
	// a core lobe, plus a side branch or two. That gives irregular landmasses with peninsulas
	// and gulfs. A bump only rises above sea level over roughly a third of its disc, so lobes
	// are drawn larger than the continent's nominal radius.
	constexpr float kLobeScale = 1.7f;
	// Cores first, so spines can steer around continents that haven't grown yet.
	std::vector<Lobe> lobes;
	for (const Continent &c : continents) {
		lobes.push_back({ { c.at, c.radius * kLobeScale * rng.range(0.6f, 0.75f), 1.0f }, c.group });
	}
	for (std::size_t ci = 0; ci < continents.size(); ++ci) {
		const Continent &c = continents[ci];
		std::vector<Bump> chain{ lobes[ci].bump };
		const auto clear = [&](const Bump &b) {
			return std::all_of(lobes.begin(), lobes.end(), [&](const Lobe &o) {
				return o.group == c.group || angle(b.at, o.bump.at) >= (b.radius + o.bump.radius) * 0.95f;
			});
		};
		const auto grow = [&](Bump from, float heading, int steps) {
			for (int k = 0; k < steps; ++k) {
				const float radius = c.radius * kLobeScale * rng.range(0.35f, 0.55f);
				const float step = 0.55f * std::min(from.radius, radius) + 0.25f * std::max(from.radius, radius);
				bool placed = false;
				for (int attempt = 0; attempt < 6 && !placed; ++attempt) {
					const float h = heading + (attempt < 3 ? rng.range(-0.7f, 0.7f) : rng.range(-0.5f * kTau, 0.5f * kTau));
					const Bump next{ walk(from.at, h, step), radius, 1.0f };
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
		const Bump core = chain.front();
		const int length = rng.range_int(2, 5);
		grow(core, c.heading, (length + 1) / 2);
		grow(core, c.heading + 0.5f * kTau, length / 2);
		const int branches = rng.range_int(0, 2);
		for (int b = 0; b < branches; ++b) {
			const Bump from = chain[std::size_t(rng.range_int(0, int(chain.size()) - 1))];
			const float heading = rng.range(0.0f, kTau);
			grow(from, heading, rng.range_int(1, 2));
		}
		for (std::size_t k = 1; k < chain.size(); ++k) {
			lobes.push_back({ chain[k], c.group }); // later continents keep clear of this one
		}
	}
	std::vector<Bump> out;
	for (const Lobe &lobe : lobes) {
		out.push_back(lobe.bump);
	}
	return out;
}

// 2. Islands: arcs and clusters just off the coasts, tight archipelagos, and long chains of
//    larger, mountainous islands in the open ocean (as over a hot spot). More of all of them on
//    larger worlds. The open-ocean ones come last; `open_ocean` says how many there are.
std::vector<Bump> scatter_islands(const WorldMapSettings &s, Rng &rng, const std::vector<Continent> &continents, std::size_t &open_ocean) {
	std::vector<Bump> islands;
	open_ocean = 0;
	if (s.island_amount <= 0.0f) {
		return islands;
	}
	const float more = std::pow(richness(s.size_km), 0.8f); // 1 at 1000 km, about 4 at 40,000 km
	constexpr float kTau = float(2.0 * kPi);
	// Islands grow with the square root of the world, in radians.
	const float max_island = 1.3f * std::sqrt(s.size_km) / s.size_km;
	const float visible = 25.0f / float(s.resolution); // smaller ones would vanish between pixels
	const auto island_radius = [&]() {
		const float u = rng.uniform();
		return std::max(visible, max_island * (0.4f + 0.75f * u * u)); // mostly small, a few medium
	};
	for (const Continent &c : continents) {
		// Arcs and scattered clusters off the coast.
		const int clusters = int(std::lround(rng.range(1.0f, 3.0f) * more * s.island_amount));
		for (int k = 0; k < clusters; ++k) {
			const float phi = rng.range(0.0f, kTau);
			const Vec3d centre = walk(c.at, phi, c.radius * rng.range(1.05f, 1.6f));
			const float arc = c.radius * rng.range(0.25f, 0.7f);
			const float along = rng.range(0.0f, kTau);
			const int n = rng.range_int(3, 10);
			for (int i = 0; i < n; ++i) {
				const Vec3d on_arc = walk(centre, along, rng.range(-1.0f, 1.0f) * arc);
				islands.push_back({ walk(on_arc, along + 0.25f * kTau, rng.range(-0.25f, 0.25f) * arc), island_radius(), rng.range(0.92f, 1.0f) });
			}
		}
		// Archipelagos: many small islands close together, near the coast.
		const int groups = int(std::lround(rng.range(0.3f, 1.6f) * more * s.island_amount));
		for (int k = 0; k < groups; ++k) {
			const float away = c.radius * rng.range(1.1f, 1.5f);
			const Vec3d centre = walk(c.at, rng.range(0.0f, kTau), away);
			const float spread = std::max(visible, max_island) * rng.range(4.0f, 7.0f);
			const int n = rng.range_int(6, 16);
			for (int i = 0; i < n; ++i) {
				const float r = rng.uniform();
				islands.push_back({ walk(centre, rng.range(0.0f, kTau), spread * std::sqrt(r)),
						std::max(visible, max_island * rng.range(0.25f, 0.6f)), rng.range(0.9f, 1.0f) });
			}
		}
	}
	// Chains in the open ocean: larger islands in a slightly bending line, the oldest (smallest)
	// at one end.
	const int chains = rng.range_int(1, 3) + int(std::lround((richness(s.size_km) - 1.0f) * 1.3f * s.island_amount));
	std::vector<Bump> far_out;
	for (int k = 0; k < chains; ++k) {
		Vec3d at = random_direction(rng);
		float heading = rng.range(0.0f, kTau);
		const int n = rng.range_int(4, 10);
		for (int i = 0; i < n; ++i) {
			const float young = float(i + 1) / float(n);
			far_out.push_back({ at, std::max(visible, max_island * rng.range(0.45f, 1.1f) * (0.55f + 0.45f * young)), rng.range(0.95f, 1.0f) });
			heading += rng.range(-0.25f, 0.25f);
			at = walk(at, heading, std::max(visible, max_island) * rng.range(2.6f, 3.6f));
		}
	}
	open_ocean = far_out.size();
	islands.insert(islands.end(), far_out.begin(), far_out.end());
	return islands;
}

// The net's four turning points (net.h) belong in the open sea. This turns the whole layout around
// the poles until they lie as far from land as they can.
void turn_to_open_sea(std::vector<Bump> &land) {
	const auto turned = [](const Vec3d &p, double by) {
		const double c = std::cos(by);
		const double s = std::sin(by);
		return Vec3d{ p.x * c + p.z * s, p.y, p.z * c - p.x * s };
	};
	constexpr Vec3d kTurningPoints[4] = { { 1.0, 0.0, 0.0 }, { -1.0, 0.0, 0.0 }, { 0.0, 0.0, 1.0 }, { 0.0, 0.0, -1.0 } };
	constexpr int kSteps = 180;
	double best = 0.0;
	float most_room = -10.0f;
	for (int k = 0; k < kSteps; ++k) { // the points are a quarter turn apart
		const double by = 0.5 * kPi * k / kSteps;
		float room = 10.0f;
		for (const Bump &b : land) {
			const Vec3d at = turned(b.at, by);
			for (const Vec3d &p : kTurningPoints) {
				room = std::min(room, float(angle(at, p)) - b.radius);
			}
		}
		if (room > most_room) {
			most_room = room;
			best = by;
		}
	}
	for (Bump &b : land) {
		b.at = turned(b.at, best);
	}
}

// 3. The coastline: warped continents and islands plus fractal detail, cut at the sea level
//    that leaves the wanted share of water.
// Returns the open-ocean islands, where they ended up: they are made mountainous (make_rugged).
std::vector<Bump> make_shape(WorldMap &map, const SphereGrid &grid, Rng &rng) {
	const WorldMapSettings &s = map.settings();
	const int res = s.resolution;
	std::vector<Continent> continents;
	std::vector<Bump> land = grow_continents(s, rng, continents);
	const std::size_t continent_bumps = land.size();
	std::size_t open_ocean = 0;
	const std::vector<Bump> small_land = scatter_islands(s, rng, continents, open_ocean);
	land.insert(land.end(), small_land.begin(), small_land.end());
	turn_to_open_sea(land);
	const std::vector<Bump> far_out(land.end() - std::ptrdiff_t(open_ocean), land.end());
	const auto split = land.begin() + std::ptrdiff_t(continent_bumps);
	const std::vector<float> base = draw(std::vector<Bump>(land.begin(), split), grid);
	const std::vector<float> islands = draw(std::vector<Bump>(split, land.end()), grid);
	const std::uint32_t warp_seed = rng.next_u32();
	const std::uint32_t detail_seed = rng.next_u32();
	const std::uint32_t crag_seed = rng.next_u32();
	const float rich = std::sqrt(richness(s.size_km)); // smaller continents: finer bends
	const int octaves = res >= 2048 ? 6 : 5;
	std::vector<float> raw(std::size_t(res) * res);
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				const Dir &d = grid.directions[i];
				const auto noise = [&d](std::uint32_t seed, float waves, int n, float persistence = 0.5f) { // waves per radian
					return gradient_fbm3(seed, d.x * waves, d.y * waves, d.z * waves, n, persistence);
				};
				// The warp bends whole coastlines, so lobes never show as circles.
				const float reach = 0.36f / rich;
				const Vec3d big{ noise(warp_seed, 0.95f * rich, 3), noise(warp_seed + 1u, 0.95f * rich, 3), noise(warp_seed + 2u, 0.95f * rich, 3) };
				const Vec3d small{ noise(warp_seed + 3u, 9.0f * rich, 2), noise(warp_seed + 4u, 9.0f * rich, 2), noise(warp_seed + 5u, 9.0f * rich, 2) };
				const Vec3d here{ d.x, d.y, d.z };
				double u, v;
				const Vec3d moved = (here + big * reach).normalized();
				net_position(moved, u, v);
				const float b = sample_field(base, res, u + 0.5, v + 0.5);
				net_position((here + big * (reach * 0.12) + small * (0.03 / rich)).normalized(), u, v);
				const float l = 1.0f - (1.0f - b) * (1.0f - sample_field(islands, res, u + 0.5, v + 0.5));
				// Bays and peninsulas: strong near and on land, faint in open ocean, and tapering
				// inland so continents don't fill with holes. Few octaves keep coasts smooth.
				const float detail = noise(detail_seed, 1.5f * rich, octaves, 0.52f);
				// No land at the turning points themselves: from right beside one, the same ground
				// shows on both sides.
				const Vec3d near = (here + small * 0.03).normalized();
				const float turning = 2.0f * smoothstep(0.998f, 0.9993f, float(std::max(std::fabs(near.x), std::fabs(near.z)))) +
						0.6f * smoothstep(0.965f, 0.995f, float(std::max(std::fabs(moved.x), std::fabs(moved.z))));
				raw[i] = l + detail * (0.05f + 3.5f * l * (1.0f - 0.7f * l)) - turning;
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
	for (std::size_t i = 0; i < raw.size(); ++i) {
		const Dir &d = grid.directions[i];
		const float waves = 16.0f * float(res) / 1024.0f;
		map.shape()[i] += gradient_fbm3(crag_seed, d.x * waves, d.y * waves, d.z * waves, 2) * 1.5f / float(res);
	}
	measure_coast(map.shape(), res);
	return far_out;
}

// 4. Biomes by climate. Arctic at both poles (reaching further on high and inland ground), desert
//    in dry belts either side of the equator, by far the widest in the south, broken up by wetter
//    and drier regions; rainforest where it is hottest and wettest, most of all near the sea (so warm
//    islands are often rainforest); grassland everywhere else. Each biome gets its exact share of the land.
void make_biomes(WorldMap &map, const SphereGrid &grid, const std::vector<float> &coast, Rng &rng) {
	const WorldMapSettings &s = map.settings();
	const int res = s.resolution;
	const std::uint32_t climate_seed = rng.next_u32();
	const std::uint32_t moisture_seed = rng.next_u32();
	const float rich = std::sqrt(richness(s.size_km));
	std::vector<float> cold(map.pixel_count());
	std::vector<float> dry(map.pixel_count());
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const Dir &d = grid.directions[i];
			const auto noise = [&d](std::uint32_t seed, float waves, int n) {
				return gradient_fbm3(seed, d.x * waves, d.y * waves, d.z * waves, n);
			};
			const float latitude = std::asin(std::clamp(d.y, -1.0f, 1.0f)) / float(0.5 * kPi); // -1 south pole .. 1
			const float wander = std::clamp(noise(climate_seed, 0.9f * rich, 3) * 0.28f + noise(climate_seed + 5u, 4.5f * rich, 4) * 0.12f, -0.16f, 0.16f);
			// The sea keeps coasts mild, so extremes reach further inland than along shores.
			const float inland = 1.0f - std::exp(-std::max(0.0f, coast[i]) / 0.03f);
			cold[i] = std::fabs(latitude) + wander + 0.06f * inland;
			const auto belt = [latitude, wander](float centre, float width) {
				const float t = (latitude + wander - centre) / width;
				return std::exp(-t * t);
			};
			const float moisture = noise(moisture_seed, 1.5f * rich, 4) + 0.35f * noise(moisture_seed + 5u, 5.0f * rich, 3);
			dry[i] = 0.85f * std::max(belt(-0.3f, 0.26f), 0.55f * belt(0.27f, 0.16f)) + 0.85f * moisture + 0.18f * inland;
		}
	});
	const auto land_only = [&map](const std::vector<float> &values) {
		std::vector<float> out;
		for (std::size_t i = 0; i < values.size(); ++i) {
			if (map.shape()[i] > 0.0f) {
				out.push_back(values[i]);
			}
		}
		return out.empty() ? values : out; // blank map: all of it
	};
	constexpr float kBlend = 0.045f; // half the width of a transition
	const float cold_edge = s.arctic_fraction <= 0.0f ? 10.0f : (s.arctic_fraction >= 1.0f ? -10.0f : quantile(land_only(cold), 1.0f - s.arctic_fraction));
	for (std::size_t i = 0; i < cold.size(); ++i) {
		map.arctic()[i] = smoothstep(cold_edge - kBlend, cold_edge + kBlend, cold[i]);
		dry[i] -= 3.0f * smoothstep(cold_edge - 0.25f, cold_edge, cold[i]); // never desert beside ice
	}
	const float dry_edge = s.desert_fraction <= 0.0f ? 10.0f : (s.desert_fraction >= 1.0f ? -10.0f : quantile(land_only(dry), 1.0f - s.desert_fraction));
	for (std::size_t i = 0; i < dry.size(); ++i) {
		map.desert()[i] = std::min(smoothstep(dry_edge - 2.0f * kBlend, dry_edge + 2.0f * kBlend, dry[i]), 1.0f - map.arctic()[i]);
	}
	// Rainforest takes its share from what is left: the wettest of the warm land. Its own seed comes
	// from the others, so adding it changed nothing else about the map.
	if (s.rainforest_fraction <= 0.0f) {
		return;
	}
	const std::uint32_t rainforest_seed = moisture_seed ^ 0x6A09E667u;
	std::vector<float> lush(map.pixel_count());
	std::vector<float> allowed(map.pixel_count()); // never near the ice, and grassland between it and a desert
	std::vector<float> clumps(map.pixel_count());
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const Dir &d = grid.directions[i];
			const float waves = 3.0f * rich;
			const float near_sea = std::exp(-std::max(0.0f, coast[i]) / 0.02f);
			// How dry the climate made it, before it was kept from the ice.
			const float climate = dry[i] + 3.0f * smoothstep(cold_edge - 0.25f, cold_edge, cold[i]);
			allowed[i] = (1.0f - smoothstep(cold_edge - 0.3f, cold_edge - 0.12f, cold[i])) * (1.0f - smoothstep(dry_edge - 0.32f, dry_edge - 0.12f, climate));
			// Rainforest grows as on Earth: along the equator, between the two dry belts, wandering
			// north and south of it, and most of all where the sea brings rain.
			const float latitude = std::asin(std::clamp(d.y, -1.0f, 1.0f)) / float(0.5 * kPi);
			const float off = latitude + 0.12f * gradient_fbm3(rainforest_seed + 7u, d.x * 1.2f * rich, d.y * 1.2f * rich, d.z * 1.2f * rich, 2);
			const float equator = std::exp(-off * off / (0.2f * 0.2f));
			lush[i] = -climate - 2.2f * cold[i] + 0.6f * equator + 0.45f * near_sea + 0.25f * gradient_fbm3(rainforest_seed, d.x * waves, d.y * waves, d.z * waves, 3);
			// Drier stretches break it up, so that it grows in many clumps of tens of kilometres more
			// than in a few vast ones: least along the coasts and the equator, most inland.
			const float wet_coast = std::exp(-std::max(0.0f, coast[i]) / 0.035f);
			const float drier = gradient_fbm3(rainforest_seed ^ 0x3C6EF372u, d.x * waves * 2.5f, d.y * waves * 2.5f, d.z * waves * 2.5f, 2);
			clumps[i] = smoothstep(-0.2f, 0.02f, drier + 0.35f * wet_coast + 0.15f * equator - 0.3f);
		}
	});
	// The wettest of the warm land where it may grow, as much as its share of all the land.
	std::vector<float> open;
	double land = 0.0;
	for (std::size_t i = 0; i < lush.size(); ++i) {
		if (map.shape()[i] > 0.0f) {
			land += 1.0;
			if (map.arctic()[i] + map.desert()[i] < 0.5f && allowed[i] > 0.5f) {
				open.push_back(lush[i]);
			}
		}
	}
	if (open.empty()) {
		return;
	}
	const double wanted = double(s.rainforest_fraction) * land / double(open.size());
	const float lush_edge = wanted >= 1.0 ? -100.0f : quantile(open, float(1.0 - wanted));
	for (std::size_t i = 0; i < lush.size(); ++i) {
		map.rainforest()[i] = std::min(smoothstep(lush_edge - 2.0f * kBlend, lush_edge + 2.0f * kBlend, lush[i]) * allowed[i] * clumps[i], std::max(0.0f, 1.0f - map.arctic()[i] - map.desert()[i]));
	}
}

// 5. Ruggedness: patches of plains, clumps of hills and ranges of mountains. How common each
//    is depends on the biome: the arctic is the most mountainous, the desert mostly dunes.
void make_rugged(WorldMap &map, const SphereGrid &grid, const std::vector<float> &coast, Rng &rng, const std::vector<Bump> &open_ocean) {
	const int res = map.resolution();
	const std::uint32_t clump_seed = rng.next_u32();
	const std::uint32_t range_seed = rng.next_u32();
	const std::uint32_t coast_seed = rng.next_u32();
	const float rich = richness(map.size_km()); // plains and ranges don't grow with the world
	std::vector<float> wild(map.pixel_count());
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const Dir &d = grid.directions[i];
			const auto at = [&d](float waves) { return Dir{ d.x * waves, d.y * waves, d.z * waves }; };
			const Dir c = at(2.4f * rich);
			const Dir r = at(1.1f * std::sqrt(rich));
			const Dir k = at(1.2f * rich);
			const float clumps = gradient_fbm3(clump_seed, c.x, c.y, c.z, 4);
			const float ranges = ridged_fbm3(range_seed, r.x, r.y, r.z, 3) - 0.6f; // long lines
			// Some stretches of coast are lined with mountains.
			const float along = std::exp(-std::max(0.0f, coast[i]) / (0.025f / std::sqrt(rich)));
			const float coastal = smoothstep(0.0f, 0.25f, gradient_fbm3(coast_seed, k.x, k.y, k.z, 2)) - 0.45f;
			wild[i] = clumps + 0.55f * ranges + 0.4f * along * coastal;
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
			// Plains over a quarter of it, then more and more hills, mountains over the last fifth.
			const float grass = 0.03f + 0.37f * smoothstep(0.26f, 0.56f, rank) + 0.58f * smoothstep(0.8f, 0.98f, rank);
			const float arctic = 0.06f + 0.34f * smoothstep(0.2f, 0.45f, rank) + 0.6f * smoothstep(0.5f, 0.85f, rank);
			const float desert = 0.02f + 0.24f * smoothstep(0.34f, 0.44f, rank) + 0.4f * smoothstep(0.92f, 1.0f, rank); // dunes cover about 3/4
			const float a = map.arctic()[i];
			const float d = map.desert()[i];
			map.rugged()[i] = arctic * a + desert * d + grass * std::max(0.0f, 1.0f - a - d);
		}
	});
	// Islands far out in the ocean rise steeply from it: hills over most of the middle and
	// groups of mountains here and there among them (so cliffs at some of their shores), whatever
	// the ruggedness around. Never one lone peak in the middle: clumps of noise decide where the
	// mountains are.
	if (!open_ocean.empty()) {
		std::vector<Bump> cores = open_ocean;
		for (Bump &b : cores) {
			b.radius *= 0.9f;
		}
		const std::vector<float> high = draw(cores, grid);
		const std::uint32_t peaks_seed = rng.next_u32();
		parallel_rows(res, [&](int begin, int end) {
			for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
				if (high[i] <= 0.15f) {
					continue;
				}
				const Dir &d = grid.directions[i];
				const float w = 9.0f * rich;
				const float clumps = smoothstep(-0.15f, 0.35f, gradient_fbm3(peaks_seed, d.x * w, d.y * w, d.z * w, 3));
				map.rugged()[i] = std::max(map.rugged()[i], (0.3f + 0.55f * clumps) * smoothstep(0.15f, 0.7f, high[i]));
			}
		});
	}
}

} // namespace

int automatic_continent_count(std::uint64_t seed, float size_km) {
	const float size = std::clamp(size_km, WorldMap::kMinSizeKm, WorldMap::kMaxSizeKm);
	const float small = std::min(1.0f, std::log(size / WorldMap::kMinSizeKm) / std::log(1000.0f / WorldMap::kMinSizeKm));
	const float large = std::max(0.0f, std::log(size / 1000.0f) / std::log(WorldMap::kMaxSizeKm / 1000.0f));
	Rng rng(seed ^ 0xC0471E475ull);
	return int(std::lround(2.5f + 1.5f * small + 11.0f * large + rng.range(-1.0f, 1.0f) * (0.49f + 0.95f * small + 1.0f * large)));
}

namespace {

// One try at the map. Later tries start from another number made from the seed.
WorldMap make_map(const WorldMapSettings &settings, int attempt) {
	WorldMap map(settings);
	const std::shared_ptr<const SphereGrid> grid = SphereGrid::get(map.resolution());
	Rng rng(attempt == 0 ? map.settings().seed : Rng(map.settings().seed ^ (0x9E3779B97F4A7C15ull * std::uint64_t(attempt))).next());
	const std::uint64_t shape_seed = rng.next();
	const std::uint64_t biome_seed = rng.next();
	const std::uint64_t rugged_seed = rng.next();
	std::vector<Bump> open_ocean;
	if (!map.settings().blank) {
		Rng shape_rng(shape_seed);
		open_ocean = make_shape(map, *grid, shape_rng);
	}
	const std::vector<float> coast = coast_distance(map.shape(), map.resolution());
	Rng biome_rng(biome_seed);
	make_biomes(map, *grid, coast, biome_rng);
	if (!map.settings().blank) { // a blank canvas starts flat
		Rng rugged_rng(rugged_seed);
		make_rugged(map, *grid, coast, rugged_rng, open_ocean);
	}
	commit_layers(map, ReliefNoise(map.settings()));
	return map;
}

} // namespace

WorldMap generate_world_map(const WorldMapSettings &settings) {
	const WorldMapSettings s = settings.sanitized();
	// Each map is checked before it is used: one whose nations didn't come out right (a war with
	// no front on land, great powers of different sizes) is made again, a few times at most. The
	// one with the fewest problems is kept, and says what they are.
	const int attempts = s.blank ? 1 : 5;
	WorldMap best;
	std::size_t fewest = std::size_t(-1);
	for (int attempt = 0; attempt < attempts; ++attempt) {
		WorldMap map = make_map(s, attempt);
		generate_politics(map, WorldKind(s.kind), Difficulty(s.difficulty), s.seed + std::uint64_t(attempt));
		const std::size_t problems = map.politics().problems.size();
		if (problems == 0 || s.blank) {
			return map;
		}
		if (problems < fewest) {
			fewest = problems;
			best = std::move(map);
		}
	}
	return best;
}

} // namespace unp::worldgen
