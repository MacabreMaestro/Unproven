#pragma once
// The map as people know it (longitude across, latitude down, north on top), for showing it while
// it is painted: only what changed is drawn again, so a brush stroke costs next to nothing.

#include "core/worldgen/field.h"
#include "core/worldgen/world_map.h"

#include <cstdint>
#include <memory>
#include <vector>

namespace unp::worldgen {

class MapPicture {
public:
	// `width` pixels across (a power of two, at least 64), half as many down.
	MapPicture(int resolution, int width);

	int width() const { return m_width; }
	int resolution() const { return m_resolution; }
	void draw(const WorldMap &map);
	// Only where `blocks` (one for each block of SphereGrid, row by row) is not 0. `fresh` pixels
	// show what was drawn there by hand (WorldMap::features); may be empty.
	void draw(const WorldMap &map, const std::vector<std::uint8_t> &blocks, const std::vector<std::uint8_t> &fresh);
	// RGBA8 and all its mipmaps, one after the other.
	const std::vector<std::uint8_t> &pixels() const { return m_pixels; }

private:
	static constexpr int kTile = 32;
	// Takes a while to work out, so all pictures of a size share it.
	struct Table {
		int resolution, width;
		std::vector<float> from;                        // for every pixel, its place on the map's square, in its pixels
		std::vector<std::vector<std::uint16_t>> needs;  // for every tile, the blocks it shows
	};
	static std::shared_ptr<const Table> table(int resolution, int width);
	void draw_tile(int tile);

	int m_resolution, m_width, m_height, m_blocks, m_tiles;   // of blocks and tiles: per row
	std::shared_ptr<const Table> m_table;
	std::shared_ptr<const SphereGrid> m_grid; // kept, or every block would make it anew
	std::vector<std::size_t> m_levels;        // where each mipmap starts
	std::vector<std::uint8_t> m_square;       // the map's own pixels, coloured
	std::vector<std::uint8_t> m_pixels;
};

} // namespace unp::worldgen
