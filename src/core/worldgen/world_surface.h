#pragma once
// The ground of the whole world: one continuous surface from the sea floor to the mountain tops.
//
// A mesh of triangles a few metres wide for a 400 km world would take terabytes, so nothing stores it. Height
// is a pure function of the world map (layers and seed) and the position instead: any part can be
// built at any moment, in any order, on any machine, and always comes out the same. Meshes,
// collision and gameplay all read it, so they agree to the last bit.
//
// Coordinates: metres from the centre of the map (the net, see net.h). The plane is endless: past
// the edges of the map the same world comes round again. Thread-safe once built.

#include "core/common/ground_source.h"

#include <cmath>
#include <memory>
#include "core/worldgen/relief.h"
#include "core/worldgen/sea_floor.h"
#include "core/worldgen/basins.h"
#include "core/worldgen/fjords.h"
#include "core/worldgen/waters.h"
#include "core/worldgen/world_map.h"

namespace unp::worldgen {

constexpr float kNoWater = -1e5f;

struct SurfacePoint {
	float height = 0.0f;
	// What the ground is made of, 0..1 each.
	float rock = 0.0f;
	float desert = 0.0f;
	float arctic = 0.0f;
	float rainforest = 0.0f;
	float cliff = 0.0f; // at a sheer coast: no beach sand here
	float crest = 0.0f;  // metres: where cliffs end at the top here (the rock's layers follow it)
	float rugged = 0.0f; // how mountainous the country around is
	float ice = 0.0f;    // on an ice shelf
	float wet = 0.0f;    // 0..1, the bed and banks of a river or lake: soft mud
	float oasis = 0.0f;  // green land around a puddle in the desert
	float frozen = 0.0f; // 1 on a lake that is frozen over
	float volcanic = 0.0f; // 1 on a volcano's black rock (its upper slopes and crater), where no stones lie
	float built = 0.0f;  // 0..1, people levelled the ground here: a street, a yard, a floor
	float settled = 0.0f; // 0..1, among the houses of a town: woods give way
	float water = kNoWater; // level of a lake or river standing above the ground here
};

// A volcano: a crater cut into the top of a mountain, where one was drawn on the map
// (Feature::Volcano; only on mountains, MapPainter), and at the top of some of the large mountain
// ranges (one or two on most worlds; place_volcanoes). Metres, on the map.
struct Volcano {
	double x, z;    // middle of the crater: the mountain's top
	float height;   // of the rim above the ground around the mountain's foot
	float radius;   // of the part of the mountain it shapes
	float crater;   // radius of the crater's rim
	float depth;    // of the crater below the rim
	float base;     // height of the ground around its foot
};

} // namespace unp::worldgen
namespace unp::structures {
class StructurePlan;
}
namespace unp::worldgen {

constexpr float kShelfReach = 22000.0f; // metres inland from a cold coast that an ice shelf may reach

class WorldSurface final : public GroundSource {
public:
	explicit WorldSurface(const WorldMap &map);
	~WorldSurface();
	WorldSurface(const WorldSurface &) = delete; // its Waters look at it
	WorldSurface &operator=(const WorldSurface &) = delete;

	double size() const { return m_size; } // metres, side of the map
	// Rare; on mountain ranges, most often in the cold and on islands. From the seed and map.
	const std::vector<Volcano> &volcanoes() const { return m_volcanoes; }
	std::uint64_t scatter_seed() const { return m_scatter_seed; }
	// `finest`: metres between the points of a coarse view; rivers narrower than that are left out.
	SurfacePoint sample(double x, double z, double finest = 1.0) const;
	// The land before anybody built on it.
	SurfacePoint natural(double x, double z, double finest = 1.0) const;
	// What people built; the ground is levelled for it.
	const structures::StructurePlan &structures() const { return *m_structures; }
	// The reef whose hill covers a place, if any: its cave has a roof (SeaFloor::roof).
	bool reef_at(double x, double z, SeaCave &cave) const;
	std::vector<SeaCave> reefs_near(double x, double z, double radius) const;
	const Waters &waters() const { return *m_waters; }
	const Fjords &fjords() const { return *m_fjords; }
	bool inland_water(double x, double z, InlandWater &out) const override;
	GroundMix mix(double x, double z) const override;
	// count_x * count_z points, `step` metres apart, from a multiple of `step`. At kGroundCell these
	// are the corners of the ground's triangles; there rock is pulled toward triangles twice as
	// wide, which makes it coarser and more jagged than soil. At smaller steps: points on them.
	void lattice(std::int64_t x0, std::int64_t z0, std::int64_t step, int count_x, int count_z, SurfacePoint *out) const;
	void lattice_on_triangles(std::int64_t x0, std::int64_t z0, std::int64_t step, int count_x, int count_z, SurfacePoint *out) const;
	void heights(std::int64_t x0, std::int64_t z0, int count, float *out) const override;
	void rocks(std::int64_t cell_x, std::int64_t cell_z, std::vector<GroundRock> &out) const override;
	bool sea_possible(double x, double z) const override { return has_sea(std::floor(x / 64.0) * 64.0, std::floor(z / 64.0) * 64.0, 64.0); }

	// No ground in the square is higher than this. Cheap: from the map, without sampling.
	float highest(double x0, double z0, double side) const { return look_up(m_highest, x0, z0, side); }
	// False if the square is certainly all land.
	bool has_sea(double x0, double z0, double side) const { return look_up(m_sea, x0, z0, side) > 0.0f; }

private:
	struct Layers {
		float shape, arctic, desert, rugged;
		float out; // metres from the coast, at sea
		float rainforest;
		float range; // see mountain_ranges()
	};
	// Waves across the map for noise about this many metres long.
	struct Cells {
		int coast, wander, bay, bulge, gully, ledge, swell, dip, bump, pebble, lump, knob, boulder, stone;
		int bend, crest_across, crest_along, ripple_across, ripple_along, tall;
	};
	Layers layers(double u, double v) const;
	// Metres from the coast, negative at sea, as it winds between the map's pixels; without fjords.
	float coast_at(double u, double v, const Layers &l) const;
	// The ground before rivers and lakes shaped it, on the map. `uneven`: the bumps in it.
	SurfacePoint dry(double x, double z, float &uneven) const;
	SurfacePoint without_reefs(double x, double z, float &uneven) const;
	float dunes(double u, double v) const;
	// Islets: islands too small for the map's pixels (see sample()). How high the ground would
	// stand there, and how much of it shows (0 = none), at `sea` metres from the map's coast.
	float islets(double u, double v, float sea, float &weight) const;
	static constexpr float kIsletsFrom = 300.0f;    // metres off a coast
	static constexpr float kIsletsTo = 70000.0f;
	static constexpr float kIsletTop = 75.0f;       // metres: none stands higher
	// Mesas, buttes and pillars of rock standing on the desert, in groups with open desert between:
	// how high one stands here, in metres. `near`: 0..1, how close to one (no dunes there); `top`: how high the whole of it is;
	// `face`: how much of the ground is its bare, upright side.
	float mesas(double u, double v, float &near, float &face, float &top) const;
	static constexpr float kMesaTop = 150.0f;       // metres: none stands higher above the desert
	// Ice shelves along arctic coasts (see sample()): how far inland they reach and how high
	// they stand.
	static constexpr float kShelfTop = 90.0f;
	// The ice shelf: how high it stands here (or -1000 for none), and how much of it is a cliff
	// face (for the look). `ground`: the height without it.
	float ice_shelf(double u, double v, float coast, float arctic, float ground, float &face, float &top) const;
	// How deep a crevasse cuts here, metres (0 = none). `shelf`: 0..1, how much of the ground is shelf.
	float crevasse(double u, double v, float shelf) const;
	void place_volcanoes(const WorldMap &map);
	// The ground with volcanoes: their craters replace it near the middle and merge into it toward
	// their foot. `rock`: how much of it is their bare rock; `black`: of their black rock.
	float with_volcanoes(double x, double z, float ground, float &rock, float &black) const;

	int m_resolution;
	double m_size;
	ReliefWaves m_relief;
	SeaFloor m_sea_floor;
	Cells m_cells;
	int m_wander_octaves;
	float m_wander; // metres
	std::uint64_t m_scatter_seed;
	std::uint32_t m_coast_seed, m_ground_seed, m_rock_seed, m_dune_seed, m_islet_seed;
	int m_islet_groups, m_islet_shape, m_islet_detail;   // waves across the map
	std::uint32_t m_ice_seed;
	std::vector<Volcano> m_volcanoes;
	int m_shelf_kind, m_shelf_height, m_shelf_wave, m_crack_lines, m_crack_fine, m_crack_pieces, m_crack_size;
	std::uint64_t m_world_seed;
	std::uint32_t m_mesa_seed;
	int m_mesa_groups, m_mesa_wide, m_mesa_small, m_mesa_height, m_mesa_edge; // waves across the map
	bool m_dunes_turned; // dunes lie across the prevailing wind
	std::vector<Layers> m_layers;
	// For squares of pixels, each level twice as wide as the one before.
	using Pyramid = std::vector<std::vector<float>>;
	float look_up(const Pyramid &pyramid, double x0, double z0, double side) const;
	Pyramid m_highest; // metres
	Pyramid m_sea;     // 1 where there may be sea
	std::unique_ptr<const Fjords> m_fjords;
	std::unique_ptr<const Basins> m_basins; // drawn lakes, null if there are none
	std::unique_ptr<const Waters> m_waters;
	std::unique_ptr<const structures::StructurePlan> m_structures; // last: it looks at all of the above
};

} // namespace unp::worldgen
