#include "gdext/resources/unp_world_surface.h"

#include "core/structures/structure_plan.h"
#include "core/worldgen/waterside.h"
#include "core/worldgen/shore.h"
#include "core/worldgen/clouds.h"
#include "core/worldgen/forest.h"
#include "core/worldgen/net.h"
#include "core/worldgen/parallel.h"
#include "core/worldgen/scatter.h"
#include "core/worldgen/stone_shape.h"

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <numeric>
#include <thread>
#include <vector>

namespace unp::gdext {

void UnpWorldSurface::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "map"), &UnpWorldSurface::create);
	ClassDB::bind_method(D_METHOD("create_in_background", "map"), &UnpWorldSurface::create_in_background);
	ClassDB::bind_method(D_METHOD("is_created"), &UnpWorldSurface::is_created);
	ClassDB::bind_method(D_METHOD("get_height", "x", "z"), &UnpWorldSurface::get_height);
	ClassDB::bind_method(D_METHOD("get_materials", "x", "z"), &UnpWorldSurface::get_materials);
	ClassDB::bind_method(D_METHOD("get_lakes"), &UnpWorldSurface::get_lakes);
	ClassDB::bind_method(D_METHOD("get_rivers"), &UnpWorldSurface::get_rivers);
	ClassDB::bind_method(D_METHOD("get_river_course", "river"), &UnpWorldSurface::get_river_course);
	ClassDB::bind_method(D_METHOD("get_river_ends", "river"), &UnpWorldSurface::get_river_ends);
	ClassDB::bind_method(D_METHOD("get_cave_roofs", "x", "z", "radius"), &UnpWorldSurface::get_cave_roofs);
	ClassDB::bind_method(D_METHOD("get_wetness", "x", "z"), &UnpWorldSurface::get_wetness);
	ClassDB::bind_method(D_METHOD("get_waterside", "x", "z", "reach", "ways"), &UnpWorldSurface::get_waterside);
	ClassDB::bind_method(D_METHOD("make_water", "x", "z", "side", "step", "narrowest", "cell"), &UnpWorldSurface::make_water);
	ClassDB::bind_method(D_METHOD("get_volcanoes"), &UnpWorldSurface::get_volcanoes);
	ClassDB::bind_method(D_METHOD("set_clearings", "areas"), &UnpWorldSurface::set_clearings);
	ClassDB::bind_method(D_METHOD("get_trees", "x", "z", "radius"), &UnpWorldSurface::get_trees);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("get_stone_shape", "kind"), &UnpWorldSurface::get_stone_shape);
	ClassDB::bind_method(D_METHOD("get_fallen_trunks", "x", "z", "radius"), &UnpWorldSurface::get_fallen_trunks);
	ClassDB::bind_method(D_METHOD("get_bushes", "x", "z", "radius"), &UnpWorldSurface::get_bushes);
	ClassDB::bind_method(D_METHOD("get_crowns", "x", "z", "radius", "most"), &UnpWorldSurface::get_crowns);
	ClassDB::bind_method(D_METHOD("get_places"), &UnpWorldSurface::get_places);
	ClassDB::bind_method(D_METHOD("get_structures", "x", "z", "half", "wait"), &UnpWorldSurface::get_structures);
	ClassDB::bind_method(D_METHOD("get_structures_near", "ways", "reach"), &UnpWorldSurface::get_structures_near);
	ClassDB::bind_method(D_METHOD("get_structures_in", "areas"), &UnpWorldSurface::get_structures_in);
	ClassDB::bind_method(D_METHOD("get_places_to_lay_out", "x", "z", "within"), &UnpWorldSurface::get_places_to_lay_out);
	ClassDB::bind_method(D_METHOD("lay_out", "place"), &UnpWorldSurface::lay_out);
	ClassDB::bind_method(D_METHOD("is_structure_known", "id"), &UnpWorldSurface::is_structure_known);
	ClassDB::bind_method(D_METHOD("get_built", "x", "z"), &UnpWorldSurface::get_built);
	ClassDB::bind_method(D_METHOD("get_structure", "id", "x", "z"), &UnpWorldSurface::get_structure);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("get_plan_version"), &UnpWorldSurface::get_plan_version);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("get_structure_solids", "kind", "ruin"), &UnpWorldSurface::get_structure_solids);
	ClassDB::bind_method(D_METHOD("get_forest_cover", "x", "z"), &UnpWorldSurface::get_forest_cover);
	ClassDB::bind_method(D_METHOD("get_habitat", "x", "z"), &UnpWorldSurface::get_habitat);
	ClassDB::bind_method(D_METHOD("make_depths", "x", "z", "step", "resolution"), &UnpWorldSurface::make_depths);
	ClassDB::bind_method(D_METHOD("make_shore", "x", "z", "step", "resolution"), &UnpWorldSurface::make_shore);
	ClassDB::bind_method(D_METHOD("count_map_details"), &UnpWorldSurface::count_map_details);
	ClassDB::bind_method(D_METHOD("make_map_details"), &UnpWorldSurface::make_map_details);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_cloud_cover", "seed", "resolution"), &UnpWorldSurface::make_cloud_cover);
	ClassDB::bind_static_method("UnpWorldSurface", D_METHOD("make_cloud_billows", "seed", "resolution"), &UnpWorldSurface::make_cloud_billows);
}

bool UnpWorldSurface::create(const Ref<UnpWorldMap> &map) {
	ERR_FAIL_COND_V_MSG(map.is_null() || !map->is_generated(), false, "UnpWorldSurface.create: map not generated.");
	m_surface = std::make_shared<const unp::worldgen::WorldSurface>(map->world_map());
	m_tree_blocks.clear();
	return true;
}

bool UnpWorldSurface::create_in_background(const Ref<UnpWorldMap> &map) {
	const int before = unp::worldgen::parallel_threads;
	unp::worldgen::parallel_threads = std::clamp(int(std::thread::hardware_concurrency()) / 3, 1, 6);
	const bool done = create(map);
	unp::worldgen::parallel_threads = before;
	return done;
}

Array UnpWorldSurface::get_places() const {
	ERR_FAIL_COND_V_MSG(!m_surface, Array(), "UnpWorldSurface: call create() first.");
	static const char *kNames[] = { "town", "site", "road", "front" };
	Array out;
	const unp::structures::StructurePlan &plan = m_surface->structures();
	for (std::size_t i = 0; i < plan.place_count(); ++i) {
		const unp::structures::StructurePlan::Place &p = plan.place(i);
		const bool town = p.kind == unp::structures::PlaceKind::Town;
		Dictionary d;
		d["kind"] = kNames[int(p.kind)];
		d["x"] = town ? p.town_x : p.x;
		d["z"] = town ? p.town_z : p.z;
		d["radius"] = town ? p.radius : p.reach;
		d["settlement"] = p.settlement;
		d["site"] = p.site;
		d["nation"] = p.nation;
		d["laid_out"] = plan.is_laid_out(i);
		out.push_back(d);
	}
	return out;
}

namespace {
Dictionary describe_structures(const std::vector<unp::structures::Standing> &found) {
	PackedInt64Array ids;
	PackedByteArray kinds, prepared;
	PackedFloat64Array spots;
	ids.resize(int64_t(found.size())), kinds.resize(int64_t(found.size())), prepared.resize(int64_t(found.size())), spots.resize(int64_t(found.size()) * 7);
	for (std::size_t i = 0; i < found.size(); ++i) {
		const unp::structures::Standing &s = found[i];
		const double spot[7] = { s.x, s.what->y, s.z, s.sin, s.cos, s.what->roll, s.what->pitch };
		ids.ptrw()[i] = int64_t(s.id);
		kinds.ptrw()[i] = std::uint8_t(s.what->kind);
		prepared.ptrw()[i] = s.what->prepared ? 1 : 0;
		std::copy(spot, spot + 7, spots.ptrw() + i * 7);
	}
	Dictionary out;
	out["ids"] = ids;
	out["kinds"] = kinds;
	out["prepared"] = prepared;
	out["spots"] = spots;
	return out;
}
} // namespace

Dictionary UnpWorldSurface::get_structures(double x, double z, double half, bool wait) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Dictionary(), "UnpWorldSurface: call create() first.");
	std::vector<unp::structures::Standing> found;
	m_surface->structures().in_square(x - half, z - half, half * 2.0, found, wait);
	return describe_structures(found);
}

namespace {
// The ground one covers, seen from a place: how far it is from a way (a point and where it leads).
struct Ground {
	double x, z;
	float sin, cos, x0, x1, z0, z1;
	explicit Ground(const unp::structures::Standing &s) :
			x(s.x), z(s.z), sin(s.sin), cos(s.cos) {
		const unp::structures::Shape &shape = unp::structures::model(s.what->kind).whole;
		x0 = shape.lo.x, x1 = shape.hi.x, z0 = shape.lo.z, z1 = shape.hi.z;
	}
	float away(double px, double pz) const {
		const float dx = float(px - x), dz = float(pz - z);
		const float u = dx * cos - dz * sin, v = dx * sin + dz * cos;
		const float a = std::max({ x0 - u, u - x1, 0.0f }), b = std::max({ z0 - v, v - z1, 0.0f });
		return std::sqrt(a * a + b * b);
	}
};
constexpr double kWidest = 40.0; // metres from the middle of a structure to its corner, at most
} // namespace

Dictionary UnpWorldSurface::get_structures_near(const PackedFloat64Array &ways, double reach) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Dictionary(), "UnpWorldSurface: call create() first.");
	ERR_FAIL_COND_V_MSG(ways.size() % 6 != 0, Dictionary(), "get_structures_near: six numbers for each.");
	std::vector<unp::structures::Standing> found, near;
	std::vector<unp::structures::StructureId> taken;
	for (int64_t i = 0; i < ways.size(); i += 6) {
		const double x = ways[i], y = ways[i + 1], z = ways[i + 2], to_x = ways[i + 3], to_z = ways[i + 4], radius = ways[i + 5];
		const double half = std::max(std::fabs(to_x - x), std::fabs(to_z - z)) * 0.5 + radius + reach + kWidest;
		near.clear();
		m_surface->structures().in_square((x + to_x) * 0.5 - half, (z + to_z) * 0.5 - half, half * 2.0, near, false);
		for (const unp::structures::Standing &s : near) {
			if (y - radius > double(s.what->y + unp::structures::model(s.what->kind).whole.hi.y) + reach) {
				continue; // flies over it
			}
			const Ground ground(s);
			const auto away = [&](double t) { return ground.away(x + (to_x - x) * t, z + (to_z - z) * t); };
			double low = 0.0, high = 1.0; // between them it is nearest
			for (int k = 0; k < 12 && (to_x != x || to_z != z); ++k) {
				const double a = low + (high - low) / 3.0, b = high - (high - low) / 3.0;
				if (away(a) < away(b)) {
					high = b;
				} else {
					low = a;
				}
			}
			if (double(away((low + high) * 0.5)) < radius + reach && std::find(taken.begin(), taken.end(), s.id) == taken.end()) {
				taken.push_back(s.id);
				found.push_back(s);
			}
		}
	}
	return describe_structures(found);
}

PackedInt64Array UnpWorldSurface::get_structures_in(const PackedFloat64Array &areas) const {
	PackedInt64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	ERR_FAIL_COND_V_MSG(areas.size() % 5 != 0, out, "get_structures_in: five numbers for each.");
	std::vector<unp::structures::Standing> near;
	for (int64_t i = 0; i < areas.size(); i += 5) {
		const double x = areas[i], z = areas[i + 1];
		const float half_x = float(areas[i + 2]), half_z = float(areas[i + 3]), sin = float(std::sin(areas[i + 4])), cos = float(std::cos(areas[i + 4]));
		const double half = double(half_x + half_z) + kWidest;
		near.clear();
		m_surface->structures().in_square(x - half, z - half, half * 2.0, near);
		for (const unp::structures::Standing &s : near) {
			const Ground ground(s);
			const float mx = (ground.x0 + ground.x1) * 0.5f, mz = (ground.z0 + ground.z1) * 0.5f;
			const unp::structures::Drafter::Rect one{ float(s.x - x) + mx * s.cos + mz * s.sin, float(s.z - z) - mx * s.sin + mz * s.cos, s.sin, s.cos, (ground.x1 - ground.x0) * 0.5f, (ground.z1 - ground.z0) * 0.5f };
			if (unp::structures::Drafter::overlap({ 0.0f, 0.0f, sin, cos, half_x, half_z }, one, 0.0f)) {
				out.push_back(int64_t(s.id));
			}
		}
	}
	return out;
}

double UnpWorldSurface::get_built(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, 0.0, "UnpWorldSurface: call create() first.");
	return double(m_surface->sample(x, z).built);
}

int UnpWorldSurface::get_plan_version() { return unp::structures::kPlanVersion; }

PackedInt32Array UnpWorldSurface::get_places_to_lay_out(double x, double z, double within) const {
	PackedInt32Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const unp::structures::StructurePlan &plan = m_surface->structures();
	for (const unp::structures::StructurePlan::Near &near : plan.places_in(x - within, z - within, within * 2.0)) {
		if (!plan.is_laid_out(near.place)) {
			out.push_back(int32_t(near.place));
		}
	}
	return out;
}

void UnpWorldSurface::lay_out(int place) const {
	ERR_FAIL_COND_MSG(!m_surface, "UnpWorldSurface: call create() first.");
	ERR_FAIL_INDEX(std::size_t(place), m_surface->structures().place_count());
	m_surface->structures().layout(std::size_t(place));
}

bool UnpWorldSurface::is_structure_known(int64_t id) const {
	ERR_FAIL_COND_V_MSG(!m_surface, false, "UnpWorldSurface: call create() first.");
	const std::size_t place = std::size_t(unp::structures::place_of(unp::structures::StructureId(id)));
	return id >= 0 && place < m_surface->structures().place_count() && m_surface->structures().is_laid_out(place);
}

Dictionary UnpWorldSurface::get_structure(int64_t id, double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Dictionary(), "UnpWorldSurface: call create() first.");
	unp::structures::Standing found;
	if (id < 0 || !m_surface->structures().find(unp::structures::StructureId(id), x, z, found)) {
		return Dictionary();
	}
	return describe_structures({ found });
}

PackedVector3Array UnpWorldSurface::get_structure_solids(int kind, bool ruin) {
	ERR_FAIL_INDEX_V(kind, unp::structures::kKinds, PackedVector3Array());
	const unp::structures::Model &m = unp::structures::model(unp::structures::Kind(kind));
	PackedVector3Array out;
	for (const unp::structures::Solid &solid : (ruin ? m.ruin : m.whole).solids) {
		std::vector<unp::structures::V3> corners = solid.corners();
		// (A cylinder has more, a ramp fewer.)
		const std::size_t each = corners.size();
		out.push_back(Vector3(float(each), 0.0f, 0.0f));
		for (const unp::structures::V3 &p : corners) {
			out.push_back(Vector3(p.x, p.y, p.z));
		}
	}
	return out;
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

PackedFloat64Array UnpWorldSurface::get_waterside(double x, double z, double reach, int ways) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	for (const unp::worldgen::Waterside &edge : unp::worldgen::find_waterside(*m_surface, x, z, float(reach), ways)) {
		for (const double v : { double(edge.kind), edge.x, edge.z, double(edge.level), double(edge.out_x), double(edge.out_z), double(edge.speed), edge.arctic ? 1.0 : 0.0 }) {
			out.push_back(v);
		}
	}
	return out;
}

Dictionary UnpWorldSurface::get_river_ends(int64_t river) const {
	Dictionary out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	ERR_FAIL_INDEX_V(river, int64_t(m_surface->waters().rivers().size()), out);
	const unp::worldgen::River &r = m_surface->waters().rivers()[std::size_t(river)];
	out["spring"] = r.spring;
	out["mouth"] = r.mouth;
	out["joins"] = r.joins;
	return out;
}

PackedFloat64Array UnpWorldSurface::get_river_course(int64_t river) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	ERR_FAIL_INDEX_V(river, int64_t(m_surface->waters().rivers().size()), out);
	const unp::worldgen::Course &course = m_surface->waters().course(std::size_t(river));
	for (std::size_t i = 0; i < course.main; ++i) {
		const unp::worldgen::Course::Point &p = course.points[i];
		for (const double v : { p.x, p.z, double(p.level), double(p.half) }) {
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

Dictionary UnpWorldSurface::make_water(double x, double z, double side, double step, double narrowest, double cell) const {
	Dictionary out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const unp::worldgen::WaterMesh mesh = m_surface->waters().mesh(x, z, side, std::max(step, 1.0), float(narrowest), [this](double at_x, double at_z) { return m_surface->height(at_x, at_z); }, float(cell));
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
	arrays[Mesh::ARRAY_CUSTOM2] = floats(mesh.way);
	arrays[Mesh::ARRAY_INDEX] = indices;
	out["arrays"] = arrays;
	out["format"] = (int64_t(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT) | (int64_t(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM1_SHIFT) |
			(int64_t(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM2_SHIFT);
	out["low"] = mesh.lowest;
	out["high"] = mesh.highest;
	return out;
}

void UnpWorldSurface::set_clearings(const PackedFloat64Array &areas) {
	m_clearings.clear();
	for (int64_t i = 0; i + 4 < areas.size(); i += 5) {
		m_clearings.push_back({ areas[i], areas[i + 1], areas[i + 2], areas[i + 3], areas[i + 4] });
	}
}

PackedFloat64Array UnpWorldSurface::get_trees(double x, double z, double radius) const { return trunks(x, z, radius, false); }

PackedFloat64Array UnpWorldSurface::get_fallen_trunks(double x, double z, double radius) const { return trunks(x, z, radius, true); }

PackedVector3Array UnpWorldSurface::get_stone_shape(int kind) {
	PackedVector3Array out;
	ERR_FAIL_INDEX_V(kind, 4, out);
	const unp::worldgen::StoneShape &shape = unp::worldgen::stone_shape(unp::worldgen::ScatterKind(int(unp::worldgen::ScatterKind::RoundStone) + kind));
	for (const unp::worldgen::StoneShape::Triangle &t : shape.triangles) {
		for (const int corner : { t.a, t.b, t.c }) {
			const unp::worldgen::StoneShape::Point &p = shape.points[std::size_t(corner)];
			out.push_back(Vector3(p.x, p.y, p.z));
		}
	}
	return out;
}

PackedFloat64Array UnpWorldSurface::trunks(double x, double z, double radius, bool fallen) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	constexpr double kBlock = unp::worldgen::kTreeBlock;
	radius = std::clamp(radius, 0.0, 200.0);
	for (int bz = int(std::floor((z - radius) / kBlock)); bz <= int(std::floor((z + radius) / kBlock)); ++bz) {
		for (int bx = int(std::floor((x - radius) / kBlock)); bx <= int(std::floor((x + radius) / kBlock)); ++bx) {
			for (const unp::worldgen::TreeItem &tree : tree_block(bx, bz)) {
				const double tx = bx * kBlock + tree.x;
				const double tz = bz * kBlock + tree.z;
				const double r = unp::worldgen::trunk_radius(tree);
				const bool lies = unp::worldgen::is_log(tree.kind, tree.variant);
				if (r > 0.0 && lies == fallen && (tx - x) * (tx - x) + (tz - z) * (tz - z) < radius * radius &&
						std::none_of(m_clearings.begin(), m_clearings.end(), [&](const unp::worldgen::Clearing &area) { return area.holds(tx, tz); })) {
					for (const double v : { tx, double(tree.y), tz, r, double(tree.height) }) {
						out.push_back(v);
					}
					if (fallen) {
						out.push_back(double(tree.yaw));
						out.push_back(double(tree.tilt));
					}
				}
			}
		}
	}
	return out;
}

PackedFloat64Array UnpWorldSurface::get_bushes(double x, double z, double radius) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	constexpr double kBlock = unp::worldgen::kTreeBlock;
	radius = std::clamp(radius, 0.0, 200.0);
	for (int bz = int(std::floor((z - radius) / kBlock)); bz <= int(std::floor((z + radius) / kBlock)); ++bz) {
		for (int bx = int(std::floor((x - radius) / kBlock)); bx <= int(std::floor((x + radius) / kBlock)); ++bx) {
			for (const unp::worldgen::TreeItem &bush : tree_block(bx, bz)) {
				const double at_x = bx * kBlock + bush.x;
				const double at_z = bz * kBlock + bush.z;
				if (unp::worldgen::is_bush(bush.kind) && bush.kind != unp::worldgen::TreeKind::Dead && (at_x - x) * (at_x - x) + (at_z - z) * (at_z - z) < radius * radius &&
						std::none_of(m_clearings.begin(), m_clearings.end(), [&](const unp::worldgen::Clearing &area) { return area.holds(at_x, at_z); })) {
					for (const double v : { at_x, double(bush.y), at_z, double(bush.height) }) {
						out.push_back(v);
					}
				}
			}
		}
	}
	return out;
}

// The trees of one block, built once and kept a while (the last few hundred asked for).
const std::vector<unp::worldgen::TreeItem> &UnpWorldSurface::tree_block(int bx, int bz) const {
	constexpr std::size_t kKept = 256;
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
	return found->second;
}

PackedFloat64Array UnpWorldSurface::get_crowns(double x, double z, double radius, int64_t most) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	using unp::worldgen::TreeKind;
	constexpr double kBlock = unp::worldgen::kTreeBlock;
	radius = std::clamp(radius, 0.0, 200.0);
	struct Crown {
		double distance;
		std::array<double, 7> values;
	};
	std::vector<Crown> found;
	for (int bz = int(std::floor((z - radius) / kBlock)); bz <= int(std::floor((z + radius) / kBlock)); ++bz) {
		for (int bx = int(std::floor((x - radius) / kBlock)); bx <= int(std::floor((x + radius) / kBlock)); ++bx) {
			for (const unp::worldgen::TreeItem &tree : tree_block(bx, bz)) {
				if (tree.kind == TreeKind::Cactus || tree.kind == TreeKind::Palm || tree.kind == TreeKind::DryBush || tree.kind >= TreeKind::Fern) {
					continue;
				}
				const double tx = bx * kBlock + tree.x;
				const double tz = bz * kBlock + tree.z;
				const double d = (tx - x) * (tx - x) + (tz - z) * (tz - z);
				if (d < radius * radius &&
						std::none_of(m_clearings.begin(), m_clearings.end(), [&](const unp::worldgen::Clearing &area) { return area.holds(tx, tz); })) {
					found.push_back({ d, { tx, double(tree.y), tz, double(tree.height), double(int(tree.kind)), double(tree.chance), double(tree.arctic) } });
				}
			}
		}
	}
	const std::size_t kept = std::min(found.size(), std::size_t(std::max<int64_t>(most, 0)));
	std::partial_sort(found.begin(), found.begin() + kept, found.end(), [](const Crown &a, const Crown &b) { return a.distance < b.distance; });
	for (std::size_t i = 0; i < kept; ++i) {
		for (const double v : found[i].values) {
			out.push_back(v);
		}
	}
	return out;
}

double UnpWorldSurface::get_forest_cover(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, 0.0, "UnpWorldSurface: call create() first.");
	return double(unp::worldgen::forest_cover(*m_surface, x, z, m_surface->sample(x, z), 0.0f));
}

PackedFloat32Array UnpWorldSurface::get_habitat(double x, double z) const {
	PackedFloat32Array out;
	out.resize(7);
	ERR_FAIL_COND_V_MSG(!m_surface, out, "UnpWorldSurface: call create() first.");
	const unp::worldgen::SurfacePoint p = m_surface->sample(x, z);
	const float values[7] = { p.height, p.water, unp::worldgen::forest_cover(*m_surface, x, z, p, 0.0f), p.rainforest, p.arctic, p.desert, p.wet };
	std::copy(values, values + 7, out.ptrw());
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

Ref<Image> UnpWorldSurface::make_shore(double x, double z, double step, int resolution) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Ref<Image>(), "UnpWorldSurface: call create() first.");
	ERR_FAIL_COND_V(resolution < 4 || resolution > 1024, Ref<Image>());
	const std::vector<unp::worldgen::ShorePoint> points = unp::worldgen::measure_shore(*m_surface, x, z, step, resolution);
	static_assert(sizeof(unp::worldgen::ShorePoint) == 2 * sizeof(float));
	PackedByteArray bytes;
	bytes.resize(int64_t(points.size() * sizeof(points[0])));
	std::memcpy(bytes.ptrw(), points.data(), std::size_t(bytes.size()));
	Ref<Image> out = Image::create_from_data(resolution, resolution, false, Image::FORMAT_RGF, bytes);
	out->convert(Image::FORMAT_RGH);
	return out;
}

int UnpWorldSurface::count_map_details() const {
	return m_surface ? int(std::max(m_surface->waters().rivers().size(), m_surface->waters().lakes().size())) : 0;
}

Array UnpWorldSurface::make_map_details() const {
	ERR_FAIL_COND_V_MSG(!m_surface, Array(), "UnpWorldSurface: call create() first.");
	using unp::worldgen::Lake;
	using unp::worldgen::River;
	const unp::worldgen::Waters &waters = m_surface->waters();
	const double side = m_surface->size();
	const double pixel = side / 1024.0;
	const double radius = unp::worldgen::circumference_km(side) * 1000.0 / (2.0 * unp::kPi); // of the world
	PackedVector2Array vertices;
	PackedVector2Array uv;
	PackedColorArray colors;
	PackedFloat32Array own, other;
	PackedInt32Array indices;
	const auto direction = [side](double x, double z) { return unp::worldgen::net_direction(x / side, z / side); };
	const auto add = [&](const unp::Vec3d &at, const unp::Vec3d &beside, float way, float importance, float size, const Color &color) {
		vertices.push_back(Vector2());
		uv.push_back(Vector2(size, 0.0f));
		colors.push_back(color);
		for (const double v : { at.x, at.y, at.z, double(way) }) {
			own.push_back(float(v));
		}
		for (const double v : { beside.x, beside.y, beside.z, double(importance) }) {
			other.push_back(float(v));
		}
		return int32_t(vertices.size()) - 1;
	};
	const auto triangle = [&](int32_t a, int32_t b, int32_t c) {
		for (const int32_t i : { a, b, c }) {
			indices.push_back(i);
		}
	};
	// 0..1, by how many are smaller.
	const auto ranks = [](const std::vector<float> &sizes) {
		std::vector<std::size_t> order(sizes.size());
		std::iota(order.begin(), order.end(), std::size_t(0));
		std::sort(order.begin(), order.end(), [&](std::size_t a, std::size_t b) { return sizes[a] < sizes[b]; });
		std::vector<float> rank(sizes.size());
		for (std::size_t k = 0; k < order.size(); ++k) {
			rank[order[k]] = (float(k) + 1.0f) / float(order.size());
		}
		return rank;
	};

	const Color water(0.27f, 0.58f, 0.86f);
	const Color ice(0.56f, 0.76f, 0.92f);
	std::vector<float> sizes;
	for (const River &river : waters.rivers()) {
		sizes.push_back(river.to);
	}
	std::vector<float> rank = ranks(sizes);
	for (std::size_t n = 0; n < waters.rivers().size(); ++n) {
		const River &river = waters.rivers()[n];
		if (river.traced < 2) {
			continue;
		}
		const float importance = river.drawn ? 1.0f : rank[n];
		std::vector<unp::Vec3d> way;
		for (std::uint32_t k = 0; k < river.traced; ++k) {
			way.push_back(direction(waters.trace(river)[k * 2], waters.trace(river)[k * 2 + 1]));
		}
		for (int round = 0; round < 2; ++round) { // rounder than the pixels it was found on
			const std::vector<unp::Vec3d> was = way;
			for (std::size_t k = 1; k + 1 < way.size(); ++k) {
				way[k] = (was[k - 1] * 0.25 + was[k] * 0.5 + was[k + 1] * 0.25).normalized();
			}
		}
		const Color color = river.arctic ? water.lerp(ice, 0.35f) : water;
		for (std::size_t k = 0; k < way.size(); ++k) {
			const unp::Vec3d ahead = k + 1 < way.size() ? way[k + 1] : way[k] * 2.0 - way[k - 1];
			const float half = river.from + (river.to - river.from) * float(k) / float(way.size() - 1);
			const int32_t i = add(way[k], ahead, 1.0f, importance, float(half / radius), color);
			add(way[k], ahead, -1.0f, importance, float(half / radius), color);
			if (k > 0) {
				triangle(i - 2, i - 1, i);
				triangle(i - 1, i + 1, i);
			}
		}
	}

	sizes.clear();
	for (const Lake &lake : waters.lakes()) {
		sizes.push_back(lake.radius);
	}
	rank = ranks(sizes);
	// Round things: a ring of corners around the middle.
	const auto disc = [&](double x, double z, double from, double to, float importance, const Color &inner, const Color &outer) {
		constexpr int kCorners = 14;
		const unp::Vec3d middle = direction(x, z);
		for (int k = 0; k <= kCorners; ++k) {
			const double angle = 2.0 * unp::kPi * k / kCorners;
			const int32_t i = add(direction(x + std::cos(angle) * from, z + std::sin(angle) * from), middle, 0.0f, importance, float(to / radius), inner);
			add(direction(x + std::cos(angle) * to, z + std::sin(angle) * to), middle, 0.0f, importance, float(to / radius), outer);
			if (k > 0) {
				triangle(i - 2, i - 1, i);
				triangle(i - 1, i + 1, i);
			}
		}
	};
	for (std::size_t n = 0; n < waters.lakes().size(); ++n) {
		const Lake &lake = waters.lakes()[n];
		const Color color = lake.kind == Lake::kFrozen ? ice : water;
		if (lake.kind == Lake::kOasis) {
			disc(lake.x, lake.z, 0.0, 2.2 * lake.radius, 0.35f * rank[n], Color(0.2f, 0.5f, 0.45f), Color(0.32f, 0.5f, 0.2f));
			continue;
		}
		const float importance = lake.basin >= 0 ? 1.0f : rank[n];
		const unp::Vec3d middle = direction(lake.x, lake.z);
		const int rows = std::clamp(int(8.0 * lake.radius / pixel), 6, 128);
		waters.lake_strips(lake, rows, [&](double x0, double z0, double x1, double z1) {
			const float size = float(lake.radius / radius);
			const double over = 0.3 * (z1 - z0); // strips overlap a little, so no seams show between them
			const int32_t i = add(direction(x0, z0 - over), middle, 0.0f, importance, size, color);
			add(direction(x1, z0 - over), middle, 0.0f, importance, size, color);
			add(direction(x0, z1 + over), middle, 0.0f, importance, size, color);
			add(direction(x1, z1 + over), middle, 0.0f, importance, size, color);
			triangle(i, i + 1, i + 2);
			triangle(i + 1, i + 3, i + 2);
		});
	}
	for (const unp::worldgen::Volcano &v : m_surface->volcanoes()) {
		// Dark rock round a dull ember: plain enough not to stand out more than the mountains.
		const Color rock(0.17f, 0.14f, 0.13f);
		disc(v.x, v.z, v.crater, 0.7 * v.radius, 0.97f, rock, Color(rock, 0.0f));
		disc(v.x, v.z, 0.0, v.crater, 0.97f, Color(0.55f, 0.24f, 0.1f), Color(0.36f, 0.14f, 0.08f));
	}
	Array out;
	if (indices.is_empty()) {
		return out;
	}
	out.resize(Mesh::ARRAY_MAX);
	out[Mesh::ARRAY_VERTEX] = vertices;
	out[Mesh::ARRAY_COLOR] = colors;
	out[Mesh::ARRAY_TEX_UV] = uv;
	out[Mesh::ARRAY_CUSTOM0] = own;
	out[Mesh::ARRAY_CUSTOM1] = other;
	out[Mesh::ARRAY_INDEX] = indices;
	return out;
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
