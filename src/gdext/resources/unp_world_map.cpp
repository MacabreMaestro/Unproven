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
	s.kind = int(d.get("kind", s.kind));
	s.difficulty = int(d.get("difficulty", s.difficulty));
	s.great_powers = int(d.get("great_powers", s.great_powers));
	s.minor_nations = int(d.get("minor_nations", s.minor_nations));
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
	ClassDB::bind_method(D_METHOD("get_politics"), &UnpWorldMap::get_politics);
	ClassDB::bind_method(D_METHOD("get_settlements"), &UnpWorldMap::get_settlements);
	ClassDB::bind_method(D_METHOD("get_sites"), &UnpWorldMap::get_sites);
	ClassDB::bind_method(D_METHOD("get_areas"), &UnpWorldMap::get_areas);
	ClassDB::bind_method(D_METHOD("get_routes"), &UnpWorldMap::get_routes);
	ClassDB::bind_method(D_METHOD("get_nation_borders"), &UnpWorldMap::get_nation_borders);
	ClassDB::bind_method(D_METHOD("get_nation_at", "position_km"), &UnpWorldMap::get_nation_at);
	ClassDB::bind_method(D_METHOD("generate_politics", "kind", "difficulty", "great_powers", "minor_nations"), &UnpWorldMap::generate_politics);
	ClassDB::bind_method(D_METHOD("derive_politics"), &UnpWorldMap::derive_politics);
	ClassDB::bind_method(D_METHOD("to_politics_image", "width"), &UnpWorldMap::to_politics_image);
	ClassDB::bind_method(D_METHOD("set_brush_nation", "nation"), &UnpWorldMap::set_brush_nation);
	ClassDB::bind_method(D_METHOD("update_politics_picture"), &UnpWorldMap::update_politics_picture);
	ClassDB::bind_method(D_METHOD("get_politics_picture"), &UnpWorldMap::get_politics_picture);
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
	BIND_ENUM_CONSTANT(BRUSH_NATION);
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
	d["kind"] = s.kind;
	d["difficulty"] = s.difficulty;
	d["great_powers"] = s.great_powers;
	d["minor_nations"] = s.minor_nations;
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

namespace {
using namespace unp::worldgen;
Vector2 km(float x, float y) { return Vector2(x, y); }
Color color_of(std::uint32_t rgb) { return Color(float((rgb >> 16) & 0xFF) / 255.0f, float((rgb >> 8) & 0xFF) / 255.0f, float(rgb & 0xFF) / 255.0f); }
} // namespace

Dictionary UnpWorldMap::get_politics() const {
	const Politics &p = m_map.politics();
	Dictionary out;
	out["kind"] = int(p.kind);
	out["difficulty"] = int(p.difficulty);
	out["player"] = p.player;
	PackedStringArray problems;
	for (const std::string &text : p.problems) {
		problems.push_back(String::utf8(text.c_str()));
	}
	out["problems"] = problems;
	Array nations;
	for (std::size_t i = 1; i < p.nations.size(); ++i) {
		const Nation &n = p.nations[i];
		Dictionary d;
		d["id"] = int(i);
		d["name"] = String::utf8(n.name.c_str());
		d["great"] = n.great;
		d["side"] = n.side;
		d["color"] = color_of(n.color);
		d["capital"] = km(n.capital_x_km, n.capital_y_km);
		d["area_km2"] = n.area_km2;
		d["population"] = n.population;
		d["strength"] = n.strength;
		d["coastal"] = n.coastal;
		nations.push_back(d);
	}
	out["nations"] = nations;
	out["settlements"] = int64_t(p.settlements.size());
	out["sites"] = int64_t(p.sites.size());
	out["routes"] = int64_t(p.routes.size());
	out["fronts"] = int64_t(p.fronts.size());
	out["areas"] = int64_t(p.areas.size());
	return out;
}

Array UnpWorldMap::get_settlements() const {
	Array out;
	for (const Settlement &s : m_map.politics().settlements) {
		Dictionary d;
		d["name"] = String::utf8(s.name.c_str());
		d["kind"] = settlement_kind_name(SettlementKind(s.kind));
		d["position"] = km(s.x_km, s.y_km);
		d["population"] = s.population;
		d["radius_km"] = s.radius_km;
		d["nation"] = int(s.nation);
		d["port"] = (s.flags & kPort) != 0;
		d["seed"] = int64_t(s.seed);
		out.push_back(d);
	}
	return out;
}

Array UnpWorldMap::get_sites() const {
	Array out;
	for (const Site &s : m_map.politics().sites) {
		Dictionary d;
		d["kind"] = site_kind_name(SiteKind(s.kind));
		d["position"] = km(s.x_km, s.y_km);
		d["nation"] = int(s.nation);
		d["settlement"] = s.settlement;
		out.push_back(d);
	}
	return out;
}

Array UnpWorldMap::get_areas() const {
	Array out;
	for (const Area &a : m_map.politics().areas) {
		Dictionary d;
		d["kind"] = area_kind_name(AreaKind(a.kind));
		d["position"] = km(a.x_km, a.y_km);
		d["radius_km"] = a.radius_km;
		d["nation"] = int(a.nation);
		out.push_back(d);
	}
	return out;
}

Array UnpWorldMap::get_routes() const {
	Array out;
	for (const Route &r : m_map.politics().routes) {
		Dictionary d;
		d["kind"] = route_kind_name(RouteKind(r.kind));
		PackedVector2Array points;
		for (std::size_t k = 0; k + 1 < r.points.size(); k += 2) {
			points.push_back(km(r.points[k], r.points[k + 1]));
		}
		d["points"] = points;
		out.push_back(d);
	}
	return out;
}

int UnpWorldMap::get_nation_at(const Vector2 &position_km) const {
	const int res = m_map.resolution();
	if (res <= 0 || !m_map.is_land(position_km.x, position_km.y)) {
		return 0;
	}
	double x = position_km.x, y = position_km.y;
	const double side = m_map.side() / 1000.0;
	unp::worldgen::wrap_place(x, y, side);
	const int px = std::clamp(int((x / side + 0.5) * res), 0, res - 1);
	const int py = std::clamp(int((y / side + 0.5) * res), 0, res - 1);
	return m_map.nation()[std::size_t(py) * res + px];
}

Array UnpWorldMap::get_nation_borders() const {
	Array out;
	for (const std::vector<int> &of : nation_borders(m_map)) {
		PackedInt32Array ids;
		for (const int id : of) {
			ids.push_back(id);
		}
		out.push_back(ids);
	}
	return out;
}

void UnpWorldMap::generate_politics(int kind, int difficulty, int great_powers, int minor_nations) {
	ERR_FAIL_COND_MSG(m_map.empty(), "UnpWorldMap.generate_politics: no map.");
	m_map.settings_for_politics(kind, difficulty, great_powers, minor_nations);
	unp::worldgen::generate_politics(m_map, WorldKind(m_map.settings().kind), Difficulty(m_map.settings().difficulty), m_map.settings().seed);
	++m_revision;
}

void UnpWorldMap::derive_politics() {
	ERR_FAIL_COND_MSG(m_map.empty(), "UnpWorldMap.derive_politics: no map.");
	unp::worldgen::derive_politics(m_map);
	m_map.politics().problems = check_politics(m_map);
	++m_revision;
}

Ref<Image> UnpWorldMap::to_politics_image(int width) const {
	ERR_FAIL_COND_V_MSG(m_map.empty() || width < 2 || width % 2 != 0, Ref<Image>(), "UnpWorldMap.to_politics_image: no map, or a bad width.");
	Ref<Image> image = to_picture(unp::worldgen::WorldMap::unrolled(politics_rgba(m_map), m_map.resolution(), width), width, width / 2);
	image->generate_mipmaps();
	return image;
}

void UnpWorldMap::update_politics_picture() {
	ERR_FAIL_COND_MSG(m_map.empty(), "UnpWorldMap.update_politics_picture: no map.");
	if (m_politics_image.is_null() || m_politics_revision != m_revision) {
		m_politics_image = to_politics_image(2048);
		m_politics_revision = m_revision;
	}
}

Ref<Image> UnpWorldMap::get_politics_picture() {
	if (!m_map.empty()) {
		update_politics_picture();
	}
	return m_politics_image;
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
