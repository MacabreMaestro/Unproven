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
#include <godot_cpp/variant/packed_int32_array.hpp>

#include "core/worldgen/scatter.h"
#include "core/worldgen/terrain_streamer.h"
#include "gdext/resources/unp_world_surface.h"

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
	};

	~UnpTerrainView() override;
	void _notification(int what);

	// The sea near its surface and far away: past get_near_sea_range() a plain one will do.
	static constexpr int kNearSeaLevel = 4;

	// `cells`: triangles along a tile's side, 16 to 64. More = detail reaches further.
	void set_surface(const Ref<UnpWorldSurface> &surface, int cells);
	void set_material(const Ref<Material> &material);
	Ref<Material> get_material() const { return m_material; }
	// The sea, drawn where there is any, in tiles like the ground's.
	void set_sea(int cells, const Ref<Material> &near_material, const Ref<Material> &far_material);
	// The model for a kind of scatter (SCATTER_*), with its material. Kinds without one aren't drawn.
	void set_scatter_mesh(int kind, const Ref<Mesh> &mesh, bool shadows);

	// `camera` is a scene position and (origin_x, origin_z) the scene's origin, see
	// UnpPhysicsWorld. `zoom` 2 = twice as large on screen. `half_angle`: half the width of the
	// view in radians, pi = all around. Uploads finished tiles for about `budget_ms`.
	void update_view(const Vector3 &camera, const Vector3 &forward, int64_t origin_x, int64_t origin_z, float above_ground,
			float view_distance, float scatter_distance, float zoom, float half_angle, float budget_ms);
	// Draws nothing (but keeps what is loaded): from space the planet is one sphere.
	void hide_all();
	// Up to this distance level 0 is drawn; the shaders' `lod_range`.
	float get_base_range(float zoom) const;
	float get_sea_base_range(float zoom) const;
	// Ground tiles / scatter cells in view that aren't loaded yet.
	int get_missing_count() const;
	int get_missing_scatter_count() const;
	int get_drawn_count() const { return m_drawn_count; }
	int get_sea_count() const { return int(m_sea.size()); }
	int get_triangle_count() const;

protected:
	static void _bind_methods();

private:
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
		RID instance[unp::worldgen::kScatterKinds];
	};
	void upload(const unp::worldgen::ChunkMesh &mesh);
	void upload(const unp::worldgen::ScatterCell &cell);
	void update_scatter(const unp::worldgen::TerrainView &view, float distance, float budget_ms);
	void place(const unp::worldgen::ScatterKey &key, const Cell &cell) const;
	static void free_cell(const Cell &cell);
	void place(RID instance, const unp::worldgen::ChunkKey &key, int cells, bool scaled, float lowest, float highest) const;
	void update_sea();
	void clear();

	std::unique_ptr<unp::worldgen::TerrainStreamer> m_streamer;
	std::unordered_map<unp::worldgen::ChunkKey, Tile, unp::worldgen::ChunkKeyHash> m_tiles;
	std::unique_ptr<unp::worldgen::ScatterStreamer> m_scatter;
	std::unordered_map<unp::worldgen::ScatterKey, Cell, unp::worldgen::ScatterKeyHash> m_cells;
	Ref<Mesh> m_scatter_mesh[unp::worldgen::kScatterKinds];
	bool m_scatter_shadows[unp::worldgen::kScatterKinds] = {};
	// The place the scene is around; all instances are placed for it.
	int64_t m_origin_x = 0;
	int64_t m_origin_z = 0;
	PackedInt32Array m_indices;
	Ref<Material> m_material;
	int m_sea_cells = 32;
	Ref<ArrayMesh> m_sea_mesh; // one square of it, in cells; every tile is the same, scaled
	Ref<Material> m_sea_near, m_sea_far;
	std::unordered_map<unp::worldgen::ChunkKey, int, unp::worldgen::ChunkKeyHash> m_sea_round; // last drawn
	std::unordered_map<unp::worldgen::ChunkKey, RID, unp::worldgen::ChunkKeyHash> m_sea;
	int m_round = 0;
	int m_drawn_count = 0;
};

} // namespace unp::gdext

VARIANT_ENUM_CAST(unp::gdext::UnpTerrainView::Scatter);
