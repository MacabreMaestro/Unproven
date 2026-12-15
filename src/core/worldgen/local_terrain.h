#pragma once
// The playable 3D area: a heightmap around a point on the world map. Heights follow the map
// (metres above sea level) plus gentle local relief. A coarse "surroundings" ring extends the
// view to the horizon; it matches the playable area exactly at its edge and dips below it
// inside, so the two meshes never overlap visibly.
//
// Until the world streams in chunks this is the whole 3D world: the playable square has
// physics, the surroundings are scenery only.

#include "core/worldgen/heightmap.h"
#include "core/worldgen/world_map.h"

#include <cstdint>

namespace unp::worldgen {

struct LocalTerrainSettings {
	std::uint32_t seed = 1;
	float center_x_km = 0.0f;       // point on the world map at world origin
	float center_y_km = 0.0f;
	int sample_count = 256;         // playable square: samples per side (physics: even)
	float cell_size = 1.0f;         // metres between samples
	float detail_height = 1.8f;     // local rolling relief on top of the map (metres)
	float detail_wavelength = 80.0f;
	float edge_fade = 32.0f;        // relief fades out toward the playable edge (metres)
};

// Height in metres at world x/z (metres from the centre). The single source for both meshes.
float local_height(const WorldMap &map, const LocalTerrainSettings &settings, float world_x, float world_z);

Heightmap generate_local_terrain(const WorldMap &map, const LocalTerrainSettings &settings);

// Coarse scenery around the playable square. Use a cell size that divides the playable
// half-extent rounded up (e.g. 32 m for a 256 x 1 m area) so the edges line up.
Heightmap generate_surroundings(const WorldMap &map, const LocalTerrainSettings &settings,
		int sample_count, float cell_size);

} // namespace unp::worldgen
