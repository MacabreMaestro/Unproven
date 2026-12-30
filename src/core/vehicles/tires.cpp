#include "core/vehicles/tires.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace unp::vehicles {

namespace {
constexpr int kGrounds = 6; // hard, soil, sand, snow, mud, ice
using Row = std::array<float, kGrounds>;

constexpr std::array<Row, kTires> kGrip = { {
		{ 0.90f, 0.75f, 0.55f, 0.35f, 0.42f, 0.12f }, // all-terrain
		{ 1.00f, 0.62f, 0.42f, 0.22f, 0.25f, 0.12f }, // road
		{ 0.80f, 0.80f, 0.55f, 0.36f, 0.62f, 0.10f }, // mud
		{ 0.85f, 0.68f, 0.48f, 0.52f, 0.36f, 0.25f }, // snow
		{ 0.80f, 0.68f, 0.70f, 0.36f, 0.36f, 0.10f }, // sand
		{ 0.70f, 0.50f, 0.36f, 0.16f, 0.20f, 0.08f }, // solid
} };
constexpr std::array<Row, kTires> kRolling = { {
		{ 0.015f, 0.040f, 0.110f, 0.080f, 0.130f, 0.015f },
		{ 0.011f, 0.045f, 0.140f, 0.095f, 0.160f, 0.012f },
		{ 0.022f, 0.040f, 0.105f, 0.080f, 0.095f, 0.022f },
		{ 0.018f, 0.040f, 0.110f, 0.060f, 0.130f, 0.016f },
		{ 0.018f, 0.040f, 0.070f, 0.075f, 0.120f, 0.018f },
		{ 0.020f, 0.060f, 0.180f, 0.120f, 0.200f, 0.018f },
} };
// What is left of the grip where it is wet through: a film on hard ground, grass and soil that smear.
constexpr Row kWet = { 0.75f, 0.68f, 1.0f, 0.85f, 0.9f, 0.7f };
constexpr float kUsualPressure = 230000.0f; // Pa under a loaded truck's tire, on ground that gives
constexpr float kUsualWidth = 0.18f;        // m
} // namespace

Traction traction(Tire tire, const GroundMix &ground, float wet, float load, float radius, float width, float inflated) {
	const std::size_t t = std::size_t(std::clamp(int(tire), 0, kTires - 1));
	const Row shares = { std::max(ground.hard, 0.0f), std::max(ground.soil, 0.0f), std::max(ground.sand, 0.0f), std::max(ground.snow, 0.0f), std::max(ground.mud, 0.0f), std::max(ground.ice, 0.0f) };
	float all = 0;
	for (const float share : shares) {
		all += share;
	}
	const float air = std::clamp(inflated, 0.4f, 2.5f), rain = std::clamp(wet, 0.0f, 1.0f);
	// It stands on a patch as wide as it is and about 0.6 of its radius long.
	const float pressure = std::max(load, 0.0f) / std::max(width * 0.6f * radius, 0.005f) * std::sqrt(air);
	const float sinks = std::clamp(std::sqrt(pressure / kUsualPressure), 0.6f, 1.7f);
	const float flat = std::clamp(0.85f + 0.15f * width / kUsualWidth, 0.85f, 1.6f) / std::sqrt(air); // it bends more at every turn
	Traction out{ 0.0f, 0.0f };
	for (std::size_t g = 0; g < shares.size(); ++g) {
		const float share = all > 0 ? shares[g] / all : g == 0 ? 1.0f : 0.0f;
		const bool gives = g >= 1 && g <= 4;
		out.grip += share * kGrip[t][g] * (1.0f + (kWet[g] - 1.0f) * rain) / (gives ? std::pow(sinks, 0.4f) : 1.0f);
		out.rolling += share * kRolling[t][g] * (gives ? sinks : flat);
	}
	return out;
}

} // namespace unp::vehicles
