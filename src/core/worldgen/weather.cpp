#include "core/worldgen/weather.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

// Storms come in two sizes. The world is divided into square cells; in each, one storm after the
// other lives its life, starting somewhere in it and moving on.
struct Size {
	double spacing;           // metres, of the cells
	float smallest, largest;  // metres, radius
	float shortest, longest;  // seconds, life
};
constexpr Size kSizes[] = {
	{ 32000.0, 6000.0f, 15000.0f, 2700.0f, 4800.0f },
	{ 15000.0, 1800.0f, 4500.0f, 1300.0f, 2400.0f },
};
constexpr float kDrift = 11.0f;       // m/s, that the weather moves along
constexpr float kFastest = kDrift * 1.15f;
constexpr float kOutline = 1.5f;      // storm clouds reach this many radii
constexpr float kStormWind = 26.0f;   // m/s, in the windiest
constexpr float kUsualWind = 9.0f;
constexpr double kSmallStorm = 2500.0; // metres: a picture with larger pixels leaves some out

float mix(float a, float b, float t) { return a + (b - a) * t; }
float unite(float a, float b) { return 1.0f - (1.0f - a) * (1.0f - b); }

} // namespace

Weather::Weather(std::uint64_t seed, double side) : m_side(side) {
	Rng rng(seed ^ 0x57EA7BE5ull);
	m_seed = rng.next_u32();
	m_heading = rng.range(0.0f, 6.2831853f);
}

// Noise that turns into other noise as time goes by, about -1..1.
float Weather::changing_noise(std::uint32_t salt, double u, double v, int cells, double clock, double period) const {
	const double step = std::floor(clock / period);
	const float t = smoothstep(0.0f, 1.0f, float(clock / period - step));
	const std::uint32_t seed = m_seed + salt * 7919u + std::uint32_t(std::int64_t(step)) * 104729u;
	const float a = net_noise(seed, u, v, cells);
	const float b = net_noise(seed + 104729u, u, v, cells);
	return (a * (1.0f - t) + b * t) / std::sqrt((1.0f - t) * (1.0f - t) + t * t);
}

// How stormy it is by itself: hours of calm in one part of the world, storms in another.
float Weather::natural_storms(double u, double v, double clock) const {
	const float n = changing_noise(1, u, v, net_cells(m_side / 170000.0), clock, 2600.0) +
			0.4f * changing_noise(2, u, v, net_cells(m_side / 60000.0), clock, 1500.0);
	return 0.04f + 0.96f * smoothstep(-0.6f, 0.45f, n);
}

std::vector<Weather::Storm> Weather::storms_near(double x, double z, double reach, double clock, const WeatherSettings &settings, double smallest) const {
	std::vector<Storm> out;
	std::uint32_t salt = 0;
	for (const Size &size : kSizes) {
		salt += 977u;
		if (double(size.largest) < smallest) {
			continue;
		}
		const std::int64_t cells = net_cells(m_side / size.spacing);
		const double cell = m_side / double(cells);
		const double wander = double(kFastest) * double(size.longest) * 0.5 + double(size.largest * kOutline);
		const auto index = [&](double metres) { return std::int64_t(std::floor((metres + 0.5 * m_side) / cell)); };
		for (std::int64_t j = index(z - reach - wander); j <= index(z + reach + wander); ++j) {
			for (std::int64_t i = index(x - reach - wander); i <= index(x + reach + wander); ++i) {
				std::int64_t cx = i;
				std::int64_t cz = j;
				const bool turned = wrap_cell(cx, cz, cells);
				const std::uint64_t own = (std::uint64_t(m_seed + salt) << 32) ^ (std::uint64_t(cz) << 20 | std::uint64_t(cx));
				Rng always(own);
				const double life = double(always.range(size.shortest, size.longest));
				const double lives = clock / life + double(always.uniform());
				const double number = std::floor(lives);
				const float age = float(lives - number);
				Rng rng(own ^ (std::uint64_t(std::int64_t(number)) * 0x9E3779B97F4A7C15ull));
				Storm s;
				const double born_x = (double(cx) + double(rng.uniform())) * cell - 0.5 * m_side;
				const double born_z = (double(cz) + double(rng.uniform())) * cell - 0.5 * m_side;
				const float roll = rng.uniform();
				const float strength = rng.uniform();
				const float windiness = rng.uniform();
				// All of them go about the same way at about the same pace, with the clouds.
				const float heading = m_heading + 0.18f * (rng.uniform() + rng.uniform() - 1.0f);
				const float speed = rng.range(0.85f, 1.15f) * kDrift;
				s.radius = rng.range(size.smallest, size.largest);
				s.lumps = rng.uniform() * 6.2831853f;
				// More storms: ever more of those that could be there appear, each growing smoothly.
				const float wanted = mix(settings.storms, natural_storms(born_x / m_side, born_z / m_side, clock), settings.natural);
				const float there = std::clamp((wanted * 1.15f - roll) / 0.15f, 0.0f, 1.0f);
				const float alive = there * smoothstep(0.0f, 0.3f, age) * (1.0f - smoothstep(0.7f, 1.0f, age));
				if (alive <= 0.002f) {
					continue;
				}
				const float heavy = std::min(1.0f, (0.35f + 0.65f * strength) * mix(0.3f + 1.4f * settings.intensity, 1.0f, settings.natural));
				s.radius *= 0.35f + 0.65f * alive;
				s.rain = heavy * alive;
				s.tower = alive * (0.3f + 0.7f * heavy) * mix(0.75f, 1.0f, (s.radius - 1800.0f) / 13200.0f);
				s.wind = windiness * windiness * heavy * alive * kStormWind * mix(2.0f * settings.wind, 1.0f, settings.natural);
				s.vx = std::cos(heading) * speed;
				s.vz = std::sin(heading) * speed;
				const double seconds = (double(age) - 0.5) * life;
				s.x = born_x + double(s.vx) * seconds;
				s.z = born_z + double(s.vz) * seconds;
				s.turn = float(seconds) * 0.0006f;
				// From the square of the map it belongs to, to the one it is seen in.
				if (turned) {
					s.x = -s.x;
					s.z = -s.z;
					s.vx = -s.vx;
					s.vz = -s.vz;
					s.lumps += 3.14159265f; // odd outlines turn along
				}
				s.x += double(i - (turned ? cells - 1 - cx : cx)) * cell;
				s.z += double(j - (turned ? cells - 1 - cz : cz)) * cell;
				const double dx = s.x - x;
				const double dz = s.z - z;
				const double far = reach + double(s.radius * kOutline);
				if (dx * dx + dz * dz < far * far && double(s.radius) >= smallest) {
					out.push_back(s);
				}
			}
		}
	}
	return out;
}

WeatherSample Weather::at(const std::vector<Storm> &storms, double x, double z, double clock, const WeatherSettings &settings, double pixel, bool wind) const {
	double wx = x;
	double wz = z;
	const bool turned = wrap_place(wx, wz, m_side);
	const double u = wx / m_side;
	const double v = wz / m_side;
	WeatherSample out;
	const float region = this->region(u, v, clock, pixel);
	const float by_itself = std::clamp(0.36f + 0.62f * region, 0.03f, 0.85f);
	const float chosen = std::clamp(settings.clouds + 1.3f * region * std::min(settings.clouds, 1.0f - settings.clouds), 0.0f, 1.0f);
	out.cloud = mix(chosen, by_itself, settings.natural);
	if (pixel > kSmallStorm) { // storms that aren't drawn one by one
		const float share = mix(settings.storms, natural_storms(u, v, clock), settings.natural);
		out.cloud = unite(out.cloud, 0.45f * share * smoothstep(0.0f, 1.0f, float(pixel / kSmallStorm) - 1.0f));
	}

	// With storms turned all the way up they leave no gaps.
	const float everywhere = smoothstep(0.75f, 1.0f, settings.storms) * (1.0f - settings.natural);
	out.rain = everywhere * std::clamp(0.35f + 0.5f * settings.intensity + 0.5f * region, 0.1f, 1.0f);
	out.tower = everywhere * (0.35f + 0.4f * settings.intensity);
	out.storm = 0.8f * everywhere;
	float push_x = 0.0f;
	float push_z = 0.0f;
	for (const Storm &s : storms) {
		const float dx = float(x - s.x);
		const float dz = float(z - s.z);
		const float squared = dx * dx + dz * dz;
		const float edge = s.radius * kOutline;
		if (squared >= edge * edge) {
			continue;
		}
		const float distance = std::sqrt(squared);
		const float angle = distance > 1.0f ? std::atan2(dz, dx) : 0.0f;
		const float outline = 1.0f + 0.16f * std::sin(3.0f * angle + s.lumps + s.turn) + 0.09f * std::sin(5.0f * angle + s.lumps * 3.0f - s.turn);
		const float r = distance / (s.radius * outline);
		out.rain = unite(out.rain, s.rain * (1.0f - smoothstep(0.35f, 1.0f, r)));
		out.storm = unite(out.storm, std::min(1.0f, s.tower * 2.5f) * (1.0f - smoothstep(0.0f, 1.2f, r)));
		out.tower = std::max(out.tower, s.tower * (1.0f - smoothstep(1.1f, 1.45f, r)));
		out.cloud = unite(out.cloud, std::min(1.0f, s.tower * 1.6f) * (1.0f - smoothstep(0.8f, 1.25f, r)));
		if (wind && distance > 1.0f) {
			// Mostly the way it moves, and turning around its middle.
			const float strength = s.wind * smoothstep(0.0f, 0.35f, r) * (1.0f - smoothstep(0.75f, 1.2f, r));
			const float speed = std::sqrt(s.vx * s.vx + s.vz * s.vz);
			push_x += strength * (0.75f * s.vx / speed - 0.45f * dz / distance);
			push_z += strength * (0.75f * s.vz / speed + 0.45f * dx / distance);
		}
	}
	if (wind) {
		const float usual = kUsualWind * mix(2.6f * settings.wind, 1.0f, settings.natural);
		const int cells = net_cells(m_side / 70000.0);
		const double step = std::floor(clock / 1700.0);
		const float t = smoothstep(0.0f, 1.0f, float(clock / 1700.0 - step));
		const std::uint32_t seed = m_seed + 50021u + std::uint32_t(std::int64_t(step)) * 104729u;
		const auto blow = [&](std::uint32_t salt) {
			const float n = mix(net_shift(seed + salt, u, v, cells), net_shift(seed + salt + 104729u, u, v, cells), t);
			return (turned ? -n : n) * usual * 1.6f;
		};
		out.wind_x = blow(0) + push_x;
		out.wind_z = blow(1) + push_z;
	}
	return out;
}

// Cloudier and clearer regions, about -1..1. What is too small for `pixel` is left out.
float Weather::region(double u, double v, double clock, double pixel) const {
	struct Pattern {
		double size; // metres
		float strength;
		double period; // seconds
	};
	constexpr Pattern kPatterns[] = { { 600000.0, 0.45f, 3300.0 }, { 80000.0, 0.7f, 1900.0 }, { 26000.0, 0.45f, 1100.0 } };
	float out = 0.0f;
	std::uint32_t salt = 3;
	for (const Pattern &p : kPatterns) {
		const float shown = smoothstep(1.5f, 3.0f, float(p.size / std::max(pixel, 1.0)));
		if (shown > 0.0f) {
			out += shown * p.strength * changing_noise(salt, u, v, net_cells(m_side / p.size), clock, p.period);
		}
		++salt;
	}
	return out;
}

WeatherSettings Weather::natural_settings(double x, double z, double clock) const {
	double wx = x;
	double wz = z;
	wrap_place(wx, wz, m_side);
	const double u = wx / m_side;
	const double v = wz / m_side;
	WeatherSettings out;
	out.natural = 0.0f;
	out.storms = natural_storms(u, v, clock);
	out.intensity = 0.5f; // natural storms are as heavy as this setting makes them
	out.clouds = std::clamp(0.36f + 0.62f * region(u, v, clock, 0.0), 0.03f, 0.85f);
	out.wind = 0.4f;
	return out;
}

WeatherSample Weather::sample(double x, double z, double clock, const WeatherSettings &settings) const {
	return at(storms_near(x, z, 0.0, clock, settings, 0.0), x, z, clock, settings, 0.0, true);
}

float Weather::drift_x() const { return std::cos(m_heading) * kDrift; }
float Weather::drift_z() const { return std::sin(m_heading) * kDrift; }

float Weather::gust(double x, double z, double clock) {
	const double t = clock;
	const double a = std::sin(t * 0.83 + x / 170.0) * std::sin(t * 0.37 + z / 230.0);
	const double b = std::sin(t * 2.1 - x / 60.0 + z / 45.0);
	return float(1.0 + 0.28 * a + 0.12 * b);
}

std::vector<std::uint8_t> Weather::picture(double x, double z, double extent, int resolution, double clock, const WeatherSettings &settings) const {
	const double pixel = extent / resolution;
	const std::vector<Storm> storms = storms_near(x, z, extent * 0.7072, clock, settings, pixel > kSmallStorm ? pixel : 0.0);
	std::vector<std::uint8_t> out(std::size_t(resolution) * resolution * 4);
	const auto byte = [](float value) { return std::uint8_t(std::clamp(value, 0.0f, 1.0f) * 255.0f + 0.5f); };
	// In blocks of pixels, each with only the storms that reach into it: from high up there are
	// thousands of them.
	constexpr int kBlock = 16;
	std::vector<std::vector<Storm>> rows((resolution + kBlock - 1) / kBlock);
	const double size = pixel * kBlock;
	for (const Storm &s : storms) {
		const double far = double(s.radius * kOutline);
		const double top = (s.z - z + 0.5 * extent) / size;
		const int last = int(std::floor(std::min(top + far / size, double(rows.size()) - 1.0)));
		for (int row = int(std::floor(std::max(top - far / size, 0.0))); row <= last; ++row) {
			rows[std::size_t(row)].push_back(s);
		}
	}
	std::vector<Storm> here;
	for (int block = 0; block < int(rows.size()) * int(rows.size()); ++block) {
		const int from_i = block % int(rows.size()) * kBlock;
		const int from_j = block / int(rows.size()) * kBlock;
		const double left = x - 0.5 * extent + from_i * pixel;
		here.clear();
		for (const Storm &s : rows[std::size_t(from_j / kBlock)]) {
			const double far = double(s.radius * kOutline);
			if (s.x + far > left && s.x - far < left + size) {
				here.push_back(s);
			}
		}
		for (int k = 0; k < kBlock * kBlock; ++k) {
			const int i = from_i + k % kBlock;
			const int j = from_j + k / kBlock;
			if (i >= resolution || j >= resolution) {
				continue;
			}
			const WeatherSample s = at(here, x + (double(i) + 0.5) * pixel - 0.5 * extent, z + (double(j) + 0.5) * pixel - 0.5 * extent, clock, settings, pixel, false);
			std::uint8_t *p = out.data() + (std::size_t(j) * resolution + i) * 4;
			p[0] = byte(s.cloud);
			p[1] = byte(s.rain);
			p[2] = byte(s.storm);
			p[3] = byte(s.tower);
		}
	}
	return out;
}

} // namespace unp::worldgen
