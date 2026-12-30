#pragma once
// The world map for GDScript: generate it from settings (safe on a worker thread), paint on it,
// show it as an Image, find spawn points, and save/restore it. All logic is in unp::worldgen.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/binder_common.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "core/worldgen/map_painter.h"
#include "core/worldgen/map_picture.h"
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
		BRUSH_RAINFOREST,
		BRUSH_SMOOTH,
		BRUSH_RIVER,
		BRUSH_LAKE,
		BRUSH_VOLCANO,
		BRUSH_BARE,
		BRUSH_NATION,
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
	void set_size_km(float size_km) {
		m_map.set_size_km(size_km);
		++m_revision;
	}
	// Another number whenever the map has changed (except during a stroke).
	int64_t get_revision() const { return m_revision; }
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
	// How much of a place is rainforest, 0..1 (0 at sea).
	float get_rainforest(const Vector2 &position_km) const;
	// On a mountain: where a volcano can be painted (WorldMap::mountain).
	bool is_mountain(const Vector2 &position_km) const;
	// Nearest good starting point (land, gentle, off the shore). Returns `near_km` if no land.
	Vector2 find_spawn(const Vector2 &near_km) const;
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
	// The same as a world map, like to_image(): what the planet looks like from far out.
	Ref<Image> to_ground_globe(int width) const;
	// Any square picture of a map (RGBA8, like to_ground_image()) as a world map `width` wide.
	static Ref<Image> unroll(const Ref<Image> &square, int width);

	// The picture the map editor and the globe in the menus show: like to_image(), 2048 wide, with
	// mipmaps. update_picture() draws what changed since the last call (the first time everything,
	// so call that from a worker); get_picture() returns what it drew.
	void update_picture();
	Ref<Image> get_picture();
	// A copy to work on while this one goes on changing. Without undo steps.
	Ref<UnpWorldMap> copy() const;
	// Rivers, lakes and volcanoes drawn by hand are shown as dots until this is called, because the
	// real ones (UnpWorldSurface.make_map_details) are known.
	void settle_features() { m_painter.settle(); }
	bool has_fresh_features() const { return !m_painter.fresh().empty(); }

	// Works out what the first stroke needs. Call it from a worker.
	void prepare_painting() { m_painter.prepare(m_map); }
	// Painting (see core/worldgen/map_painter.h). `at` is a direction (see above), the radius
	// in radians.
	void begin_stroke(Brush brush);
	void paint(const Vector3 &at, float radius, float strength);
	void refresh_stroke(); // show the stroke so far
	bool end_stroke();     // false if it changed nothing
	bool undo() {
		const bool done = m_painter.undo(m_map);
		m_revision += done ? 1 : 0;
		return done;
	}
	bool redo() {
		const bool done = m_painter.redo(m_map);
		m_revision += done ? 1 : 0;
		return done;
	}
	bool can_undo() const { return m_painter.can_undo(); }
	bool can_redo() const { return m_painter.can_redo(); }

	// Nations (core/worldgen/politics.h). Places are in map kilometres.
	// {kind, difficulty, player, problems (PackedStringArray), nations: [{id, name, great (-1 minor),
	// side, color, capital (Vector2), area_km2, population, strength, coastal}], and how many
	// settlements, sites, routes, fronts and areas there are}.
	Dictionary get_politics() const;
	// [{name, kind ("Village", "Town", "City", "Capital"), position, population, radius_km, nation, port, seed}]
	Array get_settlements() const;
	// [{kind ("Dock", ...), position, nation, settlement}]
	Array get_sites() const;
	// [{kind ("Urban", "Industrial", "Port", "Airfield", "Rail", "Front"), position, radius_km, nation}]
	Array get_areas() const;
	// [{kind ("Rail Line", "Two-Lane Road", "Dirt Road"), points (PackedVector2Array)}]
	Array get_routes() const;
	// The nation that owns a place: its number (see get_politics), 0 = nobody or the sea.
	int get_nation_at(const Vector2 &position_km) const;
	// The nations each nation shares a land border with: [PackedInt32Array], index = its number.
	Array get_nation_borders() const;
	// Makes the nations again from scratch for this kind of world (WorldKind), difficulty and
	// numbers of great powers and minor nations (-1: as fits the land), on the map as it is. For
	// painted maps; generated ones come with theirs. Call from a worker.
	void generate_politics(int kind, int difficulty, int great_powers, int minor_nations);
	// Works out towns, sites, routes, fronts and areas again from who owns the land (after the
	// nations were painted). Call from a worker.
	void derive_politics();
	// The political map, unrolled like to_image(): nations, borders, fronts, routes and towns over
	// transparent sea. Call from a worker for large maps.
	Ref<Image> to_politics_image(int width) const;
	// The same, 2048 x 1024 with mipmaps, kept until the map changes (as get_picture() is).
	// update_politics_picture() makes it on a worker; get_politics_picture() makes it if it must.
	void update_politics_picture();
	Ref<Image> get_politics_picture();
	// Which nation BRUSH_NATION paints.
	void set_brush_nation(int nation) { m_painter.set_nation(nation); }

	// All layers for saving; unpack restores exactly the same map.
	PackedByteArray pack() const;
	bool unpack(const Dictionary &settings, bool painted, const PackedByteArray &data);

	const unp::worldgen::WorldMap &world_map() const { return m_map; }

protected:
	static void _bind_methods();

private:
	unp::worldgen::WorldMap m_map;
	unp::worldgen::MapPainter m_painter;
	std::shared_ptr<unp::worldgen::MapPicture> m_picture;
	Ref<Image> m_image;
	Ref<Image> m_politics_image;
	int64_t m_politics_revision = -1; // of the map it shows
	int64_t m_revision = 0;
};

} // namespace unp::gdext

VARIANT_ENUM_CAST(unp::gdext::UnpWorldMap::Brush);
