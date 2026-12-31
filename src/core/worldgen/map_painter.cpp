#include "core/worldgen/map_painter.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <cmath>
#include <utility>

namespace unp::worldgen {

namespace {

constexpr float kSmoothRadius = 0.008f; // Smooth brush, map widths
constexpr float kFillet = 0.12f;        // rounds the corners where painted coasts meet (shape units)

} // namespace

void MapPainter::reset() {
	*this = MapPainter();
}

const ReliefNoise &MapPainter::noise_for(const WorldMap &map) {
	if (!m_noise) {
		m_noise = std::make_unique<ReliefNoise>(map.settings());
	}
	return *m_noise;
}

void MapPainter::prepare(const WorldMap &map) {
	if (!map.empty()) {
		m_grid = SphereGrid::get(map.resolution());
		noise_for(map);
	}
}

// Marks the block of a pixel as changed.
void MapPainter::touch(const WorldMap &map, std::size_t pixel) {
	const int blocks = (map.resolution() + SphereGrid::kBlock - 1) / SphereGrid::kBlock;
	if (m_changed.empty()) {
		m_changed.assign(std::size_t(blocks) * blocks, 0);
		m_stale = m_changed;
	}
	const std::size_t b = pixel / map.resolution() / SphereGrid::kBlock * blocks + pixel % map.resolution() / SphereGrid::kBlock;
	m_changed[b] = m_stale[b] = 1;
}

std::vector<std::uint8_t> MapPainter::take_changed() {
	std::vector<std::uint8_t> out = m_changed;
	std::fill(m_changed.begin(), m_changed.end(), std::uint8_t(0));
	return out;
}

void MapPainter::settle() {
	if (m_fresh.empty()) {
		return;
	}
	const std::size_t res = std::size_t(std::sqrt(double(m_fresh.size())) + 0.5);
	const std::size_t blocks = (res + SphereGrid::kBlock - 1) / SphereGrid::kBlock;
	for (std::size_t i = 0; i < m_fresh.size(); ++i) {
		if (m_fresh[i]) {
			m_changed[i / res / SphereGrid::kBlock * blocks + i % res / SphereGrid::kBlock] = 1;
		}
	}
	m_fresh.clear();
}

// Rivers, lakes and Bare (volcanoes: place_volcano()).
void MapPainter::put_feature(WorldMap &map, std::size_t i) {
	const Feature what = Feature(int(Feature::River) + int(m_brush) - int(Brush::River));
	if (map.feature(i) == what || (what != Feature::Bare && map.shape()[i] <= 0.0f)) {
		return;
	}
	map.features()[i] = std::uint8_t(what);
	m_fresh[i] = 1;
}

// One volcano a click: on the highest mountain within the brush, a crater the size of the brush
// (at most a mountain's width). Nowhere if there is no mountain there.
void MapPainter::place_volcano(WorldMap &map, const SphereGrid::Dir &centre, float radius) {
	const int res = map.resolution();
	std::int64_t best = -1;
	float best_height = 0.0f;
	std::vector<int> hit;
	for (int b = 0; b < int(m_grid->block.size()); ++b) {
		if (angle_between(m_grid->block[std::size_t(b)].centre, centre) <= m_grid->block[std::size_t(b)].radius + radius) {
			hit.push_back(b);
		}
	}
	for (const int b : hit) {
		const int x0 = b % m_grid->blocks * SphereGrid::kBlock;
		const int y0 = b / m_grid->blocks * SphereGrid::kBlock;
		for (int y = y0; y < std::min(y0 + SphereGrid::kBlock, res); ++y) {
			for (int x = x0; x < std::min(x0 + SphereGrid::kBlock, res); ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				if (map.shape()[i] > 0.0f && map.mountain(i) && angle_between(m_grid->at(x, y), centre) <= radius &&
						(best < 0 || map.elevation()[i] > best_height)) {
					best = std::int64_t(i);
					best_height = map.elevation()[i];
				}
			}
		}
	}
	if (best < 0) {
		return;
	}
	m_volcano_placed = true;
	const SphereGrid::Dir peak = m_grid->directions[std::size_t(best)];
	const float size = std::clamp(radius * 0.5f, 0.0f, 0.02f); // radians
	for (const int b : hit) {
		const int x0 = b % m_grid->blocks * SphereGrid::kBlock;
		const int y0 = b / m_grid->blocks * SphereGrid::kBlock;
		m_changed[std::size_t(b)] = 1;
		for (int y = y0; y < std::min(y0 + SphereGrid::kBlock, res); ++y) {
			for (int x = x0; x < std::min(x0 + SphereGrid::kBlock, res); ++x) {
				const std::size_t i = std::size_t(y) * res + x;
				if ((std::int64_t(i) == best || angle_between(m_grid->at(x, y), peak) <= size) && map.shape()[i] > 0.0f &&
						map.feature(i) != Feature::Volcano) {
					map.features()[i] = std::uint8_t(Feature::Volcano);
					m_fresh[i] = 1;
				}
			}
		}
	}
}

// A river is drawn pixel by pixel, without gaps from the last place.
void MapPainter::draw_line(WorldMap &map, const Vec3d &to) {
	const int res = map.resolution();
	double u, v;
	net_position(to, u, v);
	const std::int64_t x1 = std::clamp(std::int64_t((u + 0.5) * res), std::int64_t(0), std::int64_t(res - 1));
	const std::int64_t y1 = std::clamp(std::int64_t((v + 0.5) * res), std::int64_t(0), std::int64_t(res - 1));
	std::int64_t steps = m_line_x < 0 ? 0 : std::max(std::abs(x1 - m_line_x), std::abs(y1 - m_line_y));
	if (steps > res / 8) { // round the edge of the map
		steps = 0;
	}
	for (std::int64_t k = steps == 0 ? 0 : 1; k <= steps; ++k) {
		const double t = steps == 0 ? 1.0 : double(k) / double(steps);
		const std::int64_t x = steps == 0 ? x1 : std::int64_t(std::lround(double(m_line_x) + double(x1 - m_line_x) * t));
		const std::int64_t y = steps == 0 ? y1 : std::int64_t(std::lround(double(m_line_y) + double(y1 - m_line_y) * t));
		put_feature(map, std::size_t(y) * res + std::size_t(x));
		touch(map, std::size_t(y) * res + std::size_t(x));
	}
	m_line_x = x1;
	m_line_y = y1;
}

void MapPainter::begin_stroke(WorldMap &map, Brush brush) {
	if (map.empty()) {
		return;
	}
	if (m_painting) {
		end_stroke(map);
	}
	m_painting = true;
	m_grid = SphereGrid::get(map.resolution());
	m_brush = brush;
	m_edge_seed = Rng(map.settings().seed ^ 0x3C6EF372FE94F82Aull).next_u32();
	m_before = { map.shape(), map.arctic(), map.desert(), map.rugged(), map.rainforest(), map.features(), map.nation() };
	m_line_x = m_line_y = -1;
	m_volcano_placed = false;
	if (((brush >= Brush::River && brush != Brush::Nation) || brush == Brush::Land || brush == Brush::Ocean) && m_fresh.empty()) {
		m_fresh.assign(map.pixel_count(), 0);
	}
	touch(map, 0); // makes the lists
	// Land and ocean track a signed distance instead of a 0..1 amount.
	m_mask.assign(map.pixel_count(), brush == Brush::Land || brush == Brush::Ocean ? -1.0f : 0.0f);
	if (brush == Brush::Smooth) {
		const int res = map.resolution();
		m_target = { blurred(m_before.shape, res, kSmoothRadius), blurred(m_before.arctic, res, kSmoothRadius),
			blurred(m_before.desert, res, kSmoothRadius), blurred(m_before.rugged, res, kSmoothRadius), blurred(m_before.rainforest, res, kSmoothRadius) };
	}
}

void MapPainter::dab(WorldMap &map, const Vec3d &at, float radius, float strength) {
	if (!m_painting || !(radius > 0.0f)) {
		return;
	}
	if (m_brush == Brush::River) {
		draw_line(map, at);
		return;
	}
	const int res = map.resolution();
	const bool coast = m_brush == Brush::Land || m_brush == Brush::Ocean;
	const float reach = coast ? radius * 1.5f : radius;
	const SphereGrid::Dir centre = to_dir(at.normalized());
	if (m_brush == Brush::Volcano) {
		if (!m_volcano_placed) {
			place_volcano(map, centre, radius);
		}
		return;
	}
	constexpr float kWidthsPerRadian = 0.28f; // of the map, on average
	const float fillet = std::min(kFillet, 0.5f * radius * kWidthsPerRadian / WorldMap::kShapeRange);
	strength = std::clamp(strength, 0.0f, 1.0f);
	std::vector<int> hit;
	for (int b = 0; b < int(m_grid->block.size()); ++b) {
		if (angle_between(m_grid->block[std::size_t(b)].centre, centre) <= m_grid->block[std::size_t(b)].radius + reach) {
			hit.push_back(b);
		}
	}
	parallel_rows(int(hit.size()), [&](int begin, int end) {
		for (int k = begin; k < end; ++k) {
			const int x0 = hit[std::size_t(k)] % m_grid->blocks * SphereGrid::kBlock;
			const int y0 = hit[std::size_t(k)] / m_grid->blocks * SphereGrid::kBlock;
			m_changed[std::size_t(hit[std::size_t(k)])] = m_stale[std::size_t(hit[std::size_t(k)])] = 1;
			for (int y = y0; y < std::min(y0 + SphereGrid::kBlock, res); ++y) {
				for (int x = x0; x < std::min(x0 + SphereGrid::kBlock, res); ++x) {
					const float d = angle_between(m_grid->at(x, y), centre);
					if (d <= reach) {
						apply(map, std::size_t(y) * res + x, d, radius, strength, fillet, coast, kWidthsPerRadian);
					}
				}
			}
		}
	});
}

void MapPainter::apply(WorldMap &map, std::size_t i, float d, float radius, float strength, float fillet, bool coast, float widths) {
	if (coast) {
		// A slow wobble, so the rim is smooth but not a perfect circle.
		const SphereGrid::Dir &p = m_grid->directions[i];
		const float rough = gradient_fbm3(m_edge_seed, p.x * 4.0f, p.y * 4.0f, p.z * 4.0f, 2) * std::min(radius * 0.35f, 0.07f);
		const float amount = std::clamp((radius - d + rough) * widths / WorldMap::kShapeRange, -1.0f, 1.0f); // > 0 inside
		if (amount > m_mask[i]) {
			m_mask[i] = amount;
			map.shape()[i] = std::clamp(m_brush == Brush::Land ? smooth_max(m_before.shape[i], amount, fillet)
					: smooth_min(m_before.shape[i], -amount, fillet), -1.0f, 1.0f);
			if (map.shape()[i] <= 0.0f) {
				map.nation()[i] = 0; // nobody owns the sea
			}
			// What was drawn here gives way to what is painted over it.
			if (amount > 0.0f && map.feature(i) != Feature::None && map.feature(i) != Feature::Bare) {
				map.features()[i] = std::uint8_t(Feature::None);
				m_fresh[i] = 1;
			}
		}
		return;
	}
	if (m_brush == Brush::Nation) {
		if (d <= radius && map.shape()[i] > 0.0f && m_nation < map.politics().nations.size()) {
			map.nation()[i] = m_nation;
		}
		return;
	}
	if (m_brush >= Brush::River) {
		put_feature(map, i);
		return;
	}
	const float amount = strength * (1.0f - smoothstep(0.15f, 1.0f, d / radius));
	if (amount <= m_mask[i]) {
		return;
	}
	m_mask[i] = amount;
	const auto blend = [amount](float from, float to) { return from + (to - from) * amount; };
	const auto biome = [&](float arctic, float desert, float rainforest) {
		map.arctic()[i] = blend(m_before.arctic[i], arctic);
		map.desert()[i] = blend(m_before.desert[i], desert);
		map.rainforest()[i] = blend(m_before.rainforest[i], rainforest);
	};
	switch (m_brush) {
		case Brush::Plains: map.rugged()[i] = blend(m_before.rugged[i], 0.03f); break;
		case Brush::Hills: map.rugged()[i] = blend(m_before.rugged[i], 0.4f); break;
		case Brush::Mountains: map.rugged()[i] = blend(m_before.rugged[i], 1.0f); break;
		case Brush::Grassland: biome(0.0f, 0.0f, 0.0f); break;
		case Brush::Desert: biome(0.0f, 1.0f, 0.0f); break;
		case Brush::Arctic: biome(1.0f, 0.0f, 0.0f); break;
		case Brush::Rainforest: biome(0.0f, 0.0f, 1.0f); break;
		case Brush::Smooth:
			map.shape()[i] = blend(m_before.shape[i], m_target.shape[i]);
			map.rugged()[i] = blend(m_before.rugged[i], m_target.rugged[i]);
			biome(m_target.arctic[i], m_target.desert[i], m_target.rainforest[i]);
			break;
		default: break;
	}
}

void MapPainter::refresh(WorldMap &map) {
	if (map.empty() || m_stale.empty()) {
		return;
	}
	const ReliefNoise &noise = noise_for(map);
	const int blocks = (map.resolution() + SphereGrid::kBlock - 1) / SphereGrid::kBlock;
	// Mountains make those around them higher too, so the blocks near a changed one follow.
	// (While land or sea is drawn only what is under the brush: the end of the stroke does the rest.)
	const bool lifts = !m_painting || m_brush == Brush::Mountains || m_brush == Brush::Hills || m_brush == Brush::Plains || m_brush == Brush::Smooth;
	const int reach = lifts ? (range_reach(map) + SphereGrid::kBlock - 1) / SphereGrid::kBlock : 0;
	std::vector<std::uint8_t> follow(m_stale.size(), 0);
	for (int b = 0; b < int(m_stale.size()); ++b) {
		if (!m_stale[std::size_t(b)]) {
			continue;
		}
		m_stale[std::size_t(b)] = 0;
		for (int dy = -reach; dy <= reach; ++dy) {
			for (int dx = -reach; dx <= reach; ++dx) {
				std::int64_t x = std::int64_t(b % blocks + dx) * SphereGrid::kBlock + SphereGrid::kBlock / 2;
				std::int64_t y = std::int64_t(b / blocks + dy) * SphereGrid::kBlock + SphereGrid::kBlock / 2;
				wrap_cell(x, y, map.resolution());
				follow[std::size_t(y / SphereGrid::kBlock) * blocks + std::size_t(x / SphereGrid::kBlock)] = 1;
			}
		}
	}
	std::vector<int> work;
	for (int b = 0; b < int(follow.size()); ++b) {
		if (follow[std::size_t(b)]) {
			work.push_back(b);
			m_changed[std::size_t(b)] = 1;
		}
	}
	parallel_rows(int(work.size()), [&](int begin, int end) {
		for (int k = begin; k < end; ++k) {
			const int x = work[std::size_t(k)] % blocks * SphereGrid::kBlock;
			const int y = work[std::size_t(k)] / blocks * SphereGrid::kBlock;
			derive_part(map, noise, x, y, std::min(x + SphereGrid::kBlock, map.resolution()), std::min(y + SphereGrid::kBlock, map.resolution()));
		}
	});
}

bool MapPainter::end_stroke(WorldMap &map) {
	if (!m_painting) {
		return false;
	}
	m_painting = false;
	if (m_brush == Brush::Land || m_brush == Brush::Ocean || m_brush == Brush::Smooth) {
		commit_layers(map, noise_for(map));
	} else if (m_brush < Brush::River) {
		map.quantize(); // the coast stays where it is
		refresh(map);
	}

	// Keep the previous contents of the rectangle that changed.
	const int res = map.resolution();
	Step step;
	step.x0 = step.y0 = res;
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			if (map.shape()[i] != m_before.shape[i] || map.arctic()[i] != m_before.arctic[i] ||
					map.desert()[i] != m_before.desert[i] || map.rugged()[i] != m_before.rugged[i] || map.rainforest()[i] != m_before.rainforest[i] ||
					map.features()[i] != m_before.features[i] || map.nation()[i] != m_before.nation[i]) {
				touch(map, i);
				step.x0 = std::min(step.x0, x);
				step.y0 = std::min(step.y0, y);
				step.x1 = std::max(step.x1, x + 1);
				step.y1 = std::max(step.y1, y + 1);
			}
		}
	}
	const bool changed = step.x1 > step.x0;
	if (changed) {
		step.painted = map.painted();
		const auto cut = [&](const auto &from, auto &to) {
			for (int y = step.y0; y < step.y1; ++y) {
				const auto row = from.begin() + std::ptrdiff_t(y) * res;
				to.insert(to.end(), row + step.x0, row + step.x1);
			}
		};
		cut(m_before.shape, step.layers.shape);
		cut(m_before.arctic, step.layers.arctic);
		cut(m_before.desert, step.layers.desert);
		cut(m_before.rugged, step.layers.rugged);
		cut(m_before.rainforest, step.layers.rainforest);
		cut(m_before.features, step.layers.features);
		cut(m_before.nation, step.layers.nation);
		map.set_painted(true);
		m_undo.push_back(std::move(step));
		m_redo.clear();
		std::size_t floats = 0;
		for (const Step &s : m_undo) {
			floats += s.layers.shape.size() * 5;
		}
		while (m_undo.size() > 1 && (m_undo.size() > kMaxSteps || floats > kMaxStepFloats)) {
			floats -= m_undo.front().layers.shape.size() * 5;
			m_undo.erase(m_undo.begin());
		}
	}
	m_before = {};
	m_target = {};
	return changed;
}

void MapPainter::swap_step(WorldMap &map, Step &step) {
	const int res = map.resolution();
	const int width = step.x1 - step.x0;
	const auto swap_layer = [&](auto &layer, auto &saved) {
		for (int y = step.y0; y < step.y1; ++y) {
			const auto row = layer.begin() + std::ptrdiff_t(y) * res + step.x0;
			std::swap_ranges(row, row + width, saved.begin() + std::ptrdiff_t(y - step.y0) * width);
		}
	};
	swap_layer(map.shape(), step.layers.shape);
	swap_layer(map.arctic(), step.layers.arctic);
	swap_layer(map.desert(), step.layers.desert);
	swap_layer(map.rugged(), step.layers.rugged);
	swap_layer(map.rainforest(), step.layers.rainforest);
	swap_layer(map.nation(), step.layers.nation);
	const std::vector<std::uint8_t> drawn = map.features();
	swap_layer(map.features(), step.layers.features);
	for (int y = step.y0; y < step.y1; ++y) {
		for (int x = step.x0; x < step.x1; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			touch(map, i);
			if (map.features()[i] != drawn[i]) {
				m_fresh.resize(map.pixel_count(), 0);
				m_fresh[i] = 1;
			}
		}
	}
	const bool painted = map.painted();
	map.set_painted(step.painted);
	step.painted = painted;
	refresh(map);
}

bool MapPainter::move_step(WorldMap &map, std::vector<Step> &from, std::vector<Step> &to) {
	if (m_painting || from.empty()) {
		return false;
	}
	swap_step(map, from.back());
	to.push_back(std::move(from.back()));
	from.pop_back();
	return true;
}

bool MapPainter::undo(WorldMap &map) {
	return move_step(map, m_undo, m_redo);
}

bool MapPainter::redo(WorldMap &map) {
	return move_step(map, m_redo, m_undo);
}

} // namespace unp::worldgen
