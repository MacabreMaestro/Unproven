#pragma once
// Draws the ground and the sea around a camera: streams tiles in and out (core/worldgen/
// terrain_streamer.h) and keeps their meshes and instances on the GPU. One per machine, for that machine's camera.
//
// Also places the small things on it (scatter.h) within a second, shorter distance.
//
// Each frame, call update_view() with the current camera. Tiles are flat: the vertex shader blends
// between levels and bends them around the planet (assets/shaders/world_common.gdshaderinc).
#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/material.hpp>
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>

#include "core/worldgen/scatter.h"
#include "core/worldgen/terrain_streamer.h"
#include "gdext/resources/unp_world_surface.h"

#include <chrono>
#include <deque>
#include <memory>
#include <unordered_map>

namespace unp::gdext {
using namespace godot;

class UnpTerrainView : public Node3D {
	GDCLASS(UnpTerrainView, Node3D)

public:
	enum Scatter { // same order as unp::worldgen::ScatterKind
		SCATTER_GRASS,
		SCATTER_SHRUB,
		SCATTER_ROUND_STONE,
		SCATTER_FLAT_STONE,
		SCATTER_TALL_STONE,
		SCATTER_POINTED_STONE,
		SCATTER_SEAGRASS,
		SCATTER_WEED,
		SCATTER_SMALL_FERN,
		SCATTER_LONG_GRASS,
	};

	~UnpTerrainView() override;
	void _notification(int what);

	// `cells`: triangles along a tile's side, 16 to 64. More = detail reaches further.
	void set_surface(const Ref<UnpWorldSurface> &surface, int cells);
	// The surface has other clearings: big rocks in them go, those outside come back.
	void refresh_clearings();
	void set_material(const Ref<Material> &material);
	Ref<Material> get_material() const { return m_material; }
	// The sea, drawn where there is any, in tiles like the ground's. The near material has waves;
	// beyond `sea_distance` (see update_view) a plain one will do.
	void set_sea(int cells, const Ref<Material> &near_material, const Ref<Material> &far_material);
	// The model for a kind of scatter (SCATTER_*) and a simpler one for far away, with their
	// materials. Kinds without one aren't drawn.
	void set_scatter_mesh(int kind, const Ref<Mesh> &mesh, const Ref<Mesh> &far_mesh);
	// How a kind throws shadows up to `distance` metres: with a material, its model is drawn
	// once more as a shadow on the ground; without one it uses the light's shadow map. 0 = none.
	void set_scatter_shadow(int kind, const Ref<Material> &material, float distance);
	// Metres up to which a kind is drawn at all (plants under water, which hides them soon).
	void set_scatter_reach(int kind, float distance);

	// `camera` is a scene position and (origin_x, origin_z) the scene's origin, see
	// UnpPhysicsWorld. `zoom` 2 = twice as large on screen. `half_angle`: half the width of the
	// view in radians, pi = all around. Puts in finished pieces and takes out old ones for about
	// `budget_ms`, but always at least one.
	void update_view(const Vector3 &camera, const Vector3 &forward, int64_t origin_x, int64_t origin_z, float above_ground,
			float view_distance, float scatter_distance, float sea_distance, float zoom, float half_angle, float budget_ms);
	// Draws nothing (but keeps what is loaded): from space the planet is one sphere.
	void hide_all();
	// Up to this distance level 0 is drawn; the shaders' `lod_range`.
	float get_base_range(float zoom) const;
	float get_sea_base_range(float zoom) const;
	// Ground tiles / scatter cells in view that aren't loaded yet.
	int get_missing_count() const;
	int get_missing_scatter_count() const;
	int get_drawn_count() const { return m_drawn_count; }
	// Width (m) of the piece of ground under the camera; 0: none is loaded there yet.
	float get_width_below() const { return m_width_below; }
	int get_sea_count() const { return int(m_sea.size()); }
	// Hides the sea (the collider view shows only what things stand on).
	void set_sea_visible(bool visible);
	// Plants and stones, with their shadows (the collider view hides them).
	void set_scatter_visible(bool visible);
	// Whether a loaded stone covers this place (world metres, UnpPhysicsWorld.to_world): feet on it
	// leave no print. Stones have no colliders; the character is taken to step over them.
	bool has_stone_at(double x, double z, double margin) const;
	// What a foot stands on among the small things on the ground, by their own models: a ray from
	// `from` (in the scene) straight down `depth` metres against the stones there (grass and bushes
	// give way: they are left out). {hit, position, normal}, the highest hit; hit false if none.
	Dictionary cast_down_on_scatter(const Vector3 &from, double depth) const;
	int get_triangle_count() const;

protected:
	static void _bind_methods();

private:
	PackedFloat32Array without_cleared(const unp::worldgen::ScatterKey &key, const PackedFloat32Array &rows) const;
	struct Tile {
		Ref<ArrayMesh> mesh;
		RID instance;
		bool visible = false;
		int64_t origin_x = INT64_MIN; // the instance is placed for this origin
		int64_t origin_z = INT64_MIN;
		int drawn_round = 0;
		float lowest = 0.0f;
		float highest = 0.0f;
	};
	struct Cell {
		Ref<MultiMesh> multimesh[unp::worldgen::kScatterKinds];
		PackedFloat32Array buffer[unp::worldgen::kScatterKinds]; // what is in them
		PackedFloat32Array whole[unp::worldgen::kScatterKinds]; // the same with the rocks that clearings took; empty if there are no rocks
		RID instance[unp::worldgen::kScatterKinds];
		RID shadow[unp::worldgen::kScatterKinds]; // made when it is first close enough
		bool casts[unp::worldgen::kScatterKinds] = {};
		bool simple = false; // shows the far meshes
		std::chrono::steady_clock::time_point since; // its plants and stones come up one after another
		Transform3D at;
		// Stones: x, z from the cell's corner (world metres), radius. For has_stone_at().
		std::vector<Vector3> stones;
	};
	struct SeaTile {
		RID instance;
		int round = 0; // last drawn
		bool near_material = false;
	};
	void upload(const unp::worldgen::ChunkMesh &mesh);
	void upload(const unp::worldgen::ScatterCell &cell, bool simple);
	void update_scatter(const unp::worldgen::TerrainView &view, float distance);
	bool in_time() const; // for another piece this frame
	void empty_trash();
	void place(const unp::worldgen::ScatterKey &key, Cell &cell) const;
	static void free_cell(const Cell &cell);
	static void hide(const Cell &cell);
	Ref<MultiMesh> make_multimesh(int kind, const PackedFloat32Array &buffer, bool simple) const;
	void change_meshes(Cell &cell, bool simple);
	void place(RID instance, const unp::worldgen::ChunkKey &key, int cells, bool scaled, float lowest, float highest) const;
	void show_ground(const unp::worldgen::TerrainView &view, float sea_distance);
	void update_sea(const unp::worldgen::TerrainView &view, float near_distance);
	void forget_sea();
	void update_shadows(Cell &cell, double distance, bool behind);
	void clear();

	std::unique_ptr<unp::worldgen::TerrainStreamer> m_streamer;
	std::unordered_map<unp::worldgen::ChunkKey, Tile, unp::worldgen::ChunkKeyHash> m_tiles;
	std::unique_ptr<unp::worldgen::ScatterStreamer> m_scatter;
	Ref<UnpWorldSurface> m_surface;
	std::unordered_map<unp::worldgen::ScatterKey, Cell, unp::worldgen::ScatterKeyHash> m_cells;
	Ref<Mesh> m_scatter_mesh[unp::worldgen::kScatterKinds];
	Ref<Mesh> m_scatter_far_mesh[unp::worldgen::kScatterKinds];
	// Of the kinds one can stand on (stones): their near model's triangles, three points each, and
	// how far it reaches out from its foot sideways (at scale 1).
	std::vector<Vector3> m_solid_triangles[unp::worldgen::kScatterKinds];
	float m_solid_reach[unp::worldgen::kScatterKinds] = {};
	Ref<Material> m_shadow_material[unp::worldgen::kScatterKinds];
	float m_shadow_distance[unp::worldgen::kScatterKinds] = {};
	float m_scatter_reach[unp::worldgen::kScatterKinds] = {}; // 0: as far as they are loaded
	float m_zoom = 1.0f; // of the last view
	// The place the scene is around; all instances are placed for it.
	int64_t m_origin_x = 0;
	int64_t m_origin_z = 0;
	PackedInt32Array m_indices;
	Ref<Material> m_material;
	int m_sea_cells = 32;
	unp::worldgen::TerrainView m_shown;   // what the tiles on show were chosen for
	float m_shown_sea = 0.0f;
	bool m_settled = false;               // nothing was missing then
	bool m_sea_visible = true;
	bool m_scatter_visible = true;
	Ref<ArrayMesh> m_sea_mesh; // one square of it, in cells; every tile is the same, scaled
	Ref<Material> m_sea_near, m_sea_far;
	std::unordered_map<unp::worldgen::ChunkKey, SeaTile, unp::worldgen::ChunkKeyHash> m_sea;
	std::vector<RID> m_sea_spare; // hidden sea instances to use again: making and freeing hundreds a frame is slow
	int m_round = 0;
	int m_drawn_count = 0;
	float m_width_below = 0.0f;
	std::chrono::steady_clock::time_point m_until;
	// No longer drawn, freed a few at a time (more when many are waiting: flying fast never lets them pile up).
	std::deque<Tile> m_old_tiles;
	std::deque<Cell> m_old_cells;
};

} // namespace unp::gdext

VARIANT_ENUM_CAST(unp::gdext::UnpTerrainView::Scatter);
