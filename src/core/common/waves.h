#pragma once
// The waves of the sea, as a pure function of place and time. Physics (floating, swimming) and
// the picture (project/assets/shaders/sea.gdshaderinc) use the same ones, so things ride on the
// waves you see, and players whose clocks agree see the same waves.
//
// Twelve trains of waves in three bands: long swell that only a storm raises, waves of the
// middle length, and short chop that is there in any wind. Their lengths and speeds follow deep
// water (a wave of length L runs at sqrt(g L / 2 pi)); their directions are spread around the
// way the wind blows (SeaHeading), the short ones more widely, so the sea never shows one
// pattern twice in sight. `storm`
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

// The trains as they run with the wind: length, angle off the wind's way, share, band. The shortest
// is 15 m, so even near the camera the sea moves in waves a boat rides, not in ripples.
struct WaveTrain {
	double length;  // metres
	double angle;   // degrees off the way the wind blows
	float height;
	int band;
};
inline constexpr WaveTrain kWaveTrains[kWaveCount] = {
	{ 220.0, 0.0, 0.30f, 0 }, { 170.0, 12.0, 0.26f, 0 }, { 130.0, -15.0, 0.22f, 0 }, { 100.0, 20.0, 0.18f, 0 },
	{ 75.0, -25.0, 0.20f, 1 }, { 58.0, 30.0, 0.17f, 1 }, { 46.0, -10.0, 0.14f, 1 }, { 37.0, 38.0, 0.12f, 1 },
	{ 30.0, -40.0, 0.10f, 2 }, { 24.0, 45.0, 0.08f, 2 }, { 19.0, -30.0, 0.06f, 2 }, { 15.0, 20.0, 0.045f, 2 },
};

// The waves run one of kHeadings ways, the one nearest the wind's (heading h: the angle
// h / kHeadings of a turn from +x toward +z). Whole numbers of waves in kWaveRepeat for each.
inline constexpr int kHeadings = 16;

inline const Wave &wave(int heading, int i) {
	struct Table {
		Wave w[kHeadings][kWaveCount];
		Table() {
			for (int h = 0; h < kHeadings; ++h) {
				for (int i = 0; i < kWaveCount; ++i) {
					const WaveTrain &t = kWaveTrains[i];
					const double a = kTurn * (double(h) / kHeadings + t.angle / 360.0);
					const double n = kWaveRepeat / t.length;
					const double x = std::round(n * std::cos(a));
					const double z = std::round(n * std::sin(a));
					// Deep water: a wave of length L runs at sqrt(g L / 2 pi).
					const double k = kTurn * std::sqrt(x * x + z * z) / kWaveRepeat;
					const double turns = std::round(std::sqrt(9.81 * k) * kWavePeriod / kTurn);
					w[h][i] = { float(x), float(z), float(turns * kTurn / kWavePeriod), t.height, t.band };
				}
			}
		}
	};
	static const Table table;
	return table.w[((heading % kHeadings) + kHeadings) % kHeadings][i];
}

// Which way the waves run: they turn from one heading to the next over a minute or two
// (Weather keeps it), the old ones dying down as the new ones grow. `turned` 0..1.
struct SeaHeading {
	int from = 0;
	int to = 0;
	double turned = 1.0;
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

// Metres the pattern (about -0.7..1.6) is multiplied by out at sea, at this `storm`: small waves
// even in a calm, growing with the wind, twice as big again in a gale (sea.gdshaderinc).
inline double sea_scale(double storm) {
	const double s = std::clamp(storm, 0.0, 1.0);
	const double t = std::clamp((s - 0.45) / 0.35, 0.0, 1.0);
	return std::min(0.2 + 6.5 * std::pow(s, 1.7) * (1.0 + t * t * (3.0 - 2.0 * t)), 9.0);
}

// How big the waves are over water this deep: none on the beach, at most a little under half the
// depth close to the shore (they break there), half of sea_scale() from 6 m deep, growing to all of
// it (twice as high) 60 m deep and more. The same as
// sea_strength() in sea.gdshaderinc.
inline double wave_strength(double depth, double storm) {
	const double shore = std::clamp((depth - 0.3) / 1.2, 0.0, 1.0);
	const double t = std::clamp((depth - 6.0) / 54.0, 0.0, 1.0);
	const double out_to_sea = t * t * (3.0 - 2.0 * t);
	return shore * std::min(sea_scale(storm) * (0.5 + 0.5 * out_to_sea), 0.05 + 0.3 * depth);
}

// One heading's waves, before wave_strength(): about -0.7..1.6. Sharper at the top than at the
// bottom. `x`, `z` already in turns of kWaveRepeat (radians).
inline double heading_pattern(double x, double z, double time, double storm, int heading) {
	double sum = 0.0;
	double total = 0.0;
	for (int i = 0; i < kWaveCount; ++i) {
		const Wave &w = wave(heading, i);
		const double share = double(w.height) * band_share(w.band, storm);
		sum += (std::exp(std::sin(x * double(w.x) + z * double(w.z) - time * double(w.speed))) - 1.266) * share;
		total += share;
	}
	return sum / std::max(total, 1e-6);
}

// The pattern of the waves, before wave_strength(): about -0.7..1.6, coming in groups.
inline double wave_pattern(double x, double z, double time, double storm, const SeaHeading &heading = {}) {
	x = std::fmod(x, kWaveRepeat) * (kTurn / kWaveRepeat);
	z = std::fmod(z, kWaveRepeat) * (kTurn / kWaveRepeat);
	time = std::fmod(time, kWavePeriod);
	const double turned = std::clamp(heading.turned, 0.0, 1.0);
	double sum = 0.0;
	if (turned < 1.0) {
		sum += (1.0 - turned) * heading_pattern(x, z, time, storm, heading.from);
	}
	if (turned > 0.0) {
		sum += turned * heading_pattern(x, z, time, storm, heading.to);
	}
	const double group = 0.8 + 0.35 * std::sin(x * 11.0 - z * 17.0 - time * (90.0 * kTurn / kWavePeriod)) *
			std::sin(x * 19.0 + z * 7.0 + time * (63.0 * kTurn / kWavePeriod));
	return sum * group;
}

// Height of the surface above the still sea. `depth`: of the water there; waves grow with it.
// `storm`: 0..1.
inline double wave_height(double x, double z, double time, double depth, double storm, const SeaHeading &heading = {}) {
	const double strength = wave_strength(depth, storm);
	return strength <= 0.0 ? 0.0 : wave_pattern(x, z, time, storm, heading) * strength;
}

} // namespace unp
