#include "core/worldgen/field.h"

#include "core/worldgen/parallel.h"

#include <cmath>
#include <mutex>
#include <utility>

namespace unp::worldgen {

float sample_field(const std::vector<float> &field, int res, double u, double v) {
	if (!std::isfinite(u) || !std::isfinite(v)) { // (a place that is no place: not a crash)
		u = v = 0.5;
	}
	const double px = u * res - 0.5;
	const double py = v * res - 0.5;
	const auto x0 = std::int64_t(std::floor(px));
	const auto y0 = std::int64_t(std::floor(py));
	const float tx = float(px - double(x0));
	const float ty = float(py - double(y0));
	const auto at = [&](std::int64_t x, std::int64_t y) { return field[wrapped_index(x, y, res)]; };
	const float a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * tx;
	const float b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * tx;
	return a + (b - a) * ty;
}

std::vector<float> blurred(const std::vector<float> &field, int res, float radius) {
	const int r = std::clamp(int(std::lround(radius * float(res))), 1, res / 2);
	std::vector<float> a = field;
	std::vector<float> b(field.size());
	for (int pass = 0; pass < 6; ++pass) { // three box blurs; each pass blurs rows and transposes
		parallel_rows(res, [&](int begin, int end) {
			for (int y = begin; y < end; ++y) {
				const float *row = &a[std::size_t(y) * res];
				const float *beyond = &a[std::size_t(res - 1 - y) * res]; // the row goes on here, backwards
				const auto at = [&](int x) { return x < 0 ? beyond[-1 - x] : (x >= res ? beyond[2 * res - 1 - x] : row[x]); };
				double sum = 0.0;
				for (int x = -r; x <= r; ++x) {
					sum += at(x);
				}
				for (int x = 0; x < res; ++x) {
					b[std::size_t(x) * res + y] = float(sum / double(2 * r + 1));
					sum += double(at(x + r + 1)) - double(at(x - r));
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

float angle_between(const SphereGrid::Dir &a, const SphereGrid::Dir &b) {
	const float x = a.x - b.x;
	const float y = a.y - b.y;
	const float z = a.z - b.z;
	return 2.0f * std::asin(std::min(1.0f, 0.5f * std::sqrt(x * x + y * y + z * z)));
}

std::shared_ptr<const SphereGrid> SphereGrid::get(int res) {
	static std::mutex mutex;
	static std::weak_ptr<const SphereGrid> last;
	const std::lock_guard<std::mutex> lock(mutex);
	if (const auto kept = last.lock(); kept && kept->res == res) {
		return kept;
	}
	auto grid = std::make_shared<SphereGrid>();
	grid->res = res;
	grid->blocks = (res + kBlock - 1) / kBlock;
	grid->directions.resize(std::size_t(res) * res);
	parallel_rows(res, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < res; ++x) {
				grid->directions[std::size_t(y) * res + x] = to_dir(net_direction((x + 0.5) / res - 0.5, (y + 0.5) / res - 0.5));
			}
		}
	});
	grid->block.resize(std::size_t(grid->blocks) * grid->blocks);
	for (int by = 0; by < grid->blocks; ++by) {
		for (int bx = 0; bx < grid->blocks; ++bx) {
			const int x0 = bx * kBlock;
			const int y0 = by * kBlock;
			const int x1 = std::min(x0 + kBlock, res) - 1;
			const int y1 = std::min(y0 + kBlock, res) - 1;
			Block &b = grid->block[std::size_t(by) * grid->blocks + bx];
			b.centre = grid->at((x0 + x1) / 2, (y0 + y1) / 2);
			b.radius = 0.0f;
			for (int y = y0; y <= y1; ++y) {
				for (int x = x0; x <= x1; ++x) {
					b.radius = std::max(b.radius, angle_between(b.centre, grid->at(x, y)));
				}
			}
		}
	}
	last = grid;
	return grid;
}

} // namespace unp::worldgen
