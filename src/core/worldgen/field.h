#pragma once
// Square res x res fields of floats (the map's layers) and what is commonly done to them. They
// lie on the net of the sphere (net.h): past an edge they go on where the net does.
// Map units: u, v in 0..1; pixel centres are at (i + 0.5) / res.

#include "core/worldgen/net.h"

#include <cstddef>
#include <memory>
#include <vector>

namespace unp::worldgen {

// Index of a pixel that may lie outside the field.
inline std::size_t wrapped_index(std::int64_t x, std::int64_t y, int res) {
	if (x < 0 || y < 0 || x >= res || y >= res) {
		wrap_cell(x, y, res);
	}
	return std::size_t(y) * res + std::size_t(x);
}

// Bilinear sample at map units, any size.
float sample_field(const std::vector<float> &field, int res, double u, double v);

// The field blurred by about a Gaussian; `radius` in map units.
std::vector<float> blurred(const std::vector<float> &field, int res, float radius);

// Smooth versions of max and min: where a and b are within k of each other they round off the
// crease between them.
float smooth_max(float a, float b, float k);
inline float smooth_min(float a, float b, float k) { return -smooth_max(-a, -b, k); }

// Where every pixel is on the sphere, and square blocks of pixels with a circle around each, to
// quickly find the pixels near a place.
struct SphereGrid {
	static constexpr int kBlock = 32;
	struct Dir {
		float x, y, z;
	};
	struct Block {
		Dir centre;
		float radius; // radians
	};
	int res = 0;
	int blocks = 0; // per side
	std::vector<Dir> directions;
	std::vector<Block> block;

	// Kept while somebody uses it.
	static std::shared_ptr<const SphereGrid> get(int res);
	const Dir &at(int x, int y) const { return directions[std::size_t(y) * res + x]; }
};
inline float dot(const SphereGrid::Dir &a, const SphereGrid::Dir &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline SphereGrid::Dir to_dir(const Vec3d &d) { return { float(d.x), float(d.y), float(d.z) }; }
// Angle between two directions, from their dot product (exact for small ones too).
float angle_between(const SphereGrid::Dir &a, const SphereGrid::Dir &b);

} // namespace unp::worldgen
