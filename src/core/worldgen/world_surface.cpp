// Only + - * / and sqrt (through noise and smoothstep) decide heights, never library functions
// whose results differ between systems, so every player's world is the same.

#include "core/worldgen/world_surface.h"

#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

constexpr double kEverything = 1e9; // relief of any fineness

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
		m_resolution(map.resolution()), m_size(map.side()), m_relief(map.settings().seed, map.side()) {
	Rng rng(map.settings().seed ^ 0x61C8864680B583EBull);
	m_coast_seed = rng.next_u32();
	m_ground_seed = rng.next_u32();
	m_rock_seed = rng.next_u32();
	m_dune_seed = rng.next_u32();
	m_scatter_seed = rng.next();
	m_dunes_turned = rng.uniform() < 0.5f;
	m_islet_seed = rng.next_u32();   // drawn last, so every other seed stays as it was
	const auto waves = [this](double meters) { return net_cells(m_size / meters); };
	m_islet_groups = waves(40000);
	m_islet_shape = waves(6000);
	m_islet_detail = waves(1400);
	m_cells = { waves(900), 0, waves(260), waves(46), waves(150), waves(520), waves(700), waves(140), waves(24), waves(7), waves(11), waves(4.5),
		waves(30), waves(12), waves(420), waves(900), waves(260), waves(240), waves(75), waves(2600) };
	// Pixels of large maps are kilometres wide: coasts wander between them at every scale down
	// to the 900 m that all maps have.
	const double pixel = m_size / m_resolution;
	m_cells.wander = waves(2.5 * pixel);
	m_wander = float(0.35 * pixel);
	m_wander_octaves = 0;
	for (double wave = 2.5 * pixel; wave > 1800.0; wave *= 0.5) {
		++m_wander_octaves;
	}

	m_layers.resize(map.pixel_count());
	for (std::size_t i = 0; i < m_layers.size(); ++i) {
		m_layers[i] = { map.shape()[i], map.arctic()[i], map.desert()[i], map.rugged()[i] };
	}

	// Highest ground around each pixel, then around ever larger squares of pixels. Fine ridges
	// and local detail can rise above what a map pixel shows, hence the margin.
	const int res = m_resolution;
	std::vector<float> level(m_layers.size());
	std::vector<float> sea(m_layers.size());
	const float safe = std::min(0.9f, (2.0f * m_wander + 120.0f) / (WorldMap::kShapeRange * float(m_size))); // from any coast
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			float top = -1000.0f;
			float wet = 0.0f;
			for (int dy = -2; dy <= 2; ++dy) {
				for (int dx = -2; dx <= 2; ++dx) {
					const float e = map.elevation()[wrapped_index(x + dx, y + dy, res)];
					top = std::max(top, e > 0.0f ? e * WorldMap::kMaxLandMeters * 1.3f + 60.0f : e * WorldMap::kMaxDepthMeters + 12.0f);
					wet = map.shape()[wrapped_index(x + dx, y + dy, res)] < safe ? 1.0f : wet;
					// Islets may stand in the sea off any coast (islets()).
					const float off = -map.shape()[wrapped_index(x + dx, y + dy, res)] * WorldMap::kShapeRange * float(m_size);
					if (off > 0.0f && off < kIsletsTo + 2.0f * float(pixel)) {
						top = std::max(top, kIsletTop);
					}
					// Where a pixel can't show the ridges, go by how high they could be.
					if (pixel > 1000.0 && map.shape()[wrapped_index(x + dx, y + dy, res)] > -0.01f) {
						GroundInput in;
						in.world_size = float(m_size);
						in.coast = in.cliff_edge = WorldMap::kShapeRange * in.world_size;
						in.desert = map.desert()[wrapped_index(x + dx, y + dy, res)];
						in.rugged = map.rugged()[wrapped_index(x + dx, y + dy, res)];
						in.relief = { 1.0f, 1.0f, 1.0f };
						top = std::max(top, shape_ground(in).height + 80.0f);
					}
				}
			}
			level[std::size_t(y) * res + x] = top;
			sea[std::size_t(y) * res + x] = wet;
		}
	}
	const auto build = [](std::vector<float> first, int side) {
		Pyramid out{ std::move(first) };
		while (side > 1) {
			const int half = (side + 1) / 2;
			const std::vector<float> &from = out.back();
			std::vector<float> to(std::size_t(half) * half, -1000.0f);
			for (int y = 0; y < side; ++y) {
				for (int x = 0; x < side; ++x) {
					float &t = to[std::size_t(y / 2) * half + x / 2];
					t = std::max(t, from[std::size_t(y) * side + x]);
				}
			}
			out.push_back(std::move(to));
			side = half;
		}
		return out;
	};
	m_highest = build(std::move(level), res);
	m_sea = build(std::move(sea), res);
}

WorldSurface::Layers WorldSurface::layers(double u, double v) const {
	const double px = (u + 0.5) * m_resolution - 0.5;
	const double pz = (v + 0.5) * m_resolution - 0.5;
	const double fx = std::floor(px);
	const double fz = std::floor(pz);
	float wx[4];
	float wz[4];
	spline_weights(std::clamp(float(px - fx), 0.0f, 1.0f), wx);
	spline_weights(std::clamp(float(pz - fz), 0.0f, 1.0f), wz);
	Layers out{ 0.0f, 0.0f, 0.0f, 0.0f };
	for (int j = 0; j < 4; ++j) {
		for (int i = 0; i < 4; ++i) {
			const Layers &l = m_layers[wrapped_index(int(fx) + i - 1, int(fz) + j - 1, m_resolution)];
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
float WorldSurface::dunes(double u, double v) const {
	// The wind blows along v, or along u. Crests bend along it.
	const auto noise = [this, u, v](std::uint32_t seed, int across, int along) {
		return m_dunes_turned ? net_noise(seed, u, v, along, across) : net_noise(seed, u, v, across, along);
	};
	double &along = m_dunes_turned ? u : v;
	along += double(net_shift(m_dune_seed, u, v, m_cells.bend)) * 70.0 / m_size;
	wrap_place(u, v, 1.0);
	const auto crest = [&](std::uint32_t seed, int cells_across, int cells_along) {
		const float n = 1.9f * (m_dunes_turned ? net_noise(seed, u, v, cells_along, cells_across) : net_noise(seed, u, v, cells_across, cells_along));
		const float c = std::max(0.0f, 1.0f - std::sqrt(n * n + 0.004f)); // rounded, not razor sharp
		return c * c;
	};
	const float tall = 8.0f + 9.0f * (1.0f + noise(m_dune_seed + 1u, m_cells.tall, m_cells.tall));
	return crest(m_dune_seed + 2u, m_cells.crest_across, m_cells.crest_along) * tall +
			crest(m_dune_seed + 3u, m_cells.ripple_across, m_cells.ripple_along) * 1.6f;
}

// Islets: islands from a few hundred metres to a few kilometres across, which the map is too
// coarse to hold (a pixel of an Earth-sized world is over ten kilometres wide). They stand in
// groups and chains off the coasts, the open-ocean islands' included, out to kIsletsTo, in some
// stretches of sea and not others. Like all ground they follow from the seed and the place.
float WorldSurface::islets(double u, double v, float sea, float &weight) const {
	weight = smoothstep(kIsletsFrom, 3.0f * kIsletsFrom, sea) * (1.0f - smoothstep(0.6f * kIsletsTo, kIsletsTo, sea));
	if (weight <= 0.0f) {
		return -1000.0f;
	}
	const float group = net_noise(m_islet_seed, u, v, m_islet_groups);
	weight *= smoothstep(0.05f, 0.35f, group);
	if (weight <= 0.0f) {
		return -1000.0f;
	}
	// Chains: the shape noise is stretched one way in some groups and the other way in others.
	const bool along_u = net_noise(m_islet_seed + 3u, u, v, m_islet_groups) > 0.0f;
	const int a = m_islet_shape;
	const int b = std::max(2, m_islet_shape / 3);
	const float shape = net_noise(m_islet_seed + 1u, u, v, along_u ? b : a, along_u ? a : b) * 0.75f +
			net_noise(m_islet_seed + 2u, u, v, m_islet_detail) * 0.25f;
	// The coast where `shape` is 0.38; about 1 m higher for every 0.003 above it.
	return (shape - 0.38f) * 330.0f + 25.0f * smoothstep(0.35f, 0.6f, group);
}

SurfacePoint WorldSurface::sample(double x, double z) const {
	wrap_place(x, z, m_size);
	const double u = x / m_size;
	const double v = z / m_size;
	const Layers l = layers(u, v);
	GroundInput in;
	in.world_size = float(m_size);
	in.coast = l.shape * WorldMap::kShapeRange * in.world_size;
	in.arctic = l.arctic;
	in.desert = l.desert;
	in.rugged = l.rugged;
	// Coasts wander a little between map pixels.
	if (m_wander_octaves > 0 && std::fabs(in.coast) < 6.0f * m_wander) {
		in.coast += (1.0f - smoothstep(3.0f * m_wander, 6.0f * m_wander, std::fabs(in.coast))) * m_wander *
				net_fbm(m_coast_seed + 7u, u, v, m_cells.wander, m_wander_octaves);
	}
	const float coastal = 1.0f - smoothstep(1500.0f, 3000.0f, std::fabs(in.coast));
	if (coastal > 0.0f) {
		in.coast += coastal * 35.0f * net_fbm(m_coast_seed, u, v, m_cells.coast, 2);
	}
	const float from_coast = std::fabs(in.coast);
	in.cliff_edge = in.coast;
	const bool cliffs = from_coast < 150.0f && in.rugged > 0.36f;
	if (cliffs) {
		// Nothing narrower than a few metres: the ground's triangles couldn't show it.
		const auto cut = [](float noise, float from, float narrow, float more) {
			return narrow * smoothstep(from, from + 0.04f, noise) + more * smoothstep(from, from + 0.4f, noise);
		};
		// Broad bays and headlands, small bulges, now and then a gully or a ledge.
		in.cliff_edge += 22.0f * net_noise(m_rock_seed, u, v, m_cells.bay) + 3.4f * net_noise(m_rock_seed + 1u, u, v, m_cells.bulge) +
				0.6f * net_noise(m_rock_seed + 6u, u, v, m_cells.stone);
		in.gully = cut(net_noise(m_rock_seed + 4u, u, v, m_cells.gully), 0.34f, 8.0f, 22.0f);
		in.ledges[0] = cut(net_noise(m_rock_seed + 5u, u, v, m_cells.ledge), 0.15f, 5.0f, 6.0f);
		in.ledges[1] = cut(net_noise(m_rock_seed + 7u, u, v, m_cells.ledge), 0.2f, 4.0f, 5.0f);
		// They climb and sink along the cliff.
		in.ledge_at[0] = 0.36f + 0.22f * std::clamp(net_noise(m_rock_seed + 8u, u, v, m_cells.bay), -1.0f, 1.0f);
		in.ledge_at[1] = 0.74f + 0.14f * std::clamp(net_noise(m_rock_seed + 9u, u, v, m_cells.bay), -1.0f, 1.0f);
	}
	in.relief.hills = 0.5f;
	if (in.coast > 0.0f || cliffs) { // a cliff goes on below the water, as high as its mountain makes it
		in.relief = sample_relief(m_relief, u, v, kEverything, in.rugged);
	}
	Ground ground = shape_ground(in);
	if (in.coast < -kIsletsFrom && in.coast > -kIsletsTo) {
		float weight = 0.0f;
		const float islet = islets(u, v, -in.coast, weight);
		if (weight > 0.0f && islet > ground.height) {
			ground.height += (std::min(islet, kIsletTop - 10.0f) - ground.height) * weight;
		}
	}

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
			(2.2f * net_fbm(m_ground_seed, u, v, m_cells.swell, 2) + 0.9f * net_fbm(m_ground_seed + 11u, u, v, m_cells.dip, 2));
	float bumps = 0.22f * net_noise(m_ground_seed + 21u, u, v, m_cells.bump) + 0.1f * net_noise(m_ground_seed + 22u, u, v, m_cells.pebble);
	if (l.arctic > 0.0f) {
		bumps += l.arctic * (0.36f * net_noise(m_ground_seed + 23u, u, v, m_cells.lump) + 0.16f * net_noise(m_ground_seed + 24u, u, v, m_cells.knob));
	}
	uneven += bumps * calm * (0.3f + 0.7f * inland);
	if (l.desert > 0.3f && in.coast > 200.0f) {
		const float amount = smoothstep(0.3f, 0.75f, l.desert) * smoothstep(0.07f, 0.2f, l.rugged) *
				smoothstep(200.0f, 900.0f, in.coast) * (1.0f - out.rock);
		if (amount > 0.0f) {
			uneven += amount * dunes(u, v);
		}
	}
	if (out.rock > 0.0f) {
		// Less on cliffs: there the bulges shape the rock.
		uneven += out.rock * (1.0f - 0.85f * out.cliff) *
				(3.2f * net_noise(m_rock_seed + 2u, u, v, m_cells.boulder) + 1.3f * net_noise(m_rock_seed + 3u, u, v, m_cells.stone)) *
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
				p.height += (0.5f * (grid[back].height + grid[ahead].height) - p.height) * 0.75f * p.rock * (1.0f - p.cliff);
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

float WorldSurface::look_up(const Pyramid &pyramid, double x0, double z0, double side) const {
	const double pixels = side / m_size * m_resolution;
	std::size_t level = 0;
	while (level + 1 < pyramid.size() && double(std::int64_t(1) << level) < pixels) {
		++level;
	}
	const int res = std::max(1, int((std::int64_t(m_resolution) + (std::int64_t(1) << level) - 1) >> level));
	// At most two pixels of that level either way; past the edges the map goes on.
	const auto first = [&](double m) { return std::int64_t(std::floor((m / m_size + 0.5) * m_resolution)); };
	const std::int64_t span = std::int64_t(1) << level;
	float top = -1000.0f;
	const auto look = [&](std::int64_t x, std::int64_t z) {
		wrap_cell(x, z, m_resolution);
		top = std::max(top, pyramid[level][std::size_t(z >> level) * res + std::size_t(x >> level)]);
	};
	const std::int64_t x1 = first(x0 + side);
	const std::int64_t z1 = first(z0 + side);
	for (std::int64_t z = first(z0);; z = std::min(z + span, z1)) {
		for (std::int64_t x = first(x0);; x = std::min(x + span, x1)) {
			look(x, z);
			if (x == x1) {
				break;
			}
		}
		if (z == z1) {
			break;
		}
	}
	return top;
}

} // namespace unp::worldgen
