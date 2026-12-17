#pragma once
// The world map for GDScript: generate it from settings (safe on a worker thread), paint on it,
// show it as an Image, find spawn points, and save/restore it. All logic is in unp::worldgen.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/binder_common.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "core/worldgen/map_painter.h"
#include "core/worldgen/world_map.h"

namespace unp::gdext {
using namespace godot;

class UnpWorldMap : public RefCounted {
	GDCLASS(UnpWorldMap, RefCounted)

public:
	enum Brush { // same order as unp::worldgen::Brush
		BRUSH_OCEAN,
		BRUSH_LAND,
		BRUSH_PLAINS,
		BRUSH_HILLS,
		BRUSH_MOUNTAINS,
		BRUSH_GRASSLAND,
		BRUSH_DESERT,
		BRUSH_ARCTIC,
		BRUSH_SMOOTH,
	};

	// Settings (missing ones use their defaults): seed, size_km, water_fraction,
	// arctic_fraction, desert_fraction, continents (0 = automatic), islands, blank, resolution.
	// Deterministic: same settings, same map. Call it from a WorkerThreadPool task to keep menus
	// responsive (don't touch the map until it finishes).
	void generate(const Dictionary &settings);
	// The settings the map was made with (in range), in the same format.
	Dictionary get_settings() const;

	bool is_generated() const { return !m_map.empty(); }
	// True once painted: the settings alone no longer reproduce the map.
	bool is_painted() const { return m_map.painted(); }
	int64_t get_seed() const { return int64_t(m_map.settings().seed); }
	float get_size_km() const { return m_map.size_km(); }
	// Stretches the same map over a different world size.
	void set_size_km(float size_km) { m_map.set_size_km(size_km); }
	int get_resolution() const { return m_map.resolution(); }

	// Side of the map square, in metres (size_km is how far it is around the world).
	double get_side_m() const { return m_map.side(); }
	// The size a square map of this side has. For saves from before the world was round.
	static float size_for_side(double side_m) { return float(unp::worldgen::circumference_km(side_m)); }

	// Map kilometres: origin at the north pole, see core/worldgen/net.h.
	float get_elevation_m(const Vector2 &position_km) const;
	bool is_land(const Vector2 &position_km) const;
	// "Ocean", "Arctic", "Desert" or "Grassland".
	String get_biome_name(const Vector2 &position_km) const;
	// Nearest good starting point (land, gentle, off the shore). Returns `near_km` if no land.
	Vector2 find_spawn(const Vector2 &near_km) const;
	Vector2 random_spawn(int64_t seed) const;
	// Places on the sphere are unit vectors: +y north pole, +x where longitude 0 crosses the
	// equator, +z 90 degrees west of it. (See also unp::worldgen::latitude_of.)
	Vector3 direction_at(const Vector2 &position_km) const;
	Vector2 position_of(const Vector3 &direction) const;
	// Unit vector toward map +x there. With direction_at() it says how the map lies on the sphere.
	Vector3 right_at(const Vector2 &position_km) const;

	// continents, islands, land_fraction (of the map), arctic_fraction, desert_fraction (of land)
	Dictionary get_stats() const;
	// The map picture as a world map, `width` x `width` / 2: longitude -180..180 degrees across,
	// north on top.
	Ref<Image> to_image(int width) const;
	// The ground seen from high up, as the square map itself; alpha = land.
	Ref<Image> to_ground_image() const;
	// The same, unrolled like to_image().
	Ref<Image> to_unrolled_ground_image(int width) const;

	// Painting (see core/worldgen/map_painter.h). `at` is a direction (see above), the radius
	// in radians.
	void begin_stroke(Brush brush);
	void paint(const Vector3 &at, float radius, float strength);
	void refresh_stroke(); // show the stroke so far
	bool end_stroke();     // false if it changed nothing
	bool undo() { return m_painter.undo(m_map); }
	bool redo() { return m_painter.redo(m_map); }
	bool can_undo() const { return m_painter.can_undo(); }
	bool can_redo() const { return m_painter.can_redo(); }

	// All layers for saving; unpack restores exactly the same map.
	PackedByteArray pack() const;
	bool unpack(const Dictionary &settings, bool painted, const PackedByteArray &data);

	const unp::worldgen::WorldMap &world_map() const { return m_map; }

protected:
	static void _bind_methods();

private:
	unp::worldgen::WorldMap m_map;
	unp::worldgen::MapPainter m_painter;
};

} // namespace unp::gdext

VARIANT_ENUM_CAST(unp::gdext::UnpWorldMap::Brush);
