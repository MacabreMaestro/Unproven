#pragma once
// The world's ground for GDScript (see core/worldgen/world_surface.h). Create one per world and
// give it to UnpPhysicsWorld.set_ground() and UnpTerrainView.set_surface().
// Positions here are world metres from the map centre (64-bit numbers), not scene positions.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <godot_cpp/variant/color.hpp>

#include "core/worldgen/world_surface.h"
#include "core/worldgen/forest.h"
#include "gdext/resources/unp_world_map.h"

#include <memory>

namespace unp::gdext {
using namespace godot;

class UnpWorldSurface : public RefCounted {
	GDCLASS(UnpWorldSurface, RefCounted)

public:
	// Copies what it needs: painting on the map afterwards doesn't change the ground.
	bool create(const Ref<UnpWorldMap> &map);
	// The same on a few threads only: slower, but the game stays smooth meanwhile.
	bool create_in_background(const Ref<UnpWorldMap> &map);
	bool is_created() const { return m_surface != nullptr; }
	double get_height(double x, double z) const;
	// r rock, g desert, b arctic, a cliff; grassland is what is left.
	Color get_materials(double x, double z) const;
	// Each: {x, z (metres), rim, floor (heights of the crater's rim and floor), crater, radius
	// (metres)}.
	Array get_volcanoes() const;

	// The trees (not bushes) within `radius` metres of a place, five numbers each: x, height of the
	// ground, z, the trunk's radius, the tree's height (all metres). For physics; the same trees
	// UnpForestView draws.
	PackedFloat64Array get_trees(double x, double z, double radius) const;
	// Trunks that lie on the ground there: x, height of the ground, z, radius, length, yaw, tilt (radians:
	// how far its own +x points up) each.
	PackedFloat64Array get_fallen_trunks(double x, double z, double radius) const;
	// The faces of a kind of stone (ScatterMeshes.Stone) at size 1, three corners each, anticlockwise from outside.
	static PackedVector3Array get_stone_shape(int kind);
	// Bushes, ferns and undergrowth there: x, height of the ground, z, height each.
	PackedFloat64Array get_bushes(double x, double z, double radius) const;
	// The crowns of trees and bushes that have leaves (no cacti, palms or dry desert bushes) within
	// `radius` metres, nearest first, at most `most`: seven numbers each: x, height of the ground, z,
	// the tree's height (metres), its kind (TreeKind, as tree_common.gdshaderinc), its own number
	// 0..1 and how arctic it stands 0..1. For the leaves that fall from them (FallingLeaves).
	PackedFloat64Array get_crowns(double x, double z, double radius, int64_t most) const;
	// Where trees and bushes are gone: x, z, half the sides, yaw, five numbers for each rectangle.
	// Not for get_forest_cover(), and not for a UnpForestView until it is told (refresh_clearings()).
	void set_clearings(const PackedFloat64Array &areas);
	const std::vector<unp::worldgen::Clearing> &clearings() const { return m_clearings; }
	// What people built (core/structures/structure_plan.h). Towns, works, airfields, roads and fronts: {kind
	// ("town", "site", "road", "front"), x, z (metres), radius, settlement, site, nation, laid_out}, in the order
	// that the numbers of structures go by.
	Array get_places() const;
	// What stands with its middle within `half` metres of a place east-west and north-south: {ids,
	// kinds, prepared, spots: x, altitude of the floor, z, sin and cos of where its front looks, rise along its own x and z: 7 numbers each}.
	// `wait`: false leaves out places that nobody has worked out yet (that can take a second or two).
	Dictionary get_structures(double x, double z, double half, bool wait) const;
	// The same for one of them, nearest to a place; empty if there is none of that number.
	// The same for those within `reach` metres of something that moves. Of each: where it is (x, altitude, z), where
	// it will be (x, z) and its radius. Only what is laid out already.
	Dictionary get_structures_near(const PackedFloat64Array &ways, double reach) const;
	// Ids of those that reach into rectangles: x, z, half their sides, yaw of each (as set_clearings()).
	PackedInt64Array get_structures_in(const PackedFloat64Array &areas) const;
	double get_built(double x, double z) const; // SurfacePoint::built
	// Towns, roads and so on that nobody came near yet (laying one out can take a second or two), and doing so.
	PackedInt32Array get_places_to_lay_out(double x, double z, double within) const;
	void lay_out(int place) const; // any thread
	// One by its id. Lays out its place first, which takes a while for a city: see is_structure_known().
	bool is_structure_known(int64_t id) const;
	Dictionary get_structure(int64_t id, double x, double z) const;
	// What one bumps into, in the thing's own frame: for each convex piece how many corners it has (x), then those.
	// As UnpPhysicsWorld.add_static_pieces() takes them.
	static int get_plan_version(); // ids mean the same only within one
	static PackedVector3Array get_structure_solids(int kind, bool ruin);
	// Woods there, 0..1 (how much of the ground trees cover).
	double get_forest_cover(double x, double z) const;
	// What may live there, all at once: height of the ground, level of the lake or river there (or -1e5),
	// woods, rainforest, arctic, desert, and wet ground, 0..1 each.
	PackedFloat32Array get_habitat(double x, double z) const;

	// Every lake: {x, z, radius, level, depth (metres), kind ("clear", "frozen", "oasis")}.
	Array get_lakes() const;
	// The way of one river (its place in get_rivers() / 6): x, z, level, half the width, four numbers for each point.
	PackedFloat64Array get_river_course(int64_t river) const;
	// How a river begins and ends: spring (rises from the ground), mouth (ends in the sea), joins
	// (half the width of the river it runs into; 0 if none).
	Dictionary get_river_ends(int64_t river) const;
	// Caves in reefs on the sea floor around a place: {x, z, radius, base, room, way, triangles, hulls}, points from
	// (x, sea level, z); `hulls`: convex pieces of 8 points.
	Array get_cave_roofs(double x, double z, double radius) const;
	// Places down every river, six numbers each: x, z, level, half its width, how steeply it falls
	// there, 1 = arctic.
	PackedFloat64Array get_rivers() const;
	// What ground_point() knows about water there: x wet (0..1, mud), y level of the lake or river
	// above the ground (or -1e5), z oasis, w frozen lake.
	Vector4 get_wetness(double x, double z) const;
	// The water's edge around a place, up to `reach` metres away in each of `ways` directions, eight
	// numbers each: kind (0 sea, 1 lake, 2 river), x, z, level, the way out to the water (x, z),
	// speed (of a river, m/s), 1 = a river that only runs in summer. May be called from any thread.
	PackedFloat64Array get_waterside(double x, double z, double reach, int ways) const;
	// The lakes and rivers of a square as a mesh for inland_water.gdshader, places from its corner:
	// {arrays, format, low, high}, or empty. May run on any thread.
	Dictionary make_water(double x, double z, double side, double step, double narrowest, double cell) const;

	// Depth of the sea at resolution^2 points `step` metres apart around (x, z), for the waves: L8,
	// 255 = 64 m or more, 0 = land. May run on any thread.
	Ref<Image> make_depths(double x, double z, double step, int resolution) const;
	// The same way: red = height of the ground above the sea, green = metres out from the shore (below
	// 0 on land), as half floats (core/worldgen/shore.h).
	Ref<Image> make_shore(double x, double z, double step, int resolution) const;

	// Textures for the clouds above it (core/worldgen/clouds.h): L8, cover as one image, billows
	// as the layers of a 3D texture.
	// Rivers, lakes and volcanoes for the map editor: the arrays of one mesh for
	// map_details.gdshader, which says what is in them.
	Array make_map_details() const;
	// How many rivers or lakes there are, whichever are more.
	int count_map_details() const;
	static Ref<Image> make_cloud_cover(int64_t seed, int resolution);
	static TypedArray<Image> make_cloud_billows(int64_t seed, int resolution);

	const std::shared_ptr<const unp::worldgen::WorldSurface> &surface() const { return m_surface; }

protected:
	static void _bind_methods();

private:
	// Blocks of trees asked for lately, newest last (get_trees).
	mutable std::vector<std::pair<unp::worldgen::ScatterKey, std::vector<unp::worldgen::TreeItem>>> m_tree_blocks;
	PackedFloat64Array trunks(double x, double z, double radius, bool fallen) const;
	const std::vector<unp::worldgen::TreeItem> &tree_block(int bx, int bz) const;
	std::shared_ptr<const unp::worldgen::WorldSurface> m_surface;
	std::vector<unp::worldgen::Clearing> m_clearings;
};

} // namespace unp::gdext
