#include "gdext/nodes/unp_forest_view.h"

#include "core/common/planet.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/world3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>

namespace unp::gdext {

using unp::worldgen::ForestCell;
using unp::worldgen::kTreeModels;
using unp::worldgen::ScatterKey;
using unp::worldgen::TreeItem;

namespace {
constexpr int kFloats = 16; // per tree: 3 x 4 transform, then arctic, model, chance, desert
// Beyond this fewer of them are drawn, down to kFewest: there each is a few pixels high.
constexpr double kAllWithin = 1400.0;
constexpr double kFewest = 0.45;
constexpr double kComeUp = 1.0; // seconds until all trees of a new cell stand there
constexpr double kSteps = 12.0; // in so many steps

void write(const TreeItem &tree, double x, double z, float *out) {
	const float across = tree.height * tree.width;
	const float c = std::cos(tree.yaw) * across;
	const float s = std::sin(tree.yaw) * across;
	const float row[kFloats] = { c, 0.0f, s, float(x), 0.0f, tree.height, 0.0f, tree.y, -s, 0.0f, c, float(z), tree.arctic, float(tree.model()), tree.chance, tree.desert };
	std::copy(row, row + kFloats, out);
}
} // namespace

void UnpForestView::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_surface", "surface"), &UnpForestView::set_surface);
	ClassDB::bind_method(D_METHOD("refresh_clearings"), &UnpForestView::refresh_clearings);
	ClassDB::bind_method(D_METHOD("set_model", "model", "mesh"), &UnpForestView::set_model);
	ClassDB::bind_method(D_METHOD("set_far_mesh", "mesh"), &UnpForestView::set_far_mesh);
	ClassDB::bind_method(D_METHOD("update_view", "camera", "origin_x", "origin_z", "above_ground", "reach", "near_reach", "bushes", "budget_ms"), &UnpForestView::update_view);
	ClassDB::bind_method(D_METHOD("get_missing_count", "distance"), &UnpForestView::get_missing_count);
	ClassDB::bind_method(D_METHOD("get_near_count"), &UnpForestView::get_near_count);
	ClassDB::bind_method(D_METHOD("get_far_count"), &UnpForestView::get_far_count);
	ClassDB::bind_method(D_METHOD("set_shadow_distance", "distance"), &UnpForestView::set_shadow_distance);
}

UnpForestView::~UnpForestView() { clear(); }

void UnpForestView::_notification(int what) {
	if (what == NOTIFICATION_EXIT_WORLD) {
		clear();
	} else if (what == NOTIFICATION_VISIBILITY_CHANGED && is_inside_tree()) {
		RenderingServer *rs = RenderingServer::get_singleton();
		const bool visible = is_visible_in_tree();
		for (const auto &entry : m_cells) {
			if (entry.second.instance.is_valid()) {
				rs->instance_set_visible(entry.second.instance, visible);
			}
		}
		for (const RID &instance : m_near_instance) {
			if (instance.is_valid()) {
				rs->instance_set_visible(instance, visible);
			}
		}
	}
}

void UnpForestView::clear() {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (const auto &entry : m_cells) {
		if (rs && entry.second.instance.is_valid()) {
			rs->free_rid(entry.second.instance);
		}
	}
	for (RID &instance : m_near_instance) {
		if (rs && instance.is_valid()) {
			rs->free_rid(instance);
		}
		instance = RID();
	}
	for (const Cell &cell : m_old) {
		if (rs) {
			rs->free_rid(cell.instance);
		}
	}
	m_old.clear();
	m_cells.clear();
	m_streamer.reset();
	m_near_count = m_far_count = 0;
	m_stale = true;
}

void UnpForestView::set_surface(const Ref<UnpWorldSurface> &surface) {
	ERR_FAIL_COND_MSG(surface.is_null() || !surface->is_created(), "set_surface: the surface isn't created.");
	ERR_FAIL_COND_MSG(!is_inside_tree(), "set_surface: add the node to the scene first.");
	clear();
	m_surface = surface;
	m_streamer = std::make_unique<unp::worldgen::ForestStreamer>(surface->surface(), 2);
	RenderingServer *rs = RenderingServer::get_singleton();
	for (int i = 0; i < kTreeModels; ++i) {
		if (m_near[i].is_valid()) {
			m_near_instance[i] = rs->instance_create2(m_near[i]->get_rid(), get_world_3d()->get_scenario());
			rs->instance_geometry_set_cast_shadows_setting(m_near_instance[i], RenderingServer::SHADOW_CASTING_SETTING_OFF);
			rs->instance_geometry_set_flag(m_near_instance[i], RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
			rs->instance_set_visible(m_near_instance[i], is_visible_in_tree());
		}
	}
}

void UnpForestView::set_model(int model, const Ref<Mesh> &mesh) {
	ERR_FAIL_INDEX(model, kTreeModels);
	m_near[model].instantiate();
	m_near[model]->set_transform_format(MultiMesh::TRANSFORM_3D);
	m_near[model]->set_use_custom_data(true);
	m_near[model]->set_mesh(mesh);
}

void UnpForestView::refresh_clearings() {
	if (m_surface.is_null()) {
		return;
	}
	std::vector<ForestCell> changed;
	for (auto &entry : m_cells) {
		bool less = false;
		for (const unp::worldgen::Clearing &area : m_surface->clearings()) {
			less = entry.second.data.clear(area) || less;
		}
		if (less) {
			changed.push_back(entry.second.data);
		}
	}
	for (ForestCell &data : changed) {
		const ScatterKey key = data.key;
		upload(std::move(data));
		m_cells[key].since = {}; // it stands already
		m_stale = true;
	}
}

void UnpForestView::upload(ForestCell &&data) {
	const ScatterKey key = data.key;
	Cell &cell = m_cells[key];
	RenderingServer *rs = RenderingServer::get_singleton();
	if (cell.instance.is_valid()) {
		rs->free_rid(cell.instance);
	}
	cell = Cell{};
	cell.data = std::move(data);
	cell.since = std::chrono::steady_clock::now();
	if (cell.data.items.empty()) {
		return;
	}
	PackedFloat32Array buffer;
	buffer.resize(int64_t(cell.data.items.size()) * kFloats);
	float *out = buffer.ptrw();
	for (const TreeItem &tree : cell.data.items) {
		write(tree, tree.x, tree.z, out);
		out += kFloats;
	}
	cell.multimesh.instantiate();
	cell.multimesh->set_transform_format(MultiMesh::TRANSFORM_3D);
	cell.multimesh->set_use_custom_data(true);
	cell.multimesh->set_mesh(m_far_mesh);
	cell.multimesh->set_instance_count(int32_t(cell.data.items.size()));
	cell.multimesh->set_visible_instance_count(0);
	cell.multimesh->set_buffer(buffer);
	cell.instance = rs->instance_create2(cell.multimesh->get_rid(), get_world_3d()->get_scenario());
	rs->instance_geometry_set_cast_shadows_setting(cell.instance, RenderingServer::SHADOW_CASTING_SETTING_OFF);
	rs->instance_geometry_set_flag(cell.instance, RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
	rs->instance_set_visible(cell.instance, is_visible_in_tree());
	place(cell);
}

void UnpForestView::place(const Cell &cell) const {
	if (!cell.instance.is_valid()) {
		return;
	}
	constexpr int64_t kSide = ForestCell::kSide;
	const double x0 = double(cell.data.key.x * kSide - m_origin_x);
	const double z0 = double(cell.data.key.z * kSide - m_origin_z);
	RenderingServer *rs = RenderingServer::get_singleton();
	rs->instance_set_transform(cell.instance, Transform3D(Basis(), Vector3(float(x0), 0.0f, float(z0))));
	// The shader bends them around the planet: the box goes where they end up.
	const unp::Vec3d middle = unp::Chart{}.position({ x0 + kSide * 0.5, 0.0, z0 + kSide * 0.5 });
	const float half = kSide * 0.5f + 12.0f;
	rs->instance_set_custom_aabb(cell.instance, AABB(Vector3(kSide * 0.5f - half, float(middle.y) + cell.data.lowest - 8.0f, kSide * 0.5f - half),
			Vector3(half * 2.0f, cell.data.highest - cell.data.lowest + 16.0f, half * 2.0f)));
}

void UnpForestView::gather(double x, double z, double reach) {
	std::vector<float> lists[kTreeModels];
	constexpr double kSide = ForestCell::kSide;
	float lowest = 1e9f;
	float highest = -1e9f;
	for (int cz = int(std::floor((z - reach) / kSide)); cz <= int(std::floor((z + reach) / kSide)); ++cz) {
		for (int cx = int(std::floor((x - reach) / kSide)); cx <= int(std::floor((x + reach) / kSide)); ++cx) {
			const auto found = m_cells.find({ cx, cz });
			if (found == m_cells.end()) {
				continue;
			}
			const std::vector<TreeItem> &items = found->second.data.items;
			const std::size_t standing = std::size_t(std::ceil(double(items.size()) * found->second.grown));
			for (std::size_t i = 0; i < standing; ++i) {
				const TreeItem &tree = items[i];
				const double tx = cx * kSide + tree.x;
				const double tz = cz * kSide + tree.z;
				if ((tx - x) * (tx - x) + (tz - z) * (tz - z) > reach * reach) {
					continue;
				}
				std::vector<float> &list = lists[tree.model()];
				list.resize(list.size() + kFloats);
				write(tree, tx - double(m_origin_x), tz - double(m_origin_z), list.data() + list.size() - kFloats);
				lowest = std::min(lowest, tree.y);
				highest = std::max(highest, tree.y + tree.height);
			}
		}
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	const double ox = x - double(m_origin_x);
	const double oz = z - double(m_origin_z);
	const unp::Vec3d middle = unp::Chart{}.position({ ox, 0.0, oz });
	const AABB box(Vector3(float(ox - reach) - 12.0f, float(middle.y) + lowest - 8.0f, float(oz - reach) - 12.0f),
			Vector3(float(reach) * 2.0f + 24.0f, std::max(0.0f, highest - lowest) + 20.0f, float(reach) * 2.0f + 24.0f));
	m_near_count = 0;
	for (int i = 0; i < kTreeModels; ++i) {
		if (m_near[i].is_null()) {
			continue;
		}
		const int count = int(lists[i].size()) / kFloats;
		m_near_count += count;
		// The buffer only ever grows: making a new one each time would be slower.
		if (m_near[i]->get_instance_count() < count) {
			m_near[i]->set_instance_count(count + count / 2 + 16);
		}
		if (count > 0) {
			PackedFloat32Array buffer;
			buffer.resize(int64_t(m_near[i]->get_instance_count()) * kFloats);
			buffer.fill(0.0f);
			std::copy(lists[i].begin(), lists[i].end(), buffer.ptrw());
			m_near[i]->set_buffer(buffer);
			rs->instance_set_custom_aabb(m_near_instance[i], box);
		}
		m_near[i]->set_visible_instance_count(count);
	}
	m_gathered_x = x;
	m_gathered_z = z;
	m_gathered_reach = reach;
	m_stale = false;
}

void UnpForestView::update_view(const Vector3 &camera, int64_t origin_x, int64_t origin_z, float above_ground, float reach, float near_reach,
		float bushes, float budget_ms) {
	if (!m_streamer || !is_inside_tree()) {
		return;
	}
	const unp::Place place_below = unp::Chart{ double(origin_x), double(origin_z) }.place({ double(camera.x), double(camera.y), double(camera.z) });
	const double x = place_below.x;
	const double z = place_below.z;
	const double up = std::max(0.0f, above_ground);
	// High up less of the ground is in reach, at last nothing.
	const double ground_reach = up < reach ? std::sqrt(double(reach) * reach - up * up) : 0.0;
	m_streamer->update(x, z, ground_reach);
	const auto start = std::chrono::steady_clock::now();
	ForestCell data;
	const auto in_time = [&] { return std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - start).count() < budget_ms; };
	while (m_streamer->take(data)) {
		for (const unp::worldgen::Clearing &area : m_surface->clearings()) {
			data.clear(area);
		}
		upload(std::move(data));
		if (!in_time()) {
			break;
		}
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	// At least a share of what waits goes every frame, in time or not: flying fast they would pile up.
	std::size_t least = std::max<std::size_t>(4, m_old.size() / 16);
	while (!m_old.empty() && (least > 0 || in_time())) {
		rs->free_rid(m_old.back().instance);
		m_old.pop_back();
		least -= least > 0 ? 1 : 0;
	}
	for (const ScatterKey &key : m_streamer->expired()) {
		const auto found = m_cells.find(key);
		if (found != m_cells.end()) {
			if (found->second.instance.is_valid()) {
				if (found->second.casts) {
					rs->instance_set_visible(found->second.instance, false);
				}
				rs->instance_set_layer_mask(found->second.instance, 0); // far quicker than hiding it
				m_old.push_back(std::move(found->second));
			}
			m_cells.erase(found);
		}
	}
	if (origin_x != m_origin_x || origin_z != m_origin_z) {
		m_origin_x = origin_x;
		m_origin_z = origin_z;
		m_stale = true;
		for (const auto &entry : m_cells) {
			place(entry.second);
		}
	}
	m_far_count = 0;
	for (auto &entry : m_cells) {
		Cell &cell = entry.second;
		if (!cell.instance.is_valid()) {
			continue;
		}
		const double dx = std::max({ entry.first.x * double(ForestCell::kSide) - x, x - (entry.first.x + 1) * double(ForestCell::kSide), 0.0 });
		const double dz = std::max({ entry.first.z * double(ForestCell::kSide) - z, z - (entry.first.z + 1) * double(ForestCell::kSide), 0.0 });
		const double away = std::sqrt(dx * dx + dz * dz + up * up);
		if (cell.grown < 1.0) {
			const double grown = std::min(1.0, std::ceil(std::chrono::duration<double>(start - cell.since).count() / kComeUp * kSteps) / kSteps);
			m_stale = m_stale || (grown != cell.grown && away < near_reach + kRegather);
			cell.grown = grown;
		}
		int shown = cell.data.trees;
		if (away < bushes) {
			shown = int(cell.data.items.size());
		} else if (away > kAllWithin) {
			shown = int(std::ceil(shown * std::max(kFewest, kAllWithin / away)));
		}
		shown = std::min(shown, int(std::ceil(double(cell.data.items.size()) * cell.grown)));
		m_far_count += shown;
		const bool casts = away < m_shadow_distance;
		if (casts != cell.casts) {
			cell.casts = casts;
			rs->instance_geometry_set_cast_shadows_setting(cell.instance, casts ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
		}
		if (shown != cell.shown) {
			cell.shown = shown;
			cell.multimesh->set_visible_instance_count(shown);
		}
	}
	const double gathered = near_reach > up ? double(near_reach) + kRegather + 2.0 : 0.0;
	if (m_stale || gathered != m_gathered_reach || std::fabs(x - m_gathered_x) + std::fabs(z - m_gathered_z) > kRegather) {
		gather(x, z, gathered);
	}
}

} // namespace unp::gdext
