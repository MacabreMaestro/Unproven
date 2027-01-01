#include "core/worldgen/weather.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/world_map.h"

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
// Over the open sea the large ones grow up to kOceanGrowth times as wide; land blunts them again.
constexpr float kOceanGrowth = 1.8f;
constexpr Size kSizes[] = {
	{ 32000.0, 6000.0f, 15000.0f, 2700.0f, 4800.0f },
	{ 15000.0, 1800.0f, 4500.0f, 1300.0f, 2400.0f },
};
constexpr float kDrift = 11.0f;       // m/s, that the weather moves along
constexpr float kFastest = kDrift * 1.15f;
constexpr float kOutline = 1.5f;      // storm clouds reach this many radii
constexpr float kStormWind = 26.0f;   // m/s, in the windiest
constexpr float kUsualWind = 8.0f;
constexpr int kClimateSize = 192;     // pixels of the climate's picture
constexpr double kSmallStorm = 2500.0; // metres: a picture with larger pixels leaves some out

float mix(float a, float b, float t) { return a + (b - a) * t; }
float unite(float a, float b) { return 1.0f - (1.0f - a) * (1.0f - b); }

} // namespace

Weather::Weather(std::uint64_t seed, double side, const WorldMap *map, bool storms) : m_side(side), m_storms(storms) {
	Rng rng(seed ^ 0x57EA7BE5ull);
	m_seed = rng.next_u32();
	m_heading = rng.range(0.0f, 6.2831853f);
	if (map == nullptr || map->empty()) {
		return;
	}
	// The mean of the map's pixels in each of ours.
	const int res = map->resolution();
	m_climate_size = std::min(kClimateSize, res);
	std::vector<Climate> fine(std::size_t(m_climate_size) * m_climate_size);
	for (int j = 0; j < m_climate_size; ++j) {
		for (int i = 0; i < m_climate_size; ++i) {
			Climate sum;
			int count = 0;
			for (int y = j * res / m_climate_size; y < (j + 1) * res / m_climate_size; ++y) {
				for (int x = i * res / m_climate_size; x < (i + 1) * res / m_climate_size; ++x) {
					const std::size_t p = std::size_t(y) * res + x;
					const bool land = map->shape()[p] > 0.0f;
					sum.sea += land ? 0.0f : 1.0f;
					sum.dry += land ? map->desert()[p] : 0.0f;
					sum.cold += map->arctic()[p];
					sum.high += land ? map->rugged()[p] : 0.0f;
					sum.ground += std::max(map->elevation()[p], 0.0f) * WorldMap::kMaxLandMeters;
					sum.lush += land ? map->rainforest()[p] : 0.0f;
					++count;
				}
			}
			const float n = 1.0f / float(std::max(count, 1));
			fine[std::size_t(j) * m_climate_size + i] = { sum.sea * n, sum.dry * n, sum.cold * n, sum.high * n, sum.ground * n, sum.lush * n };
		}
	}
	// Softened: the weather doesn't stop at a coast.
	m_climate.resize(fine.size());
	for (int j = 0; j < m_climate_size; ++j) {
		for (int i = 0; i < m_climate_size; ++i) {
			Climate sum;
			for (int k = 0; k < 9; ++k) {
				std::int64_t x = i + k % 3 - 1;
				std::int64_t y = j + k / 3 - 1;
				wrap_cell(x, y, m_climate_size);
				const Climate &c = fine[std::size_t(y) * m_climate_size + std::size_t(x)];
				const float w = (k % 3 == 1 ? 0.5f : 0.25f) * (k / 3 == 1 ? 0.5f : 0.25f);
				sum.sea += c.sea * w;
				sum.dry += c.dry * w;
				sum.cold += c.cold * w;
				sum.high += c.high * w;
				sum.ground += c.ground * w;
				sum.lush += c.lush * w;
			}
			m_climate[std::size_t(j) * m_climate_size + i] = sum;
		}
	}
}

// How much water is in the air, 0..1; 0.5 over ordinary land.
float Weather::Climate::damp() const { return std::clamp(0.5f + 0.3f * sea + 0.15f * high - 0.5f * dry - 0.1f * cold, 0.0f, 1.0f); }

Weather::Climate Weather::climate(double u, double v) const {
	if (m_climate.empty()) {
		return {};
	}
	const double x = (u + 0.5) * m_climate_size - 0.5;
	const double y = (v + 0.5) * m_climate_size - 0.5;
	const double fx = std::floor(x);
	const double fy = std::floor(y);
	const float tx = float(x - fx);
	const float ty = float(y - fy);
	Climate out;
	for (int k = 0; k < 4; ++k) {
		std::int64_t i = std::int64_t(fx) + (k & 1);
		std::int64_t j = std::int64_t(fy) + (k >> 1);
		wrap_cell(i, j, m_climate_size);
		const Climate &c = m_climate[std::size_t(j) * m_climate_size + std::size_t(i)];
		const float w = ((k & 1) ? tx : 1.0f - tx) * ((k >> 1) ? ty : 1.0f - ty);
		out.sea += c.sea * w;
		out.dry += c.dry * w;
		out.cold += c.cold * w;
		out.high += c.high * w;
		out.ground += c.ground * w;
		out.lush += c.lush * w;
	}
	out.ground /= std::max(1.0f - out.sea, 0.4f); // of the land alone: the sea next to it doesn't pull it down
	return out;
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
	return (0.04f + 0.96f * smoothstep(-0.6f, 0.45f, n)) * (0.12f + 1.76f * climate(u, v).damp()) * 0.9f;
}

std::vector<Weather::Storm> Weather::storms_near(double x, double z, double reach, double clock, double smallest) const {
	std::vector<Storm> out;
	if (!m_storms) {
		return out;
	}
	std::uint32_t salt = 0;
	for (const Size &size : kSizes) {
		salt += 977u;
		if (double(size.largest) < smallest) {
			continue;
		}
		const std::int64_t cells = net_cells(m_side / size.spacing);
		const double cell = m_side / double(cells);
		const double wander = double(kFastest) * double(size.longest) * 0.5 + double(size.largest * kOceanGrowth * kOutline);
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
				const float wanted = natural_storms(born_x / m_side, born_z / m_side, clock);
				const float there = std::clamp((wanted * 1.15f - roll) / 0.15f, 0.0f, 1.0f);
				const float alive = there * smoothstep(0.0f, 0.3f, age) * (1.0f - smoothstep(0.7f, 1.0f, age));
				if (alive <= 0.002f) {
					continue;
				}
				const float heavy = 0.35f + 0.65f * strength;
				s.radius *= 0.35f + 0.65f * alive;
				s.rain = heavy * alive;
				s.tower = alive * (0.3f + 0.7f * heavy) * mix(0.75f, 1.0f, (s.radius - 1800.0f) / 13200.0f);
				s.wind = windiness * windiness * heavy * alive * kStormWind;
				s.vx = std::cos(heading) * speed;
				s.vz = std::sin(heading) * speed;
				const double seconds = (double(age) - 0.5) * life;
				s.x = born_x + double(s.vx) * seconds;
				s.z = born_z + double(s.vz) * seconds;
				// The large ones, wherever they are now: wider the more open sea is around (the
				// climate is softened over a few of its pixels, so this changes smoothly as they go).
				const float open_sea = climate(s.x / m_side, s.z / m_side).sea;
				const float large = smoothstep(4000.0f, 12000.0f, s.radius);
				s.radius *= 1.0f + (kOceanGrowth - 1.0f) * large * open_sea * open_sea;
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

WeatherSample Weather::at(const std::vector<Storm> &storms, double x, double z, const WeatherMoment &moment, double pixel, Want want) const {
	const double clock = moment.clock;
	const bool wind = want != Want::Sky;
	double wx = x;
	double wz = z;
	const bool turned = wrap_place(wx, wz, m_side);
	const double u = wx / m_side;
	const double v = wz / m_side;
	const Climate here = climate(u, v);
	const float damp = here.damp();
	WeatherSample out;
	out.cloud = std::clamp(0.34f + 0.6f * region(u, v, clock, pixel) + 0.55f * (damp - 0.5f) + 0.12f * here.cold, 0.02f, m_storms ? 0.88f : 0.6f);
	if (m_storms && pixel > kSmallStorm) { // storms that aren't drawn one by one
		out.cloud = unite(out.cloud, 0.45f * std::min(1.0f, natural_storms(u, v, clock)) * smoothstep(0.0f, 1.0f, float(pixel / kSmallStorm) - 1.0f));
	}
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
	// Storms rain about a third more over rainforest and a third less over desert (the climate is
	// softened over the map, so the numbers here are a little higher).
	out.rain = std::min(out.rain * (1.0f + 0.4f * here.lush) * (1.0f - 0.38f * here.dry), 1.0f);
	if (wind) {
		const float usual = kUsualWind * (0.75f + 0.6f * here.sea + 0.35f * here.cold + 0.35f * here.high);
		const int cells = net_cells(m_side / 70000.0);
		const double step = std::floor(clock / 1700.0);
		const float t = smoothstep(0.0f, 1.0f, float(clock / 1700.0 - step));
		const std::uint32_t seed = m_seed + 50021u + std::uint32_t(std::int64_t(step)) * 104729u;
		const auto blow = [&](std::uint32_t salt) {
			const float n = mix(net_shift(seed + salt, u, v, cells), net_shift(seed + salt + 104729u, u, v, cells), t);
			return (turned ? -n : n) * usual;
		};
		// Mostly the way the weather moves, harder in some regions than in others. Where the map's
		// edges meet, that way turns round: the wind is still in between.
		const float edge = smoothstep(0.0f, 0.04f, float(0.5 - std::max(std::fabs(u), std::fabs(v))));
		const float along = usual * edge * (0.75f + 1.1f * changing_noise(7, u, v, net_cells(m_side / 110000.0), clock, 2100.0)) * (turned ? -1.0f : 1.0f);
		// Spells: for a while it dies down to nothing over a stretch of country some tens of
		// kilometres wide, or blows harder, and within that it differs a little from place to place.
		// Storms blow whatever the spell.
		const float spell = changing_noise(17, u, v, net_cells(m_side / 26000.0), clock, 1500.0);
		const float patches = changing_noise(18, u, v, net_cells(m_side / 7000.0), clock, 700.0);
		const float lull = smoothstep(-0.6f, 0.2f, spell) * (0.8f + 0.5f * std::max(spell, 0.0f)) * (0.85f + 0.3f * patches);
		out.wind_x = (along * std::cos(m_heading) + blow(0)) * lull + push_x;
		out.wind_z = (along * std::sin(m_heading) + blow(1)) * lull + push_z;

		// Fog lies in patches. On land it forms in the still, cooling air of the evening and the night,
		// is thickest and most common around sunrise and is gone by late morning, except over the
		// dampest land. At sea it drifts about at all hours over a good part of the water, most over
		// cold seas. Wind blows it away, at sea only a strong one.
		const float hour = float(moment.time_of_day) * 24.0f;
		const float morning = smoothstep(2.5f, 5.5f, hour) * (1.0f - smoothstep(8.0f, 10.5f, hour));
		const float evening = smoothstep(17.0f, 19.5f, hour) * (1.0f - smoothstep(21.5f, 24.0f, hour));
		const float day = smoothstep(6.0f, 11.0f, hour) * (1.0f - smoothstep(15.0f, 19.0f, hour));
		const float likely = std::max({ morning, 0.75f * evening, 0.45f * (1.0f - day), 0.5f * smoothstep(0.7f, 1.0f, damp) });
		const float land_n = changing_noise(11, u, v, net_cells(m_side / 58000.0), clock, 1600.0) + 0.5f * changing_noise(12, u, v, net_cells(m_side / 22000.0), clock, 1100.0);
		const float sea_n = changing_noise(13, u, v, net_cells(m_side / 90000.0), clock, 2400.0) + 0.5f * changing_noise(14, u, v, net_cells(m_side / 32000.0), clock, 1300.0);
		const float land_fog = smoothstep(0.0f, 0.6f, land_n + 1.2f * (damp - 0.5f) - 0.06f - 0.45f * (1.0f - likely)) * smoothstep(0.0f, 0.4f, likely);
		const float sea_fog = smoothstep(0.05f, 0.6f, sea_n + 0.25f * here.cold + 0.06f * std::max(morning, evening) - 0.03f * day);
		const float speed = std::sqrt(out.wind_x * out.wind_x + out.wind_z * out.wind_z);
		out.fog = 0.85f * mix(land_fog, sea_fog, here.sea) * (1.0f - smoothstep(mix(5.0f, 9.0f, here.sea), mix(12.0f, 18.0f, here.sea), speed)) * (1.0f - out.rain);
		out.fog_top = here.ground + 70.0f + 194.0f * out.fog;
	}
	if (!moment.local.empty()) {
		put_local(out, x, z, moment);
	}
	return out;
}

void Weather::put_local(WeatherSample &out, double x, double z, const WeatherMoment &moment) const {
	const WeatherSample own = out;
	WeatherSample sum = {};
	float total = 0.0f;
	for (const LocalWeather &l : moment.local) {
		const float time = float(std::clamp((moment.clock - l.from) / kLocalBlend, 0.0, 1.0) * (1.0 - std::clamp((moment.clock - l.until) / kLocalBlend, 0.0, 1.0)));
		if (time <= 0.0f) {
			continue;
		}
		double lx = l.x;
		double lz = l.z;
		const bool turned = nearest_copy(lx, lz, x, z, m_side);
		const float dx = float(x - lx);
		const float dz = float(z - lz);
		const float distance = std::sqrt(dx * dx + dz * dz);
		if (distance >= float(kLocalReach)) {
			continue;
		}
		const float angle = distance > 1.0f ? std::atan2(dz, dx) : 0.0f;
		const float outline = 1.0f - 0.07f * (1.0f + std::sin(3.0f * angle + 1.0f)) - 0.04f * (1.0f + std::sin(5.0f * angle));
		const float w = time * (1.0f - smoothstep(0.5f, 1.0f, distance / float(kLocalReach) / outline));
		if (w <= 0.0f) {
			continue;
		}
		WeatherSample s = own;
		if (l.cloud >= 0.0f) {
			s.cloud = l.cloud;
		}
		if (l.rain >= 0.0f) { // it brings the clouds it falls from
			s.rain = l.rain;
			s.storm = 0.85f * smoothstep(0.1f, 0.5f, l.rain);
			s.tower = smoothstep(0.25f, 0.9f, l.rain);
			s.cloud = std::max(s.cloud, smoothstep(0.0f, 0.35f, l.rain));
		}
		if (l.fog >= 0.0f) {
			s.fog = l.fog;
			s.fog_top = std::max(own.fog_top, l.ground + 52.0f + 212.0f * l.fog);
		}
		if (l.wind >= 0.0f || l.heading >= 0.0f) {
			const float blowing = std::sqrt(own.wind_x * own.wind_x + own.wind_z * own.wind_z);
			const float speed = l.wind >= 0.0f ? l.wind * kFullWind : blowing;
			float way_x = std::cos(m_heading);
			float way_z = std::sin(m_heading);
			if (l.heading >= 0.0f) {
				way_x = std::cos(l.heading) * (turned ? -1.0f : 1.0f);
				way_z = std::sin(l.heading) * (turned ? -1.0f : 1.0f);
			} else if (blowing > 0.01f) {
				way_x = own.wind_x / blowing;
				way_z = own.wind_z / blowing;
			}
			s.wind_x = way_x * speed;
			s.wind_z = way_z * speed;
		}
		sum.cloud += w * s.cloud;
		sum.rain += w * s.rain;
		sum.storm += w * s.storm;
		sum.tower += w * s.tower;
		sum.wind_x += w * s.wind_x;
		sum.wind_z += w * s.wind_z;
		sum.fog += w * s.fog;
		sum.fog_top += w * s.fog_top;
		total += w;
	}
	if (total <= 0.0f) {
		return;
	}
	const float share = 1.0f / std::max(total, 1.0f);
	const float rest = std::max(0.0f, 1.0f - total);
	out.cloud = own.cloud * rest + sum.cloud * share;
	out.rain = own.rain * rest + sum.rain * share;
	out.storm = own.storm * rest + sum.storm * share;
	out.tower = own.tower * rest + sum.tower * share;
	out.wind_x = own.wind_x * rest + sum.wind_x * share;
	out.wind_z = own.wind_z * rest + sum.wind_z * share;
	out.fog = own.fog * rest + sum.fog * share;
	out.fog_top = own.fog_top * rest + sum.fog_top * share;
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

WeatherSample Weather::sample(double x, double z, const WeatherMoment &moment) const {
	return at(storms_near(x, z, 0.0, moment.clock, 0.0), x, z, moment, 0.0, Want::All);
}

float Weather::drift_x() const { return std::cos(m_heading) * kDrift; }
float Weather::drift_z() const { return std::sin(m_heading) * kDrift; }

float Weather::gust(double x, double z, double clock) {
	const double t = clock;
	const double a = std::sin(t * 0.83 + x / 170.0) * std::sin(t * 0.37 + z / 230.0);
	const double b = std::sin(t * 2.1 - x / 60.0 + z / 45.0);
	return float(1.0 + 0.28 * a + 0.12 * b);
}

std::vector<std::uint8_t> Weather::picture(double x, double z, double extent, int resolution, const WeatherMoment &moment) const {
	const double pixel = extent / resolution;
	const std::vector<Storm> storms = storms_near(x, z, extent * 0.7072, moment.clock, pixel > kSmallStorm ? pixel : 0.0);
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
			const WeatherSample s = at(here, x + (double(i) + 0.5) * pixel - 0.5 * extent, z + (double(j) + 0.5) * pixel - 0.5 * extent, moment, pixel, Want::Sky);
			std::uint8_t *p = out.data() + (std::size_t(j) * resolution + i) * 4;
			p[0] = byte(s.cloud);
			p[1] = byte(s.rain);
			p[2] = byte(s.storm);
			p[3] = byte(s.tower);
		}
	}
	return out;
}

std::vector<float> Weather::air_picture(double x, double z, double extent, int resolution, const WeatherMoment &moment) const {
	const double pixel = extent / resolution;
	// Storms count for the wind; from high up, where nobody could tell, they are left out.
	const std::vector<Storm> storms = pixel > kSmallStorm * 2.0 ? std::vector<Storm>() : storms_near(x, z, extent * 0.7072, moment.clock, pixel);
	std::vector<float> out;
	out.reserve(std::size_t(resolution) * resolution * 4);
	for (int j = 0; j < resolution; ++j) {
		for (int i = 0; i < resolution; ++i) {
			const double px = x + (double(i) + 0.5) * pixel - 0.5 * extent;
			const double pz = z + (double(j) + 0.5) * pixel - 0.5 * extent;
			const WeatherSample s = at(storms, px, pz, moment, pixel, Want::Air);
			out.insert(out.end(), { s.fog, s.fog_top, s.wind_x, s.wind_z });
		}
	}
	return out;
}

} // namespace unp::worldgen
