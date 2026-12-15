#include "core/worldgen/world_map.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <algorithm>
#include <cmath>
#include <functional>

namespace unp::worldgen {

namespace {

struct Rgb {
	float r, g, b;
};

Rgb mix(const Rgb &a, const Rgb &b, float t) {
	return { a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}

// How one biome looks from its beaches to its mountain tops.
struct BiomeColors {
	Rgb shore, plains, hills, rock;
};

constexpr BiomeColors kGrassland{ { 206, 192, 142 }, { 126, 160, 82 }, { 70, 112, 60 }, { 122, 114, 102 } };
constexpr BiomeColors kDesert{ { 230, 200, 144 }, { 214, 160, 92 }, { 194, 128, 74 }, { 156, 92, 62 } };
constexpr BiomeColors kArctic{ { 176, 184, 184 }, { 214, 222, 224 }, { 188, 200, 204 }, { 126, 136, 146 } };
constexpr Rgb kSnow{ 246, 249, 252 };

// `hilly` and `rocky` are 0..1.
Rgb land_color(const BiomeColors &c, float shore, float hilly, float rocky) {
	return mix(mix(mix(c.plains, c.hills, hilly), c.rock, rocky), c.shore, shore);
}

} // namespace

WorldMapSettings WorldMapSettings::sanitized() const {
	WorldMapSettings s = *this;
	s.resolution = std::clamp(s.resolution, 64, 4096);
	s.size_km = std::clamp(s.size_km, WorldMap::kMinSizeKm, WorldMap::kMaxSizeKm);
	s.water_fraction = std::clamp(s.water_fraction, 0.4f, 0.95f);
	s.arctic_fraction = std::clamp(s.arctic_fraction, 0.0f, 1.0f);
	s.desert_fraction = std::clamp(s.desert_fraction, 0.0f, 1.0f - s.arctic_fraction);
	s.continent_count = std::clamp(s.continent_count, 0, 8);
	s.island_amount = std::clamp(s.island_amount, 0.0f, 3.0f);
	return s;
}

float sample_field(const std::vector<float> &field, int res, float u, float v) {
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

WorldMap::WorldMap(const WorldMapSettings &settings) : m_settings(settings.sanitized()) {
	const std::size_t total = std::size_t(m_settings.resolution) * m_settings.resolution;
	m_shape.assign(total, -1.0f);
	m_arctic.assign(total, 0.0f);
	m_desert.assign(total, 0.0f);
	m_rugged.assign(total, 0.0f);
	m_elevation.assign(total, -1.0f);
}

void WorldMap::set_size_km(float size_km) {
	m_settings.size_km = std::clamp(size_km, kMinSizeKm, kMaxSizeKm);
}

void WorldMap::pixel_to_km(int px, int py, float &x_km, float &y_km) const {
	x_km = ((float(px) + 0.5f) / float(m_settings.resolution) - 0.5f) * m_settings.size_km;
	y_km = ((float(py) + 0.5f) / float(m_settings.resolution) - 0.5f) * m_settings.size_km;
}

void WorldMap::km_to_pixel(float x_km, float y_km, float &px, float &py) const {
	px = (x_km / m_settings.size_km + 0.5f) * float(m_settings.resolution) - 0.5f;
	py = (y_km / m_settings.size_km + 0.5f) * float(m_settings.resolution) - 0.5f;
}

float WorldMap::elevation_m(float x_km, float y_km) const {
	if (empty()) {
		return 0.0f;
	}
	const float e = sample_field(m_elevation, m_settings.resolution, x_km / m_settings.size_km + 0.5f, y_km / m_settings.size_km + 0.5f);
	return e > 0.0f ? e * kMaxLandMeters : e * kMaxDepthMeters;
}

MapStats WorldMap::stats() const {
	MapStats stats;
	if (empty()) {
		return stats;
	}
	const int res = m_settings.resolution;
	const std::size_t total = std::size_t(res) * res;
	const std::size_t continent_min = std::max<std::size_t>(16, total / 100); // at least 1% of the map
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
	if (land > 0) {
		double arctic = 0.0;
		double desert = 0.0;
		for (std::size_t i = 0; i < total; ++i) {
			if (m_elevation[i] > 0.0f) {
				arctic += m_arctic[i];
				desert += m_desert[i];
			}
		}
		stats.arctic_fraction = float(arctic / double(land));
		stats.desert_fraction = float(desert / double(land));
	}
	return stats;
}

std::vector<std::uint8_t> WorldMap::to_rgba() const {
	std::vector<std::uint8_t> out(pixel_count() * 4, 255);
	if (empty()) {
		return out;
	}
	const int res = m_settings.resolution;
	const Rgb deep{ 18, 42, 86 }, ocean{ 30, 74, 126 }, shelf{ 66, 132, 168 };
	// Slopes are per pixel, so the same relief looks the same at any resolution.
	const float slope_scale = 6.0f * float(res) / 1024.0f;
	const auto land_height = [&](int x, int y) {
		return std::max(0.0f, at(std::clamp(x, 0, res - 1), std::clamp(y, 0, res - 1)));
	};
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				const float e = m_elevation[i];
				Rgb c;
				if (e <= 0.0f) {
					c = mix(mix(shelf, ocean, smoothstep(0.0f, 0.13f, -e)), deep, smoothstep(0.1f, 0.7f, -e));
				} else {
					const float shore = 1.0f - smoothstep(0.004f, 0.009f, e);
					const float hilly = smoothstep(0.045f, 0.11f, e);
					const float rocky = smoothstep(0.13f, 0.3f, e);
					const float arctic = m_arctic[i];
					const float desert = m_desert[i];
					const float grass = std::max(0.0f, 1.0f - arctic - desert);
					const Rgb g = land_color(kGrassland, shore, hilly, rocky);
					const Rgb d = land_color(kDesert, shore, hilly, rocky);
					const Rgb a = land_color(kArctic, shore, hilly, rocky);
					c = { g.r * grass + d.r * desert + a.r * arctic, g.g * grass + d.g * desert + a.g * arctic,
						g.b * grass + d.b * desert + a.b * arctic };
					// Snowcaps, lower down in the arctic and never in the desert.
					const float snow_line = 0.60f - 0.31f * arctic;
					c = mix(c, kSnow, smoothstep(snow_line, snow_line + 0.12f, e) * (1.0f - desert));
					// Relief shading, lit from the north-west.
					const float dx = land_height(x + 1, y) - land_height(x - 1, y);
					const float dy = land_height(x, y + 1) - land_height(x, y - 1);
					const float shade = std::clamp(1.0f - (dx + dy) * slope_scale * 0.5f, 0.55f, 1.22f);
					c = { c.r * shade, c.g * shade, c.b * shade };
				}
				std::uint8_t *p = &out[i * 4];
				p[0] = std::uint8_t(std::clamp(c.r, 0.0f, 255.0f));
				p[1] = std::uint8_t(std::clamp(c.g, 0.0f, 255.0f));
				p[2] = std::uint8_t(std::clamp(c.b, 0.0f, 255.0f));
			}
		}
	});
	return out;
}

void WorldMap::quantize() {
	const auto round_to = [](std::vector<float> &layer, float lo, float steps) {
		for (float &v : layer) {
			v = std::round(std::clamp(v, lo, 1.0f) * steps) / steps;
		}
	};
	round_to(m_shape, -1.0f, 32767.0f);
	round_to(m_arctic, 0.0f, 65535.0f);
	round_to(m_desert, 0.0f, 65535.0f);
	round_to(m_rugged, 0.0f, 65535.0f);
	round_to(m_elevation, -1.0f, 32767.0f);
}

std::vector<std::uint8_t> WorldMap::pack() const {
	std::vector<std::uint8_t> out;
	out.reserve(pixel_count() * kBytesPerPixel);
	// Little-endian, one whole layer after another (compresses better than interleaved).
	const auto put = [&out](const std::vector<float> &layer, float steps) {
		for (float v : layer) {
			const std::uint16_t n = std::uint16_t(std::int32_t(std::lround(v * steps)));
			out.push_back(std::uint8_t(n & 0xFF));
			out.push_back(std::uint8_t(n >> 8));
		}
	};
	put(m_shape, 32767.0f);
	put(m_arctic, 65535.0f);
	put(m_desert, 65535.0f);
	put(m_rugged, 65535.0f);
	put(m_elevation, 32767.0f);
	return out;
}

bool WorldMap::unpack(const std::uint8_t *bytes, std::size_t size) {
	if (empty() || size != pixel_count() * kBytesPerPixel) {
		return false;
	}
	const auto take = [&bytes](std::vector<float> &layer, float steps, bool is_signed) {
		for (float &v : layer) {
			const std::uint16_t n = std::uint16_t(bytes[0] | (bytes[1] << 8));
			v = (is_signed ? float(std::int16_t(n)) : float(n)) / steps;
			bytes += 2;
		}
	};
	take(m_shape, 32767.0f, true);
	take(m_arctic, 65535.0f, false);
	take(m_desert, 65535.0f, false);
	take(m_rugged, 65535.0f, false);
	take(m_elevation, 32767.0f, true);
	return true;
}

bool WorldMap::good_spawn_pixel(int x, int y) const {
	const int res = m_settings.resolution;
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
	const int res = m_settings.resolution;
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
		const int x = rng.range_int(0, m_settings.resolution - 1);
		const int y = rng.range_int(0, m_settings.resolution - 1);
		if (good_spawn_pixel(x, y)) {
			pixel_to_km(x, y, out_x_km, out_y_km);
			return true;
		}
	}
	const float half = 0.5f * m_settings.size_km;
	return find_spawn(rng.range(-half, half), rng.range(-half, half), out_x_km, out_y_km);
}

} // namespace unp::worldgen
