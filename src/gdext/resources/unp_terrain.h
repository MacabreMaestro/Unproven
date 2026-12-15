#pragma once
// Terrain heights for GDScript, generated from the world map around a point: the playable
// area (generate_local, also handed to UnpPhysicsWorld.add_terrain) or the coarse scenery ring
// around it (generate_surroundings, render only). All heavy lifting is in unp::worldgen.
#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/ref_counted.hpp>

#include "core/worldgen/heightmap.h"
#include "gdext/resources/unp_world_map.h"

#include <godot_cpp/variant/vector2.hpp>

namespace unp::gdext {
using namespace godot;

class UnpTerrain : public RefCounted {
	GDCLASS(UnpTerrain, RefCounted)

public:
	// Playable area centred on `center_km` of the map. sample_count is rounded up to an even
	// number (physics requirement), minimum 4. `seed` varies the local relief.
	bool generate_local(const Ref<UnpWorldMap> &map, const Vector2 &center_km, int64_t seed, int sample_count,
			float cell_size);
	// Scenery ring for a playable area made with the same map/center/seed/sample_count/cell_size.
	// ring_cell_size should divide the playable half-extent rounded up (32 m for 256 x 1 m).
	bool generate_surroundings(const Ref<UnpWorldMap> &map, const Vector2 &center_km, int64_t seed, int sample_count,
			float cell_size, int ring_sample_count, float ring_cell_size);

	bool is_generated() const { return m_map.sample_count() > 0; }
	int get_sample_count() const { return m_map.sample_count(); }
	float get_cell_size() const { return m_map.cell_size(); }
	// World-space size of one side, and the x/z of the first sample (map is centred on 0).
	float get_extent() const { return m_map.extent(); }
	float get_origin() const { return m_map.origin(); }
	float get_height(float world_x, float world_z) const;

	// Mesh with vertex colours = material weights (r rock, g sand, b grass) for the terrain shader.
	Ref<ArrayMesh> build_mesh(float water_level) const;

	const unp::worldgen::Heightmap &heightmap() const { return m_map; }

protected:
	static void _bind_methods();

private:
	unp::worldgen::Heightmap m_map;
};

} // namespace unp::gdext
