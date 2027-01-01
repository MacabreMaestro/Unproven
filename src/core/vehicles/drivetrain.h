#pragma once
#include <cstddef>
#include <vector>

// Engines, gears, shafts and wheels as numbers. Nothing here knows of parts, bodies or the ground:
// what a vehicle is made of is compiled into a DriveSpec (building/drive_plan.h), and what its wheels
// stand on comes from the physics (physics/drive.h).
//
// All shafts joined with each other are one node with one speed. Speeds are radians per second, and
// a wheel's is positive as it rolls forward: a shaft has no way round of its own, so however a
// drivetrain is laid out, its wheels never work against each other.
namespace unp::vehicles {

struct EngineSpec {
	int node = 0;         // what its shaft is joined to, by a clutch that works by itself
	float litres = 4.5f;  // of all its cylinders
	float idle = 600.0f, limit = 2800.0f; // rpm
	float pressure = 7.5f; // bar: the mean in its cylinders at full throttle
	float best = 0.55f;    // at which share of its limit it has its peak torque: the higher, the less it has when slow and the less it falls off at its limit
	float heavy = 1.0f;    // how hard it is to turn: of what one of its litres is
	float clutch = 1.7f;  // of its peak torque: the most its clutch passes on (less: what is behind it takes no more)
	float peak_torque() const; // N m
	float power() const;       // W, at its limit
	float torque_at(float share) const; // N m at this share of its limit
};
// kAutomatic: shifts under power. kManual: lets go of the engine between two gears. kContinuous: any
// ratio between its first and its last, so that the engine turns as fast as is best. kRange: only as it
// is told, and without a reverse (a transfer case).
enum class Shift { kAutomatic, kManual, kContinuous, kRange };
struct GearboxSpec {
	int in = 0, out = 1;
	std::vector<float> ratios; // turns in for one out, the highest first
	float reverse = 5.0f;
	int engine = -1;           // whose speed it shifts by
	Shift kind = Shift::kAutomatic;
	float loss = 0.0f;         // of the engine's torque
};
// Its gears rub on each other: the slower side gets a little more, a half more than the faster one at
// most. With one wheel on nothing the other still gets nothing, unless it is locked.
struct DifferentialSpec {
	int in = 0, left = 1, right = 2;
	float ratio = 1.0f; // turns in for one of its sides, on average
	bool locked = false;
};
struct WheelSpec {
	int node = -1; // -1: driven by nothing
	float radius = 0.5f, inertia = 5.0f; // m, kg m^2
};
struct DriveSpec {
	int nodes = 0;
	std::vector<EngineSpec> engines;
	std::vector<GearboxSpec> gearboxes;
	std::vector<DifferentialSpec> differentials;
	std::vector<WheelSpec> wheels;
};
// The gears of a box that holds `count`: spread evenly from `lowest` to `highest`.
std::vector<float> spread_ratios(int count, float lowest, float highest);

class Drivetrain {
public:
	explicit Drivetrain(DriveSpec spec);
	const DriveSpec &spec() const { return m_spec; }

	// What it is told, kept until it is told otherwise.
	void set_engine(int engine, float throttle, bool running); // throttle 0 to 1
	void set_brake(int wheel, float torque);                   // N m at most, against its turning
	void set_forward(bool forward);   // gearboxes: a forward gear or reverse, changed once it is nearly still
	// 1 ...: that gear (kContinuous: forward), 0: none, -1: reverse, each as soon as the engine and the
	// gears can take it. kByItself: it shifts by itself, the way set_forward() says.
	static constexpr int kByItself = 1000;
	void set_gear(int gearbox, int gear);
	void set_locked(int differential, bool locked);
	void set_rolling(int wheel, float speed); // rad/s it would turn if it didn't slip; as it turns, if never told
	void set_clutch(float share);     // 1 as it works by itself, 0 held open

	// One step of time: begin(), then solve() as often as the physics likes for the wheels of one body
	// at a time, then finish().
	void begin(float dt);
	struct Contact {
		int wheel = 0;
		float speed = 0; // m/s: of the vehicle over the ground where the wheel touches it, forward
		float limit = 0; // N s: the most its tire holds in this step
		float push = 0;  // out: N s more on the vehicle, forward
	};
	// `mobility`: how much faster the vehicle gets at contact i for a push of 1 N s at contact k
	// (1/kg, contacts x contacts). `own`: all wheels of that body, on the ground or not.
	void solve(std::vector<Contact> &contacts, const std::vector<double> &mobility, const std::vector<int> &own);
	void finish();

	double wheel_speed(int wheel) const { return m_x[wheel_at(wheel)]; }
	void set_wheel_speed(int wheel, double speed); // as it is on another machine
	float engine_rpm(int engine) const;
	void set_engine_rpm(int engine, float rpm);
	float engine_load(int engine) const { return m_engines[std::size_t(engine)].load; } // 0 to 1
	float engine_torque(int engine) const { return m_engines[std::size_t(engine)].torque; }  // N m it gives
	// 0: between two gears or in none, 1 ...: forward, -1: reverse.
	int gear(int gearbox) const;
	float ratio(int gearbox) const; // turns in for one out of the gear it is in, or goes into
	bool forward() const { return m_forward; }
	double node_speed(int node) const { return m_x[node_at(node)]; }
	double shaft_torque(int wheel) const; // N m its shaft turned it with in the last step, 0 without one
	bool is_running() const;

private:
	struct Engine {
		float throttle = 0;
		bool running = false;
		float load = 0, torque = 0;
		double most = 0;    // N s m its clutch passes on in this step
		double passed = 0;  // and has so far
		double keeps = 1;   // of its torque, after what its gearbox loses
	};
	struct Gearbox {
		int gear = 0;       // of its ratios
		int wanted = kByItself; // set_gear()
		bool reverse = false, neutral = false;
		double ratio = 1;   // kContinuous: as it is now
		float shifting = 0; // seconds until it is in it
		float since = 100;  // seconds in this gear
		bool went_up = false; // into it from the one below
		float hold = 0;     // seconds in which it doesn't go up: the last time it came straight back
		int failed = 0;     // how many times in a row it did: longer each time
	};
	std::size_t engine_at(int i) const { return std::size_t(i); }
	std::size_t node_at(int i) const { return m_spec.engines.size() + std::size_t(i); }
	std::size_t wheel_at(int i) const { return m_spec.engines.size() + std::size_t(m_spec.nodes) + std::size_t(i); }
	void shift_gears(float dt);
	void vary(std::size_t gearbox, float dt); // the ratio of a kContinuous one
	double rolled(int node, int depth = 0) const; // rad/s it would turn if no wheel slipped, NaN if none is on it
	double turned(int node) const;   // rad/s it turns, or as the vehicle rolls where that is slower: not as wheels that spin
	bool turns_back(std::size_t gearbox) const; // by itself, it is about to change between forward and reverse
	double carried(int node, int depth = 0) const; // N m s its wheels took from it in this step
	void work_out(); // m_a

	DriveSpec m_spec;
	std::vector<Engine> m_engines;
	std::vector<Gearbox> m_gearboxes;
	std::vector<double> m_x;          // speeds: engines, nodes, wheels
	std::vector<double> m_inverse;    // 1 / inertia of each
	std::vector<double> m_a;          // how much faster each turns for 1 N m s on another, all that is geared together
	bool m_known = false;             // m_a is as the gears are
	std::vector<float> m_rolling;     // set_rolling(), NaN: not told
	std::vector<double> m_brake, m_braked; // N m s in this step at most, and so far
	std::vector<float> m_brake_torque;
	std::vector<double> m_pushed;     // N s of each wheel so far
	std::vector<double> m_rubs, m_rubbed; // N m s the gears of each differential hold its sides together with in this step at most, and so far
	float m_dt = 1.0f / 60.0f, m_clutch = 1.0f;
	bool m_forward = true, m_solved = false;
};

// z within low .. high with h z + q = 0 where it is strictly between them, and pushing against the
// bound where it isn't (h symmetric, n x n, positive). Exact but for rounding; exposed for its test.
void solve_bounded(const std::vector<double> &h, const std::vector<double> &q, const std::vector<double> &low, const std::vector<double> &high, std::vector<double> &z);

} // namespace unp::vehicles
