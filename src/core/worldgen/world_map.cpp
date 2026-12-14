#include "core/worldgen/world_map.h"

#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>
#include <functional>
#include <thread>

namespace sw::worldgen {

namespace {

constexpr float kPi = 3.14159265358979f;

// 0 at the smallest world (400 km), 1 at the largest (40,000 km), on a log scale.
float size_fraction(float size_km) {
	const float s = std::clamp(size_km, WorldMap::kMinSizeKm, WorldMap::kMaxSizeKm);
	return std::log(s / WorldMap::kMinSizeKm) / std::log(WorldMap::kMaxSizeKm / WorldMap::kMinSizeKm);
}

// A round, smooth bump in map units (0..1). Fields combine bumps with a smooth union
// (1 - (1 - a)(1 - b)), so overlapping lobes merge into one landmass without seams.
struct Bump {
	float x = 0.0f;
	float y = 0.0f;
	float radius = 0.0f;
	float peak = 1.0f;
};

void splat(std::vector<float> &field, int res, const Bump &b) {
	const float cx = b.x * float(res);
	const float cy = b.y * float(res);
	const float r = std::max(b.radius * float(res), 0.5f);
	const int x0 = std::max(0, int(std::floor(cx - r)));
	const int x1 = std::min(res - 1, int(std::ceil(cx + r)));
	const int y0 = std::max(0, int(std::floor(cy - r)));
	const int y1 = std::min(res - 1, int(std::ceil(cy + r)));
	for (int y = y0; y <= y1; ++y) {
		for (int x = x0; x <= x1; ++x) {
			const float dx = (float(x) + 0.5f - cx) / r;
			const float dy = (float(y) + 0.5f - cy) / r;
			const float d2 = dx * dx + dy * dy;
			if (d2 >= 1.0f) {
				continue;
			}
			const float f = (1.0f - d2) * (1.0f - d2) * b.peak;
			float &v = field[std::size_t(y) * res + x];
			v = 1.0f - (1.0f - v) * (1.0f - f);
		}
	}
}

// Bilinear sample of a res x res field at map units (pixel centres at (i + 0.5) / res).
float bilinear(const std::vector<float> &field, int res, float u, float v) {
	const float max_index = float(res - 1);
	const float px = std::clamp(u * float(res) - 0.5f, 0.0f, max_index);
	const float py = std::clamp(v * float(res) - 0.5f, 0.0f, max_index);
	const int x0 = std::min(int(px), res - 2);
	const int y0 = std::min(int(py), res - 2);
	const float tx = px - float(x0);
	const float ty = py - float(y0);
	const auto at = [&](int x, int y) { return field[std::size_t(y) * res + x]; };
	const float a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * tx;
	const float b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * tx;
	return a + (b - a) * ty;
}

// Runs fn(first_row, end_row) over bands of rows on several threads. Each pixel is computed
// independently, so the result doesn't depend on the thread count.
void parallel_rows(int rows, const std::function<void(int, int)> &fn) {
	const unsigned hw = std::max(1u, std::thread::hardware_concurrency());
	const int threads = rows < 128 ? 1 : int(std::min(hw, 16u));
	if (threads == 1) {
		fn(0, rows);
		return;
	}
	const int band = (rows + threads - 1) / threads;
	std::vector<std::thread> pool;
	for (int t = 0; t < threads; ++t) {
		const int begin = t * band;
		const int end = std::min(rows, begin + band);
		if (begin < end) {
			pool.emplace_back(fn, begin, end);
		}
	}
	for (std::thread &th : pool) {
		th.join();
	}
}

struct Continent {
	float x = 0.5f;
	float y = 0.5f;
	float radius = 0.1f;
	float weight = 1.0f;
	float angle = 0.0f;     // direction the continent's spine grows in
};

struct Rgb {
	float r, g, b;
};

Rgb mix(const Rgb &a, const Rgb &b, float t) {
	return { a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}

} // namespace

WorldMap::WorldMap(int resolution, float size_km) :
		m_resolution(resolution), m_size_km(size_km), m_elevation(std::size_t(resolution) * resolution, -1.0f) {}

void WorldMap::pixel_to_km(int px, int py, float &x_km, float &y_km) const {
	x_km = ((float(px) + 0.5f) / float(m_resolution) - 0.5f) * m_size_km;
	y_km = ((float(py) + 0.5f) / float(m_resolution) - 0.5f) * m_size_km;
}

void WorldMap::km_to_pixel(float x_km, float y_km, float &px, float &py) const {
	px = (x_km / m_size_km + 0.5f) * float(m_resolution) - 0.5f;
	py = (y_km / m_size_km + 0.5f) * float(m_resolution) - 0.5f;
}

float WorldMap::elevation_m(float x_km, float y_km) const {
	if (m_resolution < 2) {
		return 0.0f;
	}
	const float e = bilinear(m_elevation, m_resolution, x_km / m_size_km + 0.5f, y_km / m_size_km + 0.5f);
	return e > 0.0f ? e * kMaxLandMeters : e * kMaxDepthMeters;
}

LandmassStats WorldMap::landmass_stats() const {
	LandmassStats stats;
	if (empty()) {
		return stats;
	}
	const int res = m_resolution;
	const std::size_t total = std::size_t(res) * res;
	const std::size_t continent_min = std::max<std::size_t>(16, total / 100); // >= 1% of the map
	std::vector<std::uint8_t> seen(total, 0);
	std::vector<int> stack;
	std::size_t land = 0;
	for (std::size_t start = 0; start < total; ++start) {
		if (seen[start] || m_elevation[start] <= 0.0f) {
			continue;
		}
		std::size_t area = 0;
		seen[start] = 1;
		stack.push_back(int(start));
		while (!stack.empty()) {
			const int i = stack.back();
			stack.pop_back();
			++area;
			const int x = i % res;
			const int y = i / res;
			const int neighbours[4][2] = { { x - 1, y }, { x + 1, y }, { x, y - 1 }, { x, y + 1 } };
			for (const auto &n : neighbours) {
				if (n[0] < 0 || n[1] < 0 || n[0] >= res || n[1] >= res) {
					continue;
				}
				const std::size_t j = std::size_t(n[1]) * res + n[0];
				if (!seen[j] && m_elevation[j] > 0.0f) {
					seen[j] = 1;
					stack.push_back(int(j));
				}
			}
		}
		land += area;
		if (area >= continent_min) {
			++stats.continents;
		} else {
			++stats.islands;
		}
	}
	stats.land_fraction = float(land) / float(total);
	return stats;
}

std::vector<std::uint8_t> WorldMap::to_rgba() const {
	std::vector<std::uint8_t> out(std::size_t(m_resolution) * m_resolution * 4, 255);
	if (empty()) {
		return out;
	}
	const int res = m_resolution;
	const Rgb deep{ 14, 36, 78 }, ocean{ 28, 70, 122 }, shelf{ 58, 122, 160 };
	const Rgb sand{ 196, 184, 136 }, low{ 74, 124, 62 }, mid{ 124, 142, 78 };
	const Rgb high{ 146, 122, 92 }, rock{ 122, 112, 106 }, snow{ 238, 240, 244 };
	const Rgb ice_land{ 228, 236, 244 }, ice_sea{ 196, 212, 228 };
	const auto clamp_at = [&](int x, int y) {
		return at(std::clamp(x, 0, res - 1), std::clamp(y, 0, res - 1));
	};
	for (int y = 0; y < res; ++y) {
		const float latitude = std::fabs((float(y) + 0.5f) / float(res) - 0.5f) * 2.0f; // 0 equator, 1 pole
		for (int x = 0; x < res; ++x) {
			const float e = at(x, y);
			Rgb c;
			if (e <= 0.0f) {
				const float d = -e;
				c = d < 0.08f ? mix(shelf, ocean, d / 0.08f) : mix(ocean, deep, smoothstep(0.08f, 0.6f, d));
			} else {
				if (e < 0.004f) {
					c = sand;
				} else if (e < 0.18f) {
					c = mix(low, mid, smoothstep(0.004f, 0.18f, e));
				} else if (e < 0.4f) {
					c = mix(mid, high, smoothstep(0.18f, 0.4f, e));
				} else if (e < 0.68f) {
					c = mix(high, rock, smoothstep(0.4f, 0.68f, e));
				} else {
					c = mix(rock, snow, smoothstep(0.68f, 0.82f, e));
				}
				// Hill shading, lit from the north-west.
				const float dx = clamp_at(x + 1, y) - clamp_at(x - 1, y);
				const float dy = clamp_at(x, y + 1) - clamp_at(x, y - 1);
				const float shade = std::clamp(1.0f - (dx + dy) * 14.0f, 0.72f, 1.22f);
				c = { c.r * shade, c.g * shade, c.b * shade };
			}
			// Polar ice toward the north and south edges, with a ragged edge.
			const float jitter = value_noise(7u, float(x) * 24.0f / float(res), float(y) * 24.0f / float(res)) * 0.03f;
			const float ice = smoothstep(0.9f, 0.97f, latitude + jitter);
			if (ice > 0.0f) {
				c = mix(c, e > 0.0f ? ice_land : ice_sea, ice);
			}
			std::uint8_t *p = &out[(std::size_t(y) * res + x) * 4];
			p[0] = std::uint8_t(std::clamp(c.r, 0.0f, 255.0f));
			p[1] = std::uint8_t(std::clamp(c.g, 0.0f, 255.0f));
			p[2] = std::uint8_t(std::clamp(c.b, 0.0f, 255.0f));
			p[3] = 255;
		}
	}
	return out;
}

bool WorldMap::good_spawn_pixel(int x, int y) const {
	const int res = m_resolution;
	if (x < 2 || y < 2 || x >= res - 2 || y >= res - 2) {
		return false;
	}
	const float e = at(x, y);
	if (e <= 0.0f || e > 0.3f) {
		return false; // water, or high mountains
	}
	for (int dy = -2; dy <= 2; ++dy) {
		for (int dx = -2; dx <= 2; ++dx) {
			if (at(x + dx, y + dy) <= 0.0f) {
				return false; // too close to the shore at map scale
			}
		}
	}
	// Gentle ground: rise over two pixels, as metres per metre.
	const float rise = (std::fabs(at(x + 1, y) - at(x - 1, y)) + std::fabs(at(x, y + 1) - at(x, y - 1))) * kMaxLandMeters;
	return rise / (2.0f * km_per_pixel() * 1000.0f) < 0.06f;
}

bool WorldMap::find_spawn(float x_km, float y_km, float &out_x_km, float &out_y_km) const {
	if (empty()) {
		return false;
	}
	const int res = m_resolution;
	float fx = 0.0f;
	float fy = 0.0f;
	km_to_pixel(x_km, y_km, fx, fy);
	const int cx = std::clamp(int(std::lround(fx)), 0, res - 1);
	const int cy = std::clamp(int(std::lround(fy)), 0, res - 1);

	// Nearest pixel passing `ok`, searched in growing square rings.
	const auto search = [&](const std::function<bool(int, int)> &ok, int &best_x, int &best_y) {
		long long best = -1;
		for (int r = 0; r < res; ++r) {
			if (best >= 0 && (long long)r * r > best) {
				break; // nothing further out can be closer
			}
			const auto visit = [&](int x, int y) {
				if (x < 0 || y < 0 || x >= res || y >= res || !ok(x, y)) {
					return;
				}
				const long long d = (long long)(x - cx) * (x - cx) + (long long)(y - cy) * (y - cy);
				if (best < 0 || d < best) {
					best = d;
					best_x = x;
					best_y = y;
				}
			};
			if (r == 0) {
				visit(cx, cy);
				continue;
			}
			for (int x = cx - r; x <= cx + r; ++x) {
				visit(x, cy - r);
				visit(x, cy + r);
			}
			for (int y = cy - r + 1; y <= cy + r - 1; ++y) {
				visit(cx - r, y);
				visit(cx + r, y);
			}
		}
		return best >= 0;
	};
	int bx = 0;
	int by = 0;
	if (!search([this](int x, int y) { return good_spawn_pixel(x, y); }, bx, by) &&
			!search([this](int x, int y) { return at(x, y) > 0.0f; }, bx, by)) {
		return false;
	}
	pixel_to_km(bx, by, out_x_km, out_y_km);
	return true;
}

bool WorldMap::random_spawn(std::uint64_t seed, float &out_x_km, float &out_y_km) const {
	if (empty()) {
		return false;
	}
	Rng rng(seed ^ 0x5EEDF00D5EEDF00Dull);
	for (int attempt = 0; attempt < 4000; ++attempt) {
		const int x = rng.range_int(0, m_resolution - 1);
		const int y = rng.range_int(0, m_resolution - 1);
		if (good_spawn_pixel(x, y)) {
			pixel_to_km(x, y, out_x_km, out_y_km);
			return true;
		}
	}
	const float half = 0.5f * m_size_km;
	return find_spawn(rng.range(-half, half), rng.range(-half, half), out_x_km, out_y_km);
}

int automatic_continent_count(std::uint64_t seed, float size_km) {
	// 2-3 on the smallest worlds, 6-8 on Earth-sized ones.
	Rng rng(seed ^ 0xC0471E475ull);
	const float base = 2.5f + 4.5f * size_fraction(size_km);
	return std::clamp(int(std::lround(base + rng.range(-0.6f, 0.6f))), 2, 9);
}

WorldMap generate_world_map(const WorldMapSettings &in) {
	WorldMapSettings s = in;
	s.resolution = std::clamp(s.resolution, 64, 4096);
	s.size_km = std::clamp(s.size_km, 100.0f, 100000.0f);
	s.water_fraction = std::clamp(s.water_fraction, 0.05f, 0.95f);
	s.island_amount = std::clamp(s.island_amount, 0.0f, 3.0f);
	const int res = s.resolution;
	WorldMap map(res, s.size_km);

	Rng rng(s.seed);
	const std::uint32_t warp_seed = rng.next_u32();
	const std::uint32_t detail_seed = rng.next_u32();
	const std::uint32_t ridge_seed = rng.next_u32();
	const int count = s.continent_count > 0 ? std::min(s.continent_count, 16) : automatic_continent_count(s.seed, s.size_km);
	const float land = 1.0f - s.water_fraction;

	// 1. Continent sizes: random weights sharing most of the land (islands and coast noise
	//    make up the rest; the exact share is set by the sea level in step 6).
	std::vector<Continent> continents(static_cast<std::size_t>(count));
	float total_weight = 0.0f;
	for (Continent &c : continents) {
		c.weight = rng.range(0.6f, 1.4f);
		total_weight += c.weight;
	}
	for (Continent &c : continents) {
		c.radius = std::sqrt(land * 0.88f * c.weight / total_weight / kPi);
	}
	std::sort(continents.begin(), continents.end(),
			[](const Continent &a, const Continent &b) { return a.radius > b.radius; });

	// 2. Positions: kept apart so oceans separate most continents (relaxed if they don't fit).
	for (std::size_t i = 0; i < continents.size(); ++i) {
		Continent &c = continents[i];
		float separation = 1.3f;
		const float margin = std::min(0.45f, c.radius * 0.75f + 0.03f);
		for (int attempt = 0; attempt < 600; ++attempt) {
			if (attempt > 0 && attempt % 150 == 0) {
				separation *= 0.8f;
			}
			c.x = rng.range(margin, 1.0f - margin);
			c.y = rng.range(margin, 1.0f - margin);
			bool clear = true;
			for (std::size_t j = 0; j < i && clear; ++j) {
				const float d = std::hypot(c.x - continents[j].x, c.y - continents[j].y);
				clear = d >= (c.radius + continents[j].radius) * separation;
			}
			if (clear) {
				break;
			}
		}
		c.angle = rng.range(0.0f, 2.0f * kPi);
	}

	// 3. Each continent is a chain of overlapping lobes: a winding "spine" grown from both ends
	//    of a core lobe, plus a side branch or two. That gives elongated, irregular landmasses
	//    with peninsulas and gulfs. Every lobe overlaps the previous one, so a continent stays
	//    one landmass. A bump only rises above sea level over roughly a third of its disc, so
	//    lobes are drawn larger than the continent's nominal radius.
	constexpr float kLobeScale = 1.7f;
	std::vector<float> base(std::size_t(res) * res, 0.0f);
	// Cores first, so spines can steer around continents that haven't grown yet.
	std::vector<Bump> obstacles;
	for (const Continent &c : continents) {
		obstacles.push_back({ c.x, c.y, c.radius * kLobeScale * rng.range(0.6f, 0.75f), 1.0f });
	}
	for (std::size_t ci = 0; ci < continents.size(); ++ci) {
		const Continent &c = continents[ci];
		const Bump core = obstacles[ci];
		std::vector<Bump> chain{ core };
		// A lobe may go where it stays clear of every other continent's lobes and the map edge.
		const auto clear = [&](const Bump &b) {
			if (b.x < 0.08f || b.y < 0.08f || b.x > 0.92f || b.y > 0.92f) {
				return false;
			}
			for (std::size_t k = 0; k < obstacles.size(); ++k) {
				if (k == ci) {
					continue; // own core
				}
				const Bump &o = obstacles[k];
				if (std::hypot(b.x - o.x, b.y - o.y) < (b.radius + o.radius) * 0.95f) {
					return false;
				}
			}
			return true;
		};
		const auto grow = [&](Bump from, float heading, int steps) {
			for (int k = 0; k < steps; ++k) {
				const float radius = c.radius * kLobeScale * rng.range(0.35f, 0.55f);
				const float step = 0.55f * std::min(from.radius, radius) + 0.25f * std::max(from.radius, radius);
				bool placed = false;
				for (int attempt = 0; attempt < 6 && !placed; ++attempt) {
					const float h = heading + (attempt < 3 ? rng.range(-0.7f, 0.7f) : rng.range(-kPi, kPi));
					const Bump next{ from.x + std::cos(h) * step, from.y + std::sin(h) * step, radius, 1.0f };
					if (clear(next)) {
						chain.push_back(next);
						from = next;
						heading = h;
						placed = true;
					}
				}
				if (!placed) {
					return; // boxed in: this arm ends here
				}
			}
		};
		const int length = rng.range_int(2, 5);
		grow(core, c.angle, (length + 1) / 2);
		grow(core, c.angle + kPi, length / 2);
		const int branches = rng.range_int(0, 2);
		for (int b = 0; b < branches; ++b) {
			grow(chain[std::size_t(rng.range_int(0, int(chain.size()) - 1))], rng.range(0.0f, 2.0f * kPi), rng.range_int(1, 2));
		}
		for (std::size_t k = 1; k < chain.size(); ++k) {
			obstacles.push_back(chain[k]); // later continents keep clear of this one
		}
		for (const Bump &lobe : chain) {
			splat(base, res, lobe);
		}
	}

	// 4. Islands: clusters and arcs just off the coasts, plus a few lone volcanic chains in
	//    the open ocean. Largest islands ~10,000 km^2 on an Earth-sized world, smaller on small ones.
	std::vector<float> islands(std::size_t(res) * res, 0.0f);
	const float max_island_km = 56.0f * std::sqrt(s.size_km / WorldMap::kMaxSizeKm);
	const float max_island = max_island_km / s.size_km;   // in map units
	const auto island_radius = [&]() {
		const float u = rng.uniform();
		return max_island * (0.15f + 0.85f * u * u);   // mostly small, a few medium
	};
	if (s.island_amount > 0.0f) {
		for (const Continent &c : continents) {
			const int clusters = int(std::lround(rng.range(0.5f, 2.5f) * s.island_amount));
			for (int k = 0; k < clusters; ++k) {
				const float phi = rng.range(0.0f, 2.0f * kPi);
				const float dist = c.radius * rng.range(1.05f, 1.6f);
				const float cx = c.x + std::cos(phi) * dist;
				const float cy = c.y + std::sin(phi) * dist;
				const float arc = c.radius * rng.range(0.25f, 0.7f);
				const float tangent = phi + 0.5f * kPi;
				const int n = rng.range_int(3, 9);
				for (int i = 0; i < n; ++i) {
					const float along = rng.range(-1.0f, 1.0f) * arc;
					const float across = rng.range(-0.25f, 0.25f) * arc;
					splat(islands, res, { cx + std::cos(tangent) * along + std::cos(phi) * across,
										cy + std::sin(tangent) * along + std::sin(phi) * across,
										island_radius(), rng.range(0.75f, 1.0f) });
				}
			}
		}
		const int chains = rng.range_int(0, 2);
		for (int k = 0; k < chains; ++k) {
			float x = rng.range(0.1f, 0.9f);
			float y = rng.range(0.1f, 0.9f);
			const float dir = rng.range(0.0f, 2.0f * kPi);
			const int n = rng.range_int(3, 6);
			for (int i = 0; i < n; ++i) {
				splat(islands, res, { x, y, max_island * rng.range(0.15f, 0.5f), rng.range(0.8f, 1.0f) });
				x += std::cos(dir) * max_island * 3.0f;
				y += std::sin(dir) * max_island * 3.0f;
			}
		}
	}

	// 5. Combine: domain-warped continents (irregular coasts), islands, fractal detail that is
	//    strong near land and weak in open ocean (so oceans stay mostly empty).
	const int detail_octaves = std::clamp(int(std::log2(float(res) / 16.0f)) + 1, 3, 9);
	std::vector<float> raw(std::size_t(res) * res);
	parallel_rows(res, [&](int y_begin, int y_end) {
		for (int y = y_begin; y < y_end; ++y) {
			const float v = (float(y) + 0.5f) / float(res);
			for (int x = 0; x < res; ++x) {
				const float u = (float(x) + 0.5f) / float(res);
				// Large-scale warp bends whole coastlines; a finer one makes them ragged.
				const float wx = gradient_fbm(warp_seed, u * 3.0f, v * 3.0f, 4) * 0.14f +
						gradient_fbm(warp_seed ^ 0x1B873593u, u * 14.0f, v * 14.0f, 3) * 0.018f;
				const float wy = gradient_fbm(warp_seed ^ 0x68E31DA4u, u * 3.0f + 5.2f, v * 3.0f + 1.3f, 4) * 0.14f +
						gradient_fbm(warp_seed ^ 0xCC9E2D51u, u * 14.0f + 2.7f, v * 14.0f - 8.1f, 3) * 0.018f;
				const float b = bilinear(base, res, u + wx, v + wy);
				const float i = bilinear(islands, res, u + wx * 0.12f, v + wy * 0.12f);
				// Land fades out toward the map border, so every map is ringed by ocean.
				const float border = smoothstep(0.0f, 0.06f, std::min(std::min(u, 1.0f - u), std::min(v, 1.0f - v)));
				const float l = (1.0f - (1.0f - b) * (1.0f - i)) * border;
				// Strong near and on land (bays, peninsulas, ragged coasts), faint in open ocean.
				const float d = gradient_fbm(detail_seed, u * 5.0f, v * 5.0f, detail_octaves, 0.6f);
				// (fBm averages about +-0.2, hence the large factor; it tapers inland so
				// continents don't fill with holes.)
				raw[std::size_t(y) * res + x] = l + d * (0.05f + 3.5f * l * (1.0f - 0.7f * l));
			}
		}
	});

	// 6. Sea level: the elevation below which exactly `water_fraction` of the map lies.
	std::vector<float> sorted = raw;
	const std::size_t index = std::min(sorted.size() - 1, std::size_t(s.water_fraction * float(sorted.size())));
	std::nth_element(sorted.begin(), sorted.begin() + std::ptrdiff_t(index), sorted.end());
	const float sea = sorted[index];
	const auto [lo_it, hi_it] = std::minmax_element(raw.begin(), raw.end());
	const float land_span = std::max(*hi_it - sea, 1e-6f);
	const float water_span = std::max(sea - *lo_it, 1e-6f);

	// 7. Final relief: lowlands near the coast, ridged mountain ranges inland; shallow
	//    continental shelves that drop off to deep ocean.
	parallel_rows(res, [&](int y_begin, int y_end) {
		for (int y = y_begin; y < y_end; ++y) {
			const float v = (float(y) + 0.5f) / float(res);
			for (int x = 0; x < res; ++x) {
				const float u = (float(x) + 0.5f) / float(res);
				const float e = raw[std::size_t(y) * res + x] - sea;
				float h;
				if (e > 0.0f) {
					const float n = e / land_span;
					const float ridge = ridged_fbm(ridge_seed, u * 5.0f, v * 5.0f, 5);
					const float mountains = ridge * ridge * ridge * smoothstep(0.1f, 0.6f, n);
					h = std::clamp(0.002f + std::pow(n, 2.2f) * 0.3f + mountains * 0.75f, 0.001f, 1.0f);
				} else {
					const float n = -e / water_span;
					h = -(0.01f + 0.99f * (0.25f * n + 0.75f * smoothstep(0.0f, 0.4f, n)));
				}
				map.at(x, y) = h;
			}
		}
	});
	return map;
}

} // namespace sw::worldgen
