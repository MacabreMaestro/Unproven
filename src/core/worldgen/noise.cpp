#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

std::uint32_t hash_u32(std::uint32_t seed, std::int32_t x, std::int32_t z) {
	std::uint32_t h = seed * 0x9E3779B9u;
	h ^= std::uint32_t(x) * 0x85EBCA6Bu;
	h = (h ^ (h >> 13)) * 0xC2B2AE35u;
	h ^= std::uint32_t(z) * 0x27D4EB2Fu;
	h = (h ^ (h >> 15)) * 0x165667B1u;
	h ^= h >> 16;
	return h;
}

float quintic(float t) { return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f); }

// 16 evenly spaced unit gradients.
constexpr float kGradients[16][2] = {
	{ 1.0f, 0.0f }, { 0.92388f, 0.38268f }, { 0.70711f, 0.70711f }, { 0.38268f, 0.92388f },
	{ 0.0f, 1.0f }, { -0.38268f, 0.92388f }, { -0.70711f, 0.70711f }, { -0.92388f, 0.38268f },
	{ -1.0f, 0.0f }, { -0.92388f, -0.38268f }, { -0.70711f, -0.70711f }, { -0.38268f, -0.92388f },
	{ 0.0f, -1.0f }, { 0.38268f, -0.92388f }, { 0.70711f, -0.70711f }, { 0.92388f, -0.38268f },
};

// One of the 12 edge directions of a cube, times the offset.
float corner3(std::uint32_t seed, std::int32_t x, std::int32_t y, std::int32_t z, float dx, float dy, float dz) {
	const std::uint32_t h = hash_u32(seed ^ (std::uint32_t(y) * 0xA54FF53Au), x, z) % 12u;
	const float a = h < 8u ? dx : dy;
	const float b = h < 4u ? dy : dz;
	return ((h & 1u) ? -a : a) + ((h & 2u) ? -b : b);
}

} // namespace

float hash01(std::uint32_t seed, std::int32_t x, std::int32_t z) {
	return float(hash_u32(seed, x, z) & 0x00FFFFFFu) / float(0x01000000u);
}

float lattice_gradient(std::uint32_t seed, std::int32_t x, std::int32_t z, float dx, float dz) {
	const float *g = kGradients[hash_u32(seed, x, z) & 15u];
	return g[0] * dx + g[1] * dz;
}

float gradient_noise3(std::uint32_t seed, float x, float y, float z) {
	const float fx = std::floor(x);
	const float fy = std::floor(y);
	const float fz = std::floor(z);
	const auto ix = std::int32_t(fx);
	const auto iy = std::int32_t(fy);
	const auto iz = std::int32_t(fz);
	const float dx = x - fx;
	const float dy = y - fy;
	const float dz = z - fz;
	const float tx = quintic(dx);
	const float ty = quintic(dy);
	const float tz = quintic(dz);
	float layer[2];
	for (int k = 0; k < 2; ++k) {
		const float a = corner3(seed, ix, iy + k, iz, dx, dy - float(k), dz);
		const float b = corner3(seed, ix + 1, iy + k, iz, dx - 1.0f, dy - float(k), dz);
		const float c = corner3(seed, ix, iy + k, iz + 1, dx, dy - float(k), dz - 1.0f);
		const float d = corner3(seed, ix + 1, iy + k, iz + 1, dx - 1.0f, dy - float(k), dz - 1.0f);
		const float top = a + (b - a) * tx;
		layer[k] = top + (c + (d - c) * tx - top) * tz;
	}
	return std::clamp(layer[0] + (layer[1] - layer[0]) * ty, -1.0f, 1.0f);
}

float gradient_fbm3(std::uint32_t seed, float x, float y, float z, int octaves, float persistence) {
	float sum = 0.0f;
	float amplitude = 1.0f;
	float frequency = 1.0f;
	float norm = 0.0f;
	for (int i = 0; i < octaves; ++i) {
		// Offset each octave so their lattices don't line up at the origin.
		const float o = float(i) * 5.37f;
		sum += gradient_noise3(seed + std::uint32_t(i) * 7919u, x * frequency + o, y * frequency - o, z * frequency + 0.5f * o) * amplitude;
		norm += amplitude;
		amplitude *= persistence;
		frequency *= 2.0f;
	}
	return norm > 0.0f ? 1.25f * sum / norm : 0.0f;
}

float ridged_fbm3(std::uint32_t seed, float x, float y, float z, int octaves) {
	float sum = 0.0f;
	float amplitude = 1.0f;
	float frequency = 1.0f;
	float norm = 0.0f;
	for (int i = 0; i < octaves; ++i) {
		const float o = float(i) * 3.71f;
		const float n = 1.0f - std::fabs(gradient_noise3(seed + std::uint32_t(i) * 104729u, x * frequency + o, y * frequency - o, z * frequency + o));
		sum += n * n * amplitude;
		norm += amplitude;
		amplitude *= 0.5f;
		frequency *= 2.0f;
	}
	return norm > 0.0f ? sum / norm : 0.0f;
}

float value_noise(std::uint32_t seed, double x, double z) {
	const double fx = std::floor(x);
	const double fz = std::floor(z);
	const auto ix = std::int32_t(fx);
	const auto iz = std::int32_t(fz);
	const float tx = quintic(float(x - fx));
	const float tz = quintic(float(z - fz));
	const float a = hash01(seed, ix, iz);
	const float b = hash01(seed, ix + 1, iz);
	const float c = hash01(seed, ix, iz + 1);
	const float d = hash01(seed, ix + 1, iz + 1);
	const float top = a + (b - a) * tx;
	const float bottom = c + (d - c) * tx;
	return (top + (bottom - top) * tz) * 2.0f - 1.0f;
}

float fractal_noise(std::uint32_t seed, double x, double z, int octaves, float persistence, float lacunarity) {
	float sum = 0.0f;
	float amplitude = 1.0f;
	double frequency = 1.0;
	float norm = 0.0f;
	for (int i = 0; i < octaves; ++i) {
		sum += value_noise(seed + std::uint32_t(i) * 1013u, x * frequency, z * frequency) * amplitude;
		norm += amplitude;
		amplitude *= persistence;
		frequency *= lacunarity;
	}
	return norm > 0.0f ? sum / norm : 0.0f;
}

float gradient_noise(std::uint32_t seed, double x, double z) {
	const double fx = std::floor(x);
	const double fz = std::floor(z);
	const auto ix = std::int32_t(fx);
	const auto iz = std::int32_t(fz);
	const float dx = float(x - fx);
	const float dz = float(z - fz);
	const float a = lattice_gradient(seed, ix, iz, dx, dz);
	const float b = lattice_gradient(seed, ix + 1, iz, dx - 1.0f, dz);
	const float c = lattice_gradient(seed, ix, iz + 1, dx, dz - 1.0f);
	const float d = lattice_gradient(seed, ix + 1, iz + 1, dx - 1.0f, dz - 1.0f);
	const float tx = quintic(dx);
	const float tz = quintic(dz);
	const float top = a + (b - a) * tx;
	const float bottom = c + (d - c) * tx;
	// Raw range is about ±0.71; scale to about ±1.
	return std::clamp((top + (bottom - top) * tz) * 1.41f, -1.0f, 1.0f);
}

float gradient_fbm(std::uint32_t seed, double x, double z, int octaves, float persistence, float lacunarity) {
	float sum = 0.0f;
	float amplitude = 1.0f;
	double frequency = 1.0;
	float norm = 0.0f;
	for (int i = 0; i < octaves; ++i) {
		// Offset each octave so their lattices don't line up at the origin.
		sum += gradient_noise(seed + std::uint32_t(i) * 7919u, x * frequency + double(i) * 13.17,
					   z * frequency - double(i) * 7.31) *
				amplitude;
		norm += amplitude;
		amplitude *= persistence;
		frequency *= lacunarity;
	}
	return norm > 0.0f ? sum / norm : 0.0f;
}

float ridged_fbm(std::uint32_t seed, double x, double z, int octaves) {
	float sum = 0.0f;
	float amplitude = 1.0f;
	double frequency = 1.0;
	float norm = 0.0f;
	for (int i = 0; i < octaves; ++i) {
		const float n = 1.0f - std::fabs(gradient_noise(seed + std::uint32_t(i) * 104729u, x * frequency, z * frequency));
		sum += n * n * amplitude;
		norm += amplitude;
		amplitude *= 0.5f;
		frequency *= 2.0;
	}
	return norm > 0.0f ? sum / norm : 0.0f;
}

std::uint64_t Rng::next() {
	std::uint64_t z = (m_state += 0x9E3779B97F4A7C15ull);
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
	return z ^ (z >> 31);
}

int Rng::range_int(int lo, int hi) {
	if (hi <= lo) {
		return lo;
	}
	const std::uint64_t span = std::uint64_t(std::int64_t(hi) - std::int64_t(lo) + 1);
	return lo + int(next() % span);
}

float smoothstep(float edge0, float edge1, float x) {
	const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

} // namespace unp::worldgen
