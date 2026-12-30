#pragma once
#include "core/common/ground_source.h"

// What a tire holds on, and what it takes to roll it, by the ground it is on.
namespace unp::vehicles {

// (The numbers are kept in saved vehicles.)
enum class Tire { kAllTerrain, kRoad, kMud, kSnow, kSand, kSolid };
inline constexpr int kTires = 6;

// m a wheel on springs goes up from where it rests: not so far that it is all in the vehicle.
inline float spring_rise(float travel, float radius) { return travel < 0.3f * radius ? travel : 0.3f * radius; }

struct Traction {
	float grip = 0.9f;     // of the weight on it: the most it pushes or holds
	float rolling = 0.015f; // of the weight on it: what it takes to roll it
};

// `wet`: 0 to 1, by rain. `load`: N on it. `inflated`: 1 as usual, 0.5 half the pressure, 2 twice. A
// tire that presses less on soft ground (wide, large, little air) sinks in less: it holds more and
// rolls easier there; on hard ground the hard and narrow one rolls easier.
Traction traction(Tire tire, const GroundMix &ground, float wet, float load, float radius, float width, float inflated = 1.0f);

} // namespace unp::vehicles
