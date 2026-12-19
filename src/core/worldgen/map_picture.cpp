#include "core/worldgen/map_picture.h"

#include "core/worldgen/field.h"
#include "core/worldgen/parallel.h"

#include <algorithm>
#include <cmath>
#include <mutex>

namespace unp::worldgen {

MapPicture::MapPicture(int resolution, int width) :
		m_resolution(resolution), m_width(width), m_height(width / 2), m_blocks((resolution + SphereGrid::kBlock - 1) / SphereGrid::kBlock), m_tiles(width / kTile) {
	m_square.resize(std::size_t(resolution) * resolution * 4, 255);
	std::size_t size = 0;
	for (int w = m_width, h = m_height;; w = std::max(1, w / 2), h = std::max(1, h / 2)) {
		m_levels.push_back(size);
		size += std::size_t(w) * h * 4;
		if (w == 1 && h == 1) {
			break;
		}
	}
	m_pixels.resize(size, 255);
	m_table = table(resolution, width);
	m_grid = SphereGrid::get(resolution);
}

std::shared_ptr<const MapPicture::Table> MapPicture::table(int resolution, int width) {
	static std::mutex mutex;
	static std::shared_ptr<const Table> last;
	const std::lock_guard<std::mutex> lock(mutex);
	if (last && last->resolution == resolution && last->width == width) {
		return last;
	}
	const int height = width / 2;
	const int tiles = width / kTile;
	const int blocks = (resolution + SphereGrid::kBlock - 1) / SphereGrid::kBlock;
	auto made = std::make_shared<Table>();
	made->resolution = resolution;
	made->width = width;
	made->from.resize(std::size_t(width) * height * 2);
	made->needs.resize(std::size_t(tiles) * (height / kTile));
	parallel_rows(height, [&](int begin, int end) {
		for (int y = begin; y < end; ++y) {
			for (int x = 0; x < width; ++x) {
				double u, v;
				net_position(direction_of(90.0 - (y + 0.5) * 180.0 / height, (x + 0.5) * 360.0 / width - 180.0), u, v);
				float *at = &made->from[(std::size_t(y) * width + x) * 2];
				at[0] = float((u + 0.5) * resolution - 0.5);
				at[1] = float((v + 0.5) * resolution - 0.5);
			}
		}
	});
	parallel_rows(int(made->needs.size()), [&](int begin, int end) {
		for (int t = begin; t < end; ++t) {
			std::vector<std::uint16_t> &needs = made->needs[t];
			for (int y = t / tiles * kTile; y < (t / tiles + 1) * kTile; ++y) {
				for (int x = t % tiles * kTile; x < (t % tiles + 1) * kTile; ++x) {
					const float *at = &made->from[(std::size_t(y) * width + x) * 2];
					for (int corner = 0; corner < 4; ++corner) {
						const std::size_t i = wrapped_index(int(std::floor(at[0])) + (corner & 1), int(std::floor(at[1])) + (corner >> 1), resolution);
						const std::uint16_t block = std::uint16_t(int(i / resolution) / SphereGrid::kBlock * blocks + int(i % resolution) / SphereGrid::kBlock);
						if (std::find(needs.begin(), needs.end(), block) == needs.end()) {
							needs.push_back(block);
						}
					}
				}
			}
		}
	});
	last = made;
	return last;
}

void MapPicture::draw(const WorldMap &map) {
	draw(map, std::vector<std::uint8_t>(std::size_t(m_blocks) * m_blocks, 1), {});
}

void MapPicture::draw(const WorldMap &map, const std::vector<std::uint8_t> &blocks, const std::vector<std::uint8_t> &fresh) {
	if (map.resolution() != m_resolution || blocks.size() != std::size_t(m_blocks) * m_blocks) {
		return;
	}
	// The shading of a pixel looks at those beside it.
	std::vector<std::uint8_t> wider = blocks;
	for (int b = 0; b < int(blocks.size()); ++b) {
		if (blocks[b]) {
			wider[b % m_blocks > 0 ? b - 1 : b] = wider[b % m_blocks < m_blocks - 1 ? b + 1 : b] = 1;
			wider[b >= m_blocks ? b - m_blocks : b] = wider[b + m_blocks < int(blocks.size()) ? b + m_blocks : b] = 1;
		}
	}
	std::vector<int> work;
	for (int b = 0; b < int(wider.size()); ++b) {
		if (wider[b]) {
			work.push_back(b);
		}
	}
	const auto in_parallel = [&work](const auto &fn) {
		parallel_rows(int(work.size()), [&](int begin, int end) {
			for (int k = begin; k < end; ++k) {
				fn(work[k]);
			}
		});
	};
	in_parallel([&](int b) {
		const int x0 = b % m_blocks * SphereGrid::kBlock;
		const int y0 = b / m_blocks * SphereGrid::kBlock;
		const int x1 = std::min(x0 + SphereGrid::kBlock, m_resolution);
		const int y1 = std::min(y0 + SphereGrid::kBlock, m_resolution);
		map.color_part(x0, y0, x1, y1, m_square.data());
		if (fresh.empty()) {
			return;
		}
		static constexpr std::uint8_t kDrawn[int(Feature::Count)][3] = { {}, { 52, 128, 196 }, { 52, 128, 196 }, { 128, 48, 34 }, { 150, 146, 128 } };
		for (int y = y0; y < y1; ++y) {
			for (int x = x0; x < x1; ++x) {
				const std::size_t i = std::size_t(y) * m_resolution + x;
				if (fresh[i] && map.feature(i) != Feature::None) {
					std::copy_n(kDrawn[map.features()[i]], 3, &m_square[i * 4]);
				}
			}
		}
	});
	work.clear();
	const std::vector<std::vector<std::uint16_t>> &needs = m_table->needs;
	for (int t = 0; t < int(needs.size()); ++t) {
		if (std::any_of(needs[t].begin(), needs[t].end(), [&](std::uint16_t b) { return wider[b] != 0; })) {
			work.push_back(t);
		}
	}
	in_parallel([&](int t) { draw_tile(t); });
	// The smallest mipmaps, where a tile is less than a pixel.
	int w = m_width / kTile;
	int h = m_height / kTile;
	for (std::size_t level = 6; level < m_levels.size(); ++level) { // 2^5 = kTile
		const std::uint8_t *from = &m_pixels[m_levels[level - 1]];
		std::uint8_t *to = &m_pixels[m_levels[level]];
		const int nw = std::max(1, w / 2);
		const int nh = std::max(1, h / 2);
		for (int y = 0; y < nh; ++y) {
			for (int x = 0; x < nw; ++x) {
				const int x1 = std::min(2 * x + 1, w - 1);
				const int y1 = std::min(2 * y + 1, h - 1);
				for (int c = 0; c < 4; ++c) {
					to[(y * nw + x) * 4 + c] = std::uint8_t((from[(2 * y * w + 2 * x) * 4 + c] + from[(2 * y * w + x1) * 4 + c] + from[(y1 * w + 2 * x) * 4 + c] + from[(y1 * w + x1) * 4 + c] + 2) / 4);
				}
			}
		}
		w = nw;
		h = nh;
	}
}

// One tile and its part of every mipmap down to a single pixel.
void MapPicture::draw_tile(int tile) {
	const int left = tile % m_tiles * kTile;
	const int top = tile / m_tiles * kTile;
	const std::vector<float> &from_place = m_table->from;
	for (int y = top; y < top + kTile; ++y) {
		for (int x = left; x < left + kTile; ++x) {
			const std::size_t i = std::size_t(y) * m_width + x;
			const int x0 = int(std::floor(from_place[i * 2]));
			const int y0 = int(std::floor(from_place[i * 2 + 1]));
			const float tx = from_place[i * 2] - float(x0);
			const float ty = from_place[i * 2 + 1] - float(y0);
			const std::uint8_t *corner[4];
			for (int k = 0; k < 4; ++k) {
				corner[k] = &m_square[wrapped_index(x0 + (k & 1), y0 + (k >> 1), m_resolution) * 4];
			}
			for (int c = 0; c < 4; ++c) {
				const float a = corner[0][c] + (corner[1][c] - corner[0][c]) * tx;
				const float b = corner[2][c] + (corner[3][c] - corner[2][c]) * tx;
				m_pixels[i * 4 + c] = std::uint8_t(a + (b - a) * ty + 0.5f);
			}
		}
	}
	for (int level = 1, side = kTile / 2; side >= 1; ++level, side /= 2) {
		const int wide = m_width >> level;
		const std::uint8_t *from = &m_pixels[m_levels[level - 1]];
		std::uint8_t *to = &m_pixels[m_levels[level]];
		for (int y = top >> level; y < (top >> level) + side; ++y) {
			for (int x = left >> level; x < (left >> level) + side; ++x) {
				const std::uint8_t *a = &from[(std::size_t(2 * y) * (2 * wide) + 2 * x) * 4];
				const std::uint8_t *b = a + std::size_t(2 * wide) * 4;
				for (int c = 0; c < 4; ++c) {
					to[(std::size_t(y) * wide + x) * 4 + c] = std::uint8_t((a[c] + a[c + 4] + b[c] + b[c + 4] + 2) / 4);
				}
			}
		}
	}
}

} // namespace unp::worldgen
