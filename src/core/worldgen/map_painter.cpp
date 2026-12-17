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
	m_before = { map.shape(), map.arctic(), map.desert(), map.rugged() };
	// Land and ocean track a signed distance instead of a 0..1 amount.
	m_mask.assign(map.pixel_count(), brush == Brush::Land || brush == Brush::Ocean ? -1.0f : 0.0f);
	if (brush == Brush::Smooth) {
		const int res = map.resolution();
		m_target = { blurred(m_before.shape, res, kSmoothRadius), blurred(m_before.arctic, res, kSmoothRadius),
			blurred(m_before.desert, res, kSmoothRadius), blurred(m_before.rugged, res, kSmoothRadius) };
	}
}

void MapPainter::dab(WorldMap &map, const Vec3d &at, float radius, float strength) {
	if (!m_painting || !(radius > 0.0f)) {
		return;
	}
	const int res = map.resolution();
	const bool coast = m_brush == Brush::Land || m_brush == Brush::Ocean;
	const float reach = coast ? radius * 1.5f : radius;
	const SphereGrid::Dir centre = to_dir(at.normalized());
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
		}
		return;
	}
	const float amount = strength * (1.0f - smoothstep(0.15f, 1.0f, d / radius));
	if (amount <= m_mask[i]) {
		return;
	}
	m_mask[i] = amount;
	const auto blend = [amount](float from, float to) { return from + (to - from) * amount; };
	const auto biome = [&](float arctic, float desert) {
		map.arctic()[i] = blend(m_before.arctic[i], arctic);
		map.desert()[i] = blend(m_before.desert[i], desert);
	};
	switch (m_brush) {
		case Brush::Plains: map.rugged()[i] = blend(m_before.rugged[i], 0.03f); break;
		case Brush::Hills: map.rugged()[i] = blend(m_before.rugged[i], 0.4f); break;
		case Brush::Mountains: map.rugged()[i] = blend(m_before.rugged[i], 1.0f); break;
		case Brush::Grassland: biome(0.0f, 0.0f); break;
		case Brush::Desert: biome(0.0f, 1.0f); break;
		case Brush::Arctic: biome(1.0f, 0.0f); break;
		case Brush::Smooth:
			map.shape()[i] = blend(m_before.shape[i], m_target.shape[i]);
			map.rugged()[i] = blend(m_before.rugged[i], m_target.rugged[i]);
			biome(m_target.arctic[i], m_target.desert[i]);
			break;
		default: break;
	}
}

void MapPainter::refresh(WorldMap &map) {
	if (!map.empty()) {
		derive_elevation(map, noise_for(map));
	}
}

bool MapPainter::end_stroke(WorldMap &map) {
	if (!m_painting) {
		return false;
	}
	m_painting = false;
	commit_layers(map, noise_for(map));

	// Keep the previous contents of the rectangle that changed.
	const int res = map.resolution();
	Step step;
	step.x0 = step.y0 = res;
	for (int y = 0; y < res; ++y) {
		for (int x = 0; x < res; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			if (map.shape()[i] != m_before.shape[i] || map.arctic()[i] != m_before.arctic[i] ||
					map.desert()[i] != m_before.desert[i] || map.rugged()[i] != m_before.rugged[i]) {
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
		const auto cut = [&](const std::vector<float> &from, std::vector<float> &to) {
			for (int y = step.y0; y < step.y1; ++y) {
				const auto row = from.begin() + std::ptrdiff_t(y) * res;
				to.insert(to.end(), row + step.x0, row + step.x1);
			}
		};
		cut(m_before.shape, step.layers.shape);
		cut(m_before.arctic, step.layers.arctic);
		cut(m_before.desert, step.layers.desert);
		cut(m_before.rugged, step.layers.rugged);
		map.set_painted(true);
		m_undo.push_back(std::move(step));
		m_redo.clear();
		std::size_t floats = 0;
		for (const Step &s : m_undo) {
			floats += s.layers.shape.size() * 4;
		}
		while (m_undo.size() > 1 && (m_undo.size() > kMaxSteps || floats > kMaxStepFloats)) {
			floats -= m_undo.front().layers.shape.size() * 4;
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
	const auto swap_layer = [&](std::vector<float> &layer, std::vector<float> &saved) {
		for (int y = step.y0; y < step.y1; ++y) {
			const auto row = layer.begin() + std::ptrdiff_t(y) * res + step.x0;
			std::swap_ranges(row, row + width, saved.begin() + std::ptrdiff_t(y - step.y0) * width);
		}
	};
	swap_layer(map.shape(), step.layers.shape);
	swap_layer(map.arctic(), step.layers.arctic);
	swap_layer(map.desert(), step.layers.desert);
	swap_layer(map.rugged(), step.layers.rugged);
	const bool painted = map.painted();
	map.set_painted(step.painted);
	step.painted = painted;
	derive_elevation(map, noise_for(map));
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
