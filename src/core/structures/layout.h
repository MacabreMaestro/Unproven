#pragma once
// What was built in one place: a town, a stretch of road, an airfield, a piece of a front. Each is
// worked out only when somebody comes near, always the same from the same seed and ground
// (structure_plan.h). Nothing of it is saved; only what became of it is (structure_state.h).
//
// A Layout holds the structures (Placed), the ways between them (Way) and how the ground was levelled
// for both (Bed, Pad): buildings and roads aren't put on the hills, the hills are shaped to them, the
// way people do it, and run out smoothly into the land around.
//
// Everything here is + - * / and sqrt, so it is the same on every computer.

#include "core/structures/palette.h"
#include "core/structures/structure_book.h"
#include "core/worldgen/noise.h"
#include "core/worldgen/world_surface.h"

#include <cstdint>
#include <unordered_map>
#include <vector>

namespace unp::structures {

struct Placed {
	float x = 0.0f, y = 0.0f, z = 0.0f; // from the layout's middle; y = altitude of its floor
	float sin = 0.0f, cos = 1.0f;       // where its front (+z) looks: (sin, cos)
	float roll = 0.0f, pitch = 0.0f;    // rise per metre along its own x and z (kLies, trenches)
	Kind kind = Kind::House;
	std::uint8_t row = 0;               // palette_row()
	std::uint8_t nation = 0;            // who holds it at first
	std::uint8_t chance = 0;            // its own random number
	bool prepared = false;              // not there at first, only the ground for it
	std::int32_t next = -1;             // the pole its wires run to
};

enum class WayKind : std::uint8_t { Track, Lane, Street, Main, Concrete, Count }; // dirt, dirt in a town, paved, paved with a middle line, runways
struct WayPoint {
	float x, y, z;
	std::int32_t bridge = -1; // the structure that carries it from here to the next point
};
struct Way {
	WayKind kind = WayKind::Track;
	float half = 2.0f;  // metres, of the carriageway
	float walk = 0.0f;  // width of the pavements beside it
	std::vector<WayPoint> points; // one alone: a round patch, where ways meet
};

// Levelled ground: a strip from one point to another (a bed), or a turned rectangle (a pad).
struct Level {
	float x0, z0, y0;    // a bed's beginning, or a pad's middle, and the height there
	float x1, z1, y1;    // a bed's end. A pad: half its width, then where its front looks (sin, cos)
	float half;          // a bed: half the width that is level. A pad: how far around it is
	float dig = 0.0f;    // a bed: how deep a trench runs along its middle. A pad: half its depth
	bool pad = false;
	bool bare = false;   // leaves the ground as it is: only no trees and stones there
	bool open = false;   // bare, and the grass stays too: an airfield
};

struct Layout {
	double x = 0.0, z = 0.0; // its middle, on the map
	Region region = Region::Temperate;
	std::vector<Placed> structures;
	std::vector<Way> ways;
	std::vector<Level> levels;
	// Where roads from outside begin: for the road with this number (StructurePlan::roads()).
	struct Gate {
		int road;
		float x, y, z;
		float out_x, out_z; // the way out
	};
	std::vector<Gate> gates;

	// Squares of kSquare metres, with the numbers of what touches them.
	static constexpr float kSquare = 32.0f;
	static constexpr float kLevelReach = 34.0f; // metres beyond what is level that the ground may be changed
	struct Grid {
		std::vector<std::uint32_t> first, items;
	};
	int squares_x = 0, squares_z = 0;
	float corner_x = 0.0f, corner_z = 0.0f;
	Grid level_grid, structure_grid, way_grid; // way_grid: way * 4096 + segment

	void finish(); // fills the grids
	// Calls fn(number) for what lies in squares within the box; the same one may come more than once.
	template <typename Fn>
	void within(const Grid &grid, float x0, float z0, float x1, float z1, const Fn &fn) const {
		const int i0 = std::max(0, int(std::floor((x0 - corner_x) / kSquare))), i1 = std::min(squares_x - 1, int(std::floor((x1 - corner_x) / kSquare)));
		const int j0 = std::max(0, int(std::floor((z0 - corner_z) / kSquare))), j1 = std::min(squares_z - 1, int(std::floor((z1 - corner_z) / kSquare)));
		for (int j = j0; j <= j1; ++j) {
			for (int i = i0; i <= i1; ++i) {
				const std::size_t at = std::size_t(j) * std::size_t(squares_x) + std::size_t(i);
				for (std::uint32_t k = grid.first[at]; k < grid.first[at + 1]; ++k) {
					fn(grid.items[k]);
				}
			}
		}
	}
	// How the ground at a place is changed. Add up several layouts, then apply().
	struct Change {
		float sum = 0.0f, weight = 0.0f; // of the heights it is drawn to
		float built = 0.0f;              // 0..1, how much of it is a yard, a street or a floor
		float dig = 0.0f;
		float apply(float natural) const { return (natural + sum) / (1.0f + weight) - dig; }
	};
	void shape(float px, float pz, float natural, Change &change) const;
};

// The land as it was before anybody built on it, looked up on a grid that is filled as it is asked for.
class Land {
public:
	struct Spot {
		float height = 0.0f;
		float water = worldgen::kNoWater; // level of the water that stands here
		float bad = 0.0f;                 // 0..1: cliffs, bare rock, glaciers
		bool wet = false;                 // water, its banks, or too close to the sea
	};
	Land(const worldgen::WorldSurface &surface, double x, double z, float step) : m_surface(surface), m_x(x), m_z(z), m_step(step) {}
	float height(float x, float z); // evened out over a step
	const Spot &spot(float x, float z) { return at(int(std::floor(x / m_step + 0.5f)), int(std::floor(z / m_step + 0.5f))); }
	const Spot &at(int i, int j);
	float step() const { return m_step; }
	const worldgen::WorldSurface &surface() const { return m_surface; }

private:
	const worldgen::WorldSurface &m_surface;
	double m_x, m_z;
	float m_step;
	std::unordered_map<std::uint64_t, Spot> m_spots;
};

// Puts things into a layout so that they never stand in each other, in water or half in a hill.
class Drafter {
public:
	Drafter(Layout &layout, Land &land, std::uint64_t seed) : rng(seed), out(layout), land(land) {}
	worldgen::Rng rng;
	Layout &out;
	Land &land;
	// Who builds here, and with what.
	int builder = 4, nation = 0;
	Region region = Region::Temperate;
	float steepest = 2.0f; // metres the land may differ from a building's floor under it
	float lowest = 2.6f;   // metres above the sea

	struct Rect {
		float x, z, sin, cos, half_x, half_z;
	};
	static Rect rect_of(const Info &what, float x, float z, float sin, float cos) { return { x, z, sin, cos, what.width * 0.5f, what.depth * 0.5f }; }
	static bool overlap(const Rect &a, const Rect &b, float gap);
	bool is_free(const Rect &rect, float gap = 0.0f) const;
	// What stands near from other places, which were laid out before this one (StructurePlan::lay).
	struct Other {
		const Layout *what;
		float x, z;  // its middle, from this one's
		float turn;  // -1: it lies half way round
	};
	std::vector<Other> others;
	bool clear_of_others(const Rect &rect, float gap, bool of_ways = true) const;
	void take(const Rect &rect);
	bool good_ground(const Rect &rect, float y);
	// Puts one there if it fits, with level ground for it at height `y`. Its number, or -1.
	int put(Kind kind, float x, float z, float sin, float cos, float y, float gap = 0.4f);
	// Small things and war works: stand on the ground as it will be. No level ground is made.
	int set(Kind kind, float x, float z, float sin, float cos);
	// A way whose points have their heights; its ground is levelled and kept free.
	void way(WayKind kind, float half, float walk, const std::vector<WayPoint> &points);
	void patch(WayKind kind, float half, float x, float y, float z);
	void finish(); // sets small things on the finished ground

private:
	std::uint64_t square_of(float x, float z) const;
	std::vector<Rect> m_taken;
	std::unordered_map<std::uint64_t, std::vector<std::uint32_t>> m_squares;
	std::vector<std::uint32_t> m_loose; // those set()
};

// Heights along a line of points: as the land lies, evened out, and never steeper than `grade`.
// `length[i]`: metres from point i to i + 1. Points with `fixed` keep their height.
void even_out(std::vector<float> &heights, const std::vector<float> &lengths, const std::vector<std::uint8_t> &fixed, float grade, int smooth);

} // namespace unp::structures
