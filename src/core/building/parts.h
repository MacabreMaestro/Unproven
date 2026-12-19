#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

// The parts vehicles are built from, as plain geometry on a grid of kCell metres. What a part is
// called, what it does and where it is listed is in scripts/vehicles/part_catalog.gd.
//
// Lengths here are in cells. A shape fills a box of whole cells; every corner is exact, so parts
// side by side meet without gaps and faces between them can be left out (build.h).
namespace unp::building {

constexpr float kCell = 0.2f; // metres

struct Cell {
	int x = 0, y = 0, z = 0;
	bool operator==(const Cell &o) const { return x == o.x && y == o.y && z == o.z; }
	bool operator!=(const Cell &o) const { return !(*this == o); }
	Cell operator+(const Cell &o) const { return { x + o.x, y + o.y, z + o.z }; }
	Cell operator-(const Cell &o) const { return { x - o.x, y - o.y, z - o.z }; }
	int operator[](int axis) const { return axis == 0 ? x : axis == 1 ? y : z; }
	int &operator[](int axis) { return axis == 0 ? x : axis == 1 ? y : z; }
};

struct CellHash {
	std::size_t operator()(const Cell &c) const {
		std::uint64_t h = (std::uint64_t(std::uint32_t(c.x)) * 0x9E3779B97F4A7C15ull) ^ (std::uint64_t(std::uint32_t(c.y)) * 0xC2B2AE3D27D4EB4Full) ^
				(std::uint64_t(std::uint32_t(c.z)) * 0x165667B19E3779F9ull);
		return std::size_t(h ^ (h >> 29));
	}
};

struct Point {
	float x = 0, y = 0, z = 0;
	Point operator+(const Point &o) const { return { x + o.x, y + o.y, z + o.z }; }
	Point operator-(const Point &o) const { return { x - o.x, y - o.y, z - o.z }; }
	Point operator*(float s) const { return { x * s, y * s, z * s }; }
	float operator[](int axis) const { return axis == 0 ? x : axis == 1 ? y : z; }
	float &operator[](int axis) { return axis == 0 ? x : axis == 1 ? y : z; }
	float dot(const Point &o) const { return x * o.x + y * o.y + z * o.z; }
	Point cross(const Point &o) const { return { y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x }; }
	float length() const;
	Point normalized() const;
};

// Directions 0..5: -x, +x, -y, +y, -z, +z.
constexpr int kSides = 6;
inline Cell side_step(int side) {
	Cell out;
	out[side / 2] = side % 2 ? 1 : -1;
	return out;
}

constexpr int kTurns = 24;   // ways to put a box on a grid
constexpr int kPaints = 8;   // faces of one part that can have a colour of their own, at most

// A flat side of a part.
struct Face {
	std::vector<Point> points;   // convex, counterclockwise seen from outside
	Point normal;
	int paint = 0;               // which of the part's colours it has
	int side = -1;               // the side of the part's box it lies on, or -1
	bool whole = false;          // a rectangle of whole cells on that side
	bool moving = false;         // of a pivot: the half that turns
};

// A convex piece of a part, for collisions.
struct Piece {
	struct Plane {
		Point normal;
		float offset = 0;            // normal.dot(p) = offset on it
		std::vector<Point> points;   // the piece's corners on it
		int side = -1;               // as for a face
		bool inner = false;          // another piece of the same part is behind it
	};
	std::vector<Plane> planes;
	bool moving = false;
};

enum class Joint { kNone, kPivot, kRotor };

// A part turned one of the 24 ways, with the low corner of its box at 0.
struct Turned {
	Cell size;
	std::vector<Face> faces;
	std::vector<Piece> pieces;
	std::array<std::vector<bool>, kSides> covers; // per side and cell on it: hides what is behind
	int run_axis = -1;                            // parts in a row along it can be one piece
	bool covers_at(int side, const Cell &cell) const;
};

struct Shape {
	std::string name;
	bool solid = false;  // fills its box
	Joint joint = Joint::kNone; // its +y half is the root of a body of its own, turning around y
	float volume = 0;    // cells
	int paints = 1;
	std::array<Turned, kTurns> turned;
	// The turn that is this part's mirror image across an axis, and which paint becomes which.
	struct Mirror {
		int turn = -1;
		std::array<int, kPaints> paint{};
	};
	std::array<std::array<Mirror, 3>, kTurns> mirrors;
};

const std::vector<Shape> &shapes();
int find_shape(const std::string &name); // -1: no such part

// Where the axes go in a turn: the image of `p`, around 0.
Point turn_point(int turn, const Point &p);
// The turn that is `first` followed by a quarter turn around an axis.
int quarter_turn(int first, int axis, bool back);

} // namespace unp::building
