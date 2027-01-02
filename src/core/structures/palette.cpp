#include "core/structures/palette.h"

#include <algorithm>

namespace unp::structures {

namespace {
struct Style {
	std::uint32_t walls[kWalls];
	std::uint32_t secondary, trim, roof, accent;
};
constexpr Style kStyles[kBuilders] = {
	{ { 0xD3CCBD, 0xB7BCC0, 0xA9604C, 0xC9B894 }, 0x7D5548, 0x2F4D7A, 0x434A55, 0x2F4D7A }, // Hallstrand
	{ { 0xE4DCC2, 0xA9B795, 0xC8A566, 0x8C3F33 }, 0x98604A, 0x35424A, 0x5D676E, 0x35683F }, // Meridian
	{ { 0xD1B778, 0xBDB5A6, 0xC9A58C, 0xA89A80 }, 0x7C7468, 0xE3DCCB, 0x6D4238, 0x8F3A32 }, // Vostrel
	{ { 0xECE5D6, 0xD9D3C6, 0x8A6A4D, 0xB9C4BD }, 0x5B4232, 0x4A3527, 0x1F4A55, 0xC9973A }, // Aokai
	{ { 0xD8D0BC, 0xC4B79C, 0xAFA48F, 0xB98F6C }, 0x7E6A58, 0x4B4A45, 0x6A5A50, 0x6B6F73 },
	{ { 0xDAD6CC, 0xB3B9AE, 0xC3A98A, 0x9C8B78 }, 0x6F655B, 0x54504A, 0x585F63, 0x7A6748 },
	{ { 0xCDC3AE, 0xD9C7A2, 0xA7ADA6, 0xA5745C }, 0x80604E, 0x3F474C, 0x704C41, 0x50676B },
};
// The game's daylight is blue and brings colours out strongly: towns of the 1940s need them faded and warm.
std::uint32_t faded(std::uint32_t color, float by) {
	const float r = float(color >> 16 & 255u), g = float(color >> 8 & 255u), b = float(color & 255u);
	const float grey = 0.3f * r + 0.59f * g + 0.11f * b;
	const auto to = [&](float v, float warm) { return std::uint32_t(std::clamp((v + (grey - v) * by) * warm + 0.5f, 0.0f, 255.0f)); };
	return to(r, 1.03f) << 16 | to(g, 0.985f) << 8 | to(b, 0.9f);
}
constexpr Style kDesert = { { 0xC9875A, 0xC27A52, 0xD39A6C, 0xB96F4B }, 0xA8643F, 0, 0xB9774F, 0 };
constexpr Style kRainforest = { { 0x8A6F4F, 0x7C6A50, 0x94805C, 0x6F6248 }, 0x5A4A37, 0, 0x7D8078, 0 };
} // namespace

std::uint32_t palette_color(int row, Slot slot) {
	const Style &nation = kStyles[row / (int(Region::Count) * kWalls)];
	const Region region = Region(row / kWalls % int(Region::Count));
	const Style &land = region == Region::Desert ? kDesert : region == Region::Rainforest ? kRainforest : nation;
	switch (slot) {
		case Slot::Primary: return land.walls[row % kWalls];
		case Slot::Secondary: return land.secondary;
		case Slot::Roof: return land.roof;
		case Slot::Trim: return nation.trim;
		case Slot::Accent: return nation.accent;
		case Slot::Glass: return 0x4A6472;
		case Slot::Metal: return 0x6F7980;
		case Slot::Concrete: return 0x8F8D86;
		case Slot::Dark: return 0x2C2B2D;
		case Slot::Wood: return 0x7A5A3C;
		case Slot::Earth: return region == Region::Desert ? 0xB98442 : region == Region::Rainforest ? 0x64492F : 0x7A6440;
		case Slot::Lamp: return 0xE9C46A;
		case Slot::Canvas: return 0x7C7A58;
		case Slot::Sign: return 0xE6DFCB;
		default: return 0xFF00FF;
	}
}

std::vector<std::uint8_t> palette_rgba() {
	std::vector<std::uint8_t> out;
	for (int row = 0; row < kPaletteRows; ++row) {
		for (int slot = 0; slot < int(Slot::Count); ++slot) {
			const Slot what = Slot(slot);
			const std::uint32_t c = faded(palette_color(row, what), what == Slot::Accent ? 0.25f : what == Slot::Trim || what == Slot::Glass ? 0.55f : 0.35f);
			out.insert(out.end(), { std::uint8_t(c >> 16), std::uint8_t(c >> 8), std::uint8_t(c), 255 });
		}
	}
	return out;
}

} // namespace unp::structures
