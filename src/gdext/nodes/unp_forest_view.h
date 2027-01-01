#pragma once
// Draws the forests (core/worldgen/forest.h) around a camera. Two layers:
//  - far: every tree in reach is one flat picture, whatever its kind, so each loaded cell of
//    256 x 256 m is a single draw call;
//    It also throws the shadows of all trees near enough to have one;
//  - near: trees and bushes close to the camera are real models, one draw call per model and slice:
//    they lie in kSlices slices around the camera, like a cake's, so those out of the view aren't
//    drawn. They are collected again whenever the camera has moved a few metres; turning it costs
//    nothing.
// The shaders fade from one to the other, so both know the same distances.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/multi_mesh.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>

#include "core/worldgen/forest.h"
#include "gdext/resources/unp_world_surface.h"

#include <chrono>
#include <deque>
#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::gdext {
using namespace godot;

class UnpForestView : public Node3D {
	GDCLASS(UnpForestView, Node3D)

public:
	static constexpr double kRegather = 12.0; // metres the camera moves before near trees are collected again

	~UnpForestView() override;
	void _notification(int what);

	void set_surface(const Ref<UnpWorldSurface> &surface);
	// The surface has more clearings. (If it has fewer, set_surface() brings the trees back.)
	void refresh_clearings();
	// Where rain that comes down on these places (in the scene) meets leaves or branches of the trees
	// close by: for each the way up there (x, y, z) and w = how far below the place it is, -1: none.
	// `bare`: 0..1, how far the trees that shed their leaves have done so.
	PackedVector4Array find_tops(const PackedVector3Array &places, float bare) const;
	// The model of a kind and variant (kind * 2 + variant).
	void set_model(int model, const Ref<Mesh> &mesh);
	// How little of a flat picture of each model (six numbers a model, in heights of it) is enough to show
	// it from every side: half its width at the foot, at a height between, and at the top; that height
	// and the top's; and how far it reaches from its middle at all.
	PackedFloat32Array get_outlines() const;
	// A picture drawn over nothing (RGBA8, its edges blended with black), with all its smaller copies:
	// every pixel gets the full colour of what is drawn there, however little of it that is, and
	// where nothing is, the colour of what is next to it. So no edge turns dark, however small the
	// picture is shown.
	static Ref<Image> finish_picture(const Ref<Image> &drawn);
	// A flat square 1 x 1 around its middle, in two halves one above the other, with the material that
	// shows the pictures.
	void set_far_mesh(const Ref<Mesh> &mesh) { m_far_mesh = mesh; }
	// Call each frame. `camera` is a scene position, the origin the scene's (UnpPhysicsWorld).
	// `reach`: how far trees are drawn at all; `near_reach`: up to here as models;
	// `bushes`: how far bushes are drawn. Puts in finished cells for about `budget_ms`, at least one.
	void update_view(const Vector3 &camera, int64_t origin_x, int64_t origin_z, float above_ground, float reach, float near_reach,
			float bushes, float budget_ms);
	// Cells within `distance` metres that aren't loaded yet.
	int get_missing_count(float distance) const { return m_streamer ? m_streamer->missing(distance) : 0; }
	int get_near_count() const { return m_near_count; }
	int get_far_count() const { return m_far_count; }
	// Trees throw shadows up to this distance. The pictures do it, turned to the sun, also for
	// the models close up: a fraction of the cost and the same shadow. 0 = none.
	void set_shadow_distance(float distance) { m_shadow_distance = distance; }

protected:
	static void _bind_methods();

private:
	struct Cell {
		unp::worldgen::ForestCell data;
		Ref<MultiMesh> multimesh;
		RID instance;
		int shown = -1;
		bool casts = false;
		std::chrono::steady_clock::time_point since; // its trees come up one after another
		double made = 0.0; // the same in seconds since the engine started; 0: they stand already
		double grown = 0.0; // share of them that stand, 0..1
	};
	// What a model shows from above: heights and slopes over a square of kTops x kTops, as the model
	// is made (1 high). Rain lands on it.
	static constexpr int kTops = 48;
	struct Tops {
		float half = 0.0f; // of the square's side; 0: none
		std::vector<Vector4> cells; // w = height, below 0: nothing there
		float outline[6] = {}; // see get_outlines()
	};
	Tops m_tops[unp::worldgen::kTreeModels];
	void clear();
	void upload(unp::worldgen::ForestCell &&data, bool again = false);
	// Seconds since the engine started when one of its trees begins to fade in.
	static double starts(const Cell &cell, std::size_t item);
	void place(const Cell &cell) const;
	void free_near();
	void gather(double x, double z, double reach);

	std::unique_ptr<unp::worldgen::ForestStreamer> m_streamer;
	Ref<UnpWorldSurface> m_surface;
	std::unordered_map<unp::worldgen::ScatterKey, Cell, unp::worldgen::ScatterKeyHash> m_cells;
	Ref<Mesh> m_far_mesh;
	// Trees close by of one model in one slice; the last holds those whose crowns are over the camera.
	static constexpr int kSlices = 9;
	struct Near {
		Ref<MultiMesh> multimesh; // made when there is the first such tree
		RID instance;
	};
	Ref<Mesh> m_model[unp::worldgen::kTreeModels];
	Near m_near[unp::worldgen::kTreeModels][kSlices];
	float m_shadow_distance = 0.0f;
	std::deque<Cell> m_old; // no longer drawn, freed one by one
	bool m_stale = true; // the near trees must be collected again
	double m_gathered_x = 0.0, m_gathered_z = 0.0, m_gathered_reach = -1.0;
	int64_t m_origin_x = 0, m_origin_z = 0;
	int m_near_count = 0;
	int m_far_count = 0;
};

} // namespace unp::gdext
