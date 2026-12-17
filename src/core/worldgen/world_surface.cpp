// Only + - * / and sqrt (through noise and smoothstep) decide heights, never library functions
// whose results differ between systems, so every player's world is the same.

#include "core/worldgen/world_surface.h"

#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

// Finest octaves of hills and ridges: features down to roughly 100 m. Metre detail is added below.
constexpr int kHillOctaves = 7;
constexpr int kRidgeOctaves = 8;

// Weights of a uniform cubic B-spline: smooth in value and slope, so map pixels (hundreds of
// metres wide) never show in the ground.
void spline_weights(float t, float w[4]) {
	const float u = 1.0f - t;
	w[0] = u * u * u / 6.0f;
	w[1] = (3.0f * t * t * t - 6.0f * t * t + 4.0f) / 6.0f;
	w[2] = (3.0f * u * u * u - 6.0f * u * u + 4.0f) / 6.0f;
	w[3] = t * t * t / 6.0f;
}

std::int64_t floor_even(std::int64_t v) { return v - (v & 1); }

} // namespace

WorldSurface::WorldSurface(const WorldMap &map) :
		m_resolution(map.resolution()), m_size(double(map.size_km()) * 1000.0), m_relief(map.settings().seed) {
	Rng rng(map.settings().seed ^ 0x61C8864680B583EBull);
	m_coast_seed = rng.next_u32();
	m_ground_seed = rng.next_u32();
	m_rock_seed = rng.next_u32();
	m_dune_seed = rng.next_u32();
	m_scatter_seed = rng.next();
	float wind_length = 0.0f;
	do {
		m_wind_x = rng.range(-1.0f, 1.0f);
		m_wind_z = rng.range(-1.0f, 1.0f);
		wind_length = std::sqrt(m_wind_x * m_wind_x + m_wind_z * m_wind_z);
	} while (wind_length < 0.1f);
	m_wind_x /= wind_length;
	m_wind_z /= wind_length;

	m_layers.resize(map.pixel_count());
	for (std::size_t i = 0; i < m_layers.size(); ++i) {
		m_layers[i] = { map.shape()[i], map.arctic()[i], map.desert()[i], map.rugged()[i] };
	}

	// Highest ground around each pixel, then around ever larger squares of pixels. Fine ridges
	// and local detail can rise above what a map pixel shows, hence the margin.
	int res = m_resolution;
	std::vector<float> level(m_layers.size());
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			float top = -1000.0f;
			for (int dy = -2; dy <= 2; ++dy) {
				for (int dx = -2; dx <= 2; ++dx) {
					const float e = map.at(std::clamp(x + dx, 0, res - 1), std::clamp(y + dy, 0, res - 1));
					top = std::max(top, e > 0.0f ? e * WorldMap::kMaxLandMeters * 1.3f + 60.0f : e * WorldMap::kMaxDepthMeters + 12.0f);
				}
			}
			level[std::size_t(y) * res + x] = top;
		}
	}
	m_highest.push_back(std::move(level));
	while (res > 1) {
		const int half = (res + 1) / 2;
		const std::vector<float> &from = m_highest.back();
		std::vector<float> to(std::size_t(half) * half, -1000.0f);
		for (int y = 0; y < res; ++y) {
			for (int x = 0; x < res; ++x) {
				float &t = to[std::size_t(y / 2) * half + x / 2];
				t = std::max(t, from[std::size_t(y) * res + x]);
			}
		}
		m_highest.push_back(std::move(to));
		res = half;
	}
}

WorldSurface::Layers WorldSurface::layers(double x, double z) const {
	const double px = (x / m_size + 0.5) * m_resolution - 0.5;
	const double pz = (z / m_size + 0.5) * m_resolution - 0.5;
	const double fx = std::floor(std::clamp(px, -2.0, double(m_resolution) + 1.0));
	const double fz = std::floor(std::clamp(pz, -2.0, double(m_resolution) + 1.0));
	float wx[4];
	float wz[4];
	spline_weights(std::clamp(float(px - fx), 0.0f, 1.0f), wx);
	spline_weights(std::clamp(float(pz - fz), 0.0f, 1.0f), wz);
	Layers out{ 0.0f, 0.0f, 0.0f, 0.0f };
	for (int j = 0; j < 4; ++j) {
		const std::size_t row = std::size_t(std::clamp(int(fz) + j - 1, 0, m_resolution - 1)) * m_resolution;
		for (int i = 0; i < 4; ++i) {
			const Layers &l = m_layers[row + std::size_t(std::clamp(int(fx) + i - 1, 0, m_resolution - 1))];
			const float w = wz[j] * wx[i];
			out.shape += l.shape * w;
			out.arctic += l.arctic * w;
			out.desert += l.desert * w;
			out.rugged += l.rugged * w;
		}
	}
	return out;
}

// Dunes, in metres: long crests across the wind, gentle behind and steeper ahead, taller and
// lower by turns, with small ripples of dunes on top.
float WorldSurface::dunes(double x, double z) const {
	const double along = x * m_wind_x + z * m_wind_z;
	const double across = z * m_wind_x - x * m_wind_z;
	const float bend = gradient_noise(m_dune_seed, across / 420.0, along / 900.0) * 70.0f;
	const auto crest = [&](std::uint32_t seed, double length, double width) {
		const float n = 1.9f * gradient_noise(seed, (along + double(bend)) / length, across / width);
		const float c = std::max(0.0f, 1.0f - std::sqrt(n * n + 0.004f)); // rounded, not razor sharp
		return c * c;
	};
	const float tall = 8.0f + 9.0f * (1.0f + gradient_noise(m_dune_seed + 1u, x / 2600.0, z / 2600.0));
	return crest(m_dune_seed + 2u, 260.0, 900.0) * tall + crest(m_dune_seed + 3u, 75.0, 240.0) * 1.6f;
}

SurfacePoint WorldSurface::sample(double x, double z) const {
	const Layers l = layers(x, z);
	GroundInput in;
	in.world_size = float(m_size);
	in.coast = l.shape * WorldMap::kShapeRange * in.world_size;
	in.arctic = l.arctic;
	in.desert = l.desert;
	in.rugged = l.rugged;
	// Coasts wander a little between map pixels.
	const float coastal = 1.0f - smoothstep(1500.0f, 3000.0f, std::fabs(in.coast));
	if (coastal > 0.0f) {
		in.coast += coastal * 35.0f * gradient_fbm(m_coast_seed, x / 900.0, z / 900.0, 2);
	}
	const float from_coast = std::fabs(in.coast);
	in.cliff_edge = in.coast;
	if (from_coast < 40.0f) {
		in.cliff_edge += 9.0f * gradient_noise(m_rock_seed, x / 45.0, z / 45.0) + 3.0f * gradient_noise(m_rock_seed + 1u, x / 14.0, z / 14.0);
	}
	if (in.coast > 0.0f) {
		in.relief = sample_relief(m_relief, x / m_size + 0.5, z / m_size + 0.5, kHillOctaves, kRidgeOctaves, in.rugged);
	}
	const Ground ground = shape_ground(in);

	SurfacePoint out;
	out.height = ground.height;
	out.desert = l.desert;
	out.arctic = l.arctic;
	out.cliff = ground.cliff * (1.0f - smoothstep(120.0f, 320.0f, from_coast));
	out.rock = std::max(smoothstep(0.04f, 0.3f, ground.massif), out.cliff);

	// Nothing is ever perfectly flat: broad swells, dips, and small bumps underfoot. Arctic ground
	// is the roughest (about half a metre more), desert the smoothest apart from its dunes. The
	// large ones fade out at the waterline, so beaches stay whole.
	const float inland = smoothstep(0.0f, 200.0f, from_coast);
	const float calm = 1.0f - 0.55f * l.desert;
	float uneven = inland * calm *
			(2.2f * gradient_fbm(m_ground_seed, x / 700.0, z / 700.0, 2) + 0.9f * gradient_fbm(m_ground_seed + 11u, x / 140.0, z / 140.0, 2));
	float bumps = 0.22f * gradient_noise(m_ground_seed + 21u, x / 24.0, z / 24.0) + 0.1f * gradient_noise(m_ground_seed + 22u, x / 7.0, z / 7.0);
	if (l.arctic > 0.0f) {
		bumps += l.arctic * (0.36f * gradient_noise(m_ground_seed + 23u, x / 11.0, z / 11.0) + 0.16f * gradient_noise(m_ground_seed + 24u, x / 4.5, z / 4.5));
	}
	uneven += bumps * calm * (0.3f + 0.7f * inland);
	if (l.desert > 0.3f && in.coast > 200.0f) {
		const float amount = smoothstep(0.3f, 0.75f, l.desert) * smoothstep(0.07f, 0.2f, l.rugged) *
				smoothstep(200.0f, 900.0f, in.coast) * (1.0f - out.rock);
		if (amount > 0.0f) {
			uneven += amount * dunes(x, z);
		}
	}
	if (out.rock > 0.0f) {
		uneven += out.rock * (3.2f * gradient_noise(m_rock_seed + 2u, x / 30.0, z / 30.0) + 1.3f * gradient_noise(m_rock_seed + 3u, x / 12.0, z / 12.0)) *
				(in.coast > 0.0f ? smoothstep(4.0f, 40.0f, in.coast) : inland);
	}
	out.height += uneven;
	return out;
}

void WorldSurface::lattice(std::int64_t x0, std::int64_t z0, std::int64_t step, int count_x, int count_z, SurfacePoint *out) const {
	if (step != 1) {
		for (int j = 0; j < count_z; ++j) {
			for (int i = 0; i < count_x; ++i) {
				out[std::size_t(j) * count_x + i] = sample(double(x0 + i * step), double(z0 + j * step));
			}
		}
		return;
	}
	// Grow to even coordinates on every side: the corners of the 2 m triangles.
	const std::int64_t ex = floor_even(x0);
	const std::int64_t ez = floor_even(z0);
	const int width = int(floor_even(x0 + count_x) - ex) + 1;
	const int depth = int(floor_even(z0 + count_z) - ez) + 1;
	static thread_local std::vector<SurfacePoint> grid;
	grid.resize(std::size_t(width) * depth);
	for (int j = 0; j < depth; ++j) {
		for (int i = 0; i < width; ++i) {
			grid[std::size_t(j) * width + i] = sample(double(ex + i), double(ez + j));
		}
	}
	for (int j = 0; j < count_z; ++j) {
		for (int i = 0; i < count_x; ++i) {
			const int gx = i + int(x0 - ex);
			const int gz = j + int(z0 - ez);
			const std::size_t at = std::size_t(gz) * width + gx;
			SurfacePoint p = grid[at];
			const int ox = gx & 1;
			const int oz = gz & 1;
			if (p.rock > 0.0f && (ox | oz)) {
				// The middle of a 2 m edge, or of the diagonal that splits the square.
				const std::size_t back = at - std::size_t(oz) * width - ox;
				const std::size_t ahead = at + std::size_t(oz) * width + ox;
				p.height += (0.5f * (grid[back].height + grid[ahead].height) - p.height) * 0.75f * p.rock;
			}
			out[std::size_t(j) * count_x + i] = p;
		}
	}
}

void WorldSurface::heights(std::int64_t x0, std::int64_t z0, int count, float *out) const {
	static thread_local std::vector<SurfacePoint> points;
	points.resize(std::size_t(count) * count);
	lattice(x0, z0, 1, count, count, points.data());
	for (std::size_t i = 0; i < points.size(); ++i) {
		out[i] = points[i].height;
	}
}

float WorldSurface::highest(double x0, double z0, double side) const {
	const double pixels = side / m_size * m_resolution;
	std::size_t level = 0;
	while (level + 1 < m_highest.size() && double(std::int64_t(1) << level) < pixels) {
		++level;
	}
	const int res = std::max(1, int((std::int64_t(m_resolution) + (std::int64_t(1) << level) - 1) >> level));
	const auto index = [&](double m) {
		const double p = std::clamp((m / m_size + 0.5) * m_resolution, 0.0, double(m_resolution) - 1.0);
		return std::min(res - 1, int(p) >> level);
	};
	float top = -1000.0f;
	for (int z = index(z0); z <= index(z0 + side); ++z) {
		for (int x = index(x0); x <= index(x0 + side); ++x) {
			top = std::max(top, m_highest[level][std::size_t(z) * res + x]);
		}
	}
	return top;
}

} // namespace unp::worldgen
