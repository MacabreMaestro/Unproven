#pragma once
// Rivers and lakes. Worked out once, from the map, its seed and the dry ground, when a world is
// opened: water is followed from every pixel of land down to the sea; where enough of it comes
// together there is a river. So a river's size follows from the land it drains, and small islands
// never have large ones. Everything else is a pure function of the place, like the ground itself:
// carve() cuts valleys, beds and basins into the dry ground, at() says where water stands.
//
// A river is a chain of links between map pixels. A link is straight in a bent copy of the plane
// (bend()), which is what makes rivers wind: so the nearest point of a river is one division away,
// and nothing but the water level every few hundred metres has to be kept.

#include "core/common/ground_source.h"
#include "core/worldgen/world_map.h"

#include <cstdint>
#include <functional>
#include <vector>

namespace unp::worldgen {

struct Volcano;
struct SurfacePoint;

struct Lake {
	enum Kind { kClear, kFrozen, kOasis };
	double x, z;
	float radius; // metres, on average
	float level;  // altitude of its surface
	float depth;  // in the middle
	Kind kind;
};

// A stretch of river from one map pixel to the next, downstream.
struct RiverLink {
	double ax, az, bx, bz; // metres, in the bent plane
	float from, to;        // half its width there
	std::uint32_t first;   // of its levels
	std::uint16_t steps;   // levels - 1
	bool arctic;
};

// Triangles of water for one square, ready to be a mesh. Places from the square's corner.
struct WaterMesh {
	std::vector<float> positions; // x, level, z
	std::vector<float> flow;      // metres along the river, across it, speed (m/s), metres outside the shore (< 0: in the water)
	std::vector<float> kind;      // lake 1 / river 0, arctic, oasis, how steep it falls
	std::vector<std::int32_t> indices;
	float lowest = 0.0f, highest = 0.0f;
};

// m/s, by how steeply it falls (metres per metre).
float river_speed(float drop);

class Waters {
public:
	// The ground without water. Called from several threads at once.
	using Ground = std::function<SurfacePoint(double x, double z)>;
	Waters(const WorldMap &map, const std::vector<Volcano> &volcanoes, const Ground &ground);

	const std::vector<Lake> &lakes() const { return m_lakes; }
	const std::vector<RiverLink> &links() const { return m_links; }
	// Level of the river `t` (0..1) down a link. `drop`: rise per metre there.
	float level(const RiverLink &link, float t, float *drop = nullptr) const;
	// The place on the ground of a point of the bent plane, and back.
	void unbend(double qx, double qz, double &x, double &z) const;
	void bend(double x, double z, double &qx, double &qz) const;

	// Cuts valleys, beds and basins into the ground. `uneven`: the bumps that were added to it,
	// which valley sides keep. x, z must be on the map (wrap_place).
	void carve(double x, double z, float uneven, SurfacePoint &point) const;
	// The water above a place on the map, if any (the ground may still be higher).
	bool at(double x, double z, InlandWater &out) const;

	// Water to draw in a square. Coarser squares leave out rivers too narrow to be seen.
	WaterMesh mesh(double x0, double z0, double side, double step, float narrowest) const;

private:
	struct Span { // of m_near
		std::uint32_t first = 0;
		std::uint16_t links = 0, lakes = 0;
	};
	struct Nearest {
		float t, off; // along the link; metres outside its bank (< 0: in the river)
		float half;
	};
	Nearest nearest(const RiverLink &link, double qx, double qz) const;
	const Span *span_at(double x, double z) const;
	// Metres outside the lake's shore; < 0 on the lake.
	float outside(const Lake &lake, double x, double z) const;
	void list_near();

	static constexpr float kValley = 1500.0f; // metres from the bank up to which valleys reach

	int m_resolution;
	double m_size, m_pixel;
	std::uint32_t m_seed;
	std::vector<int> m_bends;         // waves across the map
	std::vector<float> m_bend_reach;  // metres
	int m_side_noise;
	std::vector<Lake> m_lakes;
	std::vector<RiverLink> m_links;
	std::vector<float> m_levels;
	std::vector<std::uint32_t> m_span_of; // per pixel, 0 = no water near
	std::vector<Span> m_spans;
	std::vector<std::uint32_t> m_near; // links, then lakes, of each span
};

} // namespace unp::worldgen
