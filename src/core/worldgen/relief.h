#pragma once
// Turns a map's source layers (shape, biomes, ruggedness) into elevation. Used after generating
// a map and after every brush stroke, so painted land gets the same beaches, cliffs, hills and
// mountain ridges as generated land.

#include "core/worldgen/world_map.h"

namespace unp::worldgen {

// The seed's noise for every pixel. Costs far more than the rest, so painting keeps it around.
struct ReliefNoise {
	explicit ReliefNoise(const WorldMapSettings &settings);
	std::vector<float> rolling; // -1..1, gentle plains and sea floor
	std::vector<float> hills;   // 0..1, rounded
	std::vector<float> ridges;  // 0..1, sharp connected crests
};

// Distance (in map widths) from every pixel to the coast: positive on land, negative at sea.
// `shape` must already hold true distances beside the coast (see measure_coast); measuring the
// result again changes nothing, so edits never make untouched coasts drift.
std::vector<float> coast_distance(const std::vector<float> &shape, int res);

// For a field that only has the right sign: replaces the values beside the coast with their
// distance to it (as WorldMap::shape stores it), so the coast runs smoothly between pixels.
void measure_coast(std::vector<float> &shape, int res);

// Ocean that is cut off from the map edge becomes land: all sea water connects to the ocean.
// Returns how many pixels were filled.
std::size_t fill_enclosed_seas(std::vector<float> &shape, int res);

// Recomputes elevation from the layers.
void derive_elevation(WorldMap &map, const ReliefNoise &noise);

// Finishes an edit: fills enclosed seas, makes shape a true distance again, rounds the layers
// to what is stored, and derives elevation.
void commit_layers(WorldMap &map, const ReliefNoise &noise);

} // namespace unp::worldgen
