#include "gdext/resources/unp_world_surface.h"

#include "core/worldgen/clouds.h"
#include "core/worldgen/forest.h"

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
