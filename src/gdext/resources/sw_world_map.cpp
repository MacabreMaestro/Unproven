#include "gdext/resources/sw_world_map.h"

#include <godot_cpp/core/class_db.hpp>

#include <cstring>

namespace sw::gdext {

namespace {

sw::worldgen::WorldMapSettings read_settings(const Dictionary &d) {
	sw::worldgen::WorldMapSettings s;
	s.seed = std::uint64_t(int64_t(d.get("seed", int64_t(s.seed))));
	s.resolution = int(d.get("resolution", s.resolution));
	s.size_km = float(d.get("size_km", s.size_km));
	s.water_fraction = float(d.get("water_fraction", s.water_fraction));
	s.arctic_fraction = float(d.get("arctic_fraction", s.arctic_fraction));
	s.desert_fraction = float(d.get("desert_fraction", s.desert_fraction));
	s.continent_count = int(d.get("continents", s.continent_count));
	s.island_amount = float(d.get("islands", s.island_amount));
	s.blank = bool(d.get("blank", s.blank));
	return s.sanitized();
}

} // namespace

void SWWorldMap::_bind_methods() {
	ClassDB::bind_method(D_METHOD("generate", "settings"), &SWWorldMap::generate);
	ClassDB::bind_method(D_METHOD("get_settings"), &SWWorldMap::get_settings);
	ClassDB::bind_method(D_METHOD("is_generated"), &SWWorldMap::is_generated);
	ClassDB::bind_method(D_METHOD("is_painted"), &SWWorldMap::is_painted);
	ClassDB::bind_method(D_METHOD("get_seed"), &SWWorldMap::get_seed);
	ClassDB::bind_method(D_METHOD("get_size_km"), &SWWorldMap::get_size_km);
	ClassDB::bind_method(D_METHOD("set_size_km", "size_km"), &SWWorldMap::set_size_km);
	ClassDB::bind_method(D_METHOD("get_resolution"), &SWWorldMap::get_resolution);
	ClassDB::bind_method(D_METHOD("get_elevation_m", "position_km"), &SWWorldMap::get_elevation_m);
	ClassDB::bind_method(D_METHOD("is_land", "position_km"), &SWWorldMap::is_land);
	ClassDB::bind_method(D_METHOD("get_biome_name", "position_km"), &SWWorldMap::get_biome_name);
	ClassDB::bind_method(D_METHOD("find_spawn", "near_km"), &SWWorldMap::find_spawn);
	ClassDB::bind_method(D_METHOD("random_spawn", "seed"), &SWWorldMap::random_spawn);
	ClassDB::bind_method(D_METHOD("km_to_pixel", "position_km"), &SWWorldMap::km_to_pixel);
	ClassDB::bind_method(D_METHOD("get_stats"), &SWWorldMap::get_stats);
	ClassDB::bind_method(D_METHOD("to_image"), &SWWorldMap::to_image);
	ClassDB::bind_method(D_METHOD("begin_stroke", "brush"), &SWWorldMap::begin_stroke);
	ClassDB::bind_method(D_METHOD("paint", "pixel", "radius", "strength"), &SWWorldMap::paint);
	ClassDB::bind_method(D_METHOD("refresh_stroke"), &SWWorldMap::refresh_stroke);
	ClassDB::bind_method(D_METHOD("end_stroke"), &SWWorldMap::end_stroke);
	ClassDB::bind_method(D_METHOD("undo"), &SWWorldMap::undo);
	ClassDB::bind_method(D_METHOD("redo"), &SWWorldMap::redo);
	ClassDB::bind_method(D_METHOD("can_undo"), &SWWorldMap::can_undo);
	ClassDB::bind_method(D_METHOD("can_redo"), &SWWorldMap::can_redo);
	ClassDB::bind_method(D_METHOD("pack"), &SWWorldMap::pack);
	ClassDB::bind_method(D_METHOD("unpack", "settings", "painted", "data"), &SWWorldMap::unpack);

	BIND_ENUM_CONSTANT(BRUSH_OCEAN);
	BIND_ENUM_CONSTANT(BRUSH_LAND);
	BIND_ENUM_CONSTANT(BRUSH_PLAINS);
	BIND_ENUM_CONSTANT(BRUSH_HILLS);
	BIND_ENUM_CONSTANT(BRUSH_MOUNTAINS);
	BIND_ENUM_CONSTANT(BRUSH_GRASSLAND);
	BIND_ENUM_CONSTANT(BRUSH_DESERT);
	BIND_ENUM_CONSTANT(BRUSH_ARCTIC);
	BIND_ENUM_CONSTANT(BRUSH_SMOOTH);
}

void SWWorldMap::generate(const Dictionary &settings) {
	m_painter.reset();
	m_map = sw::worldgen::generate_world_map(read_settings(settings));
}

Dictionary SWWorldMap::get_settings() const {
	const sw::worldgen::WorldMapSettings &s = m_map.settings();
	Dictionary d;
	d["seed"] = int64_t(s.seed);
	d["resolution"] = s.resolution;
	d["size_km"] = s.size_km;
	d["water_fraction"] = s.water_fraction;
	d["arctic_fraction"] = s.arctic_fraction;
	d["desert_fraction"] = s.desert_fraction;
	d["continents"] = s.continent_count;
	d["islands"] = s.island_amount;
	d["blank"] = s.blank;
	return d;
}

float SWWorldMap::get_elevation_m(const Vector2 &position_km) const {
	return m_map.empty() ? 0.0f : m_map.elevation_m(position_km.x, position_km.y);
}

bool SWWorldMap::is_land(const Vector2 &position_km) const {
	return !m_map.empty() && m_map.is_land(position_km.x, position_km.y);
}

String SWWorldMap::get_biome_name(const Vector2 &position_km) const {
	if (!is_land(position_km)) {
		return "Ocean";
	}
	const int res = m_map.resolution();
	const float u = position_km.x / m_map.size_km() + 0.5f;
	const float v = position_km.y / m_map.size_km() + 0.5f;
	const float arctic = sw::worldgen::sample_field(m_map.arctic(), res, u, v);
	const float desert = sw::worldgen::sample_field(m_map.desert(), res, u, v);
	const float grass = 1.0f - arctic - desert;
	if (arctic > grass && arctic >= desert) {
		return "Arctic";
	}
	return desert > grass ? "Desert" : "Grassland";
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
	const sw::worldgen::MapStats stats = m_map.stats();
	Dictionary out;
	out["continents"] = stats.continents;
	out["islands"] = stats.islands;
	out["land_fraction"] = stats.land_fraction;
	out["arctic_fraction"] = stats.arctic_fraction;
	out["desert_fraction"] = stats.desert_fraction;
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

void SWWorldMap::begin_stroke(Brush brush) {
	ERR_FAIL_INDEX(int(brush), int(sw::worldgen::Brush::Count));
	m_painter.begin_stroke(m_map, sw::worldgen::Brush(int(brush)));
}

void SWWorldMap::paint(const Vector2 &pixel, float radius, float strength) {
	m_painter.dab(m_map, pixel.x, pixel.y, radius, strength);
}

void SWWorldMap::refresh_stroke() {
	m_painter.refresh(m_map);
}

bool SWWorldMap::end_stroke() {
	return m_painter.end_stroke(m_map);
}

PackedByteArray SWWorldMap::pack() const {
	const std::vector<std::uint8_t> bytes = m_map.pack();
	PackedByteArray out;
	out.resize(int64_t(bytes.size()));
	if (!bytes.empty()) {
		std::memcpy(out.ptrw(), bytes.data(), bytes.size());
	}
	return out;
}

bool SWWorldMap::unpack(const Dictionary &settings, bool painted, const PackedByteArray &data) {
	sw::worldgen::WorldMap map(read_settings(settings));
	ERR_FAIL_COND_V_MSG(!map.unpack(data.ptr(), std::size_t(data.size())), false,
			"SWWorldMap.unpack: the data doesn't match the resolution.");
	map.set_painted(painted);
	m_painter.reset();
	m_map = std::move(map);
	return true;
}

} // namespace sw::gdext
