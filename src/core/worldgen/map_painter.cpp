#include "core/worldgen/map_painter.h"

#include "core/worldgen/noise.h"
#include "core/worldgen/parallel.h"

#include <cmath>
#include <utility>

namespace unp::worldgen {

namespace {

constexpr float kSmoothRadius = 0.008f; // map widths

// Three box blurs, close to a Gaussian.
std::vector<float> blurred(const std::vector<float> &field, int res) {
	const int r = std::max(1, int(std::lround(kSmoothRadius * float(res))));
	std::vector<float> a = field;
	std::vector<float> b(field.size());
	for (int pass = 0; pass < 6; ++pass) { // each pass blurs rows and transposes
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
	m_brush = brush;
	m_edge_seed = Rng(map.settings().seed ^ 0x3C6EF372FE94F82Aull).next_u32();
	m_before = { map.shape(), map.arctic(), map.desert(), map.rugged() };
	// Land and ocean track a signed distance instead of a 0..1 amount.
	m_mask.assign(map.pixel_count(), brush == Brush::Land || brush == Brush::Ocean ? -1.0f : 0.0f);
	if (brush == Brush::Smooth) {
		const int res = map.resolution();
		m_target = { blurred(m_before.shape, res), blurred(m_before.arctic, res),
			blurred(m_before.desert, res), blurred(m_before.rugged, res) };
	}
}

void MapPainter::dab(WorldMap &map, float cx, float cy, float radius, float strength) {
	if (!m_painting || !(radius > 0.0f)) {
		return;
	}
	const int res = map.resolution();
	const float width = float(res);
	const bool coast = m_brush == Brush::Land || m_brush == Brush::Ocean;
	const float reach = coast ? radius * 1.5f : radius;
	const int x0 = std::max(0, int(std::floor(cx - reach)));
	const int x1 = std::min(res - 1, int(std::ceil(cx + reach)));
	const int y0 = std::max(0, int(std::floor(cy - reach)));
	const int y1 = std::min(res - 1, int(std::ceil(cy + reach)));
	strength = std::clamp(strength, 0.0f, 1.0f);
	for (int y = y0; y <= y1; ++y) {
		for (int x = x0; x <= x1; ++x) {
			const std::size_t i = std::size_t(y) * res + x;
			const float d = std::hypot(float(x) - cx, float(y) - cy);
			if (coast) {
				// Noise roughens the rim, so painted coasts look natural instead of round.
				const float u = (float(x) + 0.5f) / width;
				const float v = (float(y) + 0.5f) / width;
				const float rough = gradient_fbm(m_edge_seed, u * 26.0f, v * 26.0f, 5) * std::min(radius * 1.2f, 0.05f * width);
				float inside = (radius - d + rough) / width; // > 0 inside the brush
				if (m_brush == Brush::Land) {
					const float edge = std::min(std::min(u, 1.0f - u), std::min(v, 1.0f - v));
					inside = std::min(inside, edge - WorldMap::kOceanMargin);
				}
				const float amount = std::clamp(inside / WorldMap::kShapeRange, -1.0f, 1.0f);
				if (amount > m_mask[i]) {
					m_mask[i] = amount;
					map.shape()[i] = m_brush == Brush::Land ? std::max(m_before.shape[i], amount) : std::min(m_before.shape[i], -amount);
				}
				continue;
			}
			const float amount = strength * (1.0f - smoothstep(0.15f, 1.0f, d / radius));
			if (amount <= m_mask[i]) {
				continue;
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
