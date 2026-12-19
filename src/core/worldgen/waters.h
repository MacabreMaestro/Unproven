#pragma once
// Rivers and lakes. Water is followed over the real ground (hills, ridges and all), from every
// part of the land down to the sea, when a world is opened. Where enough of it comes together
// there is a river, so its size follows from the land it drains: small islands have none, and only
// the largest continents have broad ones. Hollows on the way hold lakes, whose shores are simply
// where the ground comes out of the water.
//
// Between its nodes a river finds its own way along the lowest ground. That course is worked out
// only where somebody looks (course()), always the same from the same ends, so an Earth-sized
// world opens as quickly as a small one. Rivers never climb, and the ground is only ever brought
// down to them as a whole: no canyons, no steps. Falls are where the ground itself drops.
//
// Everything else is a pure function of the place, like the ground: carve() shapes beds, banks and
// basins, at() says where water stands. Thread-safe.

#include "core/common/ground_source.h"
#include "core/worldgen/world_map.h"

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>

namespace unp::worldgen {

struct Volcano;
struct SurfacePoint;

struct Lake {
	enum Kind { kClear, kFrozen, kOasis };
	double x, z;  // the deepest place
	float radius; // metres, on average
	float level;  // altitude of its surface
	float depth;  // there
	Kind kind;
	// Where the hollow is (not for oases): squares of `cell` metres from (x0, z0), one value per
	// corner, from `mask` on.
	double x0 = 0.0, z0 = 0.0;
	float cell = 0.0f;
	int wide = 0;
	std::uint32_t mask = 0;
};

// From one confluence (or spring) to the next (or to the sea).
struct River {
	std::uint32_t first; // of its nodes
	std::uint16_t nodes;
	bool arctic, mouth;  // mouth: ends in the sea
	float from, to;      // half its width there
	float joins;         // half the width of the river it ends in
};
struct RiverNode {
	double x, z;
	float level;
};

// The way a river takes.
struct Course {
	struct Point {
		double x, z;
		float level, ground; // of the water, and of the land before there was a river
		float half;
		float along;         // metres from its start
		bool falls;          // straight down from here to the next point
	};
	struct Part { // 8 stretches, to find what is near quickly
		float x0, z0, x1, z1, reach;
	};
	struct Fall {
		double x, z;
		float top, bottom, half, way_x, way_z;
		float flung; // metres from the lip to where it lands
	};
	std::vector<Point> points;
	std::vector<Part> parts;
	std::vector<Fall> falls;
	double bay_x = 0.0, bay_z = 0.0;
	float bay = 0.0f; // radius of the sandy bay at its mouth, 0 = none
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
	// The ground without water. `uneven` (may be null): the bumps in it. Called from several
	// threads at once, for as long as the Waters live.
	using Ground = std::function<SurfacePoint(double x, double z, float *uneven)>;
	Waters(const WorldMap &map, const std::vector<Volcano> &volcanoes, Ground ground);
	~Waters();
	Waters(const Waters &) = delete;
	Waters &operator=(const Waters &) = delete;

	const std::vector<Lake> &lakes() const { return m_lakes; }
	const std::vector<River> &rivers() const { return m_rivers; }
	const RiverNode *nodes(const River &river) const { return &m_nodes[river.first]; }
	const Course &course(std::size_t river) const;
	// Waterfalls whose foot is within `radius` metres of a place on the map.
	std::vector<Course::Fall> falls_near(double x, double z, double radius) const;

	// Shapes beds, banks and basins into the ground. `uneven`: the bumps that were added to it.
	// `finest`: rivers narrower than this many metres are left out (for coarse views).
	// x, z must be on the map (wrap_place).
	void carve(double x, double z, float uneven, float finest, SurfacePoint &point) const;
	// The water above a place on the map, if any (the ground may still be higher).
	bool at(double x, double z, InlandWater &out) const;

	// Water to draw in a square. Coarser squares leave out rivers too narrow to be seen.
	WaterMesh mesh(double x0, double z0, double side, double step, float narrowest) const;

private:
	struct Span { // of m_near
		std::uint32_t first = 0;
		std::uint16_t rivers = 0, lakes = 0;
	};
	struct Way { // a place on a course that is being made
		double x, z;
	};
	const Span *span_at(double x, double z) const;
	// 0..1: how much a place belongs to the lake's hollow; more than a half: its water may stand here.
	float in_hollow(const Lake &lake, double x, double z) const;
	// Metres outside an oasis' shore; < 0 on it.
	float outside(const Lake &lake, double x, double z) const;
	bool fill_hollow(Lake &lake, double x0, double z0, double side, std::vector<std::uint8_t> &mask) const;
	void route(const RiverNode &a, const RiverNode &b, float half, std::vector<Way> &out) const;
	std::unique_ptr<Course> make_course(const River &river) const;
	void list_near();

	static constexpr float kReach = 500.0f; // metres from the bank up to which a river shapes the land

	int m_resolution;
	double m_size, m_pixel;
	std::uint32_t m_seed;
	int m_side_noise;
	Ground m_ground;
	std::vector<Lake> m_lakes;
	std::vector<std::uint8_t> m_masks;
	std::vector<River> m_rivers;
	std::vector<RiverNode> m_nodes;
	std::unique_ptr<std::atomic<const Course *>[]> m_courses;
	std::vector<std::uint32_t> m_span_of; // per pixel, 0 = no water near
	std::vector<Span> m_spans;
	std::vector<std::uint32_t> m_near; // rivers, then lakes, of each span
};

} // namespace unp::worldgen
