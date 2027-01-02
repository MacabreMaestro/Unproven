#pragma once
// Draws everything people built (core/structures) around a camera. Layers, each fading into the next
// pixel by pixel, all by the same distances (structure_book.h: reach_of):
//  - near: the models in detail, a few dozen metres around;
//  - middle: their large shapes with painted windows. They throw the shadows of both;
//  - blocks: a box with a roof for each, one draw call for each square of 512 x 512 m;
//  - streets and roads: laid on the ground's triangles up to about a kilometre, plain bands beyond.
// Near and middle ones are collected on a worker thread whenever the camera has moved some metres, one
// draw call per model and slice around the camera (as UnpForestView does with trees).
#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/material.hpp>
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>

#include "core/structures/structure_cell.h"
#include "core/structures/structure_state.h"
#include "gdext/resources/unp_world_surface.h"

#include <deque>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

namespace unp::gdext {
using namespace godot;

class UnpStructureView : public Node3D {
	GDCLASS(UnpStructureView, Node3D)

public:
	static constexpr double kRegather = 10.0;    // metres the camera moves before the models are collected again
	static constexpr float kWaysNear = 900.0f;   // metres: streets lie on the ground's triangles up to here (structure_way.gdshader)
	static constexpr float kWires = 320.0f;

	UnpStructureView();
	~UnpStructureView() override;
	void _notification(int what);

	void set_surface(const Ref<UnpWorldSurface> &surface);
	// "near", "middle", "block", "way", "way_far", "wire".
	void set_material(const StringName &layer, const Ref<Material> &material);
	// A model as a mesh of its own, for pictures and effects. layer 0 near, 1 middle.
	Ref<ArrayMesh> make_mesh(int kind, bool ruin, int layer) const;
	// Call each frame. `camera`: in the scene, the origin the scene's (UnpPhysicsWorld). `scale`: how much
	// further than usual everything is drawn (zoom, settings). Puts in finished squares for about `budget_ms`.
	void update_view(const Vector3 &camera, int64_t origin_x, int64_t origin_z, float above_ground, float scale, float budget_ms);
	// What became of structures: ids, conditions (structure_state.h), since when (seconds since the engine started).
	// A condition beyond those: it is again as the plan has it.
	void set_states(const PackedInt64Array &ids, const PackedByteArray &conditions, const PackedFloat64Array &since);
	void clear_states();
	int get_missing_count(float distance) const { return m_streamer ? m_streamer->missing(distance) : 0; }
	Dictionary get_counts() const;
	// For the shaders: near, middle, reach, size for each kind.
	static PackedVector4Array get_reaches();
	// What each kind is: name, strength, traits (structure_book.h), size in metres, triangles of its four meshes.
	static Array get_kinds();
	// Seconds one takes to go up, and to fall.
	static Vector2 get_times(int kind);
	// What things bump into, for the collider view. Null if there is nothing.
	static Ref<ArrayMesh> make_solids_mesh(int kind, bool ruin);
	static Ref<class Image> get_palette();

protected:
	static void _bind_methods();

private:
	using Key = unp::worldgen::ScatterKey;
	struct Cell {
		std::shared_ptr<const unp::structures::StructureCell> data;
		double made = 0.0; // seconds since the engine started; 0: it was there from the beginning
		Ref<MultiMesh> blocks;
		std::vector<float> block_reach; // of each, the furthest first
		RID block_instance, way_instance, way_far_instance, wire_instance;
		Ref<ArrayMesh> way_mesh, way_far_mesh, wire_mesh;
		int shown = -1;
	};
	// Models of one kind in one slice; the last slice holds those around the camera.
	static constexpr int kSlices = 9;
	static constexpr int kModels = unp::structures::kKinds * 4; // kind * 4 + ruin * 2 + middle
	struct Drawn {
		Ref<MultiMesh> multimesh;
		RID instance;
		int count = 0;
	};
	struct List {
		std::vector<float> items;
		float low[3] = { 1e9f, 1e9f, 1e9f }, high[3] = { -1e9f, -1e9f, -1e9f };
	};
	struct Gathered {
		int key = 0;
		double x = 0.0, z = 0.0;
		int64_t origin_x = 0, origin_z = 0;
		std::vector<std::pair<int, List>> lists; // model * kSlices + slice
		double busy_until = 0.0;                 // something is going up or down until then
	};
	struct Job {
		double x = 0.0, z = 0.0, scale = 1.0, now = 0.0;
		int64_t origin_x = 0, origin_z = 0;
		std::vector<std::pair<std::shared_ptr<const unp::structures::StructureCell>, double>> cells;
		std::shared_ptr<const unp::structures::States> states;
	};
	void clear();
	void upload(unp::structures::StructureCell &&data, double now);
	void fill_blocks(Cell &cell);
	void make_wires(Cell &cell);
	void place(const Cell &cell) const;
	void free_cell(Cell &cell);
	Gathered gather(int key);
	void show(Gathered &&gathered);
	RID add_instance(const RID &base, bool shadows) const;
	const Ref<ArrayMesh> &mesh_of(int model);
	unp::structures::Condition condition(const unp::structures::CellItem &item, double &since) const;

	std::unique_ptr<unp::structures::StructureStreamer> m_streamer;
	Ref<UnpWorldSurface> m_surface;
	std::unordered_map<Key, Cell, unp::worldgen::ScatterKeyHash> m_cells;
	std::deque<Cell> m_old; // no longer drawn, freed bit by bit
	Ref<Material> m_near_material, m_middle_material, m_block_material, m_way_material, m_way_far_material, m_wire_material;
	Ref<ArrayMesh> m_block_mesh;
	std::vector<Ref<ArrayMesh>> m_meshes;
	std::vector<Drawn> m_drawn;
	std::shared_ptr<const unp::structures::States> m_states;
	bool m_stale = true, m_waiting = false;
	double m_gathered_x = 0.0, m_gathered_z = 0.0, m_gathered_scale = -1.0, m_busy_until = 0.0;
	int64_t m_origin_x = 0, m_origin_z = 0;
	int m_asked = 0;
	std::mutex m_job_mutex;
	Job m_job;
	struct IntHash {
		std::size_t operator()(int v) const { return std::size_t(v); }
	};
	std::unique_ptr<BuildQueue<int, IntHash, Gathered>> m_gatherer; // last: its thread uses the rest
};

} // namespace unp::gdext
