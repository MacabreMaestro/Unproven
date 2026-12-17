#include "core/worldgen/net.h"

#include "core/worldgen/noise.h"

#include <complex>

namespace unp::worldgen {

namespace {

// Length of the lemniscate's half: the side of the net in the units of sl below.
constexpr double kLemniscate = 2.62205755429211981;

// The lemniscate sine and its derivative: the sine's counterpart for this projection.
void lemniscate_sine(double x, double &value, double &slope) {
	static const struct Series {
		double weight[9];
		Series() {
			for (int n = 0; n < 9; ++n) {
				weight[n] = (n & 1 ? -1.0 : 1.0) / std::cosh((n + 0.5) * kPi) * 2.0 * kPi / kLemniscate;
			}
		}
	} series;
	value = 0.0;
	slope = 0.0;
	for (int n = 0; n < 9; ++n) {
		const double k = (2 * n + 1) * kPi / kLemniscate;
		value += series.weight[n] * std::sin(k * x);
		slope += series.weight[n] * k * std::cos(k * x);
	}
}

// For complex numbers.
std::complex<double> lemniscate_sine(std::complex<double> w) {
	double s1, d1, s2, d2;
	lemniscate_sine(w.real(), s1, d1);
	lemniscate_sine(w.imag(), s2, d2);
	return std::complex<double>(s1 * d2, s2 * d1) / std::max(1.0 - s1 * s1 * s2 * s2, 1e-300);
}

// Lattice points of net noise: places that are the same point of the world get the same number.
// Returns the sign its direction has there: 1, -1 where the net is turned, 0 at the four points
// the net turns about.
int same_point(std::int64_t &i, std::int64_t &j, std::int64_t cells_u, std::int64_t cells_v) {
	const std::int64_t hu = cells_u / 2;
	const std::int64_t hv = cells_v / 2;
	int sign = 1;
	if (i > hu || i < -hu || j > hv || j < -hv) {
		const std::int64_t a = i > hu ? 1 : (i < -hu ? -1 : 0); // never further than one cell off
		const std::int64_t b = j > hv ? 1 : (j < -hv ? -1 : 0);
		i -= a * cells_u;
		j -= b * cells_v;
		if ((a + b) & 1) {
			i = -i;
			j = -j;
			sign = -1;
		}
	}
	const bool edge_u = i == hu || i == -hu;
	const bool edge_v = j == hv || j == -hv;
	if ((edge_u && j == 0) || (edge_v && i == 0)) {
		return 0;
	}
	if (edge_u && j < 0) {
		j = -j;
		sign = -sign;
	}
	if (edge_v && i < 0) {
		i = -i;
		sign = -sign;
	}
	return sign;
}

} // namespace

double net_side(double circumference) { return std::round(circumference * 1000.0 / std::sqrt(kPi) / 64.0) * 64.0; }
double circumference_km(double side) { return side * std::sqrt(kPi) / 1000.0; }

Vec3d net_direction(double u, double v) {
	double s1, d1, s2, d2;
	lemniscate_sine(u * kLemniscate, s1, d1);
	lemniscate_sine(v * kLemniscate, s2, d2);
	const double a = s1 * d2;
	const double b = s2 * d1;
	const double d = 1.0 - s1 * s1 * s2 * s2;
	const double n = d * d + a * a + b * b;
	if (n < 1e-18) { // at the pole itself only rounding is left
		return { 0.0, -1.0, 0.0 };
	}
	return { 2.0 * a * d / n, (d * d - a * a - b * b) / n, 2.0 * b * d / n };
}

void net_position(const Vec3d &direction, double &u, double &v) {
	// The northern half is the diamond in the middle; the southern half is its mirror image.
	const double y = std::fabs(direction.y);
	double a = direction.x / (1.0 + y);
	double b = direction.z / (1.0 + y);
	// All four quarters are alike: solve in the one around +x.
	int turns = 0;
	while (!(a >= std::fabs(b)) && turns < 4) {
		const double t = a;
		a = b;
		b = -t;
		++turns;
	}
	const std::complex<double> target(a, b);
	const std::complex<double> one(1.0, 0.0);
	std::complex<double> w = std::abs(one - target) < 0.45 ? std::complex<double>(kLemniscate * 0.5, 0.0) - std::sqrt(one - target)
														   : target * (one + 0.1 * target * target * target * target);
	for (int i = 0; i < 12; ++i) {
		const std::complex<double> s = lemniscate_sine(w);
		const std::complex<double> slope = std::sqrt(one - s * s * s * s);
		const std::complex<double> miss = s - target;
		if (std::abs(miss) < 1e-15 || std::abs(slope) < 1e-7) {
			break;
		}
		w -= miss / slope;
	}
	u = w.real() / kLemniscate;
	v = w.imag() / kLemniscate;
	for (; turns > 0; --turns) {
		const double t = u;
		u = -v;
		v = t;
	}
	if (direction.y < 0.0) {
		const double across = std::copysign(0.5 - std::fabs(v), u);
		v = std::copysign(0.5 - std::fabs(u), v);
		u = across;
	}
	u = std::clamp(u, -0.5, 0.5);
	v = std::clamp(v, -0.5, 0.5);
}

void net_north(double u, double v, double &north_x, double &north_z) {
	constexpr double e = 1e-5;
	north_x = net_direction(u + e, v).y - net_direction(u - e, v).y;
	north_z = net_direction(u, v + e).y - net_direction(u, v - e).y;
	const double length = std::sqrt(north_x * north_x + north_z * north_z);
	if (length < 1e-12) {
		north_x = 0.0;
		north_z = -1.0;
		return;
	}
	north_x /= length;
	north_z /= length;
}

double net_scale(double u, double v) {
	constexpr double e = 1e-4;
	return 2.0 * e / std::max((net_direction(u + e, v) - net_direction(u - e, v)).length(), 1e-12);
}

bool nearest_copy(double &x, double &z, double near_x, double near_z, double side) {
	// Four copies of the place repeat every two squares; look at the ones around.
	const double ox = x;
	const double oz = z;
	double best = 1e300;
	bool best_turned = false;
	for (const bool turned : { false, true }) {
		const double px = turned ? -ox : ox;
		const double pz = turned ? -oz : oz;
		const double ci = std::round((near_x - px) / side);
		const double cj = std::round((near_z - pz) / side);
		for (int di = -1; di <= 1; ++di) {
			for (int dj = -1; dj <= 1; ++dj) {
				const double i = ci + di;
				const double j = cj + dj;
				if ((std::fabs(std::fmod(i + j, 2.0)) > 0.5) != turned) {
					continue;
				}
				const double cx = px + i * side;
				const double cz = pz + j * side;
				const double d = (cx - near_x) * (cx - near_x) + (cz - near_z) * (cz - near_z);
				if (d < best) {
					best = d;
					best_turned = turned;
					x = cx;
					z = cz;
				}
			}
		}
	}
	return best_turned;
}

int net_cells(double waves) { return std::max(1, int(std::lround(waves * 0.5))) * 2; }

namespace {

// Calls corner(index 0..3, i, j, sign, dx, dz) for the lattice points around a place and mixes them.
template <typename Corner>
float mix_corners(double u, double v, int cells_u, int cells_v, const Corner &corner) {
	const double x = u * cells_u;
	const double z = v * cells_v;
	const double fx = std::floor(x);
	const double fz = std::floor(z);
	const float dx = float(x - fx);
	const float dz = float(z - fz);
	const auto ix = std::int64_t(fx);
	const auto iz = std::int64_t(fz);
	const bool inside = ix > -cells_u / 2 && ix + 1 < cells_u / 2 && iz > -cells_v / 2 && iz + 1 < cells_v / 2;
	float value[4];
	for (int k = 0; k < 4; ++k) {
		std::int64_t i = ix + (k & 1);
		std::int64_t j = iz + (k >> 1);
		const int sign = inside ? 1 : same_point(i, j, cells_u, cells_v);
		value[k] = sign == 0 ? 0.0f : float(sign) * corner(std::int32_t(i), std::int32_t(j), dx - float(k & 1), dz - float(k >> 1));
	}
	const auto ease = [](float t) { return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f); };
	const float tx = ease(dx);
	const float tz = ease(dz);
	const float top = value[0] + (value[1] - value[0]) * tx;
	const float bottom = value[2] + (value[3] - value[2]) * tx;
	return top + (bottom - top) * tz;
}

} // namespace

float net_noise(std::uint32_t seed, double u, double v, int cells_u, int cells_v) {
	const float n = mix_corners(u, v, cells_u, cells_v, [seed](std::int32_t i, std::int32_t j, float dx, float dz) {
		return lattice_gradient(seed, i, j, dx, dz);
	});
	return std::clamp(n * 1.41f, -1.0f, 1.0f);
}

float net_fbm(std::uint32_t seed, double u, double v, int cells, int octaves) {
	float sum = 0.0f;
	float norm = 0.0f;
	float amplitude = 1.0f;
	for (int i = 0; i < octaves; ++i) {
		sum += net_noise(seed + std::uint32_t(i) * 7919u, u, v, cells << i) * amplitude;
		norm += amplitude;
		amplitude *= 0.5f;
	}
	return std::clamp(1.2f * sum / norm, -1.0f, 1.0f);
}

float net_shift(std::uint32_t seed, double u, double v, int cells) {
	return mix_corners(u, v, cells, cells, [seed](std::int32_t i, std::int32_t j, float, float) { return hash01(seed, i, j) * 2.0f - 1.0f; });
}

} // namespace unp::worldgen
