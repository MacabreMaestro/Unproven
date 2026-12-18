#pragma once
// The waves of the sea, as a pure function of place and time. Physics (floating, swimming) and
// the picture (project/assets/shaders/sea.gdshaderinc) use the same ones, so things ride on the
// waves you see, and players whose clocks agree see the same waves.

#include <algorithm>
#include <cmath>

namespace unp {

// `x`, `z`: how many fit in kWaveRepeat metres along each axis (whole numbers, so the pattern
// repeats there). `speed`: radians per second, a whole number of turns in kWavePeriod seconds.
struct Wave {
	float x, z;
	float speed;
	float height; // metres
};
inline constexpr double kWaveRepeat = 4096.0;
inline constexpr double kWavePeriod = 3600.0;
inline constexpr double kTurn = 6.283185307179586;
inline constexpr Wave kWaves[] = {
	{ 53.0f, 37.0f, float(570.0 * kTurn / kWavePeriod), 0.27f },
	{ 71.0f, -29.0f, float(617.0 * kTurn / kWavePeriod), 0.2f },
	{ 22.0f, 101.0f, float(716.0 * kTurn / kWavePeriod), 0.17f },
	{ 137.0f, 61.0f, float(865.0 * kTurn / kWavePeriod), 0.115f },
	{ 163.0f, -149.0f, float(1047.0 * kTurn / kWavePeriod), 0.08f },
	{ 211.0f, 283.0f, float(1324.0 * kTurn / kWavePeriod), 0.055f },
};
inline constexpr float kHighestWave = 5.0f; // metres above the still sea, in the worst storm

// How big the waves are over water this deep, as a share of wave_pattern(): none on the beach,
// about as high as the water is deep close to the shore (up to a metre or so), twice that far
// out to sea. `storm`: 0..1. The same as sea_strength() in sea.gdshaderinc.
inline double wave_strength(double depth, double storm) {
	const double shore = std::clamp((depth - 0.3) / 1.2, 0.0, 1.0);
	const double t = std::clamp((depth - 6.0) / 54.0, 0.0, 1.0);
	const double out_to_sea = t * t * (3.0 - 2.0 * t);
	return shore * (0.7 + 1.3 * out_to_sea) * (0.85 + 0.65 * storm);
}

// Height of the surface above the still sea. `depth`: of the water there; waves grow with it.
// `storm`: 0..1.
inline double wave_height(double x, double z, double time, double depth, double storm) {
	const double strength = wave_strength(depth, storm);
	if (strength <= 0.0) {
		return 0.0;
	}
	x = std::fmod(x, kWaveRepeat) * (kTurn / kWaveRepeat);
	z = std::fmod(z, kWaveRepeat) * (kTurn / kWaveRepeat);
	time = std::fmod(time, kWavePeriod);
	// Sharper at the top than at the bottom, and coming in groups.
	double sum = 0.0;
	for (const Wave &w : kWaves) {
		sum += (std::exp(std::sin(x * double(w.x) + z * double(w.z) - time * double(w.speed))) - 1.266) * double(w.height);
	}
	const double group = 0.8 + 0.35 * std::sin(x * 11.0 - z * 17.0 - time * (90.0 * kTurn / kWavePeriod)) *
			std::sin(x * 19.0 + z * 7.0 + time * (63.0 * kTurn / kWavePeriod));
	return sum * group * strength;
}

} // namespace unp
