#pragma once
// The shape of the planet. Every world lies on the same sphere, as large as the Earth: 40,000 km
// around. Smaller worlds cover only part of it and repeat (see worldgen/net.h), so the horizon is
// equally far everywhere.
//
// Places are given as (x, z) metres along the ground plus an altitude above the sea. A Chart turns
// them into ordinary 3D positions around an anchor: the anchor's sea level is the origin, +y is up
// there, and the ground curves away around it. A place `d` metres from the anchor is `d` metres
// away over the ground in the same direction. Charts around different anchors show the same shapes
// turned and moved: within a few kilometres of the anchor the difference is far below a millimetre.

#include <algorithm>
#include <cmath>

namespace unp {

inline constexpr double kPi = 3.14159265358979323846;
inline constexpr double kPlanetCircumference = 40'000'000.0; // metres
inline constexpr double kPlanetRadius = kPlanetCircumference / (2.0 * kPi);

struct Vec3d {
	double x = 0.0, y = 0.0, z = 0.0;
	Vec3d operator+(const Vec3d &o) const { return { x + o.x, y + o.y, z + o.z }; }
	Vec3d operator-(const Vec3d &o) const { return { x - o.x, y - o.y, z - o.z }; }
	Vec3d operator*(double s) const { return { x * s, y * s, z * s }; }
	double dot(const Vec3d &o) const { return x * o.x + y * o.y + z * o.z; }
	Vec3d cross(const Vec3d &o) const { return { y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x }; }
	double length() const { return std::sqrt(dot(*this)); }
	Vec3d normalized() const {
		const double l = length();
		return l > 0.0 ? *this * (1.0 / l) : Vec3d{ 0.0, 1.0, 0.0 };
	}
};

// A place on the ground and its altitude.
struct Place {
	double x = 0.0, altitude = 0.0, z = 0.0;
};

struct Chart {
	double x = 0.0; // the anchor
	double z = 0.0;

	Vec3d position(const Place &p) const {
		const double dx = p.x - x;
		const double dz = p.z - z;
		const double d = std::sqrt(dx * dx + dz * dz);
		const double angle = d / kPlanetRadius;
		const double along = d > 1e-9 ? (kPlanetRadius + p.altitude) * std::sin(angle) / d : 0.0;
		const double half = std::sin(angle * 0.5);
		return { dx * along, p.altitude - (kPlanetRadius + p.altitude) * 2.0 * half * half, dz * along };
	}
	Place place(const Vec3d &v) const {
		const double flat = std::sqrt(v.x * v.x + v.z * v.z);
		const double up = kPlanetRadius + v.y;
		const double from_centre = std::sqrt(flat * flat + up * up);
		const double altitude = (v.y * (2.0 * kPlanetRadius + v.y) + flat * flat) / (from_centre + kPlanetRadius);
		const double scale = flat > 1e-9 ? kPlanetRadius * std::atan2(flat, up) / flat : 1.0;
		return { x + v.x * scale, altitude, z + v.z * scale };
	}
	// Away from the centre of the planet.
	static Vec3d up(const Vec3d &v) { return Vec3d{ v.x, v.y + kPlanetRadius, v.z }.normalized(); }
};

// Turns +y into `up` (any unit vector but straight down) the shortest way, as a quaternion
// x, y, z, w. This is how directions at the anchor continue at other places.
struct Upright {
	double x = 0.0, y = 0.0, z = 0.0, w = 1.0;
	explicit Upright(const Vec3d &up) {
		const double s = std::sqrt(std::max(2.0 * (1.0 + up.y), 1e-12));
		x = up.z / s;
		z = -up.x / s;
		w = s * 0.5;
	}
};

// How far around the planet the horizon is, seen from this high above the sea.
inline double horizon_angle(double eye) {
	const double h = std::max(0.0, eye);
	return std::atan2(std::sqrt(h * (2.0 * kPlanetRadius + h)), kPlanetRadius);
}

// Altitude something `distance` metres away over the ground needs to show above the horizon.
inline double hidden_height(double distance, double eye) {
	const double past = distance / kPlanetRadius - horizon_angle(eye);
	if (past <= 0.0) {
		return 0.0;
	}
	if (past >= 1.5) {
		return 1e12;
	}
	return kPlanetRadius * (1.0 / std::cos(past) - 1.0);
}

} // namespace unp
