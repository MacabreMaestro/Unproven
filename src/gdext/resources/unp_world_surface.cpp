#include "gdext/resources/unp_world_surface.h"

#include <godot_cpp/core/class_db.hpp>

namespace unp::gdext {

void UnpWorldSurface::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "map"), &UnpWorldSurface::create);
	ClassDB::bind_method(D_METHOD("is_created"), &UnpWorldSurface::is_created);
	ClassDB::bind_method(D_METHOD("get_height", "x", "z"), &UnpWorldSurface::get_height);
	ClassDB::bind_method(D_METHOD("get_materials", "x", "z"), &UnpWorldSurface::get_materials);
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

Color UnpWorldSurface::get_materials(double x, double z) const {
	ERR_FAIL_COND_V_MSG(!m_surface, Color(), "UnpWorldSurface: call create() first.");
	const unp::worldgen::SurfacePoint p = m_surface->sample(x, z);
	return Color(p.rock, p.desert, p.arctic, p.cliff);
}

} // namespace unp::gdext
