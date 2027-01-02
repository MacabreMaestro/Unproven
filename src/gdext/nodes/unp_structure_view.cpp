#include "gdext/nodes/unp_structure_view.h"

#include "core/common/planet.h"

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/world3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>

namespace unp::gdext {

using namespace unp::structures;
using unp::worldgen::ScatterKey;

namespace {
constexpr int kFloats = 16; // for each: 3 x 4 transform, then the four numbers of INSTANCE_CUSTOM (structure.gdshaderinc)

double seconds() { return double(Time::get_singleton()->get_ticks_usec()) * 1e-6; }

// Kind and its own number 0..1 in one.
float kind_and_chance(const CellItem &item) { return float(int(item.kind)) + float(item.chance) / 256.0f; }

void write(const CellItem &item, double x, double z, float rises, double start, float *out) {
	float ax = item.cos, ay = 0.0f, az = -item.sin;  // its own x
	float bx = 0.0f, by = 1.0f, bz = 0.0f;           // up
	float cx = item.sin, cy = 0.0f, cz = item.cos;   // front
	if (item.roll != 0.0f || item.pitch != 0.0f) {
		if (has(item.kind, kDug)) { // its walls stay upright, and it meets the next one
			ay = item.roll, cy = item.pitch;
		} else {
			const float a = 1.0f / std::sqrt(1.0f + item.roll * item.roll), c = 1.0f / std::sqrt(1.0f + item.pitch * item.pitch);
			ax *= a, az *= a, ay = item.roll * a;
			cx *= c, cz *= c, cy = item.pitch * c;
			bx = cy * az - cz * ay, by = cz * ax - cx * az, bz = cx * ay - cy * ax; // c x a
			const float b = 1.0f / std::sqrt(bx * bx + by * by + bz * bz);
			bx *= b, by *= b, bz *= b;
		}
	}
	const float row[kFloats] = { ax, bx, cx, float(x), ay, by, cy, item.y, az, bz, cz, float(z),
		float(item.row) + 256.0f * float(item.nation), rises, kind_and_chance(item), float(start) };
	std::copy(row, row + kFloats, out);
}

Ref<ArrayMesh> to_mesh(const Mesh &mesh, bool parts, const Ref<Material> &material) {
	Ref<ArrayMesh> out;
	out.instantiate();
	const int64_t corners = int64_t(mesh.slots.size());
	if (corners == 0) {
		return out;
	}
	PackedVector3Array positions, normals;
	PackedVector2Array uv, uv2;
	PackedColorArray colors;
	positions.resize(corners), normals.resize(corners), uv.resize(corners), uv2.resize(corners), colors.resize(corners);
	for (int64_t i = 0; i < corners; ++i) {
		const std::size_t at = std::size_t(i);
		positions.ptrw()[i] = Vector3(mesh.positions[at * 3], mesh.positions[at * 3 + 1], mesh.positions[at * 3 + 2]);
		normals.ptrw()[i] = Vector3(mesh.normals[at * 3], mesh.normals[at * 3 + 1], mesh.normals[at * 3 + 2]);
		uv.ptrw()[i] = Vector2(mesh.walls[at * 4], mesh.walls[at * 4 + 1]);
		uv2.ptrw()[i] = Vector2(mesh.walls[at * 4 + 2], mesh.walls[at * 4 + 3]);
		colors.ptrw()[i] = Color(float(mesh.slots[at]) / 255.0f, 0.0f, 0.0f);
	}
	PackedInt32Array indices;
	indices.resize(int64_t(mesh.indices.size()));
	std::copy(mesh.indices.begin(), mesh.indices.end(), indices.ptrw());
	Array arrays;
	arrays.resize(godot::Mesh::ARRAY_MAX);
	arrays[godot::Mesh::ARRAY_VERTEX] = positions;
	arrays[godot::Mesh::ARRAY_NORMAL] = normals;
	arrays[godot::Mesh::ARRAY_TEX_UV] = uv;
	arrays[godot::Mesh::ARRAY_TEX_UV2] = uv2;
	arrays[godot::Mesh::ARRAY_COLOR] = colors;
	arrays[godot::Mesh::ARRAY_INDEX] = indices;
	int64_t format = 0;
	if (parts) {
		PackedFloat32Array middle;
		middle.resize(corners * 4);
		std::copy(mesh.parts.begin(), mesh.parts.end(), middle.ptrw());
		arrays[godot::Mesh::ARRAY_CUSTOM0] = middle;
		format = int64_t(godot::Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << godot::Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT;
	}
	out->add_surface_from_arrays(godot::Mesh::PRIMITIVE_TRIANGLES, arrays, TypedArray<Array>(), Dictionary(), BitField<godot::Mesh::ArrayFormat>(format));
	out->surface_set_material(0, material);
	return out;
}

Ref<ArrayMesh> way_to_mesh(const WayMesh &mesh, const Ref<Material> &material) {
	Ref<ArrayMesh> out;
	if (mesh.indices.empty()) {
		return out;
	}
	const int64_t corners = int64_t(mesh.positions.size() / 3);
	PackedVector3Array positions;
	PackedVector2Array uv;
	PackedColorArray colors;
	positions.resize(corners), uv.resize(corners), colors.resize(corners);
	for (int64_t i = 0; i < corners; ++i) {
		const std::size_t at = std::size_t(i);
		positions.ptrw()[i] = Vector3(mesh.positions[at * 3], mesh.positions[at * 3 + 1], mesh.positions[at * 3 + 2]);
		uv.ptrw()[i] = Vector2(mesh.places[at * 2], mesh.places[at * 2 + 1]);
		colors.ptrw()[i] = Color(float(mesh.looks[at * 4]) / 255.0f, float(mesh.looks[at * 4 + 1]) / 255.0f, float(mesh.looks[at * 4 + 2]) / 255.0f, float(mesh.looks[at * 4 + 3]) / 255.0f);
	}
	PackedInt32Array indices;
	indices.resize(int64_t(mesh.indices.size()));
	std::copy(mesh.indices.begin(), mesh.indices.end(), indices.ptrw());
	Array arrays;
	arrays.resize(godot::Mesh::ARRAY_MAX);
	arrays[godot::Mesh::ARRAY_VERTEX] = positions;
	arrays[godot::Mesh::ARRAY_TEX_UV] = uv;
	arrays[godot::Mesh::ARRAY_COLOR] = colors;
	arrays[godot::Mesh::ARRAY_INDEX] = indices;
	out.instantiate();
	out->add_surface_from_arrays(godot::Mesh::PRIMITIVE_TRIANGLES, arrays);
	out->surface_set_material(0, material);
	return out;
}

// A box 2 x 1 x 2 with a roof whose ridge runs along x. UV.y: 1 on the ridge. UV.x: 1 on the roof.
// UV2.x: which side of the roof, -1 or 1.
Ref<ArrayMesh> make_block() {
	PackedVector3Array positions, normals;
	PackedVector2Array uv, uv2;
	PackedInt32Array indices;
	const auto face = [&](const std::vector<Vector3> &p, const std::vector<float> &ridge, bool roof) {
		const int32_t first = int32_t(positions.size());
		const Vector3 n = (p[1] - p[0]).cross(p[2] - p[0]).normalized();
		for (std::size_t i = 0; i < p.size(); ++i) {
			positions.push_back(p[i]);
			normals.push_back(n);
			uv.push_back(Vector2(roof ? 1.0f : 0.0f, ridge[i]));
			uv2.push_back(Vector2(roof ? (p[0].z > 0.0f ? 1.0f : -1.0f) : 0.0f, 0.0f));
		}
		for (int32_t i = 1; i + 1 < int32_t(p.size()); ++i) {
			indices.push_back(first), indices.push_back(first + i + 1), indices.push_back(first + i);
		}
	};
	face({ { -1, 0, 1 }, { 1, 0, 1 }, { 1, 1, 1 }, { -1, 1, 1 } }, { 0, 0, 0, 0 }, false);
	face({ { 1, 0, -1 }, { -1, 0, -1 }, { -1, 1, -1 }, { 1, 1, -1 } }, { 0, 0, 0, 0 }, false);
	face({ { 1, 0, 1 }, { 1, 0, -1 }, { 1, 1, -1 }, { 1, 1, 0 }, { 1, 1, 1 } }, { 0, 0, 0, 1, 0 }, false);
	face({ { -1, 0, -1 }, { -1, 0, 1 }, { -1, 1, 1 }, { -1, 1, 0 }, { -1, 1, -1 } }, { 0, 0, 0, 1, 0 }, false);
	face({ { -1, 1, 1 }, { 1, 1, 1 }, { 1, 1, 0 }, { -1, 1, 0 } }, { 0, 0, 1, 1 }, true);
	face({ { 1, 1, -1 }, { -1, 1, -1 }, { -1, 1, 0 }, { 1, 1, 0 } }, { 0, 0, 1, 1 }, true);
	Array arrays;
	arrays.resize(godot::Mesh::ARRAY_MAX);
	arrays[godot::Mesh::ARRAY_VERTEX] = positions;
	arrays[godot::Mesh::ARRAY_NORMAL] = normals;
	arrays[godot::Mesh::ARRAY_TEX_UV] = uv;
	arrays[godot::Mesh::ARRAY_TEX_UV2] = uv2;
	arrays[godot::Mesh::ARRAY_INDEX] = indices;
	Ref<ArrayMesh> out;
	out.instantiate();
	out->add_surface_from_arrays(godot::Mesh::PRIMITIVE_TRIANGLES, arrays);
	return out;
}

const Mesh &layer_of(const Shape &shape, bool middle) { return middle && !shape.far.indices.empty() ? shape.far : shape.near; }
} // namespace

void UnpStructureView::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_surface", "surface"), &UnpStructureView::set_surface);
	ClassDB::bind_method(D_METHOD("set_material", "layer", "material"), &UnpStructureView::set_material);
	ClassDB::bind_method(D_METHOD("make_mesh", "kind", "ruin", "layer"), &UnpStructureView::make_mesh);
	ClassDB::bind_method(D_METHOD("update_view", "camera", "origin_x", "origin_z", "above_ground", "scale", "budget_ms"), &UnpStructureView::update_view);
	ClassDB::bind_method(D_METHOD("set_states", "ids", "conditions", "since"), &UnpStructureView::set_states);
	ClassDB::bind_method(D_METHOD("clear_states"), &UnpStructureView::clear_states);
	ClassDB::bind_method(D_METHOD("get_missing_count", "distance"), &UnpStructureView::get_missing_count);
	ClassDB::bind_method(D_METHOD("get_counts"), &UnpStructureView::get_counts);
	ClassDB::bind_static_method("UnpStructureView", D_METHOD("get_reaches"), &UnpStructureView::get_reaches);
	ClassDB::bind_static_method("UnpStructureView", D_METHOD("get_kinds"), &UnpStructureView::get_kinds);
	ClassDB::bind_static_method("UnpStructureView", D_METHOD("get_times", "kind"), &UnpStructureView::get_times);
	ClassDB::bind_static_method("UnpStructureView", D_METHOD("make_solids_mesh", "kind", "ruin"), &UnpStructureView::make_solids_mesh);
	ClassDB::bind_static_method("UnpStructureView", D_METHOD("get_palette"), &UnpStructureView::get_palette);
}

UnpStructureView::UnpStructureView() :
		m_meshes(std::size_t(kModels)), m_drawn(std::size_t(kModels) * kSlices), m_states(std::make_shared<const States>()) {}
UnpStructureView::~UnpStructureView() { clear(); }

void UnpStructureView::_notification(int what) {
	if (what == NOTIFICATION_EXIT_WORLD) {
		clear();
	} else if (what == NOTIFICATION_VISIBILITY_CHANGED && is_inside_tree()) {
		RenderingServer *rs = RenderingServer::get_singleton();
		const bool visible = is_visible_in_tree();
		for (const auto &entry : m_cells) {
			for (const RID &rid : { entry.second.block_instance, entry.second.way_instance, entry.second.way_far_instance, entry.second.wire_instance }) {
				if (rid.is_valid()) {
					rs->instance_set_visible(rid, visible);
				}
			}
		}
		for (const Drawn &drawn : m_drawn) {
			if (drawn.instance.is_valid()) {
				rs->instance_set_visible(drawn.instance, visible);
			}
		}
	}
}

void UnpStructureView::free_cell(Cell &cell) {
	RenderingServer *rs = RenderingServer::get_singleton();
	for (RID *rid : { &cell.block_instance, &cell.way_instance, &cell.way_far_instance, &cell.wire_instance }) {
		if (rs != nullptr && rid->is_valid()) {
			rs->free_rid(*rid);
		}
		*rid = RID();
	}
}

void UnpStructureView::clear() {
	m_gatherer.reset();
	RenderingServer *rs = RenderingServer::get_singleton();
	for (auto &entry : m_cells) {
		free_cell(entry.second);
	}
	for (Cell &cell : m_old) {
		free_cell(cell);
	}
	for (Drawn &drawn : m_drawn) {
		if (rs != nullptr && drawn.instance.is_valid()) {
			rs->free_rid(drawn.instance);
		}
		drawn = Drawn{};
	}
	m_old.clear();
	m_cells.clear();
	m_streamer.reset();
	m_stale = true;
	m_waiting = false;
}

void UnpStructureView::set_surface(const Ref<UnpWorldSurface> &surface) {
	ERR_FAIL_COND_MSG(surface.is_null() || !surface->is_created(), "set_surface: the surface isn't created.");
	ERR_FAIL_COND_MSG(!is_inside_tree(), "set_surface: add the node to the scene first.");
	clear();
	m_surface = surface;
	m_gatherer = std::make_unique<BuildQueue<int, IntHash, Gathered>>(1, [this](int key) { return gather(key); });
	m_streamer = std::make_unique<StructureStreamer>(surface->surface(), 2);
}

void UnpStructureView::set_material(const StringName &layer, const Ref<Material> &material) {
	const String name = layer;
	Ref<Material> *to = name == "near" ? &m_near_material : name == "middle" ? &m_middle_material : name == "block" ? &m_block_material : name == "way" ? &m_way_material : name == "way_far" ? &m_way_far_material : name == "wire" ? &m_wire_material : nullptr;
	ERR_FAIL_COND_MSG(to == nullptr, "set_material: no layer of that name.");
	*to = material;
}

Ref<ArrayMesh> UnpStructureView::make_mesh(int kind, bool ruin, int layer) const {
	ERR_FAIL_INDEX_V(kind, kKinds, Ref<ArrayMesh>());
	const Model &m = model(Kind(kind));
	return to_mesh(layer_of(ruin ? m.ruin : m.whole, layer == 1), true, layer == 1 ? m_middle_material : m_near_material);
}

const Ref<ArrayMesh> &UnpStructureView::mesh_of(int number) {
	Ref<ArrayMesh> &mesh = m_meshes[std::size_t(number)];
	if (mesh.is_null()) {
		const Model &m = model(Kind(number / 4));
		const Shape &shape = number & 2 ? m.ruin : m.whole;
		const bool middle = (number & 1) != 0;
		mesh = to_mesh(layer_of(shape, middle), !middle, middle ? m_middle_material : m_near_material);
	}
	return mesh;
}

PackedVector4Array UnpStructureView::get_reaches() {
	PackedVector4Array out;
	for (int k = 0; k < kKinds; ++k) {
		const Reach r = reach_of(Kind(k));
		out.push_back(Vector4(r.near, r.middle, r.reach, model(Kind(k)).size));
	}
	return out;
}

Array UnpStructureView::get_kinds() {
	Array out;
	for (int k = 0; k < kKinds; ++k) {
		const Info &i = info(Kind(k));
		Dictionary d;
		d["name"] = String(i.name);
		d["strength"] = int(i.strength);
		d["traits"] = int(i.traits);
		const V3 &lo = model(Kind(k)).whole.lo, &hi = model(Kind(k)).whole.hi;
		d["box"] = AABB(Vector3(lo.x, lo.y, lo.z), Vector3(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z));
		d["size"] = Vector3(i.width, model(Kind(k)).whole.hi.y, i.depth);
		d["triangles"] = Vector4i(model(Kind(k)).whole.near.triangles(), layer_of(model(Kind(k)).whole, true).triangles(), model(Kind(k)).ruin.near.triangles(), layer_of(model(Kind(k)).ruin, true).triangles());
		out.push_back(d);
	}
	return out;
}

Vector2 UnpStructureView::get_times(int kind) {
	ERR_FAIL_INDEX_V(kind, kKinds, Vector2());
	const float size = model(Kind(kind)).size;
	return Vector2(rise_time(size), fall_time(size));
}

// Every three corners with all others behind them are a piece of the outside. Slow, but there are only a few.
Ref<ArrayMesh> UnpStructureView::make_solids_mesh(int kind, bool ruin) {
	ERR_FAIL_INDEX_V(kind, kKinds, Ref<ArrayMesh>());
	const Model &m = model(Kind(kind));
	PackedVector3Array positions, normals;
	for (const Solid &solid : (ruin ? m.ruin : m.whole).solids) {
		const std::vector<V3> p = solid.corners();
		for (std::size_t a = 0; a < p.size(); ++a) {
			for (std::size_t b = a + 1; b < p.size(); ++b) {
				for (std::size_t c = b + 1; c < p.size(); ++c) {
					const V3 n = cross(p[b] - p[a], p[c] - p[a]);
					const float size = std::sqrt(dot(n, n));
					if (size < 1e-6f) {
						continue;
					}
					bool before = false, behind = false;
					for (const V3 &q : p) {
						const float off = dot(n, q - p[a]) / size;
						before = before || off > 1e-3f, behind = behind || off < -1e-3f;
					}
					if (before && behind) {
						continue;
					}
					const float way = before ? -1.0f : 1.0f;
					for (const std::size_t k : { a, before ? b : c, before ? c : b }) { // Godot's front faces are clockwise
						positions.push_back(Vector3(p[k].x, p[k].y, p[k].z));
						normals.push_back(Vector3(n.x, n.y, n.z) * (way / size));
					}
				}
			}
		}
	}
	Ref<ArrayMesh> out;
	if (positions.is_empty()) {
		return out;
	}
	Array arrays;
	arrays.resize(godot::Mesh::ARRAY_MAX);
	arrays[godot::Mesh::ARRAY_VERTEX] = positions;
	arrays[godot::Mesh::ARRAY_NORMAL] = normals;
	out.instantiate();
	out->add_surface_from_arrays(godot::Mesh::PRIMITIVE_TRIANGLES, arrays);
	return out;
}

Ref<Image> UnpStructureView::get_palette() {
	const std::vector<std::uint8_t> rgba = palette_rgba();
	PackedByteArray bytes;
	bytes.resize(int64_t(rgba.size()));
	std::copy(rgba.begin(), rgba.end(), bytes.ptrw());
	return Image::create_from_data(int(Slot::Count), kPaletteRows, false, Image::FORMAT_RGBA8, bytes);
}

RID UnpStructureView::add_instance(const RID &base, bool shadows) const {
	RenderingServer *rs = RenderingServer::get_singleton();
	const RID out = rs->instance_create2(base, get_world_3d()->get_scenario());
	rs->instance_geometry_set_cast_shadows_setting(out, shadows ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
	rs->instance_geometry_set_flag(out, RenderingServer::INSTANCE_FLAG_USE_BAKED_LIGHT, false);
	rs->instance_set_visible(out, is_visible_in_tree());
	return out;
}

Condition UnpStructureView::condition(const CellItem &item, double &since) const {
	const auto found = m_states->find(item.id);
	since = found != m_states->end() ? found->second.since : 0.0;
	return found != m_states->end() ? found->second.condition : at_first(item.prepared);
}

// The blocks of a square, those drawn furthest first. Ones that are going up or down show what they will be.
void UnpStructureView::fill_blocks(Cell &cell) {
	std::vector<float> floats;
	cell.block_reach.clear();
	for (const CellItem &item : cell.data->items) {
		const Reach reach = reach_of(item.kind);
		if (reach.reach <= reach.middle) {
			break; // the rest are smaller still
		}
		double since;
		const Condition now = condition(item, since);
		if (now == Condition::Gone) {
			continue;
		}
		const Model &m = model(item.kind);
		for (const Block &b : now == Condition::Whole || now == Condition::Rising ? m.whole_blocks : m.ruin_blocks) {
			CellItem one = item;
			if (b.along_z) { // its own x becomes z
				one.sin = item.cos, one.cos = -item.sin;
			}
			const float half_x = b.along_z ? b.half_z : b.half_x, half_z = b.along_z ? b.half_x : b.half_z;
			const std::size_t at = floats.size();
			floats.resize(at + kFloats);
			write(one, double(item.x + b.x * item.cos + b.z * item.sin), double(item.z - b.x * item.sin + b.z * item.cos), b.ridge - b.eaves, cell.made, &floats[at]);
			float *out = &floats[at];
			for (const int r : { 0, 4, 8 }) {
				out[r] *= half_x, out[r + 1] *= b.eaves, out[r + 2] *= half_z;
			}
			out[12] = float(item.row) + 128.0f * float(int(b.wall)) + 2048.0f * float(int(b.roof));
			cell.block_reach.push_back(reach.reach);
		}
	}
	const int count = int(cell.block_reach.size());
	if (count == 0 && cell.blocks.is_null()) {
		return;
	}
	if (cell.blocks.is_null()) {
		cell.blocks.instantiate();
		cell.blocks->set_transform_format(MultiMesh::TRANSFORM_3D);
		cell.blocks->set_use_custom_data(true);
		cell.blocks->set_mesh(m_block_mesh);
		cell.block_instance = add_instance(cell.blocks->get_rid(), false);
	}
	if (cell.blocks->get_instance_count() != count) {
		cell.blocks->set_instance_count(count);
	}
	if (count > 0) {
		PackedFloat32Array buffer;
		buffer.resize(int64_t(floats.size()));
		std::copy(floats.begin(), floats.end(), buffer.ptrw());
		cell.blocks->set_buffer(buffer);
	}
	cell.shown = -1;
}

// From each pole to the next, hanging a little. None to or from one that has fallen.
void UnpStructureView::make_wires(Cell &cell) {
	RenderingServer *rs = RenderingServer::get_singleton();
	if (cell.wire_instance.is_valid()) {
		rs->free_rid(cell.wire_instance);
		cell.wire_instance = RID();
		cell.wire_mesh.unref();
	}
	PackedVector3Array positions, ways;
	PackedVector2Array uv;
	PackedInt32Array indices;
	for (const CellItem &item : cell.data->items) {
		if (item.wired == 0) {
			continue;
		}
		double since;
		const auto other = m_states->find(item.wired);
		if (condition(item, since) != Condition::Whole || (other != m_states->end() && other->second.condition != Condition::Whole)) {
			continue;
		}
		const Vector3 from(item.x, item.y, item.z), to(item.wire_x, item.wire_y, item.wire_z);
		Vector3 way = to - from;
		const float length = way.length();
		const Vector3 side = Vector3(-way.z, 0.0f, way.x).normalized();
		for (const float height : { 7.8f, 8.7f }) {
			for (const float out : { -1.0f, 1.0f }) {
				constexpr int kPieces = 6;
				for (int i = 0; i <= kPieces; ++i) {
					const float t = float(i) / kPieces;
					const float sag = length * 0.03f * 4.0f * t * (1.0f - t);
					for (const float edge : { -1.0f, 1.0f }) {
						positions.push_back(from + way * t + side * out + Vector3(0.0f, height - sag, 0.0f));
						ways.push_back(way.normalized());
						uv.push_back(Vector2(edge, t));
					}
					if (i > 0) {
						const int32_t k = int32_t(positions.size()) - 4;
						for (const int32_t j : { 0, 1, 2, 1, 3, 2 }) {
							indices.push_back(k + j);
						}
					}
				}
			}
		}
	}
	if (indices.is_empty()) {
		return;
	}
	Array arrays;
	arrays.resize(godot::Mesh::ARRAY_MAX);
	arrays[godot::Mesh::ARRAY_VERTEX] = positions;
	arrays[godot::Mesh::ARRAY_NORMAL] = ways;
	arrays[godot::Mesh::ARRAY_TEX_UV] = uv;
	arrays[godot::Mesh::ARRAY_INDEX] = indices;
	cell.wire_mesh.instantiate();
	cell.wire_mesh->add_surface_from_arrays(godot::Mesh::PRIMITIVE_TRIANGLES, arrays);
	cell.wire_mesh->surface_set_material(0, m_wire_material);
	cell.wire_instance = add_instance(cell.wire_mesh->get_rid(), false);
}

void UnpStructureView::upload(StructureCell &&data, double now) {
	Cell &cell = m_cells[data.key];
	free_cell(cell);
	cell = Cell{};
	cell.made = now;
	cell.data = std::make_shared<const StructureCell>(std::move(data));
	fill_blocks(cell);
	cell.way_mesh = way_to_mesh(cell.data->near, m_way_material);
	cell.way_far_mesh = way_to_mesh(cell.data->far, m_way_far_material);
	if (cell.way_mesh.is_valid()) {
		cell.way_instance = add_instance(cell.way_mesh->get_rid(), false);
	}
	if (cell.way_far_mesh.is_valid()) {
		cell.way_far_instance = add_instance(cell.way_far_mesh->get_rid(), false);
	}
	make_wires(cell);
	place(cell);
	m_stale = m_stale || !cell.data->items.empty();
}

void UnpStructureView::place(const Cell &cell) const {
	constexpr int64_t kSide = StructureCell::kSide;
	const double x0 = double(cell.data->key.x * kSide - m_origin_x), z0 = double(cell.data->key.z * kSide - m_origin_z);
	RenderingServer *rs = RenderingServer::get_singleton();
	// The shaders bend them around the planet: the box goes where they end up.
	const unp::Vec3d middle = unp::Chart{}.position({ x0 + kSide * 0.5, 0.0, z0 + kSide * 0.5 });
	constexpr float kOver = 60.0f;
	const AABB box(Vector3(-kOver, float(middle.y) + cell.data->lowest - 12.0f, -kOver), Vector3(kSide + 2.0f * kOver, cell.data->highest - cell.data->lowest + 30.0f, kSide + 2.0f * kOver));
	for (const RID &rid : { cell.block_instance, cell.way_instance, cell.way_far_instance, cell.wire_instance }) {
		if (rid.is_valid()) {
			rs->instance_set_transform(rid, Transform3D(Basis(), Vector3(float(x0), 0.0f, float(z0))));
			rs->instance_set_custom_aabb(rid, box);
		}
	}
}

// On the worker thread.
UnpStructureView::Gathered UnpStructureView::gather(int key) {
	Job job;
	{
		const std::lock_guard<std::mutex> lock(m_job_mutex);
		job = m_job;
	}
	Gathered out;
	out.key = key;
	out.x = job.x, out.z = job.z;
	out.origin_x = job.origin_x, out.origin_z = job.origin_z;
	std::vector<List> lists(std::size_t(kModels) * kSlices);
	struct Far {
		float near, middle, size, around;
	};
	Far far[kKinds];
	for (int k = 0; k < kKinds; ++k) {
		const Reach r = reach_of(Kind(k));
		const Model &m = model(Kind(k));
		const V3 &lo = m.whole.lo, &hi = m.whole.hi;
		const float side = std::max({ -lo.x, hi.x, -lo.z, hi.z });
		far[k] = { r.near * float(job.scale), r.middle * float(job.scale), m.size, side * 1.4143f + 6.0f };
	}
	constexpr double kTurn = 6.283185307179586;
	for (const auto &[cell, made] : job.cells) {
		const double x0 = double(cell->key.x) * StructureCell::kSide, z0 = double(cell->key.z) * StructureCell::kSide;
		for (const CellItem &item : cell->items) {
			const double x = x0 + double(item.x), z = z0 + double(item.z);
			const double away = std::sqrt((x - job.x) * (x - job.x) + (z - job.z) * (z - job.z));
			const Far &how = far[int(item.kind)];
			if (away > double(how.middle) + kRegather * 2.0) {
				continue;
			}
			Condition now = at_first(item.prepared);
			double since = 0.0;
			if (const auto found = job.states->find(item.id); found != job.states->end()) {
				now = found->second.condition, since = found->second.since;
			}
			const int slice = away < double(how.around) + kRegather * 2.0 ? kSlices - 1 : std::min(kSlices - 2, int((std::atan2(z - job.z, x - job.x) / kTurn + 0.5) * (kSlices - 1)));
			const auto add = [&](bool ruin, float rises, double start) {
				const Model &m = model(item.kind);
				const Shape &shape = ruin ? m.ruin : m.whole;
				if (shape.near.indices.empty()) {
					return;
				}
				for (const int middle : { 0, 1 }) {
					// While it changes its parts are seen from further away.
					if (middle == 0 && away > double(rises != 0.0f ? std::max(how.near, std::min(how.middle, 260.0f)) : how.near) + kRegather * 2.0) {
						continue;
					}
					List &list = lists[std::size_t((int(item.kind) * 4 + (ruin ? 2 : 0) + middle) * kSlices + slice)];
					list.items.resize(list.items.size() + kFloats);
					const float px = float(x - double(job.origin_x)), pz = float(z - double(job.origin_z));
					write(item, px, pz, rises, start, list.items.data() + list.items.size() - kFloats);
					list.low[0] = std::min(list.low[0], px - how.around), list.high[0] = std::max(list.high[0], px + how.around);
					list.low[2] = std::min(list.low[2], pz - how.around), list.high[2] = std::max(list.high[2], pz + how.around);
					list.low[1] = std::min(list.low[1], item.y), list.high[1] = std::max(list.high[1], item.y + shape.hi.y);
				}
			};
			switch (now) {
				case Condition::Gone: break;
				case Condition::Whole: add(false, 0.0f, std::max(made, since)); break;
				case Condition::Fallen: add(true, 0.0f, std::max(made, since)); break;
				case Condition::Rising: {
					const double end = since + double(rise_time(how.size));
					out.busy_until = std::max(out.busy_until, end);
					add(false, job.now < end ? float(since) : 0.0f, 0.0);
					break;
				}
				case Condition::Falling: {
					const double end = since + double(fall_time(how.size));
					out.busy_until = std::max(out.busy_until, end);
					if (job.now < end) {
						add(false, -float(since), 0.0);
					}
					add(true, 0.0f, since + double(fall_time(how.size)) * 0.35);
					break;
				}
			}
		}
	}
	for (std::size_t i = 0; i < lists.size(); ++i) {
		if (!lists[i].items.empty()) {
			out.lists.push_back({ int(i), std::move(lists[i]) });
		}
	}
	return out;
}

void UnpStructureView::show(Gathered &&gathered) {
	RenderingServer *rs = RenderingServer::get_singleton();
	const unp::Vec3d middle = unp::Chart{}.position({ gathered.x - double(gathered.origin_x), 0.0, gathered.z - double(gathered.origin_z) });
	std::size_t at = 0;
	for (std::size_t i = 0; i < m_drawn.size(); ++i) {
		Drawn &drawn = m_drawn[i];
		const bool any = at < gathered.lists.size() && gathered.lists[at].first == int(i);
		if (!any) {
			if (drawn.count > 0) {
				drawn.count = 0;
				drawn.multimesh->set_visible_instance_count(0);
			}
			continue;
		}
		const List &list = gathered.lists[at++].second;
		const int count = int(list.items.size()) / kFloats;
		if (drawn.multimesh.is_null()) {
			drawn.multimesh.instantiate();
			drawn.multimesh->set_transform_format(MultiMesh::TRANSFORM_3D);
			drawn.multimesh->set_use_custom_data(true);
			drawn.multimesh->set_mesh(mesh_of(int(i) / kSlices));
			// The simple shape throws the shadow of both.
			drawn.instance = add_instance(drawn.multimesh->get_rid(), (int(i) / kSlices & 1) != 0);
		}
		if (drawn.multimesh->get_instance_count() < count) {
			drawn.multimesh->set_instance_count(count + count / 2 + 4);
		}
		PackedFloat32Array buffer;
		buffer.resize(int64_t(drawn.multimesh->get_instance_count()) * kFloats);
		buffer.fill(0.0f);
		std::copy(list.items.begin(), list.items.end(), buffer.ptrw());
		drawn.multimesh->set_buffer(buffer);
		rs->instance_set_custom_aabb(drawn.instance, AABB(Vector3(list.low[0], float(middle.y) + list.low[1] - 16.0f, list.low[2]),
				Vector3(list.high[0] - list.low[0], list.high[1] - list.low[1] + 28.0f, list.high[2] - list.low[2])));
		drawn.multimesh->set_visible_instance_count(count);
		drawn.count = count;
	}
	m_busy_until = gathered.busy_until;
}

void UnpStructureView::set_states(const PackedInt64Array &ids, const PackedByteArray &conditions, const PackedFloat64Array &since) {
	ERR_FAIL_COND(ids.size() != conditions.size() || ids.size() != since.size());
	if (ids.is_empty()) {
		return;
	}
	auto states = std::make_shared<States>(*m_states);
	for (int64_t i = 0; i < ids.size(); ++i) {
		if (conditions[i] > int(Condition::Gone)) {
			states->erase(StructureId(ids[i]));
			continue;
		}
		(*states)[StructureId(ids[i])] = { Condition(std::min<int>(conditions[i], int(Condition::Gone))), since[i] };
	}
	m_states = std::move(states);
	m_stale = true;
	// The squares they stand in, wherever those are drawn.
	for (auto &entry : m_cells) {
		Cell &cell = entry.second;
		bool blocks = false, wires = false;
		for (const CellItem &item : cell.data->items) {
			for (int64_t i = 0; i < ids.size(); ++i) {
				if (StructureId(ids[i]) == item.id || StructureId(ids[i]) == item.wired) {
					wires = wires || item.kind == Kind::PowerPole;
					blocks = blocks || item.kind != Kind::PowerPole;
				}
			}
		}
		if (blocks) {
			fill_blocks(cell);
		}
		if (wires) {
			make_wires(cell);
		}
		if (blocks || wires) {
			place(cell);
		}
	}
}

void UnpStructureView::clear_states() {
	m_states = std::make_shared<const States>();
	for (auto &entry : m_cells) {
		fill_blocks(entry.second);
		make_wires(entry.second);
		place(entry.second);
	}
	m_stale = true;
}

Dictionary UnpStructureView::get_counts() const {
	int near = 0, middle = 0, blocks = 0, calls = 0;
	for (std::size_t i = 0; i < m_drawn.size(); ++i) {
		((i / kSlices) & 1 ? middle : near) += m_drawn[i].count;
		calls += m_drawn[i].count > 0;
	}
	for (const auto &entry : m_cells) {
		blocks += std::max(0, entry.second.shown);
	}
	Dictionary out;
	out["near"] = near;
	out["middle"] = middle;
	out["blocks"] = blocks;
	out["lists"] = calls;
	out["squares"] = int(m_cells.size());
	return out;
}

void UnpStructureView::update_view(const Vector3 &camera, int64_t origin_x, int64_t origin_z, float above_ground, float scale, float budget_ms) {
	if (!m_streamer || !is_inside_tree()) {
		return;
	}
	if (m_block_mesh.is_null()) {
		m_block_mesh = make_block();
		m_block_mesh->surface_set_material(0, m_block_material);
	}
	static const float furthest = [] {
		float most = 0.0f;
		for (int k = 0; k < kKinds; ++k) {
			most = std::max(most, reach_of(Kind(k)).reach);
		}
		return most;
	}();
	const unp::Place below = unp::Chart{ double(origin_x), double(origin_z) }.place({ double(camera.x), double(camera.y), double(camera.z) });
	const double x = below.x, z = below.z, up = std::max(0.0f, above_ground);
	const double reach = double(furthest) * std::min(1.0f, scale);
	m_streamer->update(x, z, up < reach ? std::sqrt(reach * reach - up * up) : 0.0);
	const auto start = std::chrono::steady_clock::now();
	const auto in_time = [&] { return std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - start).count() < budget_ms; };
	const double now = seconds();
	StructureCell data;
	while (m_streamer->take(data)) {
		upload(std::move(data), now);
		if (!in_time()) {
			break;
		}
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	std::size_t least = std::max<std::size_t>(2, m_old.size() / 16);
	while (!m_old.empty() && (least > 0 || in_time())) {
		free_cell(m_old.back());
		m_old.pop_back();
		least -= least > 0 ? 1 : 0;
	}
	for (const ScatterKey &key : m_streamer->expired()) {
		const auto found = m_cells.find(key);
		if (found != m_cells.end()) {
			for (const RID &rid : { found->second.block_instance, found->second.way_instance, found->second.way_far_instance, found->second.wire_instance }) {
				if (rid.is_valid()) {
					rs->instance_set_layer_mask(rid, 0);
				}
			}
			m_old.push_back(std::move(found->second));
			m_cells.erase(found);
		}
	}
	const bool moved_origin = origin_x != m_origin_x || origin_z != m_origin_z;
	if (moved_origin) {
		m_origin_x = origin_x, m_origin_z = origin_z;
		m_stale = true;
		for (const auto &entry : m_cells) {
			place(entry.second);
		}
	}
	for (auto &entry : m_cells) {
		Cell &cell = entry.second;
		constexpr double kSide = StructureCell::kSide;
		const double dx = std::max({ entry.first.x * kSide - x, x - (entry.first.x + 1) * kSide, 0.0 });
		const double dz = std::max({ entry.first.z * kSide - z, z - (entry.first.z + 1) * kSide, 0.0 });
		const double away = std::sqrt(dx * dx + dz * dz + up * up) / double(scale);
		int shown = 0;
		if (cell.block_instance.is_valid()) {
			shown = int(std::partition_point(cell.block_reach.begin(), cell.block_reach.end(), [&](float r) { return double(r) > away; }) - cell.block_reach.begin());
			if (shown != cell.shown) {
				cell.blocks->set_visible_instance_count(shown);
			}
		}
		// Bits: which of its streets and wires may be seen.
		const auto show_if = [&](const RID &rid, bool on) {
			if (rid.is_valid()) {
				rs->instance_set_layer_mask(rid, on ? 1 : 0);
			}
		};
		if (shown != cell.shown || cell.way_instance.is_valid() || cell.way_far_instance.is_valid()) {
			show_if(cell.way_instance, away * double(scale) < double(kWaysNear));
			show_if(cell.wire_instance, away < double(kWires));
		}
		cell.shown = shown;
	}
	// The models around. Asked for again at once if something changed while they were being collected.
	Gathered gathered;
	while (m_gatherer->take(gathered)) {
		m_waiting = false;
		if (gathered.origin_x == m_origin_x && gathered.origin_z == m_origin_z) {
			show(std::move(gathered));
		}
	}
	if (m_busy_until > 0.0 && now > m_busy_until) { // it stands, or lies
		m_busy_until = 0.0;
		m_stale = true;
	}
	if (!m_waiting && (m_stale || double(scale) != m_gathered_scale || std::fabs(x - m_gathered_x) + std::fabs(z - m_gathered_z) > kRegather)) {
		Job job;
		job.x = x, job.z = z, job.scale = double(scale), job.now = now;
		job.origin_x = m_origin_x, job.origin_z = m_origin_z;
		job.states = m_states;
		const double wide = up < 900.0 * double(scale) ? 820.0 * double(scale) : 0.0;
		for (const auto &entry : m_cells) {
			constexpr double kSide = StructureCell::kSide;
			const double dx = std::max({ entry.first.x * kSide - x, x - (entry.first.x + 1) * kSide, 0.0 });
			const double dz = std::max({ entry.first.z * kSide - z, z - (entry.first.z + 1) * kSide, 0.0 });
			if (dx * dx + dz * dz < wide * wide && !entry.second.data->items.empty()) {
				job.cells.push_back({ entry.second.data, entry.second.made });
			}
		}
		{
			const std::lock_guard<std::mutex> lock(m_job_mutex);
			m_job = std::move(job);
		}
		m_gathered_x = x, m_gathered_z = z, m_gathered_scale = double(scale);
		m_stale = false;
		m_waiting = true;
		m_gatherer->request({ ++m_asked });
		if (moved_origin) { // what is drawn lies in the wrong place until it comes: wait for it, a millisecond or two
			while (!m_gatherer->take(gathered) || gathered.key != m_asked) {
				std::this_thread::yield();
			}
			m_waiting = false;
			show(std::move(gathered));
		}
	}
}

} // namespace unp::gdext
