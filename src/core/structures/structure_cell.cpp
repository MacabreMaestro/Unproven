#include "core/structures/structure_cell.h"

#include <algorithm>
#include <cmath>

namespace unp::structures {

using worldgen::ScatterKey;

namespace {

struct Corner {
	float x, z, across, along, y;
};

// Cuts a convex shape along a line: keeps where a * x + b * z <= c.
void cut(std::vector<Corner> &shape, float a, float b, float c) {
	static thread_local std::vector<Corner> out;
	out.clear();
	for (std::size_t i = 0; i < shape.size(); ++i) {
		const Corner &p = shape[i], &q = shape[(i + 1) % shape.size()];
		const float dp = a * p.x + b * p.z - c, dq = a * q.x + b * q.z - c;
		if (dp <= 0.0f) {
			out.push_back(p);
		}
		if ((dp < 0.0f && dq > 0.0f) || (dp > 0.0f && dq < 0.0f)) {
			const float t = dp / (dp - dq);
			out.push_back({ p.x + (q.x - p.x) * t, p.z + (q.z - p.z) * t, p.across + (q.across - p.across) * t, p.along + (q.along - p.along) * t, p.y + (q.y - p.y) * t });
		}
	}
	shape.swap(out);
}

class WayBuilder {
public:
	WayBuilder(const worldgen::WorldSurface &surface, StructureCell &cell) : m_surface(surface), m_cell(cell) {}
	bool desert = false;

	void add(const std::vector<Corner> &shape, WayLook look, bool patch, float half, int order, std::uint8_t chance) {
		const std::uint8_t looks[4] = { std::uint8_t(int(look) + (patch ? int(WayLook::Patch) : 0) + (desert ? int(WayLook::Desert) : 0)), std::uint8_t(std::min(255.0f, half * 8.0f + 0.5f)), std::uint8_t(order), chance };
		// Far: by where its middle lies.
		float mx = 0.0f, mz = 0.0f;
		for (const Corner &c : shape) {
			mx += c.x, mz += c.z;
		}
		mx /= float(shape.size()), mz /= float(shape.size());
		constexpr float kSide = float(StructureCell::kSide);
		if (mx >= 0.0f && mz >= 0.0f && mx < kSide && mz < kSide) {
			push(m_cell.far, shape, looks);
		}
		// Near: every triangle of the ground gets its piece.
		float x0 = 1e9f, z0 = 1e9f, x1 = -1e9f, z1 = -1e9f;
		for (const Corner &c : shape) {
			x0 = std::min(x0, c.x), x1 = std::max(x1, c.x), z0 = std::min(z0, c.z), z1 = std::max(z1, c.z);
		}
		constexpr int kCells = StructureCell::kSide / int(kGroundCell);
		constexpr float kWide = float(kGroundCell);
		for (int j = std::max(0, int(std::floor(z0 / kWide))); j <= std::min(kCells - 1, int(std::floor(z1 / kWide))); ++j) {
			for (int i = std::max(0, int(std::floor(x0 / kWide))); i <= std::min(kCells - 1, int(std::floor(x1 / kWide))); ++i) {
				m_square = shape;
				cut(m_square, -1.0f, 0.0f, -float(i) * kWide);
				cut(m_square, 1.0f, 0.0f, float(i + 1) * kWide);
				cut(m_square, 0.0f, -1.0f, -float(j) * kWide);
				cut(m_square, 0.0f, 1.0f, float(j + 1) * kWide);
				if (m_square.size() < 3) {
					continue;
				}
				ground();
				const float h[4] = { at(i, j), at(i + 1, j), at(i, j + 1), at(i + 1, j + 1) };
				for (const float side : { 1.0f, -1.0f }) { // the two triangles, split from corner to corner (GroundSource)
					m_piece = m_square;
					cut(m_piece, side, -side, side * (float(i) - float(j)) * kWide);
					if (m_piece.size() < 3) {
						continue;
					}
					for (Corner &c : m_piece) {
						c.y = GroundSource::on_triangles(h, std::clamp(c.x / kWide - float(i), 0.0f, 1.0f), std::clamp(c.z / kWide - float(j), 0.0f, 1.0f));
					}
					push(m_cell.near, m_piece, looks);
				}
			}
		}
	}

private:
	void push(WayMesh &mesh, const std::vector<Corner> &shape, const std::uint8_t looks[4]) {
		float area = 0.0f;
		for (std::size_t i = 1; i + 1 < shape.size(); ++i) {
			area += (shape[i].x - shape[0].x) * (shape[i + 1].z - shape[0].z) - (shape[i + 1].x - shape[0].x) * (shape[i].z - shape[0].z);
		}
		if (std::fabs(area) < 1e-4f) {
			return;
		}
		const std::int32_t first = std::int32_t(mesh.positions.size() / 3);
		for (const Corner &c : shape) {
			mesh.positions.insert(mesh.positions.end(), { c.x, c.y, c.z });
			mesh.places.insert(mesh.places.end(), { c.across, c.along });
			mesh.looks.insert(mesh.looks.end(), looks, looks + 4);
			m_cell.lowest = std::min(m_cell.lowest, c.y), m_cell.highest = std::max(m_cell.highest, c.y);
		}
		for (std::int32_t i = 1; i + 1 < std::int32_t(shape.size()); ++i) { // area > 0: clockwise from above
			if (area > 0.0f) {
				mesh.indices.insert(mesh.indices.end(), { first, first + i, first + i + 1 });
			} else {
				mesh.indices.insert(mesh.indices.end(), { first, first + i + 1, first + i });
			}
		}
	}
	void ground() {
		if (m_heights.empty()) {
			constexpr int kCount = StructureCell::kSide / int(kGroundCell) + 1;
			m_heights.resize(std::size_t(kCount) * kCount);
			m_surface.heights(std::int64_t(m_cell.key.x) * StructureCell::kSide, std::int64_t(m_cell.key.z) * StructureCell::kSide, kCount, m_heights.data());
		}
	}
	float at(int i, int j) const { return m_heights[std::size_t(j) * (StructureCell::kSide / kGroundCell + 1) + std::size_t(i)]; }

	const worldgen::WorldSurface &m_surface;
	StructureCell &m_cell;
	std::vector<float> m_heights;
	std::vector<Corner> m_square, m_piece;
};

WayLook look_of(WayKind kind) {
	switch (kind) {
		case WayKind::Street: return WayLook::Paved;
		case WayKind::Main: return WayLook::Main;
		case WayKind::Concrete: return WayLook::Concrete;
		default: return WayLook::Dirt;
	}
}
int order_of(WayKind kind) { return kind == WayKind::Main ? 4 : kind == WayKind::Street ? 3 : kind == WayKind::Concrete ? 2 : 1; }

} // namespace

StructureCell build_structure_cell(const worldgen::WorldSurface &surface, const ScatterKey &key) {
	constexpr double kSide = StructureCell::kSide;
	const StructurePlan &plan = surface.structures();
	StructureCell cell;
	cell.key = key;
	const double x0 = double(key.x) * kSide, z0 = double(key.z) * kSide;
	cell.lowest = 1e9f, cell.highest = -1e9f;
	std::vector<Standing> standing;
	plan.in_square(x0, z0, kSide, standing);
	cell.items.reserve(standing.size());
	for (const Standing &s : standing) {
		CellItem item;
		item.id = s.id;
		item.x = float(s.x - x0), item.y = s.what->y, item.z = float(s.z - z0);
		item.sin = s.sin, item.cos = s.cos, item.roll = s.what->roll, item.pitch = s.what->pitch;
		item.kind = s.what->kind;
		item.row = s.what->row, item.nation = s.what->nation, item.chance = s.what->chance;
		item.prepared = s.what->prepared;
		if (s.what->next >= 0) {
			Standing next;
			if (plan.find(structure_id(place_of(s.id), std::uint32_t(s.what->next)), s.x, s.z, next)) {
				item.wired = next.id;
				item.wire_x = float(next.x - x0), item.wire_y = next.what->y, item.wire_z = float(next.z - z0);
			}
		}
		cell.items.push_back(item);
		cell.lowest = std::min(cell.lowest, item.y), cell.highest = std::max(cell.highest, item.y + model(item.kind).whole.hi.y);
	}
	std::sort(cell.items.begin(), cell.items.end(), [](const CellItem &a, const CellItem &b) {
		const float ra = reach_of(a.kind).reach, rb = reach_of(b.kind).reach;
		return ra != rb ? ra > rb : a.id < b.id;
	});

	WayBuilder ways(surface, cell);
	std::vector<Corner> shape;
	constexpr float kAround = 40.0f; // what reaches in from beside it
	for (const StructurePlan::Near &near : plan.places_in(x0 - kAround, z0 - kAround, kSide + kAround * 2.0)) {
		const Layout &l = plan.layout(near.place);
		ways.desert = l.region == Region::Desert;
		const float turn = near.turned ? -1.0f : 1.0f;
		const float mx = float(near.x + (l.x - plan.place(near.place).x) * double(turn) - x0), mz = float(near.z + (l.z - plan.place(near.place).z) * double(turn) - z0);
		const auto here = [&](float x, float z) { return std::pair<float, float>{ mx + x * turn, mz + z * turn }; };
		float a0 = -mx * turn, b0 = -mz * turn, a1 = (float(kSide) - mx) * turn, b1 = (float(kSide) - mz) * turn;
		if (near.turned) {
			std::swap(a0, a1), std::swap(b0, b1);
		}
		std::vector<std::uint32_t> segments;
		l.within(l.way_grid, a0, b0, a1, b1, [&](std::uint32_t k) { segments.push_back(k); });
		std::sort(segments.begin(), segments.end());
		segments.erase(std::unique(segments.begin(), segments.end()), segments.end());
		for (const std::uint32_t k : segments) {
			const Way &way = l.ways[k / 4096];
			const std::size_t i = k % 4096;
			const WayLook look = look_of(way.kind);
			const std::uint8_t chance = std::uint8_t((near.place * 31u + k / 4096 * 7u) & 255u);
			if (way.points.size() == 1) {
				constexpr float kRing[12][2] = { { 1.0f, 0.0f }, { 0.866f, 0.5f }, { 0.5f, 0.866f }, { 0.0f, 1.0f }, { -0.5f, 0.866f }, { -0.866f, 0.5f }, { -1.0f, 0.0f }, { -0.866f, -0.5f }, { -0.5f, -0.866f }, { 0.0f, -1.0f }, { 0.5f, -0.866f }, { 0.866f, -0.5f } };
				shape.clear();
				const WayPoint &p = way.points[0];
				for (const auto &r : kRing) {
					const auto [x, z] = here(p.x + r[0] * way.half, p.z + r[1] * way.half);
					shape.push_back({ x, z, r[0] * way.half, r[1] * way.half, p.y });
				}
				ways.add(shape, look, true, way.half, order_of(way.kind) + 4, chance);
				continue;
			}
			const WayPoint &a = way.points[i], &b = way.points[i + 1];
			if (a.bridge >= 0) {
				continue;
			}
			// Across the way at each end, so that pieces meet in a bend without a gap.
			const auto across = [&](std::size_t at, float &nx, float &nz) {
				const auto unit = [&](std::size_t from, float &x, float &z) {
					x = way.points[from + 1].x - way.points[from].x, z = way.points[from + 1].z - way.points[from].z;
					const float length = std::max(1e-3f, std::sqrt(x * x + z * z));
					x /= length, z /= length;
				};
				float ax, az, bx, bz;
				unit(at > 0 ? at - 1 : 0, ax, az);
				unit(std::min(at, way.points.size() - 2), bx, bz);
				float x = ax + bx, z = az + bz;
				const float length = std::max(0.3f, std::sqrt(x * x + z * z));
				x /= length, z /= length;
				const float stretch = 1.0f / std::max(0.5f, x * bx + z * bz);
				nx = -z * stretch, nz = x * stretch;
			};
			float nax, naz, nbx, nbz;
			across(i, nax, naz);
			across(i + 1, nbx, nbz);
			const float length = std::sqrt((b.x - a.x) * (b.x - a.x) + (b.z - a.z) * (b.z - a.z));
			const float along = float(i) * length; // pieces of a way are of one length
			const auto band = [&](float from, float to, WayLook what, int order) {
				shape.clear();
				const auto put = [&](const WayPoint &p, float nx, float nz, float out, float s) {
					const auto [x, z] = here(p.x + nx * out, p.z + nz * out);
					shape.push_back({ x, z, out, s, p.y });
				};
				put(a, nax, naz, from, along);
				put(b, nbx, nbz, from, along + length);
				put(b, nbx, nbz, to, along + length);
				put(a, nax, naz, to, along);
				ways.add(shape, what, false, what == WayLook::Walk ? way.half + way.walk : way.half, order, chance);
			};
			band(-way.half, way.half, look, order_of(way.kind));
			if (way.walk > 0.0f) {
				band(-way.half - way.walk, -way.half, WayLook::Walk, 0);
				band(way.half, way.half + way.walk, WayLook::Walk, 0);
			}
		}
	}
	if (cell.highest < cell.lowest) {
		cell.lowest = cell.highest = 0.0f;
	}
	return cell;
}

StructureStreamer::StructureStreamer(std::shared_ptr<const worldgen::WorldSurface> surface, int threads) :
		m_surface(std::move(surface)), m_queue(threads, [this](const ScatterKey &key) { return build_structure_cell(*m_surface, key); }) {}

double StructureStreamer::away(const ScatterKey &key) const {
	constexpr double kSide = StructureCell::kSide;
	const double dx = std::max({ key.x * kSide - m_x, m_x - (key.x + 1) * kSide, 0.0 });
	const double dz = std::max({ key.z * kSide - m_z, m_z - (key.z + 1) * kSide, 0.0 });
	return std::sqrt(dx * dx + dz * dz);
}

void StructureStreamer::update(double x, double z, double reach) {
	if (reach == m_reach && std::fabs(x - m_x) < 48.0 && std::fabs(z - m_z) < 48.0) {
		return;
	}
	m_x = x, m_z = z, m_reach = reach;
	constexpr double kSide = StructureCell::kSide;
	std::vector<std::pair<double, ScatterKey>> wanted;
	for (int cz = int(std::floor((z - reach) / kSide)); reach > 0.0 && cz <= int(std::floor((z + reach) / kSide)); ++cz) {
		for (int cx = int(std::floor((x - reach) / kSide)); cx <= int(std::floor((x + reach) / kSide)); ++cx) {
			const ScatterKey key{ cx, cz };
			const double distance = away(key);
			if (distance <= reach && !m_cells.try_emplace(key, false).first->second) {
				wanted.push_back({ distance, key });
			}
		}
	}
	std::sort(wanted.begin(), wanted.end(), [](const auto &a, const auto &b) { return a.first > b.first; }); // nearest last: taken first
	std::vector<ScatterKey> keys;
	keys.reserve(wanted.size());
	for (const auto &w : wanted) {
		keys.push_back(w.second);
	}
	m_queue.request(std::move(keys));
}

bool StructureStreamer::take(StructureCell &out) {
	while (m_queue.take(out)) {
		const auto found = m_cells.find(out.key);
		if (found != m_cells.end()) { // else: no longer wanted
			found->second = true;
			return true;
		}
	}
	return false;
}

std::vector<ScatterKey> StructureStreamer::expired() {
	std::vector<ScatterKey> out;
	for (auto it = m_cells.begin(); it != m_cells.end();) {
		if (away(it->first) > m_reach + StructureCell::kSide) {
			if (it->second) {
				out.push_back(it->first);
			}
			it = m_cells.erase(it);
		} else {
			++it;
		}
	}
	return out;
}

int StructureStreamer::missing(double distance) const {
	int count = 0;
	for (const auto &entry : m_cells) {
		count += !entry.second && away(entry.first) <= std::min(distance, m_reach);
	}
	return count;
}

} // namespace unp::structures
