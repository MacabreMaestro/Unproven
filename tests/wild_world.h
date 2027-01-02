// A world where nobody lives, for tests of the land itself: a town is laid out as soon as anything asks for the
// ground there, which would take most of the time. Towns have tests of their own (test_structures.cpp).
#pragma once

#include "core/worldgen/world_map.h"

inline unp::worldgen::WorldMap generate_wild_map(const unp::worldgen::WorldMapSettings &settings) {
	unp::worldgen::WorldMap map = unp::worldgen::generate_world_map(settings);
	map.politics() = {};
	return map;
}
