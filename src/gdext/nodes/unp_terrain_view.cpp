#include "gdext/nodes/unp_terrain_view.h"

#include "core/common/planet.h"
#include "core/common/waves.h"
#include "gdext/nodes/fade_in.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/time.hpp>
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

// The render layer of grass, stones and the like: cameras that only want the land leave it out.
constexpr std::uint32_t kSmallThings = 2;
// Shadows and bounced light don't reach further than this many levels (about 1 km).
constexpr int kShadowLevels = 2;
constexpr double kHalfCell = unp::worldgen::ScatterCell::kSide * 0.7072;
constexpr float kComeUp = 0.7f; // seconds until everything in a new cell stands there
constexpr double kBehindFrom = 24.0; // metres: closer, shadows behind the camera may still reach into the view
constexpr std::size_t kMostSpareSea = 1024; // hidden sea tiles kept to use again

Vector3 bent(double x, double z, double altitude) {
	const unp::Vec3d v = unp::Chart{}.position({ x, altitude, z });
	return Vector3(float(v.x), float(v.y), float(v.z));
}

// Around a square of ground once it is bent around the planet. `x0`, `z0` from the origin.
AABB bounds_of(double x0, double z0, double side, double lowest, double highest) {
	constexpr int kPoints = 5;
	AABB box(bent(x0, z0, lowest), Vector3());
	for (int j = 0; j < kPoints; ++j) {
		for (int i = 0; i < kPoints; ++i) {
			const double x = x0 + side * i / (kPoints - 1);
			const double z = z0 + side * j / (kPoints - 1);
			box.expand_to(bent(x, z, lowest));
			box.expand_to(bent(x, z, highest));
		}
	}
	// Between the points the ground bulges out a little further.
	const double step = side / (kPoints - 1);
	return box.grow(float(1.0 + step * step / (4.0 * unp::kPlanetRadius)));
}
} // namespace

void UnpTerrainView::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_surface", "surface", "cells"), &UnpTerrainView::set_surface, DEFVAL(64));
	ClassDB::bind_method(D_METHOD("set_material", "material"), &UnpTerrainView::set_material);
	ClassDB::bind_method(D_METHOD("get_material"), &UnpTerrainView::get_material);
	ClassDB::bind_method(D_METHOD("update_view", "camera", "forward", "origin_x", "origin_z", "above_ground", "view_distance",
								 "scatter_distance", "sea_distance", "zoom", "half_angle", "budget_ms"),
			&UnpTerrainView::update_view);
	ClassDB::bind_method(D_METHOD("refresh_clearings"), &UnpTerrainView::refresh_clearings);
	ClassDB::bind_method(D_METHOD("set_scatter_mesh", "kind", "mesh", "far_mesh"), &UnpTerrainView::set_scatter_mesh);
	ClassDB::bind_method(D_METHOD("set_scatter_shadow", "kind", "material", "distance"), &UnpTerrainView::set_scatter_shadow);
	ClassDB::bind_method(D_METHOD("set_scatter_reach", "kind", "distance"), &UnpTerrainView::set_scatter_reach);
	ClassDB::bind_method(D_METHOD("get_missing_scatter_count"), &UnpTerrainView::get_missing_scatter_count);
	ClassDB::bind_method(D_METHOD("set_sea", "cells", "near_material", "far_material"), &UnpTerrainView::set_sea);
	ClassDB::bind_method(D_METHOD("hide_all"), &UnpTerrainView::hide_all);
	ClassDB::bind_method(D_METHOD("set_sea_visible", "visible"), &UnpTerrainView::set_sea_visible);
	ClassDB::bind_method(D_METHOD("set_scatter_visible", "visible"), &UnpTerrainView::set_scatter_visible);
	ClassDB::bind_method(D_METHOD("has_stone_at", "x", "z", "margin"), &UnpTerrainView::has_stone_at);
	ClassDB::bind_method(D_METHOD("cast_down_on_scatter", "from", "depth"), &UnpTerrainView::cast_down_on_scatter);
	ClassDB::bind_method(D_METHOD("get_sea_count"), &UnpTerrainView::get_sea_count);
	ClassDB::bind_method(D_METHOD("get_sea_base_range", "zoom"), &UnpTerrainView::get_sea_base_range);
	ClassDB::bind_method(D_METHOD("get_base_range", "zoom"), &UnpTerrainView::get_base_range);
	ClassDB::bind_method(D_METHOD("get_missing_count"), &UnpTerrainView::get_missing_count);
	ClassDB::bind_method(D_METHOD("get_width_below"), &UnpTerrainView::get_width_below);
	ClassDB::bind_method(D_METHOD("get_drawn_count"), &UnpTerrainView::get_drawn_count);
	ClassDB::bind_method(D_METHOD("get_triangle_count"), &UnpTerrainView::get_triangle_count);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "material", PROPERTY_HINT_RESOURCE_TYPE, "Material"), "set_material", "get_material");

	BIND_ENUM_CONSTANT(SCATTER_GRASS);
	BIND_ENUM_CONSTANT(SCATTER_SHRUB);
	BIND_ENUM_CONSTANT(SCATTER_ROUND_STONE);
	BIND_ENUM_CONSTANT(SCATTER_FLAT_STONE);
	BIND_ENUM_CONSTANT(SCATTER_TALL_STONE);
	BIND_ENUM_CONSTANT(SCATTER_POINTED_STONE);
	BIND_ENUM_CONSTANT(SCATTER_SEAGRASS);
	BIND_ENUM_CONSTANT(SCATTER_WEED);
	BIND_ENUM_CONSTANT(SCATTER_SMALL_FERN);
	BIND_ENUM_CONSTANT(SCATTER_LONG_GRASS);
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
	for (const Tile &tile : m_old_tiles) {
		if (rs) {
			rs->free_rid(tile.instance);
		}
	}
	for (const Cell &cell : m_old_cells) {
		free_cell(cell);
	}
	m_old_tiles.clear();
	m_old_cells.clear();
	forget_sea();
	m_settled = false;
	m_tiles.clear();
	m_cells.clear();
	m_streamer.reset();
	m_scatter.reset();
	m_drawn_count = 0;
	m_settled = false;
}

void UnpTerrainView::set_surface(const Ref<UnpWorldSurface> &surface, int cells) {
	ERR_FAIL_COND_MSG(surface.is_null() || !surface->is_created(), "set_surface: the surface isn't created.");
	clear();
	const int threads = std::clamp(int(std::thread::hardware_concurrency()) / 2, 1, 6);
	m_streamer = std::make_unique<unp::worldgen::TerrainStreamer>(surface->surface(), cells, threads);
	m_scatter = std::make_unique<unp::worldgen::ScatterStreamer>(surface->surface(), 2);
	m_surface = surface;
	const std::vector<std::int32_t> indices = unp::worldgen::chunk_indices(m_streamer->cells());
	m_indices.resize(int64_t(indices.size()));
	std::copy(indices.begin(), indices.end(), m_indices.ptrw());
}

void UnpTerrainView::refresh_clearings() {
	for (auto &entry : m_cells) {
		Cell &cell = entry.second;
		for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
			if (cell.whole[kind].is_empty() || cell.multimesh[kind].is_null()) {
				continue;
			}
			const PackedFloat32Array left = without_cleared(entry.first, cell.whole[kind]);
			if (left != cell.buffer[kind]) {
				cell.buffer[kind] = left;
				cell.multimesh[kind]->set_buffer(left);
			}
		}
	}
}

// The rows of stones, those of big rocks in a clearing shrunk to nothing.
PackedFloat32Array UnpTerrainView::without_cleared(const unp::worldgen::ScatterKey &key, const PackedFloat32Array &rows) const {
	PackedFloat32Array out = rows;
	if (m_surface.is_null()) {
		return out;
	}
	constexpr double kSide = unp::worldgen::ScatterCell::kSide;
	for (int64_t i = 0; i + 16 <= rows.size(); i += 16) {
		const float *row = rows.ptr() + i;
		if (std::hypot(row[0], row[2]) < unp::worldgen::kBigRock * 0.99f) {
			break; // big ones come first
		}
		const double x = key.x * kSide + double(row[3]);
		const double z = key.z * kSide + double(row[11]);
		for (const unp::worldgen::Clearing &area : m_surface->clearings()) {
			if (area.holds(x, z)) {
				float *to = out.ptrw() + i;
				for (const int k : { 0, 1, 2, 4, 5, 6, 8, 9, 10 }) {
					to[k] = 0.0f;
				}
				break;
			}
		}
	}
	return out;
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
	morph.resize(count * 4);
	std::memcpy(morph.ptrw(), data.morph.data(), data.morph.size() * sizeof(float));
	PackedByteArray materials;
	materials.resize(count * 4);
	std::memcpy(materials.ptrw(), data.materials.data(), data.materials.size());
	PackedByteArray more;
	more.resize(count * 4);
	std::memcpy(more.ptrw(), data.more.data(), data.more.size());

	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_INDEX] = m_indices;
	arrays[Mesh::ARRAY_CUSTOM0] = morph;
	arrays[Mesh::ARRAY_CUSTOM1] = materials;
	arrays[Mesh::ARRAY_CUSTOM2] = more;

	Tile tile;
	tile.lowest = data.lowest;
	tile.highest = data.highest;
	tile.mesh.instantiate();
	tile.mesh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES, arrays, TypedArray<Array>(), Dictionary(),
			BitField<Mesh::ArrayFormat>((int64_t(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT) |
					(int64_t(Mesh::ARRAY_CUSTOM_RGBA8_UNORM) << Mesh::ARRAY_FORMAT_CUSTOM1_SHIFT) |
					(int64_t(Mesh::ARRAY_CUSTOM_RGBA8_UNORM) << Mesh::ARRAY_FORMAT_CUSTOM2_SHIFT)));
	tile.mesh->surface_set_material(0, m_material);

	RenderingServer *rs = RenderingServer::get_singleton();
	tile.instance = rs->instance_create2(tile.mesh->get_rid(), get_world_3d()->get_scenario());
	rs->instance_set_visible(tile.instance, false);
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
		float above_ground, float view_distance, float scatter_distance, float sea_distance, float zoom, float half_angle, float budget_ms) {
	if (!m_streamer || !is_inside_tree()) {
		return;
	}
	const unp::Place place_below = unp::Chart{ double(origin_x), double(origin_z) }.place({ double(camera.x), double(camera.y), double(camera.z) });
	unp::worldgen::TerrainView view;
	view.x = place_below.x;
	view.z = place_below.z;
	view.eye = std::max(0.0, place_below.altitude);
	view.above_ground = std::max(0.0, double(above_ground));
	view.view_distance = view_distance;
	view.zoom = std::max(1.0, double(zoom));
	const double level = std::sqrt(double(forward.x) * forward.x + double(forward.z) * forward.z);
	if (level > 0.6) { // looking steeply up or down there is no "ahead" on the ground
		view.forward_x = forward.x / level;
		view.forward_z = forward.z / level;
		view.half_angle = half_angle;
	}
	m_until = std::chrono::steady_clock::now() + std::chrono::microseconds(std::int64_t(budget_ms * 1000.0f));
	const bool moved = m_origin_x != origin_x || m_origin_z != origin_z;
	m_origin_x = origin_x;
	m_origin_z = origin_z;
	if (moved) {
		for (auto &entry : m_cells) {
			place(entry.first, entry.second);
		}
		for (const auto &entry : m_sea) {
			place(entry.second.instance, entry.first, m_sea_cells, true, -unp::kHighestWave, unp::kHighestWave);
		}
	}
	++m_round;
	// Standing still or nearly so, all of it is as it was.
	const double step = std::max(0.5, 0.01 * view.above_ground);
	const bool same = m_settled && !moved && std::fabs(view.x - m_shown.x) < step && std::fabs(view.z - m_shown.z) < step &&
			std::fabs(view.above_ground - m_shown.above_ground) < step && std::fabs(view.eye - m_shown.eye) < step && view.zoom == m_shown.zoom &&
			view.view_distance == m_shown.view_distance && sea_distance == m_shown_sea &&
			(view.zoom <= 1.0 || view.forward_x * m_shown.forward_x + view.forward_z * m_shown.forward_z > 0.9995);
	if (!same) {
		show_ground(view, sea_distance);
	}
	update_scatter(view, scatter_distance);
	empty_trash();
}

void UnpTerrainView::show_ground(const unp::worldgen::TerrainView &view, float sea_distance) {
	m_shown = view;
	m_shown_sea = sea_distance;
	m_streamer->update(view);
	unp::worldgen::ChunkMesh mesh;
	while (m_streamer->take(mesh)) {
		upload(mesh);
		if (!in_time()) {
			break;
		}
	}
	m_settled = m_streamer->missing() == 0;
	RenderingServer *rs = RenderingServer::get_singleton();
	const std::vector<unp::worldgen::ChunkKey> &drawn = m_streamer->drawn();
	m_drawn_count = int(drawn.size());
	m_width_below = 0.0f;
	for (const unp::worldgen::ChunkKey &key : drawn) {
		const auto found = m_tiles.find(key);
		if (found == m_tiles.end()) {
			continue;
		}
		Tile &tile = found->second;
		tile.drawn_round = m_round;
		const double side = double(key.side(m_streamer->cells()));
		if (view.x >= key.x * side && view.x < (key.x + 1) * side && view.z >= key.z * side && view.z < (key.z + 1) * side) {
			m_width_below = float(side);
		}
		if (tile.origin_x != m_origin_x || tile.origin_z != m_origin_z) {
			tile.origin_x = m_origin_x;
			tile.origin_z = m_origin_z;
			place(tile.instance, key, m_streamer->cells(), false, tile.lowest, tile.highest);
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
			m_old_tiles.push_back(std::move(found->second));
			m_tiles.erase(found);
		}
	}
	update_sea(view, sea_distance);
}

bool UnpTerrainView::in_time() const { return std::chrono::steady_clock::now() < m_until; }

void UnpTerrainView::empty_trash() {
	RenderingServer *rs = RenderingServer::get_singleton();
	// At least a share of what waits goes every frame, in time or not: otherwise flying fast, when
	// the time always goes to new pieces, thousands pile up until memory runs out.
	std::size_t cells = std::max<std::size_t>(4, m_old_cells.size() / 16);
	while (!m_old_cells.empty() && (cells > 0 || in_time())) {
		free_cell(m_old_cells.back());
		m_old_cells.pop_back();
		cells -= cells > 0 ? 1 : 0;
	}
	std::size_t tiles = std::max<std::size_t>(4, m_old_tiles.size() / 16);
	while (!m_old_tiles.empty() && (tiles > 0 || in_time())) {
		rs->free_rid(m_old_tiles.back().instance);
		m_old_tiles.pop_back();
		tiles -= tiles > 0 ? 1 : 0;
	}
}

// Places a flat tile; `scaled`: its mesh is in cells, not metres.
void UnpTerrainView::place(RID instance, const unp::worldgen::ChunkKey &key, int cells, bool scaled, float lowest, float highest) const {
	RenderingServer *rs = RenderingServer::get_singleton();
	const std::int64_t side = key.side(cells);
	const double x0 = double(key.x * side - m_origin_x);
	const double z0 = double(key.z * side - m_origin_z);
	const float scale = scaled ? float(side / cells) : 1.0f;
	const Vector3 corner(float(x0), 0.0f, float(z0));
	rs->instance_set_transform(instance, Transform3D(Basis::from_scale(Vector3(scale, scale, scale)), corner));
	AABB box = bounds_of(x0, z0, double(side), lowest, highest);
	box.position = (box.position - corner) / scale;
	box.size /= scale;
	rs->instance_set_custom_aabb(instance, box);
}

void UnpTerrainView::hide_all() {
	m_settled = false;
	RenderingServer *rs = RenderingServer::get_singleton();
	for (auto &entry : m_tiles) {
		if (entry.second.visible) {
			entry.second.visible = false;
			rs->instance_set_visible(entry.second.instance, false);
		}
	}
	forget_sea();
	m_settled = false;
	m_drawn_count = 0;
	m_settled = false;
}

// ------------------------------------------------------------------ sea

void UnpTerrainView::set_sea(int cells, const Ref<Material> &near_material, const Ref<Material> &far_material) {
	forget_sea();
	m_settled = false;
	m_sea_cells = std::clamp(cells & ~3, 8, 128);
	m_sea_near = near_material;
	m_sea_far = far_material;
	const int n = m_sea_cells + 1;
	PackedVector3Array vertices;
	vertices.resize(int64_t(n) * n);
	for (int z = 0; z < n; ++z) {
		for (int x = 0; x < n; ++x) {
			vertices[int64_t(z) * n + x] = Vector3(float(x), 0.0f, float(z));
		}
	}
	const std::vector<std::int32_t> indices = unp::worldgen::chunk_indices(m_sea_cells);
	PackedInt32Array index;
	index.resize(int64_t(indices.size()));
	std::copy(indices.begin(), indices.end(), index.ptrw());
	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_INDEX] = index;
	m_sea_mesh.instantiate();
	m_sea_mesh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES, arrays);
}

void UnpTerrainView::forget_sea() {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const auto &entry : m_sea) {
		if (rs) {
			rs->free_rid(entry.second.instance);
		}
	}
	for (const RID &spare : m_sea_spare) {
		if (rs) {
			rs->free_rid(spare);
		}
	}
	m_sea.clear();
	m_sea_spare.clear();
}

void UnpTerrainView::update_sea(const unp::worldgen::TerrainView &view, float near_distance) {
	if (m_sea_mesh.is_null()) {
		return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const unp::worldgen::ChunkKey &key : m_streamer->sea(m_sea_cells)) {
		const double side = double(key.side(m_sea_cells));
		const double dx = std::max({ key.x * side - view.x, view.x - (key.x + 1) * side, 0.0 });
		const double dz = std::max({ key.z * side - view.z, view.z - (key.z + 1) * side, 0.0 });
		// By the height above the sea, not above the ground: over deep water the floor is far below.
		const bool near_tile = std::sqrt(dx * dx + dz * dz + view.eye * view.eye) < double(near_distance);
		const auto [found, fresh] = m_sea.try_emplace(key);
		SeaTile &tile = found->second;
		tile.round = m_round;
		if (fresh) {
			if (!m_sea_spare.empty()) {
				tile.instance = m_sea_spare.back();
				m_sea_spare.pop_back();
			} else {
				tile.instance = rs->instance_create2(m_sea_mesh->get_rid(), get_world_3d()->get_scenario());
				rs->instance_geometry_set_cast_shadows_setting(tile.instance, RenderingServer::SHADOW_CASTING_SETTING_OFF);
				rs->instance_geometry_set_flag(tile.instance, RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
			}
			place(tile.instance, key, m_sea_cells, true, -unp::kHighestWave, unp::kHighestWave);
			rs->instance_set_visible(tile.instance, m_sea_visible);
		}
		if (fresh || tile.near_material != near_tile) {
			tile.near_material = near_tile;
			rs->instance_geometry_set_material_override(tile.instance, (near_tile ? m_sea_near : m_sea_far)->get_rid());
		}
	}
	for (auto it = m_sea.begin(); it != m_sea.end();) {
		if (it->second.round != m_round) {
			if (m_sea_spare.size() < kMostSpareSea) {
				rs->instance_set_visible(it->second.instance, false);
				m_sea_spare.push_back(it->second.instance);
			} else {
				rs->free_rid(it->second.instance);
			}
			it = m_sea.erase(it);
		} else {
			++it;
		}
	}
}

void UnpTerrainView::set_sea_visible(bool visible) {
	m_sea_visible = visible;
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const auto &entry : m_sea) {
		rs->instance_set_visible(entry.second.instance, visible);
	}
}

// ------------------------------------------------------------------ scatter

bool UnpTerrainView::has_stone_at(double x, double z, double margin) const {
	constexpr double kSide = unp::worldgen::ScatterCell::kSide;
	const unp::worldgen::ScatterKey key{ std::int32_t(std::floor(x / kSide)), std::int32_t(std::floor(z / kSide)) };
	// A stone near the edge of the next cell can reach over: look at the neighbours too.
	for (int dz = -1; dz <= 1; ++dz) {
		for (int dx = -1; dx <= 1; ++dx) {
			const auto found = m_cells.find({ key.x + dx, key.z + dz });
			if (found == m_cells.end()) {
				continue;
			}
			const double cx = x - double(key.x + dx) * kSide;
			const double cz = z - double(key.z + dz) * kSide;
			for (const Vector3 &stone : found->second.stones) {
				const double r = double(stone.z) + margin;
				const double ex = cx - double(stone.x);
				const double ez = cz - double(stone.y);
				if (ex * ex + ez * ez < r * r) {
					const double sx = double(key.x + dx) * kSide + double(stone.x), sz = double(key.z + dz) * kSide + double(stone.y);
					const bool taken = stone.z > unp::worldgen::kBigRock * 0.84f && m_surface.is_valid() &&
							std::any_of(m_surface->clearings().begin(), m_surface->clearings().end(), [&](const unp::worldgen::Clearing &area) { return area.holds(sx, sz); });
					if (!taken) {
						return true;
					}
				}
			}
		}
	}
	return false;
}

Dictionary UnpTerrainView::cast_down_on_scatter(const Vector3 &from, double depth) const {
	Dictionary out;
	out["hit"] = false;
	constexpr double kSide = unp::worldgen::ScatterCell::kSide;
	const double x = double(from.x) + m_origin_x;
	const double z = double(from.z) + m_origin_z;
	const unp::worldgen::ScatterKey key{ std::int32_t(std::floor(x / kSide)), std::int32_t(std::floor(z / kSide)) };
	float best = -1.0f;   // how far down the hit is, as a share of depth (the first: the highest)
	Vector3 best_normal;
	for (int dz = -1; dz <= 1; ++dz) {
		for (int dx = -1; dx <= 1; ++dx) {
			const auto found = m_cells.find({ key.x + dx, key.z + dz });
			if (found == m_cells.end()) {
				continue;
			}
			// The ray in the cell's frame (its items are placed from its corner).
			const Vector3 start(float(x - double(key.x + dx) * kSide), from.y, float(z - double(key.z + dz) * kSide));
			const Vector3 end = start - Vector3(0.0f, float(depth), 0.0f);
			for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
				const std::vector<Vector3> &triangles = m_solid_triangles[kind];
				const PackedFloat32Array &buffer = found->second.buffer[kind];
				if (triangles.empty() || buffer.is_empty()) {
					continue;
				}
				const float *row = buffer.ptr();
				for (int64_t n = buffer.size() / 16; n > 0; --n, row += 16) {
					Transform3D place;
					place.basis.rows[0] = Vector3(row[0], row[1], row[2]);
					place.basis.rows[1] = Vector3(row[4], row[5], row[6]);
					place.basis.rows[2] = Vector3(row[8], row[9], row[10]);
					place.origin = Vector3(row[3], row[7], row[11]);
					if (row[5] == 0.0f) {
						continue; // a rock that a clearing took
					}
					const float reach = m_solid_reach[kind] * std::max(place.basis.get_column(0).length(), place.basis.get_column(2).length());
					if (Vector2(start.x - place.origin.x, start.z - place.origin.z).length() > reach) {
						continue;
					}
					const Transform3D back = place.affine_inverse();
					const Vector3 a = back.xform(start);
					const Vector3 way = back.xform(end) - a;
					for (std::size_t t = 0; t + 2 < triangles.size(); t += 3) {
						// Moller-Trumbore, either face.
						const Vector3 e1 = triangles[t + 1] - triangles[t];
						const Vector3 e2 = triangles[t + 2] - triangles[t];
						const Vector3 h = way.cross(e2);
						const float det = e1.dot(h);
						if (std::fabs(det) < 1e-9f) {
							continue;
						}
						const Vector3 s = a - triangles[t];
						const float u = s.dot(h) / det;
						if (u < 0.0f || u > 1.0f) {
							continue;
						}
						const Vector3 q = s.cross(e1);
						const float v = way.dot(q) / det;
						if (v < 0.0f || u + v > 1.0f) {
							continue;
						}
						const float along = e2.dot(q) / det;
						if (along >= 0.0f && along <= 1.0f && (best < 0.0f || along < best)) {
							best = along;
							Vector3 normal = place.basis.inverse().transposed().xform(e1.cross(e2)).normalized();
							best_normal = normal.y < 0.0f ? -normal : normal;
						}
					}
				}
			}
		}
	}
	if (best >= 0.0f) {
		out["hit"] = true;
		out["position"] = from - Vector3(0.0f, float(depth) * best, 0.0f);
		out["normal"] = best_normal;
	}
	return out;
}

void UnpTerrainView::set_scatter_visible(bool visible) {
	m_scatter_visible = visible;
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const auto &entry : m_cells) {
		for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
			if (entry.second.instance[kind].is_valid()) {
				rs->instance_set_visible(entry.second.instance[kind], visible);
			}
			if (entry.second.shadow[kind].is_valid()) {
				rs->instance_set_visible(entry.second.shadow[kind], visible && entry.second.casts[kind]);
			}
		}
	}
}

void UnpTerrainView::set_scatter_mesh(int kind, const Ref<Mesh> &mesh, const Ref<Mesh> &far_mesh) {
	ERR_FAIL_INDEX(kind, unp::worldgen::kScatterKinds);
	m_scatter_mesh[kind] = mesh;
	m_scatter_far_mesh[kind] = far_mesh;
	m_solid_triangles[kind].clear();
	m_solid_reach[kind] = 0.0f;
	if (!unp::worldgen::is_stone(unp::worldgen::ScatterKind(kind)) || mesh.is_null()) {
		return;
	}
	for (int32_t surface = 0; surface < mesh->get_surface_count(); ++surface) {
		const Array arrays = mesh->surface_get_arrays(surface);
		const PackedVector3Array points = arrays[Mesh::ARRAY_VERTEX];
		const PackedInt32Array indices = arrays[Mesh::ARRAY_INDEX];
		const int64_t count = indices.is_empty() ? points.size() : indices.size();
		for (int64_t i = 0; i + 2 < count; i += 3) {
			for (int k = 0; k < 3; ++k) {
				const Vector3 p = points[indices.is_empty() ? i + k : indices[i + k]];
				m_solid_triangles[kind].push_back(p);
				m_solid_reach[kind] = std::max(m_solid_reach[kind], Vector2(p.x, p.z).length());
			}
		}
	}
}

void UnpTerrainView::set_scatter_shadow(int kind, const Ref<Material> &material, float distance) {
	ERR_FAIL_INDEX(kind, unp::worldgen::kScatterKinds);
	m_shadow_material[kind] = material;
	m_shadow_distance[kind] = distance;
}

void UnpTerrainView::set_scatter_reach(int kind, float distance) {
	ERR_FAIL_INDEX(kind, unp::worldgen::kScatterKinds);
	m_scatter_reach[kind] = distance;
}

void UnpTerrainView::update_shadows(Cell &cell, double distance, bool behind) {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		if (!cell.instance[kind].is_valid()) {
			continue;
		}
		// Zoomed in, shadows further away show; behind the camera they can't fall into the view.
		const bool casts = !behind && distance < double(m_shadow_distance[kind]) * std::min(double(m_zoom), 2.0);
		if (casts == cell.casts[kind]) {
			continue;
		}
		cell.casts[kind] = casts;
		if (m_shadow_material[kind].is_null()) {
			rs->instance_geometry_set_cast_shadows_setting(cell.instance[kind],
					casts ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
			continue;
		}
		if (!cell.shadow[kind].is_valid()) {
			cell.shadow[kind] = rs->instance_create2(cell.multimesh[kind]->get_rid(), get_world_3d()->get_scenario());
			rs->instance_geometry_set_material_override(cell.shadow[kind], m_shadow_material[kind]->get_rid());
			rs->instance_set_extra_visibility_margin(cell.shadow[kind], 6.0f);
			rs->instance_set_layer_mask(cell.shadow[kind], kSmallThings);
			rs->instance_geometry_set_cast_shadows_setting(cell.shadow[kind], RenderingServer::SHADOW_CASTING_SETTING_OFF);
			rs->instance_geometry_set_flag(cell.shadow[kind], RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
			rs->instance_set_transform(cell.shadow[kind], cell.at);
		}
		rs->instance_set_visible(cell.shadow[kind], casts && m_scatter_visible);
	}
}

void UnpTerrainView::update_scatter(const unp::worldgen::TerrainView &view, float distance) {
	m_scatter->update(view, distance);
	constexpr double kSide = unp::worldgen::ScatterCell::kSide;
	const double full = 90.0 * view.zoom; // up to here all of them are drawn
	unp::worldgen::ScatterCell data;
	while (m_scatter->take(data)) {
		upload(data, std::hypot((data.key.x + 0.5) * kSide - view.x, (data.key.z + 0.5) * kSide - view.z) - kHalfCell > full * 0.5);
		if (!in_time()) {
			break;
		}
	}
	for (const unp::worldgen::ScatterKey &key : m_scatter->expired()) {
		const auto found = m_cells.find(key);
		if (found != m_cells.end()) {
			hide(found->second);
			m_old_cells.push_back(std::move(found->second));
			m_cells.erase(found);
		}
	}
	// Thin out with distance: far away fewer are enough, and each is smaller than a pixel anyway.
	const auto now = std::chrono::steady_clock::now();
	m_zoom = float(view.zoom);
	for (auto &entry : m_cells) {
		Cell &cell = entry.second;
		const double dx = (entry.first.x + 0.5) * kSide - view.x;
		const double dz = (entry.first.z + 0.5) * kSide - view.z;
		const double away = std::sqrt(dx * dx + dz * dz);
		bool behind = false;
		if (away > kBehindFrom && view.half_angle < 3.1) {
			const double angle = std::acos(std::clamp((dx * view.forward_x + dz * view.forward_z) / away, -1.0, 1.0));
			behind = angle > view.half_angle + 0.3 + std::asin(std::min(1.0, kHalfCell / away));
		}
		const double grown = std::min(1.0, double(std::chrono::duration<float>(now - cell.since).count() / kComeUp));
		const double share = std::min(1.0, full / std::max(1.0, away)) * grown;
		const bool simple = away - kHalfCell > full * 0.5;
		if (simple != cell.simple && in_time()) {
			change_meshes(cell, simple);
		}
		update_shadows(cell, away - kHalfCell, behind);
		for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
			const Ref<MultiMesh> &multimesh = cell.multimesh[kind];
			if (multimesh.is_valid()) {
				const bool hidden = m_scatter_reach[kind] > 0.0f && away - kHalfCell > m_scatter_reach[kind];
				const int visible = hidden ? 0 : int(std::ceil(multimesh->get_instance_count() * share));
				if (multimesh->get_visible_instance_count() != visible) {
					multimesh->set_visible_instance_count(visible);
				}
			}
		}
	}
}

void UnpTerrainView::upload(const unp::worldgen::ScatterCell &data, bool simple) {
	RenderingServer *rs = RenderingServer::get_singleton();
	const auto old = m_cells.find(data.key);
	if (old != m_cells.end()) {
		free_cell(old->second);
		m_cells.erase(old);
	}
	Cell cell;
	cell.simple = simple;
	cell.since = std::chrono::steady_clock::now();
	const double made = double(Time::get_singleton()->get_ticks_usec()) * 1e-6;
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		const std::vector<unp::worldgen::ScatterItem> &items = data.items[kind];
		if (unp::worldgen::is_stone(unp::worldgen::ScatterKind(kind))) {
			for (const unp::worldgen::ScatterItem &item : items) {
				cell.stones.push_back(Vector3(item.x, item.z, item.scale * 0.85f));   // about the stone's base
			}
		}
		if (items.empty() || m_scatter_mesh[kind].is_null()) {
			continue;
		}
		PackedFloat32Array buffer;
		buffer.resize(int64_t(items.size()) * 16);
		float *out = buffer.ptrw();
		for (const unp::worldgen::ScatterItem &item : items) {
			const float c = std::cos(item.yaw) * item.scale;
			const float s = std::sin(item.yaw) * item.scale;
			const float height = item.scale * item.stretch;
			// Its feet follow the slope. The shader gets: snow, desert, chance, damp and when it begins to
			// fade in (fade_in.h).
			const float along_x = item.slope_x * c - item.slope_z * s;
			const float along_z = item.slope_x * s + item.slope_z * c;
			const float row[16] = { c, 0.0f, s, item.x, along_x, height, along_z, item.y, -s, 0.0f, c, item.z, item.arctic, item.desert, item.chance,
				with_start(item.damp, made + double(kComeUp) * double(&item - items.data()) / double(items.size())) };
			std::copy(row, row + 16, out);
			out += 16;
		}
		if (unp::worldgen::is_stone(unp::worldgen::ScatterKind(kind)) && items.front().scale >= unp::worldgen::kBigRock) {
			cell.whole[kind] = buffer;
			buffer = without_cleared(data.key, buffer);
		}
		cell.buffer[kind] = buffer;
		cell.multimesh[kind] = make_multimesh(kind, buffer, cell.simple);
		cell.instance[kind] = rs->instance_create2(cell.multimesh[kind]->get_rid(), get_world_3d()->get_scenario());
		rs->instance_set_extra_visibility_margin(cell.instance[kind], 4.0f); // swaying, and the planet's curve
		rs->instance_set_layer_mask(cell.instance[kind], kSmallThings);
		rs->instance_geometry_set_cast_shadows_setting(cell.instance[kind], RenderingServer::SHADOW_CASTING_SETTING_OFF);
		rs->instance_geometry_set_flag(cell.instance[kind], RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
		rs->instance_set_visible(cell.instance[kind], m_scatter_visible);
	}
	place(data.key, cell);
	m_cells.emplace(data.key, std::move(cell));
}

void UnpTerrainView::place(const unp::worldgen::ScatterKey &key, Cell &cell) const {
	constexpr int64_t kSide = unp::worldgen::ScatterCell::kSide;
	const Transform3D transform(Basis(), Vector3(float(key.x * kSide - m_origin_x), 0.0f, float(key.z * kSide - m_origin_z)));
	cell.at = transform;
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		for (const RID &instance : { cell.instance[kind], cell.shadow[kind] }) {
			if (instance.is_valid()) {
				RenderingServer::get_singleton()->instance_set_transform(instance, transform);
			}
		}
	}
}

Ref<MultiMesh> UnpTerrainView::make_multimesh(int kind, const PackedFloat32Array &buffer, bool simple) const {
	Ref<MultiMesh> multimesh;
	multimesh.instantiate();
	multimesh->set_transform_format(MultiMesh::TRANSFORM_3D);
	multimesh->set_use_custom_data(true);
	multimesh->set_mesh(simple && m_scatter_far_mesh[kind].is_valid() ? m_scatter_far_mesh[kind] : m_scatter_mesh[kind]);
	multimesh->set_instance_count(int32_t(buffer.size() / 16));
	multimesh->set_visible_instance_count(0);
	multimesh->set_buffer(buffer);
	return multimesh;
}

// The simple models from afar, the others close by. A new MultiMesh each time: giving one another
// mesh makes Godot read it back from the graphics card, which stops everything for milliseconds.
void UnpTerrainView::change_meshes(Cell &cell, bool simple) {
	cell.simple = simple;
	RenderingServer *rs = RenderingServer::get_singleton();
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		if (cell.multimesh[kind].is_null() || m_scatter_far_mesh[kind].is_null()) {
			continue;
		}
		const Ref<MultiMesh> old = cell.multimesh[kind];
		cell.multimesh[kind] = make_multimesh(kind, cell.buffer[kind], simple);
		cell.multimesh[kind]->set_visible_instance_count(old->get_visible_instance_count());
		for (const RID &instance : { cell.instance[kind], cell.shadow[kind] }) {
			if (instance.is_valid()) {
				rs->instance_set_base(instance, cell.multimesh[kind]->get_rid());
			}
		}
	}
}

void UnpTerrainView::hide(const Cell &cell) {
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		for (const RID &instance : { cell.instance[kind], cell.shadow[kind] }) {
			if (instance.is_valid()) {
				RenderingServer::get_singleton()->instance_set_layer_mask(instance, 0); // far quicker than hiding it
			}
		}
	}
}

void UnpTerrainView::free_cell(const Cell &cell) {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (int kind = 0; kind < unp::worldgen::kScatterKinds; ++kind) {
		for (const RID &instance : { cell.instance[kind], cell.shadow[kind] }) {
			if (rs && instance.is_valid()) {
				rs->free_rid(instance);
			}
		}
	}
}

int UnpTerrainView::get_missing_scatter_count() const { return m_scatter ? m_scatter->missing() : 0; }

float UnpTerrainView::get_base_range(float zoom) const {
	return m_streamer ? float(m_streamer->base_range(std::max(1.0, double(zoom)))) : 0.0f;
}

float UnpTerrainView::get_sea_base_range(float zoom) const {
	return m_streamer ? float(m_streamer->base_range(std::max(1.0, double(zoom)))) * float(m_sea_cells) / float(m_streamer->cells()) : 0.0f;
}

int UnpTerrainView::get_missing_count() const { return m_streamer ? m_streamer->missing() : 0; }

int UnpTerrainView::get_triangle_count() const { return m_drawn_count * int(m_indices.size() / 3) + int(m_sea.size()) * m_sea_cells * m_sea_cells * 2; }

} // namespace unp::gdext
