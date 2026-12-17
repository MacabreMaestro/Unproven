#include "core/worldgen/terrain_chunk.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {

// The rim as grid indices, walked clockwise from above: north, east, south, west.
template <typename Fn>
void walk_rim(int cells, const Fn &fn) {
	for (int i = 0; i < cells; ++i) fn(i, 0);
	for (int i = 0; i < cells; ++i) fn(cells, i);
	for (int i = cells; i > 0; --i) fn(i, cells);
	for (int i = cells; i > 0; --i) fn(0, i);
}

} // namespace

ChunkMesh build_chunk(const WorldSurface &surface, const ChunkKey &key, int cells) {
	const int n = cells + 1;
	const std::int64_t step = std::int64_t(1) << key.level;
	std::vector<SurfacePoint> points(std::size_t(n) * n);
	surface.lattice(key.x * key.side(cells), key.z * key.side(cells), step, n, n, points.data());

	ChunkMesh mesh;
	mesh.key = key;
	mesh.lowest = mesh.highest = points[0].height;
	const std::size_t count = std::size_t(n) * n + std::size_t(cells) * 4;
	mesh.positions.reserve(count * 3);
	mesh.morph.reserve(count * 2);
	mesh.materials.reserve(count * 4);
	const float skirt = 2.0f * float(step);
	const auto add = [&](int x, int z, float drop) {
		const std::size_t at = std::size_t(z) * n + x;
		const SurfacePoint &p = points[at];
		const int ox = x & 1;
		const int oz = z & 1;
		const float coarse = 0.5f * (points[at - std::size_t(oz) * n - ox].height + points[at + std::size_t(oz) * n + ox].height);
		mesh.positions.insert(mesh.positions.end(), { float(x * step), p.height - drop, float(z * step) });
		mesh.morph.insert(mesh.morph.end(), { coarse - drop, float(step) });
		for (float w : { p.rock, p.desert, p.arctic, p.cliff }) {
			mesh.materials.push_back(std::uint8_t(std::clamp(w, 0.0f, 1.0f) * 255.0f + 0.5f));
		}
		mesh.lowest = std::min(mesh.lowest, p.height);
		mesh.highest = std::max(mesh.highest, p.height);
	};
	for (int z = 0; z < n; ++z) {
		for (int x = 0; x < n; ++x) {
			add(x, z, 0.0f);
		}
	}
	walk_rim(cells, [&](int x, int z) { add(x, z, skirt); });
	return mesh;
}

std::vector<std::int32_t> chunk_indices(int cells) {
	const int n = cells + 1;
	std::vector<std::int32_t> out;
	out.reserve(std::size_t(cells) * cells * 6 + std::size_t(cells) * 24);
	for (int z = 0; z < cells; ++z) {
		for (int x = 0; x < cells; ++x) {
			const std::int32_t a = z * n + x;
			const std::int32_t b = a + 1;
			const std::int32_t c = a + n;
			const std::int32_t d = c + 1;
			out.insert(out.end(), { a, b, d, a, d, c }); // split from a to d: see GroundSource
		}
	}
	std::vector<std::int32_t> rim;
	walk_rim(cells, [&](int x, int z) { rim.push_back(z * n + x); });
	const std::int32_t below = n * n;
	const std::int32_t length = std::int32_t(rim.size());
	for (std::int32_t i = 0; i < length; ++i) {
		const std::int32_t j = (i + 1) % length;
		out.insert(out.end(), { rim[std::size_t(i)], below + i, rim[std::size_t(j)], rim[std::size_t(j)], below + i, below + j });
	}
	return out;
}

} // namespace unp::worldgen
