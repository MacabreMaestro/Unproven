#pragma once
// Square res x res fields of floats (the map's layers) and what is commonly done to them.
// Map units: u, v in 0..1; pixel centres are at (i + 0.5) / res.

#include <vector>

namespace unp::worldgen {

// Bilinear sample at map units (clamped to the field).
float sample_field(const std::vector<float> &field, int res, float u, float v);

// The field blurred by about a Gaussian; `radius` in map units.
std::vector<float> blurred(const std::vector<float> &field, int res, float radius);

// Smooth versions of max and min: where a and b are within k of each other they round off the
// crease between them.
float smooth_max(float a, float b, float k);
inline float smooth_min(float a, float b, float k) { return -smooth_max(-a, -b, k); }

} // namespace unp::worldgen
