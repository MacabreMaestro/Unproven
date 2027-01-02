#pragma once
// The colours of everything that is built. The region decides the walls, the nation that built it the
// rest; doors, awnings, signs and flags show who holds the place now. One small picture holds them all
// (palette_rgba()): a row for each combination, a column for each Slot.

#include "core/structures/structure_kit.h"

#include <cstdint>
#include <vector>

namespace unp::structures {

enum class Region : std::uint8_t { Temperate, Desert, Rainforest, Count };
constexpr int kBuilders = 7;  // the four great powers in their order (kGreatPowers), then three plain styles
constexpr int kWalls = 4;     // wall colours of each
constexpr int kPaletteRows = kBuilders * int(Region::Count) * kWalls;

// `nation`: its place in the map's list; `great`: index in kGreatPowers or -1.
inline int builder_of(int nation, int great) { return great >= 0 ? great : 4 + nation % 3; }
inline int palette_row(int builder, Region region, int wall) { return (builder * int(Region::Count) + int(region)) * kWalls + wall; }

std::uint32_t palette_color(int row, Slot slot); // 0xRRGGBB
std::vector<std::uint8_t> palette_rgba();        // int(Slot::Count) wide, kPaletteRows high

} // namespace unp::structures
