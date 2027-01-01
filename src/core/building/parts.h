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

// The ways a part can stand on the grid: 24 turns, and the same 24 of its mirror image (across its own
// x). A part that is its own mirror image never needs the latter (Shape::mirrors); one that isn't, such as
// a servo, which turns the other way round in a mirror, or a corner longer one way than the other,
// is itself mirrored: there are no second parts for the other hand.
constexpr int kRotations = 24;
constexpr int kTurns = 2 * kRotations;
constexpr bool is_mirrored(int turn) { return turn >= kRotations; }
constexpr int kPaints = 12;  // faces of one part that can have a colour of their own, at most

// A flat side of a part.
// A machine has details that are only drawn near by, and plain forms in their place from further away.
enum class Seen : std::uint8_t { kAlways, kNear, kFar };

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
	int apart = 0;               // Piece::apart
	int piece = -1;              // the piece it is a side of; -1: a whole side of the box
	Seen seen = Seen::kAlways;   // (the kFar ones are Turned::far_faces)
	bool detail = false;         // of a machine drawn apart from what is solid of it (engines): inside the box nothing is looked for that hides it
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
	// What the physics has of the part in place of the rest (a stair's ramp): never drawn, not
	// where nothing else may go, no weight, and no wall to air or to the faces of others.
	bool ramp = false;
	// Drawn by the game, not with the hull: 1 what turns or goes up and down with the wheels (a wheel,
	// an axle's beam, a steering wheel), 2 and 3 what bends with it (an axle's springs at its -x end and
	// its +x end). Nothing to the physics by itself (Build::body_solids()).
	int apart = 0;
};

// A convex piece as far as what else may go there is concerned: its corners, the ways its faces
// look and its edges run.
struct Hull {
	std::vector<Point> points, normals, edges;
};
// Whether two such have something in common, more than touching. Places in cells.
bool overlap(const Hull &a, const Point &at_a, const Hull &b, const Point &at_b);
Hull hull_of(const std::vector<Point> &points); // around them

// What a part does in a drivetrain (drive_plan.h). Whatever is joined at its shaft faces (Shaft) turns
// together, or in a ratio.
enum class Drive {
	kNone,
	kShaft,        // straight, a corner or a tee: all its faces turn as one
	kEngine,       // a section of crankshaft with its cylinders
	kGearbox,      // two faces, in a gear between them; the thicker the more torque it takes
	kDifferential, // a shaft through it along z, and one to each side (x) that share its torque
	kAxle,         // the same with a wheel's hub at each end, on leaf springs
	kHub,          // a shaft face in, a wheel's hub out, held fast
	kArm,          // an independent suspension: a shaft face on the vehicle, a wheel's hub that goes up and down
	kTransfer,     // a shaft face in, above, and two out that share its torque, one each way
	kManifold,     // on the ports of an engine's cylinders
	kWheel,        // a hub face on each side
	kSeat,         // whoever sits in it drives
};
// Of the driver's seat as it is made (cells): where the hips are on its cushion, and its steering wheel
// (its middle, and the foot of its column).
inline constexpr Point kSeatHips{ 1.5f, 2.0f, 4.35f }, kSeatHand{ 1.5f, 3.95f, 2.15f }, kSeatFoot{ 1.5f, 0.3f, 0.35f };

// Where a shaft or a wheel's hub ends on the outside of a part: joined with one that ends there
// from the other side.
struct Shaft {
	Point at;         // cells, on a side of the part's box
	Point way;        // out of the part
	bool hub = false; // a wheel goes on it, or this is the wheel's; else a shaft
};

// What goes through a manifold (engines.h), in the order of the parts.
enum class Service : std::uint8_t { kAir, kFuel, kCoolant, kExhaust };
constexpr int kServices = 4;

// Where a manifold goes on a cylinder, or is on one.
struct Port {
	Service kind = Service::kAir;
	int slot = 0;     // which cylinder of its section
	Point at;         // cells, on the side of the cylinder
	Point way;        // out of the part
	Point out;        // the way its cylinder points, from the shaft
};

// What turns on a servo (around an axis through its head, without end) or a hinge (between limits).
// kSlider: a carriage that slides along a run of track (Shape::rides): its own and the tracks in line
// with it (Build::track_under()).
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
// Carriages (Joint::kSlider): N they push with at strength 100 (Shape::torque). The heavy duty one
// rides in a double hydraulic cylinder, its track.
inline constexpr float kCarriageForce = 8000.0f;
inline constexpr float kHeavyCarriageForce = 40000.0f;

// A piston of a heavy duty hinge, only drawn (Vehicle, EditorStage: PistonLook), in cells of the
// part; it neither collides nor closes anything. A cylinder from `base` (on what the joint stands on)
// toward `head` (on what it turns), and a rod from `head` back toward `base`, each `cylinder` and
// `rod` long, so that the two slide into each other as the joint turns. `axis`: what the joint turns
// about (the pins at the ends lie along it). `paint`: the part's colour it is drawn in.
struct Rod {
	Point base, head, axis;
	float radius = 0.1f; // of the cylinder; the rod is half as thick
	float cylinder = 1.0f, rod = 1.0f;
	int paint = 0;
};

// A part turned one of the 24 ways, with the low corner of its box at 0.
struct Turned {
	Cell size;
	std::vector<Face> faces;
	std::vector<Face> far_faces;                  // only drawn, and only far away, in place of those that are Seen::kNear
	std::vector<Piece> pieces;
	std::array<std::vector<bool>, kSides> covers; // per side and cell on it: hides what is behind
	int run_axis = -1;                            // parts in a row along it can be one piece
	int fixed_axes = 0;                           // bits of the axes it isn't stretched along (a panel's thickness)
	int uniform_axes = 0;                         // of glass: bits of the axes it is the same cell after cell along (a flat pane's face)
	// Of a servo or hinge: what its moving half turns around, the right-hand way (so that a mirrored one
	// turns as its mirror image does); a carriage slides along it. Of an engine's section and of a manifold
	// on it, joint_point is the middle of the crankcase.
	Point joint_point, joint_axis;
	Point track_at;                               // of a carriage: the middle of its own cell of track
	// The cell its settings and links go by, from its low corner: the first that is all its own
	// (own_cell()), where no other part can be; its low corner if it has none such.
	Cell key;
	std::vector<Rod> rods;                        // its pistons (Rod)
	std::vector<Shaft> shafts;                    // of a part of a drivetrain (Shape::drive)
	std::vector<Port> ports;                      // of an engine's section or a manifold
	// Of a joint that collides as boxes (Shape::box_collision): the cells of its box that are its
	// moving half's (heavy duty hinges); none (head_high not above head_low) for the rest, whose
	// whole box is what they stand on. With a base box as well, only these two boxes are the part's,
	// to the physics and to what else may go there; the rest of its box is free (a 5x5 base under
	// a 3x3 head).
	Point head_low, head_high, base_low, base_high;
	bool has_head_box() const { return head_high.x > head_low.x; }
	bool has_base_box() const { return base_high.x > base_low.x; }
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
	// Stairs: what kind (parts.cpp: Stair), -1 for other parts. Stretched, they are made anew at that
	// size, as glass is: their side panels and treads stay as thick. To the physics a ramp (Piece::ramp).
	int stair = -1;
	// Ladders: what kind (parts.cpp: Ladder), -1 for other parts. Nothing to the physics (they are
	// climbed: the game holds a climber to them) and nothing to closed spaces; to other parts and
	// to the editor's mouse their whole box (Build::cast()). Their grips are along x, through
	// Turned::grip (cells, the middle of the grip) and as long as `grip_span`.
	int ladder = -1;
	float grip_span = 0;
	Joint joint = Joint::kNone; // its moving half is the root of a body of its own
	float low = 0, high = 0;    // radians a hinge turns from how it is built; a servo has no end
	// Tracks and what rides them: 1 a track, 2 a heavy duty track (`track`). A carriage is a track
	// and a carriage on it (`rides` its kind of track, Turned::track_at its cell), which slides along
	// its joint axis on that and the tracks of its kind in line with it.
	int track = 0, rides = 0;
	// Of a servo or hinge: N m it turns with at strength 100 (kSmallTorque, kLargeTorque); the
	// game gives it that share of this its strength setting is.
	float torque = 0;
	Drive drive = Drive::kNone;
	int engine_size = 0; // of an engine's section: kEngineSize
	bool radial = false; // with cylinders all around
	Service service = Service::kAir; // of a manifold
	float weight = 0;    // kg, of a machine as it is made (stretched, by its volume); 0: as its material
	float volume = 0;    // cells
	int paints = 1;
	// Colours of what the game draws on it (a control's handle and frame, a lamp's lens and cage):
	// the last `decor` of its paints, from `decor_from`, which no face has. Placed, they take
	// `decor_colors` (0xRRGGBB), whatever colour the part is placed in.
	int decor = 0, decor_from = 0;
	std::array<std::uint32_t, 4> decor_colors{};
	// The colours its paints have as it is placed (0xRRGGBB); kPlacedColor: the one it is placed in.
	static constexpr std::uint32_t kPlacedColor = 0xFF000000u;
	std::array<std::uint32_t, kPaints> own_colors{};
	// Files before format 4 kept only this many colours of it (0: all of them), and the colour it
	// gained since takes that of `copies` when such a file is read.
	int old_paints = 0;
	int copies = 0;
	std::array<Turned, kTurns> turned;
	// It looks one way though its pieces don't say so, for what the game draws on it (a dial's pointer, a
	// lamp's bulb): alike only left to right, across its own x, whatever its pieces are.
	bool faced = false;
	// The turn that is this part's mirror image across an axis, and which paint becomes which.
	struct Mirror {
		int shape = -1; // the part it becomes: itself, but for a window's frames, which are of an edge of their glass
		int turn = -1;
		std::array<int, kPaints> paint{};
	};
	std::array<std::array<Mirror, 3>, kTurns> mirrors;
	// The first turn it looks and works the same in as in each: a block's are all 0.
	std::array<int, kTurns> same{};
	// Which of its colours in each turn is where each is in that turn (`same`).
	std::array<std::array<int, kPaints>, kTurns> same_paint{};
};

const std::vector<Shape> &shapes();
int find_shape(const std::string &name); // -1: no such part

// Parts there no longer are, and what they are now: another part, turned. Old files and hotbars have them.
struct Retired {
	std::string name;
	int shape = -1;
	int turn = 0;                    // turned t, it is the new one turned turn_after(t, this)
	std::uint32_t setup = 0;         // Make::setup
	// Of an engine: its box as it was made, and where in it the middle of its crankcase was, which stays where it is.
	Cell size;
	Point middle;
	std::array<int, kPaints> paint{}; // which of the new one's paints each of its was
	bool reversed = false;           // a servo whose angles counted the other way (Part::kReversed)
};
const Retired *find_retired(const std::string &name); // null: none

constexpr int kMostStretch = 16; // cells a stretched part's box reaches along any axis at most

// How one part of a shape is made: stretched to a box ({0, 0, 0}: its own), or of a shape that can be made
// in many ways (engines.h: an engine's section, a manifold) which of them. Those aren't stretched: their
// size follows from their setup.
struct Make {
	Cell size;
	std::uint32_t setup = 0;
	Make() = default;
	Make(const Cell &size_, std::uint32_t setup_ = 0) : size(size_), setup(setup_) {}
};

// A part turned, with its box `size` in cells: {0, 0, 0} or its own size is the part as it is; any
// other is it stretched to that box, every corner scaled along the axes (flat sides stay flat,
// convex pieces convex, so it shares cells, collides and is drawn as any part); glass and frames
// are made anew at that size (Shape::window). The same object for the same arguments, for as long
// as the program runs.
const Turned &turned_of(int shape, int turn, const Make &make);
// Whether there can be such a part.
bool can_make(int shape, int turn, const Make &make);
// Whether a part can have that box: its own, or a stretch of it (Shape::stretchy, 1..kMostStretch
// along each axis, a straight pipe only along its length, none along its fixed_axes).
bool can_stretch(int shape, int turn, const Cell &size);
// The box a part has once a side of its box (0..5: -x, +x, -y ...) is dragged out by `cells` (in: less
// than 0), as near to it as it can have. Most parts grow at that side alone; a wheel all
// round, and an axle at both ends, so that the hub or the shaft stays in the middle of a cell.
void drag_side(int shape, int turn, Cell &at, Cell &size, int side, int cells);

// Where the axes go in a turn: the image of `p`, around 0.
Point turn_point(int turn, const Point &p);
// The turn that is `first` followed by a quarter turn around an axis.
int quarter_turn(int first, int axis, bool back);
int turn_after(int second, int first); // `first` and then `second`
int mirrored_turn(int turn, int axis); // `turn` and then mirrored across an axis
int turn_back(int turn);               // the turn that undoes it

} // namespace unp::building
