#include "core/vehicles/drivetrain.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace unp::vehicles {

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr double kRpm = 2.0 * kPi / 60.0;   // rad/s
constexpr double kNodeInertia = 0.05;       // kg m^2 of shafts and gears
constexpr float kShiftTime = 0.3f;          // seconds between two gears
constexpr float kTakesOver = 0.6f;          // seconds an automatic has to bring the engine down to the next gear's speed
constexpr double kVaries = 2.0;             // 1/s: how fast a ratio without steps changes (of its logarithm)
constexpr double kRubs = 0.1;               // of the torque through a differential, between its sides
constexpr double kStill = 1.0;              // rad/s of the shaft out of a gearbox: slow enough to change between forward and reverse

double factor_at(const EngineSpec &engine, double share) { // of the peak torque, at this share of the limit
	const double best = engine.best, slow = 0.72 + 0.5 * (0.55 - best), falls = std::max(0.02, 0.06 + 0.6 * (0.55 - best));
	return share < best ? slow + (1.0 - slow) * std::sin(0.5 * kPi * share / best) : 1.0 - falls * (share - best) / (1.0 - best);
}
double friction_of(const EngineSpec &engine, double speed) { // N m that turning it takes
	return engine.peak_torque() * (0.1 + 0.1 * speed / (engine.limit * kRpm));
}
double inertia_of(const EngineSpec &engine) { return 0.05 + 0.18 * double(engine.litres) * double(engine.heavy); }

// a = l l^T in place, lower half. False if it isn't positive.
bool factorize(std::vector<double> &a, std::size_t n) {
	for (std::size_t i = 0; i < n; ++i) {
		for (std::size_t j = 0; j <= i; ++j) {
			double sum = a[i * n + j];
			for (std::size_t k = 0; k < j; ++k) {
				sum -= a[i * n + k] * a[j * n + k];
			}
			if (i == j) {
				if (!(sum > 0)) {
					return false;
				}
				a[i * n + i] = std::sqrt(sum);
			} else {
				a[i * n + j] = sum / a[j * n + j];
			}
		}
	}
	return true;
}
void substitute(const std::vector<double> &l, std::size_t n, double *b) {
	for (std::size_t i = 0; i < n; ++i) {
		for (std::size_t k = 0; k < i; ++k) {
			b[i] -= l[i * n + k] * b[k];
		}
		b[i] /= l[i * n + i];
	}
	for (std::size_t i = n; i-- > 0;) {
		for (std::size_t k = i + 1; k < n; ++k) {
			b[i] -= l[k * n + i] * b[k];
		}
		b[i] /= l[i * n + i];
	}
}
} // namespace

float EngineSpec::peak_torque() const { return float(1e5 * double(pressure) * double(litres) * 0.001 / (4.0 * kPi)); }
float EngineSpec::torque_at(float share) const { return float(double(peak_torque()) * factor_at(*this, double(share))); }
float EngineSpec::power() const { return float(double(peak_torque()) * factor_at(*this, 1.0) * double(limit) * kRpm); }

std::vector<float> spread_ratios(int count, float lowest, float highest) {
	std::vector<float> out;
	for (int i = 0; i < count; ++i) {
		out.push_back(count < 2 ? lowest : lowest * std::pow(highest / lowest, float(i) / float(count - 1)));
	}
	return out;
}

void solve_bounded(const std::vector<double> &h, const std::vector<double> &q, const std::vector<double> &low, const std::vector<double> &high, std::vector<double> &z) {
	const std::size_t n = q.size();
	std::vector<int> held(n, 0); // -1 at its low bound, 1 at its high one, 0 free
	z.assign(n, 0.0);
	std::vector<std::size_t> free;
	std::vector<double> part, right;
	const auto rest = [&](std::size_t i) {
		double sum = q[i];
		for (std::size_t k = 0; k < n; ++k) {
			sum += h[i * n + k] * z[k];
		}
		return sum;
	};
	for (std::size_t round = 0; round < 3 * n + 4; ++round) {
		free.clear();
		for (std::size_t i = 0; i < n; ++i) {
			z[i] = held[i] < 0 ? low[i] : held[i] > 0 ? high[i] : 0.0;
			if (held[i] == 0) {
				free.push_back(i);
			}
		}
		const std::size_t m = free.size();
		part.resize(m * m);
		right.resize(m);
		for (std::size_t a = 0; a < m; ++a) {
			right[a] = -rest(free[a]);
			for (std::size_t b = 0; b < m; ++b) {
				part[a * m + b] = h[free[a] * n + free[b]];
			}
		}
		if (m > 0 && !factorize(part, m)) {
			break;
		}
		if (m > 0) {
			substitute(part, m, right.data());
		}
		bool out = false;
		for (std::size_t a = 0; a < m; ++a) {
			const std::size_t i = free[a];
			z[i] = right[a];
			if (z[i] < low[i]) {
				held[i] = -1, out = true;
			} else if (z[i] > high[i]) {
				held[i] = 1, out = true;
			}
		}
		if (out) {
			continue;
		}
		// Of those at a bound, the one that most wants away from it is let go.
		double worst = 1e-12;
		std::size_t which = n;
		for (std::size_t i = 0; i < n; ++i) {
			if (held[i] != 0 && high[i] > low[i]) {
				const double wants = double(held[i]) * rest(i) / std::sqrt(std::max(h[i * n + i], 1e-18));
				if (wants > worst) {
					worst = wants;
					which = i;
				}
			}
		}
		if (which == n) {
			break;
		}
		held[which] = 0;
	}
	// Whatever is left (it can go round in circles), one after another: within its bounds in any case.
	for (std::size_t i = 0; i < n; ++i) {
		z[i] = std::clamp(z[i], low[i], high[i]);
	}
	for (int sweep = 0; sweep < 4; ++sweep) {
		for (std::size_t i = 0; i < n; ++i) {
			if (h[i * n + i] > 0) {
				z[i] = std::clamp(z[i] - rest(i) / h[i * n + i], low[i], high[i]);
			}
		}
	}
}

Drivetrain::Drivetrain(DriveSpec spec) :
		m_spec(std::move(spec)) {
	const std::size_t wheels = m_spec.wheels.size();
	m_engines.resize(m_spec.engines.size());
	m_gearboxes.resize(m_spec.gearboxes.size());
	for (const EngineSpec &engine : m_spec.engines) {
		m_inverse.push_back(1.0 / inertia_of(engine));
	}
	m_inverse.insert(m_inverse.end(), std::size_t(m_spec.nodes), 1.0 / kNodeInertia);
	for (const WheelSpec &wheel : m_spec.wheels) {
		m_inverse.push_back(1.0 / std::max(double(wheel.inertia), 0.01));
	}
	for (std::size_t i = 0; i < m_gearboxes.size(); ++i) {
		const GearboxSpec &spec = m_spec.gearboxes[i];
		Gearbox &box = m_gearboxes[i];
		box.ratio = spec.ratios.empty() ? 1.0 : double(spec.ratios.front());
		if (spec.kind == Shift::kRange && !spec.ratios.empty()) {
			box.gear = int(spec.ratios.size()) - 1;
			box.wanted = box.gear + 1;
		}
		for (std::size_t e = 0; e < m_engines.size(); ++e) { // (of several beside each other the one that loses most)
			if (spec.engine < 0 || m_spec.engines[std::size_t(spec.engine)].node == m_spec.engines[e].node) {
				m_engines[e].keeps = std::min(m_engines[e].keeps, 1.0 - std::clamp(double(spec.loss), 0.0, 0.9));
			}
		}
	}
	m_x.assign(m_inverse.size(), 0.0);
	m_brake.assign(wheels, 0.0);
	m_braked.assign(wheels, 0.0);
	m_brake_torque.assign(wheels, 0.0f);
	m_rolling.assign(wheels, std::numeric_limits<float>::quiet_NaN());
	m_pushed.assign(wheels, 0.0);
	m_rubs.assign(m_spec.differentials.size(), 0.0);
	m_rubbed.assign(m_spec.differentials.size(), 0.0);
}

void Drivetrain::set_engine(int engine, float throttle, bool running) {
	Engine &one = m_engines[std::size_t(engine)];
	one.throttle = std::isfinite(throttle) ? std::clamp(throttle, 0.0f, 1.0f) : 0.0f;
	one.running = running;
}

void Drivetrain::set_brake(int wheel, float torque) { m_brake_torque[std::size_t(wheel)] = std::isfinite(torque) ? std::max(torque, 0.0f) : 0.0f; }
void Drivetrain::set_forward(bool forward) { m_forward = forward; }
void Drivetrain::set_gear(int gearbox, int gear) { m_gearboxes[std::size_t(gearbox)].wanted = gear; }
void Drivetrain::set_clutch(float share) { m_clutch = std::clamp(share, 0.0f, 1.0f); }

void Drivetrain::set_locked(int differential, bool locked) {
	DifferentialSpec &one = m_spec.differentials[std::size_t(differential)];
	m_known = m_known && one.locked == locked;
	one.locked = locked;
}

void Drivetrain::set_rolling(int wheel, float speed) { m_rolling[std::size_t(wheel)] = speed; }
void Drivetrain::set_wheel_speed(int wheel, double speed) { m_x[wheel_at(wheel)] = std::isfinite(speed) ? speed : 0.0; }
float Drivetrain::engine_rpm(int engine) const { return float(m_x[engine_at(engine)] / kRpm); }
void Drivetrain::set_engine_rpm(int engine, float rpm) { m_x[engine_at(engine)] = std::isfinite(rpm) ? std::max(0.0, double(rpm) * kRpm) : 0.0; }

int Drivetrain::gear(int gearbox) const {
	const Gearbox &box = m_gearboxes[std::size_t(gearbox)];
	return box.shifting > 0 || box.neutral ? 0 : box.reverse ? -1 : box.gear + 1;
}

float Drivetrain::ratio(int gearbox) const {
	const GearboxSpec &spec = m_spec.gearboxes[std::size_t(gearbox)];
	const Gearbox &box = m_gearboxes[std::size_t(gearbox)];
	return box.reverse ? spec.reverse : spec.kind == Shift::kContinuous ? float(box.ratio) : spec.ratios.empty() ? 1.0f : spec.ratios[std::size_t(box.gear)];
}

double Drivetrain::shaft_torque(int wheel) const {
	const std::size_t i = std::size_t(wheel);
	return m_spec.wheels[i].node < 0 ? 0.0 : (double(m_spec.wheels[i].radius) * m_pushed[i] - m_braked[i]) / double(m_dt);
}

bool Drivetrain::is_running() const {
	return std::any_of(m_engines.begin(), m_engines.end(), [](const Engine &one) { return one.running; });
}

// Up as the engine nears its limit (sooner with little throttle), down as it gets slow. The two are
// as far apart as the gears are, so that it never goes straight back; and where the higher gear turns
// out to be too much (uphill), it stays in the lower one for a while. It goes up only if the vehicle is
// as fast as its wheels say: while they spin, the engine is fast but the vehicle isn't.
//
// Told which gear to be in, it waits until that gear wouldn't turn the engine too fast, or the wrong way.
void Drivetrain::shift_gears(float dt) {
	for (std::size_t i = 0; i < m_gearboxes.size(); ++i) {
		const GearboxSpec &spec = m_spec.gearboxes[i];
		Gearbox &box = m_gearboxes[i];
		box.since += dt;
		box.hold = std::max(0.0f, box.hold - dt);
		if (box.shifting > 0) {
			box.shifting -= dt;
			if (box.shifting <= 0) {
				box.shifting = 0;
				box.since = 0;
				m_known = false;
			}
			continue;
		}
		if (spec.ratios.empty()) {
			continue;
		}
		const std::size_t last = spec.ratios.size() - 1;
		const auto shift = [&](int gear, bool reverse) {
			box.went_up = !reverse && !box.reverse && !box.neutral && gear > box.gear;
			box.shifting = spec.kind == Shift::kAutomatic && reverse == box.reverse && !box.neutral ? 0.0f : kShiftTime;
			box.gear = gear;
			box.reverse = reverse;
			box.neutral = false;
			box.since = 0;
			box.ratio = double(spec.ratios.front());
			m_known = false;
		};
		const double out = std::fabs(m_x[node_at(spec.out)]), still = std::fabs(turned(spec.out));
		const int turned_by = m_engines.empty() ? -1 : std::max(spec.engine, 0);
		if (spec.kind == Shift::kRange) {
			const int gear = std::clamp(box.wanted - 1, 0, int(last));
			if (gear != box.gear) {
				const double step = double(spec.ratios[std::size_t(gear)]) / double(spec.ratios[std::size_t(box.gear)]);
				if (turned_by < 0 || std::fabs(m_x[node_at(m_spec.engines[std::size_t(turned_by)].node)]) * step < 1.05 * double(m_spec.engines[std::size_t(turned_by)].limit) * kRpm) {
					shift(gear, false);
				}
			}
			continue;
		}
		if (box.wanted != kByItself) {
			if (box.wanted == 0) {
				m_known = m_known && box.neutral;
				box.neutral = true;
				continue;
			}
			const bool back = box.wanted < 0;
			const int gear = back || spec.kind == Shift::kContinuous ? 0 : std::clamp(box.wanted - 1, 0, int(last));
			if (!box.neutral && box.reverse == back && box.gear == gear) {
				vary(i, dt);
				continue;
			}
			const double way = back ? -m_x[node_at(spec.out)] : m_x[node_at(spec.out)];
			const double ratio = back ? double(spec.reverse) : double(spec.kind == Shift::kContinuous ? spec.ratios.back() : spec.ratios[std::size_t(gear)]);
			if ((way > -kStill || still < kStill) && (turned_by < 0 || way * ratio < 1.05 * double(m_spec.engines[std::size_t(turned_by)].limit) * kRpm)) {
				shift(gear, back);
			}
			continue;
		}
		if (box.neutral) { // by itself again: the highest gear is taken, and it goes down from there
			if (box.reverse == !m_forward && !box.reverse) {
				shift(spec.kind == Shift::kContinuous ? 0 : int(last), false);
				continue;
			}
		}
		if (box.neutral || box.reverse != !m_forward) {
			if (still < kStill) {
				shift(0, !m_forward);
			}
			continue;
		}
		vary(i, dt);
		if (box.reverse || spec.ratios.size() < 2 || turned_by < 0 || spec.kind == Shift::kContinuous) {
			continue;
		}
		const int engine = turned_by;
		const double limit = double(m_spec.engines[std::size_t(engine)].limit) * kRpm;
		const double throttle = m_engines[std::size_t(engine)].throttle;
		const double share = out * double(spec.ratios[std::size_t(box.gear)]) / limit;
		const double up_at = 0.5 + 0.43 * throttle;
		if (throttle < 0.3 || (box.went_up && box.since > 20.0f)) { // off that slope, or up it well enough
			box.failed = 0;
			box.hold = throttle < 0.3 ? 0.0f : box.hold;
		}
		const double enough = box.hold > 0 ? 1.1 : up_at;
		if (std::size_t(box.gear) < last && share > enough && box.since > 0.4f &&
				!(std::fabs(rolled(spec.out)) * double(spec.ratios[std::size_t(box.gear)]) / limit < enough * 0.85)) { // (some slip is usual)
			shift(box.gear + 1, false);
			continue;
		}
		if (box.gear > 0) {
			const double step = double(spec.ratios[std::size_t(box.gear) - 1]) / double(spec.ratios[std::size_t(box.gear)]);
			if (share < 0.82 * up_at / step && box.since > 0.4f) {
				if (box.went_up && box.since < 20.0f && throttle > 0.5) {
					box.hold = 8.0f * float(1 << std::min(box.failed, 4));
					++box.failed;
				}
				shift(box.gear - 1, false);
			}
		}
	}
}

// Low at first, then as the vehicle gets faster so that the engine stays as fast as it should be for
// its throttle: near its limit, where it gives the most, or slower and quieter.
void Drivetrain::vary(std::size_t gearbox, float dt) {
	const GearboxSpec &spec = m_spec.gearboxes[gearbox];
	Gearbox &box = m_gearboxes[gearbox];
	if (spec.kind != Shift::kContinuous || box.reverse || m_engines.empty()) {
		return;
	}
	const std::size_t engine = std::size_t(std::max(spec.engine, 0));
	const double best = double(m_spec.engines[engine].limit) * kRpm * (0.45 + 0.5 * double(m_engines[engine].throttle));
	const double rolls = std::fabs(rolled(spec.out)), turns = std::fabs(m_x[node_at(spec.out)]);
	const double out = std::isnan(rolls) ? turns : std::min(turns, rolls); // not as fast as wheels that spin
	const double low = double(spec.ratios.back()), high = double(spec.ratios.front()), most = std::exp(kVaries * double(dt));
	const double next = std::clamp(std::clamp(best / std::max(out, 1e-3), low, high), box.ratio / most, box.ratio * most);
	if (std::fabs(next / box.ratio - 1.0) > 1e-3) {
		box.ratio = next;
		m_known = false;
	}
}

double Drivetrain::turned(int node) const {
	const double turns = m_x[node_at(node)], rolls = rolled(node);
	return std::fabs(rolls) < std::fabs(turns) ? rolls : turns; // (rolls may be NaN)
}

bool Drivetrain::turns_back(std::size_t gearbox) const {
	const GearboxSpec &spec = m_spec.gearboxes[gearbox];
	const Gearbox &box = m_gearboxes[gearbox];
	return spec.kind != Shift::kRange && !spec.ratios.empty() && box.wanted == kByItself && box.reverse != !m_forward;
}

double Drivetrain::carried(int node, int depth) const {
	double sum = 0;
	for (std::size_t i = 0; i < m_spec.wheels.size(); ++i) {
		if (m_spec.wheels[i].node == node) {
			sum += double(m_spec.wheels[i].radius) * m_pushed[i] - m_braked[i];
		}
	}
	for (const DifferentialSpec &spec : m_spec.differentials) {
		if (spec.in == node && depth <= 8) { // (shafts can be joined in a ring)
			sum += (carried(spec.left, depth + 1) + carried(spec.right, depth + 1)) / double(spec.ratio);
		}
	}
	return sum;
}

double Drivetrain::rolled(int node, int depth) const {
	double sum = 0;
	int count = 0;
	for (std::size_t i = 0; i < m_spec.wheels.size(); ++i) {
		if (m_spec.wheels[i].node == node) {
			sum += std::isnan(m_rolling[i]) ? wheel_speed(int(i)) : double(m_rolling[i]);
			++count;
		}
	}
	for (const DifferentialSpec &spec : m_spec.differentials) {
		if (spec.in != node || depth > 8) { // (shafts can be joined in a ring)
			continue;
		}
		const double left = rolled(spec.left, depth + 1), right = rolled(spec.right, depth + 1);
		const double both = std::isnan(left) ? right : std::isnan(right) ? left : 0.5 * (left + right);
		if (!std::isnan(both)) {
			sum += both * double(spec.ratio);
			++count;
		}
	}
	return count > 0 ? sum / count : std::numeric_limits<double>::quiet_NaN();
}

// All that is geared together moves as one: with the rows j of what must stay 0 (j x = 0), the speeds
// change by a t for a turning impulse t, a = m^-1 - m^-1 j^T (j m^-1 j^T)^-1 j m^-1.
void Drivetrain::work_out() {
	const std::size_t n = m_x.size();
	std::vector<std::vector<std::pair<std::size_t, double>>> rows;
	for (std::size_t i = 0; i < m_gearboxes.size(); ++i) {
		const GearboxSpec &spec = m_spec.gearboxes[i];
		const Gearbox &box = m_gearboxes[i];
		if (box.shifting <= 0 && !box.neutral && !spec.ratios.empty()) {
			const double ratio = box.reverse ? -double(spec.reverse) : spec.kind == Shift::kContinuous ? box.ratio : double(spec.ratios[std::size_t(box.gear)]);
			rows.push_back({ { node_at(spec.in), 1.0 }, { node_at(spec.out), -ratio } });
		}
	}
	for (const DifferentialSpec &spec : m_spec.differentials) {
		rows.push_back({ { node_at(spec.in), 1.0 }, { node_at(spec.left), -0.5 * spec.ratio }, { node_at(spec.right), -0.5 * spec.ratio } });
		if (spec.locked) {
			rows.push_back({ { node_at(spec.left), 1.0 }, { node_at(spec.right), -1.0 } });
		}
	}
	for (std::size_t i = 0; i < m_spec.wheels.size(); ++i) {
		if (m_spec.wheels[i].node >= 0) {
			rows.push_back({ { wheel_at(int(i)), 1.0 }, { node_at(m_spec.wheels[i].node), -1.0 } });
		}
	}
	m_a.assign(n * n, 0.0);
	for (std::size_t i = 0; i < n; ++i) {
		m_a[i * n + i] = m_inverse[i];
	}
	m_known = true;
	const std::size_t m = rows.size();
	if (m == 0) {
		return;
	}
	std::vector<double> k(m * m, 0.0), across(m * n, 0.0); // j m^-1 j^T, j m^-1
	for (std::size_t r = 0; r < m; ++r) {
		for (const auto &[at, value] : rows[r]) {
			across[r * n + at] += value * m_inverse[at];
		}
	}
	for (std::size_t r = 0; r < m; ++r) {
		for (std::size_t s = 0; s < m; ++s) {
			for (const auto &[at, value] : rows[s]) {
				k[r * m + s] += across[r * n + at] * value;
			}
		}
	}
	for (std::size_t r = 0; r < m; ++r) {
		k[r * m + r] *= 1.0 + 1e-9; // shafts joined in a ring say the same twice
	}
	if (!factorize(k, m)) {
		return; // (not with inertias above 0)
	}
	std::vector<double> column(m);
	for (std::size_t c = 0; c < n; ++c) {
		for (std::size_t r = 0; r < m; ++r) {
			column[r] = across[r * n + c];
		}
		substitute(k, m, column.data());
		for (std::size_t i = 0; i < n; ++i) {
			for (std::size_t r = 0; r < m; ++r) {
				m_a[i * n + c] -= across[r * n + i] * column[r];
			}
		}
	}
}

void Drivetrain::begin(float dt) {
	m_dt = dt;
	m_solved = false;
	shift_gears(dt);
	if (!m_known) {
		work_out();
	}
	for (std::size_t i = 0; i < m_rubs.size(); ++i) { // by what went through it in the last step
		const DifferentialSpec &spec = m_spec.differentials[i];
		m_rubs[i] = spec.locked ? 0.0 : kRubs * std::fabs(carried(spec.left) + carried(spec.right));
		m_rubbed[i] = 0;
	}
	const std::size_t n = m_x.size();
	// What is geared together goes at one speed (a gear that has just gone in: its momentum shared),
	// with what the engines do to themselves; their clutches come in solve().
	std::vector<double> momentum(n);
	for (std::size_t i = 0; i < n; ++i) {
		momentum[i] = m_x[i] / m_inverse[i];
	}
	for (std::size_t i = 0; i < n; ++i) {
		double sum = 0;
		for (std::size_t k = 0; k < n; ++k) {
			sum += m_a[i * n + k] * momentum[k];
		}
		m_x[i] = sum;
	}
	for (std::size_t e = 0; e < m_engines.size(); ++e) {
		const EngineSpec &spec = m_spec.engines[e];
		Engine &one = m_engines[e];
		double &speed = m_x[engine_at(int(e))];
		const double idle = double(spec.idle) * kRpm, limit = double(spec.limit) * kRpm, friction = friction_of(spec, speed);
		double given = 0;
		bool shifting = false, slows = false; // between two gears; or going up under power, still too fast for the next
		for (std::size_t g = 0; g < m_gearboxes.size(); ++g) {
			const Gearbox &box = m_gearboxes[g];
			if (m_spec.gearboxes[g].engine < 0 || m_spec.gearboxes[g].engine == int(e)) {
				shifting = shifting || box.shifting > 0 || turns_back(g); // (else its throttle keeps wheels spinning that it waits for)
				slows = slows || (m_spec.gearboxes[g].kind == Shift::kAutomatic && box.went_up && box.since < kTakesOver && speed > 1.03 * std::fabs(m_x[node_at(spec.node)]));
			}
		}
		one.load = 0;
		if (one.running) {
			const double full = double(spec.peak_torque()) * factor_at(spec, speed / limit) + friction;
			const double keep = std::clamp(friction / full + 4.0 * (idle - speed) / idle, 0.0, 1.0); // it doesn't go under its idle speed
			const double cut = std::clamp((1.02 - speed / limit) / 0.04, 0.0, 1.0);                 // nor over its limit
			const double asked = std::max(keep, double(one.throttle) * (shifting ? 0.1 : slows ? 0.4 : 1.0) * cut);
			given = asked * full;
			one.load = float(asked);
		}
		double net = given - friction;
		net *= net > 0 ? one.keeps : 1.0;
		one.torque = float(net);
		speed = std::max(0.0, speed + net * m_inverse[engine_at(int(e))] * double(dt));
		// The clutch takes hold as the engine gets off its idle speed, and lets go again as it comes near it.
		const double grip = std::clamp((speed / idle - 1.12) / 0.9, 0.0, 1.0);
		one.most = shifting ? 0.0 : double(slows ? std::min(spec.clutch, 1.0f) : spec.clutch) * double(spec.peak_torque()) * grip * grip * (3.0 - 2.0 * grip) * double(m_clutch) * double(dt);
		one.passed = 0;
	}
	for (std::size_t i = 0; i < m_brake.size(); ++i) {
		m_brake[i] = double(m_brake_torque[i]) * double(dt);
		m_braked[i] = 0;
		m_pushed[i] = 0;
	}
}

void Drivetrain::solve(std::vector<Contact> &contacts, const std::vector<double> &mobility, const std::vector<int> &own) {
	m_solved = true;
	// The unknown impulses: a push at each contact, what each brake does, what each clutch passes on,
	// and what the gears of each differential rub. Each turns some speeds, and wants one of them to be 0:
	// the slip at the contact, the wheel's own speed, the slip of the clutch, one side against the other.
	struct Row {
		std::size_t a;
		double at_a;
		std::size_t b;
		double at_b;
	};
	const std::size_t c = contacts.size(), n = m_x.size();
	std::vector<std::size_t> rubbing; // (not where both sides turn as one anyway)
	for (std::size_t i = 0; i < m_rubs.size(); ++i) {
		const std::size_t left = node_at(m_spec.differentials[i].left), right = node_at(m_spec.differentials[i].right);
		if (m_rubs[i] > 0 && m_a[left * n + left] + m_a[right * n + right] - m_a[left * n + right] - m_a[right * n + left] > 1e-9) {
			rubbing.push_back(i);
		}
	}
	const std::size_t size = c + own.size() + m_engines.size() + rubbing.size();
	std::vector<Row> rows;
	std::vector<double> q, low, high;
	rows.reserve(size);
	for (const Contact &contact : contacts) {
		const std::size_t at = wheel_at(contact.wheel);
		const double radius = m_spec.wheels[std::size_t(contact.wheel)].radius, done = m_pushed[std::size_t(contact.wheel)];
		rows.push_back({ at, -radius, at, 0.0 });
		q.push_back(double(contact.speed) - radius * m_x[at]);
		low.push_back(std::min(0.0, -double(contact.limit) - done));
		high.push_back(std::max(0.0, double(contact.limit) - done));
	}
	for (const int wheel : own) {
		const std::size_t at = wheel_at(wheel);
		rows.push_back({ at, 1.0, at, 0.0 });
		q.push_back(m_x[at]);
		low.push_back(-m_brake[std::size_t(wheel)] - m_braked[std::size_t(wheel)]);
		high.push_back(m_brake[std::size_t(wheel)] - m_braked[std::size_t(wheel)]);
	}
	for (std::size_t e = 0; e < m_engines.size(); ++e) {
		const std::size_t node = node_at(m_spec.engines[e].node), self = engine_at(int(e));
		rows.push_back({ node, 1.0, self, -1.0 });
		q.push_back(m_x[node] - m_x[self]);
		low.push_back(-m_engines[e].most - m_engines[e].passed);
		high.push_back(m_engines[e].most - m_engines[e].passed);
	}
	for (const std::size_t i : rubbing) {
		const std::size_t left = node_at(m_spec.differentials[i].left), right = node_at(m_spec.differentials[i].right);
		rows.push_back({ left, 1.0, right, -1.0 });
		q.push_back(m_x[left] - m_x[right]);
		low.push_back(-m_rubs[i] - m_rubbed[i]);
		high.push_back(m_rubs[i] - m_rubbed[i]);
	}
	std::vector<double> h(size * size), z;
	for (std::size_t i = 0; i < size; ++i) {
		for (std::size_t k = 0; k < size; ++k) {
			const Row &r = rows[i], &s = rows[k];
			h[i * size + k] = r.at_a * (m_a[r.a * n + s.a] * s.at_a + m_a[r.a * n + s.b] * s.at_b) + r.at_b * (m_a[r.b * n + s.a] * s.at_a + m_a[r.b * n + s.b] * s.at_b);
			if (i < c && k < c) {
				h[i * size + k] += mobility[i * c + k];
			}
		}
	}
	for (std::size_t i = 0; i < size; ++i) {
		h[i * size + i] *= 1.0 + 1e-9;
	}
	solve_bounded(h, q, low, high, z);
	for (std::size_t i = 0; i < size; ++i) {
		const Row &r = rows[i];
		if (z[i] == 0.0) {
			continue;
		}
		for (std::size_t k = 0; k < n; ++k) {
			m_x[k] += (m_a[k * n + r.a] * r.at_a + m_a[k * n + r.b] * r.at_b) * z[i];
		}
	}
	for (std::size_t i = 0; i < c; ++i) {
		contacts[i].push = float(z[i]);
		m_pushed[std::size_t(contacts[i].wheel)] += z[i];
	}
	for (std::size_t i = 0; i < own.size(); ++i) {
		m_braked[std::size_t(own[i])] += z[c + i];
	}
	for (std::size_t e = 0; e < m_engines.size(); ++e) {
		m_engines[e].passed += z[c + own.size() + e];
	}
	for (std::size_t i = 0; i < rubbing.size(); ++i) {
		m_rubbed[rubbing[i]] += z[c + own.size() + m_engines.size() + i];
	}
}

void Drivetrain::finish() {
	if (!m_solved) { // on no ground, or at rest: by itself
		std::vector<Contact> none;
		std::vector<int> all;
		for (std::size_t i = 0; i < m_spec.wheels.size(); ++i) {
			all.push_back(int(i));
		}
		solve(none, {}, all);
	}
	for (std::size_t e = 0; e < m_engines.size(); ++e) {
		m_x[engine_at(int(e))] = std::max(0.0, m_x[engine_at(int(e))]);
	}
	for (double &speed : m_x) {
		speed = std::isfinite(speed) ? std::clamp(speed, -1.0e4, 1.0e4) : 0.0;
	}
}

} // namespace unp::vehicles
