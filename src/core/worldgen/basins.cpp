#include "core/worldgen/basins.h"

#include "core/worldgen/field.h"
#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

Basins::Basins(const WorldMap &map, const Height &ground) : m_resolution(map.resolution()), m_size(map.side()) {
	m_seed = Rng(map.settings().seed ^ 0x6C616B6573ull).next_u32();
	const int res = m_resolution;
	const double pixel = m_size / res;
	m_shore = net_cells(m_size / (3.0 * pixel));
	const std::vector<std::uint8_t> &drawn = map.features();
	const auto lake = [&](int x, int y) { return x >= 0 && y >= 0 && x < res && y < res && drawn[std::size_t(y) * res + x] == std::uint8_t(Feature::Lake); };
	if (std::find(drawn.begin(), drawn.end(), std::uint8_t(Feature::Lake)) == drawn.end()) {
		return;
	}
	m_which.assign(drawn.size(), 0);
	m_inside.assign(drawn.size(), 0);
	std::vector<std::size_t> area;
	std::vector<float> rim;
	for (std::size_t start = 0; start < drawn.size() && m_basins.size() < 65000; ++start) {
		if (m_which[start] != 0 || drawn[start] != std::uint8_t(Feature::Lake)) {
			continue;
		}
		const std::uint16_t number = std::uint16_t(m_basins.size() + 1);
		area.assign(1, start);
		m_which[start] = number;
		rim.clear();
		bool fits = true;
		for (std::size_t k = 0; k < area.size(); ++k) {
			const int x = int(area[k] % res);
			const int y = int(area[k] / res);
			fits = fits && x > 3 && y > 3 && x < res - 4 && y < res - 4; // not over the edge of the map
			for (const auto &step : { std::pair<int, int>{ 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) {
				const int nx = x + step.first;
				const int ny = y + step.second;
				if (nx < 0 || ny < 0 || nx >= res || ny >= res) {
					continue;
				}
				const std::size_t n = std::size_t(ny) * res + nx;
				if (lake(nx, ny)) {
					if (m_which[n] == 0) {
						m_which[n] = number;
						area.push_back(n);
					}
				} else {
					rim.push_back(ground((nx + 0.5) * pixel - 0.5 * m_size, (ny + 0.5) * pixel - 0.5 * m_size));
				}
			}
		}
		Basin basin{ 0.0f, 0.0f, 0.0f, start, res, res, -1, -1 };
		for (const std::size_t i : area) {
			basin.x0 = std::min(basin.x0, int(i % res));
			basin.x1 = std::max(basin.x1, int(i % res));
			basin.y0 = std::min(basin.y0, int(i / res));
			basin.y1 = std::max(basin.y1, int(i / res));
		}
		if (fits && !rim.empty()) {
			std::sort(rim.begin(), rim.end());
			const float radius = float(std::sqrt(double(area.size()) / 3.14159265) * pixel);
			basin.level = std::max(rim[rim.size() * 2 / 5], 9.0f);
			basin.hills = 90.0f + 0.002f * radius; // only real heights stay islands: the water fills what was drawn
			basin.depth = std::min(std::clamp(0.012f * radius, 5.0f, 60.0f), (basin.level - 2.0f) / 1.6f); // its floor above the sea
		}
		m_basins.push_back(basin);
	}
	// Soft edges: how much of the pixels around is drawn.
	std::vector<std::uint16_t> wider = m_which;
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			int sum = 0;
			std::uint16_t near = 0;
			for (int dy = -1; dy <= 1; ++dy) {
				for (int dx = -1; dx <= 1; ++dx) {
					if (lake(x + dx, y + dy)) {
						sum += (dx == 0 ? 2 : 1) * (dy == 0 ? 2 : 1);
						near = m_which[std::size_t(y + dy) * res + (x + dx)];
					}
				}
			}
			const std::size_t i = std::size_t(y) * res + x;
			m_inside[i] = std::uint8_t(sum * 255 / 16);
			wider[i] = wider[i] != 0 ? wider[i] : near;
		}
	}
	m_which = std::move(wider);
}

int Basins::look(double x, double z, float &in) const {
	const double px = (x / m_size + 0.5) * m_resolution - 0.5;
	const double pz = (z / m_size + 0.5) * m_resolution - 0.5;
	const int x0 = std::clamp(int(px), 0, m_resolution - 2);
	const int z0 = std::clamp(int(pz), 0, m_resolution - 2);
	const std::size_t i = std::size_t(z0) * m_resolution + x0;
	const std::size_t right = i + 1, below = i + m_resolution;
	const int which = int(std::max({ m_which[i], m_which[right], m_which[below], m_which[below + 1] })) - 1;
	if (which < 0 || m_basins[which].depth <= 0.0f) {
		return -1;
	}
	const float tx = std::clamp(float(px - x0), 0.0f, 1.0f);
	const float tz = std::clamp(float(pz - z0), 0.0f, 1.0f);
	const float a = float(m_inside[i]) + (float(m_inside[right]) - float(m_inside[i])) * tx;
	const float b = float(m_inside[below]) + (float(m_inside[below + 1]) - float(m_inside[below])) * tx;
	in = (a + (b - a) * tz) / 255.0f;
	if (in <= 0.0f) {
		return -1;
	}
	in += 0.2f * net_fbm(m_seed, x / m_size, z / m_size, m_shore, 3) * smoothstep(0.0f, 0.3f, in) * (1.0f - smoothstep(0.8f, 1.0f, in));
	return which;
}

float Basins::shape(double x, double z, float height) const {
	float in = 0.0f;
	const int which = m_basins.empty() ? -1 : look(x, z, in);
	if (which < 0) {
		return height;
	}
	const Basin &basin = m_basins[which];
	// A low bank all round holds the water where the land falls away; hills keep their shape.
	const float bank = basin.level + 1.4f;
	if (height < bank) {
		height += (bank - height) * smoothstep(0.1f, 0.3f, in);
	}
	const float low = 1.0f - smoothstep(basin.hills, 3.0f * basin.hills, height - basin.level);
	const float floor = basin.level - basin.depth * smoothstep(0.42f, 1.0f, in);
	return height + (std::min(floor, height) - height) * smoothstep(0.36f, 0.52f, in) * low;
}

float Basins::within(int which, double x, double z) const {
	float in = 0.0f;
	return look(x, z, in) == which ? smoothstep(0.22f, 0.38f, in) : 0.0f;
}

} // namespace unp::worldgen
