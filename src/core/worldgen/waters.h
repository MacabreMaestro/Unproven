#pragma once
// Rivers and lakes. Water is followed over the real ground (hills, ridges and all), from every
// part of the land down to the sea, when a world is opened. Where enough of it comes together
// there is a river, if it comes from a lake or from hills: small islands and flat ones have none.
// Its size follows from the land it drains, but never beyond what a river boat needs (half_width()).
// It gathers from a few rivulets (Course: the main way first, then those), and keeps its width down
// to the sea: it ends where it comes out between its banks into a bay, its surface fading into the
// sea's over its last stretch, and the sea fills the bay. Hollows on the way hold lakes, whose shores are simply
// where the ground comes out of the water.
//
// Between its nodes a river finds its own way along the lowest ground. That course is worked out
// only where somebody looks (course()), always the same from the same ends, so an Earth-sized
// world opens as quickly as a small one. Rivers never climb, and the ground is only ever brought
// down to them as a whole: no canyons, no steps. Where the land drops steeply they run down it as
// rapids; there are no waterfalls. A river that comes to a lake ends at its shore, and one that
// leaves it begins there: none runs across a lake's bed.
//
// Rivers drawn on the map (WorldMap::features) are followed like ground that lies lower, so they
// take the easiest way close to the line, into deserts and over small islands too; drawn lakes are
// hollows already (basins.h). Where the map says kBare there is no water.
//
// Everything else is a pure function of the place, like the ground: carve() shapes beds, banks and
// basins, at() says where water stands. Thread-safe.

#include "core/common/ground_source.h"
#include "core/worldgen/basins.h"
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
	int basin = -1;      // drawn on the map: which of Basins
};

// From one confluence (or spring) to the next (or to the sea).
struct River {
	std::uint32_t first; // of its nodes
	std::uint16_t nodes;
	bool arctic, mouth;  // mouth: ends in the sea
	bool spring = false; // rises from the ground, not from a lake or another river
	bool drawn = false;  // on the map, or goes on from there
	float from, to;      // half its width there
	float joins;         // half the width of the river it ends in
	std::uint32_t trace = 0, traced = 0; // its way from pixel to pixel: see Waters::trace()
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
		float depth;         // of the bed under the water, in the middle
		bool last = false;   // of the main way or of an arm: nothing leads on to the next point
	};
	struct Part { // up to 8 stretches, to find what is near quickly
		float x0, z0, x1, z1, reach;
		std::uint32_t first, end; // of its points
	};
	std::vector<Point> points;
	std::vector<Part> parts;
	std::size_t main = 0;       // points of the main way; behind them lie those of the rivulets at a spring
	std::size_t main_parts = 0; // the same for parts
	double bay_x = 0.0, bay_z = 0.0; // where it ends
};

// Triangles of water for one square, ready to be a mesh. Places from the square's corner.
struct WaterMesh {
	std::vector<float> positions; // x, level, z
	std::vector<float> flow;      // metres along the river, across it, speed (m/s), metres outside the shore (< 0: in the water)
	std::vector<float> kind;      // lake 1 / river 0, arctic, oasis (rivers: how much of it shows, 0 where it begins and ends), how steep it falls
	std::vector<float> way;       // rivers: which way it runs there (x, z); metres between the corners there; 0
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
	// `basins`: the lakes that were drawn, or null. Must live as long as this.
	Waters(const WorldMap &map, const std::vector<Volcano> &volcanoes, const Basins *basins, Ground ground);
	~Waters();
	Waters(const Waters &) = delete;
	Waters &operator=(const Waters &) = delete;

	const std::vector<Lake> &lakes() const { return m_lakes; }
	const std::vector<River> &rivers() const { return m_rivers; }
	const RiverNode *nodes(const River &river) const { return &m_nodes[river.first]; }
	const Course &course(std::size_t river) const;
	// About where a river runs, for maps: x, z of places a pixel apart, `river.traced` of them.
	const float *trace(const River &river) const { return &m_trace[std::size_t(river.trace) * 2]; }
	// Calls fn(x0, z0, x1, z1) for about `rows` strips that together show where a lake lies.
	template <typename Fn>
	void lake_strips(const Lake &lake, int rows, const Fn &fn) const {
		const int step = std::max(1, (lake.wide - 1) / std::max(rows, 1));
		for (int j = 0; j + step < lake.wide; j += step) {
			int from = -1;
			for (int i = 0; i < lake.wide; ++i) {
				const bool in = m_masks[lake.mask + std::size_t(j + step / 2) * lake.wide + i] > 127;
				if (in && from < 0) {
					from = i;
				} else if (!in && from >= 0) {
					fn(lake.x0 + from * double(lake.cell), lake.z0 + j * double(lake.cell), lake.x0 + i * double(lake.cell), lake.z0 + (j + step) * double(lake.cell));
					from = -1;
				}
			}
		}
	}

	// Shapes beds, banks and basins into the ground. `uneven`: the bumps that were added to it.
	// `finest`: rivers narrower than this many metres are left out (for coarse views).
	// x, z must be on the map (wrap_place).
	void carve(double x, double z, float uneven, float finest, SurfacePoint &point) const;
	// The water above a place on the map, if any (the ground may still be higher).
	bool at(double x, double z, InlandWater &out) const;
	// 0..1: how much a place belongs to the lake's hollow; more than a half: its water may stand here.
	float in_hollow(const Lake &lake, double x, double z) const;
	// From this much in_hollow() on, a lake's water is drawn wherever the ground is lower than it
	// (mesh(), inland_water.gdshader: cut off 2.5 "metres" out, at 0.43 - 2.5 / 60).
	static constexpr float kShownFrom = 0.385f;

	// Water to draw in a square. Coarser squares leave out rivers too narrow to be seen.
	// `ground`: the height of the ground as it is drawn. With it, rivers in fine squares follow the
	// ground: they run over what stands out of their bed and never hang over what lies beside it.
	// `cell` above 0: rivers are divided on into pieces of about that many metres, for waves to move;
	// without them it is the same surface.
	using GroundHeight = std::function<float(double x, double z)>;
	WaterMesh mesh(double x0, double z0, double side, double step, float narrowest, const GroundHeight &ground = {}, float cell = 0.0f) const;

private:
	struct Span { // of m_near
		std::uint32_t first = 0;
		std::uint16_t rivers = 0, lakes = 0;
	};
	struct Way { // a place on a course that is being made
		double x, z;
	};
	const Span *span_at(double x, double z) const;
	// A lake of Basins: its extent, and squares that show about where it is.
	Lake drawn_lake(int basin, std::vector<std::uint8_t> &mask) const;
	// Metres outside an oasis' shore; < 0 on it.
	float outside(const Lake &lake, double x, double z) const;
	bool fill_hollow(Lake &lake, double x0, double z0, double side, std::vector<std::uint8_t> &mask) const;
	bool fill_hollow(Lake &lake, double x0, double z0, double side, int cells, std::vector<std::uint8_t> &mask, bool roughly = false) const;
	void add_arms(const River &river, Course &course) const;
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
	const Basins *m_basins;
	std::vector<River> m_rivers;
	std::vector<RiverNode> m_nodes;
	std::vector<float> m_trace;
	std::unique_ptr<std::atomic<const Course *>[]> m_courses;
	std::vector<std::uint32_t> m_span_of; // per pixel, 0 = no water near
	std::vector<Span> m_spans;
	std::vector<std::uint32_t> m_near; // rivers, then lakes, of each span
};

} // namespace unp::worldgen
