#pragma once
// Deterministic noise and random numbers for world generation. Everything here gives the same
// results on every machine and compiler for the same seed (no std:: distributions, whose output
// is implementation-defined), so a world seed always produces the same world.

#include <cstdint>

namespace unp::worldgen {

// Integer hash of (seed, x, z) -> [0, 1).
float hash01(std::uint32_t seed, std::int32_t x, std::int32_t z);

// Contribution of one lattice point to gradient noise: a random unit vector times (dx, dz).
float lattice_gradient(std::uint32_t seed, std::int32_t x, std::int32_t z, float dx, float dz);

// Coordinates are doubles, so noise stays exact at metre detail. This noise is for a plane; on the
// world use net.h (places on the ground) or the 3D one below (directions on the sphere).

// Smooth value noise in [-1, 1].
float value_noise(std::uint32_t seed, double x, double z);
// Fractal (fBm) value noise, normalised to roughly [-1, 1].
float fractal_noise(std::uint32_t seed, double x, double z, int octaves, float persistence, float lacunarity);

// Gradient (Perlin-style) noise, roughly [-1, 1]. Fewer grid artefacts than value noise.
float gradient_noise(std::uint32_t seed, double x, double z);
// Fractal gradient noise, normalised to roughly [-1, 1].
float gradient_fbm(std::uint32_t seed, double x, double z, int octaves, float persistence = 0.5f, float lacunarity = 2.0f);
// Ridged fractal noise in [0, 1]: sharp crests (mountain ranges) where the noise crosses zero.
float ridged_fbm(std::uint32_t seed, double x, double z, int octaves);

// The same in three dimensions, roughly [-1, 1] ([0, 1] for the ridged one).
float gradient_noise3(std::uint32_t seed, float x, float y, float z);
float gradient_fbm3(std::uint32_t seed, float x, float y, float z, int octaves, float persistence = 0.5f);
float ridged_fbm3(std::uint32_t seed, float x, float y, float z, int octaves);

// splitmix64: tiny, fast, and identical everywhere.
class Rng {
public:
	explicit Rng(std::uint64_t seed) : m_state(seed) {}
	std::uint64_t next();
	std::uint32_t next_u32() { return std::uint32_t(next() >> 32); }
	// [0, 1)
	float uniform() { return float(next() >> 40) / float(1ull << 24); }
	float range(float lo, float hi) { return lo + (hi - lo) * uniform(); }
	// Inclusive integer range.
	int range_int(int lo, int hi);

private:
	std::uint64_t m_state;
};

float smoothstep(float edge0, float edge1, float x);

} // namespace unp::worldgen
