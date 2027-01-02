#pragma once
// How each sort of place is laid out (layout.h). structure_plan.h decides where they are.

#include "core/structures/layout.h"
#include "core/worldgen/politics.h"

#include <cstdint>
#include <vector>

namespace unp::structures {

struct Arrival {
	int road;       // its number
	float x, z;     // the way it leaves, length 1
	WayKind kind;
};

struct TownPlan {
	worldgen::SettlementKind kind = worldgen::SettlementKind::Village;
	float population = 500.0f;
	float radius = 150.0f;   // metres
	bool port = false;
	bool at_war = false;     // its beaches are defended
	bool cold = false;
	std::vector<Arrival> arrivals;
	std::vector<worldgen::SiteKind> sites; // works, yards and docks that belong to it
};
// A town on streets that follow the land: a net of blocks, drawn out along the roads that arrive, left
// out where it is steep or wet. Fills the layout's gates.
void lay_town(Drafter &d, const TownPlan &plan);

struct SitePlan {
	worldgen::SiteKind kind = worldgen::SiteKind::Airfield; // Airfield, Mine or OilField
	bool large = false;
	Arrival arrival{};       // the one road it has; road < 0: none
};
void lay_site(Drafter &d, const SitePlan &plan);

struct RoadEnd {
	float x = 0.0f, z = 0.0f;
	bool fixed = false;      // at a gate, `y` high
	float y = 0.0f;
	bool crossing = false;   // out in the country, where roads meet
};
struct RoadPlan {
	WayKind kind = WayKind::Track;
	RoadEnd from, to;
	std::vector<float> by;   // x, z: about where it goes
	struct Town {
		float x, z, radius;
	};
	std::vector<Town> around; // to keep out of
	std::vector<std::vector<float>> roads; // about where others go (x, z each): those can't be looked at, for they are laid like this one
	bool near_another(float x, float z) const;
};
// A road that looks for the easiest way over the real ground, with bridges, poles and a farm here and there.
void lay_road(Drafter &d, const RoadPlan &plan);

struct FrontPlan {
	float x0, z0, x1, z1;    // a piece of the line; the land of the first nation is on its left (+x right, +z down)
	int nations[2];
	int builders[2];
};
// Both sides of it: trenches, wire, obstacles, bunkers and what stands behind them.
void lay_front(Drafter &d, const FrontPlan &plan);

// Defenses along a beach, from the point of the shore nearest to (0, 0) both ways.
void lay_beach(Drafter &d, float reach, float half_length);

} // namespace unp::structures
