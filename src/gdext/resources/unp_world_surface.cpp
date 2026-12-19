#include "gdext/resources/unp_world_surface.h"

#include "core/worldgen/clouds.h"
#include "core/worldgen/forest.h"
#include "core/worldgen/net.h"

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace unp::gdext {

void UnpWorldSurface::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "map"), &UnpWorldSurface::create);
	ClassDB::bind_method(D_METHOD("is_created"), &UnpWorldSurface::is_created);
	ClassDB::bind_method(D_METHOD("get_height", "x", "z"), &UnpWorldSurface::get_height);
	ClassDB::bind_method(D_METHOD("get_materials", "x", "z"), &UnpWorldSurface::get_materials);
	ClassDB::bind_method(D_METHOD("get_lakes"), &UnpWorldSurface::get_lakes);
	ClassDB::bind_method(D_METHOD("get_rivers"), &UnpWorldSurface::get_rivers);
	ClassDB::bind_method(D_METHOD("get_river_course", "river"), &UnpWorldSurface::get_river_course);
	ClassDB::bind_method(D_METHOD("get_falls", "x", "z", "radius"), &UnpWorldSurface::get_falls);
	ClassDB::bind_method(D_METHOD("get_cave_roofs", "x", "z", "radius"), &UnpWorldSurface::get_cave_roofs);
	ClassDB::bind_method(D_METHOD("get_wetness", "x", "z"), &UnpWorldSurface::get_wetness);
	ClassDB::bind_method(D_METHOD("make_water", "x", "z", "side", "step", "narrowest"), &UnpWorldSurface::make_water);
	ClassDB::bind_method(D_METHOD("get_volcanoes"), &UnpWorldSurface::get_volcanoes);
	ClassDB::bind_method(D_METHOD("get_trees", "x", "z", "radius"), &UnpWorldSurface::get_trees);
	ClassDB::bind_method(D_METHOD("get_forest_cover", "x", "z"), &UnpWorldSurface::get_forest_cover);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_leaf_picture", "which", "side"), &UnpWorldSurface::make_leaf_picture);
	ClassDB::bind_method(D_METHOD("make_depths", "x", "z", "step", "resolution"), &UnpWorldSurface::make_depths);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_cloud_cover", "seed", "resolution"), &UnpWorldSurface::make_cloud_cover);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_cloud_billows", "seed", "resolution"), &UnpWorldSurface::make_cloud_billows);
}

bool UnpWorldSurface::create(const Ref<UnpWorldMap> &map) {
	ERR_FAIL_COND_V_MSG(map.is_null() || !map->is_generated(), false, "UnpWorldSurface.create: map not generated.");
	m_surface = std::make_shared<const unp::worldgen::WorldSurface>(map->world_map());
	m_tree_blocks.clear();
	return true;
}

double UnpWorldSurface::get_height(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, 0.0, "UnpWorldSurface: call create() first.");
	return double(m_surface->height(x, z));
}

Array UnpWorldSurface::get_volcanoes() const {
	ERR_FAIL_COND_V_MSG(!m_surface, Array(), "UnpWorldSurface: call create() first.");
	Array out;
	for (const unp::worldgen::Volcano &v : m_surface->volcanoes()) {
		Dictionary d;
		d["x"] = v.x;
		d["z"] = v.z;
		d["rim"] = m_surface->sample(v.x + v.crater, v.z).height;
		d["floor"] = m_surface->sample(v.x, v.z).height;
		d["crater"] = v.crater;
		d["radius"] = v.radius;
		d["kind"] = v.kind == unp::worldgen::Volcano::kStrato ? "strato" : v.kind == unp::worldgen::Volcano::kShield ? "shield" : "cinder";
		out.push_back(d);
	}
	return out;
}

Array UnpWorldSurface::get_lakes() const {
	ERR_FAIL_COND_V_MSG(!m_surface, Array(), "UnpWorldSurface: call create() first.");
	Array out;
	for (const unp::worldgen::Lake &lake : m_surface->waters().lakes()) {
		Dictionary d;
		d["x"] = lake.x;
		d["z"] = lake.z;
		d["radius"] = lake.radius;
		d["level"] = lake.level;
		d["depth"] = lake.depth;
		d["kind"] = lake.kind == unp::worldgen::Lake::kFrozen ? "frozen" : lake.kind == unp::worldgen::Lake::kOasis ? "oasis" : "clear";
		out.push_back(d);
	}
	return out;
}

PackedFloat64Array UnpWorldSurface::get_rivers() const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const unp::worldgen::Waters &waters = m_surface->waters();
	for (const unp::worldgen::River &river : waters.rivers()) {
		const unp::worldgen::RiverNode *nodes = waters.nodes(river);
		const unp::worldgen::RiverNode &a = nodes[0];
		const unp::worldgen::RiverNode &b = nodes[1];
		const double length = std::max(std::sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z)), 1.0);
		for (const double v : { a.x, a.z, double(a.level), double(river.from), double(a.level - b.level) / length, river.arctic ? 1.0 : 0.0 }) {
			out.push_back(v);
		}
	}
	return out;
}

PackedFloat64Array UnpWorldSurface::get_river_course(int64_t river) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	ERR_FAIL_INDEX_V(river, int64_t(m_surface->waters().rivers().size()), out);
	for (const unp::worldgen::Course::Point &p : m_surface->waters().course(std::size_t(river)).points) {
		for (const double v : { p.x, p.z, double(p.level), double(p.half) }) {
			out.push_back(v);
		}
	}
	return out;
}

PackedFloat64Array UnpWorldSurface::get_falls(double x, double z, double radius) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const double ax = x;
	const double az = z;
	const bool turned = unp::worldgen::wrap_place(x, z, m_surface->size());
	for (const unp::worldgen::Course::Fall &fall : m_surface->waters().falls_near(x, z, std::clamp(radius, 0.0, 20000.0))) {
		const double way = turned ? -1.0 : 1.0;
		for (const double v : { ax + (fall.x - x) * way, az + (fall.z - z) * way, double(fall.top), double(fall.bottom), double(fall.half), double(fall.way_x) * way, double(fall.way_z) * way }) {
			out.push_back(v);
		}
	}
	return out;
}

Array UnpWorldSurface::get_cave_roofs(double x, double z, double radius) const {
	Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const double ax = x;
	const double az = z;
	const double way = unp::worldgen::wrap_place(x, z, m_surface->size()) ? -1.0 : 1.0;
	radius = std::clamp(radius, 0.0, 5000.0);
	for (const unp::worldgen::SeaCave &cave : m_surface->reefs_near(x, z, radius)) {
		const unp::worldgen::SeaFloor::Roof roof = unp::worldgen::SeaFloor::roof(cave);
		const auto points = [way](const std::vector<float> &from) {
			PackedVector3Array to;
			to.resize(int64_t(from.size() / 3));
			for (std::size_t i = 0; i < from.size() / 3; ++i) {
				to[int64_t(i)] = Vector3(from[i * 3] * float(way), from[i * 3 + 1], from[i * 3 + 2] * float(way));
			}
			return to;
		};
		Dictionary d;
		d["x"] = ax + (cave.x - x) * way;
		d["z"] = az + (cave.z - z) * way;
		d["radius"] = cave.radius;
		d["way"] = Vector2(cave.way_x * float(way), cave.way_z * float(way));
		d["base"] = cave.base;
		d["room"] = cave.room;
		d["triangles"] = points(roof.triangles);
		d["hulls"] = points(roof.hulls);
		out.push_back(d);
	}
	return out;
}

Vector4 UnpWorldSurface::get_wetness(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Vector4(), "UnpWorldSurface: call create() first.");
	const unp::worldgen::SurfacePoint p = m_surface->sample(x, z);
	return Vector4(p.wet, p.water, p.oasis, p.frozen);
}

Dictionary UnpWorldSurface::make_water(double x, double z, double side, double step, double narrowest) const {
	Dictionary out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const unp::worldgen::WaterMesh mesh = m_surface->waters().mesh(x, z, side, std::max(step, 1.0), float(narrowest));
	if (mesh.indices.empty()) {
		return out;
	}
	PackedVector3Array points;
	points.resize(int64_t(mesh.positions.size() / 3));
	std::memcpy(points.ptrw(), mesh.positions.data(), mesh.positions.size() * sizeof(float));
	const auto floats = [](const std::vector<float> &from) {
		PackedFloat32Array to;
		to.resize(int64_t(from.size()));
		std::memcpy(to.ptrw(), from.data(), from.size() * sizeof(float));
		return to;
	};
	PackedInt32Array indices;
	indices.resize(int64_t(mesh.indices.size()));
	std::memcpy(indices.ptrw(), mesh.indices.data(), mesh.indices.size() * sizeof(std::int32_t));
	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = points;
	arrays[Mesh::ARRAY_CUSTOM0] = floats(mesh.flow);
	arrays[Mesh::ARRAY_CUSTOM1] = floats(mesh.kind);
	arrays[Mesh::ARRAY_INDEX] = indices;
	out["arrays"] = arrays;
	out["format"] = (int64_t(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT) | (int64_t(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM1_SHIFT);
	out["low"] = mesh.lowest;
	out["high"] = mesh.highest;
	return out;
}

PackedFloat64Array UnpWorldSurface::get_trees(double x, double z, double radius) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	constexpr std::size_t kKept = 256;
	constexpr double kBlock = unp::worldgen::kTreeBlock;
	radius = std::clamp(radius, 0.0, 200.0);
	for (int bz = int(std::floor((z - radius) / kBlock)); bz <= int(std::floor((z + radius) / kBlock)); ++bz) {
		for (int bx = int(std::floor((x - radius) / kBlock)); bx <= int(std::floor((x + radius) / kBlock)); ++bx) {
			const unp::worldgen::ScatterKey key{ bx, bz };
			auto found = std::find_if(m_tree_blocks.begin(), m_tree_blocks.end(), [&](const auto &b) { return b.first == key; });
			if (found == m_tree_blocks.end()) {
				if (m_tree_blocks.size() >= kKept) {
					m_tree_blocks.erase(m_tree_blocks.begin(), m_tree_blocks.begin() + kKept / 2);
				}
				m_tree_blocks.push_back({ key, {} });
				found = m_tree_blocks.end() - 1;
				unp::worldgen::build_trees(*m_surface, bx, bz, 0.0f, 0.0f, found->second);
			}
			for (const unp::worldgen::TreeItem &tree : found->second) {
				const double tx = bx * kBlock + tree.x;
				const double tz = bz * kBlock + tree.z;
				const double r = unp::worldgen::trunk_radius(tree);
				if (r > 0.0 && (tx - x) * (tx - x) + (tz - z) * (tz - z) < radius * radius) {
					for (const double v : { tx, double(tree.y), tz, r, double(tree.height) }) {
						out.push_back(v);
					}
				}
			}
		}
	}
	return out;
}

double UnpWorldSurface::get_forest_cover(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, 0.0, "UnpWorldSurface: call create() first.");
	return double(unp::worldgen::forest_cover(*m_surface, x, z, m_surface->sample(x, z), 0.0f));
}

Ref<Image> UnpWorldSurface::make_leaf_picture(int which, int side) {
	ERR_FAIL_INDEX_V(which, int(unp::worldgen::LeafPicture::Count), Ref<Image>());
	ERR_FAIL_COND_V(side < 16 || side > 1024, Ref<Image>());
	const std::vector<std::uint8_t> values = unp::worldgen::leaf_picture(unp::worldgen::LeafPicture(which), side);
	PackedByteArray bytes;
	bytes.resize(int64_t(values.size()));
	std::memcpy(bytes.ptrw(), values.data(), values.size());
	const Ref<Image> image = Image::create_from_data(side, side, false, Image::FORMAT_LA8, bytes);
	image->generate_mipmaps();
	return image;
}

Color UnpWorldSurface::get_materials(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Color(), "UnpWorldSurface: call create() first.");
	const unp::worldgen::SurfacePoint p = m_surface->sample(x, z);
	return Color(p.rock, p.desert, p.arctic, p.cliff);
}

namespace {
Ref<Image> to_layer(const std::uint8_t *values, int side) {
	PackedByteArray bytes;
	bytes.resize(int64_t(side) * side);
	std::memcpy(bytes.ptrw(), values, std::size_t(side) * side);
	return Image::create_from_data(side, side, false, Image::FORMAT_L8, bytes);
}
} // namespace

Ref<Image> UnpWorldSurface::make_depths(double x, double z, double step, int resolution) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Ref<Image>(), "UnpWorldSurface: call create() first.");
	ERR_FAIL_COND_V(resolution < 4 || resolution > 1024, Ref<Image>());
	std::vector<std::uint8_t> out(std::size_t(resolution) * resolution);
	for (int j = 0; j < resolution; ++j) {
		for (int i = 0; i < resolution; ++i) {
			const float height = m_surface->sample(x + (i + 0.5 - resolution * 0.5) * step, z + (j + 0.5 - resolution * 0.5) * step).height;
			out[std::size_t(j) * resolution + i] = std::uint8_t(std::clamp(-height * 4.0f, 0.0f, 255.0f));
		}
	}
	return to_layer(out.data(), resolution);
}

Ref<Image> UnpWorldSurface::make_cloud_cover(int64_t seed, int resolution) {
	ERR_FAIL_COND_V(resolution < 8 || resolution > 4096, Ref<Image>());
	return to_layer(unp::worldgen::cloud_cover(std::uint64_t(seed), resolution).data(), resolution);
}

TypedArray<Image> UnpWorldSurface::make_cloud_billows(int64_t seed, int resolution) {
	TypedArray<Image> out;
	ERR_FAIL_COND_V(resolution < 8 || resolution > 256, out);
	const std::vector<std::uint8_t> values = unp::worldgen::cloud_billows(std::uint64_t(seed), resolution);
	for (int layer = 0; layer < resolution; ++layer) {
		out.push_back(to_layer(values.data() + std::size_t(layer) * resolution * resolution, resolution));
	}
	return out;
}

} // namespace unp::gdext
