#include "gdext/resources/sw_world_map.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

#include <algorithm>
#include <cstring>

namespace sw::gdext {

void SWWorldMap::_bind_methods() {
	ClassDB::bind_method(D_METHOD("generate", "seed", "size_km", "water_fraction", "resolution"), &SWWorldMap::generate,
			DEFVAL(0.7f), DEFVAL(1024));
	ClassDB::bind_method(D_METHOD("is_generated"), &SWWorldMap::is_generated);
	ClassDB::bind_method(D_METHOD("get_seed"), &SWWorldMap::get_seed);
	ClassDB::bind_method(D_METHOD("get_size_km"), &SWWorldMap::get_size_km);
	ClassDB::bind_method(D_METHOD("get_water_fraction"), &SWWorldMap::get_water_fraction);
	ClassDB::bind_method(D_METHOD("get_resolution"), &SWWorldMap::get_resolution);
	ClassDB::bind_method(D_METHOD("get_km_per_pixel"), &SWWorldMap::get_km_per_pixel);
	ClassDB::bind_method(D_METHOD("get_elevation_m", "position_km"), &SWWorldMap::get_elevation_m);
	ClassDB::bind_method(D_METHOD("is_land", "position_km"), &SWWorldMap::is_land);
	ClassDB::bind_method(D_METHOD("find_spawn", "near_km"), &SWWorldMap::find_spawn);
	ClassDB::bind_method(D_METHOD("random_spawn", "seed"), &SWWorldMap::random_spawn);
	ClassDB::bind_method(D_METHOD("km_to_pixel", "position_km"), &SWWorldMap::km_to_pixel);
	ClassDB::bind_method(D_METHOD("get_stats"), &SWWorldMap::get_stats);
	ClassDB::bind_method(D_METHOD("to_image"), &SWWorldMap::to_image);
	ClassDB::bind_method(D_METHOD("get_elevation_data"), &SWWorldMap::get_elevation_data);
	ClassDB::bind_method(D_METHOD("set_elevation_data", "seed", "size_km", "water_fraction", "resolution", "data"),
			&SWWorldMap::set_elevation_data);
}

void SWWorldMap::generate(int64_t seed, float size_km, float water_fraction, int resolution) {
	sw::worldgen::WorldMapSettings settings;
	settings.seed = std::uint64_t(seed);
	settings.size_km = size_km;
	settings.water_fraction = water_fraction;
	settings.resolution = resolution;
	sw::worldgen::WorldMap map = sw::worldgen::generate_world_map(settings);
	m_seed = seed;
	m_water_fraction = std::clamp(water_fraction, 0.05f, 0.95f);
	m_map = std::move(map);
}

float SWWorldMap::get_elevation_m(const Vector2 &position_km) const {
	return m_map.empty() ? 0.0f : m_map.elevation_m(position_km.x, position_km.y);
}

bool SWWorldMap::is_land(const Vector2 &position_km) const {
	return !m_map.empty() && m_map.is_land(position_km.x, position_km.y);
}

Vector2 SWWorldMap::find_spawn(const Vector2 &near_km) const {
	float x = near_km.x;
	float y = near_km.y;
	if (!m_map.find_spawn(near_km.x, near_km.y, x, y)) {
		return near_km;
	}
	return Vector2(x, y);
}

Vector2 SWWorldMap::random_spawn(int64_t seed) const {
	float x = 0.0f;
	float y = 0.0f;
	if (!m_map.random_spawn(std::uint64_t(seed), x, y)) {
		return Vector2();
	}
	return Vector2(x, y);
}

Vector2 SWWorldMap::km_to_pixel(const Vector2 &position_km) const {
	if (m_map.empty()) {
		return Vector2();
	}
	float px = 0.0f;
	float py = 0.0f;
	m_map.km_to_pixel(position_km.x, position_km.y, px, py);
	return Vector2(px, py);
}

Dictionary SWWorldMap::get_stats() const {
	const sw::worldgen::LandmassStats stats = m_map.landmass_stats();
	Dictionary out;
	out["continents"] = stats.continents;
	out["islands"] = stats.islands;
	out["land_fraction"] = stats.land_fraction;
	return out;
}

Ref<Image> SWWorldMap::to_image() const {
	if (m_map.empty()) {
		return Ref<Image>();
	}
	const std::vector<std::uint8_t> rgba = m_map.to_rgba();
	PackedByteArray bytes;
	bytes.resize(int64_t(rgba.size()));
	std::memcpy(bytes.ptrw(), rgba.data(), rgba.size());
	return Image::create_from_data(m_map.resolution(), m_map.resolution(), false, Image::FORMAT_RGBA8, bytes);
}

PackedFloat32Array SWWorldMap::get_elevation_data() const {
	PackedFloat32Array out;
	out.resize(int64_t(m_map.data().size()));
	if (!m_map.data().empty()) {
		std::memcpy(out.ptrw(), m_map.data().data(), m_map.data().size() * sizeof(float));
	}
	return out;
}

bool SWWorldMap::set_elevation_data(int64_t seed, float size_km, float water_fraction, int resolution,
		const PackedFloat32Array &data) {
	ERR_FAIL_COND_V_MSG(resolution < 2 || resolution > 8192, false, "set_elevation_data: bad resolution.");
	ERR_FAIL_COND_V_MSG(data.size() != int64_t(resolution) * resolution, false,
			"set_elevation_data: data size doesn't match the resolution.");
	ERR_FAIL_COND_V_MSG(size_km <= 0.0f, false, "set_elevation_data: bad size.");
	sw::worldgen::WorldMap map(resolution, size_km);
	std::memcpy(map.data().data(), data.ptr(), map.data().size() * sizeof(float));
	m_seed = seed;
	m_water_fraction = water_fraction;
	m_map = std::move(map);
	return true;
}

} // namespace sw::gdext
