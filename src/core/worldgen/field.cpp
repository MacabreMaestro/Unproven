#include "core/worldgen/field.h"

#include "core/worldgen/parallel.h"

#include <cmath>
#include <utility>

namespace unp::worldgen {

float sample_field(const std::vector<float> &field, int res, float u, float v) {
	const float max_index = float(res - 1);
	const float px = std::clamp(u * float(res) - 0.5f, 0.0f, max_index);
	const float py = std::clamp(v * float(res) - 0.5f, 0.0f, max_index);
	const int x0 = std::min(int(px), res - 2);
	const int y0 = std::min(int(py), res - 2);
	const float tx = px - float(x0);
	const float ty = py - float(y0);
	const auto at = [&](int x, int y) { return field[std::size_t(y) * res + x]; };
	const float a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * tx;
	const float b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * tx;
	return a + (b - a) * ty;
}

std::vector<float> blurred(const std::vector<float> &field, int res, float radius) {
	const int r = std::max(1, int(std::lround(radius * float(res))));
	std::vector<float> a = field;
	std::vector<float> b(field.size());
	for (int pass = 0; pass < 6; ++pass) { // three box blurs; each pass blurs rows and transposes
		parallel_rows(res, [&](int begin, int end) {
			for (int y = begin; y < end; ++y) {
				const float *row = &a[std::size_t(y) * res];
				const auto at = [&](int x) { return row[std::clamp(x, 0, res - 1)]; };
				float sum = 0.0f;
				for (int x = -r; x <= r; ++x) {
					sum += at(x);
				}
				for (int x = 0; x < res; ++x) {
					b[std::size_t(x) * res + y] = sum / float(2 * r + 1);
					sum += at(x + r + 1) - at(x - r);
				}
			}
		});
		std::swap(a, b);
	}
	return a;
}

float smooth_max(float a, float b, float k) {
	const float h = std::max(k - std::fabs(a - b), 0.0f) / k;
	return std::max(a, b) + h * h * k * 0.25f;
}

} // namespace unp::worldgen
