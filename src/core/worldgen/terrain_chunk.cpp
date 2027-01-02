#include "core/worldgen/terrain_chunk.h"

#include "core/worldgen/forest.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

// Tiles with wider squares show a town as one patch instead of its streets and yards.
constexpr std::int64_t kStreetsTo = 32;

ChunkMesh build_chunk(const WorldSurface &surface, const ChunkKey &key, int cells) {
	const int n = cells + 1;
	const std::int64_t step = std::int64_t(1) << key.level;
	std::vector<SurfacePoint> points(std::size_t(n) * n);
	surface.lattice(key.x * key.side(cells), key.z * key.side(cells), step, n, n, points.data());

	ChunkMesh mesh;
	mesh.key = key;
	mesh.lowest = mesh.highest = points[0].height;
	const std::size_t count = std::size_t(n) * n;
	mesh.positions.reserve(count * 3);
	mesh.morph.reserve(count * 4);
	mesh.materials.reserve(count * 4);
	mesh.more.reserve(count * 4);
	for (int z = 0; z < n; ++z) {
		for (int x = 0; x < n; ++x) {
			const std::size_t at = std::size_t(z) * n + x;
			const SurfacePoint &p = points[at];
			const int ox = x & 1;
			const int oz = z & 1;
			const float coarse = 0.5f * (points[at - std::size_t(oz) * n - ox].height + points[at + std::size_t(oz) * n + ox].height);
			mesh.positions.insert(mesh.positions.end(), { float(x * step), p.height, float(z * step) });
			// One number for two things that exclude each other: woods > 0, mud < 0.
			const float woods = p.wet > 0.02f ? -p.wet : forest_cover(surface, double(key.x * key.side(cells) + x * step), double(key.z * key.side(cells) + z * step), p, 0.0f);
			mesh.morph.insert(mesh.morph.end(), { coarse, float(step), woods, p.crest });
			for (float w : { p.rock, p.desert, p.arctic, p.cliff }) {
				mesh.materials.push_back(std::uint8_t(std::clamp(w, 0.0f, 1.0f) * 255.0f + 0.5f));
			}
			mesh.more.insert(mesh.more.end(), { std::uint8_t(std::clamp(p.rainforest, 0.0f, 1.0f) * 255.0f + 0.5f),
													  std::uint8_t(std::clamp(step > kStreetsTo ? p.settled * 0.7f : p.built, 0.0f, 1.0f) * 255.0f + 0.5f), 0, 0 });
			mesh.lowest = std::min(mesh.lowest, p.height);
			mesh.highest = std::max(mesh.highest, p.height);
			mesh.detail = std::max(mesh.detail, std::fabs(p.height - coarse));
			if (p.height < kHighestWave && p.water < 0.5f && p.frozen <= 0.0f) { // a lake hides the sea's level under it
				// On the line between parts it counts for both.
				for (const int bz : { std::max(z - 1, 0) * 8 / cells, std::min(z, cells - 1) * 8 / cells }) {
					for (const int bx : { std::max(x - 1, 0) * 8 / cells, std::min(x, cells - 1) * 8 / cells }) {
						mesh.wet |= std::uint64_t(1) << (bz * 8 + bx);
					}
				}
			}
		}
	}
	return mesh;
}

std::vector<std::int32_t> chunk_indices(int cells) {
	const int n = cells + 1;
	std::vector<std::int32_t> out;
	out.reserve(std::size_t(cells) * cells * 6);
	for (int z = 0; z < cells; ++z) {
		for (int x = 0; x < cells; ++x) {
			const std::int32_t a = z * n + x;
			const std::int32_t b = a + 1;
			const std::int32_t c = a + n;
			const std::int32_t d = c + 1;
			out.insert(out.end(), { a, b, d, a, d, c }); // split from a to d: see GroundSource
		}
	}
	return out;
}

} // namespace unp::worldgen
