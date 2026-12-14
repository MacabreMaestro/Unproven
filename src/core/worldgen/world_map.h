#pragma once
// The world map: one square elevation image that the whole world is generated from.
// Continents, island clusters and empty oceans, generated deterministically from a seed.
//
// Coordinates: pixel (0, 0) is the north-west corner. Map kilometres have their origin in the
// centre of the map, +x east, +y south (the same directions as world x / z in Godot).
// Elevation is normalised: (0, 1] land, [-1, 0] water, sea level exactly 0.

#include <cstdint>
#include <vector>

namespace sw::worldgen {

struct WorldMapSettings {
	std::uint64_t seed = 1;
	int resolution = 1024;          // pixels per side
	float size_km = 1500.0f;        // side length of the (square) world
	float water_fraction = 0.7f;    // share of the map under water (Earth: ~0.7)
	int continent_count = 0;        // 0 = automatic from size and seed (2-3 small maps, 6-8 at 40,000 km)
	float island_amount = 1.0f;     // 0 = no island clusters, 1 = normal, 2 = many
};

struct LandmassStats {
	int continents = 0;     // large landmasses
	int islands = 0;        // everything smaller
	float land_fraction = 0.0f;
};

class WorldMap {
public:
	static constexpr float kMinSizeKm = 400.0f;
	static constexpr float kMaxSizeKm = 40000.0f;
	// Normalised elevation 1 / -1 in metres.
	static constexpr float kMaxLandMeters = 5200.0f;
	static constexpr float kMaxDepthMeters = 6000.0f;

	WorldMap() = default;
	WorldMap(int resolution, float size_km);

	bool empty() const { return m_resolution == 0; }
	int resolution() const { return m_resolution; }
	float size_km() const { return m_size_km; }
	float km_per_pixel() const { return m_resolution > 0 ? m_size_km / float(m_resolution) : 0.0f; }

	float at(int x, int y) const { return m_elevation[std::size_t(y) * m_resolution + x]; }
	float &at(int x, int y) { return m_elevation[std::size_t(y) * m_resolution + x]; }
	const std::vector<float> &data() const { return m_elevation; }
	std::vector<float> &data() { return m_elevation; }

	// Bilinear elevation in metres at map kilometres (clamped to the map).
	float elevation_m(float x_km, float y_km) const;
	bool is_land(float x_km, float y_km) const { return elevation_m(x_km, y_km) > 0.0f; }

	void pixel_to_km(int px, int py, float &x_km, float &y_km) const;
	void km_to_pixel(float x_km, float y_km, float &px, float &py) const;

	LandmassStats landmass_stats() const;
	// Shaded relief colours, RGBA8, row-major from the north-west corner.
	std::vector<std::uint8_t> to_rgba() const;

	// Nearest good place to start near (x_km, y_km): land, away from the shore, gentle and not
	// too high. Falls back to any land. Returns false only if the map has no land at all.
	bool find_spawn(float x_km, float y_km, float &out_x_km, float &out_y_km) const;
	// A random good place to start (same criteria), from `seed`.
	bool random_spawn(std::uint64_t seed, float &out_x_km, float &out_y_km) const;

private:
	bool good_spawn_pixel(int x, int y) const;

	int m_resolution = 0;
	float m_size_km = 0.0f;
	std::vector<float> m_elevation;
};

// Continent count used when WorldMapSettings::continent_count is 0.
int automatic_continent_count(std::uint64_t seed, float size_km);

WorldMap generate_world_map(const WorldMapSettings &settings);

} // namespace sw::worldgen
