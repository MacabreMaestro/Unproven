#pragma once
// The world map for GDScript: generate from a seed (safe on a worker thread), show it as an
// Image, find spawn points, and save/restore the raw elevation. All logic is in sw::worldgen.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include "core/worldgen/world_map.h"

namespace sw::gdext {
using namespace godot;

class SWWorldMap : public RefCounted {
	GDCLASS(SWWorldMap, RefCounted)

public:
	// Deterministic: same arguments, same map. Takes ~0.1-0.5 s at 1024 px: call it from a
	// WorkerThreadPool task to keep menus responsive (don't read the map until it finishes).
	void generate(int64_t seed, float size_km, float water_fraction, int resolution);

	bool is_generated() const { return !m_map.empty(); }
	int64_t get_seed() const { return m_seed; }
	float get_size_km() const { return m_map.size_km(); }
	float get_water_fraction() const { return m_water_fraction; }
	int get_resolution() const { return m_map.resolution(); }
	float get_km_per_pixel() const { return m_map.km_per_pixel(); }

	// Map kilometres: origin at the map centre, +x east, +y south.
	float get_elevation_m(const Vector2 &position_km) const;
	bool is_land(const Vector2 &position_km) const;
	// Nearest good starting point (land, gentle, off the shore). Returns `near_km` if no land.
	Vector2 find_spawn(const Vector2 &near_km) const;
	Vector2 random_spawn(int64_t seed) const;
	// Map pixel (fractional) for map kilometres, e.g. to draw a marker on the map image.
	Vector2 km_to_pixel(const Vector2 &position_km) const;

	// { "continents": int, "islands": int, "land_fraction": float }
	Dictionary get_stats() const;
	// Shaded relief map, RGBA8, resolution x resolution.
	Ref<Image> to_image() const;

	// Raw normalised elevation (row-major) for saving, and restoring it.
	PackedFloat32Array get_elevation_data() const;
	bool set_elevation_data(int64_t seed, float size_km, float water_fraction, int resolution,
			const PackedFloat32Array &data);

	const sw::worldgen::WorldMap &world_map() const { return m_map; }

protected:
	static void _bind_methods();

private:
	int64_t m_seed = 0;
	float m_water_fraction = 0.7f;
	sw::worldgen::WorldMap m_map;
};

} // namespace sw::gdext
