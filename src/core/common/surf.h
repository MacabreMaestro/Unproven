#pragma once
// Waves that roll in to a shore, break and run up the beach, as a pure function of place and time:
// the same ones project/assets/shaders/surf.gdshaderinc draws, so what floats rides on them and what
// stands in them is pushed by the wave that is seen. Everything here has its twin there.
//
// `out`: metres from the shore of the sea, below 0 on land; `height`: of the ground above the sea
// (measure_shore()). `storm`: 0..1, as in waves.h.

#include "core/common/waves.h"

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace unp {

inline constexpr double kSurfPeriod = 7.5;   // seconds from one wave to the next
inline constexpr double kSurfCount = 480.0;  // waves in the sea's hour
inline constexpr double kSurfInland = 40.0;  // metres up a beach they may ever get
inline constexpr double kSurfFurthest = 100.0; // metres out where they begin, in the worst storm
inline constexpr double kSurfTurns = 0.3;    // the part of its time a wave runs up; then it drains
inline constexpr double kSurfEbb = 0.15;     // how far below the still sea it drains, as a share of the run-up

inline double surf_mix(double a, double b, double t) { return a + (b - a) * t; }
inline double surf_step(double from, double to, double x) {
	const double t = std::clamp((x - from) / (to - from), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

// wrapped_hash() and wrapped_noise() of world_common.gdshaderinc.
inline double wrapped_hash(std::int32_t x, std::int32_t y) {
	std::uint32_t h = std::uint32_t(x) * 1664525u ^ std::uint32_t(y) * 1013904223u;
	h ^= h >> 16u;
	h *= 0x7feb352du;
	h ^= h >> 15u;
	h *= 0x846ca68bu;
	h ^= h >> 16u;
	return double(h) / 4294967295.0;
}
inline double wrapped_noise(double x, double z, int cells) {
	const auto wrap = [cells](double v) { return std::int32_t(v - std::floor(v / cells) * cells); };
	const double px = x * cells / kWaveRepeat, pz = z * cells / kWaveRepeat;
	const double ix = std::floor(px), iz = std::floor(pz);
	double fx = px - ix, fz = pz - iz;
	fx = fx * fx * (3.0 - 2.0 * fx);
	fz = fz * fz * (3.0 - 2.0 * fz);
	const std::int32_t x0 = wrap(ix), x1 = wrap(ix + 1.0), z0 = wrap(iz), z1 = wrap(iz + 1.0);
	return surf_mix(surf_mix(wrapped_hash(x0, z0), wrapped_hash(x1, z0), fx), surf_mix(wrapped_hash(x0, z1), wrapped_hash(x1, z1), fx), fz);
}

// Metres between two waves, and how far out they begin: more in a storm.
inline double surf_length(double storm) { return surf_mix(17.0, 30.0, storm); }
inline double surf_from(double storm) { return surf_mix(60.0, kSurfFurthest, storm); }

// Counts the waves that have come by: a crest passes at every whole number.
inline double surf_phase(double x, double z, double time, double storm, double out) {
	return std::fmod(time, kWavePeriod) / kSurfPeriod + std::max(out, 0.0) / surf_length(storm) + 0.95 * wrapped_noise(x, z, 80) + 0.3 * wrapped_noise(x, z, 300);
}

// Each wave has its own size, 0.5..1.
inline double surf_size(double number) {
	return 0.5 + 0.5 * wrapped_hash(std::int32_t(number - std::floor(number / kSurfCount) * kSurfCount), 77);
}

// How high up a beach the largest waves run, metres.
inline double surf_run_up(double storm) { return surf_mix(0.22, 2.0, std::pow(storm, 1.2)); }

// The height of the largest crests there: they grow as the bottom rises under them, up to what that
// much water can carry.
inline double surf_highest(double storm, double height, double out) {
	const double from = surf_from(storm);
	return std::min(surf_mix(0.16, 3.6, std::pow(storm, 1.3)), 0.1 + 0.65 * std::max(-height, 0.0)) * (1.0 - surf_step(0.5 * from, from, out));
}

// No wave of these reaches ground higher than this, nor is it felt over water deeper than that, metres.
inline constexpr double kSurfHighest = 3.0;
inline constexpr double kSurfDeepest = 40.0;

struct Surf {
	double height = 0.0; // of the surface above the still sea
	double push = 0.0;   // m/s toward the shore
};

inline Surf surf_at(double x, double z, double time, double storm, double height, double out) {
	storm = std::clamp(storm, 0.0, 1.0);
	if (out > surf_from(storm) || out < -kSurfInland) {
		return {};
	}
	const double phase = surf_phase(x, z, time, storm, out);
	const double number = std::floor(phase);
	const double past = phase - number;
	const double size = surf_size(number);
	const double next = surf_step(0.78, 1.0, past);
	const double rolling = surf_highest(storm, height, out) * (size * std::exp(-4.5 * past) * (1.0 - next) + surf_size(number + 1.0) * next * next);
	const double run = surf_run_up(storm);
	const double washing = run * (size * surf_step(0.0, kSurfTurns, past) * (1.0 - surf_step(kSurfTurns, 1.05, past)) - kSurfEbb);
	const double at_sea = surf_step(0.0, 9.0, out);
	// The crest carries what is in it along; so does the water running up the beach.
	const double running = run * size * (past < kSurfTurns ? 1.0 - past / kSurfTurns : 0.0);
	return { surf_mix(washing, rolling, at_sea), std::min(surf_mix(1.6 * running, 1.9 * rolling, at_sea), 5.0) };
}

} // namespace unp
