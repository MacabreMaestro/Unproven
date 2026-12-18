#include "gdext/resources/unp_world_surface.h"

#include "core/worldgen/clouds.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cstring>
#include <vector>

namespace unp::gdext {

void UnpWorldSurface::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "map"), &UnpWorldSurface::create);
	ClassDB::bind_method(D_METHOD("is_created"), &UnpWorldSurface::is_created);
	ClassDB::bind_method(D_METHOD("get_height", "x", "z"), &UnpWorldSurface::get_height);
	ClassDB::bind_method(D_METHOD("get_materials", "x", "z"), &UnpWorldSurface::get_materials);
	ClassDB::bind_method(D_METHOD("get_volcanoes"), &UnpWorldSurface::get_volcanoes);
	ClassDB::bind_method(D_METHOD("make_depths", "x", "z", "step", "resolution"), &UnpWorldSurface::make_depths);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_cloud_cover", "seed", "resolution"), &UnpWorldSurface::make_cloud_cover);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_cloud_billows", "seed", "resolution"), &UnpWorldSurface::make_cloud_billows);
}

bool UnpWorldSurface::create(const Ref<UnpWorldMap> &map) {
	ERR_FAIL_COND_V_MSG(map.is_null() || !map->is_generated(), false, "UnpWorldSurface.create: map not generated.");
	m_surface = std::make_shared<const unp::worldgen::WorldSurface>(map->world_map());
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
