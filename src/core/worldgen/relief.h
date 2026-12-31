#pragma once
// Turns a map's source layers (shape, biomes, ruggedness) into elevation. Used after generating
// a map and after every brush stroke, so painted land gets the same beaches, cliffs, hills and
// mountain ridges as generated land.

#include "core/worldgen/world_map.h"

namespace unp::worldgen {

// Large-scale relief noise. On small worlds it shrinks with the world; from about 700 km around
// hills and ranges have their natural size.
struct ReliefWaves {
	ReliefWaves(std::uint64_t world_seed, double side_meters);
	std::uint32_t rolling_seed, hills_seed, ridges_seed, bend_seed;
	int rolling, hills, ridges, bend; // waves across the map
	double bend_reach;                // map units
};
struct ReliefSample {
	float rolling = 0.0f; // -1..1, gentle plains
	float hills = 0.0f;   // 0..1, rounded
	float ridges = 0.0f;  // 0..1, sharp connected crests
};
// At a place on the net (-0.5..0.5). Nothing finer than `finest` waves across the map is included:
// the map asks for what its pixels can show, the ground for everything. Parts that `rugged` gives
// no weight are left at 0.
ReliefSample sample_relief(const ReliefWaves &waves, double u, double v, double finest, float rugged);

// What the ground is like at a point, from the map layers and noise there. The one place that
// decides how coasts, plains, hills, mountains and cliffs are shaped: the map and the ground
// both use it.
struct GroundInput {
	float coast = 0.0f;       // metres to the coast, > 0 on land
	float cliff_edge = 0.0f;  // same, but with the bends and bulges of cliffs
	float gully = 0.0f;       // metres a gully cuts into the cliff here, 0 = none
	float ledges[2] = {};     // metres wide, steps in the cliff
	float ledge_at[2] = {};   // how far up the face they are, 0..1, the lower one first
	float world_size = 0.0f;  // metres, side of the map
	float arctic = 0.0f;
	float desert = 0.0f;
	float rugged = 0.0f;
	float range = 1.0f;       // 0..1, how much of the land around is mountains (mountain_ranges())
	ReliefSample relief;
};
struct Ground {
	float height = 0.0f; // metres above the sea
	float massif = 0.0f; // 0..1, how much of a mountain this is
	float crest = 0.0f;  // metres: where a cliff ends at the top here
	float cliff = 0.0f;  // 0 = the coast here is a beach, 1 = a sheer cliff
};
Ground shape_ground(const GroundInput &in);

// 0..1 for every pixel from (x0, y0) up to (x1, y1): how much of the land around it, some 20 km
// each way, is mountains. Mountains stand as high as their range is large: a lone patch stays low,
// and the middle of a great range is the highest. Exactly the same whichever part is asked for.
std::vector<float> mountain_ranges(const WorldMap &map, int x0, int y0, int x1, int y1);
// How many pixels away a pixel's ruggedness still counts in mountain_ranges().
int range_reach(const WorldMap &map);

// 0..1: how much of a desert's ground is dunes here. Nearly everywhere in it; ground that is even
// on the map (`rugged`) keeps some flats between them.
float dune_field(std::uint64_t world_seed, double side_meters, double u, double v, float rugged);

// The relief noise for every pixel. Costs far more than the rest, so painting keeps it around.
struct ReliefNoise {
	explicit ReliefNoise(const WorldMapSettings &settings);
	std::vector<ReliefSample> samples;
};

// Distance (in map widths) from every pixel to the coast: positive on land, negative at sea.
// `shape` must already hold true distances beside the coast (see measure_coast); measuring the
// result again changes nothing, so edits never make untouched coasts drift.
std::vector<float> coast_distance(const std::vector<float> &shape, int res);

// For a field that only has the right sign: replaces the values beside the coast with their
// distance to it (as WorldMap::shape stores it), so the coast runs smoothly between pixels.
void measure_coast(std::vector<float> &shape, int res);

// Small waters cut off from the oceans become land.
// Returns how many pixels were filled.
std::size_t fill_enclosed_seas(std::vector<float> &shape, int res);

// Recomputes elevation from the layers, everywhere or from (x0, y0) up to (x1, y1).
void derive_elevation(WorldMap &map, const ReliefNoise &noise);
void derive_part(WorldMap &map, const ReliefNoise &noise, int x0, int y0, int x1, int y1);

// Finishes an edit of the coasts: fills enclosed seas, makes shape a true distance again, rounds
// the layers to what is stored, and derives elevation.
void commit_layers(WorldMap &map, const ReliefNoise &noise);

} // namespace unp::worldgen
