#include "core/worldgen/relief.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <cmath>
#include <thread>

namespace unp::worldgen {

namespace {

// Mountain crests, 0..1: ridged noise whose finer octaves only show on the crests of coarser
// ones, so spurs branch off long ridgelines and valley floors stay smooth.
float mountain_ridges(std::uint32_t seed, double x, double y) {
	float sum = 0.0f;
	float norm = 0.0f;
	float amplitude = 1.0f;
	double frequency = 1.0;
	float weight = 1.0f;
	for (int octave = 0; octave < 5; ++octave) {
		float n = 1.0f - std::fabs(gradient_noise(seed + std::uint32_t(octave) * 104729u, x * frequency, y * frequency));
		n *= n;
		sum += n * amplitude * weight;
		norm += amplitude;
		weight = std::clamp(n * 1.3f - 0.1f, 0.0f, 1.0f);
		amplitude *= 0.55f;
		frequency *= 2.1;
	}
	const float t = std::clamp((sum / norm - 0.12f) / 0.78f, 0.0f, 1.0f);
	return t * t;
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

ReliefNoise::ReliefNoise(const WorldMapSettings &settings) {
	const int res = settings.resolution;
	const std::size_t total = std::size_t(res) * res;
	rolling.resize(total);
	hills.resize(total);
	ridges.resize(total);
	Rng rng(settings.seed ^ 0x8E11EF0A3D5C7B19ull);
	const std::uint32_t roll_seed = rng.next_u32();
	const std::uint32_t hill_seed = rng.next_u32();
	const std::uint32_t ridge_seed = rng.next_u32();
	const std::uint32_t bend_seed = rng.next_u32();
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			const float v = (float(y) + 0.5f) / float(res);
			for (int x = 0; x < res; ++x) {
				const float u = (float(x) + 0.5f) / float(res);
				const std::size_t i = std::size_t(y) * res + x;
				// Bending the coordinates keeps crests from following the noise grid.
				const float bx = u + gradient_fbm(bend_seed, u * 9.0f, v * 9.0f, 2) * 0.02f;
				const float by = v + gradient_fbm(bend_seed ^ 0x5BD1E995u, u * 9.0f, v * 9.0f, 2) * 0.02f;
				rolling[i] = gradient_fbm(roll_seed, u * 18.0f, v * 18.0f, 4);
				hills[i] = std::clamp(0.5f + 1.1f * gradient_fbm(hill_seed, bx * 46.0f, by * 46.0f, 4), 0.0f, 1.0f);
				ridges[i] = mountain_ridges(ridge_seed, bx * 22.0f, by * 22.0f);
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
	const std::vector<float> coast = coast_distance(map.shape(), res);
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const float d = coast[i];
			float e;
			if (d > 0.0f) {
				const float rugged = map.rugged()[i];
				const float desert = map.desert()[i];
				// Plains: a beach, then a slow rise inland with gentle undulation.
				const float plains = 0.002f + 0.042f * (1.0f - std::exp(-d / 0.05f)) * (1.0f + 0.5f * noise.rolling[i]);
				// Hills: rounded, rising soon after the beach.
				const float hilly = smoothstep(0.1f, 0.42f, rugged);
				const float hills = hilly * noise.hills[i] * 0.1f * smoothstep(0.0f, 0.02f, d);
				// Mountains: a raised massif with sharp ridges. They stand right at the shore
				// (cliffs); only where ruggedness fades does the beach return. Height grows
				// faster than ruggedness, so tall peaks need very mountainous surroundings.
				const float massif = smoothstep(0.36f, 0.95f, rugged);
				const float peaks = massif * (0.07f + noise.ridges[i] * (0.28f + 0.65f * massif * massif));
				const float cliff = 0.45f + 0.55f * smoothstep(0.0f, 0.012f, d);
				e = plains + hills + peaks * cliff * (1.0f - 0.7f * desert);
				e = std::clamp(e, 0.001f, 1.0f);
			} else {
				// Continental shelf, then a slope down to the deep ocean floor.
				const float depth = 0.12f * smoothstep(0.0f, 0.03f, -d) + 0.6f * smoothstep(0.02f, 0.14f, -d);
				e = -std::clamp(0.004f + depth * (1.0f + 0.3f * noise.rolling[i]), 0.004f, 1.0f);
			}
			map.elevation()[i] = std::round(e * 32767.0f) / 32767.0f;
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
