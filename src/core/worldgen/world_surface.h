#pragma once
// The ground of the whole world: one continuous surface from the sea floor to the mountain tops.
//
// A mesh of 1 m triangles for a 400 km world would take terabytes, so nothing stores it. Height
// is a pure function of the world map (layers and seed) and the position instead: any part can be
// built at any moment, in any order, on any machine, and always comes out the same. Meshes,
// collision and gameplay all read it, so they agree to the last bit.
//
// Coordinates: metres from the centre of the map, +x east, +z south. Thread-safe once built.

#include "core/common/ground_source.h"
#include "core/worldgen/relief.h"
#include "core/worldgen/world_map.h"

namespace unp::worldgen {

struct SurfacePoint {
	float height = 0.0f;
	// What the ground is made of, 0..1 each.
	float rock = 0.0f;
	float desert = 0.0f;
	float arctic = 0.0f;
	float cliff = 0.0f; // at a sheer coast: no beach sand here
};

class WorldSurface final : public GroundSource {
public:
	explicit WorldSurface(const WorldMap &map);

	double size() const { return m_size; } // metres, side of the world
	std::uint64_t scatter_seed() const { return m_scatter_seed; }
	SurfacePoint sample(double x, double z) const;
	// count_x * count_z points, `step` metres apart. At 1 m steps rocky ground is pulled toward
	// its 2 m triangles, which makes rock faces more jagged than soil.
	void lattice(std::int64_t x0, std::int64_t z0, std::int64_t step, int count_x, int count_z, SurfacePoint *out) const;
	void heights(std::int64_t x0, std::int64_t z0, int count, float *out) const override;

	// No ground in the square is higher than this. Cheap: from the map, without sampling.
	float highest(double x0, double z0, double side) const;

private:
	struct Layers {
		float shape, arctic, desert, rugged;
	};
	Layers layers(double x, double z) const;
	float dunes(double x, double z) const;

	int m_resolution;
	double m_size;
	ReliefSeeds m_relief;
	std::uint64_t m_scatter_seed;
	std::uint32_t m_coast_seed, m_ground_seed, m_rock_seed, m_dune_seed;
	float m_wind_x, m_wind_z; // dunes lie across the prevailing wind
	std::vector<Layers> m_layers;
	std::vector<std::vector<float>> m_highest; // metres; each level halves the one before
};

} // namespace unp::worldgen
