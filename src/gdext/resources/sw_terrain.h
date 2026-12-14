#pragma once
// Generated terrain data (heights) for GDScript: generate once from a seed, then build the
// render mesh and hand it to SWPhysicsWorld.add_terrain(). All heavy lifting is in sw::worldgen.
#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/ref_counted.hpp>

#include "core/worldgen/heightmap.h"

namespace sw::gdext {
using namespace godot;

class SWTerrain : public RefCounted {
	GDCLASS(SWTerrain, RefCounted)

public:
	// sample_count is rounded up to an even number (physics requirement), minimum 4.
	void generate(int64_t seed, int sample_count, float cell_size);

	bool is_generated() const { return m_map.sample_count() > 0; }
	int64_t get_seed() const { return m_seed; }
	int get_sample_count() const { return m_map.sample_count(); }
	float get_cell_size() const { return m_map.cell_size(); }
	// World-space size of one side, and the x/z of the first sample (map is centred on 0).
	float get_extent() const { return m_map.extent(); }
	float get_origin() const { return m_map.origin(); }
	float get_height(float world_x, float world_z) const;
	float get_plateau_height() const { return m_settings.plateau_height; }
	float get_plateau_radius() const { return m_settings.plateau_radius; }

	// Mesh with vertex colours = material weights (r rock, g sand, b grass) for the terrain shader.
	Ref<ArrayMesh> build_mesh(float water_level) const;

	const sw::worldgen::Heightmap &heightmap() const { return m_map; }

protected:
	static void _bind_methods();

private:
	int64_t m_seed = 0;
	sw::worldgen::TerrainSettings m_settings;
	sw::worldgen::Heightmap m_map;
};

} // namespace sw::gdext
