#include "core/worldgen/relief.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <cmath>

namespace unp::worldgen {

namespace {

// Mountain crests, 0..1: ridged noise whose finer octaves only show on the crests of coarser
// ones, so spurs branch off long ridgelines and valley floors stay smooth.
float mountain_ridges(std::uint32_t seed, float x, float y) {
	float sum = 0.0f;
	float norm = 0.0f;
	float amplitude = 1.0f;
	float frequency = 1.0f;
	float weight = 1.0f;
	for (int octave = 0; octave < 5; ++octave) {
		float n = 1.0f - std::fabs(gradient_noise(seed + std::uint32_t(octave) * 104729u, x * frequency, y * frequency));
		n *= n;
		sum += n * amplitude * weight;
		norm += amplitude;
		weight = std::clamp(n * 1.3f - 0.1f, 0.0f, 1.0f);
		amplitude *= 0.55f;
		frequency *= 2.1f;
	}
	const float t = std::clamp((sum / norm - 0.12f) / 0.78f, 0.0f, 1.0f);
	return t * t;
}

// Squared distance transform of one line (Felzenszwalb & Huttenlocher): d[q] = min (q-p)^2 + f[p].
void distance_line(const float *f, float *d, int n, int *v, float *z) {
	int k = 0;
	v[0] = 0;
	z[0] = -1e20f;
	z[1] = 1e20f;
	for (int q = 1; q < n; ++q) {
		const auto crossing = [&](int p) {
			return ((f[q] + float(q) * float(q)) - (f[p] + float(p) * float(p))) / float(2 * (q - p));
		};
		float s = crossing(v[k]);
		while (k > 0 && s <= z[k]) {
			--k;
			s = crossing(v[k]);
		}
		++k;
		v[k] = q;
		z[k] = s;
		z[k + 1] = 1e20f;
	}
	k = 0;
	for (int q = 0; q < n; ++q) {
		while (z[k + 1] < float(q)) {
			++k;
		}
		d[q] = float(q - v[k]) * float(q - v[k]) + f[v[k]];
	}
}

// Squared pixel distance to the nearest pixel that is land (or water).
std::vector<float> squared_distance_to(const std::vector<float> &shape, int res, bool to_land) {
	const float far = 4.0f * float(res) * float(res);
	std::vector<float> columns(shape.size());
	parallel_rows(res, [&](int begin, int end) { // each "row" here is one column, stored transposed
		std::vector<float> f(static_cast<std::size_t>(res));
		std::vector<int> v(static_cast<std::size_t>(res));
		std::vector<float> z(static_cast<std::size_t>(res) + 1);
		for (int x = begin; x < end; ++x) {
			for (int y = 0; y < res; ++y) {
				f[std::size_t(y)] = (shape[std::size_t(y) * res + x] > 0.0f) == to_land ? 0.0f : far;
			}
			distance_line(f.data(), &columns[std::size_t(x) * res], res, v.data(), z.data());
		}
	});
	std::vector<float> out(shape.size());
	parallel_rows(res, [&](int begin, int end) {
		std::vector<float> f(static_cast<std::size_t>(res));
		std::vector<int> v(static_cast<std::size_t>(res));
		std::vector<float> z(static_cast<std::size_t>(res) + 1);
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				f[std::size_t(x)] = columns[std::size_t(x) * res + y];
			}
			distance_line(f.data(), &out[std::size_t(y) * res], res, v.data(), z.data());
		}
	});
	return out;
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
	const std::vector<float> to_water = squared_distance_to(shape, res, false);
	const std::vector<float> to_land = squared_distance_to(shape, res, true);
	std::vector<float> out(shape.size());
	for (std::size_t i = 0; i < out.size(); ++i) {
		// The coast runs between pixels, hence the half pixel.
		out[i] = shape[i] > 0.0f ? (std::sqrt(to_water[i]) - 0.5f) / float(res) : -(std::sqrt(to_land[i]) - 0.5f) / float(res);
	}
	return out;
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
	fill_enclosed_seas(map.shape(), map.resolution());
	map.shape() = coast_distance(map.shape(), map.resolution());
	for (float &s : map.shape()) {
		s = std::clamp(s / WorldMap::kShapeRange, -1.0f, 1.0f);
	}
	map.quantize();
	derive_elevation(map, noise);
}

} // namespace unp::worldgen
