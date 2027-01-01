#include "core/building/build.h"

#include <algorithm>
#include <cmath>
#include <map>
#include <tuple>
#include <unordered_set>

// The collision shapes of a build. What is seen fills its cells exactly; what collides is kGive of a
// cell smaller on every surface, inside and out, so that a door fits its frame and somebody can walk
// through an opening as wide as they are.
//
// Blocks: every cell is cut into its middle and the seams to its neighbours. A middle is solid if its
// cell is; a seam only if all the cells around it are. What is left is exactly the solid with kGive
// taken off all round, however the cells are arranged, and it is made of boxes that are then joined.
//
// Everything else is convex pieces: each of their flat sides moves in by kGive, or out by as much
// where the build goes on behind it, so that it reaches into what is left of the neighbour.
// The inside face of a pane (glass) stays where it is, so that what collides is thick enough.
// Pieces in a row along a part's length are one; those that are boxes (flat panes, panels), side by
// side so that together they are a box, are one too: a sheet of glass is one shape.
namespace unp::building {

namespace {

struct Box {
	Cell low, high; // seams and middles: 2 * cell is its middle, 2 * cell + 1 the seam after it
};

int floor_half(int v) { return v >= 0 ? v / 2 : -((1 - v) / 2); }
float begin_of(int v) { return v % 2 == 0 ? float(floor_half(v)) + Build::kGive : float(floor_half(v)) + 1.0f - Build::kGive; }
float end_of(int v) { return v % 2 == 0 ? float(floor_half(v)) + 1.0f - Build::kGive : float(floor_half(v)) + 1.0f + Build::kGive; }

struct Flat {
	int a0, a1, b0, b1;
	bool operator<(const Flat &o) const { return std::tie(a0, a1, b0, b1) < std::tie(o.a0, o.a1, o.b0, o.b1); }
};

// Joins little cells into boxes: rows along the first axis, then sheets, then blocks.
std::vector<Box> join(const std::vector<Cell> &fine, int first) {
	const int x = first, y = (first + 1) % 3, z = (first + 2) % 3;
	std::vector<Cell> cells = fine;
	std::sort(cells.begin(), cells.end(), [&](const Cell &p, const Cell &q) {
		return p[z] != q[z] ? p[z] < q[z] : p[y] != q[y] ? p[y] < q[y] : p[x] < q[x];
	});
	std::vector<Box> out;
	std::map<Flat, int> sheets; // those that end in the layer before -> where they begin
	int before = 0;
	const auto close = [&](const Flat &flat, int from, int to) {
		Box box;
		box.low[x] = flat.a0, box.high[x] = flat.a1;
		box.low[y] = flat.b0, box.high[y] = flat.b1;
		box.low[z] = from, box.high[z] = to;
		out.push_back(box);
	};
	std::size_t i = 0;
	while (i < cells.size()) {
		const int layer = cells[i][z];
		std::vector<Flat> done;
		std::map<std::pair<int, int>, int> rows; // (a0, a1) -> b0, ending in the row before
		int last = 0;
		while (i < cells.size() && cells[i][z] == layer) {
			const int row = cells[i][y];
			std::map<std::pair<int, int>, int> now;
			while (i < cells.size() && cells[i][z] == layer && cells[i][y] == row) {
				const int a0 = cells[i][x];
				int a1 = a0;
				++i;
				while (i < cells.size() && cells[i][z] == layer && cells[i][y] == row && cells[i][x] == a1 + 1) {
					++a1;
					++i;
				}
				const auto known = rows.find({ a0, a1 });
				const bool goes_on = known != rows.end() && last == row - 1;
				now[{ a0, a1 }] = goes_on ? known->second : row;
				if (goes_on) {
					rows.erase(known);
				}
			}
			for (const auto &[span, b0] : rows) {
				done.push_back({ span.first, span.second, b0, last });
			}
			rows = now;
			last = row;
		}
		for (const auto &[span, b0] : rows) {
			done.push_back({ span.first, span.second, b0, last });
		}
		std::map<Flat, int> here;
		for (const Flat &flat : done) {
			const auto known = sheets.find(flat);
			const bool goes_on = known != sheets.end() && before == layer - 1;
			here[flat] = goes_on ? known->second : layer;
			if (goes_on) {
				sheets.erase(known);
			}
		}
		for (const auto &[flat, from] : sheets) {
			close(flat, from, before);
		}
		sheets = here;
		before = layer;
	}
	for (const auto &[flat, from] : sheets) {
		close(flat, from, before);
	}
	return out;
}

struct Side {
	Point normal;
	float offset;
};

// The corners of what lies behind all the sides.
std::vector<Point> corners(const std::vector<Side> &sides) {
	std::vector<Point> out;
	for (std::size_t i = 0; i < sides.size(); ++i) {
		for (std::size_t j = i + 1; j < sides.size(); ++j) {
			for (std::size_t k = j + 1; k < sides.size(); ++k) {
				const Point jk = sides[j].normal.cross(sides[k].normal);
				const float det = sides[i].normal.dot(jk);
				if (std::fabs(det) < 1e-4f) {
					continue;
				}
				const Point p = (jk * sides[i].offset + sides[k].normal.cross(sides[i].normal) * sides[j].offset +
										sides[i].normal.cross(sides[j].normal) * sides[k].offset) *
						(1.0f / det);
				if (std::all_of(sides.begin(), sides.end(), [&](const Side &side) { return side.normal.dot(p) <= side.offset + 1e-3f; }) &&
						std::none_of(out.begin(), out.end(), [&](const Point &q) { return (p - q).length() < 1e-3f; })) {
					out.push_back(p);
				}
			}
		}
	}
	return out;
}

// Boxes (low, high) that together are a box become one, along each axis in turn.
void join_boxes(std::vector<std::pair<Point, Point>> &boxes) {
	constexpr float kSame = 1e-4f;
	for (int pass = 0; pass < 6; ++pass) {
		const int axis = pass % 3, a = (axis + 1) % 3, b = (axis + 2) % 3;
		std::sort(boxes.begin(), boxes.end(), [&](const auto &p, const auto &q) {
			const auto key = [&](const std::pair<Point, Point> &box) { return std::make_tuple(box.first[a], box.second[a], box.first[b], box.second[b], box.first[axis]); };
			return key(p) < key(q);
		});
		std::vector<std::pair<Point, Point>> out;
		for (const auto &box : boxes) {
			if (!out.empty()) {
				auto &last = out.back();
				const bool across = std::fabs(last.first[a] - box.first[a]) < kSame && std::fabs(last.second[a] - box.second[a]) < kSame &&
						std::fabs(last.first[b] - box.first[b]) < kSame && std::fabs(last.second[b] - box.second[b]) < kSame;
				if (across && box.first[axis] <= last.second[axis] + kSame) {
					last.second[axis] = std::max(last.second[axis], box.second[axis]);
					continue;
				}
			}
			out.push_back(box);
		}
		boxes = std::move(out);
	}
}

// A machine is one shape to the physics: its box; of an axle or a suspension arm, what is above its lowest part (which goes up
// and down); of a wheel, a round core well inside its tire, so that things don't go through it and
// it lies on its side or its back as it should. What it rolls on is found apart (physics/drive.h).
Solid machine_solid(const Cell &at, const Part &part) {
	const Turned &turned = part.turned();
	const Cell size = turned.size;
	const Point low{ float(at.x), float(at.y), float(at.z) };
	Solid out;
	Point from{ Build::kGive, Build::kGive, Build::kGive }, to{ float(size.x) - Build::kGive, float(size.y) - Build::kGive, float(size.z) - Build::kGive };
	float space = 1.0f; // cells
	if (part.form().drive == Drive::kWheel) {
		const Point axle = turned.shafts[1].way, middle = (turned.shafts[0].at + turned.shafts[1].at) * 0.5f;
		const int along = std::fabs(axle.x) > 0.5f ? 0 : std::fabs(axle.y) > 0.5f ? 1 : 2, a = (along + 1) % 3, b = (along + 2) % 3;
		constexpr int kSides = 12;
		const float radius = 0.5f * float(size[a]) * Build::kWheelCore, half = 0.5f * float(size[along]) - Build::kGive;
		out.box = false;
		for (int i = 0; i < kSides; ++i) {
			const float angle = 6.2831853f * (float(i) + 0.5f) / float(kSides);
			for (const float side : { -half, half }) {
				Point p = middle + low;
				p[along] += side;
				p[a] += radius * std::cos(angle);
				p[b] += radius * std::sin(angle);
				out.points.push_back(p * kCell);
			}
		}
		space = 3.0f * radius * radius * 2.0f * half; // of twelve sides
	} else {
		if (part.form().drive == Drive::kAxle || part.form().drive == Drive::kArm) {
			const Point up = turn_point(part.turn, Point{ 0, 1, 0 });
			for (int axis = 0; axis < 3; ++axis) {
				from[axis] = up[axis] > 0.5f ? Build::kAxleClear : from[axis];
				to[axis] = up[axis] < -0.5f ? float(size[axis]) - Build::kAxleClear : to[axis];
			}
		}
		out.middle = (from + to) * (0.5f * kCell) + low * kCell;
		out.half = (to - from) * (0.5f * kCell);
		space = (to.x - from.x) * (to.y - from.y) * (to.z - from.z);
	}
	out.density = part.mass() / (space * kCell * kCell * kCell);
	return out;
}

// Engines and manifolds: their crankcase, and each cylinder a box. Those alike in a row along their shaft are one.
void add_engines(std::vector<std::pair<Spot, const Part *>> &engines, std::vector<Solid> &out) {
	const auto along = [](const Part &part) { // (of a manifold, the axis its crankshaft is along)
		const Point way = turn_point(part.turn, { 0, 0, 1 });
		return std::fabs(way.x) > 0.5f ? 0 : std::fabs(way.y) > 0.5f ? 1 : 2;
	};
	const auto key = [&](const std::pair<Spot, const Part *> &one) {
		const int axis = along(*one.second), a = (axis + 1) % 3, b = (axis + 2) % 3;
		return std::tuple{ one.second->shape, one.second->turn, one.second->setup, one.first.at[a], one.first.at[b], one.first.at[axis] };
	};
	std::sort(engines.begin(), engines.end(), [&](const auto &p, const auto &q) { return key(p) < key(q); });
	for (std::size_t i = 0; i < engines.size();) {
		const auto &[spot, part] = engines[i];
		const int axis = along(*part), a = (axis + 1) % 3, b = (axis + 2) % 3;
		const Turned &turned = part->turned();
		const int length = turned.size[axis];
		std::size_t end = i + 1;
		while (end < engines.size() && engines[end].second->shape == part->shape && engines[end].second->turn == part->turn && engines[end].second->setup == part->setup &&
				engines[end].first.at[a] == spot.at[a] && engines[end].first.at[b] == spot.at[b] && engines[end].first.at[axis] == spot.at[axis] + int(end - i) * length) {
			++end;
		}
		const float more = float((int(end - i) - 1) * length);
		const Point low{ float(spot.at.x), float(spot.at.y), float(spot.at.z) };
		float space = 0; // m^3
		const std::size_t first = out.size();
		for (const Hull &hull : turned.hulls) {
			Point middle;
			for (const Point &p : hull.points) {
				middle = middle + p * (1.0f / float(hull.points.size()));
			}
			float from = 1e9f, to = -1e9f, thick = 1e9f;
			for (const Point &normal : hull.normals) { // how far it reaches each way
				float most = 0;
				for (const Point &p : hull.points) {
					most = std::max(most, std::fabs(normal.dot(p - middle)));
				}
				thick = std::fabs(normal[axis]) > 0.9f ? thick : std::min(thick, most);
			}
			const float shrink = std::max(0.2f, 1.0f - Build::kGive / std::max(thick, 1e-3f)); // about kGive smaller all round
			Solid solid;
			solid.box = false;
			for (const Point &p : hull.points) {
				Point q = middle + (p - middle) * shrink;
				const bool far = p[axis] > middle[axis];
				q[axis] = far ? p[axis] - Build::kGive + more : p[axis] + Build::kGive;
				from = std::min(from, q[axis]);
				to = std::max(to, q[axis]);
				solid.points.push_back((q + low) * kCell);
			}
			// Its volume: that of its outline across the shaft, as long as it is.
			float area = 0;
			for (const Piece &piece : turned.pieces) {
				for (const Piece::Plane &plane : piece.planes) {
					if (std::fabs(plane.normal[axis]) > 0.9f && std::all_of(plane.points.begin(), plane.points.end(), [&](const Point &p) {
							return std::any_of(hull.points.begin(), hull.points.end(), [&](const Point &q) { return (p - q).length() < 1e-3f; });
						})) {
						Point twice;
						for (std::size_t k = 2; k < plane.points.size(); ++k) {
							twice = twice + (plane.points[k - 1] - plane.points[0]).cross(plane.points[k] - plane.points[0]);
						}
						area = std::max(area, 0.5f * twice.length());
					}
				}
			}
			space += area * shrink * shrink * (to - from) * kCell * kCell * kCell;
			out.push_back(std::move(solid));
		}
		float mass = 0;
		for (std::size_t k = i; k < end; ++k) {
			mass += engines[k].second->mass();
		}
		for (std::size_t k = first; k < out.size(); ++k) {
			out[k].density = mass / std::max(space, 1e-6f);
		}
		i = end;
	}
}

} // namespace

std::vector<Solid> Build::body_solids(const std::vector<BodyPlan> &plan, int body, const Filling *filling) const {
	std::vector<Solid> out;
	const BodyPlan &own = plan[std::size_t(body)];
	// What stands in a filled space of this body is inside its solid, and has no shapes of its own
	// (but for joints, which turn other bodies).
	const auto filled_over = [&](const Spot &spot, const Part &part) {
		if (filling == nullptr || part.is_joint() || !own.has(part.body)) {
			return false;
		}
		const auto standing = filling->volumes.standing.find(spot);
		return standing != filling->volumes.standing.end() && filling->fills(standing->second) &&
				own.has(filling->volumes.list[std::size_t(standing->second)].body);
	};

	std::map<int, std::unordered_set<Cell, CellHash>> solid; // by material (Part::material): boxes join only those of one
	struct Wedged { // a convex piece of a part
		Cell at;
		const Part *part;
		const Piece *piece;
	};
	std::vector<Wedged> pieces;
	std::vector<std::pair<Spot, const Part *>> engines;
	for (const auto &[spot, part] : m_parts) {
		const Cell &at = spot.at;
		const bool mine = own.has(part.body);
		// A frame: the glass it is on collides. A ladder: nothing does (it is climbed: the game holds
		// a climber to it).
		if (filled_over(spot, part) || part.form().frame || part.form().ladder >= 0) {
			continue;
		}
		if (part.form().drive != Drive::kNone && part.form().drive != Drive::kSeat) {
			if (mine && (part.form().drive == Drive::kEngine || part.form().drive == Drive::kManifold)) {
				engines.push_back({ spot, &part });
			} else if (mine) {
				out.push_back(machine_solid(at, part));
			}
			continue;
		}
		if (part.form().solid || part.form().box_collision) { // what is a box to the physics
			// A heavy duty hinge's head is boxes of its own (Turned::head_low, head_high); with a base
			// box, what is in neither is no one's.
			const Turned &turned = part.turned();
			const bool headed = part.is_joint() && turned.has_head_box(), based = headed && turned.has_base_box();
			const auto inside = [](const Point &p, const Point &low, const Point &high) {
				return p.x > low.x && p.x < high.x && p.y > low.y && p.y < high.y && p.z > low.z && p.z < high.z;
			};
			const Cell size = turned.size, low = at;
			for (int z = 0; z < size.z; ++z) {
				for (int y = 0; y < size.y; ++y) {
					for (int x = 0; x < size.x; ++x) {
						const Point middle{ float(x) + 0.5f, float(y) + 0.5f, float(z) + 0.5f };
						const bool head = headed && inside(middle, turned.head_low, turned.head_high);
						if (!head && based && !inside(middle, turned.base_low, turned.base_high)) {
							continue;
						}
						if (head ? own.has(part.head) : mine) {
							solid[part.material].insert(low + Cell{ x, y, z });
						}
					}
				}
			}
			continue;
		}
		// Stairs are their ramp (Piece::ramp) to the physics, not what is seen of them.
		const bool ramped = part.form().stair >= 0;
		for (const Piece &piece : part.turned().pieces) {
			if (piece.ramp == ramped && piece.apart == 0 && (piece.moving && part.is_joint() ? own.has(part.head) : mine)) {
				pieces.push_back({ at, &part, &piece });
			}
		}
	}

	add_engines(engines, out);

	// A filled space of this body: every cell of it, but those where something of another body or
	// a joint is (a door's leaf, the head of a servo), which keep their room to move. Its cells join
	// those of its walls, so a room becomes one box with them, or a few.
	if (filling != nullptr) {
		const Volumes &v = filling->volumes;
		for (std::size_t i = 0; i < v.label.size(); ++i) {
			const std::int32_t l = v.label[i];
			if (!filling->fills(l) || !own.has(v.list[std::size_t(l)].body)) {
				continue;
			}
			const Cell c{ v.low.x + int(i % std::size_t(v.size.x)), v.low.y + int((i / std::size_t(v.size.x)) % std::size_t(v.size.y)),
				v.low.z + int(i / (std::size_t(v.size.x) * std::size_t(v.size.y))) };
			bool free = true;
			each_in(c, [&](const Spot &spot) {
				const Part &part = m_parts.at(spot);
				free = free && own.has(part.body) && !part.is_joint();
			});
			if (free) {
				solid[0].insert(c);
			}
		}
	}

	// Each cell has the seams toward its neighbours further along each axis, whatever they are made of,
	// so boxes of two materials meet with no gap.
	const auto anything = [&](const Cell &c) {
		return std::any_of(solid.begin(), solid.end(), [&](const auto &one) { return one.second.count(c) > 0; });
	};
	for (const auto &[material, cells] : solid) {
		std::vector<Cell> fine;
		fine.reserve(cells.size() * 4);
		for (const Cell &c : cells) {
			bool next[8];
			for (int i = 0; i < 8; ++i) {
				const Cell there = c + Cell{ i & 1, (i >> 1) & 1, (i >> 2) & 1 };
				next[i] = cells.count(there) > 0 || (solid.size() > 1 && anything(there));
			}
			for (int i = 0; i < 8; ++i) {
				bool all = true;
				for (int k = 0; k < 8; ++k) {
					all &= (k & ~i) != 0 || next[k]; // every neighbour the seam touches
				}
				if (all) {
					fine.push_back({ 2 * c.x + (i & 1), 2 * c.y + ((i >> 1) & 1), 2 * c.z + ((i >> 2) & 1) });
				}
			}
		}
		std::vector<Box> boxes = join(fine, 0);
		for (int first = 1; first < 3 && fine.size() < 600000; ++first) { // whichever way gives the fewest
			std::vector<Box> other = join(fine, first);
			if (other.size() < boxes.size()) {
				boxes = std::move(other);
			}
		}
		for (const Box &box : boxes) {
			Solid one;
			one.density = material_density(material);
			for (int axis = 0; axis < 3; ++axis) {
				const float a = begin_of(box.low[axis]) * kCell, b = end_of(box.high[axis]) * kCell;
				one.middle[axis] = 0.5f * (a + b);
				one.half[axis] = 0.5f * (b - a);
			}
			out.push_back(one);
		}
	}

	// Pieces in a row, like the parts of a long slope, are one. What they have in common (the last:
	// the material):
	using Kind = std::tuple<int, int, const Piece *, std::uint32_t, int, int, int>;
	struct Row {
		int along;           // where it begins
		Wedged piece;
		std::uint32_t behind; // sides where the build goes on
	};
	std::map<Kind, std::vector<Row>> rows;
	std::map<int, std::vector<std::pair<Point, Point>>> flat; // pieces that are boxes (metres), by material
	int loose = 0;
	for (const Wedged &wedged : pieces) {
		const Turned &turned = wedged.part->turned();
		std::uint32_t behind = 0, ends = 0;
		for (std::size_t i = 0; i < wedged.piece->planes.size(); ++i) {
			const Piece::Plane &plane = wedged.piece->planes[i];
			if (plane.side < 0) {
				continue;
			}
			Face face;
			face.side = plane.side;
			face.points = plane.points;
			face.moving = wedged.piece->moving;
			if (hidden(Spot{ wedged.at, wedged.part->turn }, *wedged.part, face)) {
				behind |= 1u << i;
			}
			if (plane.side / 2 == turned.run_axis) {
				ends |= 1u << i;
			}
		}
		const int run = turned.run_axis;
		const int a = run < 0 ? ++loose : wedged.at[(run + 1) % 3], b = run < 0 ? 0 : wedged.at[(run + 2) % 3];
		rows[{ run, run < 0 ? 0 : turned.size[run], wedged.piece, behind & ~ends, a, b, int(wedged.part->material) }].push_back({ run < 0 ? 0 : wedged.at[run], wedged, behind });
	}
	for (auto &[kind, list] : rows) {
		const int run = std::get<0>(kind), step = std::get<1>(kind);
		std::sort(list.begin(), list.end(), [](const Row &p, const Row &q) { return p.along < q.along; });
		for (std::size_t i = 0; i < list.size();) {
			std::size_t last = i;
			while (run >= 0 && last + 1 < list.size() && list[last + 1].along == list[last].along + step) {
				++last;
			}
			const Cell at = list[i].piece.at;
			std::vector<Side> sides;
			// The box of the row, its far end where the last piece ends. Moving a side out lets the
			// sides next to it reach further too (a corner's tip would rise above its top when its
			// side lies against another part), so each side of the box that the piece has no face on
			// bounds it, kGive inside. Not a stair's wedges: they are as they are (Plane::kept), so the
			// wedges of a flight meet.
			const bool exact = list[i].piece.piece->ramp;
			Cell box = list[i].piece.part->turned().size;
			if (run >= 0) {
				box[run] += list[last].along - list[i].along;
			}
			for (int side = 0; side < kSides; ++side) {
				const bool used = std::any_of(list[i].piece.piece->planes.begin(), list[i].piece.piece->planes.end(), [&](const Piece::Plane &plane) { return plane.side == side; });
				if (!used && !exact) {
					Point normal;
					normal[side / 2] = side % 2 ? 1.0f : -1.0f;
					sides.push_back({ normal, (side % 2 ? float(box[side / 2]) : 0.0f) - kGive });
				}
			}
			for (std::size_t k = 0; k < list[i].piece.piece->planes.size(); ++k) {
				const Piece::Plane &plane = list[i].piece.piece->planes[k];
				const bool far_end = run >= 0 && plane.side == run * 2 + 1;
				const std::uint32_t behind = far_end ? list[last].behind : list[i].behind;
				float offset = plane.offset + (plane.inner || plane.kept ? 0.0f : behind & (1u << k) ? kGive : -kGive);
				offset += far_end ? float(list[last].along - list[i].along) : 0.0f;
				sides.push_back({ plane.normal, offset });
			}
			Solid one;
			one.box = false;
			one.density = material_density(std::get<6>(kind));
			if (list[i].piece.piece->ramp) { // a stair's ramp weighs what its treads and sides do
				const Cell size = list[i].piece.part->turned().size;
				one.density *= list[i].piece.part->volume() / (0.5f * float(size.x * size.y * size.z));
				one.stairs = true;
			}
			for (const Point &p : corners(sides)) {
				one.points.push_back(Point{ p.x + float(at.x), p.y + float(at.y), p.z + float(at.z) } * kCell);
			}
			const bool boxy = std::all_of(sides.begin(), sides.end(), [](const Side &side) {
				return std::fabs(side.normal.x) > 0.9999f || std::fabs(side.normal.y) > 0.9999f || std::fabs(side.normal.z) > 0.9999f;
			});
			if (one.points.size() >= 4 && boxy) {
				Point low = one.points[0], high = one.points[0];
				for (const Point &p : one.points) {
					for (int axis = 0; axis < 3; ++axis) {
						low[axis] = std::min(low[axis], p[axis]);
						high[axis] = std::max(high[axis], p[axis]);
					}
				}
				flat[std::get<6>(kind)].push_back({ low, high });
			} else if (one.points.size() >= 4) {
				out.push_back(one);
			}
			i = last + 1;
		}
	}
	for (auto &[material, list] : flat) {
		join_boxes(list);
		for (const auto &[low, high] : list) {
			Solid one;
			one.density = material_density(material);
			one.middle = (low + high) * 0.5f;
			one.half = (high - low) * 0.5f;
			out.push_back(one);
		}
	}
	return out;
}

} // namespace unp::building
