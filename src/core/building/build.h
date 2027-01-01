#pragma once
#include "core/building/parts.h"
#include "core/common/dry_spaces.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

// What somebody has built: parts in the cells of a grid, with every change undoable. The editor,
// saved files, shared building and the vehicles in the world all use this one thing.
//
// Cells are whole numbers; metres = cell * kCell, the low corner of a cell. -z is ahead. A part is
// known by the cell at the low corner of its box and its turn (a Spot): two parts can begin in one
// cell as long as they are turned differently and their shapes don't meet.
//
// Every part belongs to a body, by its number: 0 is the main one. A servo or a hinge joins two: its
// foot is of one, its turning half of another. What is built on that half is of the other body
// and moves with it. A body that no joint holds is loose: pasted parts, or what was on a joint that
// is gone. Bodies are joined with merge_bodies().
//
// Parts may share a cell where their shapes don't meet: two wedges make a block.
//
// A part can be stretched (turned_of()): its box is then another size, and everything about it
// (what it takes up, how it is drawn, how it collides) follows. So it is with the setup of an engine's
// section (engines.h): which cylinders it has.
namespace unp::building {

constexpr std::uint32_t kWhite = 0xFFFFFF;

// What a part is made of (Part::material): 0 light alloy (a thin skin on a frame: what every part
// was before materials, and still the default), 1 wood, 2 aluminium, 3 steel, the last three solid.
constexpr int kMaterials = 4;
// kg/m^3 of all of a part's volume.
constexpr float kMaterialDensity[kMaterials] = { 280.0f, 550.0f, 2700.0f, 7850.0f };
inline float material_density(int material) { return kMaterialDensity[material >= 0 && material < kMaterials ? material : 0]; }

// Where a part is: the low corner of its box, and its turn.
struct Spot {
	Cell at;
	int turn = 0;
	Spot() = default;
	Spot(const Cell &at_, int turn_) : at(at_), turn(turn_) {}
	bool operator==(const Spot &o) const { return at == o.at && turn == o.turn; }
	bool operator!=(const Spot &o) const { return !(*this == o); }
};

struct SpotHash {
	std::size_t operator()(const Spot &s) const { return CellHash()(s.at) * 31u + std::size_t(s.turn); }
};

struct Part {
	static constexpr std::uint8_t kPrimary = 1; // of a servo or hinge: the body on it collides with everything
	static constexpr std::uint8_t kReversed = 2; // it counts its angles the other way than its turn says (Retired::reversed)
	static constexpr std::uint8_t kFlags = kPrimary | kReversed;
	std::uint16_t shape = 0;
	std::uint8_t turn = 0;
	std::uint8_t flags = 0; // only for servos and hinges
	std::uint32_t body = 0; // the body it (a joint: its foot) belongs to; 0 the main one
	std::uint32_t head = 0; // a servo or hinge: the body of its turning half, never 0
	Cell size;              // its box when stretched (can_stretch()); {0, 0, 0}: as it is
	std::uint32_t setup = 0; // of an engine's section or a manifold (Make::setup)
	std::uint8_t material = 0; // kMaterials
	std::array<std::uint32_t, kPaints> paint; // 0xRRGGBB
	Part() { paint.fill(kWhite); }
	bool is_joint() const { return form().joint != Joint::kNone; }
	// The body of one half: the turning one, or the rest.
	std::uint32_t body_of(bool moving) const { return moving && is_joint() ? head : body; }
	bool operator==(const Part &o) const {
		return shape == o.shape && turn == o.turn && flags == o.flags && body == o.body && (!is_joint() || head == o.head) && material == o.material && setup == o.setup &&
				turned().size == o.turned().size && std::equal(paint.begin(), paint.begin() + form().paints, o.paint.begin()); // the rest isn't used
	}
	const Shape &form() const { return shapes()[shape]; }
	Make make() const { return { size, setup }; }
	const Turned &turned() const { return turned_of(shape, turn, make()); }
	bool stretched() const { return setup == 0 && size != Cell{} && size != form().turned[turn].size; }
	float volume() const; // cells
	// kg: a machine weighs what it does (Shape::weight), whatever its material says.
	float mass() const;
};

// One part changed: what was at its spot (at, turn) and what is now.
struct Change {
	Cell at;
	int turn = 0;
	bool had = false, has = false;
	Part before, after;
	Spot spot() const { return { at, turn }; }
};
using Step = std::vector<Change>;

struct Hit {
	Cell part;          // the part that is hit
	int turn = 0;       // and its turn: with `part`, its Spot
	Cell free;          // the free cell in front of it, where the next part goes
	Cell front;         // the cell just in front of the face: the part's own one for a slope, where another may fit
	int side = 0;       // the way out of the part from there
	int paint = 0;      // which of its colours
	bool moving = false; // the turning half of a servo or hinge
	float distance = 0; // metres
	Point point, normal;
};

struct Mesh {
	std::vector<Point> points; // metres
	std::vector<Point> normals;
	std::vector<std::uint32_t> colors;
	std::vector<float> bodies;  // which body each point is of: body_key()
	std::vector<float> grid;    // 1 where the editor may draw the lines of the grid (not on round things)
	std::vector<std::int32_t> indices;
	std::vector<std::int32_t> far; // the same from far away, with plain forms for details; empty: as near by
};

// A number for a body (0: the main one) that the picture carries, the same wherever it is asked for.
// Exact in a float.
float body_key(std::uint32_t body);
// The number old files (before bodies had numbers) give the body on the joint at this cell.
std::uint32_t legacy_body(const Cell &joint);

// Spaces that parts close off on every side (build_volumes.cpp): air that can't reach the outside
// air, with what stands in it. Air goes from cell to cell, and through cells with parts in them in
// small cells (kFine a side) that no piece of a part reaches into; only what doesn't turn counts (not
// the heads of servos and hinges). Solid parts and controls take their whole box; pipes are round.
// What stands in a space touches it and nothing else (no outside air, no other space): it is
// part of the space, as is what is behind a wall's inner layer when a wall is thick.
struct Volumes {
	static constexpr std::int32_t kOutside = -1; // a cell outside air reaches
	static constexpr std::int32_t kWall = -2;    // a cell of parts that is in no space
	struct One {
		std::vector<Spot> parts; // those that stand in it
		std::uint32_t body = 0;  // the body most of its walls are of
		Cell first;              // its first cell (by z, then y, then x)
		Cell low, high;          // the box around its cells
		std::size_t cells = 0;
		float space = 0;         // m^3 of it, what stands in it included
	};
	std::vector<One> list;
	Cell low, size;                  // the cells `label` is for
	std::vector<std::int32_t> label; // per cell: its space, kOutside or kWall
	// Cells with parts that leave air in them, looked at in kFine^3 small cells: cell (its number in
	// `label`) -> its small cells' spaces in `fine` (kWall where a part is), by x, then y, then z.
	static constexpr int kFine = 4;
	std::unordered_map<std::size_t, std::int32_t> mixed;
	std::vector<std::array<std::int32_t, kFine * kFine * kFine>> fine;
	std::unordered_map<Spot, int, SpotHash> standing; // part -> the space it stands in
	// part -> the spaces it is a wall of (it touches them, and the outside or another space)
	std::unordered_map<Spot, std::vector<std::int32_t>, SpotHash> walling;
	// Whether a part stands in or is a wall of a space.
	bool touches(const Spot &part, std::int32_t volume) const;
	bool too_large = false;          // too many cells to look at: no spaces are found
	// The space a cell is of, kOutside outside `label`.
	std::int32_t at(const Cell &cell) const;
	// The space a point (cells) is in: of its small cell where its cell is looked at in them.
	std::int32_t at_point(const Point &p) const;
	// The first space on a ray (metres), -1 if none.
	int along(const Point &from, const Point &way) const;
};

// What a space becomes when the build is made into a vehicle.
enum class Fill : std::uint8_t {
	kRoom,   // as it is: walked in, all of it drawn and solid
	kSolid,  // one solid body inside its walls, still drawn
	kHidden, // one solid body, and nothing inside its walls is drawn
};
struct Filling {
	Volumes volumes;
	std::vector<Fill> kinds; // per space
	bool fills(int volume) const { return volume >= 0 && kinds[std::size_t(volume)] != Fill::kRoom; }
	bool hides(int volume) const { return volume >= 0 && kinds[std::size_t(volume)] == Fill::kHidden; }
};

struct Solid { // a collision shape, in metres
	bool box = true;
	float density = kMaterialDensity[0]; // kg/m^3: of the parts in it (all of one material), for where the mass is
	Point middle, half;        // a box
	std::vector<Point> points; // or the corners of something convex
	bool stairs = false;       // a stair's ramp: walked up without slipping (physics: stairs_material())
};

// One of the bodies a build is made of. The first is the main one; parents come before what hangs on them.
struct BodyPlan {
	std::uint32_t id = 0;  // Part::body
	bool main = true;
	bool loose = false;    // held by no joint: on its own in the world
	bool primary = true;   // collides with everything; else only with the ground
	Cell joint;            // the servo or hinge it turns on (not for the main one or a loose one)
	int joint_turn = 0;
	Cell key;              // its settings and links go by this (Build::key_of())
	int parent = 0;        // the body that one is on
	Joint kind = Joint::kNone;
	Point hinge, axis;     // metres, and what it turns around
	float low = 0, high = 0; // a hinge's limits (radians from how it is built); a servo has none; a carriage's, metres along its track
	std::vector<std::uint32_t> paint; // its joint part's colours (Part::paint): what draws its pistons
	bool large = false;    // a large servo or hinge (more than one cell)
	float torque = 0;      // N m at strength 100 (Shape::torque)
	int shape = -1;        // of the joint it turns on
	float volume = 0;      // of its parts, m^3
	float mass = 0;        // of its parts, kg (Part::mass())
	int parts = 0;
	std::vector<std::uint32_t> merged; // other bodies that are part of this one (fixed joints)
	bool has(std::uint32_t body) const { return body == id || std::find(merged.begin(), merged.end(), body) != merged.end(); }
};

class Build {
public:
	static constexpr int kReach = 250;         // cells from the middle: 100 m from side to side
	static constexpr std::size_t kMostParts = 200000;
	static constexpr int kChunk = 16;          // cells: what is drawn anew after a change
	// What collisions leave out of every surface, inside and out: a tenth of a cell.
	static constexpr float kGive = 0.1f;
	static constexpr float kWheelCore = 0.7f;  // a wheel's shape to the physics, of its size (its tire goes up into its core)
	static constexpr float kAxleClear = 0.75f; // cells from an axle's bottom up to its shape: its beam moves there

	// kNotOnGlass: a frame (Shape::frame) goes only into glass.
	enum class Refusal { kNone, kTaken, kTooFar, kTooMany, kNoSuchPart, kNotOnGlass };
	// `make`: its box if it is stretched, {0, 0, 0} if not, or its setup (can_make()).
	Refusal why_not(const Cell &at, int shape, int turn, const Make &make = {}) const;
	// Why two bodies can't become one: they are the same, one turns on a joint of the other, or joints
	// already join them some other way (one body would hang on two joints, or on itself). So every
	// servo and hinge always turns a body of its own.
	enum class MergeRefusal { kNone, kSame, kNoSuchBody, kOwnJoint, kLoop };
	MergeRefusal why_not_merge(std::uint32_t a, std::uint32_t b) const;

	// Where a part could go without going into another, and what it goes into: those parts.
	std::vector<Spot> in_the_way(const Cell &at, int shape, int turn, const Make &make = {}) const;

	std::size_t count() const { return m_parts.size(); }
	// The same for the same parts, however they got there (but for a chance of 1 in 2^64). Costs nothing to ask.
	std::uint64_t fingerprint() const { return m_print; }
	const Part *part(const Spot &at) const;
	// Of a carriage at `at` turned `turn`, of the body `body`: cells it can slide back (`back`) and on
	// (`ahead`) from where it is built, along its own track and those of its kind and body in line
	// with it (tracks, and other carriages' own); false if it is no carriage.
	bool track_under(const Cell &at, int shape, int turn, std::uint32_t body, int &back, int &ahead) const;
	// The part that begins in this cell; if several do, the one of the lowest turn.
	const Part *part(const Cell &at) const;
	const std::unordered_map<Spot, Part, SpotHash> &parts() const { return m_parts; }
	// The part whose settings and links go by this cell (key_of()); one that only begins there, or none,
	// if there is no such.
	const Part *keyed(const Cell &key, Spot &at) const;
	// The cell a part's settings and links go by (Turned::key).
	static Cell key_of(const Spot &at, const Part &part) { return at.at + part.turned().key; }
	// The part that has this cell, if any: one of them, if it is shared.
	bool find(const Cell &cell, Spot &at) const;
	// All parts in this cell, by their Spot.
	template <class F>
	void each_in(const Cell &cell, F f) const {
		const auto first = m_cells.find(cell);
		if (first == m_cells.end()) {
			return;
		}
		f(first->second);
		const auto [from, to] = m_more.equal_range(cell);
		for (auto it = from; it != to; ++it) {
			f(it->second);
		}
	}
	void bounds(Cell &low, Cell &high) const; // high: the last cells

	// Changes between begin() and end() are one step to undo.
	void begin() { m_step.clear(); }
	bool place(const Cell &at, const Part &part); // its Spot: at, part.turn
	bool remove(const Spot &at);
	bool remove(const Cell &at); // part(at)
	bool set_paint(const Spot &at, int paint, std::uint32_t color);
	bool set_flags(const Spot &at, std::uint8_t flags);
	bool set_material(const Spot &at, int material);
	// The mass of every part (kg) and where its middle is (metres).
	void mass_of(float &mass, Point &centre) const;
	// A part's box made another size, its low corner moved to `to` (the part as it was otherwise):
	// as a removal and a placing in one step, or nothing if it can't be (why_not() of the new one,
	// leaving the part itself out).
	bool reshape(const Spot &at, const Cell &to, const Cell &size);
	// Sections of an engine made with other cylinders (Part::setup), each where its crankcase is. What the new
	// cylinders would go into goes, and so do manifolds whose cylinder does: refit_cost() says which those
	// are. False, with nothing changed, if one can't be (why_not_refit()).
	struct Refit {
		Spot at;
		std::uint32_t setup = 0;
	};
	std::vector<Spot> refit_cost(const std::vector<Refit> &all) const;
	Refusal why_not_refit(const std::vector<Refit> &all) const;
	bool refit(const std::vector<Refit> &all);
	static Cell refit_at(const Spot &at, const Part &part, std::uint32_t setup); // where its box begins then
	// Where a frame goes on the glass at `hit` (a point on it, cells) nearest it: along the edge of a
	// pane or across it on a line of cells, of the frames made for that glass (Shape::frames), turned
	// and stretched to lie in it. False if there is no glass there or that frame is there already.
	struct FrameSpot {
		Cell at;
		int shape = -1, turn = 0;
		Cell size;
	};
	bool frame_for(const Point &hit, FrameSpot &out) const;
	Refusal why_not_reshape(const Spot &at, const Cell &to, const Cell &size) const;
	// Two bodies become one, the main one if either is (why_not_merge()). How many parts changed.
	int merge_bodies(std::uint32_t a, std::uint32_t b);
	// A number for a new body that no part has.
	std::uint32_t new_body() const;
	bool has_body(std::uint32_t body) const;
	const Step &end(int most_undo);
	void move(const Cell &by); // everything; not undoable
	void clear();

	bool can_undo() const { return !m_done.empty(); }
	bool can_redo() const { return !m_undone.empty(); }
	// What was changed. Parts that somebody else has changed since stay as they are.
	Step undo();
	Step redo();
	void forget_steps();

	// What a ray meets first (metres). `shapes`: only parts of these (a flag for each shape), seen through all others.
	bool cast(const Point &from, const Point &way, Hit &out, const std::vector<bool> *shapes = nullptr) const;
	// Parts with a cell in the box.
	std::vector<Spot> parts_in(const Cell &low, const Cell &high) const;
	// Faces (part, paint) that can be seen from outside, without looking through openings.
	std::vector<std::pair<Spot, int>> outer_faces() const;
	// The faces (part, paint) of one flat side: those in the same plane as this one that touch it,
	// or one that does.
	std::vector<std::pair<Spot, int>> plane_faces(const Spot &part, int paint) const;

	// Spaces closed off on every side (Volumes); none if there are more than kMostVolumeCells to look at.
	static constexpr std::size_t kMostVolumeCells = 24000000;
	Volumes volumes() const;
	// The walls around a space as seen from inside it, a little inside them. `outer`: what a hidden
	// space takes in, out to the outside of its own walls (those of no other space) and the inside
	// of walls it shares with another space.
	Mesh volume_mesh(const Volumes &volumes, int volume, bool outer = false) const;
	// The edges of a mesh where it folds or ends, not those between triangles of one flat face, as
	// pairs of points (their ends).
	static std::vector<Point> edges_of(const Mesh &mesh);
	std::vector<Point> volume_edges(const Volumes &volumes, int volume, bool outer = false) const; // of volume_mesh(), on the walls
	// Where no water gets to, in the frame of the build: all of its spaces, in cubes of half a cell (of
	// a whole one in a large build). Empty if there are none.
	DrySpaces dry_spaces(const Volumes &volumes) const;
	static constexpr std::size_t kMostFineDryCells = 1000000;
	// The spaces, each what the mark in it says (a cell in it, and what it becomes; of several
	// marks in one space the last kind of Fill counts), else a room.
	Filling filling(const std::vector<std::pair<Cell, Fill>> &marks) const;

	std::vector<BodyPlan> bodies() const;
	// The bodies as filled spaces leave them (`filling` may be null: as bodies() is):
	// * a body that is in a filled space (stands in it) and is none of its walls is secondary: it
	//   doesn't knock against the fill (a door in the wall is a wall of it, and stays as it is);
	// * a servo or hinge whose turning body is in or on a hidden space (a door in its wall, an arm
	//   inside) is fixed: that body becomes part of the one it hangs on (BodyPlan::merged), one
	//   body fewer. One that turns a body outside the space still turns it, even from inside.
	std::vector<BodyPlan> bodies(const Filling *filling) const;
	// The part of the picture in one chunk, or of one body, in as few triangles as possible.
	// `filling` (may be null): hidden spaces leave out what stands in them and the walls' inner faces.
	// Glass (Face::glass) is drawn apart, into `glass` if it is given, else not at all; with `dark`,
	// the glass in the walls of hidden spaces there, which isn't seen through.
	// `glass_lines`: the outlines of each glass part's faces there (edges_of()), metres, as pairs of points.
	Mesh chunk_mesh(const Cell &chunk, Mesh *glass = nullptr, std::vector<Point> *glass_lines = nullptr) const;
	Mesh body_mesh(const std::vector<BodyPlan> &plan, int body, const Filling *filling = nullptr, Mesh *glass = nullptr, Mesh *dark = nullptr, int apart = 0) const;
	// Collision shapes of one body: few, and kGive smaller all round, so that doors clear their frames.
	// `filling` (may be null): a filled space of this body is solid, without what stands in it.
	std::vector<Solid> body_solids(const std::vector<BodyPlan> &plan, int body, const Filling *filling = nullptr) const;
	static Mesh part_mesh(int shape, int turn);
	// With its paint, both halves of a joint, its low corner at 0; its glass in it, or in `glass`.
	static Mesh part_mesh(const Part &part, Mesh *glass = nullptr);
	// What of a part the game draws apart from the hull (Piece::apart), alone: metres, from where it begins.
	static Mesh apart_mesh(const Part &part, int apart);

	std::vector<std::uint8_t> to_bytes() const;
	bool take_bytes(const std::uint8_t *data, std::size_t size); // false, with nothing changed, if it can't be read
	// Of the bytes taken last: parts there no longer are (Retired) whose settings went by another cell than those
	// of the part they became, as (that cell, the one now).
	const std::vector<std::pair<Cell, Cell>> &moved_keys() const { return m_moved_keys; }
	// Changes made elsewhere, for shared building.
	static std::vector<std::uint8_t> step_to_bytes(const Step &step);
	static constexpr int kAllApart = -1; // body_mesh(): what is drawn apart (Piece::apart) too
	bool take_step(const std::uint8_t *data, std::size_t size, Step &done);

private:
	struct Drawn;
	void put(const Cell &at, const Part &part);
	void drop(const Spot &at);
	void apply(const Spot &at, const Part *now);
	Step revert(const Step &step, bool back);
	Refusal why_not(const Cell &at, int shape, int turn, const Make &make, const Spot *leaving_out) const;
	// Whether something of the same body hides this face.
	// `drawing`: glass hides only glass, since what is behind it is seen. Not drawing (collisions),
	// frames hide nothing: they don't collide.
	bool hidden(const Spot &at, const Part &part, const Face &face, bool drawing = false) const;
	// What is seen of a face of glass or a frame (in cells, convex pieces): all of it but where
	// something touches it from in front, or it is inside something (glass in a frame, a frame in
	// another at a corner), or a frame lies on it (glass under a frame; of two frames, the one that
	// comes first is seen). Glass cuts only glass, so a frame inside glass is seen through it.
	std::vector<std::vector<Point>> trimmed(const Spot &at, const Part &part, const Face &face) const;
	// Whether a frame would lie in glass there, and whether a frame is there already along the
	// same edge (they may meet, not lie along each other).
	bool in_glass(const Cell &at, const Turned &frame, const Spot *leaving_out) const;
	bool frame_there(const Cell &at, int shape, const Turned &frame) const;
	// Whether a piece of a frame (its end: Piece::joint) has another frame of the same body in it: it
	// is then a block of its own colour where they meet, else the colour of the rest of its frame.
	bool joined(const Spot &at, const Part &part, int piece) const;
	// The colour a face is drawn in and painted as: a frame's end that meets no other frame is in
	// that of the rest of its frame.
	int paint_of(const Spot &at, const Part &part, const Face &face) const;
	// Frames between `low` and `high` that no longer lie in glass go too, in the step before its
	// change at `before`.
	void drop_loose_frames(const Cell &low, const Cell &high, std::size_t before);
	// Whether the parts in `behind` close its side `side`: one covers it, or their faces on it fill
	// it together (a small wedge on the slope of a long one). Only those of body `body`, if it isn't kAnyBody.
	static constexpr std::int64_t kAnyBody = -1;
	bool side_filled(const Cell &behind, int side, std::int64_t body, bool with_glass = true, bool with_frames = true) const;
	bool outline_behind(const Spot &at, const Part &part, int side, const std::vector<Point> &points, bool moving, bool with_glass = true,
			bool with_frames = true) const;
	// Whether a face inside the part's box (not on one of its sides) has another part's face against
	// it, the same outline the other way: the slopes of two wedges that make a block.
	bool face_against(const Spot &at, const Part &part, const Face &face, bool with_glass = true, bool with_frames = true) const;
	void draw(const Spot &at, const Part &part, int moving, const Cell *low, const Cell *high, Drawn &out, const Filling *filling = nullptr) const;
	static Mesh finish(const Drawn &drawn);

	std::unordered_map<Spot, Part, SpotHash> m_parts;
	std::unordered_map<Cell, Spot, CellHash> m_cells; // cell -> its part
	std::unordered_multimap<Cell, Spot, CellHash> m_more; // the others where a cell is shared
	std::uint64_t m_print = 0; // of all parts together, kept up to date by whatever changes m_parts
	mutable Cell m_low, m_high;
	mutable bool m_bounds_known = true;
	Step m_step;
	bool m_holding_frames = false; // reshape(): frames wait until the glass is in its new place
	std::vector<Step> m_done, m_undone;
	std::vector<std::pair<Cell, Cell>> m_moved_keys;
	mutable std::uint64_t m_seed = 0x2545F4914F6CDD1Dull; // for new_body()
};

} // namespace unp::building
