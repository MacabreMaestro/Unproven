#include "core/building/build.h"

#include <algorithm>
#include <cmath>
#include <map>

// Spaces closed off on every side (Volumes, build.h), and what they become in a vehicle.
//
// Air is followed from cell to cell, the way outer_faces() does it, but a side between two cells is
// closed where the faces of the parts on both sides of it cover it together: the slope of a wedge
// pressed against the slope of another, a small servo's foot beside a block. Cells that parts fill
// completely take no air. Whatever air the outside doesn't reach is a space, one for each group of
// cells that air connects.
namespace unp::building {

namespace {

constexpr float kClose = 1e-3f;
constexpr int kSamples = 4; // per axis, in a cell, to tell how much of it parts fill

using Flat = std::vector<std::pair<float, float>>; // a convex outline on a plane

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

// Pipes and controls: to the physics and to the editor their whole box, so they close it as a box.
bool fills_box(const Part &part) { return part.form().solid || part.form().seals_box; }

// `poly` cut by the line where a * x + b * y = c, keeping where it is more.
Flat cut(const Flat &poly, float a, float b, float c) {
	Flat kept;
	for (std::size_t i = 0; i < poly.size(); ++i) {
		const auto p = poly[i], q = poly[(i + 1) % poly.size()];
		const float dp = a * p.first + b * p.second - c;
		const float dq = a * q.first + b * q.second - c;
		if (dp >= 0) {
			kept.push_back(p);
		}
		if ((dp >= 0) != (dq >= 0)) {
			const float t = dp / (dp - dq);
			kept.push_back({ p.first + (q.first - p.first) * t, p.second + (q.second - p.second) * t });
		}
	}
	return kept;
}

float area(const Flat &poly) {
	float twice = 0;
	for (std::size_t i = 0; i < poly.size(); ++i) {
		const auto p = poly[i], q = poly[(i + 1) % poly.size()];
		twice += p.first * q.second - q.first * p.second;
	}
	return std::abs(twice) * 0.5f;
}

// What two convex outlines have in common.
float common(Flat a, const Flat &b) {
	if (b.size() < 3) {
		return 0;
	}
	const float turn = (b[1].first - b[0].first) * (b[2].second - b[0].second) - (b[1].second - b[0].second) * (b[2].first - b[0].first);
	const float sign = turn >= 0 ? 1.0f : -1.0f;
	for (std::size_t i = 0; i < b.size() && a.size() >= 3; ++i) {
		const auto p = b[i], q = b[(i + 1) % b.size()];
		// The inner side of the edge p -> q.
		const float nx = -(q.second - p.second) * sign, ny = (q.first - p.first) * sign;
		a = cut(a, nx, ny, nx * p.first + ny * p.second);
	}
	return a.size() >= 3 ? area(a) : 0;
}

// A flat outline (cells) on a plane across `axis`, within the square from (low_a, low_b), one cell across.
Flat in_square(const std::vector<Point> &points, const Point &shift, int axis, float low_a, float low_b) {
	const int a = (axis + 1) % 3, b = (axis + 2) % 3;
	Flat poly;
	for (const Point &p : points) {
		poly.push_back({ p[a] + shift[a], p[b] + shift[b] });
	}
	const float edges[4][3] = { { 1, 0, low_a }, { -1, 0, -(low_a + 1) }, { 0, 1, low_b }, { 0, -1, -(low_b + 1) } };
	for (const auto &edge : edges) {
		poly = cut(poly, edge[0], edge[1], edge[2]);
		if (poly.size() < 3) {
			return {};
		}
	}
	return poly;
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
	const Point lift = normal * 0.03f; // a little inside the wall, off its face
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
		const Point p = (from + dir * float(i)) * (1.0f / kCell);
		const std::int32_t v = at({ int(std::floor(p.x)), int(std::floor(p.y)), int(std::floor(p.z)) });
		if (v >= 0) {
			return v;
		}
	}
	return -1;
}

bool Build::side_closed(const Cell &cell, int side) const {
	const int axis = side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
	const Cell next = cell + side_step(side);
	const float plane = float(cell[axis] + side % 2);
	const float low_a = float(cell[a]), low_b = float(cell[b]);
	std::vector<Flat> mine, theirs; // on the side, of the parts in `cell` and in `next`
	bool covered = false;
	const auto gather = [&](const Cell &in, int facing, std::vector<Flat> &out) {
		each_in(in, [&](const Spot &spot) {
			if (covered) {
				return;
			}
			const Part &part = m_parts.at(spot);
			if (fills_box(part)) {
				covered = true; // (`in` is one of its cells)
				return;
			}
			for (const Face &face : part.turned().faces) {
				if (face.side != facing || face.moving || std::abs(face.points[0][axis] + float(spot.at[axis]) - plane) > kClose) {
					continue;
				}
				Flat flat = in_square(face.points, to_point(spot.at), axis, low_a, low_b);
				if (!flat.empty()) {
					out.push_back(std::move(flat));
				}
			}
		});
	};
	gather(cell, side, mine);
	gather(next, side ^ 1, theirs);
	if (covered) {
		return true;
	}
	// Faces of one side never overlap (parts don't), so what they cover together is the sum of
	// both less what the two have in common.
	float sum = 0;
	for (const Flat &f : mine) {
		sum += area(f);
	}
	for (const Flat &f : theirs) {
		sum += area(f);
	}
	if (sum < 1.0f - kClose) {
		return false;
	}
	for (const Flat &f : mine) {
		for (const Flat &g : theirs) {
			sum -= common(f, g);
		}
	}
	return sum > 1.0f - kClose;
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
	const auto inside = [&](const Cell &c) {
		return c.x >= low.x && c.y >= low.y && c.z >= low.z && c.x < low.x + size.x && c.y < low.y + size.y && c.z < low.z + size.z;
	};

	// How much of each cell parts leave empty, in samples: none for a full one.
	constexpr int kAll = kSamples * kSamples * kSamples;
	std::vector<std::uint8_t> empty(total, std::uint8_t(kAll));
	std::vector<bool> has(total, false);
	for (const auto &[spot, part] : m_parts) {
		each_cell(spot.at, part.turned().size, [&](const Cell &c) { has[index(c)] = true; });
	}
	for (const auto &[spot, part] : m_parts) {
		each_cell(spot.at, part.turned().size, [&](const Cell &c) {
			std::uint8_t &left = empty[index(c)];
			if (left != kAll) {
				return; // done when its first part was
			}
			int count = 0;
			for (int i = 0; i < kAll; ++i) {
				const Point p = to_point(c) + Point{ (float(i % kSamples) + 0.5f) / kSamples, (float((i / kSamples) % kSamples) + 0.5f) / kSamples, (float(i / (kSamples * kSamples)) + 0.5f) / kSamples };
				bool in = false;
				each_in(c, [&](const Spot &other_spot) {
					if (in) {
						return;
					}
					const Part &other = m_parts.at(other_spot);
					if (fills_box(other)) {
						in = true;
						return;
					}
					const Point local = p - to_point(other_spot.at);
					for (const Piece &piece : other.turned().pieces) {
						if (piece.moving) {
							continue;
						}
						bool within = true;
						for (const Piece::Plane &plane : piece.planes) {
							within = within && plane.normal.dot(local) <= plane.offset + kClose;
						}
						in = in || within;
					}
				});
				count += in ? 0 : 1;
			}
			left = std::uint8_t(count);
		});
	}
	const auto open_between = [&](const Cell &c, int side) {
		const Cell n = c + side_step(side);
		if (!has[index(c)] && !has[index(n)]) {
			return true;
		}
		return !side_closed(c, side);
	};

	// Outside air, from a corner of the box around everything (always empty).
	constexpr std::int32_t kUnknown = -3;
	out.label.assign(total, kUnknown);
	std::vector<Cell> open{ low };
	out.label[0] = Volumes::kOutside;
	while (!open.empty()) {
		const Cell c = open.back();
		open.pop_back();
		for (int side = 0; side < kSides; ++side) {
			const Cell n = c + side_step(side);
			if (!inside(n) || out.label[index(n)] != kUnknown || empty[index(n)] == 0 || !open_between(c, side)) {
				continue;
			}
			out.label[index(n)] = Volumes::kOutside;
			open.push_back(n);
		}
	}
	// What is left of the air: spaces. (Cells are gone through by z, then y, then x: so a space's
	// first cell is the first of them.)
	for (std::size_t i = 0; i < total; ++i) {
		if (out.label[i] != kUnknown) {
			continue;
		}
		if (empty[i] == 0) {
			out.label[i] = Volumes::kWall;
			continue;
		}
		const std::int32_t id = std::int32_t(out.list.size());
		const Cell first{ low.x + int(i % std::size_t(size.x)), low.y + int((i / std::size_t(size.x)) % std::size_t(size.y)), low.z + int(i / (std::size_t(size.x) * std::size_t(size.y))) };
		Volumes::One one;
		one.first = one.low = one.high = first;
		out.list.push_back(one);
		out.label[i] = id;
		open = { first };
		while (!open.empty()) {
			const Cell c = open.back();
			open.pop_back();
			for (int side = 0; side < kSides; ++side) {
				const Cell n = c + side_step(side);
				if (!inside(n) || out.label[index(n)] != kUnknown || empty[index(n)] == 0 || !open_between(c, side)) {
					continue;
				}
				out.label[index(n)] = id;
				open.push_back(n);
			}
		}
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
		one.space += cell_space * (own ? 1.0f : float(empty[i]) / float(kAll));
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
	// A cell that is taken in: of the space, or with nothing in it but what stands in it or its own walls.
	const auto taken = [&](const Cell &c) {
		if (volumes.at(c) == volume) {
			return true;
		}
		bool any = false, all = true;
		each_in(c, [&](const Spot &spot) {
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
		const bool taken_in = outer && own_wall(spot);
		const Part &part = m_parts.at(spot);
		const Turned &turned = part.turned();
		const Point at = to_point(spot.at);
		for (const Face &face : turned.faces) {
			const float body = body_key(part.body_of(face.moving));
			std::vector<Point> placed;
			for (const Point &p : face.points) {
				placed.push_back(p + at);
			}
			if (face.side >= 0) {
				// Each square of it in front of a cell of the space (taken in: in front of one that isn't).
				const int axis = face.side / 2, a = (axis + 1) % 3, b = (axis + 2) % 3;
				const float plane = placed[0][axis];
				float low_a = 1e9f, high_a = -1e9f, low_b = 1e9f, high_b = -1e9f;
				for (const Point &p : placed) {
					low_a = std::min(low_a, p[a]), high_a = std::max(high_a, p[a]);
					low_b = std::min(low_b, p[b]), high_b = std::max(high_b, p[b]);
				}
				for (int i = int(std::floor(low_a + kClose)); i < int(std::ceil(high_a - kClose)); ++i) {
					for (int k = int(std::floor(low_b + kClose)); k < int(std::ceil(high_b - kClose)); ++k) {
						Cell front;
						front[axis] = int(std::lround(plane)) - (face.side % 2 ? 0 : 1);
						front[a] = i;
						front[b] = k;
						if (taken_in ? taken(front) : volumes.at(front) != volume) {
							continue;
						}
						Point low_corner = to_point(front), high_corner = to_point(front) + Point{ 1, 1, 1 };
						low_corner[axis] = high_corner[axis] = plane;
						low_corner[axis] -= 0.5f; // (the plane itself is kept)
						high_corner[axis] += 0.5f;
						const std::vector<Point> piece = in_box(placed, low_corner, high_corner);
						if (!piece.empty()) {
							add_polygon(mesh, piece, face.normal, body);
						}
					}
				}
			} else {
				// A slope inside its box: its piece in each of its cells that is of the space (taken
				// in: that is outside it).
				each_cell(spot.at, turned.size, [&](const Cell &c) {
					if (taken_in ? volumes.at(c) == volume : volumes.at(c) != volume) {
						return;
					}
					const std::vector<Point> piece = in_box(placed, to_point(c), to_point(c) + Point{ 1, 1, 1 });
					if (!piece.empty()) {
						add_polygon(mesh, piece, face.normal, body);
					}
				});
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

} // namespace unp::building
