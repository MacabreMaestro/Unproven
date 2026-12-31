#include "core/worldgen/relief.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/sea_floor.h"

#include <cmath>
#include <thread>

namespace unp::worldgen {

namespace {

// Ruggedness at which hills and mountains start.
constexpr float kHillsFrom = 0.1f;
constexpr float kMountainsFrom = 0.36f;
// How much of a mountain (Ground::massif) must stand at the sea for a cliff.
constexpr float kCliffsFrom = 0.16f;
// Octaves that make up the height of hills and ridges; finer ones add detail without changing it.
constexpr int kMainRidgeOctaves = 5;
// Finest octaves of the ground: features down to roughly 100 m. Metre detail comes after that.
constexpr int kMaxHillOctaves = 7;
constexpr int kMaxRidgeOctaves = 9;
// Water smaller than this share of the map is a lake, and filled.
constexpr float kSmallestSea = 0.004f;
// Coasts further away than this (in map widths) all count as this far.
constexpr float kFarthestCoast = 0.12f;

// Mountain crests, 0..1: ridged noise whose finer octaves only show on the crests of coarser
// ones, so spurs branch off long ridgelines and valley floors stay smooth.
float mountain_ridges(std::uint32_t seed, double u, double v, int cells, double finest) {
	float sum = 0.0f;
	float norm = 0.0f;
	float amplitude = 1.0f;
	float weight = 1.0f;
	for (int octave = 0; octave < kMaxRidgeOctaves && (octave == 0 || cells <= finest); ++octave, cells *= 2) {
		float n = 1.0f - std::fabs(net_noise(seed + std::uint32_t(octave) * 104729u, u, v, cells));
		n *= n;
		// Finer octaves are centred on 0: they carve as much as they add.
		sum += (octave < kMainRidgeOctaves ? n : n - 0.6f) * amplitude * weight;
		norm += octave < kMainRidgeOctaves ? amplitude : 0.0f;
		weight = std::clamp(n * 1.3f - 0.1f, 0.0f, 1.0f);
		amplitude *= 0.55f;
	}
	const float t = std::clamp((sum / norm - 0.12f) / 0.78f, 0.0f, 1.0f);
	return t * (0.4f + 0.6f * t);
}

// One pass of the distance solver: carries distances (in pixels) away from the coast toward
// (step_x, step_y). Straight lines from the coast stay in one quadrant, so four passes, one per
// diagonal direction, cover every pixel.
void sweep(std::vector<float> &distance, const std::vector<std::uint8_t> &coast, int res, int step_x, int step_y) {
	const float far = 4.0f * float(res);
	for (int row = 0; row < res; ++row) {
		const int y = step_y > 0 ? row : res - 1 - row;
		for (int column = 0; column < res; ++column) {
			const int x = step_x > 0 ? column : res - 1 - column;
			const std::size_t i = std::size_t(y) * res + x;
			if (coast[i]) {
				continue;
			}
			const float a = column > 0 ? distance[i - std::size_t(std::ptrdiff_t(step_x))] : far;
			const float b = row > 0 ? distance[i - std::size_t(std::ptrdiff_t(step_y) * res)] : far;
			const float gap = a - b;
			distance[i] = std::fabs(gap) >= 1.0f ? std::min(a, b) + 1.0f : 0.5f * (a + b + std::sqrt(2.0f - gap * gap));
		}
	}
}

// True if a 4-neighbour is on the other side of the coast.
bool touches_coast(const std::vector<float> &shape, int res, int x, int y) {
	const std::size_t i = std::size_t(y) * res + x;
	const bool land = shape[i] > 0.0f;
	const auto other = [&](int nx, int ny) { return (shape[wrapped_index(nx, ny, res)] > 0.0f) != land; };
	return other(x - 1, y) || other(x + 1, y) || other(x, y - 1) || other(x, y + 1);
}

} // namespace

ReliefWaves::ReliefWaves(std::uint64_t world_seed, double side) {
	Rng rng(world_seed ^ 0x8E11EF0A3D5C7B19ull);
	rolling_seed = rng.next_u32();
	hills_seed = rng.next_u32();
	ridges_seed = rng.next_u32();
	bend_seed = rng.next_u32();
	// Wavelengths: at most 22, 4.5, 40 and 60 km.
	rolling = net_cells(side / std::min(side / 18.0, 22000.0));
	hills = net_cells(side / std::min(side / 92.0, 4500.0));
	ridges = net_cells(side / std::min(side / 22.0, 40000.0));
	bend = net_cells(side / std::min(side / 9.0, 60000.0));
	bend_reach = 0.2 / bend;
}

ReliefSample sample_relief(const ReliefWaves &waves, double u, double v, double finest, float rugged) {
	ReliefSample out;
	if (waves.rolling <= finest) {
		out.rolling = net_fbm(waves.rolling_seed, u, v, waves.rolling, 3);
	}
	out.hills = 0.5f;
	if (rugged <= kHillsFrom) {
		return out;
	}
	// Bending the coordinates keeps crests from following the noise grid.
	const double bu = u;
	const double bv = v;
	u += waves.bend_reach * double(net_shift(waves.bend_seed, bu, bv, waves.bend) + 0.5f * net_shift(waves.bend_seed + 1u, bu, bv, waves.bend * 2));
	v += waves.bend_reach * double(net_shift(waves.bend_seed + 2u, bu, bv, waves.bend) + 0.5f * net_shift(waves.bend_seed + 3u, bu, bv, waves.bend * 2));
	wrap_place(u, v, 1.0);
	float hills = 0.0f;
	float amplitude = 1.0f / 1.875f; // the four main octaves add up to 1
	for (int i = 0; i < kMaxHillOctaves && (waves.hills << i) <= finest; ++i) {
		hills += amplitude * net_noise(waves.hills_seed + std::uint32_t(i) * 7919u, u, v, waves.hills << i);
		amplitude *= 0.5f;
	}
	out.hills = std::clamp(0.5f + 1.1f * hills, 0.0f, 1.0f);
	if (rugged > kMountainsFrom) {
		out.ridges = mountain_ridges(waves.ridges_seed, u, v, waves.ridges, finest);
	}
	return out;
}

Ground shape_ground(const GroundInput &in) {
	const float land = std::max(in.coast, 0.0f);
	const float sea = std::max(-in.coast, 0.0f);
	const auto ease = [](float t) { return t < 1.0f ? t * (2.0f - t) : 1.0f; };
	// Beach: one even slope through the waterline (1 in 20), levelling off a few metres up; then
	// the sea floor.
	const float beach = 6.0f * ease(land / 240.0f) + sea_floor(sea);
	const float inland = 46.0f * land / (land + 10000.0f) * (1.0f + 0.85f * in.relief.rolling);
	const float hilly = smoothstep(kHillsFrom, 0.42f, in.rugged) * (1.0f - 0.75f * in.desert);
	// Hills: up to about 190 m, well below the mountains they lead up to.
	const float plains = beach + inland + hilly * in.relief.hills * 190.0f * smoothstep(0.0f, 1500.0f, land);

	// Mountains: a raised massif with sharp ridges. Height grows faster than ruggedness, so tall
	// peaks need very mountainous surroundings, and with the size of the range. How steeply they rise follows from the room they
	// have: over the width of the range inland, within a few kilometres of a coast.
	Ground out;
	out.massif = smoothstep(kMountainsFrom, 0.95f, in.rugged);
	// Ranges are narrower on smaller worlds, so they are lower there too.
	const float room = std::min(in.world_size, 400000.0f);
	const float tallest = WorldMap::kMaxLandMeters * std::sqrt(std::max(room / 400000.0f, 0.4f));
	const float standing = 0.22f + 0.78f * smoothstep(0.06f, 0.55f, in.range);
	const float peak = tallest * standing * out.massif * (0.07f + in.relief.ridges * (0.28f + 0.65f * out.massif * out.massif)) *
			(1.0f - 0.7f * in.desert);
	const float approach = smoothstep(0.0f, 0.012f * room, land);
	out.height = plains + peak * approach;

	// Where tall mountains stand at the sea the coast is a cliff instead of a beach, up to 260 m
	// high and standing on the sea floor. Lower ones slope down to a beach.
	const float top = 0.6f * peak / (1.0f + 0.6f * peak / 260.0f);
	out.crest = plains + top;
	out.cliff = smoothstep(kCliffsFrom, kCliffsFrom + 0.08f, out.massif);
	if (out.cliff > 0.0f) {
		const float above = std::max(plains + top + (peak - top) * approach, 0.0f);
		const float foot = 95.0f * smoothstep(0.015f, 0.4f, out.massif);
		const float below = std::min(-foot, sea_floor(sea));
		const float tall = top + foot;
		// An even, almost vertical face: the triangles of a straight one lie in one plane, so it
		// looks whole however steep it is. Here and there a ledge runs along it.
		const float width = 3.0f + 0.1f * tall;
		const auto face = [&](float d) { // 0 at the foot, 1 at the top
			d += 0.5f * width;
			for (int i = 0; i < 2; ++i) {
				const float at = width * in.ledge_at[i];
				d = d < at ? d : std::max(at, d - in.ledges[i]);
			}
			return std::clamp(d / width, 0.0f, 1.0f);
		};
		float rise = face(in.cliff_edge);
		if (in.gully > 0.5f) {
			// Cut into the top, its floor coming out about half way down the face.
			const float lowest = 1.0f - 0.5f * std::min(1.0f, in.gully / 22.0f);
			const float bed = lowest + (1.0f - lowest) * 0.5f * std::clamp(in.cliff_edge / in.gully, 0.0f, 1.0f);
			rise = std::max(face(in.cliff_edge - in.gully), std::min(rise, bed));
		}
		const float wall = below + (above - below) * rise;
		out.height += (wall - out.height) * out.cliff;
	}
	return out;
}

ReliefNoise::ReliefNoise(const WorldMapSettings &settings) {
	const int res = settings.resolution;
	samples.resize(std::size_t(res) * res);
	const ReliefWaves waves(settings.seed, net_side(settings.size_km));
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				samples[std::size_t(y) * res + x] = sample_relief(waves, (double(x) + 0.5) / res - 0.5, (double(y) + 0.5) / res - 0.5,
						res * 0.4, 1.0f);
			}
		}
	});
}

std::vector<float> coast_distance(const std::vector<float> &shape, int res) {
	// Pixels beside the coast keep their own distance, which places the coast between them
	// exactly; everything else is measured from there, also across the edges of the map.
	const float pixels = WorldMap::kShapeRange * float(res);
	const int margin = int(kFarthestCoast * float(res));
	const int wide = res + 2 * margin;
	std::vector<std::uint8_t> coast(std::size_t(wide) * wide, 0);
	std::vector<float> start(coast.size(), 4.0f * float(wide));
	parallel_rows(wide, [&](int begin, int end) {
		for (int row = begin; row < end; ++row) {
			for (int column = 0; column < wide; ++column) {
				std::int64_t x = column - margin;
				std::int64_t y = row - margin;
				wrap_cell(x, y, res);
				if (touches_coast(shape, res, int(x), int(y))) {
					const std::size_t i = std::size_t(row) * wide + column;
					coast[i] = 1;
					start[i] = std::min(std::fabs(shape[std::size_t(y) * res + x]) * pixels, 1.0f);
				}
			}
		}
	});
	std::vector<float> passes[4] = { start, start, start, start };
	{
		std::thread threads[3];
		for (int k = 0; k < 3; ++k) {
			threads[k] = std::thread([&, k] { sweep(passes[k], coast, wide, k & 1 ? 1 : -1, k & 2 ? 1 : -1); });
		}
		sweep(passes[3], coast, wide, 1, 1);
		for (std::thread &thread : threads) {
			thread.join();
		}
	}
	std::vector<float> out(shape.size());
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				const std::size_t k = std::size_t(y + margin) * wide + x + margin;
				const float d = std::min(std::min(passes[0][k], passes[1][k]), std::min(passes[2][k], passes[3][k])) / float(res);
				out[i] = (shape[i] > 0.0f ? 1.0f : -1.0f) * std::min(d, kFarthestCoast);
			}
		}
	});
	return out;
}

void measure_coast(std::vector<float> &shape, int res) {
	const std::vector<float> field = shape;
	const float pixels = WorldMap::kShapeRange * float(res);
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				if (!touches_coast(field, res, x, y)) {
					continue;
				}
				// How far along each axis the field reaches zero, in pixels.
				const auto crossing = [&](int step_x, int step_y) {
					float nearest = 1e6f;
					for (const int side : { -1, 1 }) {
						const float other = field[wrapped_index(x + side * step_x, y + side * step_y, res)];
						if ((other > 0.0f) != (field[i] > 0.0f)) {
							nearest = std::min(nearest, std::fabs(field[i]) / std::max(std::fabs(field[i]) + std::fabs(other), 1e-9f));
						}
					}
					return std::max(nearest, 0.01f);
				};
				const float dx = crossing(1, 0);
				const float dy = crossing(0, 1);
				const float d = 1.0f / std::sqrt(1.0f / (dx * dx) + 1.0f / (dy * dy));
				shape[i] = (field[i] > 0.0f ? d : -d) / pixels;
			}
		}
	});
}

std::size_t fill_enclosed_seas(std::vector<float> &shape, int res) {
	std::vector<std::uint8_t> seen(shape.size(), 0);
	std::vector<std::size_t> sea; // doubles as the queue
	std::size_t filled = 0;
	for (std::size_t start = 0; start < shape.size(); ++start) {
		if (seen[start] || shape[start] > 0.0f) {
			continue;
		}
		sea.assign(1, start);
		seen[start] = 1;
		for (std::size_t k = 0; k < sea.size(); ++k) {
			const int x = int(sea[k] % std::size_t(res));
			const int y = int(sea[k] / std::size_t(res));
			for (const std::size_t i : { wrapped_index(x - 1, y, res), wrapped_index(x + 1, y, res), wrapped_index(x, y - 1, res), wrapped_index(x, y + 1, res) }) {
				if (!seen[i] && shape[i] <= 0.0f) {
					seen[i] = 1;
					sea.push_back(i);
				}
			}
		}
		if (float(sea.size()) < kSmallestSea * float(shape.size())) {
			for (const std::size_t i : sea) {
				shape[i] = 0.01f;
			}
			filled += sea.size();
		}
	}
	return filled;
}

void derive_elevation(WorldMap &map, const ReliefNoise &noise) {
	parallel_rows(map.resolution(), [&](int begin, int end) { derive_part(map, noise, 0, begin, map.resolution(), end); });
}

namespace {
int range_radius(const WorldMap &map) {
	const double pixel = map.side() / map.resolution();
	return std::max(2, int(0.028 * std::min(map.side(), 400000.0) / pixel + 0.5));
}
} // namespace

int range_reach(const WorldMap &map) { return 2 * range_radius(map); }

std::vector<float> mountain_ranges(const WorldMap &map, int x0, int y0, int x1, int y1) {
	// Averages of averages over squares, in whole numbers: sums of those are exact.
	const int res = map.resolution();
	const int reach = range_radius(map);
	const int wide = x1 - x0 + 4 * reach;
	const int tall = y1 - y0 + 4 * reach;
	std::vector<std::uint64_t> cells(std::size_t(wide) * tall);
	for (int y = 0; y < tall; ++y) {
		for (int x = 0; x < wide; ++x) {
			std::int64_t px = x0 + x - 2 * reach;
			std::int64_t py = y0 + y - 2 * reach;
			wrap_cell(px, py, res);
			const std::size_t i = std::size_t(py) * res + std::size_t(px);
			cells[std::size_t(y) * wide + x] = map.shape()[i] > 0.0f ? std::uint64_t(1000.0f * smoothstep(kMountainsFrom, 0.8f, map.rugged()[i]) + 0.5f) : 0u;
		}
	}
	std::vector<std::uint64_t> line(std::size_t(std::max(wide, tall)));
	const auto pass = [&](std::size_t first, std::size_t step, int count) {
		std::uint64_t sum = 0;
		for (int k = 0; k < count; ++k) {
			line[std::size_t(k)] = cells[first + std::size_t(k) * step];
		}
		for (int k = 0; k < std::min(reach, count); ++k) {
			sum += line[std::size_t(k)];
		}
		for (int k = 0; k < count; ++k) {
			sum += k + reach < count ? line[std::size_t(k + reach)] : 0u;
			sum -= k - reach - 1 >= 0 ? line[std::size_t(k - reach - 1)] : 0u;
			cells[first + std::size_t(k) * step] = sum;
		}
	};
	for (int twice = 0; twice < 2; ++twice) {
		for (int y = 0; y < tall; ++y) {
			pass(std::size_t(y) * wide, 1, wide);
		}
	}
	for (int twice = 0; twice < 2; ++twice) {
		for (int x = 2 * reach; x < wide - 2 * reach; ++x) {
			pass(std::size_t(x), std::size_t(wide), tall);
		}
	}
	const double across = 2.0 * reach + 1.0;
	const double all = 1000.0 * across * across * across * across;
	std::vector<float> out(std::size_t(x1 - x0) * (y1 - y0));
	for (int y = y0; y < y1; ++y) {
		for (int x = x0; x < x1; ++x) {
			out[std::size_t(y - y0) * (x1 - x0) + (x - x0)] = float(double(cells[std::size_t(y - y0 + 2 * reach) * wide + (x - x0 + 2 * reach)]) / all);
		}
	}
	return out;
}

float dune_field(std::uint64_t world_seed, double side_meters, double u, double v, float rugged) {
	const std::uint32_t seed = std::uint32_t(world_seed ^ (world_seed >> 32)) ^ 0x64756E65u;
	const float patches = smoothstep(-0.3f, -0.12f, net_noise(seed, u, v, net_cells(side_meters / 9000.0)));
	return std::max(smoothstep(0.07f, 0.2f, rugged), patches);
}

void derive_part(WorldMap &map, const ReliefNoise &noise, int x0, int y0, int x1, int y1) {
	const float size = float(map.side());
	const std::vector<float> ranges = mountain_ranges(map, x0, y0, x1, y1);
	for (int y = y0; y < y1; ++y) {
		for (int x = x0; x < x1; ++x) {
			const std::size_t i = std::size_t(y) * map.resolution() + x;
			GroundInput in;
			in.coast = in.cliff_edge = map.shape()[i] * WorldMap::kShapeRange * size;
			in.world_size = size;
			in.arctic = map.arctic()[i];
			in.desert = map.desert()[i];
			in.rugged = map.rugged()[i];
			in.range = ranges[std::size_t(y - y0) * (x1 - x0) + (x - x0)];
			in.relief = noise.samples[i];
			const float h = shape_ground(in).height;
			// Which side of the coast a pixel is on is up to the shape layer alone.
			map.elevation()[i] = map.shape()[i] > 0.0f ? std::clamp(h / WorldMap::kMaxLandMeters, 0.0001f, 1.0f)
													   : std::clamp(h / WorldMap::kMaxDepthMeters, -1.0f, -0.0001f);
		}
	}
}

void commit_layers(WorldMap &map, const ReliefNoise &noise) {
	// Only the values beside the coast count (at most a pixel). Rounding them first means that
	// committing the result again gives exactly the same map.
	const float pixel = 1.0f / (WorldMap::kShapeRange * float(map.resolution()));
	for (float &s : map.shape()) {
		s = std::clamp(s, -pixel, pixel);
	}
	map.quantize();
	fill_enclosed_seas(map.shape(), map.resolution());
	map.shape() = coast_distance(map.shape(), map.resolution());
	for (float &s : map.shape()) {
		s = std::clamp(s / WorldMap::kShapeRange, -1.0f, 1.0f);
	}
	map.quantize_shape();
	derive_elevation(map, noise);
}

} // namespace unp::worldgen
