#include "core/worldgen/relief.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <cmath>
#include <thread>

namespace unp::worldgen {

namespace {

// Ruggedness at which hills and mountains start.
constexpr float kHillsFrom = 0.1f;
constexpr float kMountainsFrom = 0.36f;

// Mountain crests, 0..1: ridged noise whose finer octaves only show on the crests of coarser
// ones, so spurs branch off long ridgelines and valley floors stay smooth. Octaves beyond the
// map's add detail without changing the overall height.
float mountain_ridges(std::uint32_t seed, double x, double y, int octaves) {
	float sum = 0.0f;
	float norm = 0.0f;
	float amplitude = 1.0f;
	double frequency = 1.0;
	float weight = 1.0f;
	for (int octave = 0; octave < octaves; ++octave) {
		float n = 1.0f - std::fabs(gradient_noise(seed + std::uint32_t(octave) * 104729u, x * frequency, y * frequency));
		n *= n;
		// Finer octaves are centred on 0: they carve as much as they add.
		sum += (octave < kMapRidgeOctaves ? n : n - 0.6f) * amplitude * weight;
		norm += octave < kMapRidgeOctaves ? amplitude : 0.0f;
		weight = std::clamp(n * 1.3f - 0.1f, 0.0f, 1.0f);
		amplitude *= 0.55f;
		frequency *= 2.1;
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
	return (x > 0 && (shape[i - 1] > 0.0f) != land) || (x < res - 1 && (shape[i + 1] > 0.0f) != land) ||
			(y > 0 && (shape[i - res] > 0.0f) != land) || (y < res - 1 && (shape[i + res] > 0.0f) != land);
}

} // namespace

ReliefSeeds::ReliefSeeds(std::uint64_t world_seed) {
	Rng rng(world_seed ^ 0x8E11EF0A3D5C7B19ull);
	rolling = rng.next_u32();
	hills = rng.next_u32();
	ridges = rng.next_u32();
	bend = rng.next_u32();
}

ReliefSample sample_relief(const ReliefSeeds &seeds, double u, double v, int hill_octaves, int ridge_octaves, float rugged) {
	ReliefSample out;
	out.rolling = gradient_fbm(seeds.rolling, u * 18.0, v * 18.0, 4);
	if (rugged <= kHillsFrom) {
		return out;
	}
	// Bending the coordinates keeps crests from following the noise grid.
	const double bx = u + double(gradient_fbm(seeds.bend, u * 9.0, v * 9.0, 2)) * 0.02;
	const double by = v + double(gradient_fbm(seeds.bend ^ 0x5BD1E995u, u * 9.0, v * 9.0, 2)) * 0.02;
	float hills = 0.0f;
	float amplitude = 1.0f / 1.875f; // the map's four octaves add up to 1
	double frequency = 46.0;
	for (int i = 0; i < hill_octaves; ++i) {
		hills += amplitude * gradient_noise(seeds.hills + std::uint32_t(i) * 7919u, bx * frequency + double(i) * 13.17, by * frequency - double(i) * 7.31);
		amplitude *= 0.5f;
		frequency *= 2.0;
	}
	out.hills = std::clamp(0.5f + 1.1f * hills, 0.0f, 1.0f);
	if (rugged > kMountainsFrom) {
		out.ridges = mountain_ridges(seeds.ridges, bx * 22.0, by * 22.0, ridge_octaves);
	}
	return out;
}

Ground shape_ground(const GroundInput &in) {
	const float land = std::max(in.coast, 0.0f);
	const float sea = std::max(-in.coast, 0.0f);
	const auto ease = [](float t) { return t < 1.0f ? t * (2.0f - t) : 1.0f; };
	// Beach: one even slope through the waterline (1 in 20), levelling off a few metres up and
	// at 100 m down.
	const float beach = 6.0f * ease(land / 240.0f) - 100.0f * ease(sea / 4000.0f);
	const float inland = 40.0f * land / (land + 10000.0f) * (1.0f + 0.6f * in.relief.rolling);
	const float hilly = smoothstep(kHillsFrom, 0.42f, in.rugged) * (1.0f - 0.75f * in.desert);
	const float plains = beach + inland + hilly * in.relief.hills * 380.0f * smoothstep(0.0f, 1500.0f, land);

	// Mountains: a raised massif with sharp ridges. Height grows faster than ruggedness, so tall
	// peaks need very mountainous surroundings. How steeply they rise follows from the room they
	// have: over the width of the range inland, within a few kilometres of a coast.
	Ground out;
	out.massif = smoothstep(kMountainsFrom, 0.95f, in.rugged);
	// Ranges are narrower on smaller worlds, so they are lower there too.
	const float tallest = WorldMap::kMaxLandMeters * std::sqrt(std::clamp(in.world_size / 400000.0f, 0.4f, 1.0f));
	const float peak = tallest * out.massif * (0.07f + in.relief.ridges * (0.28f + 0.65f * out.massif * out.massif)) *
			(1.0f - 0.7f * in.desert);
	const float approach = smoothstep(0.0f, 0.012f * in.world_size, land);
	out.height = plains + peak * approach;

	// Where mountains stand at the sea the coast is a sheer cliff instead of a beach: up to 260 m
	// high, with its foot 50 m under water. The two blend along the coast.
	out.cliff = smoothstep(0.015f, 0.12f, out.massif);
	if (out.cliff > 0.0f) {
		const float top = 0.6f * peak / (1.0f + 0.6f * peak / 260.0f);
		const float above = plains + top + (peak - top) * approach;
		const float below = -50.0f - 50.0f * ease(sea / 4000.0f);
		const float wall = below + (std::max(above, 0.0f) - below) * smoothstep(-7.0f, 7.0f, in.cliff_edge);
		out.height += (wall - out.height) * out.cliff;
	}
	return out;
}

ReliefNoise::ReliefNoise(const WorldMapSettings &settings) {
	const int res = settings.resolution;
	samples.resize(std::size_t(res) * res);
	const ReliefSeeds seeds(settings.seed);
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				samples[std::size_t(y) * res + x] = sample_relief(seeds, (double(x) + 0.5) / res, (double(y) + 0.5) / res,
						kMapHillOctaves, kMapRidgeOctaves, 1.0f);
			}
		}
	});
}

std::vector<float> coast_distance(const std::vector<float> &shape, int res) {
	// Pixels beside the coast keep their own distance, which places the coast between them
	// exactly; everything else is measured from there.
	const float pixels = WorldMap::kShapeRange * float(res);
	std::vector<std::uint8_t> coast(shape.size(), 0);
	std::vector<float> start(shape.size(), 4.0f * float(res));
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				if (touches_coast(shape, res, x, y)) {
					coast[i] = 1;
					start[i] = std::min(std::fabs(shape[i]) * pixels, 1.0f);
				}
			}
		}
	});
	std::vector<float> passes[4] = { start, start, start, start };
	{
		std::thread threads[3];
		for (int k = 0; k < 3; ++k) {
			threads[k] = std::thread([&, k] { sweep(passes[k], coast, res, k & 1 ? 1 : -1, k & 2 ? 1 : -1); });
		}
		sweep(passes[3], coast, res, 1, 1);
		for (std::thread &thread : threads) {
			thread.join();
		}
	}
	std::vector<float> out(shape.size());
	for (std::size_t i = 0; i < out.size(); ++i) {
		const float d = std::min(std::min(passes[0][i], passes[1][i]), std::min(passes[2][i], passes[3][i])) / float(res);
		out[i] = shape[i] > 0.0f ? d : -d;
	}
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
				const auto crossing = [&](int step, int at) {
					float nearest = 1e6f;
					for (const int side : { -1, 1 }) {
						if (at + side < 0 || at + side >= res) {
							continue;
						}
						const float other = field[i + std::size_t(std::ptrdiff_t(side) * step)];
						if ((other > 0.0f) != (field[i] > 0.0f)) {
							nearest = std::min(nearest, std::fabs(field[i]) / std::max(std::fabs(field[i]) + std::fabs(other), 1e-9f));
						}
					}
					return std::max(nearest, 0.01f);
				};
				const float dx = crossing(1, x);
				const float dy = crossing(res, y);
				const float d = 1.0f / std::sqrt(1.0f / (dx * dx) + 1.0f / (dy * dy));
				shape[i] = (field[i] > 0.0f ? d : -d) / pixels;
			}
		}
	});
}

std::size_t fill_enclosed_seas(std::vector<float> &shape, int res) {
	std::vector<std::uint8_t> open(shape.size(), 0);
	std::vector<int> stack;
	const auto visit = [&](int x, int y) {
		const std::size_t i = std::size_t(y) * res + x;
		if (!open[i] && shape[i] <= 0.0f) {
			open[i] = 1;
			stack.push_back(int(i));
		}
	};
	for (int i = 0; i < res; ++i) {
		visit(i, 0);
		visit(i, res - 1);
		visit(0, i);
		visit(res - 1, i);
	}
	while (!stack.empty()) {
		const int x = stack.back() % res;
		const int y = stack.back() / res;
		stack.pop_back();
		if (x > 0) visit(x - 1, y);
		if (y > 0) visit(x, y - 1);
		if (x < res - 1) visit(x + 1, y);
		if (y < res - 1) visit(x, y + 1);
	}
	std::size_t filled = 0;
	for (std::size_t i = 0; i < shape.size(); ++i) {
		if (shape[i] <= 0.0f && !open[i]) {
			shape[i] = 0.01f;
			++filled;
		}
	}
	return filled;
}

void derive_elevation(WorldMap &map, const ReliefNoise &noise) {
	const int res = map.resolution();
	const float size = map.size_km() * 1000.0f;
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			GroundInput in;
			in.coast = in.cliff_edge = map.shape()[i] * WorldMap::kShapeRange * size;
			in.world_size = size;
			in.arctic = map.arctic()[i];
			in.desert = map.desert()[i];
			in.rugged = map.rugged()[i];
			in.relief = noise.samples[i];
			const float h = shape_ground(in).height;
			// Which side of the coast a pixel is on is up to the shape layer alone.
			map.elevation()[i] = map.shape()[i] > 0.0f ? std::clamp(h / WorldMap::kMaxLandMeters, 0.0001f, 1.0f)
													   : std::clamp(h / WorldMap::kMaxDepthMeters, -1.0f, -0.0001f);
		}
	});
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
	map.quantize();
	derive_elevation(map, noise);
}

} // namespace unp::worldgen
