#pragma once
// Lakes drawn on the map (WorldMap::features). A drawn area becomes a real hollow in the ground,
// its floor below the land around it, so that the water fills what was drawn: only heights that
// stand far above it stay land, as islands. Waters fills it to the level known here.

#include "core/worldgen/world_map.h"

#include <cstdint>
#include <functional>
#include <vector>

namespace unp::worldgen {

class Basins {
public:
	using Height = std::function<float(double x, double z)>; // of the ground before
	Basins(const WorldMap &map, const Height &ground);

	bool empty() const { return m_basins.empty(); }
	// The height of the ground there with the hollows in it. x, z on the map.
	float shape(double x, double z, float height) const;
	// How far inside basin `which` a place is: 0 beyond its bank, 1 where its water is.
	float within(int which, double x, double z) const;

	struct Basin {
		float level, depth;       // depth 0: there is no room for it here
		float hills;              // land this much above the level stays as it is
		std::size_t pixel;        // one of those drawn
		int x0, y0, x1, y1;       // all of them
	};
	const std::vector<Basin> &basins() const { return m_basins; }

private:
	// The basin there (-1 for none), and how far inside: 0..1, with a natural shore.
	int look(double x, double z, float &in) const;
	int m_resolution;
	double m_size;
	std::uint32_t m_seed;
	int m_shore; // waves of its shore across the map
	std::vector<Basin> m_basins;
	std::vector<std::uint16_t> m_which; // per pixel: basin + 1 of the area there or beside it
	std::vector<std::uint8_t> m_inside; // 0..255, softened
};

} // namespace unp::worldgen
