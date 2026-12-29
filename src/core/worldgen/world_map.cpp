#include "core/worldgen/world_map.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/relief.h"

#include <algorithm>
#include <cmath>
#include <functional>
#include <memory>
#include <mutex>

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
constexpr BiomeColors kRainforest{ { 196, 186, 134 }, { 62, 116, 48 }, { 40, 86, 40 }, { 104, 100, 86 } };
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
	s.rainforest_fraction = std::clamp(s.rainforest_fraction, 0.0f, 1.0f - s.arctic_fraction - s.desert_fraction);
	s.continent_count = std::clamp(s.continent_count, 0, WorldMap::kMaxContinents);
	s.island_amount = std::clamp(s.island_amount, 0.0f, 3.0f);
	s.kind = std::clamp(s.kind, 0, int(WorldKind::Count) - 1);
	s.difficulty = std::clamp(s.difficulty, 0, int(Difficulty::Count) - 1);
	return s;
}

WorldMap::WorldMap(const WorldMapSettings &settings) : m_settings(settings.sanitized()) {
	const std::size_t total = std::size_t(m_settings.resolution) * m_settings.resolution;
	m_shape.assign(total, -1.0f);
	m_arctic.assign(total, 0.0f);
	m_desert.assign(total, 0.0f);
	m_rainforest.assign(total, 0.0f);
	m_rugged.assign(total, 0.0f);
	m_elevation.assign(total, -1.0f);
	m_features.assign(total, 0);
	m_nation.assign(total, 0);
}

void WorldMap::set_size_km(float size_km) {
	m_settings.size_km = std::clamp(size_km, kMinSizeKm, kMaxSizeKm);
	if (!empty()) {
		derive_elevation(*this, ReliefNoise(m_settings)); // coasts are measured in metres
	}
}

void WorldMap::pixel_to_km(int px, int py, double &x_km, double &y_km) const {
	const double side_km = side() / 1000.0;
	x_km = ((px + 0.5) / m_settings.resolution - 0.5) * side_km;
	y_km = ((py + 0.5) / m_settings.resolution - 0.5) * side_km;
}

Vec3d WorldMap::direction_at(double x_km, double y_km) const {
	return net_direction(x_km * 1000.0 / side(), y_km * 1000.0 / side());
}

void WorldMap::position_of(const Vec3d &direction, double &x_km, double &y_km) const {
	net_position(direction, x_km, y_km);
	x_km *= side() / 1000.0;
	y_km *= side() / 1000.0;
}

float WorldMap::elevation_m(double x_km, double y_km) const {
	if (empty()) {
		return 0.0f;
	}
	const double side_km = side() / 1000.0;
	const float e = sample_field(m_elevation, m_settings.resolution, x_km / side_km + 0.5, y_km / side_km + 0.5);
	return e > 0.0f ? e * kMaxLandMeters : e * kMaxDepthMeters;
}

MapStats WorldMap::stats() const {
	MapStats stats;
	if (empty()) {
		return stats;
	}
	const int res = m_settings.resolution;
	const std::size_t total = std::size_t(res) * res;
	const std::size_t continent_min = std::max<std::size_t>(16, total / 200); // at least 0.5% of the map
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
			for (const std::size_t j : { wrapped_index(x - 1, y, res), wrapped_index(x + 1, y, res), wrapped_index(x, y - 1, res), wrapped_index(x, y + 1, res) }) {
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
		double rainforest = 0.0;
		for (std::size_t i = 0; i < total; ++i) {
			if (m_elevation[i] > 0.0f) {
				arctic += m_arctic[i];
				desert += m_desert[i];
				rainforest += m_rainforest[i];
			}
		}
		stats.arctic_fraction = float(arctic / double(land));
		stats.desert_fraction = float(desert / double(land));
		stats.rainforest_fraction = float(rainforest / double(land));
	}
	return stats;
}

std::vector<std::uint8_t> WorldMap::to_rgba() const {
	std::vector<std::uint8_t> out(pixel_count() * 4, 255);
	if (!empty()) {
		parallel_rows(resolution(), [&](int begin, int end) { color_part(0, begin, resolution(), end, out.data()); });
	}
	return out;
}

void WorldMap::color_part(int x0, int y0, int x1, int y1, std::uint8_t *rgba) const {
	const int res = m_settings.resolution;
	const Rgb deep{ 18, 42, 86 }, ocean{ 30, 74, 126 }, shelf{ 66, 132, 168 };
	// Slopes are per pixel, so the same relief looks the same at any resolution.
	const float slope_scale = 6.0f * float(res) / 1024.0f;
	const std::shared_ptr<const SphereGrid> grid = SphereGrid::get(res);
	const auto land_height = [&](int x, int y) {
		return std::max(0.0f, m_elevation[wrapped_index(x, y, res)]);
	};
	for (int y = y0; y < y1; ++y) {
		for (int x = x0; x < x1; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			const float e = m_elevation[i];
			// How much of the pixel is land, from how close the coast is.
			const float coast = m_shape[i] * kShapeRange; // map widths
			const float land = std::clamp(0.5f + coast * float(res), 0.0f, 1.0f);
			const Rgb sea = mix(mix(shelf, ocean, smoothstep(0.0f, 0.03f, -coast)), deep, 0.8f * smoothstep(0.015f, 0.05f, -coast));
			Rgb c = sea;
			if (land > 0.0f) {
				const float arctic = m_arctic[i];
				const float desert = m_desert[i];
				const float height = e * kMaxLandMeters;
				const float massif = smoothstep(0.36f, 0.6f, m_rugged[i]);
				const float shore = (1.0f - smoothstep(0.002f, 0.0075f, coast)) * (1.0f - massif);
				// Hills by height; in deserts, the dune fields.
				const float dunes = desert * smoothstep(0.07f, 0.2f, m_rugged[i]);
				const float hilly = std::max(smoothstep(60.0f, 260.0f, height), 0.7f * dunes);
				const float rocky = smoothstep(600.0f, 1500.0f, height);
				const float rainforest = m_rainforest[i];
				const float grass = std::max(0.0f, 1.0f - arctic - desert - rainforest);
				const Rgb g = land_color(kGrassland, shore, hilly, rocky);
				const Rgb d = land_color(kDesert, shore, hilly, rocky);
				const Rgb a = land_color(kArctic, shore, hilly, rocky);
				const Rgb j = land_color(kRainforest, shore, hilly, rocky);
				c = { g.r * grass + d.r * desert + a.r * arctic + j.r * rainforest, g.g * grass + d.g * desert + a.g * arctic + j.g * rainforest,
					g.b * grass + d.b * desert + a.b * arctic + j.b * rainforest };
				// Snowcaps, lower down in the arctic and never in the desert.
				const float snow_line = 0.60f - 0.31f * arctic;
				c = mix(c, kSnow, smoothstep(snow_line, snow_line + 0.12f, e) * (1.0f - desert));
				// Relief shading, lit from the north-west. North is where the latitude grows.
				const auto latitude = [&](int px, int py) { return grid->at(std::clamp(px, 0, res - 1), std::clamp(py, 0, res - 1)).y; };
				const float north_x = latitude(x + 1, y) - latitude(x - 1, y);
				const float north_y = latitude(x, y + 1) - latitude(x, y - 1);
				const float length = std::max(std::sqrt(north_x * north_x + north_y * north_y), 1e-9f);
				const float light_x = (north_x + north_y) / length;
				const float light_y = (north_y - north_x) / length;
				const float dx = land_height(x + 1, y) - land_height(x - 1, y);
				const float dy = land_height(x, y + 1) - land_height(x, y - 1);
				const float shade = std::clamp(1.0f + (dx * light_x + dy * light_y) * slope_scale * 0.5f, 0.55f, 1.22f);
				c = mix(sea, { c.r * shade, c.g * shade, c.b * shade }, land);
			}
			std::uint8_t *p = rgba + i * 4;
			p[0] = std::uint8_t(std::clamp(c.r, 0.0f, 255.0f));
			p[1] = std::uint8_t(std::clamp(c.g, 0.0f, 255.0f));
			p[2] = std::uint8_t(std::clamp(c.b, 0.0f, 255.0f));
			p[3] = 255;
		}
	}
}

std::vector<std::uint8_t> WorldMap::to_ground() const {
	std::vector<std::uint8_t> out(pixel_count() * 4, 0);
	const int res = resolution();
	const Rgb grass{ 72, 87, 38 }, rainforest{ 34, 62, 24 }, desert{ 186, 138, 84 }, snow{ 195, 206, 219 }, rock{ 82, 79, 77 }, red_rock{ 108, 78, 60 }, sand{ 165, 148, 108 };
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			const float coast = m_shape[i] * kShapeRange;
			const float height = m_elevation[i] * kMaxLandMeters;
			Rgb c = mix(mix(mix(grass, rainforest, std::min(m_rainforest[i] / std::max(1.0f - m_desert[i], 1e-3f), 1.0f)), desert, m_desert[i]), snow, m_arctic[i]);
			c = mix(c, sand, (1.0f - smoothstep(1.5f, 5.0f, height)) * (1.0f - m_arctic[i]));
			c = mix(c, mix(rock, red_rock, m_desert[i]), 0.75f * smoothstep(0.45f, 0.7f, m_rugged[i]));
			const float snow_line = 900.0f + 4000.0f * m_desert[i];
			c = mix(c, snow, 0.8f * smoothstep(snow_line, snow_line + 400.0f, height));
			const float land = std::clamp(0.5f + coast * float(res), 0.0f, 1.0f);
			const float values[4] = { c.r, c.g, c.b, land * 255.0f };
			for (int k = 0; k < 4; ++k) {
				out[i * 4 + std::size_t(k)] = std::uint8_t(std::clamp(values[k], 0.0f, 255.0f));
			}
		}
	});
	return out;
}

std::vector<std::uint8_t> WorldMap::unrolled(const std::vector<std::uint8_t> &rgba, int res, int width) {
	// Where each pixel comes from takes a while to work out, so it is kept (a map editor asks
	// for this with every brush stroke). A few sizes: the world asks for the ground's and the
	// weather's in turn.
	struct Table {
		int width = 0;
		std::vector<float> uv;
	};
	static std::mutex mutex;
	static std::vector<std::shared_ptr<const Table>> kept;
	std::shared_ptr<const Table> table;
	const int height = width / 2;
	{
		const std::lock_guard<std::mutex> lock(mutex);
		for (const std::shared_ptr<const Table> &one : kept) {
			if (one->width == width) {
				table = one;
			}
		}
		if (!table) {
			auto made = std::make_shared<Table>();
			made->width = width;
			made->uv.resize(std::size_t(width) * height * 2);
			parallel_rows(height, [&](int begin, int end) {
				for (int y = begin; y < end; ++y) {
					for (int x = 0; x < width; ++x) {
						double u, v;
						net_position(direction_of(90.0 - (y + 0.5) * 180.0 / height, (x + 0.5) * 360.0 / width - 180.0), u, v);
						made->uv[(std::size_t(y) * width + x) * 2] = float(u + 0.5);
						made->uv[(std::size_t(y) * width + x) * 2 + 1] = float(v + 0.5);
					}
				}
			});
			if (kept.size() >= 3) {
				kept.erase(kept.begin());
			}
			kept.push_back(made);
			table = made;
		}
	}
	std::vector<std::uint8_t> out(std::size_t(width) * height * 4);
	parallel_rows(height, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * width; i < std::size_t(end) * width; ++i) {
			const float px = table->uv[i * 2] * float(res) - 0.5f;
			const float py = table->uv[i * 2 + 1] * float(res) - 0.5f;
			const int x0 = int(std::floor(px));
			const int y0 = int(std::floor(py));
			const float tx = px - float(x0);
			const float ty = py - float(y0);
			const std::uint8_t *corner[4] = { &rgba[wrapped_index(x0, y0, res) * 4], &rgba[wrapped_index(x0 + 1, y0, res) * 4],
				&rgba[wrapped_index(x0, y0 + 1, res) * 4], &rgba[wrapped_index(x0 + 1, y0 + 1, res) * 4] };
			for (int c = 0; c < 4; ++c) {
				const float a = corner[0][c] + (corner[1][c] - corner[0][c]) * tx;
				const float b = corner[2][c] + (corner[3][c] - corner[2][c]) * tx;
				out[i * 4 + c] = std::uint8_t(a + (b - a) * ty + 0.5f);
			}
		}
	});
	return out;
}

namespace {
void round_layer(std::vector<float> &layer, int res, float lo, float steps) {
	parallel_rows(res, [&](int begin, int end) {
		for (std::size_t i = std::size_t(begin) * res; i < std::size_t(end) * res; ++i) {
			layer[i] = std::round(std::clamp(layer[i], lo, 1.0f) * steps) / steps;
		}
	});
}
} // namespace

void WorldMap::quantize() {
	quantize_shape();
	for (std::vector<float> *layer : { &m_arctic, &m_desert, &m_rainforest, &m_rugged }) {
		round_layer(*layer, resolution(), 0.0f, 65535.0f);
	}
}

void WorldMap::quantize_shape() { round_layer(m_shape, resolution(), -1.0f, 32767.0f); }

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
	out.insert(out.end(), m_features.begin(), m_features.end());
	put(m_rainforest, 65535.0f);
	out.insert(out.end(), m_nation.begin(), m_nation.end());
	const std::vector<std::uint8_t> nations = m_politics.pack();
	out.insert(out.end(), nations.begin(), nations.end());
	return out;
}

bool WorldMap::unpack(const std::uint8_t *bytes, std::size_t size) {
	// Older maps: without rainforest (kBytesBeforeRainforest a pixel), or without nations
	// (kBytesBeforeNations). They load with none.
	const bool before_rainforest = size == pixel_count() * kBytesBeforeRainforest;
	const bool before_nations = size == pixel_count() * kBytesBeforeNations;
	if (empty() || (!before_rainforest && !before_nations && size < pixel_count() * kBytesPerPixel)) {
		return false;
	}
	const std::uint8_t *const start = bytes;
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
	for (std::uint8_t &f : m_features) {
		f = *bytes < std::uint8_t(Feature::Count) ? *bytes : 0;
		++bytes;
	}
	if (before_rainforest) {
		std::fill(m_rainforest.begin(), m_rainforest.end(), 0.0f);
	} else {
		take(m_rainforest, 65535.0f, false);
	}
	Politics politics;
	if (before_rainforest || before_nations) {
		std::fill(m_nation.begin(), m_nation.end(), std::uint8_t(0));
		politics.kind = WorldKind(m_settings.kind);
		politics.difficulty = Difficulty(m_settings.difficulty);
		politics.nations.push_back(Nation{ "", -1, 0, kNeutralColor });
	} else {
		std::copy(bytes, bytes + pixel_count(), m_nation.begin());
		bytes += pixel_count();
		if (!politics.unpack(bytes, size - std::size_t(bytes - start))) {
			return false;
		}
		for (std::uint8_t &n : m_nation) {
			n = n < politics.nations.size() ? n : 0;
		}
	}
	m_politics = std::move(politics);
	derive_elevation(*this, ReliefNoise(m_settings));
	derive_politics(*this);
	return true;
}

bool WorldMap::good_spawn_pixel(int x, int y) const {
	const int res = m_settings.resolution;
	const auto near = [&](int dx, int dy) { return m_elevation[wrapped_index(x + dx, y + dy, res)]; };
	const float e = near(0, 0);
	if (e <= 0.0f || e > 0.3f) {
		return false; // water, or high mountains
	}
	for (int dy = -2; dy <= 2; ++dy) {
		for (int dx = -2; dx <= 2; ++dx) {
			if (near(dx, dy) <= 0.0f) {
				return false; // too close to the shore at map scale
			}
		}
	}
	// Gentle ground: rise over two pixels, as metres per metre.
	const float rise = (std::fabs(near(1, 0) - near(-1, 0)) + std::fabs(near(0, 1) - near(0, -1))) * kMaxLandMeters;
	return rise / (2.0f * km_per_pixel() * 1000.0f) < 0.06f && m_rugged[wrapped_index(x, y, res)] < 0.36f;
}

bool WorldMap::find_spawn(double x_km, double y_km, double &out_x_km, double &out_y_km) const {
	if (empty()) {
		return false;
	}
	const int res = m_settings.resolution;
	const double side_km = side() / 1000.0;
	wrap_place(x_km, y_km, side_km);
	const int cx = int(std::floor((x_km / side_km + 0.5) * res));
	const int cy = int(std::floor((y_km / side_km + 0.5) * res));

	// Nearest pixel passing `ok`, searched in growing square rings (also past the map's edges).
	const auto search = [&](const std::function<bool(int, int)> &ok, int &best_x, int &best_y) {
		long long best = -1;
		for (int r = 0; r <= res; ++r) {
			if (best >= 0 && (long long)r * r > best) {
				break; // nothing further out can be closer
			}
			const auto visit = [&](int x, int y) {
				const long long d = (long long)(x - cx) * (x - cx) + (long long)(y - cy) * (y - cy);
				if ((best < 0 || d < best) && ok(x, y)) {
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
			!search([this, res](int x, int y) { return m_elevation[wrapped_index(x, y, res)] > 0.0f; }, bx, by)) {
		return false;
	}
	pixel_to_km(bx, by, out_x_km, out_y_km);
	wrap_place(out_x_km, out_y_km, side_km);
	return true;
}

bool WorldMap::random_spawn(std::uint64_t seed, double &out_x_km, double &out_y_km) const {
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
	const float half = float(side() / 2000.0);
	const float x = rng.range(-half, half);
	return find_spawn(x, rng.range(-half, half), out_x_km, out_y_km);
}

} // namespace unp::worldgen
