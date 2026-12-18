#pragma once
// The world's ground for GDScript (see core/worldgen/world_surface.h). Create one per world and
// give it to UnpPhysicsWorld.set_ground() and UnpTerrainView.set_surface().
// Positions here are world metres from the map centre (64-bit numbers), not scene positions.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <godot_cpp/variant/color.hpp>

#include "core/worldgen/world_surface.h"
#include "gdext/resources/unp_world_map.h"

#include <memory>

namespace unp::gdext {
using namespace godot;

class UnpWorldSurface : public RefCounted {
	GDCLASS(UnpWorldSurface, RefCounted)

public:
	// Copies what it needs: painting on the map afterwards doesn't change the ground.
	bool create(const Ref<UnpWorldMap> &map);
	bool is_created() const { return m_surface != nullptr; }
	double get_height(double x, double z) const;
	// r rock, g desert, b arctic, a cliff; grassland is what is left.
	Color get_materials(double x, double z) const;
	// Each: {x, z (metres), rim, floor (heights of the crater's rim and floor), crater, radius
	// (metres), kind ("strato", "shield", "cinder")}.
	Array get_volcanoes() const;

	// Depth of the sea at resolution^2 points `step` metres apart around (x, z), for the waves: L8,
	// 255 = 64 m or more, 0 = land. May run on any thread.
	Ref<Image> make_depths(double x, double z, double step, int resolution) const;

	// Textures for the clouds above it (core/worldgen/clouds.h): L8, cover as one image, billows
	// as the layers of a 3D texture.
	static Ref<Image> make_cloud_cover(int64_t seed, int resolution);
	static TypedArray<Image> make_cloud_billows(int64_t seed, int resolution);

	const std::shared_ptr<const unp::worldgen::WorldSurface> &surface() const { return m_surface; }

protected:
	static void _bind_methods();

private:
	std::shared_ptr<const unp::worldgen::WorldSurface> m_surface;
};

} // namespace unp::gdext
