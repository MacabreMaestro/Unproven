#pragma once
// The world map: what the whole world is built from. The world is a sphere; the map is a square
// image of it, cut open and laid flat (net.h), with the north pole in the middle.
//
// It is stored as layers. Five are the source (generated from a seed, or painted):
//   shape    signed distance to the coast: > 0 land, < 0 ocean (clamped, see kShapeRange)
//   arctic   0..1 } biome weights; grassland is what is left, 1 - arctic - desert - rainforest.
//   desert   0..1 } They blend gradually, so biomes never meet at a hard edge.
//   rainforest   0..1 }
//   rugged   0 plains .. ~0.4 hills .. 1 tall mountains
// What was drawn by hand on top of that is kept in `features`: where rivers, lakes and volcanoes
// are wanted, or none at all. They take shape on the real ground when the world is made (waters.h,
// world_surface.h).
// The last, elevation, is always derived from the others and the seed (relief.h), like the
// ground itself (world_surface.h), so generated and painted maps follow the same rules.
//
// Coordinates: pixel (0, 0) is the corner at -x, -z. Map kilometres have their origin in the
// centre, +x right, +y down (the world's x / z); past the edges the world comes round again.
// Directions are unit vectors from the planet's centre, +y north (net.h).
// Elevation is normalised: (0, 1] land, [-1, 0) water.

#include "core/worldgen/field.h"
#include "core/worldgen/politics.h"

#include <cstdint>
#include <vector>

namespace unp::worldgen {

struct WorldMapSettings {
	std::uint64_t seed = 1;
	int resolution = 1024;          // pixels per side
	float size_km = 400.0f;         // around the world, along its equator
	float water_fraction = 0.7f;    // share of the map under water
	float arctic_fraction = 0.25f;  // share of the land that is arctic (both poles)
	float desert_fraction = 0.25f;  // share of the land that is desert (mostly south of the equator)
	float rainforest_fraction = 0.1f;   // share of the land that is rainforest (hot, wet, near water); the rest is grassland
	int continent_count = 0;        // 0 = automatic from size and seed
	float island_amount = 1.0f;     // 0 = no islands, 1 = normal, 2 = many
	bool blank = false;             // open ocean only: a canvas to paint on
	int kind = 2;                   // WorldKind: the war the world is made for (politics.h); Peace needs no front
	int difficulty = 1;             // Difficulty: which nation is suggested to the player
	int great_powers = 4;           // how many of the great powers are in it, 2..4 (a world war always has all four)
	int minor_nations = -1;         // how many minor nations; -1 = as many as fit the land the great powers leave

	// Copy with every value forced into its valid range.
	WorldMapSettings sanitized() const;
};

struct MapStats {
	int continents = 0;             // large landmasses
	int islands = 0;                // everything smaller
	float land_fraction = 0.0f;     // of the map
	float arctic_fraction = 0.0f;   // of the land
	float desert_fraction = 0.0f;
	float rainforest_fraction = 0.0f;
};

// Drawn by hand, per pixel. kBare: no river, lake or volcano here.
enum class Feature : std::uint8_t { None, River, Lake, Volcano, Bare, Count };

class WorldMap {
public:
	static constexpr float kMinSizeKm = 200.0f;
	static constexpr float kMaxSizeKm = 40000.0f;
	static constexpr int kMaxContinents = 20;
	static constexpr float kMaxLandMeters = 3600.0f;  // elevation 1
	static constexpr float kMaxDepthMeters = 4500.0f;  // elevation -1
	// shape = distance to the coast / kShapeRange, with distance in map widths.
	static constexpr float kShapeRange = 0.05f;

	WorldMap() = default;
	explicit WorldMap(const WorldMapSettings &settings);

	bool empty() const { return m_elevation.empty(); }
	const WorldMapSettings &settings() const { return m_settings; }
	// What the nations are made from (generate_politics()).
	void settings_for_politics(int kind, int difficulty, int great_powers, int minor_nations) {
		m_settings.kind = kind;
		m_settings.difficulty = difficulty;
		m_settings.great_powers = great_powers;
		m_settings.minor_nations = minor_nations;
		m_settings = m_settings.sanitized();
	}
	int resolution() const { return empty() ? 0 : m_settings.resolution; }
	float size_km() const { return m_settings.size_km; }
	void set_size_km(float size_km);
	double side() const { return net_side(m_settings.size_km); } // of the map, in metres
	float km_per_pixel() const { return empty() ? 0.0f : float(side() / 1000.0 / m_settings.resolution); }
	std::size_t pixel_count() const { return m_elevation.size(); }

	// True once painted: the seed alone no longer reproduces this map.
	bool painted() const { return m_painted; }
	void set_painted(bool painted) { m_painted = painted; }

	std::vector<float> &shape() { return m_shape; }
	std::vector<float> &arctic() { return m_arctic; }
	std::vector<float> &desert() { return m_desert; }
	std::vector<float> &rainforest() { return m_rainforest; }
	std::vector<float> &rugged() { return m_rugged; }
	std::vector<float> &elevation() { return m_elevation; }
	std::vector<std::uint8_t> &features() { return m_features; }
	// Who owns each pixel: 0 nobody, else a number in politics().nations (politics.h).
	std::vector<std::uint8_t> &nation() { return m_nation; }
	const std::vector<std::uint8_t> &nation() const { return m_nation; }
	Politics &politics() { return m_politics; }
	const Politics &politics() const { return m_politics; }
	const std::vector<float> &shape() const { return m_shape; }
	const std::vector<float> &arctic() const { return m_arctic; }
	const std::vector<float> &desert() const { return m_desert; }
	const std::vector<float> &rainforest() const { return m_rainforest; }
	const std::vector<float> &rugged() const { return m_rugged; }
	const std::vector<float> &elevation() const { return m_elevation; }
	const std::vector<std::uint8_t> &features() const { return m_features; }
	Feature feature(std::size_t pixel) const { return Feature(m_features[pixel]); }
	// On a mountain (high, rugged ground): the only place a volcano can be.
	bool mountain(std::size_t pixel) const { return m_elevation[pixel] * kMaxLandMeters >= 300.0f && m_rugged[pixel] >= 0.3f; }

	float at(int x, int y) const { return m_elevation[std::size_t(y) * m_settings.resolution + x]; }

	// Bilinear elevation in metres at map kilometres.
	float elevation_m(double x_km, double y_km) const;
	bool is_land(double x_km, double y_km) const { return elevation_m(x_km, y_km) > 0.0f; }

	void pixel_to_km(int px, int py, double &x_km, double &y_km) const;
	Vec3d direction_at(double x_km, double y_km) const;
	void position_of(const Vec3d &direction, double &x_km, double &y_km) const;

	MapStats stats() const;
	// The map picture: biome colours with relief shading, RGBA8, from the north-west corner.
	std::vector<std::uint8_t> to_rgba() const;
	// Part of it, into a whole picture (from (x0, y0) up to, not including, (x1, y1)).
	void color_part(int x0, int y0, int x1, int y1, std::uint8_t *rgba) const;
	// How the ground looks from high up, without shading: RGBA8, alpha = how much of it is land.
	// The colours are those of project/assets/shaders/terrain.gdshader.
	std::vector<std::uint8_t> to_ground() const;
	// Unrolls such a picture into a world map as people know it: longitude across, latitude down
	// (north on top), `width` x `width` / 2. MapPicture does the same for pictures that change.
	static std::vector<std::uint8_t> unrolled(const std::vector<std::uint8_t> &rgba, int resolution, int width);

	// The source layers as 16-bit values, for saving, then who owns each pixel (a byte each) and
	// the nations. They are always kept rounded to 16 bits (quantize()), so a saved map loads back
	// exactly; elevation and everything else about the nations are derived again. Maps from before
	// there were rainforests or nations load with none.
	static constexpr std::size_t kBytesPerPixel = 12;
	static constexpr std::size_t kBytesBeforeNations = 11;
	static constexpr std::size_t kBytesBeforeRainforest = 9;
	std::vector<std::uint8_t> pack() const;
	bool unpack(const std::uint8_t *bytes, std::size_t size);
	void quantize();
	void quantize_shape();

	// Nearest good place to start near (x_km, y_km): land, away from the shore, gentle and not
	// too high. Falls back to any land. Returns false only if the map has no land at all.
	bool find_spawn(double x_km, double y_km, double &out_x_km, double &out_y_km) const;

private:
	bool good_spawn_pixel(int x, int y) const;

	WorldMapSettings m_settings;
	bool m_painted = false;
	std::vector<float> m_shape, m_arctic, m_desert, m_rainforest, m_rugged, m_elevation;
	std::vector<std::uint8_t> m_features;
	std::vector<std::uint8_t> m_nation;
	Politics m_politics;
};

// Continent count used when WorldMapSettings::continent_count is 0: 2-3 on the smallest worlds,
// 3-5 at 1,000 km, about 15 on one as large as the Earth. Many merge into larger landmasses.
int automatic_continent_count(std::uint64_t seed, float size_km);

// Deterministic: the same settings always give exactly the same map.
WorldMap generate_world_map(const WorldMapSettings &settings);

} // namespace unp::worldgen
