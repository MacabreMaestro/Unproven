#pragma once
// The world map: one square image that the whole world is built from.
//
// It is stored as layers. Four are the source (generated from a seed, or painted):
//   shape    signed distance to the coast: > 0 land, < 0 ocean (clamped, see kShapeRange)
//   arctic   0..1 } biome weights; grassland is what is left, 1 - arctic - desert. They blend
//   desert   0..1 } gradually, so biomes never meet at a hard edge.
//   rugged   0 plains .. ~0.4 hills .. 1 tall mountains
// The fifth, elevation, is always derived from those four and the seed (relief.h). Generated and
// painted maps therefore follow the same rules.
//
// Coordinates: pixel (0, 0) is the north-west corner. Map kilometres have their origin in the
// centre of the map, +x east, +y south (the same directions as world x / z in Godot).
// Elevation is normalised: (0, 1] land, [-1, 0) water.

#include <cstdint>
#include <vector>

namespace unp::worldgen {

struct WorldMapSettings {
	std::uint64_t seed = 1;
	int resolution = 1024;          // pixels per side
	float size_km = 400.0f;         // side length of the (square) world
	float water_fraction = 0.7f;    // share of the map under water
	float arctic_fraction = 0.25f;  // share of the land that is arctic (north)
	float desert_fraction = 0.25f;  // share of the land that is desert (south); rest is grassland
	int continent_count = 0;        // 0 = automatic from size and seed
	float island_amount = 1.0f;     // 0 = no islands, 1 = normal, 2 = many
	bool blank = false;             // open ocean only: a canvas to paint on

	// Copy with every value forced into its valid range.
	WorldMapSettings sanitized() const;
};

struct MapStats {
	int continents = 0;             // large landmasses
	int islands = 0;                // everything smaller
	float land_fraction = 0.0f;     // of the map
	float arctic_fraction = 0.0f;   // of the land
	float desert_fraction = 0.0f;
};

class WorldMap {
public:
	static constexpr float kMinSizeKm = 200.0f;
	static constexpr float kMaxSizeKm = 1000.0f;
	static constexpr float kMaxLandMeters = 5200.0f;  // elevation 1
	static constexpr float kMaxDepthMeters = 6000.0f; // elevation -1
	// shape = distance to the coast / kShapeRange, with distance in map widths.
	static constexpr float kShapeRange = 0.05f;
	// This outer strip (in map widths) is always ocean, so oceans can be crossed between maps.
	static constexpr float kOceanMargin = 0.035f;

	WorldMap() = default;
	explicit WorldMap(const WorldMapSettings &settings);

	bool empty() const { return m_elevation.empty(); }
	const WorldMapSettings &settings() const { return m_settings; }
	int resolution() const { return empty() ? 0 : m_settings.resolution; }
	float size_km() const { return m_settings.size_km; }
	void set_size_km(float size_km);
	float km_per_pixel() const { return empty() ? 0.0f : m_settings.size_km / float(m_settings.resolution); }
	std::size_t pixel_count() const { return m_elevation.size(); }

	// True once painted: the seed alone no longer reproduces this map.
	bool painted() const { return m_painted; }
	void set_painted(bool painted) { m_painted = painted; }

	std::vector<float> &shape() { return m_shape; }
	std::vector<float> &arctic() { return m_arctic; }
	std::vector<float> &desert() { return m_desert; }
	std::vector<float> &rugged() { return m_rugged; }
	std::vector<float> &elevation() { return m_elevation; }
	const std::vector<float> &shape() const { return m_shape; }
	const std::vector<float> &arctic() const { return m_arctic; }
	const std::vector<float> &desert() const { return m_desert; }
	const std::vector<float> &rugged() const { return m_rugged; }
	const std::vector<float> &elevation() const { return m_elevation; }

	float at(int x, int y) const { return m_elevation[std::size_t(y) * m_settings.resolution + x]; }

	// Bilinear elevation in metres at map kilometres (clamped to the map).
	float elevation_m(float x_km, float y_km) const;
	bool is_land(float x_km, float y_km) const { return elevation_m(x_km, y_km) > 0.0f; }

	void pixel_to_km(int px, int py, float &x_km, float &y_km) const;
	void km_to_pixel(float x_km, float y_km, float &px, float &py) const;

	MapStats stats() const;
	// The map picture: biome colours with relief shading, RGBA8, from the north-west corner.
	std::vector<std::uint8_t> to_rgba() const;

	// All layers as 16-bit values, for saving. Layers are always kept rounded to 16 bits
	// (quantize()), so a saved map loads back exactly.
	static constexpr std::size_t kBytesPerPixel = 10;
	std::vector<std::uint8_t> pack() const;
	bool unpack(const std::uint8_t *bytes, std::size_t size);
	void quantize();

	// Nearest good place to start near (x_km, y_km): land, away from the shore, gentle and not
	// too high. Falls back to any land. Returns false only if the map has no land at all.
	bool find_spawn(float x_km, float y_km, float &out_x_km, float &out_y_km) const;
	// A random good place to start (same criteria), from `seed`.
	bool random_spawn(std::uint64_t seed, float &out_x_km, float &out_y_km) const;

private:
	bool good_spawn_pixel(int x, int y) const;

	WorldMapSettings m_settings;
	bool m_painted = false;
	std::vector<float> m_shape, m_arctic, m_desert, m_rugged, m_elevation;
};

// Bilinear sample of a res x res field at map units (0..1; pixel centres at (i + 0.5) / res).
float sample_field(const std::vector<float> &field, int res, float u, float v);

// Continent count used when WorldMapSettings::continent_count is 0: 2-3 on the smallest worlds,
// 3-5 on the largest. Some of them may merge into one landmass.
int automatic_continent_count(std::uint64_t seed, float size_km);

// Deterministic: the same settings always give exactly the same map.
WorldMap generate_world_map(const WorldMapSettings &settings);

} // namespace unp::worldgen
