#pragma once
#include "core/building/build.h"
#include "core/vehicles/drivetrain.h"

#include <vector>

// What the machines of a build make together: which shafts are joined, what turns what, and where
// the wheels and the driver are. Nothing of it is set by hand: parts are joined where their shaft
// faces meet (Shaft, parts.h), and what a part does follows from what it is joined to.
//
// A plan is of the parts alone; the settings of its parts are put into it afterwards (the fields
// marked "setting", with what they are without one), and then make_spec() and steering() use both.
namespace unp::building {

struct DrivePlan {
	struct Engine {
		std::vector<Cell> sections; // the cell of each, along its shaft
		std::uint32_t body = 0;
		int cylinders = 0;
		float litres = 0, weight = 0;
		int node = -1;              // what its shaft turns; -1: nothing is joined to it
		Point middle;               // metres
	};
	struct Gearbox {
		Cell at;
		int in = 0, out = 0;        // nodes; in: the side nearer an engine
		int gears = 3;
		int engine = -1;            // the nearest
		float lowest = 5.0f, highest = 1.0f; // setting: turns in for one out
	};
	struct Differential {           // or an axle's
		Cell at;
		int in = 0, left = 0, right = 0;
		bool axle = false;
		bool between = false;       // between differentials: it only shares, one to one
		float ratio = kFinalDrive;  // setting
		bool locked = false;        // setting
	};
	// kAutomatic: the front wheels steer. kNormal: as front wheels do. kReversed: the other way.
	enum class Steer { kAutomatic, kOff, kNormal, kReversed };
	struct Wheel {
		Cell at;
		int body = 0;               // of the plan's bodies
		int node = -1;              // the shaft that turns it, -1 if none does
		Point middle;               // metres
		Point forward;              // the way it rolls as the vehicle goes forward; its axle is level, across it
		float size = 1.0f, width = 0.2f, weight = 0; // metres (its diameter), kg
		int axle = -1;              // which of `axles` it is on
		int side = 0;               // of it: 0 its -x end, 1 its +x end (in the part's own frame)
		bool held = false;          // on a hub or an axle: can steer and be driven; else it only rolls
		float along = 0, across = 0; // metres forward and to the left of the build's middle, as the driver looks
		float fill = 0.95f;         // setting: its real diameter, of its box
		Steer steer = Steer::kAutomatic; // setting
		float stiffness = 1.0f;     // setting: of its springs (WheelSetup)
		float brakes = 1.0f;        // setting: 0 to 1
	};
	struct Axle { // on leaf springs, across the vehicle
		Cell at;
		int body = 0;
		std::vector<int> wheels[2];  // at its -x end and its +x end
	};
	struct Seat {
		Cell at;
		int body = 0;
		Point hips, forward, up;    // metres, the way whoever sits in it looks, and up its back
	};
	// What doesn't work as it was built, and why.
	enum class Trouble {
		kLooseEngine,  // its shaft is joined to nothing
		kNoPower,      // a gearbox, a differential or an axle that no engine's shaft reaches
		kTurnedRound,  // a differential whose power comes in at a side
		kFlatWheel,    // its axle isn't level: it doesn't roll
		kTiltedAxle,   // its springs aren't over it: it is held fast
		kNoWheels,     // an engine's shaft reaches no wheel
		kNoGearbox,    // an engine drives wheels, but nothing can reverse them
		kUnevenGears,  // a gearbox is between an engine and some of its wheels, but not the others
		kNoSeat,       // it could drive, but nobody can sit in it
	};
	struct Problem {
		Trouble what;
		Cell at;
	};
	static constexpr float kFinalDrive = 6.6f;
	static constexpr float kSpringTravel = 0.16f; // m an axle goes up and down on its springs, at most

	int nodes = 0;
	std::vector<Engine> engines;
	std::vector<Gearbox> gearboxes;
	std::vector<Differential> differentials;
	std::vector<Wheel> wheels;
	std::vector<Axle> axles;
	std::vector<Seat> seats;        // the first is where it is driven from
	std::vector<Problem> problems;
	Point forward{ 0, 0, -1 };      // the way the driver looks
	bool empty() const { return engines.empty() && wheels.empty(); }
};

// The same for the same parts, whatever order they are kept in.
DrivePlan plan_drive(const Build &build, const std::vector<BodyPlan> &bodies);

// Where a machine goes to be joined to the one at `on`, whose side `side` is pointed at, at `point`
// (cells): its shaft (or its hub) against the nearest shaft (or hub) of that one, in line with it. On a
// shaft, whichever end is nearer. `size`: the box of the new one as it is made, {} its own; `turn` is
// tried first, and with `keep_turn` alone. False if nothing there could be joined to it; if it could
// but is in the way of something, where it would go.
struct ShaftFit {
	Cell at;
	int turn = 0;
};
bool fit_shaft(const Build &build, const Spot &on, int side, const Point &point, int shape, const Cell &size, int turn, bool keep_turn, ShaftFit &out);

vehicles::DriveSpec make_spec(const DrivePlan &plan);

// Radians each wheel is turned to the left for the steering at `angle` (that of the wheels furthest
// from what the vehicle turns about), so that all of them roll around one point.
std::vector<float> steering(const DrivePlan &plan, float angle);
// Metres along the vehicle from what it turns about to the wheels furthest from there that steer; 0: none does.
float steering_reach(const DrivePlan &plan);
// Which wheels are turned by it.
std::vector<bool> steered(const DrivePlan &plan);

// What it adds up to.
struct DriveSummary {
	int cylinders = 0, driven = 0, steered = 0, gears = 0; // gears: of the gearbox with the most
	float litres = 0, power = 0, torque = 0; // W, N m, of all engines together
	float top_speed = 0;                     // m/s, by its gears alone; 0 if nothing is driven
};
DriveSummary summarize(const DrivePlan &plan);

} // namespace unp::building
