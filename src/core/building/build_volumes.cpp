#include "core/building/build.h"

#include <algorithm>
#include <cmath>
#include <map>

// Spaces closed off on every side (Volumes, build.h), and what they become in a vehicle.
//
// Air is followed from cell to cell, the way outer_faces() does it. A cell with no part is air, one
// that parts fill (or a control, a box to everything) takes none; any other cell is looked at in
// 4 x 4 x 4 small cells, each air unless a piece of a part reaches into it (what turns doesn't
// count, nor do pipes, nor a gap thinner than a small cell). Air goes between small cells next to each
// other, also into the next cell, so that a thin wall at 45 degrees across a cell keeps its two
// halves apart, a wedge laid flat over a hole closes it and a small servo's open half doesn't.
// Whatever air the outside doesn't reach is a space, one for each group that air connects.
namespace unp::building {

namespace {

constexpr float kClose = 1e-3f;
constexpr int kFine = Volumes::kFine;
constexpr int kFineAll = kFine * kFine * kFine;
static_assert(kFineAll <= 64, "the small cells of a cell are bits of one number");
constexpr float kProbe = 0.13f; // cells in front of a face where what is there is looked at
constexpr float kLift = 0.03f;  // cells: how far a space's walls are drawn in front of them

Point to_point(const Cell &c) { return { float(c.x), float(c.y), float(c.z) }; }

template <class F>
void each_cell(const Cell &at, const Cell &size, F f) {
	for (int z = 0; z < size.z; ++z) {
		for (int y = 0; y < size.y; ++y) {
			for (int x = 0; x < size.x; ++x) {
				f(Cell{ at.x + x, at.y + y, at.z + z });
			}
		}
	}
}

// Solid parts and controls: their whole box, as to the physics and the editor (Shape::seals_box).
bool fills_box(const Part &part) { return part.form().solid || part.form().seals_box; }

// Whether a convex piece (`shift` added to it) reaches into the box from `low` to `high`, more than
// kClose: by the box's sides and the piece's planes (it may say so of a box just past an edge).
bool reaches_into(const Piece &piece, const Point &shift, const Point &low, const Point &high) {
	Point piece_low{ 1e9f, 1e9f, 1e9f }, piece_high{ -1e9f, -1e9f, -1e9f };
	for (const Piece::Plane &plane : piece.planes) {
		for (const Point &p : plane.points) {
			for (int axis = 0; axis < 3; ++axis) {
				piece_low[axis] = std::min(piece_low[axis], p[axis] + shift[axis]);
				piece_high[axis] = std::max(piece_high[axis], p[axis] + shift[axis]);
			}
		}
	}
	for (int axis = 0; axis < 3; ++axis) {
		if (piece_low[axis] > high[axis] - kClose || piece_high[axis] < low[axis] + kClose) {
			return false;
		}
	}
	for (const Piece::Plane &plane : piece.planes) {
		const float offset = plane.offset + plane.normal.dot(shift);
		float nearest = 1e9f; // of the box's corners, the one furthest inside the plane
		for (int i = 0; i < 8; ++i) {
			const Point corner{ i & 1 ? high.x : low.x, i & 2 ? high.y : low.y, i & 4 ? high.z : low.z };
			nearest = std::min(nearest, plane.normal.dot(corner));
		}
		if (nearest > offset - kClose) {
			return false; // all of the box is outside this plane
		}
	}
	return true;
}

Point middle_of(const std::vector<Point> &points) {
	Point sum;
	for (const Point &p : points) {
		sum = sum + p;
	}
	return sum * (1.0f / float(std::max<std::size_t>(points.size(), 1)));
}

// A flat outline (cells) cut to a box.
std::vector<Point> in_box(std::vector<Point> poly, const Point &low, const Point &high) {
	for (int axis = 0; axis < 3 && poly.size() >= 3; ++axis) {
		for (int end = 0; end < 2 && poly.size() >= 3; ++end) {
			const float wall = end ? high[axis] : low[axis];
			const float sign = end ? -1.0f : 1.0f; // keep sign * (p - wall) >= 0
			std::vector<Point> kept;
			for (std::size_t i = 0; i < poly.size(); ++i) {
				const Point p = poly[i], q = poly[(i + 1) % poly.size()];
				const float dp = sign * (p[axis] - wall), dq = sign * (q[axis] - wall);
				if (dp >= 0) {
					kept.push_back(p);
				}
				if ((dp >= 0) != (dq >= 0)) {
					kept.push_back(p + (q - p) * (dp / (dp - dq)));
				}
			}
			poly = std::move(kept);
		}
	}
	return poly.size() >= 3 ? poly : std::vector<Point>{};
}

void add_polygon(Mesh &mesh, const std::vector<Point> &points, const Point &normal, float body) {
	const std::int32_t first = std::int32_t(mesh.points.size());
	const Point lift = normal * kLift; // a little inside the wall, off its face
	for (const Point &p : points) {
		mesh.points.push_back((p + lift) * kCell);
		mesh.normals.push_back(normal);
		mesh.colors.push_back(kWhite);
		mesh.bodies.push_back(body);
		mesh.grid.push_back(0.0f);
	}
	for (std::int32_t i = 2; i < std::int32_t(points.size()); ++i) {
		mesh.indices.insert(mesh.indices.end(), { first, first + i, first + i - 1 });
	}
}

} // namespace

std::int32_t Volumes::at(const Cell &cell) const {
	const Cell c = cell - low;
	if (c.x < 0 || c.y < 0 || c.z < 0 || c.x >= size.x || c.y >= size.y || c.z >= size.z) {
		return kOutside;
	}
	return label[std::size_t(c.x) + std::size_t(size.x) * (std::size_t(c.y) + std::size_t(size.y) * std::size_t(c.z))];
}

std::int32_t Volumes::at_point(const Point &p) const {
	const Cell cell{ int(std::floor(p.x)), int(std::floor(p.y)), int(std::floor(p.z)) };
	const Cell c = cell - low;
	if (c.x < 0 || c.y < 0 || c.z < 0 || c.x >= size.x || c.y >= size.y || c.z >= size.z) {
		return kOutside;
	}
	const std::size_t i = std::size_t(c.x) + std::size_t(size.x) * (std::size_t(c.y) + std::size_t(size.y) * std::size_t(c.z));
	const auto found = mixed.find(i);
	if (found == mixed.end()) {
		return label[i];
	}
	const auto small = [&](float v, int at) { return std::clamp(int((v - float(at)) * float(kFine)), 0, kFine - 1); };
	return fine[std::size_t(found->second)][std::size_t(small(p.x, cell.x) + kFine * (small(p.y, cell.y) + kFine * small(p.z, cell.z)))];
}

bool Volumes::touches(const Spot &part, std::int32_t volume) const {
	const auto stands = standing.find(part);
	if (stands != standing.end()) {
		return stands->second == volume;
	}
	const auto walls = walling.find(part);
	return walls != walling.end() && std::find(walls->second.begin(), walls->second.end(), volume) != walls->second.end();
}

int Volumes::along(const Point &from, const Point &way) const {
	if (list.empty() || way.length() < 1e-6f) {
		return -1;
	}
	// In steps of a quarter of a cell, as far as the cells go.
	const Point dir = way.normalized() * (0.25f * kCell);
	const float far = float(size.x + size.y + size.z) * 4.0f + (from - to_point(low) * kCell).length() / (0.25f * kCell);
	for (int i = 0; i < int(far); ++i) {
		const std::int32_t v = at_point((from + dir * float(i)) * (1.0f / kCell));
		if (v >= 0) {
			return v;
		}
	}
	return -1;
}

Volumes Build::volumes() const {
	Volumes out;
	if (m_parts.empty()) {
		return out;
	}
	Cell high;
	bounds(out.low, high);
	out.low = out.low - Cell{ 1, 1, 1 };
	out.size = high + Cell{ 2, 2, 2 } - out.low;
	const std::size_t total = std::size_t(out.size.x) * std::size_t(out.size.y) * std::size_t(out.size.z);
	if (total > kMostVolumeCells) {
		out.too_large = true;
		return out;
	}
	const Cell low = out.low, size = out.size;
	const auto index = [&](const Cell &c) {
		return std::size_t(c.x - low.x) + std::size_t(size.x) * (std::size_t(c.y - low.y) + std::size_t(size.y) * std::size_t(c.z - low.z));
	};
	const auto cell_of = [&](std::size_t i) {
		return Cell{ low.x + int(i % std::size_t(size.x)), low.y + int((i / std::size_t(size.x)) % std::size_t(size.y)), low.z + int(i / (std::size_t(size.x) * std::size_t(size.y))) };
	};
	const auto inside = [&](const Cell &c) {
		return c.x >= low.x && c.y >= low.y && c.z >= low.z && c.x < low.x + size.x && c.y < low.y + size.y && c.z < low.z + size.z;
	};

	// What each cell is: air (no part), full, or looked at in small cells (its number in `open`).
	constexpr std::int32_t kAir = -1, kFull = -2, kPending = -3;
	constexpr std::uint64_t kAllOpen = kFineAll == 64 ? ~std::uint64_t(0) : (std::uint64_t(1) << kFineAll) - 1;
	std::vector<std::int32_t> kind(total, kAir);
	std::vector<std::uint64_t> open; // per cell looked at: its small cells that are air
	std::vector<std::size_t> looked; // and which cell it is
	for (const auto &[spot, part] : m_parts) {
		each_cell(spot.at, part.turned().size, [&](const Cell &c) {
			std::int32_t &k = kind[index(c)];
			if (k != kAir) {
				return;
			}
			k = kPending;
			std::uint64_t air = kAllOpen;
			bool full = false;
			each_in(c, [&](const Spot &other_spot) {
				const Part &other = m_parts.at(other_spot);
				if (full || !other.form().closes) {
					return;
				}
				if (fills_box(other)) {
					full = true;
					return;
				}
				const Point shift = to_point(other_spot.at) - to_point(c);
				for (const Piece &piece : other.turned().pieces) {
					if (piece.moving || piece.ramp) {
						continue;
					}
					for (int s = 0; s < kFineAll; ++s) {
						if (!(air >> s & 1u)) {
							continue;
						}
						const Point at{ float(s % kFine) / kFine, float((s / kFine) % kFine) / kFine, float(s / (kFine * kFine)) / kFine };
						if (reaches_into(piece, shift, at, at + Point{ 1.0f / kFine, 1.0f / kFine, 1.0f / kFine })) {
							air &= ~(std::uint64_t(1) << s);
						}
					}
				}
			});
			if (full || air == 0) {
				k = kFull;
			} else {
				k = std::int32_t(open.size());
				open.push_back(air);
				looked.push_back(index(c));
			}
		});
	}
	const auto is_air = [&](std::int32_t m, int s) { return (open[std::size_t(m)] >> s & 1u) != 0; };

	// Air followed from the outside, then from each piece of air it didn't reach: a group each.
	constexpr std::int32_t kUnknown = -4;
	std::vector<std::int32_t> group(total, kUnknown);                                 // air cells
	std::vector<std::array<std::int32_t, kFineAll>> small(open.size());                // small cells
	for (std::size_t m = 0; m < open.size(); ++m) {
		for (int s = 0; s < kFineAll; ++s) {
			small[m][std::size_t(s)] = is_air(std::int32_t(m), s) ? kUnknown : Volumes::kWall;
		}
	}
	struct Node {
		std::size_t cell;
		int sub; // -1: all of an air cell
	};
	std::vector<Node> todo;
	const auto visit = [&](std::size_t cell, int sub, std::int32_t id) {
		std::int32_t &l = sub < 0 ? group[cell] : small[std::size_t(kind[cell])][std::size_t(sub)];
		if (l == kUnknown) {
			l = id;
			todo.push_back({ cell, sub });
		}
	};
	const auto spread = [&](std::int32_t id) {
		while (!todo.empty()) {
			const Node node = todo.back();
			todo.pop_back();
			const Cell c = cell_of(node.cell);
			int at[3] = { 0, 0, 0 };
			if (node.sub >= 0) {
				at[0] = node.sub % kFine, at[1] = (node.sub / kFine) % kFine, at[2] = node.sub / (kFine * kFine);
			}
			for (int side = 0; side < kSides; ++side) {
				const int axis = side / 2, step = side % 2 ? 1 : -1;
				if (node.sub >= 0 && at[axis] + step >= 0 && at[axis] + step < kFine) { // within the cell
					int next[3] = { at[0], at[1], at[2] };
					next[axis] += step;
					if (small[std::size_t(kind[node.cell])][std::size_t(next[0] + kFine * (next[1] + kFine * next[2]))] == kUnknown) {
						visit(node.cell, next[0] + kFine * (next[1] + kFine * next[2]), id);
					}
					continue;
				}
				const Cell n = c + side_step(side);
				if (!inside(n)) {
					continue;
				}
				const std::size_t ni = index(n);
				const std::int32_t k = kind[ni];
				if (k == kAir) {
					visit(ni, -1, id);
				} else if (k >= 0) {
					// Into its small cells on the side toward this one: from a small cell, the one
					// across from it; from a whole air cell, all of them on that side.
					const int edge = side % 2 ? 0 : kFine - 1;
					for (int u = 0; u < kFine; ++u) {
						for (int v = 0; v < kFine; ++v) {
							int next[3];
							next[axis] = edge;
							next[(axis + 1) % 3] = node.sub >= 0 ? at[(axis + 1) % 3] : u;
							next[(axis + 2) % 3] = node.sub >= 0 ? at[(axis + 2) % 3] : v;
							const int sub = next[0] + kFine * (next[1] + kFine * next[2]);
							if (small[std::size_t(k)][std::size_t(sub)] == kUnknown) {
								visit(ni, sub, id);
							}
							if (node.sub >= 0) {
								u = v = kFine; // just the one
							}
						}
					}
				}
			}
		}
	};
	visit(0, -1, Volumes::kOutside); // a corner of the box around everything: always air
	spread(Volumes::kOutside);
	std::int32_t groups = 0;
	for (std::size_t i = 0; i < total; ++i) {
		if (kind[i] == kAir && group[i] == kUnknown) {
			visit(i, -1, groups);
			spread(groups++);
		} else if (kind[i] >= 0) {
			for (int s = 0; s < kFineAll; ++s) {
				if (small[std::size_t(kind[i])][std::size_t(s)] == kUnknown) {
					visit(i, s, groups);
					spread(groups++);
				}
			}
		}
	}

	// Each cell is of one space if all its air is; with air of the outside it is outside, with air
	// of two spaces (a thin wall between them) or none, a wall.
	out.label.assign(total, Volumes::kWall);
	for (std::size_t i = 0; i < total; ++i) {
		if (kind[i] == kAir) {
			out.label[i] = group[i];
		} else if (kind[i] >= 0) {
			std::int32_t one = kUnknown;
			bool outside = false, several = false;
			for (const std::int32_t l : small[std::size_t(kind[i])]) {
				if (l == Volumes::kWall) {
					continue;
				}
				outside = outside || l == Volumes::kOutside;
				several = several || (one != kUnknown && one != l);
				one = l;
			}
			out.label[i] = outside ? Volumes::kOutside : several || one == kUnknown ? Volumes::kWall : one;
		}
	}
	// The spaces are those with a cell of their own, numbered by their first cell (by z, then y,
	// then x); a speck of air between parts within cells is none.
	std::vector<std::int32_t> number(std::size_t(groups), -1);
	for (std::size_t i = 0; i < total; ++i) {
		std::int32_t &l = out.label[i];
		if (l < 0) {
			continue;
		}
		if (number[std::size_t(l)] < 0) {
			number[std::size_t(l)] = std::int32_t(out.list.size());
			Volumes::One one;
			one.first = one.low = one.high = cell_of(i);
			out.list.push_back(one);
		}
		l = number[std::size_t(l)];
	}
	out.fine.resize(open.size());
	for (std::size_t m = 0; m < open.size(); ++m) {
		for (int s = 0; s < kFineAll; ++s) {
			const std::int32_t l = small[m][std::size_t(s)];
			out.fine[m][std::size_t(s)] = l >= 0 ? (number[std::size_t(l)] >= 0 ? number[std::size_t(l)] : Volumes::kWall) : l;
		}
		out.mixed[looked[m]] = std::int32_t(m);
	}

	// What stands in a space: parts that touch it (in their cells or next to them) and nothing else.
	// The others are its walls; whose they are says whose the space is.
	std::map<std::pair<std::int32_t, std::uint32_t>, int> walls; // (space, body) -> cells of contact
	for (const auto &[spot, part] : m_parts) {
		const Cell psize = part.turned().size;
		std::int32_t touched = kUnknown;
		bool walled = false; // touches the outside, or two spaces
		std::vector<std::int32_t> seen;
		const auto touch = [&](std::int32_t l) {
			if (l == Volumes::kWall) {
				return;
			}
			if (l == Volumes::kOutside || (touched != kUnknown && touched != l)) {
				walled = true;
			}
			if (l >= 0) {
				if (touched == kUnknown) {
					touched = l;
				}
				if (std::find(seen.begin(), seen.end(), l) == seen.end()) {
					seen.push_back(l);
				}
			}
		};
		each_cell(spot.at, psize, [&](const Cell &c) {
			touch(out.label[index(c)]);
			for (int side = 0; side < kSides; ++side) {
				const Cell n = c + side_step(side);
				const Cell in = n - spot.at;
				if (in.x < 0 || in.y < 0 || in.z < 0 || in.x >= psize.x || in.y >= psize.y || in.z >= psize.z) {
					touch(out.label[index(n)]);
				}
			}
		});
		if (!walled && touched >= 0) {
			out.standing[spot] = touched;
			out.list[std::size_t(touched)].parts.push_back(spot);
		} else {
			for (const std::int32_t l : seen) {
				walls[{ l, part.body }] += 1;
			}
			if (!seen.empty()) {
				out.walling[spot] = seen;
			}
		}
	}
	// A cell all of whose parts stand in one space is of that space.
	for (const auto &[spot, volume] : out.standing) {
		each_cell(spot.at, m_parts.at(spot).turned().size, [&](const Cell &c) {
			std::int32_t &l = out.label[index(c)];
			if (l != Volumes::kWall) {
				return;
			}
			bool all = true;
			each_in(c, [&](const Spot &other) {
				const auto found = out.standing.find(other);
				all = all && found != out.standing.end() && found->second == volume;
			});
			l = all ? std::int32_t(volume) : l;
		});
	}

	std::vector<int> most(out.list.size(), 0);
	for (const auto &[key, count] : walls) {
		Volumes::One &one = out.list[std::size_t(key.first)];
		if (count > most[std::size_t(key.first)]) {
			most[std::size_t(key.first)] = count;
			one.body = key.second;
		}
	}
	const float cell_space = kCell * kCell * kCell;
	for (std::size_t i = 0; i < total; ++i) {
		const std::int32_t l = out.label[i];
		if (l < 0) {
			continue;
		}
		Volumes::One &one = out.list[std::size_t(l)];
		const Cell c{ low.x + int(i % std::size_t(size.x)), low.y + int((i / std::size_t(size.x)) % std::size_t(size.y)), low.z + int(i / (std::size_t(size.x) * std::size_t(size.y))) };
		for (int axis = 0; axis < 3; ++axis) {
			one.low[axis] = std::min(one.low[axis], c[axis]);
			one.high[axis] = std::max(one.high[axis], c[axis]);
		}
		++one.cells;
		// All of a cell whose parts stand in it; else what its walls leave empty.
		bool own = true;
		each_in(c, [&](const Spot &spot) { own = own && out.standing.count(spot) > 0; });
		float air = kind[i] == kAir ? 1.0f : 0.0f;
		if (kind[i] >= 0) {
			int count = 0;
			for (const std::int32_t s : out.fine[std::size_t(kind[i])]) {
				count += s == l ? 1 : 0;
			}
			air = float(count) / float(kFineAll);
		}
		one.space += cell_space * (own ? 1.0f : air);
	}
	return out;
}

Mesh Build::volume_mesh(const Volumes &volumes, int volume, bool outer) const {
	Mesh mesh;
	if (volume < 0 || volume >= int(volumes.list.size())) {
		return mesh;
	}
	const Volumes::One &one = volumes.list[std::size_t(volume)];
	// Its own walls: of this space alone (and maybe the outside). With `outer` they are taken in.
	const auto own_wall = [&](const Spot &spot) {
		const auto found = volumes.walling.find(spot);
		return found != volumes.walling.end() && found->second.size() == 1 && found->second[0] == volume;
	};
	// Whether what is just in front of a face (cells) is of what is shown: the space's air; taken in,
	// also its own walls and what stands in it.
	const auto shown_at = [&](const Point &p, bool taken_in) {
		const std::int32_t l = volumes.at_point(p);
		if (l == volume) {
			return true;
		}
		if (!taken_in || l != Volumes::kWall) {
			return false;
		}
		bool any = false, all = true;
		each_in(Cell{ int(std::floor(p.x)), int(std::floor(p.y)), int(std::floor(p.z)) }, [&](const Spot &spot) {
			any = true;
			const auto stands = volumes.standing.find(spot);
			all = all && ((stands != volumes.standing.end() && stands->second == volume) || own_wall(spot));
		});
		return any && all;
	};
	for (const Spot &spot : parts_in(one.low - Cell{ 1, 1, 1 }, one.high + Cell{ 1, 1, 1 })) {
		if (volumes.standing.count(spot) > 0) {
			continue;
		}
		// Seen from inside: what faces the space. Taken in: what faces away from it, its outside.
		const bool taken_in = outer && own_wall(spot);
		const Part &part = m_parts.at(spot);
		const Turned &turned = part.turned();
		const Point at = to_point(spot.at);
		const auto add = [&](const std::vector<Point> &piece, const Face &face, float body) {
			if (piece.empty()) {
				return;
			}
			const bool in_front = shown_at(middle_of(piece) + face.normal * kProbe, taken_in);
			if (taken_in ? !in_front : in_front) {
				add_polygon(mesh, piece, face.normal, body);
			}
		};
		for (const Face &face : turned.faces) {
			const float body = body_key(part.body_of(face.moving));
			std::vector<Point> placed;
			for (const Point &p : face.points) {
				placed.push_back(p + at);
			}
			if (face.side >= 0) {
				// Square by square of the cells in front of it.
				const int axis = face.side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
				const float plane = placed[0][axis];
				float low_a = 1e9f, high_a = -1e9f, low_b = 1e9f, high_b = -1e9f;
				for (const Point &p : placed) {
					low_a = std::min(low_a, p[a]), high_a = std::max(high_a, p[a]);
					low_b = std::min(low_b, p[b]), high_b = std::max(high_b, p[b]);
				}
				for (int i = int(std::floor(low_a + kClose)); i < int(std::ceil(high_a - kClose)); ++i) {
					for (int k = int(std::floor(low_b + kClose)); k < int(std::ceil(high_b - kClose)); ++k) {
						Point low_corner, high_corner;
						low_corner[a] = float(i), high_corner[a] = float(i + 1);
						low_corner[b] = float(k), high_corner[b] = float(k + 1);
						low_corner[axis] = plane - 0.5f; // (the plane itself is kept)
						high_corner[axis] = plane + 0.5f;
						add(in_box(placed, low_corner, high_corner), face, body);
					}
				}
			} else {
				// A slope inside its box: its piece in each of its cells.
				each_cell(spot.at, turned.size, [&](const Cell &c) { add(in_box(placed, to_point(c), to_point(c) + Point{ 1, 1, 1 }), face, body); });
			}
		}
	}
	return mesh;
}

std::vector<BodyPlan> Build::bodies(const Filling *filling) const {
	std::vector<BodyPlan> plan = bodies();
	if (filling == nullptr || plan.size() < 2) {
		return plan;
	}
	const Volumes &v = filling->volumes;
	std::unordered_map<std::uint32_t, int> index;
	for (std::size_t i = 0; i < plan.size(); ++i) {
		index[plan[i].id] = int(i);
	}
	// Per body: the filled spaces it stands in, and those it is a wall of (by its own parts; the
	// turning half of a joint is where the joint is, so it doesn't count).
	std::vector<std::vector<std::int32_t>> in(plan.size()), on(plan.size());
	const auto add = [](std::vector<std::int32_t> &list, std::int32_t volume) {
		if (std::find(list.begin(), list.end(), volume) == list.end()) {
			list.push_back(volume);
		}
	};
	for (const auto &[spot, volume] : v.standing) {
		if (filling->fills(volume)) {
			add(in[std::size_t(index[m_parts.at(spot).body])], volume);
		}
	}
	for (const auto &[spot, volumes] : v.walling) {
		for (const std::int32_t volume : volumes) {
			if (filling->fills(volume)) {
				add(on[std::size_t(index[m_parts.at(spot).body])], volume);
			}
		}
	}
	const auto has = [](const std::vector<std::int32_t> &list, std::int32_t volume) { return std::find(list.begin(), list.end(), volume) != list.end(); };
	std::vector<bool> fixed(plan.size(), false);
	for (std::size_t i = 1; i < plan.size(); ++i) {
		BodyPlan &body = plan[i];
		if (body.main || body.loose) {
			continue;
		}
		for (const std::int32_t volume : in[i]) {
			body.primary = body.primary && has(on[i], volume); // inside, and not a door in its wall
		}
		// Where its servo or hinge is doesn't matter: what it turns is in or on the hidden space.
		for (const std::int32_t volume : in[i]) {
			fixed[i] = fixed[i] || filling->hides(volume);
		}
		for (const std::int32_t volume : on[i]) {
			fixed[i] = fixed[i] || filling->hides(volume);
		}
	}
	// Fixed ones go into the body they hang on (parents come first, so that one is final already).
	std::vector<int> into(plan.size());
	std::vector<BodyPlan> out;
	for (std::size_t i = 0; i < plan.size(); ++i) {
		if (fixed[i]) {
			const int to = into[std::size_t(plan[i].parent)];
			BodyPlan &host = out[std::size_t(to)];
			host.merged.push_back(plan[i].id);
			host.merged.insert(host.merged.end(), plan[i].merged.begin(), plan[i].merged.end());
			host.volume += plan[i].volume;
			host.parts += plan[i].parts;
			into[i] = to;
			continue;
		}
		into[i] = int(out.size());
		out.push_back(plan[i]);
		out.back().parent = i == 0 ? 0 : into[std::size_t(plan[i].parent)];
	}
	return out;
}

Filling Build::filling(const std::vector<std::pair<Cell, Fill>> &marks) const {
	Filling out;
	out.volumes = volumes();
	out.kinds.assign(out.volumes.list.size(), Fill::kRoom);
	for (const auto &[cell, kind] : marks) {
		const std::int32_t v = out.volumes.at(cell);
		if (v >= 0) {
			out.kinds[std::size_t(v)] = std::max(out.kinds[std::size_t(v)], kind);
		}
	}
	return out;
}

std::vector<Point> Build::volume_edges(const Volumes &volumes, int volume, bool outer) const {
	Mesh walls = volume_mesh(volumes, volume, outer);
	for (std::size_t i = 0; i < walls.points.size(); ++i) { // on the walls, where they meet
		walls.points[i] = walls.points[i] - walls.normals[i] * (kLift * kCell);
	}
	return edges_of(walls);
}

std::vector<Point> Build::edges_of(const Mesh &mesh) {
	// Every side of every triangle, on its line: where along it, the triangle's way (its normal) and
	// on which side of the line it lies. Where, along a line, each way has as many triangles on one
	// side as on the other, it is inside a flat face; elsewhere it is an edge. So triangles of
	// other sizes meeting along a line (one long side against two short ones) still join.
	constexpr float kSnap = 1e4f; // a tenth of a millimetre
	using Key = std::array<std::int64_t, 6>; // the line: its way and where it passes nearest 0
	using Way = std::array<std::int64_t, 3>;
	struct Side {
		float from, to;
		Way normal;
		int sign;
	};
	const auto snap = [&](float x) { return std::int64_t(std::llround(double(x) * kSnap)); };
	std::map<Key, std::pair<Point, std::vector<Side>>> lines;
	for (std::size_t i = 0; i + 2 < mesh.indices.size(); i += 3) {
		const Point corner[3] = { mesh.points[std::size_t(mesh.indices[i])], mesh.points[std::size_t(mesh.indices[i + 1])],
			mesh.points[std::size_t(mesh.indices[i + 2])] };
		const Point cross = (corner[1] - corner[0]).cross(corner[2] - corner[0]);
		if (cross.length() < 1e-9f) {
			continue;
		}
		const Point n = cross.normalized();
		for (int k = 0; k < 3; ++k) {
			const Point p = corner[k], q = corner[(k + 1) % 3], r = corner[(k + 2) % 3];
			Point way = (q - p).normalized();
			if (way.x < -1e-6f || (std::fabs(way.x) <= 1e-6f && (way.y < -1e-6f || (std::fabs(way.y) <= 1e-6f && way.z < 0)))) {
				way = way * -1.0f;
			}
			const Point nearest = p - way * way.dot(p);
			auto &line = lines[Key{ snap(way.x), snap(way.y), snap(way.z), snap(nearest.x), snap(nearest.y), snap(nearest.z) }];
			line.first = way;
			const float a = way.dot(p), b = way.dot(q);
			line.second.push_back({ std::min(a, b), std::max(a, b), Way{ snap(n.x), snap(n.y), snap(n.z) }, (r - p).dot(n.cross(way)) > 0 ? 1 : -1 });
		}
	}
	std::vector<Point> out;
	for (const auto &[key, line] : lines) {
		const Point way = line.first;
		const Point nearest{ float(key[3]) / kSnap, float(key[4]) / kSnap, float(key[5]) / kSnap };
		std::vector<float> stops;
		for (const Side &side : line.second) {
			stops.push_back(side.from);
			stops.push_back(side.to);
		}
		std::sort(stops.begin(), stops.end());
		stops.erase(std::unique(stops.begin(), stops.end(), [](float a, float b) { return std::fabs(a - b) < 1e-4f; }), stops.end());
		float start = 0;
		bool open = false;
		for (std::size_t s = 0; s + 1 < stops.size(); ++s) {
			const float middle = 0.5f * (stops[s] + stops[s + 1]);
			std::map<Way, int> balance;
			for (const Side &side : line.second) {
				if (side.from < middle && side.to > middle) {
					balance[side.normal] += side.sign;
				}
			}
			const bool edge = std::any_of(balance.begin(), balance.end(), [](const auto &one) { return one.second != 0; });
			if (edge && !open) {
				start = stops[s];
				open = true;
			}
			if (open && (!edge || s + 2 == stops.size())) {
				out.push_back(nearest + way * start);
				out.push_back(nearest + way * (edge ? stops[s + 1] : stops[s]));
				open = false;
			}
		}
	}
	return out;
}

DrySpaces Build::dry_spaces(const Volumes &volumes) const {
	DrySpaces out;
	if (volumes.list.empty()) {
		return out;
	}
	Cell low = volumes.list.front().low, high = volumes.list.front().high;
	for (const Volumes::One &one : volumes.list) {
		low = { std::min(low.x, one.low.x), std::min(low.y, one.low.y), std::min(low.z, one.low.z) };
		high = { std::max(high.x, one.high.x), std::max(high.y, one.high.y), std::max(high.z, one.high.z) };
	}
	low = low - Cell{ 1, 1, 1 }; // cells of the walls may be partly of a space
	high = high + Cell{ 1, 1, 1 };
	const Cell size = high + Cell{ 1, 1, 1 } - low;
	const std::size_t cells = std::size_t(size.x) * std::size_t(size.y) * std::size_t(size.z);
	const int parts = cells <= kMostFineDryCells ? 2 : 1; // to a cell, along each side
	constexpr int kFine = Volumes::kFine;
	const int wide = kFine / parts; // small cells to one of them
	out.step = kCell / float(parts);
	out.low[0] = float(low.x) * kCell, out.low[1] = float(low.y) * kCell, out.low[2] = float(low.z) * kCell;
	out.size[0] = size.x * parts, out.size[1] = size.y * parts, out.size[2] = size.z * parts;
	out.dry.assign(cells * std::size_t(parts * parts * parts), 0);
	const auto dry_at = [&](const Cell &c, int px, int py, int pz) {
		const std::int32_t label = volumes.at(c);
		const Cell in = c - volumes.low;
		if (in.x < 0 || in.y < 0 || in.z < 0 || in.x >= volumes.size.x || in.y >= volumes.size.y || in.z >= volumes.size.z) {
			return false;
		}
		const auto mixed = volumes.mixed.find(std::size_t(in.x) + std::size_t(volumes.size.x) * (std::size_t(in.y) + std::size_t(volumes.size.y) * std::size_t(in.z)));
		if (mixed == volumes.mixed.end()) {
			return label >= 0;
		}
		// Partly wall: of a space where more of its air is than of the outside's.
		int inside = 0, outside = 0;
		for (int z = 0; z < wide; ++z) {
			for (int y = 0; y < wide; ++y) {
				for (int x = 0; x < wide; ++x) {
					const std::int32_t l = volumes.fine[std::size_t(mixed->second)][std::size_t(px * wide + x + kFine * (py * wide + y + kFine * (pz * wide + z)))];
					inside += l >= 0 ? 1 : 0;
					outside += l == Volumes::kOutside ? 1 : 0;
				}
			}
		}
		return inside > outside;
	};
	std::size_t i = 0;
	for (int z = 0; z < out.size[2]; ++z) {
		for (int y = 0; y < out.size[1]; ++y) {
			for (int x = 0; x < out.size[0]; ++x, ++i) {
				out.dry[i] = dry_at(low + Cell{ x / parts, y / parts, z / parts }, x % parts, y % parts, z % parts) ? 255 : 0;
			}
		}
	}
	return out;
}

} // namespace unp::building
