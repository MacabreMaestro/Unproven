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
constexpr int kPaints = 12;  // faces of one part that can have a colour of their own, at most

// A flat side of a part.
struct Face {
	std::vector<Point> points;   // convex, counterclockwise seen from outside
	Point normal;
	int paint = 0;               // which of the part's colours it has
	int side = -1;               // the side of the part's box it lies on, or -1
	bool whole = false;          // a rectangle of whole cells on that side
	bool moving = false;         // of a servo or hinge: the half that turns
	bool grid = true;            // the editor may draw the grid on it (not on round things inside a box)
	bool glass = false;          // seen through: drawn apart (Build::Drawn), hides only other glass
	bool joint = false;          // of a frame's end, where another frame may meet it (Piece::joint)
	int piece = -1;              // the piece it is a side of; -1: a whole side of the box
};

// A convex piece of a part, for collisions.
struct Piece {
	struct Plane {
		Point normal;
		float offset = 0;            // normal.dot(p) = offset on it
		std::vector<Point> points;   // the piece's corners on it
		int side = -1;               // as for a face
		bool inner = false;          // another piece of the same part is behind it
		bool kept = false;           // a pane's inside face: collides where it is, not kGive in (build_solids.cpp)
	};
	std::vector<Plane> planes;
	bool moving = false;
	// A frame's end: where it meets another frame there, it is a block of its own colour (a corner of
	// the frames); else it is the colour of the rest of the frame (Build::joined()).
	bool joint = false;
};

// A convex piece as far as what else may go there is concerned: its corners, the ways its faces
// look and its edges run.
struct Hull {
	std::vector<Point> points, normals, edges;
};
// Whether two such have something in common, more than touching. Places in cells.
bool overlap(const Hull &a, const Point &at_a, const Hull &b, const Point &at_b);

// What turns on a servo (around an axis through its head, without end) or a hinge (between limits).
// kSlider: a carriage that slides along the track it stands on (Shape::rides), its head the body.
enum class Joint { kNone, kServo, kHinge, kSlider };

// N m a servo or hinge turns with at strength 100 (Shape::torque): a small one (1x1), a large one
// (3x3). A block in the world is 2.24 kg (a cell of 0.2 m at Vehicles.DENSITY, 280 kg/m^3); held
// level 1 m (5 cells) from the axis it weighs on it with 22 N m, so a small one at full strength
// holds about 550 blocks there (PartCatalog.strength_text()).
inline constexpr float kSmallTorque = 12000.0f;
inline constexpr float kLargeTorque = 24000.0f;
// Heavy duty hinges: the small one a little less than a large hinge, the large one four times that.
inline constexpr float kHeavyTorque = 20000.0f;
inline constexpr float kLargeHeavyTorque = 96000.0f;
// Heavy duty servos: twice a large servo, and the large one over three times that.
inline constexpr float kHeavyServoTorque = 48000.0f;
inline constexpr float kLargeHeavyServoTorque = 160000.0f;
// Carriages (Joint::kSlider): N they push with at strength 100 (Shape::torque). The heavy duty one is
// a rodless hydraulic cylinder, the track it rides on being the cylinder.
inline constexpr float kCarriageForce = 8000.0f;
inline constexpr float kHeavyCarriageForce = 40000.0f;

// A piston of a joint, only drawn (Vehicle, EditorStage: PistonLook), in cells of the part. Neither
// collides or closes anything.
//   rack 0 (heavy duty hinges): a cylinder from `base` (on what the joint stands on) toward `head`
//          (on what it turns), and a rod from `head` back toward `base`, each `cylinder` and `rod`
//          long, so that the two slide into each other as the joint turns.
//   rack not 0 (heavy duty servos): a rack and pinion. A cylinder `cylinder` long at each end of the
//          line from `base` to `head`, both on what the joint stands on, pointing in, and between
//          them a toothed bar `rod` long that turns the head: it moves `rack` cells along the line
//          (from base toward head) for each radian the head turns, and stands `rack` * `phase` from
//          the middle as built (a servo built turned to one end).
// `axis`: what the joint turns about (the pins of the brackets at the ends lie along it).
struct Rod {
	Point base, head, axis;
	float radius = 0.1f; // of the cylinder; the rod is half as thick
	float cylinder = 1.0f, rod = 1.0f;
	float rack = 0.0f, phase = 0.0f;
	Point built_at() const; // the middle of a rack's bar as built; the base of a piston
};

// A part turned one of the 24 ways, with the low corner of its box at 0.
struct Turned {
	Cell size;
	std::vector<Face> faces;
	std::vector<Piece> pieces;
	std::array<std::vector<bool>, kSides> covers; // per side and cell on it: hides what is behind
	int run_axis = -1;                            // parts in a row along it can be one piece
	int fixed_axes = 0;                           // bits of the axes it isn't stretched along (a panel's thickness)
	int uniform_axes = 0;                         // of glass: bits of the axes it is the same cell after cell along (a flat pane's face)
	Point joint_point, joint_axis;                // of a servo or hinge: what its moving half turns around (a carriage: slides along)
	Point joint_down;                             // of a carriage: toward the track it rides
	std::vector<Rod> rods;                        // its pistons (Rod)
	// Of a joint that collides as boxes (Shape::box_collision): the cells of its box that are its
	// moving half's (heavy duty hinges); none (head_high not above head_low) for the rest, whose
	// whole box is what they stand on.
	Point head_low, head_high;
	bool has_head_box() const { return head_high.x > head_low.x; }
	std::vector<Hull> hulls;                      // where nothing else may be
	bool covers_at(int side, const Cell &cell) const;
};

struct Shape {
	std::string name;
	bool solid = false;  // fills its box
	// Its flat sides can be dragged out and in, whole cells at a time (turned_of()): not joints,
	// controls, lights or bends; a straight pipe only along its length.
	bool stretchy = false;
	// Takes up its whole box for what else may go there, however it looks (thin pipes, servos).
	bool boxed = false;
	// To the physics a box, whatever it looks like (servos, hinges, controls).
	bool box_collision = false;
	// To closed spaces (Build::volumes()) its whole box, as a solid part is: controls, which look
	// like a box. Not pipes, which are round however they collide, nor joints.
	bool seals_box = false;
	// Whether it closes off spaces at all: what it looks like does, unless it is a pipe (hollow,
	// and air goes round it; Options::pipe in parts.cpp).
	bool closes = true;
	// Has glass (Face::glass): windows, their panes a quarter of a cell thick, flush with the faces of
	// blocks. `frames`: the frames made for it.
	bool glass = false;
	std::vector<int> frames;
	// A window's frame: a strip of the glass it goes on (`frame_of`) along one edge, in a colour of its
	// own. It goes only into glass (Build::why_not()) and with it; it doesn't collide (the glass does)
	// or close spaces. Its faces and the glass's are cut where they meet (Build::trimmed()).
	bool frame = false;
	int frame_of = -1;
	int frame_turn = 0; // how it is made turned from the glass: on glass of turn t, it has turn_after(t, turn_back(this))
	int frame_edge = -1; // which edge of the glass's outside (parts.cpp: window_edges())
	// Glass and frames: what kind of window they are made from (parts.cpp: Pane), -1 for other parts.
	// Stretched, they are made anew at that size (turned_of()), not scaled: a pane stays a quarter of a
	// cell thick where it meets the sides of its box, whatever its slope.
	int window = -1;
	Joint joint = Joint::kNone; // its moving half is the root of a body of its own
	float low = 0, high = 0;    // radians a hinge turns from how it is built; a servo has no end
	// Tracks and what rides them: 1 a track, 2 a heavy duty track (`track`); a carriage rides the
	// kind `rides`, along its joint axis, on the track under it (Turned::joint_down).
	int track = 0, rides = 0;
	// Of a servo or hinge: N m it turns with at strength 100 (kSmallTorque, kLargeTorque); the
	// game gives it that share of this its strength setting is.
	float torque = 0;
	float volume = 0;    // cells
	int paints = 1;
	// Files before format 4 kept only this many colours of it (0: all of them), and the colour it
	// gained since takes that of `copies` when such a file is read.
	int old_paints = 0;
	int copies = 0;
	std::array<Turned, kTurns> turned;
	// The turn that is this part's mirror image across an axis, and which paint becomes which.
	struct Mirror {
		int shape = -1; // the part it becomes (most are their own mirror image)
		int turn = -1;
		std::array<int, kPaints> paint{};
	};
	std::array<std::array<Mirror, 3>, kTurns> mirrors;
};

const std::vector<Shape> &shapes();
int find_shape(const std::string &name); // -1: no such part

constexpr int kMostStretch = 16; // cells a stretched part's box reaches along any axis at most

// A part turned, with its box `size` in cells: {0, 0, 0} or its own size is the part as it is; any
// other is it stretched to that box, every corner scaled along the axes (flat sides stay flat,
// convex pieces convex, so it shares cells, collides and is drawn as any part); glass and frames
// are made anew at that size (Shape::window). The same object for the same arguments, for as long
// as the program runs.
const Turned &turned_of(int shape, int turn, const Cell &size);
// Whether a part can have that box: its own, or a stretch of it (Shape::stretchy, 1..kMostStretch
// along each axis, a straight pipe only along its length, none along its fixed_axes).
bool can_stretch(int shape, int turn, const Cell &size);

// Where the axes go in a turn: the image of `p`, around 0.
Point turn_point(int turn, const Point &p);
// The turn that is `first` followed by a quarter turn around an axis.
int quarter_turn(int first, int axis, bool back);
int turn_after(int second, int first); // `first` and then `second`
int turn_back(int turn);               // the turn that undoes it

} // namespace unp::building
