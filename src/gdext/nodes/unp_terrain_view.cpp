#include "gdext/nodes/unp_terrain_view.h"

#include "core/worldgen/horizon.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/world3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

namespace unp::gdext {

namespace {
// Shadows and bounced light don't reach further than this many levels (about 1 km).
constexpr int kShadowLevels = 2;
} // namespace

void UnpTerrainView::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_surface", "surface", "cells"), &UnpTerrainView::set_surface, DEFVAL(64));
	ClassDB::bind_method(D_METHOD("set_material", "material"), &UnpTerrainView::set_material);
	ClassDB::bind_method(D_METHOD("get_material"), &UnpTerrainView::get_material);
	ClassDB::bind_method(D_METHOD("update_view", "camera", "forward", "origin_x", "origin_z", "above_ground", "view_distance",
								 "scatter_distance", "zoom", "half_angle", "budget_ms"),
			&UnpTerrainView::update_view);
	ClassDB::bind_method(D_METHOD("set_scatter_mesh", "kind", "mesh", "shadows"), &UnpTerrainView::set_scatter_mesh);
	ClassDB::bind_method(D_METHOD("get_missing_scatter_count"), &UnpTerrainView::get_missing_scatter_count);
	ClassDB::bind_method(D_METHOD("get_base_range", "zoom"), &UnpTerrainView::get_base_range);
	ClassDB::bind_method(D_METHOD("get_missing_count"), &UnpTerrainView::get_missing_count);
	ClassDB::bind_method(D_METHOD("get_drawn_count"), &UnpTerrainView::get_drawn_count);
	ClassDB::bind_method(D_METHOD("get_triangle_count"), &UnpTerrainView::get_triangle_count);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "material", PROPERTY_HINT_RESOURCE_TYPE, "Material"), "set_material", "get_material");

	BIND_ENUM_CONSTANT(SCATTER_GRASS);
	BIND_ENUM_CONSTANT(SCATTER_STONE);
	BIND_ENUM_CONSTANT(SCATTER_SHRUB);
}

UnpTerrainView::~UnpTerrainView() { clear(); }

void UnpTerrainView::_notification(int what) {
	if (what == NOTIFICATION_EXIT_WORLD) {
		clear();
	}
}

void UnpTerrainView::clear() {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (auto &entry : m_tiles) {
		if (rs) {
			rs->free_rid(entry.second.instance);
		}
	}
	for (const auto &entry : m_cells) {
		free_cell(entry.second);
	}
	m_tiles.clear();
	m_cells.clear();
	m_streamer.reset();
	m_scatter.reset();
	m_drawn_count = 0;
}

void UnpTerrainView::set_surface(const Ref<UnpWorldSurface> &surface, int cells) {
	ERR_FAIL_COND_MSG(surface.is_null() || !surface->is_created(), "set_surface: the surface isn't created.");
	clear();
	const int threads = std::clamp(int(std::thread::hardware_concurrency()) / 2, 1, 6);
	m_streamer = std::make_unique<unp::worldgen::TerrainStreamer>(surface->surface(), cells, threads);
	m_scatter = std::make_unique<unp::worldgen::ScatterStreamer>(surface->surface(), 2);
	const std::vector<std::int32_t> indices = unp::worldgen::chunk_indices(m_streamer->cells());
	m_indices.resize(int64_t(indices.size()));
	std::copy(indices.begin(), indices.end(), m_indices.ptrw());
}

void UnpTerrainView::set_material(const Ref<Material> &material) {
	m_material = material;
	for (auto &entry : m_tiles) {
		entry.second.mesh->surface_set_material(0, material);
	}
}

void UnpTerrainView::upload(const unp::worldgen::ChunkMesh &data) {
	const int64_t count = int64_t(data.positions.size() / 3);
	PackedVector3Array vertices;
	vertices.resize(count);
	std::memcpy(vertices.ptrw(), data.positions.data(), data.positions.size() * sizeof(float));
	PackedFloat32Array morph;
	morph.resize(count * 2);
	std::memcpy(morph.ptrw(), data.morph.data(), data.morph.size() * sizeof(float));
	PackedByteArray materials;
	materials.resize(count * 4);
	std::memcpy(materials.ptrw(), data.materials.data(), data.materials.size());

	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_INDEX] = m_indices;
	arrays[Mesh::ARRAY_CUSTOM0] = morph;
	arrays[Mesh::ARRAY_CUSTOM1] = materials;

	Tile tile;
	tile.mesh.instantiate();
	tile.mesh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES, arrays, TypedArray<Array>(), Dictionary(),
			BitField<Mesh::ArrayFormat>((int64_t(Mesh::ARRAY_CUSTOM_RG_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT) |
					(int64_t(Mesh::ARRAY_CUSTOM_RGBA8_UNORM) << Mesh::ARRAY_FORMAT_CUSTOM1_SHIFT)));
	tile.mesh->surface_set_material(0, m_material);

	RenderingServer *rs = RenderingServer::get_singleton();
	tile.instance = rs->instance_create2(tile.mesh->get_rid(), get_world_3d()->get_scenario());
	rs->instance_set_visible(tile.instance, false);
	// Far tiles sink below their own box (curvature).
	const double reach = m_streamer->base_range(4.0) * double(1 << std::min(data.key.level, 20));
	rs->instance_set_extra_visibility_margin(tile.instance, float(std::min(unp::worldgen::curvature_drop(reach), 8000.0)) + 1.0f);
	const bool near_level = data.key.level <= kShadowLevels;
	rs->instance_geometry_set_cast_shadows_setting(tile.instance,
			near_level ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
	rs->instance_geometry_set_flag(tile.instance, RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, near_level);
	const auto old = m_tiles.find(data.key);
	if (old != m_tiles.end()) {
		rs->free_rid(old->second.instance);
		m_tiles.erase(old);
	}
	m_tiles.emplace(data.key, std::move(tile));
}

void UnpTerrainView::update_view(const Vector3 &camera, const Vector3 &forward, int64_t origin_x, int64_t origin_z,
		float above_ground, float view_distance, float scatter_distance, float zoom, float half_angle, float budget_ms) {
	if (!m_streamer || !is_inside_tree()) {
		return;
	}
	unp::worldgen::TerrainView view;
	view.x = double(camera.x) + double(origin_x);
	view.z = double(camera.z) + double(origin_z);
	view.eye = std::max(0.0, double(camera.y));
	view.above_ground = std::max(0.0, double(above_ground));
	view.view_distance = view_distance;
	view.zoom = std::max(1.0, double(zoom));
	const double level = std::sqrt(double(forward.x) * forward.x + double(forward.z) * forward.z);
	if (level > 0.6) { // looking steeply up or down there is no "ahead" on the ground
		view.forward_x = forward.x / level;
		view.forward_z = forward.z / level;
		view.half_angle = half_angle;
	}
	m_streamer->update(view);

	const auto start = std::chrono::steady_clock::now();
	unp::worldgen::ChunkMesh mesh;
	while (std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - start).count() < budget_ms && m_streamer->take(mesh)) {
		upload(mesh);
	}

	RenderingServer *rs = RenderingServer::get_singleton();
	++m_round;
	const std::vector<unp::worldgen::ChunkKey> &drawn = m_streamer->drawn();
	m_drawn_count = int(drawn.size());
	for (const unp::worldgen::ChunkKey &key : drawn) {
		const auto found = m_tiles.find(key);
		if (found == m_tiles.end()) {
			continue;
		}
		Tile &tile = found->second;
		tile.drawn_round = m_round;
		if (tile.origin_x != origin_x || tile.origin_z != origin_z) {
			tile.origin_x = origin_x;
			tile.origin_z = origin_z;
			const std::int64_t side = key.side(m_streamer->cells());
			rs->instance_set_transform(tile.instance,
					Transform3D(Basis(), Vector3(float(double(key.x * side - origin_x)), 0.0f, float(double(key.z * side - origin_z)))));
		}
		if (!tile.visible) {
			tile.visible = true;
			rs->instance_set_visible(tile.instance, true);
		}
	}
	for (auto &entry : m_tiles) {
		if (entry.second.visible && entry.second.drawn_round != m_round) {
			entry.second.visible = false;
			rs->instance_set_visible(entry.second.instance, false);
		}
	}
	for (const unp::worldgen::ChunkKey &key : m_streamer->expired()) {
		const auto found = m_tiles.find(key);
		if (found != m_tiles.end()) {
			rs->free_rid(found->second.instance);
			m_tiles.erase(found);
		}
	}
	const bool moved = m_origin_x != origin_x || m_origin_z != origin_z;
	m_origin_x = origin_x;
	m_origin_z = origin_z;
	if (moved) {
		for (const auto &entry : m_cells) {
			place(entry.first, entry.second);
		}
	}
	update_scatter(view, scatter_distance, budget_ms);
}

// ------------------------------------------------------------------ scatter

void UnpTerrainView::set_scatter_mesh(int kind, const Ref<Mesh> &mesh, bool shadows) {
	ERR_FAIL_INDEX(kind, unp::worldgen::kScatterKinds);
	m_scatter_mesh[kind] = mesh;
	m_scatter_shadows[kind] = shadows;
}

void UnpTerrainView::update_scatter(const unp::worldgen::TerrainView &view, float distance, float budget_ms) {
	m_scatter->update(view, distance);
	const auto start = std::chrono::steady_clock::now();
	unp::worldgen::ScatterCell data;
	while (std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - start).count() < budget_ms && m_scatter->take(data)) {
		upload(data);
	}
	for (const unp::worldgen::ScatterKey &key : m_scatter->expired()) {
		const auto found = m_cells.find(key);
		if (found != m_cells.end()) {
			free_cell(found->second);
			m_cells.erase(found);
		}
	}
	// Thin out with distance: far away fewer are enough, and each is smaller than a pixel anyway.
	constexpr double kSide = unp::worldgen::ScatterCell::kSide;
	const double full = 90.0 * view.zoom;
	for (const auto &entry : m_cells) {
		const double dx = (entry.first.x + 0.5) * kSide - view.x;
		const double dz = (entry.first.z + 0.5) * kSide - view.z;
		const double share = std::min(1.0, full / std::max(1.0, std::sqrt(dx * dx + dz * dz)));
		for (const Ref<MultiMesh> &multimesh : entry.second.multimesh) {
			if (multimesh.is_valid()) {
				const int visible = int(std::ceil(multimesh->get_instance_count() * share));
				if (multimesh->get_visible_instance_count() != visible) {
					multimesh->set_visible_instance_count(visible);
				}
			}
		}
	}
}

void UnpTerrainView::upload(const unp::worldgen::ScatterCell &data) {
	RenderingServer *rs = RenderingServer::get_singleton();
	const auto old = m_cells.find(data.key);
	if (old != m_cells.end()) {
		free_cell(old->second);
		m_cells.erase(old);
	}
	Cell cell;
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		const std::vector<unp::worldgen::ScatterItem> &items = data.items[kind];
		if (items.empty() || m_scatter_mesh[kind].is_null()) {
			continue;
		}
		PackedFloat32Array buffer;
		buffer.resize(int64_t(items.size()) * 12);
		float *out = buffer.ptrw();
		for (const unp::worldgen::ScatterItem &item : items) {
			const float c = std::cos(item.yaw) * item.scale;
			const float s = std::sin(item.yaw) * item.scale;
			const float row[12] = { c, 0.0f, s, item.x, 0.0f, item.scale, 0.0f, item.y, -s, 0.0f, c, item.z };
			std::copy(row, row + 12, out);
			out += 12;
		}
		Ref<MultiMesh> &multimesh = cell.multimesh[kind];
		multimesh.instantiate();
		multimesh->set_transform_format(MultiMesh::TRANSFORM_3D);
		multimesh->set_mesh(m_scatter_mesh[kind]);
		multimesh->set_instance_count(int32_t(items.size()));
		multimesh->set_buffer(buffer);
		cell.instance[kind] = rs->instance_create2(multimesh->get_rid(), get_world_3d()->get_scenario());
		rs->instance_set_extra_visibility_margin(cell.instance[kind], 1.0f);
		rs->instance_geometry_set_cast_shadows_setting(cell.instance[kind],
				m_scatter_shadows[kind] ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
		rs->instance_geometry_set_flag(cell.instance[kind], RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
	}
	place(data.key, cell);
	m_cells.emplace(data.key, std::move(cell));
}

void UnpTerrainView::place(const unp::worldgen::ScatterKey &key, const Cell &cell) const {
	constexpr int64_t kSide = unp::worldgen::ScatterCell::kSide;
	const Transform3D transform(Basis(), Vector3(float(key.x * kSide - m_origin_x), 0.0f, float(key.z * kSide - m_origin_z)));
	for (const RID &instance : cell.instance) {
		if (instance.is_valid()) {
			RenderingServer::get_singleton()->instance_set_transform(instance, transform);
		}
	}
}

void UnpTerrainView::free_cell(const Cell &cell) {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const RID &instance : cell.instance) {
		if (rs && instance.is_valid()) {
			rs->free_rid(instance);
		}
	}
}

int UnpTerrainView::get_missing_scatter_count() const { return m_scatter ? m_scatter->missing() : 0; }

float UnpTerrainView::get_base_range(float zoom) const {
	return m_streamer ? float(m_streamer->base_range(std::max(1.0, double(zoom)))) : 0.0f;
}

int UnpTerrainView::get_missing_count() const { return m_streamer ? m_streamer->missing() : 0; }

int UnpTerrainView::get_triangle_count() const { return m_drawn_count * int(m_indices.size() / 3); }

} // namespace unp::gdext
