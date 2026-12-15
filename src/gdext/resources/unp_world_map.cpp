#include "gdext/resources/unp_world_map.h"

#include <godot_cpp/core/class_db.hpp>

#include <cstring>

namespace unp::gdext {

namespace {

unp::worldgen::WorldMapSettings read_settings(const Dictionary &d) {
	unp::worldgen::WorldMapSettings s;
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

void UnpWorldMap::_bind_methods() {
	ClassDB::bind_method(D_METHOD("generate", "settings"), &UnpWorldMap::generate);
	ClassDB::bind_method(D_METHOD("get_settings"), &UnpWorldMap::get_settings);
	ClassDB::bind_method(D_METHOD("is_generated"), &UnpWorldMap::is_generated);
	ClassDB::bind_method(D_METHOD("is_painted"), &UnpWorldMap::is_painted);
	ClassDB::bind_method(D_METHOD("get_seed"), &UnpWorldMap::get_seed);
	ClassDB::bind_method(D_METHOD("get_size_km"), &UnpWorldMap::get_size_km);
	ClassDB::bind_method(D_METHOD("set_size_km", "size_km"), &UnpWorldMap::set_size_km);
	ClassDB::bind_method(D_METHOD("get_resolution"), &UnpWorldMap::get_resolution);
	ClassDB::bind_method(D_METHOD("get_elevation_m", "position_km"), &UnpWorldMap::get_elevation_m);
	ClassDB::bind_method(D_METHOD("is_land", "position_km"), &UnpWorldMap::is_land);
	ClassDB::bind_method(D_METHOD("get_biome_name", "position_km"), &UnpWorldMap::get_biome_name);
	ClassDB::bind_method(D_METHOD("find_spawn", "near_km"), &UnpWorldMap::find_spawn);
	ClassDB::bind_method(D_METHOD("random_spawn", "seed"), &UnpWorldMap::random_spawn);
	ClassDB::bind_method(D_METHOD("km_to_pixel", "position_km"), &UnpWorldMap::km_to_pixel);
	ClassDB::bind_method(D_METHOD("get_stats"), &UnpWorldMap::get_stats);
	ClassDB::bind_method(D_METHOD("to_image"), &UnpWorldMap::to_image);
	ClassDB::bind_method(D_METHOD("begin_stroke", "brush"), &UnpWorldMap::begin_stroke);
	ClassDB::bind_method(D_METHOD("paint", "pixel", "radius", "strength"), &UnpWorldMap::paint);
	ClassDB::bind_method(D_METHOD("refresh_stroke"), &UnpWorldMap::refresh_stroke);
	ClassDB::bind_method(D_METHOD("end_stroke"), &UnpWorldMap::end_stroke);
	ClassDB::bind_method(D_METHOD("undo"), &UnpWorldMap::undo);
	ClassDB::bind_method(D_METHOD("redo"), &UnpWorldMap::redo);
	ClassDB::bind_method(D_METHOD("can_undo"), &UnpWorldMap::can_undo);
	ClassDB::bind_method(D_METHOD("can_redo"), &UnpWorldMap::can_redo);
	ClassDB::bind_method(D_METHOD("pack"), &UnpWorldMap::pack);
	ClassDB::bind_method(D_METHOD("unpack", "settings", "painted", "data"), &UnpWorldMap::unpack);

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

void UnpWorldMap::generate(const Dictionary &settings) {
	m_painter.reset();
	m_map = unp::worldgen::generate_world_map(read_settings(settings));
}

Dictionary UnpWorldMap::get_settings() const {
	const unp::worldgen::WorldMapSettings &s = m_map.settings();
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

float UnpWorldMap::get_elevation_m(const Vector2 &position_km) const {
	return m_map.empty() ? 0.0f : m_map.elevation_m(position_km.x, position_km.y);
}

bool UnpWorldMap::is_land(const Vector2 &position_km) const {
	return !m_map.empty() && m_map.is_land(position_km.x, position_km.y);
}

String UnpWorldMap::get_biome_name(const Vector2 &position_km) const {
	if (!is_land(position_km)) {
		return "Ocean";
	}
	const int res = m_map.resolution();
	const float u = position_km.x / m_map.size_km() + 0.5f;
	const float v = position_km.y / m_map.size_km() + 0.5f;
	const float arctic = unp::worldgen::sample_field(m_map.arctic(), res, u, v);
	const float desert = unp::worldgen::sample_field(m_map.desert(), res, u, v);
	const float grass = 1.0f - arctic - desert;
	if (arctic > grass && arctic >= desert) {
		return "Arctic";
	}
	return desert > grass ? "Desert" : "Grassland";
}

Vector2 UnpWorldMap::find_spawn(const Vector2 &near_km) const {
	float x = near_km.x;
	float y = near_km.y;
	if (!m_map.find_spawn(near_km.x, near_km.y, x, y)) {
		return near_km;
	}
	return Vector2(x, y);
}

Vector2 UnpWorldMap::random_spawn(int64_t seed) const {
	float x = 0.0f;
	float y = 0.0f;
	if (!m_map.random_spawn(std::uint64_t(seed), x, y)) {
		return Vector2();
	}
	return Vector2(x, y);
}

Vector2 UnpWorldMap::km_to_pixel(const Vector2 &position_km) const {
	if (m_map.empty()) {
		return Vector2();
	}
	float px = 0.0f;
	float py = 0.0f;
	m_map.km_to_pixel(position_km.x, position_km.y, px, py);
	return Vector2(px, py);
}

Dictionary UnpWorldMap::get_stats() const {
	const unp::worldgen::MapStats stats = m_map.stats();
	Dictionary out;
	out["continents"] = stats.continents;
	out["islands"] = stats.islands;
	out["land_fraction"] = stats.land_fraction;
	out["arctic_fraction"] = stats.arctic_fraction;
	out["desert_fraction"] = stats.desert_fraction;
	return out;
}

Ref<Image> UnpWorldMap::to_image() const {
	if (m_map.empty()) {
		return Ref<Image>();
	}
	const std::vector<std::uint8_t> rgba = m_map.to_rgba();
	PackedByteArray bytes;
	bytes.resize(int64_t(rgba.size()));
	std::memcpy(bytes.ptrw(), rgba.data(), rgba.size());
	return Image::create_from_data(m_map.resolution(), m_map.resolution(), false, Image::FORMAT_RGBA8, bytes);
}

void UnpWorldMap::begin_stroke(Brush brush) {
	ERR_FAIL_INDEX(int(brush), int(unp::worldgen::Brush::Count));
	m_painter.begin_stroke(m_map, unp::worldgen::Brush(int(brush)));
}

void UnpWorldMap::paint(const Vector2 &pixel, float radius, float strength) {
	m_painter.dab(m_map, pixel.x, pixel.y, radius, strength);
}

void UnpWorldMap::refresh_stroke() {
	m_painter.refresh(m_map);
}

bool UnpWorldMap::end_stroke() {
	return m_painter.end_stroke(m_map);
}

PackedByteArray UnpWorldMap::pack() const {
	const std::vector<std::uint8_t> bytes = m_map.pack();
	PackedByteArray out;
	out.resize(int64_t(bytes.size()));
	if (!bytes.empty()) {
		std::memcpy(out.ptrw(), bytes.data(), bytes.size());
	}
	return out;
}

bool UnpWorldMap::unpack(const Dictionary &settings, bool painted, const PackedByteArray &data) {
	unp::worldgen::WorldMap map(read_settings(settings));
	ERR_FAIL_COND_V_MSG(!map.unpack(data.ptr(), std::size_t(data.size())), false,
			"UnpWorldMap.unpack: the data doesn't match the resolution.");
	map.set_painted(painted);
	m_painter.reset();
	m_map = std::move(map);
	return true;
}

} // namespace unp::gdext
