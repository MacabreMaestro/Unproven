#pragma once
// How a world that is round is stored on a square.
//
// The sphere is cut open into a square "net" (Peirce's quincuncial projection): the north pole in
// the middle, the south pole in all four corners. Angles are kept, so coastlines look right
// everywhere; sizes vary a little. Walking over an edge of the square you come back in through the
// same edge, mirrored about its middle and facing the other way. Squares laid out like that, every
// other one turned upside down, cover an endless plane without a seam. So the ground can be
// treated as flat, endless metres (x, z), and the world simply comes round again.
//
// Net units: u, v from -0.5 to 0.5 across the square, +u right, +v down, like pixels on the map.

#include "core/common/planet.h"

#include <cstdint>

namespace unp::worldgen {

// Side of the net, in metres, of a world this far around. Net and sphere have the same area.
// Always a multiple of 64, so anything made in cells of up to 32 m fits the edges.
double net_side(double circumference_km);
double circumference_km(double net_side_meters);

// Net -> sphere, a unit vector with +y toward the north pole. Takes any u, v, also off the square.
Vec3d net_direction(double u, double v);
// Sphere -> net, within the square.
void net_position(const Vec3d &direction, double &u, double &v);
// Which way is north at a place: a unit vector (x, z) in net directions. At the poles: any.
void net_north(double u, double v, double &north_x, double &north_z);
// Net units per radian on the sphere there.
double net_scale(double u, double v);

// Degrees. Longitude -180..180, east positive.
inline double latitude_of(const Vec3d &d) { return std::asin(std::clamp(d.y, -1.0, 1.0)) * 180.0 / kPi; }
inline double longitude_of(const Vec3d &d) { return std::atan2(-d.z, d.x) * 180.0 / kPi; }
inline Vec3d direction_of(double latitude, double longitude) {
	const double lat = latitude * kPi / 180.0;
	const double lon = longitude * kPi / 180.0;
	return { std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon) };
}

// Brings a place on the endless plane back onto the square around the middle. True if that turned
// it half way round: directions there are reversed. Exact for whole numbers.
inline bool wrap_place(double &x, double &z, double side) {
	const double i = std::floor(x / side + 0.5);
	const double j = std::floor(z / side + 0.5);
	x -= i * side;
	z -= j * side;
	if (std::fabs(std::fmod(i + j, 2.0)) > 0.5) {
		x = -x;
		z = -z;
		return true;
	}
	return false;
}
// The copy of a place nearest to another one. True if it is turned relative to (x, z).
bool nearest_copy(double &x, double &z, double near_x, double near_z, double side);

// The same for pixels or square cells, `count` per side, numbered from 0.
inline bool wrap_cell(std::int64_t &x, std::int64_t &y, std::int64_t count) {
	const auto floor_div = [count](std::int64_t a) { return a >= 0 ? a / count : -((count - 1 - a) / count); };
	const std::int64_t i = floor_div(x);
	const std::int64_t j = floor_div(y);
	x -= i * count;
	y -= j * count;
	if ((i + j) & 1) {
		x = count - 1 - x;
		y = count - 1 - y;
		return true;
	}
	return false;
}

// Noise that continues across the edges of the net. `cells_u` x `cells_v` waves per side (even
// numbers, see net_cells); u, v must be on the square.
int net_cells(double waves); // nearest usable number, at least 2
// Gradient noise, about -1..1.
float net_noise(std::uint32_t seed, double u, double v, int cells_u, int cells_v);
inline float net_noise(std::uint32_t seed, double u, double v, int cells) { return net_noise(seed, u, v, cells, cells); }
// Octaves of it, each twice as fine and half as strong. About -1..1.
float net_fbm(std::uint32_t seed, double u, double v, int cells, int octaves);
// For shifting places: reverses along with the directions where the net turns. About -1..1.
float net_shift(std::uint32_t seed, double u, double v, int cells);

} // namespace unp::worldgen
