#include "gdext/resources/unp_world_map.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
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
	s.rainforest_fraction = float(d.get("rainforest_fraction", d.get("jungle_fraction", s.rainforest_fraction))); // (its old name)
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
	ClassDB::bind_method(D_METHOD("get_revision"), &UnpWorldMap::get_revision);
	ClassDB::bind_method(D_METHOD("get_resolution"), &UnpWorldMap::get_resolution);
	ClassDB::bind_method(D_METHOD("get_elevation_m", "position_km"), &UnpWorldMap::get_elevation_m);
	ClassDB::bind_method(D_METHOD("is_land", "position_km"), &UnpWorldMap::is_land);
	ClassDB::bind_method(D_METHOD("get_biome_name", "position_km"), &UnpWorldMap::get_biome_name);
	ClassDB::bind_method(D_METHOD("get_rainforest", "position_km"), &UnpWorldMap::get_rainforest);
	ClassDB::bind_method(D_METHOD("is_mountain", "position_km"), &UnpWorldMap::is_mountain);
	ClassDB::bind_method(D_METHOD("find_spawn", "near_km"), &UnpWorldMap::find_spawn);
	ClassDB::bind_method(D_METHOD("random_spawn", "seed"), &UnpWorldMap::random_spawn);
	ClassDB::bind_method(D_METHOD("get_side_m"), &UnpWorldMap::get_side_m);
	ClassDB::bind_static_method("UnpWorldMap", D_METHOD("size_for_side", "side_m"), &UnpWorldMap::size_for_side);
	ClassDB::bind_method(D_METHOD("direction_at", "position_km"), &UnpWorldMap::direction_at);
	ClassDB::bind_method(D_METHOD("position_of", "direction"), &UnpWorldMap::position_of);
	ClassDB::bind_method(D_METHOD("right_at", "position_km"), &UnpWorldMap::right_at);
	ClassDB::bind_method(D_METHOD("get_stats"), &UnpWorldMap::get_stats);
	ClassDB::bind_method(D_METHOD("to_image", "width"), &UnpWorldMap::to_image);
	ClassDB::bind_method(D_METHOD("to_ground_image"), &UnpWorldMap::to_ground_image);
	ClassDB::bind_method(D_METHOD("to_ground_globe", "width"), &UnpWorldMap::to_ground_globe);
	ClassDB::bind_static_method("UnpWorldMap", D_METHOD("unroll", "square", "width"), &UnpWorldMap::unroll);
	ClassDB::bind_method(D_METHOD("update_picture"), &UnpWorldMap::update_picture);
	ClassDB::bind_method(D_METHOD("get_picture"), &UnpWorldMap::get_picture);
	ClassDB::bind_method(D_METHOD("copy"), &UnpWorldMap::copy);
	ClassDB::bind_method(D_METHOD("settle_features"), &UnpWorldMap::settle_features);
	ClassDB::bind_method(D_METHOD("has_fresh_features"), &UnpWorldMap::has_fresh_features);
	ClassDB::bind_method(D_METHOD("prepare_painting"), &UnpWorldMap::prepare_painting);
	ClassDB::bind_method(D_METHOD("begin_stroke", "brush"), &UnpWorldMap::begin_stroke);
	ClassDB::bind_method(D_METHOD("paint", "at", "radius", "strength"), &UnpWorldMap::paint);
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
	BIND_ENUM_CONSTANT(BRUSH_RAINFOREST);
	BIND_ENUM_CONSTANT(BRUSH_SMOOTH);
	BIND_ENUM_CONSTANT(BRUSH_RIVER);
	BIND_ENUM_CONSTANT(BRUSH_LAKE);
	BIND_ENUM_CONSTANT(BRUSH_VOLCANO);
	BIND_ENUM_CONSTANT(BRUSH_BARE);
}

void UnpWorldMap::generate(const Dictionary &settings) {
	m_painter.reset();
	m_picture.reset();
	m_image.unref();
	m_map = unp::worldgen::generate_world_map(read_settings(settings));
	++m_revision;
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
	d["rainforest_fraction"] = s.rainforest_fraction;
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

bool UnpWorldMap::is_mountain(const Vector2 &position_km) const {
	const int res = m_map.resolution();
	if (res <= 0) {
		return false;
	}
	const int x = std::clamp(int((double(position_km.x) * 1000.0 / m_map.side() + 0.5) * res), 0, res - 1);
	const int y = std::clamp(int((double(position_km.y) * 1000.0 / m_map.side() + 0.5) * res), 0, res - 1);
	return m_map.mountain(std::size_t(y) * res + x);
}

String UnpWorldMap::get_biome_name(const Vector2 &position_km) const {
	if (!is_land(position_km)) {
		return "Ocean";
	}
	const int res = m_map.resolution();
	const double u = double(position_km.x) * 1000.0 / m_map.side() + 0.5;
	const double v = double(position_km.y) * 1000.0 / m_map.side() + 0.5;
	const float arctic = unp::worldgen::sample_field(m_map.arctic(), res, u, v);
	const float desert = unp::worldgen::sample_field(m_map.desert(), res, u, v);
	const float rainforest = unp::worldgen::sample_field(m_map.rainforest(), res, u, v);
	const float grass = 1.0f - arctic - desert - rainforest;
	if (arctic > grass && arctic >= desert && arctic >= rainforest) {
		return "Arctic";
	}
	if (rainforest > grass && rainforest >= desert) {
		return "Rainforest";
	}
	return desert > grass ? "Desert" : "Grassland";
}

float UnpWorldMap::get_rainforest(const Vector2 &position_km) const {
	if (!is_land(position_km)) {
		return 0.0f;
	}
	const double u = double(position_km.x) * 1000.0 / m_map.side() + 0.5;
	const double v = double(position_km.y) * 1000.0 / m_map.side() + 0.5;
	return std::clamp(unp::worldgen::sample_field(m_map.rainforest(), m_map.resolution(), u, v), 0.0f, 1.0f);
}

Vector2 UnpWorldMap::find_spawn(const Vector2 &near_km) const {
	double x = near_km.x;
	double y = near_km.y;
	if (!m_map.find_spawn(near_km.x, near_km.y, x, y)) {
		return near_km;
	}
	return Vector2(float(x), float(y));
}

Vector2 UnpWorldMap::random_spawn(int64_t seed) const {
	double x = 0.0;
	double y = 0.0;
	if (!m_map.random_spawn(std::uint64_t(seed), x, y)) {
		return Vector2();
	}
	return Vector2(float(x), float(y));
}

namespace {
Vector3 to_vector(const unp::Vec3d &v) { return Vector3(float(v.x), float(v.y), float(v.z)); }
} // namespace

Vector3 UnpWorldMap::direction_at(const Vector2 &position_km) const {
	return to_vector(m_map.direction_at(position_km.x, position_km.y));
}

Vector2 UnpWorldMap::position_of(const Vector3 &direction) const {
	double x = 0.0;
	double y = 0.0;
	m_map.position_of(unp::Vec3d{ direction.x, direction.y, direction.z }.normalized(), x, y);
	return Vector2(float(x), float(y));
}

Vector3 UnpWorldMap::right_at(const Vector2 &position_km) const {
	const double step = m_map.side() * 1e-9; // km: a millionth of the side
	const unp::Vec3d at = m_map.direction_at(position_km.x, position_km.y);
	const unp::Vec3d ahead = m_map.direction_at(double(position_km.x) + step, position_km.y) - m_map.direction_at(double(position_km.x) - step, position_km.y);
	return to_vector((ahead - at * ahead.dot(at)).normalized());
}

Dictionary UnpWorldMap::get_stats() const {
	const unp::worldgen::MapStats stats = m_map.stats();
	Dictionary out;
	out["continents"] = stats.continents;
	out["islands"] = stats.islands;
	out["land_fraction"] = stats.land_fraction;
	out["arctic_fraction"] = stats.arctic_fraction;
	out["desert_fraction"] = stats.desert_fraction;
	out["rainforest_fraction"] = stats.rainforest_fraction;
	return out;
}

namespace {
Ref<Image> to_picture(const std::vector<std::uint8_t> &rgba, int width, int height) {
	PackedByteArray bytes;
	bytes.resize(int64_t(rgba.size()));
	std::memcpy(bytes.ptrw(), rgba.data(), rgba.size());
	return Image::create_from_data(width, height, false, Image::FORMAT_RGBA8, bytes);
}
} // namespace

Ref<Image> UnpWorldMap::to_image(int width) const {
	ERR_FAIL_COND_V_MSG(m_map.empty() || width < 2 || width % 2 != 0, Ref<Image>(), "UnpWorldMap.to_image: no map, or a bad width.");
	return to_picture(unp::worldgen::WorldMap::unrolled(m_map.to_rgba(), m_map.resolution(), width), width, width / 2);
}

Ref<Image> UnpWorldMap::to_ground_image() const {
	ERR_FAIL_COND_V_MSG(m_map.empty(), Ref<Image>(), "UnpWorldMap.to_ground_image: no map.");
	return to_picture(m_map.to_ground(), m_map.resolution(), m_map.resolution());
}

Ref<Image> UnpWorldMap::to_ground_globe(int width) const {
	ERR_FAIL_COND_V_MSG(m_map.empty() || width < 2 || width % 2 != 0, Ref<Image>(), "UnpWorldMap.to_ground_globe: no map, or a bad width.");
	return to_picture(unp::worldgen::WorldMap::unrolled(m_map.to_ground(), m_map.resolution(), width), width, width / 2);
}

Ref<Image> UnpWorldMap::unroll(const Ref<Image> &square, int width) {
	ERR_FAIL_COND_V_MSG(square.is_null() || square->get_width() != square->get_height() || square->get_width() < 2 || width < 2 || width % 2 != 0,
			Ref<Image>(), "UnpWorldMap.unroll: needs a square picture and an even width.");
	Ref<Image> rgba = square;
	if (square->get_format() != Image::FORMAT_RGBA8) {
		rgba = square->duplicate();
		rgba->convert(Image::FORMAT_RGBA8);
	}
	const int res = rgba->get_width();
	const PackedByteArray data = rgba->get_data();
	std::vector<std::uint8_t> pixels(std::size_t(res) * res * 4);
	std::memcpy(pixels.data(), data.ptr(), pixels.size());
	return to_picture(unp::worldgen::WorldMap::unrolled(pixels, res, width), width, width / 2);
}

void UnpWorldMap::update_picture() {
	constexpr int kWidth = 2048;
	ERR_FAIL_COND_MSG(m_map.empty(), "UnpWorldMap.update_picture: no map.");
	const std::vector<std::uint8_t> changed = m_painter.take_changed();
	if (!m_picture || m_picture->resolution() != m_map.resolution()) {
		m_picture = std::make_shared<unp::worldgen::MapPicture>(m_map.resolution(), kWidth);
		m_picture->draw(m_map);
	} else if (std::find(changed.begin(), changed.end(), std::uint8_t(1)) != changed.end()) {
		m_picture->draw(m_map, changed, m_painter.fresh());
	} else if (m_image.is_valid()) {
		return;
	}
	const std::vector<std::uint8_t> &pixels = m_picture->pixels();
	PackedByteArray bytes;
	bytes.resize(int64_t(pixels.size()));
	std::memcpy(bytes.ptrw(), pixels.data(), pixels.size());
	m_image = Image::create_from_data(kWidth, kWidth / 2, true, Image::FORMAT_RGBA8, bytes);
}

Ref<Image> UnpWorldMap::get_picture() {
	if (m_image.is_null() && !m_map.empty()) {
		update_picture();
	}
	return m_image;
}

Ref<UnpWorldMap> UnpWorldMap::copy() const {
	Ref<UnpWorldMap> out;
	out.instantiate();
	out->m_map = m_map;
	return out;
}

void UnpWorldMap::begin_stroke(Brush brush) {
	ERR_FAIL_INDEX(int(brush), int(unp::worldgen::Brush::Count));
	m_painter.begin_stroke(m_map, unp::worldgen::Brush(int(brush)));
}

void UnpWorldMap::paint(const Vector3 &at, float radius, float strength) {
	m_painter.dab(m_map, unp::Vec3d{ at.x, at.y, at.z }.normalized(), radius, strength);
}

void UnpWorldMap::refresh_stroke() {
	m_painter.refresh(m_map);
}

bool UnpWorldMap::end_stroke() {
	const bool changed = m_painter.end_stroke(m_map);
	m_revision += changed ? 1 : 0;
	return changed;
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
	m_picture.reset();
	m_image.unref();
	m_map = std::move(map);
	++m_revision;
	return true;
}

} // namespace unp::gdext
