#pragma once
#include "core/building/build.h"

// Building both sides at once: where the mirror images of parts are, what goes there and what is there.
// Images are worked out from the parts themselves (Shape::mirrors), so every part can be mirrored, new
// ones too, and what is on the other side need not be the image: it is found by the place it takes up.
namespace unp::building {

struct Mirrors {
	std::array<bool, 3> on{}; // across x, y and z
	Cell at;                  // where each stands, in half cells: odd through the middle of a cell
	bool any() const { return on[0] || on[1] || on[2]; }
	// A cell on the other side of one.
	Cell across(const Cell &cell, int axis) const;
};

// A part as it would stand somewhere.
struct Standing {
	Cell at;
	int shape = 0, turn = 0;
	Cell size; // {0, 0, 0}: its own
	std::uint32_t setup = 0;
	Spot spot() const { return { at, turn }; }
	Make make() const { return { size, setup }; }
	Cell box() const { return turned_of(shape, turn, make()).size; }
};
Standing mirrored(const Standing &part, const Mirrors &mirrors, int axis);
// The part and its images: first itself, then across each mirror, with those of the one before (so the
// n-th is always across the same mirrors, even where some of them are in one place).
std::vector<Standing> images(const Standing &part, const Mirrors &mirrors);
// Whether two look and work the same and stand in the same place, however they are turned.
bool same_part(const Standing &a, const Standing &b);

// What can be placed: each of `groups` is a part and its images, which go in together or not at all. One
// that is there already (the same part) needs no placing and stops nothing. In the order given, each
// clear of those before it.
enum class Fit {
	kFits,
	kThere,   // the same part is there, or is placed with another of them
	kBlocked, // why: Refusal, or kTaken by one of its own group or an earlier one
	kAlone,   // it would fit, but one of its images doesn't
};
struct Placing {
	Fit fit = Fit::kFits;
	Build::Refusal why = Build::Refusal::kNone;
	bool by_new = false; // what is in its way would be placed with it
};
std::vector<std::vector<Placing>> plan_placing(const Build &build, const std::vector<std::vector<Standing>> &groups);

// The parts `from` and what is where their mirror images would be.
enum class Reach {
	kAll,    // whatever takes up any of that space
	kInside, // only what is all inside it
};
std::vector<Spot> reached(const Build &build, const std::vector<Spot> &from, const Mirrors &mirrors, Reach how);

// The face of a part (its colour `paint`; of those that share it only what looks `way`, if that isn't {0, 0, 0})
// and what is painted with it on the other sides: of the same part there, the face that is its image; of any other,
// a rectangle on the side of its box where the image of such a one is (or of a side that is square to look at: is_whole()). Other faces (triangles,
// slopes, round ones) only have images on the same part.
std::vector<std::pair<Spot, int>> mirrored_faces(const Build &build, const Spot &at, int paint, const Point &way, const Mirrors &mirrors);

// The body each of the images of a new part belongs to (as many as images() gives; the first is the
// part's own, `body`). It is put on `on` (its turning half, if `moving`), against its side `side`: an image goes
// on that part's image, else on whatever it stands against there, else on what hangs on the mirror image of
// the joint that holds `body`, else on `body` as well.
std::vector<std::uint32_t> mirrored_bodies(const Build &build, const Standing &part, std::uint32_t body, const Spot &on, bool moving, int side, const Mirrors &mirrors);

} // namespace unp::building
