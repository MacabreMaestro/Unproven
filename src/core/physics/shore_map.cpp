#include "core/physics/shore_map.h"

#include <algorithm>
#include <chrono>
#include <cmath>

namespace unp::physics {

namespace {
constexpr int kAcross = int(ShoreMap::kTile / ShoreMap::kStep) + 1;
constexpr int kAround = int(ShoreMap::kMargin / ShoreMap::kStep);

std::uint64_t key_of(std::int64_t x, std::int64_t z) {
	return std::uint64_t(std::uint32_t(std::int32_t(x))) << 32 | std::uint32_t(std::int32_t(z));
}

std::vector<float> measure(const GroundSource &ground, std::uint64_t key) {
	const double left = double(std::int32_t(key >> 32)) * ShoreMap::kTile, top = double(std::int32_t(key & 0xffffffffu)) * ShoreMap::kTile;
	constexpr int kSide = kAcross + 2 * kAround;
	// The ground's own corners, all at once.
	static_assert(ShoreMap::kStep == double(kGroundCell));
	const double from_x = left - ShoreMap::kMargin, from_z = top - ShoreMap::kMargin;
	std::vector<float> heights(std::size_t(kSide) * kSide);
	ground.heights(std::int64_t(from_x), std::int64_t(from_z), kSide, heights.data());
	const auto height_at = [&](double x, double z) { return heights[std::size_t(std::lround((z - from_z) / ShoreMap::kStep)) * kSide + std::size_t(std::lround((x - from_x) / ShoreMap::kStep))]; };
	const std::vector<ShorePoint> points = measure_shore(height_at, left + ShoreMap::kTile * 0.5, top + ShoreMap::kTile * 0.5, ShoreMap::kStep, kSide);
	std::vector<float> out(std::size_t(kAcross) * kAcross);
	for (int j = 0; j < kAcross; ++j) {
		for (int i = 0; i < kAcross; ++i) {
			out[std::size_t(j) * kAcross + i] = points[std::size_t(j + kAround) * kSide + i + kAround].out;
		}
	}
	return out;
}
} // namespace

ShoreMap::~ShoreMap() {
	if (m_job.valid()) {
		m_job.wait();
	}
}

void ShoreMap::collect() {
	const auto found = m_tiles.find(m_measuring);
	std::vector<float> out = m_job.get();
	if (found != m_tiles.end()) {
		found->second.out = std::move(out);
		found->second.ready = true;
	}
}

void ShoreMap::finish() {
	while (m_job.valid()) {
		m_job.wait();
		collect();
	}
}

bool ShoreMap::at(double x, double z, Shore &out) {
	const double tx = std::floor(x / kTile), tz = std::floor(z / kTile);
	const std::uint64_t key = key_of(std::int64_t(tx), std::int64_t(tz));
	if (m_job.valid() && m_job.wait_for(std::chrono::seconds(0)) == std::future_status::ready) {
		collect();
	}
	Tile &tile = m_tiles[key];
	tile.asked = ++m_clock;
	if (!tile.ready) {
		if (!m_job.valid()) {
			m_measuring = key;
			m_job = std::async(std::launch::async, [ground = m_ground, key] { return measure(*ground, key); });
		}
		if (m_tiles.size() > kMost) { // the one not asked about for longest goes
			const auto oldest = std::min_element(m_tiles.begin(), m_tiles.end(), [](const auto &a, const auto &b) { return a.second.asked < b.second.asked; });
			m_tiles.erase(oldest);
		}
		return false;
	}
	const double px = (x - tx * kTile) / kStep, pz = (z - tz * kTile) / kStep;
	const int i = std::clamp(int(px), 0, kAcross - 2), j = std::clamp(int(pz), 0, kAcross - 2);
	const double fx = px - i, fz = pz - j;
	const double a = tile.out[std::size_t(j) * kAcross + i], b = tile.out[std::size_t(j) * kAcross + i + 1];
	const double c = tile.out[std::size_t(j + 1) * kAcross + i], d = tile.out[std::size_t(j + 1) * kAcross + i + 1];
	out.out = (a * (1.0 - fx) + b * fx) * (1.0 - fz) + (c * (1.0 - fx) + d * fx) * fz;
	const double way_x = a - b + c - d, way_z = a - c + b - d; // down the distance
	const double length = std::hypot(way_x, way_z);
	out.way_x = length > 1e-6 ? way_x / length : 0.0;
	out.way_z = length > 1e-6 ? way_z / length : 0.0;
	return true;
}

} // namespace unp::physics
