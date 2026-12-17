#include "core/worldgen/clouds.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <algorithm>
#include <cmath>
#include <numeric>

namespace unp::worldgen {

namespace {

int wrap(int i, int n) { return ((i % n) + n) % n; }

// Gradient noise that repeats after `cells`.
float tiled_noise(std::uint32_t seed, float x, float y, int cells) {
	const int ix = int(std::floor(x));
	const int iy = int(std::floor(y));
	const float fx = x - float(ix);
	const float fy = y - float(iy);
	const auto corner = [&](int i, int j) {
		return lattice_gradient(seed, wrap(ix + i, cells), wrap(iy + j, cells), fx - float(i), fy - float(j));
	};
	const float u = fx * fx * fx * (fx * (fx * 6.0f - 15.0f) + 10.0f);
	const float v = fy * fy * fy * (fy * (fy * 6.0f - 15.0f) + 10.0f);
	const float a = corner(0, 0) + (corner(1, 0) - corner(0, 0)) * u;
	const float b = corner(0, 1) + (corner(1, 1) - corner(0, 1)) * u;
	return a + (b - a) * v;
}

// 1 at randomly placed points, falling off to 0 between them; repeats after `cells`.
float tiled_blobs(std::uint32_t seed, float x, float y, float z, int cells) {
	const int ix = int(std::floor(x));
	const int iy = int(std::floor(y));
	const int iz = int(std::floor(z));
	float nearest = 1.0f;
	for (int k = -1; k <= 1; ++k) {
		for (int j = -1; j <= 1; ++j) {
			for (int i = -1; i <= 1; ++i) {
				const int cx = wrap(ix + i, cells);
				const int cz = wrap(iz + k, cells) * 64 + wrap(iy + j, cells);
				const float dx = float(ix + i) + hash01(seed, cx, cz) - x;
				const float dy = float(iy + j) + hash01(seed + 1, cx, cz) - y;
				const float dz = float(iz + k) + hash01(seed + 2, cx, cz) - z;
				nearest = std::min(nearest, dx * dx + dy * dy + dz * dz);
			}
		}
	}
	return 1.0f - std::sqrt(nearest);
}

} // namespace

std::vector<std::uint8_t> cloud_cover(std::uint64_t seed, int resolution) {
	Rng rng(seed ^ 0xC10D5ull);
	const std::uint32_t salt = rng.next_u32();
	const std::size_t count = std::size_t(resolution) * resolution;
	std::vector<float> field(count);
	parallel_rows(resolution, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < resolution; ++x) {
				float sum = 0.0f;
				float weight = 1.0f;
				for (int cells = 3, octave = 0; octave < 6; ++octave, cells *= 2, weight *= 0.55f) {
					const float u = float(x) * float(cells) / float(resolution);
					const float v = float(y) * float(cells) / float(resolution);
					sum += weight * (tiled_noise(salt + std::uint32_t(octave), u, v, cells) + tiled_noise(salt + std::uint32_t(octave), -u, -v, cells));
				}
				field[std::size_t(y) * resolution + x] = sum;
			}
		}
	});
	std::vector<std::uint32_t> order(count);
	std::iota(order.begin(), order.end(), 0u);
	std::sort(order.begin(), order.end(), [&](std::uint32_t a, std::uint32_t b) { return field[a] != field[b] ? field[a] < field[b] : a < b; });
	std::vector<std::uint8_t> out(count);
	for (std::size_t i = 0; i < count; ++i) {
		out[order[i]] = std::uint8_t(i * 256 / count);
	}
	return out;
}

std::vector<std::uint8_t> cloud_billows(std::uint64_t seed, int resolution) {
	Rng rng(seed ^ 0xB1110ull);
	const std::uint32_t salt = rng.next_u32();
	std::vector<std::uint8_t> out(std::size_t(resolution) * resolution * resolution);
	parallel_rows(resolution, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int z = 0; z < resolution; ++z) {
				for (int x = 0; x < resolution; ++x) {
					float sum = 0.0f;
					float weight = 0.6f;
					for (int cells = 4, octave = 0; octave < 3; ++octave, cells *= 2, weight *= 0.5f) {
						const float s = float(cells) / float(resolution);
						const std::uint32_t own = salt + std::uint32_t(octave) * 8;
						sum += weight * 0.5f * (tiled_blobs(own, float(x) * s, float(y) * s, float(z) * s, cells) + tiled_blobs(own, -float(x) * s, float(y) * s, -float(z) * s, cells));
					}
					out[(std::size_t(y) * resolution + z) * resolution + x] = std::uint8_t(std::clamp(sum / 1.05f, 0.0f, 1.0f) * 255.0f);
				}
			}
		}
	});
	return out;
}

} // namespace unp::worldgen
