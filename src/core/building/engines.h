#pragma once
#include "core/building/parts.h"
#include "core/vehicles/drivetrain.h"

#include <array>
#include <vector>

// Engines as they are built: sections of crankshaft (Drive::kEngine) that stand in a row, each with its own
// cylinders, and manifolds (Drive::kManifold) on the ports at the sides of those.
//
// What a section has on it is its `setup` (Make::setup), one number, so that it is placed, undone, saved,
// mirrored and sent as anything else about a part is. There are two kinds of section:
// * of six sides: a cylinder on any of them (Crank::mask). Made with a side or an edge on top (`roll`), which
//   together gives twelve ways a cylinder can point, every 30 degrees.
// * radial: as many sides as it has cylinders, one on each.
// Angles count from the part's own +y toward its +x; its shaft is along z.
namespace unp::building {

// How the valves are driven: what looks, pressure and speed an engine has (kHeads).
enum class Head : std::uint8_t { kOverhead, kSide, kSingleCam, kTwinCam };
constexpr int kHeadKinds = 4;
struct HeadKind {
	float pressure; // bar, the mean in its cylinders at full throttle
	float speed;    // of its size's most
	float best;     // at which share of its limit it has the most torque
	float weight;   // of a cylinder's
};
constexpr std::array<HeadKind, kHeadKinds> kHeads = { { { 7.5f, 1.0f, 0.55f, 1.0f }, { 6.0f, 0.8f, 0.4f, 0.85f }, { 8.5f, 1.2f, 0.62f, 1.1f }, { 9.8f, 1.4f, 0.72f, 1.25f } } };

struct EngineSize {
	int across;      // cells: its crankcase's hitbox
	int length;      // along its shaft, and how wide a cylinder is at most
	float reach;     // from the shaft to the top of a cylinder on one of its six sides
	float litres;    // of one cylinder
	float limit, idle; // rpm
	float crank, cylinder; // kg: a section without cylinders, and each of those
	float spin;      // how hard it is to turn for its litres, of a small one's
};
constexpr int kEngineSizes = 4;
constexpr std::array<EngineSize, kEngineSizes> kEngineSize = { {
		{ 1, 1, 2.5f, 0.75f, 2800.0f, 600.0f, 12.0f, 34.0f, 1.0f },
		{ 3, 2, 5.5f, 6.0f, 1800.0f, 450.0f, 120.0f, 280.0f, 1.6f },
		{ 5, 3, 9.5f, 20.0f, 1000.0f, 280.0f, 500.0f, 950.0f, 3.0f },
		{ 7, 5, 14.5f, 95.0f, 500.0f, 130.0f, 2400.0f, 4300.0f, 6.0f },
} };
// The cylinders a radial section can have, in the order its setup counts them; a small one the first
// kRadialCounts[0] of them, and so on.
constexpr std::array<int, 6> kCounts = { 5, 3, 7, 9, 11, 13 };
constexpr std::array<int, kEngineSizes> kRadialCounts = { 4, 5, 6, 0 };

// How much more pressure an engine has for each once all its cylinders have it.
constexpr std::array<float, kServices> kServed = { 0.10f, 0.08f, 0.0f, 0.07f };
// Liquid-cooled cylinders, with coolant and without.
constexpr float kCooled = 1.15f, kUncooled = 0.8f, kLiquidWeight = 1.15f;

// A section's setup, taken apart. 0 is a section as it is placed: of six sides without cylinders, or a radial of five.
struct Crank {
	std::uint32_t mask = 0;  // six sides: which have a cylinder
	std::uint32_t sides = 0; // which cylinders have their intake the other way (a radial: bit 0, all)
	int roll = 0;            // six sides: 1 an edge on top; radial: quarter turns
	Head head = Head::kOverhead;
	bool liquid = false;
	int count = 0;           // radial: which of kCounts

	static Crank of(std::uint32_t setup);
	std::uint32_t setup() const;
};
// A manifold's setup: the cylinder it is made for.
struct Fitting {
	int size = 0;       // kEngineSize
	int radial = 0;     // 0: on one of six sides; else 1 + which of kCounts
	int slot = 0;       // which cylinder
	int roll = 0;
	bool other = false; // the intake of that cylinder is the other way

	static Fitting of(std::uint32_t setup);
	std::uint32_t setup() const;
};
// Whether a part can have a setup; 0 always.
bool setup_fits(const Shape &shape, std::uint32_t setup);

// How a section is made, in cells around its shaft.
struct CrankForm {
	int sides = 6;
	float flat = 0;   // cells from the shaft to its sides
	float reach = 0;  // and to the top of its cylinders
	std::vector<float> angles; // of its cylinders (radians)
	std::vector<int> slots;    // and which each is
};
CrankForm crank_form(const Shape &shape, const Crank &crank);
// Across from a cylinder's middle to its hitbox's side, of its width.
constexpr float kCylinderHalf = 0.46f;

int cylinders_of(const Shape &shape, std::uint32_t setup);
float engine_mass(const Shape &shape, std::uint32_t setup); // kg; of a manifold too

// A section as it stands, in directions that are the same for every section of an engine however each is
// turned: `up` and `right` go with the axis of the shaft alone (engine_frame()). Twelve places, every
// 30 degrees from `up` toward `right`.
struct Layout {
	bool radial = false;
	std::uint32_t places = 0;  // those with a cylinder; a radial's first
	std::uint32_t intakes = 0; // of these, the ones with their intake toward the next place (a radial: bit 0, all)
	bool edge = false;         // an edge on top (with no cylinders; else the places say it)
	int cylinders = 0;
	Head head = Head::kOverhead;
	bool liquid = false;
	bool operator==(const Layout &o) const;
};
void engine_frame(int axis, Point &up, Point &right);
Layout layout_of(int shape, int turn, std::uint32_t setup);
std::uint32_t setup_of(int shape, int turn, const Layout &layout);

class Build;
struct Spot;
struct Part;
struct BodyPlan;
// The sections joined with the one at `at`, along their shaft, that make up one engine with it (itself among
// them): of its kind and size and of its body. Empty if there is none at `at`.
std::vector<Spot> engine_at(const Build &build, const Spot &at);

// Where manifolds of one kind go for the cylinder of the engine at `at` nearest to `point` (cells): along its
// whole bank, or all around a radial section. Only where there is a port and no such manifold yet.
struct ManifoldSpot {
	Cell at;
	int turn = 0;
	std::uint32_t setup = 0;
};
std::vector<ManifoldSpot> manifolds_for(const Build &build, const Spot &at, const Point &point, int shape);
// The manifolds whose port is one of these sections'.
std::vector<Spot> manifolds_on(const Build &build, const std::vector<Spot> &sections);

// What sections and manifolds come to, without the settings.
struct EnginePower {
	int cylinders = 0;
	float litres = 0;
	float pressure = 0; // bar, of all cylinders on average, without manifolds or coolant
	float limit = 0, idle = 0, best = 0.55f, spin = 1.0f;
	int liquid = 0;     // cylinders that are
	std::array<int, kServices> served{};
	void add(const Shape &shape, std::uint32_t setup);
	float share(Service what) const { return cylinders > 0 ? float(served[std::size_t(what)]) / float(cylinders) : 0.0f; }
	float all_pressure() const; // bar, with what they have
};

} // namespace unp::building
