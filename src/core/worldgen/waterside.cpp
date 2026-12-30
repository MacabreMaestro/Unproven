#include "core/worldgen/waterside.h"

#include "core/common/ground_source.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

struct Look {
	bool wet = false;
	Waterside::Kind kind = Waterside::kSea;
	float level = 0.0f, speed = 0.0f;
	bool arctic = false;
};

Look look_at(const GroundSource &ground, double x, double z) {
	Look out;
	const float height = ground.height(x, z);
	InlandWater inland;
	if (ground.inland_water(x, z, inland) && inland.level > height) {
		out.wet = true;
		out.kind = inland.river ? Waterside::kRiver : Waterside::kLake;
		out.level = float(inland.level);
		out.speed = std::hypot(inland.flow_x, inland.flow_z);
		out.arctic = inland.arctic_river;
	} else if (height < 0.0f && ground.sea_possible(x, z)) {
		out.wet = true;
	}
	return out;
}

} // namespace

std::vector<Waterside> find_waterside(const GroundSource &ground, double x, double z, float reach, int ways) {
	std::vector<Waterside> out;
	const Look here = look_at(ground, x, z);
	for (int way = 0; way < ways; ++way) {
		const double angle = 6.283185307179586 * way / ways;
		const double dx = std::cos(angle), dz = std::sin(angle);
		bool found[3] = {};
		Look last = here;
		double at = 0.0;
		while (at < reach && !(found[0] && found[1] && found[2])) {
			const double next = at + std::clamp(at * 0.05, 1.5, 60.0);
			const Look now = look_at(ground, x + dx * next, z + dz * next);
			if (now.wet != last.wet) {
				double dry = now.wet ? at : next, wet = now.wet ? next : at;
				Look edge = now.wet ? now : last;
				for (int i = 0; i < 6; ++i) {
					const double middle = 0.5 * (dry + wet);
					const Look half = look_at(ground, x + dx * middle, z + dz * middle);
					(half.wet ? wet : dry) = middle;
					edge = half.wet ? half : edge;
				}
				if (!found[edge.kind]) {
					found[edge.kind] = true;
					const float to = wet > dry ? 1.0f : -1.0f;
					out.push_back({ edge.kind, x + dx * wet, z + dz * wet, edge.level, float(dx) * to, float(dz) * to, edge.speed, edge.arctic });
				}
			}
			last = now;
			at = next;
		}
	}
	return out;
}

} // namespace unp::worldgen
