#pragma once
// The waves of the sea, as a pure function of place and time. Physics (floating, swimming) and
// the picture (project/assets/shaders/sea.gdshaderinc) use the same ones, so things ride on the
// waves you see, and players whose clocks agree see the same waves.
//
// Twelve trains of waves in three bands: long swell that only a storm raises, waves of the
// middle length, and short chop that is there in any wind. Their lengths and speeds follow deep
// water (a wave of length L runs at sqrt(g L / 2 pi)); their directions are spread around one
// way, the short ones more widely, so the sea never shows one pattern twice in sight. `storm`
// (0..1, from the wind: Weather.Look.sea()) decides how high they are: a few centimetres in still
// air, a metre and a half at 10 m/s, five or more in a gale.

#include <algorithm>
#include <cmath>

namespace unp {

// `x`, `z`: how many fit in kWaveRepeat metres along each axis (whole numbers, so the pattern
// repeats there). `speed`: radians per second, a whole number of turns in kWavePeriod seconds.
// `band`: 0 swell, 1 middle, 2 chop (band_share()).
struct Wave {
	float x, z;
	float speed;
	float height; // share of the pattern
	int band;
};
inline constexpr double kWaveRepeat = 4096.0;
inline constexpr double kWavePeriod = 3600.0;
inline constexpr double kTurn = 6.283185307179586;
inline constexpr int kWaveCount = 12;
inline constexpr Wave kWaves[kWaveCount] = {
	{ 19.0f, 10.0f, float(326.0 * kTurn / kWavePeriod), 0.30f, 0 },   // 191 m
	{ 25.0f, 10.0f, float(365.0 * kTurn / kWavePeriod), 0.26f, 0 },   // 152 m
	{ 26.0f, 22.0f, float(410.0 * kTurn / kWavePeriod), 0.22f, 0 },   // 120 m
	{ 41.0f, 13.0f, float(461.0 * kTurn / kWavePeriod), 0.18f, 0 },   // 95 m
	{ 46.0f, 36.0f, float(537.0 * kTurn / kWavePeriod), 0.20f, 1 },   // 70 m
	{ 68.0f, 31.0f, float(608.0 * kTurn / kWavePeriod), 0.17f, 1 },   // 55 m
	{ 95.0f, -1.0f, float(685.0 * kTurn / kWavePeriod), 0.14f, 1 },   // 43 m
	{ 98.0f, 70.0f, float(771.0 * kTurn / kWavePeriod), 0.12f, 1 },   // 34 m
	{ 142.0f, -95.0f, float(919.0 * kTurn / kWavePeriod), 0.10f, 2 }, // 24 m
	{ 218.0f, 102.0f, float(1090.0 * kTurn / kWavePeriod), 0.08f, 2 }, // 17 m
	{ 298.0f, -166.0f, float(1298.0 * kTurn / kWavePeriod), 0.06f, 2 }, // 12 m
	{ 433.0f, -211.0f, float(1543.0 * kTurn / kWavePeriod), 0.045f, 2 }, // 8.5 m
};
inline constexpr float kHighestWave = 10.0f; // metres above the still sea, in the worst storm

// How much of each band there is at this `storm`: swell only in strong winds, chop always.
inline double band_share(int band, double storm) {
	switch (band) {
		case 0: return storm * storm;
		case 1: return 0.25 + 0.75 * std::min(storm * 1.6, 1.0);
		default: return 1.0 - 0.35 * storm;
	}
}

// Metres the pattern (about -0.7..1.6) is multiplied by out at sea, at this `storm`.
inline double sea_scale(double storm) {
	return 0.06 + 6.5 * std::pow(std::clamp(storm, 0.0, 1.0), 1.7);
}

// How big the waves are over water this deep: none on the beach, at most a little under half the
// depth close to the shore (they break there), all of sea_scale() far out. The same as
// sea_strength() in sea.gdshaderinc.
inline double wave_strength(double depth, double storm) {
	const double shore = std::clamp((depth - 0.3) / 1.2, 0.0, 1.0);
	const double t = std::clamp((depth - 6.0) / 54.0, 0.0, 1.0);
	const double out_to_sea = t * t * (3.0 - 2.0 * t);
	return shore * std::min(sea_scale(storm) * (0.6 + 0.4 * out_to_sea), 0.05 + 0.3 * depth);
}

// The pattern of the waves, before wave_strength(): about -0.7..1.6. Sharper at the top than at
// the bottom, and coming in groups.
inline double wave_pattern(double x, double z, double time, double storm) {
	x = std::fmod(x, kWaveRepeat) * (kTurn / kWaveRepeat);
	z = std::fmod(z, kWaveRepeat) * (kTurn / kWaveRepeat);
	time = std::fmod(time, kWavePeriod);
	double sum = 0.0;
	double total = 0.0;
	for (const Wave &w : kWaves) {
		const double share = double(w.height) * band_share(w.band, storm);
		sum += (std::exp(std::sin(x * double(w.x) + z * double(w.z) - time * double(w.speed))) - 1.266) * share;
		total += share;
	}
	const double group = 0.8 + 0.35 * std::sin(x * 11.0 - z * 17.0 - time * (90.0 * kTurn / kWavePeriod)) *
			std::sin(x * 19.0 + z * 7.0 + time * (63.0 * kTurn / kWavePeriod));
	return sum / std::max(total, 1e-6) * group;
}

// Height of the surface above the still sea. `depth`: of the water there; waves grow with it.
// `storm`: 0..1.
inline double wave_height(double x, double z, double time, double depth, double storm) {
	const double strength = wave_strength(depth, storm);
	return strength <= 0.0 ? 0.0 : wave_pattern(x, z, time, storm) * strength;
}

} // namespace unp
