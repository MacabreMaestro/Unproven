// Only + - * / and sqrt (through noise and smoothstep) decide heights, never library functions
// whose results differ between systems, so every player's world is the same.

#include "core/worldgen/world_surface.h"

#include "core/structures/structure_plan.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/stone_shape.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

// Views coarser than this (metres between points) show the land as if nobody had levelled it.
constexpr double kLevelledTo = 16.0;
constexpr double kEverything = 1e9; // relief of any fineness
// A mountain range at least this large (km² of WorldMap::mountain pixels) may have a volcano.
constexpr double kVolcanoRangeKm2 = 1000.0;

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
std::int64_t floor_div(std::int64_t v, std::int64_t by) { return v >= 0 ? v / by : -((by - 1 - v) / by); }

} // namespace

WorldSurface::WorldSurface(const WorldMap &map) :
		m_resolution(map.resolution()), m_size(map.side()), m_relief(map.settings().seed, map.side()), m_sea_floor(map.settings().seed, map.side()) {
	Rng rng(map.settings().seed ^ 0x61C8864680B583EBull);
	m_coast_seed = rng.next_u32();
	m_ground_seed = rng.next_u32();
	m_rock_seed = rng.next_u32();
	m_dune_seed = rng.next_u32();
	m_scatter_seed = rng.next();
	m_dunes_turned = rng.uniform() < 0.5f;
	m_islet_seed = rng.next_u32();   // drawn last, so every other seed stays as it was
	m_ice_seed = rng.next_u32();
	const auto waves = [this](double meters) { return net_cells(m_size / meters); };
	m_islet_groups = waves(40000);
	m_islet_shape = waves(6000);
	m_islet_detail = waves(1400);
	m_shelf_kind = waves(30000);
	m_shelf_height = waves(60000);
	m_shelf_wave = waves(700);
	m_crack_lines = waves(900);
	m_crack_fine = waves(380);
	m_crack_pieces = waves(1100);
	m_crack_size = waves(5000);
	m_world_seed = map.settings().seed;
	m_mesa_seed = rng.next_u32();
	m_mesa_groups = waves(16000);
	m_mesa_wide = waves(1900);
	m_mesa_small = waves(420);
	m_mesa_height = waves(3000);
	m_mesa_edge = waves(60);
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
	const std::vector<float> coast = coast_distance(map.shape(), m_resolution); // further out than the map's shape layer tells
	parallel_rows(m_resolution, [&](int begin, int end) {
		const std::vector<float> ranges = mountain_ranges(map, 0, begin, m_resolution, end);
		const std::size_t first = std::size_t(begin) * m_resolution;
		for (std::size_t i = first; i < std::size_t(end) * m_resolution; ++i) {
			m_layers[i] = { map.shape()[i], map.arctic()[i], map.desert()[i], map.rugged()[i], std::max(0.0f, -coast[i]) * float(m_size), map.rainforest()[i], ranges[i - first] };
		}
	});
	// Distances have sharp creases where two coasts are equally far: those are evened out, the
	// more the further out.
	for (int pass = 0; pass < 2; ++pass) {
		std::vector<float> row(m_layers.size());
		for (const bool across : { true, false }) {
			const int reach = m_resolution / 64;
			parallel_rows(m_resolution, [&](int begin, int end) {
				std::vector<double> sums(std::size_t(m_resolution + 2 * reach) + 1, 0.0);
				for (int line = begin; line < end; ++line) {
					for (int k = -reach; k < m_resolution + reach; ++k) {
						const std::size_t at = across ? wrapped_index(k, line, m_resolution) : wrapped_index(line, k, m_resolution);
						sums[std::size_t(k + reach) + 1] = sums[std::size_t(k + reach)] + double(m_layers[at].out);
					}
					for (int k = 0; k < m_resolution; ++k) {
						const std::size_t at = across ? std::size_t(line) * m_resolution + k : std::size_t(k) * m_resolution + line;
						row[at] = float((sums[std::size_t(k + 2 * reach) + 1] - sums[std::size_t(k)]) / double(2 * reach + 1));
					}
				}
			});
			const float far = 2.5f * float(reach) * float(m_size) / float(m_resolution);
			for (std::size_t i = 0; i < m_layers.size(); ++i) {
				const float out = m_layers[i].out;
				m_layers[i].out += (row[i] - out) * smoothstep(0.5f * far, far, out);
			}
		}
	}

	m_fjords = std::make_unique<const Fjords>(m_ice_seed + 10u, m_size, [this](double x, double z) {
		const Layers l = layers(x / m_size, z / m_size);
		return Fjords::Land{ coast_at(x / m_size, z / m_size, l), l.arctic, l.rugged };
	});

	// Highest ground around each pixel, then around ever larger squares of pixels. Fine ridges
	// and local detail can rise above what a map pixel shows, hence the margin.
	const int res = m_resolution;
	std::vector<float> level(m_layers.size());
	std::vector<float> sea(m_layers.size());
	const float safe = std::min(0.9f, (2.0f * m_wander + 120.0f) / (WorldMap::kShapeRange * float(m_size))); // from any coast
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const float e = map.elevation()[i];
			float top = e > 0.0f ? e * WorldMap::kMaxLandMeters * 1.3f + 60.0f : e * WorldMap::kMaxDepthMeters + 12.0f;
			float wet = map.shape()[i] < safe ? 1.0f : 0.0f;
			// Islets may stand in the sea off any coast (islets()).
			const float off = -map.shape()[i] * WorldMap::kShapeRange * float(m_size);
			if (off > 0.0f && off < kIsletsTo + 2.0f * float(pixel)) {
				top = std::max(top, kIsletTop);
			}
			// Arctic coasts: ice shelves stand above the land.
			if (map.arctic()[i] > 0.3f && off > -kShelfReach - 2.0f * float(pixel)) {
				top = std::max(top, kShelfTop + 8.0f);
			}
			// Where a pixel can't show the ridges, go by how high they could be.
			if (pixel > 1000.0 && map.shape()[i] > -0.01f) {
				GroundInput in;
				in.world_size = float(m_size);
				in.coast = in.cliff_edge = WorldMap::kShapeRange * in.world_size;
				in.desert = map.desert()[i];
				in.rugged = map.rugged()[i];
				in.range = m_layers[i].range;
				in.relief = { 1.0f, 1.0f, 1.0f };
				top = std::max(top, shape_ground(in).height + 80.0f);
			}
			top += map.desert()[i] > 0.3f && e > 0.0f ? kMesaTop : 0.0f;
			level[i] = top;
			sea[i] = wet;
		}
	});
	for (const Fjords::Arm &arm : m_fjords->arms()) {
		for (const Fjords::Point &p : arm.points) {
			const int cx = int((p.x / m_size + 0.5) * res), cz = int((p.z / m_size + 0.5) * res);
			const int reach = int(400.0 / pixel);
			for (int dz = -reach; dz <= reach; ++dz) {
				for (int dx = -reach; dx <= reach; ++dx) {
					sea[wrapped_index(cx + dx, cz + dz, res)] = 1.0f;
				}
			}
		}
	}
	// The highest of the 5 x 5 pixels around each: first across, then down.
	for (std::vector<float> *layer : { &level, &sea }) {
		for (const bool across : { true, false }) {
			const std::vector<float> from = *layer;
			parallel_rows(res, [&](int begin, int end) {
				for (int y = begin; y < end; ++y) {
					for (int x = 0; x < res; ++x) {
						float most = -1000.0f;
						for (int d = -2; d <= 2; ++d) {
							most = std::max(most, from[across ? wrapped_index(x + d, y, res) : wrapped_index(x, y + d, res)]);
						}
						(*layer)[std::size_t(y) * res + x] = most;
					}
				}
			});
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
	// Volcanoes stand above all that.
	place_volcanoes(map);
	for (const Volcano &v : m_volcanoes) {
		const int reach = int(v.radius / pixel) + 3;
		const int cx = int((v.x / m_size + 0.5) * res);
		const int cz = int((v.z / m_size + 0.5) * res);
		for (int dy = -reach; dy <= reach; ++dy) {
			for (int dx = -reach; dx <= reach; ++dx) {
				float &top = level[wrapped_index(cx + dx, cz + dy, res)];
				top += v.height + 40.0f;
			}
		}
	}
	m_highest = build(std::move(level), res);
	m_sea = build(std::move(sea), res);
	auto basins = std::make_unique<const Basins>(map, [this](double x, double z) {
		float bumps = 0.0f;
		return dry(x, z, bumps).height;
	});
	if (!basins->empty()) {
		m_basins = std::move(basins);
	}
	m_waters = std::make_unique<const Waters>(map, m_volcanoes, m_basins.get(), [this](double x, double z, float *uneven) {
		wrap_place(x, z, m_size);
		float bumps = 0.0f;
		const SurfacePoint p = dry(x, z, bumps);
		if (uneven != nullptr) {
			*uneven = bumps;
		}
		return p;
	});
	m_structures = std::make_unique<const structures::StructurePlan>(map, *this);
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
	Layers out{ 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };
	for (int j = 0; j < 4; ++j) {
		for (int i = 0; i < 4; ++i) {
			const Layers &l = m_layers[wrapped_index(int(fx) + i - 1, int(fz) + j - 1, m_resolution)];
			const float w = wz[j] * wx[i];
			out.shape += l.shape * w;
			out.arctic += l.arctic * w;
			out.desert += l.desert * w;
			out.rugged += l.rugged * w;
			out.out += l.out * w;
			out.rainforest += l.rainforest * w;
			out.range += l.range * w;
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
	// (blended where the one meets the other, so the ground never jumps)
	const float along_u = smoothstep(-0.15f, 0.15f, net_noise(m_islet_seed + 3u, u, v, m_islet_groups));
	const int a = m_islet_shape;
	const int b = std::max(2, m_islet_shape / 3);
	float stretched = 0.0f;
	if (along_u > 0.0f) {
		stretched += along_u * net_noise(m_islet_seed + 1u, u, v, b, a);
	}
	if (along_u < 1.0f) {
		stretched += (1.0f - along_u) * net_noise(m_islet_seed + 1u, u, v, a, b);
	}
	const float shape = stretched * 0.75f + net_noise(m_islet_seed + 2u, u, v, m_islet_detail) * 0.25f;
	// The coast where `shape` is 0.38; about 1 m higher for every 0.003 above it.
	return (shape - 0.38f) * 330.0f + 25.0f * smoothstep(0.35f, 0.6f, group);
}

// Desert rock: what is left standing of a layer of stone that once covered everything. Broad mesas
// with flat tops and stepped, upright sides over a skirt of rubble, and slim buttes and pillars
// around them.
float WorldSurface::mesas(double u, double v, float &near, float &face, float &top) const {
	near = 0.0f;
	top = 0.0f;
	face = 0.0f;
	const float group = smoothstep(-0.02f, 0.2f, net_noise(m_mesa_seed, u, v, m_mesa_groups));
	if (group <= 0.0f) {
		return 0.0f;
	}
	const float edge = 7.0f * net_noise(m_mesa_seed + 4u, u, v, m_mesa_edge) + 2.5f * net_noise(m_mesa_seed + 5u, u, v, m_mesa_edge * 4);
	const float level = 0.5f + net_noise(m_mesa_seed + 3u, u, v, m_mesa_height); // of the tops, about 0..1
	float height = 0.0f;
	// `in`: metres inside the foot of the face, roughly.
	const auto stand = [&](float in, float tall, float skirt, float ledge) {
		near = std::max(near, smoothstep(-2.2f * skirt, -0.6f * skirt, in));
		if (in <= -skirt) {
			return;
		}
		// Rubble at the foot, a face, a ledge, and the last step up to the flat top.
		const float rubble = 1.0f + std::min(in, 0.0f) / skirt;
		const float step = std::clamp(in / 9.0f, 0.0f, 1.0f);
		const float last = std::clamp((in - 9.0f - ledge) / 6.0f, 0.0f, 1.0f);
		const float stands = tall * (0.24f * rubble * rubble + 0.5f * step + 0.26f * last);
		if (stands > height) {
			height = stands;
			top = tall;
			face = in > -4.0f ? 1.0f - smoothstep(20.0f + ledge, 34.0f + ledge, in) : 0.0f;
		}
	};
	const float wide = net_fbm(m_mesa_seed + 1u, u, v, m_mesa_wide, 2) - 0.27f - 0.4f * (1.0f - group);
	stand(wide * 640.0f + edge, 45.0f + 85.0f * std::clamp(level, 0.0f, 1.0f), 46.0f, 16.0f);
	const float slim = net_noise(m_mesa_seed + 2u, u, v, m_mesa_small) - 0.46f - 0.4f * (1.0f - group);
	stand(slim * 170.0f + 0.6f * edge, 22.0f + 60.0f * std::clamp(1.1f - level, 0.0f, 1.0f), 24.0f, 5.0f);
	return std::min(height, kMesaTop - 10.0f);
}

// Ice shelves: where arctic land meets the sea, a broad sheet of ice some 40 to 90 metres thick
// covers the low ground, flat on top apart from gentle waves. About five sixths of such coasts
// end in a sheer, craggy ice cliff standing on the sea floor; the rest slope gently down to the
// water. Inland the shelf thins out onto the land; mountains stand up through it.
float WorldSurface::ice_shelf(double u, double v, float coast, float arctic, float ground, float &face, float &top) const {
	face = 0.0f;
	top = 0.0f;
	const float cold = smoothstep(0.55f, 0.8f, arctic);
	if (cold <= 0.0f || coast < -600.0f || coast > kShelfReach) {
		return -1000.0f;
	}
	const float kind = net_noise(m_ice_seed, u, v, m_shelf_kind);
	const float cliff = smoothstep(-0.5f, -0.38f, kind);   // most coasts: a cliff
	const float height = 40.0f + 45.0f * smoothstep(-0.4f, 0.5f, net_noise(m_ice_seed + 1u, u, v, m_shelf_height)) +
			1.6f * net_fbm(m_ice_seed + 2u, u, v, m_shelf_wave, 2);
	const float reach = kShelfReach * (0.4f + 0.6f * smoothstep(-0.5f, 0.5f, net_noise(m_ice_seed + 3u, u, v, m_shelf_height)));
	const float thin = 1.0f - smoothstep(0.55f * reach, reach, coast);
	// The cliff: a few metres from the sea to the top, its edge craggy along the coast. One
	// smooth function from the sea floor to the shelf top, so the ground never jumps.
	const float crag = 6.0f * net_noise(m_ice_seed + 4u, u, v, m_shelf_wave * 4) + 2.5f * net_noise(m_ice_seed + 5u, u, v, m_shelf_wave * 16);
	const float c = coast + crag;
	const float wall = smoothstep(-2.0f, 3.0f, c);
	const float on_top = std::max(height, ground);   // mountains stand up through it
	// Under the water the cliff goes down to its foot, some 45 m, then the sea floor as it was.
	const float below = std::min(ground, -45.0f * (1.0f - smoothstep(0.0f, 500.0f, -coast)));
	const float cliff_h = below + (on_top - below) * wall;
	const float slope = smoothstep(0.0f, 900.0f, coast);
	const float slope_h = ground + std::max(0.0f, height - ground) * slope;
	const float shaped = slope_h + (cliff_h - slope_h) * cliff;
	top = cold * thin * (cliff * wall + (1.0f - cliff) * slope) * (1.0f - smoothstep(0.0f, 45.0f, ground - height)); // no ice, and so no cracks, on the mountains
	face = cold * cliff * (smoothstep(-6.0f, -1.0f, c) * (1.0f - smoothstep(3.0f, 12.0f, c)) +
			(coast < 0.0f ? 1.0f - smoothstep(0.0f, 40.0f, -coast) : 0.0f));
	face = std::min(face, 1.0f);
	return ground + (shaped - ground) * cold * thin;
}

// Crevasses: cracks in the shelf ice, winding this way and that and narrowing to nothing at
// both ends. Most are narrow enough to step over; now and then a wide one (up to about 15 m)
// runs for several hundred metres. The fine ones need the 1 m ground near the player to show.
float WorldSurface::crevasse(double u, double v, float shelf) const {
	if (shelf < 0.5f) {
		return 0.0f;
	}
	const float pieces = net_noise(m_ice_seed + 21u, u, v, m_crack_pieces);
	const float there = smoothstep(0.2f, 0.45f, pieces) * smoothstep(0.5f, 0.8f, shelf);
	if (there <= 0.0f) {
		return 0.0f;
	}
	// Wide ones where this noise is high, narrow ones elsewhere, blended so nothing jumps.
	const float wide = smoothstep(0.25f, 0.45f, net_noise(m_ice_seed + 22u, u, v, m_crack_size));
	const auto crack = [&](int cells, std::uint32_t salt, float half, float deep) {
		// Along the zero line of a noise: metres from it, roughly (its slope is about 2.5 a cell).
		const float off = std::fabs(net_noise(m_ice_seed + salt, u, v, cells)) * float(m_size) / float(cells) / 2.5f;
		const float h = there * half;
		if (h <= 0.0f || off >= h) {
			return 0.0f;
		}
		const float t = off / h;
		return deep * there * (1.0f - t * t);
	};
	float depth = 0.0f;
	if (wide > 0.0f) {
		depth = std::max(depth, wide * crack(m_crack_lines, 23u, 7.0f, 22.0f));
	}
	if (wide < 1.0f) {
		depth = std::max(depth, (1.0f - wide) * crack(m_crack_fine, 24u, 0.9f, 6.0f));
	}
	return depth;
}

// Volcanoes come only from the map: one for every area drawn as a volcano (WorldMap::features),
// which can only be drawn on mountains (MapPainter). Each finds the top of the mountain under it
// and cuts its crater there, sized to the mountain: small volcanoes have craters a large share of
// their width, large ones medium ones. The mountain's own flanks stay; near the top they are
// drawn up into the rim. Placed before anything else asks for the ground, so dry() still gives
// it without them.
void WorldSurface::place_volcanoes(const WorldMap &map) {
	const int res = m_resolution;
	const double pixel = m_size / res;
	const auto ground = [this](double x, double z) {
		wrap_place(x, z, m_size);
		float uneven = 0.0f;
		return dry(x, z, uneven).height;
	};
	// A crater in the top of the mountain at (top_x, top_z), whose part shaped reaches about
	// `radius` out, at most `widest`.
	const auto make = [&](double top_x, double top_z, float top, float radius, float widest) {
		for (const double spacing : { pixel / 3.0, pixel / 12.0 }) {
			const double cx = top_x, cz = top_z;
			for (int j = -4; j <= 4; ++j) {
				for (int i = -4; i <= 4; ++i) {
					const float h = ground(cx + i * spacing, cz + j * spacing);
					if (h > top) {
						top = h;
						top_x = cx + i * spacing;
						top_z = cz + j * spacing;
					}
				}
			}
		}
		Volcano v{};
		v.x = top_x;
		v.z = top_z;
		v.radius = radius;
		v.crater = v.radius * (0.42f - 0.18f * smoothstep(1200.0f, 6000.0f, v.radius));
		// The rim: a little below the top, about as high as the mountain is that far out, so the
		// crater is cut into it. The cone below it reaches out as far as it takes to come down to
		// the ground round about at slopes of about 30 degrees on average, so it merges into the
		// mountain's own flanks however tall the mountain is.
		const auto ring = [&](double out) {
			float sum = 0.0f;
			for (int k = 0; k < 24; ++k) {
				const double a = k * (6.283185307 / 24.0);
				sum += ground(v.x + std::cos(a) * out, v.z + std::sin(a) * out) / 24.0f;
			}
			return sum;
		};
		const float around = ring(v.crater);
		const float rim = around + 0.35f * (top - around) + std::min(25.0f, 0.05f * v.crater);
		for (int k = 0; k < 2; ++k) {
			v.base = std::min(ring(v.radius), rim - 60.0f);
			v.radius = std::clamp(std::max(v.radius, v.crater + 1.7f * (rim - v.base)), v.radius, widest);
		}
		v.base = std::min(ring(v.radius), rim - 60.0f);
		v.height = rim - v.base;
		v.depth = std::min(0.42f * v.crater, 0.55f * v.height);
		const double edge = m_size * 0.5 - 2.0 * v.radius;   // not by the map's edge, where the world turns over
		const bool apart = std::none_of(m_volcanoes.begin(), m_volcanoes.end(), [&](const Volcano &o) {
			const double gap = 1.5 * double(o.radius + v.radius);
			return (o.x - v.x) * (o.x - v.x) + (o.z - v.z) * (o.z - v.z) < gap * gap;
		});
		if (std::fabs(v.x) < edge && std::fabs(v.z) < edge && top > 0.0f && apart) {
			m_volcanoes.push_back(v);
			return true;
		}
		return false;
	};
	// The highest of some of the pixels of an area (with the ground's own detail).
	const auto highest = [&](const std::vector<std::size_t> &area, double &top_x, double &top_z) {
		const std::size_t step = std::max<std::size_t>(1, area.size() / 2048);
		float top = -1e9f;
		for (std::size_t k = 0; k < area.size(); k += step) {
			if (map.feature(area[k]) == Feature::Bare) {
				continue;
			}
			const double x = ((double(area[k] % res) + 0.5) / res - 0.5) * m_size;
			const double z = ((double(area[k] / res) + 0.5) / res - 0.5) * m_size;
			const float h = ground(x, z);
			if (h > top) {
				top = h;
				top_x = x;
				top_z = z;
			}
		}
		return top;
	};
	// The areas of pixels where `in` holds, one after another (8 neighbours; not round the edge).
	std::vector<std::uint8_t> seen(map.features().size(), 0);
	std::vector<std::size_t> area;
	const auto each_area = [&](const auto &in, const auto &use) {
		std::fill(seen.begin(), seen.end(), std::uint8_t(0));
		for (std::size_t start = 0; start < seen.size(); ++start) {
			if (seen[start] || !in(start)) {
				continue;
			}
			area.assign(1, start);
			seen[start] = 1;
			for (std::size_t k = 0; k < area.size(); ++k) {
				const int x = int(area[k] % res);
				const int y = int(area[k] / res);
				for (int dy = -1; dy <= 1; ++dy) {
					for (int dx = -1; dx <= 1; ++dx) {
						if (x + dx < 0 || y + dy < 0 || x + dx >= res || y + dy >= res) {
							continue;
						}
						const std::size_t n = std::size_t(y + dy) * res + (x + dx);
						if (!seen[n] && in(n)) {
							seen[n] = 1;
							area.push_back(n);
						}
					}
				}
			}
			use(area);
		}
	};
	// Drawn: one for every area drawn as a volcano, as broad as the area. Only on a mountain (maps
	// drawn before volcanoes had to be may have them elsewhere).
	each_area([&](std::size_t i) { return map.feature(i) == Feature::Volcano; }, [&](const std::vector<std::size_t> &drawn) {
		if (m_volcanoes.size() >= 128 || std::none_of(drawn.begin(), drawn.end(), [&](std::size_t i) { return map.mountain(i); })) {
			return;
		}
		double top_x = 0.0, top_z = 0.0;
		const float top = highest(drawn, top_x, top_z);
		make(top_x, top_z, top, std::clamp(float(std::sqrt(double(drawn.size()) / 3.14159265) * pixel), 600.0f, 9000.0f), 12000.0f);
	});
	// Of the world's own: a large mountain range may have one, at its highest; the largest range is
	// the likeliest. One or two on most worlds of the usual size, a few more on much larger ones.
	// Smaller than most drawn ones. Not where the map says none (Feature::Bare), nor too near one
	// drawn.
	struct Range {
		std::size_t pixels;
		double top_x, top_z;
		float top;
	};
	std::vector<Range> ranges;
	const double pixel_km2 = (pixel / 1000.0) * (pixel / 1000.0);
	each_area([&](std::size_t i) { return map.mountain(i); }, [&](const std::vector<std::size_t> &range) {
		if (double(range.size()) * pixel_km2 >= kVolcanoRangeKm2) {
			Range r{ range.size(), 0.0, 0.0, 0.0f };
			r.top = highest(range, r.top_x, r.top_z);
			ranges.push_back(r);
		}
	});
	std::sort(ranges.begin(), ranges.end(), [](const Range &a, const Range &b) { return a.pixels > b.pixels || (a.pixels == b.pixels && a.top > b.top); });
	Rng rng(map.settings().seed ^ 0x766F6C63616E6F65ull);
	const int most = 2 + int(m_size / 2.5e6);
	int made = 0;
	for (std::size_t k = 0; k < ranges.size() && made < most && m_volcanoes.size() < 128; ++k) {
		const double km2 = double(ranges[k].pixels) * pixel_km2;
		const float chance = k == 0 ? 0.8f : 0.5f * float(std::min(1.0, km2 / (2.0 * kVolcanoRangeKm2)));
		// (One random number a statement: C++ leaves the order within one open, and compilers differ.)
		const float roll = rng.uniform();
		const float radius = rng.range(800.0f, 2000.0f);
		if (roll < chance && ranges[k].top > -1e8f && make(ranges[k].top_x, ranges[k].top_z, ranges[k].top, radius, 5000.0f)) {
			++made;
		}
	}
}

float WorldSurface::with_volcanoes(double x, double z, float ground, float &rock, float &black) const {
	for (const Volcano &v : m_volcanoes) {
		const double dx = x - v.x;
		const double dz = z - v.z;
		if (std::fabs(dx) >= v.radius || std::fabs(dz) >= v.radius) {
			continue;
		}
		const float r = float(std::sqrt(dx * dx + dz * dz));
		if (r >= v.radius) {
			continue;
		}
		const float rim = v.base + v.height;
		if (r < v.crater) {
			// A bowl, its floor nearly flat, rounded at the rim.
			const float q = r / v.crater;
			const float in = 1.0f - q * q;
			ground = rim - v.depth * in * (2.0f - in);
		} else {
			// The cone, steepest under the rim, flattening toward its foot; where the mountain's own
			// ridges stand above it they stay, but near the rim nothing stands above the rim (the
			// top that the crater took). Toward the foot it gives way to the mountain.
			const float out = r - v.crater;
			const float s = 1.0f - out / (v.radius - v.crater);
			const float cone = v.base + v.height * std::pow(s, 1.3f);
			const float own = 1.0f - smoothstep(0.6f, 1.0f, 1.0f - s);
			const float shaped = std::min(std::max(ground, cone), rim + 0.85f * out);
			ground += (shaped - ground) * own;
		}
		// Craggy: in the crater and over its rim, coarse pits and gullies with sharp edges (only
		// ever cut down, so the rim stays where it is).
		const float craggy = 1.0f - smoothstep(1.1f, 1.7f, r / v.crater);
		if (craggy > 0.0f) {
			const std::uint32_t seed = 0x63726167u ^ std::uint32_t(std::int64_t(v.x) * 73856093) ^ std::uint32_t(std::int64_t(v.z) * 19349663);
			const float crags = ridged_fbm(seed, x / 110.0, z / 110.0, 2);
			ground -= std::min(0.16f * v.depth, 36.0f) * craggy * (1.0f - crags);   // sharp crests left standing
		}
		rock = std::max(rock, 1.0f - smoothstep(0.5f, 0.8f, r / v.radius));
		black = std::max(black, 1.0f - smoothstep(0.5f, 0.75f, r / v.radius));   // a little beyond terrain.gdshader's
	}
	return ground;
}

WorldSurface::~WorldSurface() = default;

SurfacePoint WorldSurface::sample(double x, double z, double finest) const {
	SurfacePoint p = natural(x, z, finest);
	wrap_place(x, z, m_size);
	p.settled = m_structures->settled(x, z);
	if (finest <= kLevelledTo) {
		m_structures->shape(x, z, p, finest <= 2.0);
	}
	return p;
}

SurfacePoint WorldSurface::natural(double x, double z, double finest) const {
	wrap_place(x, z, m_size);
	float uneven = 0.0f;
	SurfacePoint p = dry(x, z, uneven);
	m_waters->carve(x, z, uneven, float(finest), p);
	return p;
}

bool WorldSurface::inland_water(double x, double z, InlandWater &out) const {
	const bool turned = wrap_place(x, z, m_size);
	if (!m_waters->at(x, z, out)) {
		return false;
	}
	if (turned) {
		out.flow_x = -out.flow_x;
		out.flow_z = -out.flow_z;
	}
	return true;
}

// As the ground is painted (terrain.gdshader): beaches, snow on high mountains, mud by the water.
GroundMix WorldSurface::mix(double x, double z) const {
	const SurfacePoint p = sample(x, z);
	GroundMix out;
	out.hard = 0.0f, out.soil = 1.0f;
	const auto put = [&out](float GroundMix::*kind, float share) {
		share = std::clamp(share, 0.0f, 1.0f);
		for (float GroundMix::*one : { &GroundMix::hard, &GroundMix::soil, &GroundMix::sand, &GroundMix::snow, &GroundMix::mud, &GroundMix::ice }) {
			out.*one *= 1.0f - share;
		}
		out.*kind += share;
	};
	put(&GroundMix::sand, p.desert * (1.0f - p.oasis));
	put(&GroundMix::snow, p.arctic);
	put(&GroundMix::sand, (1.0f - smoothstep(2.2f, 4.2f, p.height)) * (1.0f - p.cliff) * (1.0f - 0.8f * p.arctic));
	put(&GroundMix::mud, p.wet * (1.0f - p.arctic));
	put(&GroundMix::hard, std::max(p.rock, p.volcanic));
	const float snow_line = 900.0f + 4000.0f * p.desert;
	put(&GroundMix::snow, smoothstep(snow_line, snow_line + 250.0f, p.height) * (1.0f - p.volcanic));
	put(&GroundMix::ice, p.frozen);
	return out;
}

bool WorldSurface::reef_at(double x, double z, SeaCave &cave) const {
	wrap_place(x, z, m_size);
	// Neighbouring points ask for the same reef: its floor is kept.
	struct Floor {
		const WorldSurface *surface = nullptr;
		double x = 0.0, z = 0.0;
		float height = 0.0f;
	};
	static thread_local Floor last;
	return m_sea_floor.cave_near(x, z, [this](double cx, double cz) {
		if (last.surface != this || last.x != cx || last.z != cz) {
			float uneven = 0.0f;
			const SurfacePoint floor = without_reefs(cx, cz, uneven);
			last = { this, cx, cz, floor.arctic < 0.5f ? floor.height : 0.0f }; // none in the cold
		}
		return last.height;
	}, cave);
}

std::vector<SeaCave> WorldSurface::reefs_near(double x, double z, double radius) const {
	std::vector<SeaCave> out;
	constexpr double kCell = SeaFloor::kCaveCell;
	for (double cz = std::floor((z - radius) / kCell); cz <= std::floor((z + radius) / kCell); cz += 1.0) {
		for (double cx = std::floor((x - radius) / kCell); cx <= std::floor((x + radius) / kCell); cx += 1.0) {
			SeaCave cave;
			float uneven = 0.0f;
			if (!m_sea_floor.cave_in(int(cx), int(cz), cave)) {
				continue;
			}
			const SurfacePoint floor = without_reefs(cave.x, cave.z, uneven);
			if (floor.arctic < 0.5f && m_sea_floor.settle([&](double, double) { return floor.height; }, cave) &&
					(cave.x - x) * (cave.x - x) + (cave.z - z) * (cave.z - z) < (radius + double(cave.radius)) * (radius + double(cave.radius))) {
				out.push_back(cave);
			}
		}
	}
	return out;
}

SurfacePoint WorldSurface::dry(double x, double z, float &uneven) const {
	SurfacePoint p = without_reefs(x, z, uneven);
	SeaCave reef;
	if (p.height < -8.0f && reef_at(x, z, reef)) {
		p.height = SeaFloor::with_reef(reef, x, z, p.height, p.rock);
	}
	return p;
}

float WorldSurface::coast_at(double u, double v, const Layers &l) const {
	float coast = l.shape * WorldMap::kShapeRange * float(m_size);
	// Coasts wander a little between map pixels.
	if (m_wander_octaves > 0 && std::fabs(coast) < 6.0f * m_wander) {
		coast += (1.0f - smoothstep(3.0f * m_wander, 6.0f * m_wander, std::fabs(coast))) * m_wander *
				net_fbm(m_coast_seed + 7u, u, v, m_cells.wander, m_wander_octaves);
	}
	const float coastal = 1.0f - smoothstep(1500.0f, 3000.0f, std::fabs(coast));
	if (coastal > 0.0f) {
		coast += coastal * 35.0f * net_fbm(m_coast_seed, u, v, m_cells.coast, 2);
	}
	return coast;
}

// The big rocks that stand in a square, with the shapes they are drawn with (UnpTerrainView).
void WorldSurface::rocks(std::int64_t cell_x, std::int64_t cell_z, std::vector<GroundRock> &out) const {
	static_assert(kRockCell == ScatterCell::kSide);
	for (const BigRock &rock : big_rocks(*this, { std::int32_t(cell_x), std::int32_t(cell_z) })) {
		const ScatterItem &item = rock.item;
		const StoneShape &shape = stone_shape(rock.kind);
		const float c = std::cos(item.yaw) * item.scale;
		const float s = std::sin(item.yaw) * item.scale;
		GroundRock one;
		one.x = double(cell_x * kRockCell) + double(item.x);
		one.z = double(cell_z * kRockCell) + double(item.z);
		one.altitude = item.y;
		for (const StoneShape::Point &p : shape.points) {
			one.points.insert(one.points.end(), { c * p.x + s * p.z, item.scale * item.stretch * p.y, c * p.z - s * p.x });
		}
		for (const StoneShape::Triangle &t : shape.triangles) {
			one.triangles.insert(one.triangles.end(), { t.a, t.b, t.c });
		}
		out.push_back(std::move(one));
	}
}

SurfacePoint WorldSurface::without_reefs(double x, double z, float &uneven) const {
	const double u = x / m_size;
	const double v = z / m_size;
	const Layers l = layers(u, v);
	GroundInput in;
	in.world_size = float(m_size);
	in.coast = coast_at(u, v, l);
	if (l.arctic > 0.55f) {
		in.coast = m_fjords->coast(x, z, in.coast);
	}
	in.arctic = l.arctic;
	in.desert = l.desert;
	in.rugged = l.rugged;
	in.range = l.range;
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
	float sea_rock = 0.0f;
	if (in.coast < -60.0f) {
		const float out = -in.coast;
		const float range = WorldMap::kShapeRange * in.world_size;
		// The shape layer ends at `range`; from there the true distance takes over.
		const float far = out + std::max(l.out - out, 0.0f) * smoothstep(0.7f * range, 0.95f * range, out);
		if (ground.cliff < 1.0f) {
			ground.height += (sea_floor(far) - sea_floor(out)) * (1.0f - ground.cliff);
		}
		const SeaFloor::Shaped shaped = m_sea_floor.shape(u, v, far, ground.height);
		ground.height = shaped.height;
		sea_rock = shaped.rock;
	}
	if (in.coast < -kIsletsFrom && in.coast > -kIsletsTo) {
		float weight = 0.0f;
		float islet = islets(u, v, -in.coast, weight);
		islet *= islet < 0.0f ? 1.0f - islet / 120.0f : 1.0f;
		weight *= 1.0f - smoothstep(250.0f, 1100.0f, -ground.height); // they stand on the shelf, not in the deep
		if (weight > 0.0f && islet > ground.height) {
			ground.height += (std::min(islet, kIsletTop - 10.0f) - ground.height) * weight;
		}
	}

	float shelf_face = 0.0f;
	float shelf = 0.0f;
	if (l.arctic > 0.55f && ground.cliff < 0.5f) {   // mountain cliffs stay rock
		const float iced = ice_shelf(u, v, in.coast, l.arctic, ground.height, shelf_face, shelf);
		if (iced > -999.0f) {
			ground.height = iced;
		}
	}

	float volcanic = 0.0f;
	float black = 0.0f;
	if (!m_volcanoes.empty()) {
		ground.height = with_volcanoes(x, z, ground.height, volcanic, black);
	}

	sea_rock *= smoothstep(-3.0f, -12.0f, ground.height); // not on islands that stand there
	SurfacePoint out;
	out.height = ground.height;
	out.crest = ground.crest;
	out.desert = l.desert;
	out.arctic = l.arctic;
	// Rainforest climbs hills but no mountains: ordinary woods, then bare rock, take over there.
	out.rainforest = std::clamp(l.rainforest, 0.0f, 1.0f) * (1.0f - smoothstep(0.02f, 0.14f, ground.massif)) * (1.0f - smoothstep(320.0f, 520.0f, ground.height));
	out.rugged = l.rugged;
	out.volcanic = black;
	out.ice = std::max(shelf, shelf_face);
	out.cliff = std::max(ground.cliff * (1.0f - smoothstep(120.0f, 320.0f, from_coast)), shelf_face);
	// An ice cliff is ice, not rock: the shader shows steep arctic ground without rock as ice.
	out.rock = std::max({ smoothstep(0.04f, 0.3f, ground.massif), ground.cliff * (1.0f - smoothstep(120.0f, 320.0f, from_coast)), volcanic, sea_rock });

	// Nothing is ever perfectly flat: broad swells, dips, and small bumps underfoot. Arctic ground
	// is the roughest (about half a metre more), desert the smoothest apart from its dunes. The
	// large ones fade out at the waterline, so beaches stay whole.
	const float inland = smoothstep(0.0f, 200.0f, from_coast);
	const float calm = 1.0f - 0.4f * l.desert;
	// swells are the lie of the land; `uneven`, what the shores of lakes and rivers wear off, is
	// only the rest.
	const float swell = inland * calm * 6.5f * net_fbm(m_ground_seed, u, v, m_cells.swell, 2);
	uneven = inland * calm * 1.4f * net_fbm(m_ground_seed + 11u, u, v, m_cells.dip, 2);
	float bumps = 0.5f * net_noise(m_ground_seed + 21u, u, v, m_cells.bump) + 0.28f * net_noise(m_ground_seed + 22u, u, v, m_cells.pebble);
	if (l.arctic > 0.0f) {
		bumps += l.arctic * (0.6f * net_noise(m_ground_seed + 23u, u, v, m_cells.lump) + 0.34f * net_noise(m_ground_seed + 24u, u, v, m_cells.knob));
	}
	uneven += bumps * calm * (0.3f + 0.7f * inland);
	if (l.desert > 0.3f && in.coast > 200.0f) {
		const float open = smoothstep(0.3f, 0.75f, l.desert) * smoothstep(200.0f, 900.0f, in.coast) * (1.0f - out.rock);
		float near = 0.0f;
		if (open > 0.0f && l.desert > 0.6f) {
			float face = 0.0f, top = 0.0f;
			const float whole = open * smoothstep(0.6f, 0.8f, l.desert);
			const float rises = whole * mesas(u, v, near, face, top);
			near *= whole;
			if (rises > 0.0f) {
				out.crest = out.height + top; // before it stands there: the layers lie level through it
				out.height += rises;
				out.rock = std::max(out.rock, whole * std::max(smoothstep(3.0f, 14.0f, rises) * 0.55f, face));
				out.cliff = std::max(out.cliff, whole * face);
			}
		}
		const float amount = open * dune_field(m_world_seed, m_size, u, v, l.rugged) * (1.0f - near);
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
	out.height += (swell + uneven) * (1.0f - 0.8f * shelf);   // the shelf's top is smooth ice
	if (shelf > 0.5f) {
		out.height -= crevasse(u, v, shelf);
	}
	if (m_basins) {
		out.height = m_basins->shape(x, z, out.height);
	}
	return out;
}

void WorldSurface::lattice(std::int64_t x0, std::int64_t z0, std::int64_t step, int count_x, int count_z, SurfacePoint *out) const {
	if (step < kGroundCell) {
		lattice_on_triangles(x0, z0, step, count_x, count_z, out);
		return;
	}
	if (step > kGroundCell) {
		for (int j = 0; j < count_z; ++j) {
			for (int i = 0; i < count_x; ++i) {
				out[std::size_t(j) * count_x + i] = sample(double(x0 + i * step), double(z0 + j * step), 0.5 * double(step));
			}
		}
		return;
	}
	// Grow to even squares on every side: the corners of the rock's triangles.
	const std::int64_t cx = floor_div(x0, kGroundCell);
	const std::int64_t cz = floor_div(z0, kGroundCell);
	const std::int64_t ex = floor_even(cx);
	const std::int64_t ez = floor_even(cz);
	const int width = int(floor_even(cx + count_x) - ex) + 1;
	const int depth = int(floor_even(cz + count_z) - ez) + 1;
	static thread_local std::vector<SurfacePoint> grid;
	grid.resize(std::size_t(width) * depth);
	for (int j = 0; j < depth; ++j) {
		for (int i = 0; i < width; ++i) {
			grid[std::size_t(j) * width + i] = sample(double((ex + i) * kGroundCell), double((ez + j) * kGroundCell), 0.5 * kGroundCell);
		}
	}
	for (int j = 0; j < count_z; ++j) {
		for (int i = 0; i < count_x; ++i) {
			const int gx = i + int(cx - ex);
			const int gz = j + int(cz - ez);
			const std::size_t at = std::size_t(gz) * width + gx;
			SurfacePoint p = grid[at];
			const int ox = gx & 1;
			const int oz = gz & 1;
			if (p.rock > 0.0f && (ox | oz)) {
				// The middle of an edge, or of the diagonal that splits the square.
				const std::size_t back = at - std::size_t(oz) * width - ox;
				const std::size_t ahead = at + std::size_t(oz) * width + ox;
				p.height += (0.5f * (grid[back].height + grid[ahead].height) - p.height) * 0.85f * p.rock * (1.0f - p.cliff);
			}
			out[std::size_t(j) * count_x + i] = p;
		}
	}
}

void WorldSurface::lattice_on_triangles(std::int64_t x0, std::int64_t z0, std::int64_t step, int count_x, int count_z, SurfacePoint *out) const {
	const std::int64_t cx = floor_div(x0, kGroundCell);
	const std::int64_t cz = floor_div(z0, kGroundCell);
	const int width = int(floor_div(x0 + (count_x - 1) * step, kGroundCell) - cx) + 2;
	const int depth = int(floor_div(z0 + (count_z - 1) * step, kGroundCell) - cz) + 2;
	static thread_local std::vector<SurfacePoint> corners;
	corners.resize(std::size_t(width) * depth);
	lattice(cx * kGroundCell, cz * kGroundCell, kGroundCell, width, depth, corners.data());
	for (int j = 0; j < count_z; ++j) {
		for (int i = 0; i < count_x; ++i) {
			const int dx = int(x0 + i * step - cx * kGroundCell);
			const int dz = int(z0 + j * step - cz * kGroundCell);
			const std::size_t at = std::size_t(dz / kGroundCell) * width + std::size_t(dx / kGroundCell);
			const float h[4] = { corners[at].height, corners[at + 1].height, corners[at + width].height, corners[at + width + 1].height };
			const int half = kGroundCell / 2;
			// What it is made of: as at the nearest corner.
			SurfacePoint p = corners[std::size_t((dz + half) / kGroundCell) * width + std::size_t((dx + half) / kGroundCell)];
			p.height = on_triangles(h, float(dx % kGroundCell) / kGroundCell, float(dz % kGroundCell) / kGroundCell);
			out[std::size_t(j) * count_x + i] = p;
		}
	}
}

void WorldSurface::heights(std::int64_t x0, std::int64_t z0, int count, float *out) const {
	static thread_local std::vector<SurfacePoint> points;
	points.resize(std::size_t(count) * count);
	lattice(x0, z0, kGroundCell, count, count, points.data());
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
