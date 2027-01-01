#include "core/building/mirror.h"

#include "core/building/engines.h"

#include <algorithm>
#include <cmath>
#include <unordered_set>

namespace unp::building {

namespace {

constexpr float kClose = 1e-3f;

Standing standing_of(const Spot &at, const Part &part) { return { at.at, part.shape, at.turn, part.stretched() ? part.turned().size : Cell{}, part.setup }; }

// The part at an image's place that is the same.
const Part *find_same(const Build &build, const Standing &image, Spot &at) {
	const Part *found = nullptr;
	build.each_in(image.at, [&](const Spot &there) {
		if (found == nullptr && same_part(standing_of(there, *build.part(there)), image)) {
			found = build.part(there);
			at = there;
		}
	});
	return found;
}

// A rectangle on a side of its part's box, its edges along the grid.
bool is_square(const Face &face) {
	if (face.side < 0 || face.points.size() != 4) {
		return false;
	}
	for (std::size_t i = 0; i < 4; ++i) {
		const Point edge = face.points[(i + 1) % 4] - face.points[i];
		int along = 0;
		for (int axis = 0; axis < 3; ++axis) {
			along += std::fabs(edge[axis]) > kClose ? 1 : 0;
		}
		if (along != 1) {
			return false;
		}
	}
	return true;
}

void box_of(const std::vector<Point> &points, const Cell &at, Point &low, Point &high) {
	low = high = points[0];
	for (const Point &p : points) {
		for (int axis = 0; axis < 3; ++axis) {
			low[axis] = std::min(low[axis], p[axis]);
			high[axis] = std::max(high[axis], p[axis]);
		}
	}
	const Point shift{ float(at.x), float(at.y), float(at.z) };
	low = low + shift;
	high = high + shift;
}

float area_of(const std::vector<Point> &points) {
	Point sum;
	for (std::size_t i = 2; i < points.size(); ++i) {
		sum = sum + (points[i - 1] - points[0]).cross(points[i] - points[0]);
	}
	return sum.length() * 0.5f;
}

// Whether the faces on a side of a part's box reach all four of its corners: square to look at, whatever it
// is made up of (the top of a large servo: a round plate and what is round it).
bool is_whole(const Turned &part, int side) {
	if (side < 0) {
		return false;
	}
	const int a = (side / 2 + 1) % 3, b = (side / 2 + 2) % 3;
	int corners = 0; // bits
	for (const Face &face : part.faces) {
		for (const Point &p : face.points) {
			for (int corner = 0; corner < 4 && face.side == side; ++corner) {
				const float at_a = corner & 1 ? float(part.size[a]) : 0.0f, at_b = corner & 2 ? float(part.size[b]) : 0.0f;
				corners |= std::fabs(p[a] - at_a) < kClose && std::fabs(p[b] - at_b) < kClose ? 1 << corner : 0;
			}
		}
	}
	return corners == 15;
}

// The colour of a part in one turn that is where `paint` is in another it looks the same in.
int same_paint(const Shape &form, int from, int to, int paint) {
	for (int i = 0; i < form.paints; ++i) {
		if (form.same_paint[std::size_t(from)][std::size_t(i)] == paint) {
			return form.same_paint[std::size_t(to)][std::size_t(i)];
		}
	}
	return paint;
}

} // namespace

Cell Mirrors::across(const Cell &cell, int axis) const {
	Cell out = cell;
	out[axis] = at[axis] - cell[axis] - 1;
	return out;
}

Standing mirrored(const Standing &part, const Mirrors &mirrors, int axis) {
	const Shape::Mirror &image = shapes()[std::size_t(part.shape)].mirrors[std::size_t(part.turn)][std::size_t(axis)];
	Standing out = part;
	out.at[axis] = mirrors.at[axis] - part.at[axis] - part.box()[axis];
	out.shape = image.shape < 0 ? part.shape : image.shape;
	out.turn = image.turn;
	return out;
}

std::vector<Standing> images(const Standing &part, const Mirrors &mirrors) {
	std::vector<Standing> out{ part };
	for (int axis = 0; axis < 3; ++axis) {
		if (mirrors.on[std::size_t(axis)]) {
			for (std::size_t i = 0, count = out.size(); i < count; ++i) {
				out.push_back(mirrored(out[i], mirrors, axis));
			}
		}
	}
	return out;
}

bool same_part(const Standing &a, const Standing &b) {
	const Shape &form = shapes()[std::size_t(a.shape)];
	if (a.shape == b.shape && a.at == b.at && (form.drive == Drive::kEngine || form.drive == Drive::kManifold)) {
		// By where its cylinders and ports are, whichever way round it was put there.
		const Turned &one = turned_of(a.shape, a.turn, a.make()), &other = turned_of(b.shape, b.turn, b.make());
		if (one.size != other.size) {
			return false;
		}
		if (form.drive == Drive::kManifold) {
			return (one.ports[0].at - other.ports[0].at).length() < kClose * 10.0f && one.ports[0].way.dot(other.ports[0].way) > 0.99f;
		}
		const Point along = one.shafts[0].way;
		const Layout mine = layout_of(a.shape, a.turn, a.setup), theirs = layout_of(b.shape, b.turn, b.setup);
		return std::fabs(along.dot(other.shafts[0].way)) > 0.9f && mine.places == theirs.places && mine.cylinders == theirs.cylinders && mine.edge == theirs.edge;
	}
	return a.shape == b.shape && a.at == b.at && form.same[std::size_t(a.turn)] == form.same[std::size_t(b.turn)] && a.box() == b.box();
}

std::vector<std::vector<Placing>> plan_placing(const Build &build, const std::vector<std::vector<Standing>> &groups) {
	std::vector<std::vector<Placing>> out;
	Build placed; // the new ones so far, alone
	const auto put = [&](const Standing &one) {
		Part part;
		part.shape = std::uint16_t(one.shape);
		part.turn = std::uint8_t(one.turn);
		part.size = one.size;
		part.setup = one.setup;
		return placed.place(one.at, part);
	};
	const auto is_there = [](const Build &in, const Standing &one) {
		bool found = false;
		in.each_in(one.at, [&](const Spot &spot) { found = found || same_part(standing_of(spot, *in.part(spot)), one); });
		return found;
	};
	for (const std::vector<Standing> &group : groups) {
		std::vector<Placing> &fits = out.emplace_back(group.size());
		std::vector<Spot> added;
		bool blocked = false;
		for (std::size_t i = 0; i < group.size(); ++i) {
			const Standing &one = group[i];
			Placing &fit = fits[i];
			if (is_there(build, one) || is_there(placed, one)) {
				fit.fit = Fit::kThere;
				continue;
			}
			fit.why = build.why_not(one.at, one.shape, one.turn, one.make());
			const bool frame = shapes()[std::size_t(one.shape)].frame; // goes into glass, not beside it
			if (fit.why == Build::Refusal::kNone && !frame && !put(one)) {
				fit.why = Build::Refusal::kTaken;
				fit.by_new = true;
			}
			if (fit.why != Build::Refusal::kNone) {
				fit.fit = Fit::kBlocked;
				blocked = true;
			} else if (!frame) {
				added.push_back(one.spot());
			}
		}
		if (!blocked) {
			continue;
		}
		for (const Spot &spot : added) {
			placed.remove(spot);
		}
		for (Placing &fit : fits) {
			fit.fit = fit.fit == Fit::kFits ? Fit::kAlone : fit.fit;
		}
	}
	return out;
}

std::vector<Spot> reached(const Build &build, const std::vector<Spot> &from, const Mirrors &mirrors, Reach how) {
	std::vector<Spot> out;
	std::unordered_set<Spot, SpotHash> known;
	const auto add = [&](const Spot &spot) {
		if (known.insert(spot).second) {
			out.push_back(spot);
		}
	};
	for (const Spot &spot : from) {
		if (build.part(spot) != nullptr) {
			add(spot);
		}
	}
	if (!mirrors.any()) {
		return out;
	}
	for (const Spot &spot : from) {
		const Part *part = build.part(spot);
		if (part == nullptr) {
			continue;
		}
		const std::vector<Standing> all = images(standing_of(spot, *part), mirrors);
		for (std::size_t i = 1; i < all.size(); ++i) {
			const Standing &image = all[i];
			const Cell end = image.at + image.box();
			build.each_in(image.at, [&](const Spot &there) { // (a frame's glass is no part of its place)
				if (same_part(standing_of(there, *build.part(there)), image)) {
					add(there);
				}
			});
			for (const Spot &there : build.in_the_way(image.at, image.shape, image.turn, image.make())) {
				bool inside = true;
				const Cell there_end = there.at + build.part(there)->turned().size;
				for (int axis = 0; axis < 3; ++axis) {
					inside = inside && there.at[axis] >= image.at[axis] && there_end[axis] <= end[axis];
				}
				if (inside || how == Reach::kAll) {
					add(there);
				}
			}
		}
	}
	return out;
}

std::vector<std::pair<Spot, int>> mirrored_faces(const Build &build, const Spot &at, int paint, const Point &way, const Mirrors &mirrors) {
	std::vector<std::pair<Spot, int>> out;
	const Part *part = build.part(at);
	if (part == nullptr || paint < 0 || paint >= part->form().paints) {
		return out;
	}
	out.push_back({ at, paint });
	const auto add = [&](const Spot &spot, int which) {
		if (std::find(out.begin(), out.end(), std::pair{ spot, which }) == out.end()) {
			out.push_back({ spot, which });
		}
	};
	struct Image {
		Standing part;
		int paint = 0;
		std::array<bool, 3> flipped{};
	};
	std::vector<Image> all{ { standing_of(at, *part), paint, {} } };
	for (int axis = 0; axis < 3; ++axis) {
		if (!mirrors.on[std::size_t(axis)]) {
			continue;
		}
		for (std::size_t i = 0, count = all.size(); i < count; ++i) {
			Image image = all[i];
			const Shape &form = shapes()[std::size_t(image.part.shape)];
			image.paint = form.mirrors[std::size_t(image.part.turn)][std::size_t(axis)].paint[std::size_t(image.paint)];
			image.part = mirrored(image.part, mirrors, axis);
			image.flipped[std::size_t(axis)] = !image.flipped[std::size_t(axis)];
			all.push_back(image);
		}
	}
	for (std::size_t i = 1; i < all.size(); ++i) {
		const Image &image = all[i];
		bool same = false;
		build.each_in(image.part.at, [&](const Spot &there) {
			if (!same && same_part(standing_of(there, *build.part(there)), image.part)) {
				same = true;
				add(there, same_paint(build.part(there)->form(), image.part.turn, there.turn, image.paint));
			}
		});
		if (same) {
			continue;
		}
		Point looks = way;
		for (int axis = 0; axis < 3; ++axis) {
			looks[axis] = image.flipped[std::size_t(axis)] ? -looks[axis] : looks[axis];
		}
		const Turned &form = turned_of(image.part.shape, image.part.turn, image.part.make());
		for (const Face &face : form.faces) {
			const bool square = is_square(face);
			if (face.paint != image.paint || face.side < 0 || !(square || is_whole(form, face.side)) || (way.length() > 0.5f && face.normal.dot(looks) < 0.99f)) {
				continue;
			}
			Point low, high;
			box_of(face.points, image.part.at, low, high);
			const int axis = face.side / 2;
			for (int k = 0; k < 3 && !square; ++k) { // the whole side it is of
				if (k != axis) {
					low[k] = float(image.part.at[k]);
					high[k] = low[k] + float(form.size[k]);
				}
			}
			// The cells behind it.
			Cell first, last;
			for (int k = 0; k < 3; ++k) {
				first[k] = int(std::floor(low[k] + kClose));
				last[k] = std::max(first[k], int(std::ceil(high[k] - kClose)) - 1);
			}
			first[axis] = last[axis] = int(std::lround(low[axis])) - (face.side % 2 ? 1 : 0);
			for (const Spot &there : build.parts_in(first, last)) {
				const Turned &other_form = build.part(there)->turned();
				const bool whole = is_whole(other_form, face.side) &&
						std::any_of(other_form.faces.begin(), other_form.faces.end(), [&](const Face &theirs) { return theirs.side == face.side && !is_square(theirs); });
				std::array<float, kPaints> shares{}; // of a whole side that isn't made up of squares: the colour there is most of
				for (const Face &theirs : other_form.faces) {
					if (theirs.side != face.side || !(whole || is_square(theirs))) {
						continue;
					}
					Point their_low, their_high;
					box_of(theirs.points, there.at, their_low, their_high);
					if (std::fabs(their_low[axis] - low[axis]) > kClose) {
						continue;
					}
					float shared = 1, mine = 1, other = 1;
					for (int k = 0; k < 3; ++k) {
						if (k != axis) {
							shared *= std::max(0.0f, std::min(high[k], their_high[k]) - std::max(low[k], their_low[k]));
							mine *= high[k] - low[k];
							other *= their_high[k] - their_low[k];
						}
					}
					if (shared < 0.25f * std::min(mine, other)) {
						continue;
					}
					if (!whole) {
						add(there, theirs.paint);
					} else {
						shares[std::size_t(theirs.paint)] += area_of(theirs.points);
					}
				}
				const auto most = std::max_element(shares.begin(), shares.end());
				if (*most > 0) {
					add(there, int(most - shares.begin()));
				}
			}
		}
	}
	return out;
}

std::vector<std::uint32_t> mirrored_bodies(const Build &build, const Standing &part, std::uint32_t body, const Spot &on, bool moving, int side, const Mirrors &mirrors) {
	const std::vector<Standing> all = images(part, mirrors);
	std::vector<std::uint32_t> out(all.size(), body);
	std::vector<Standing> ons, joints;
	if (const Part *held = build.part(on)) {
		ons = images(standing_of(on, *held), mirrors);
	}
	if (body != 0) {
		for (const auto &[spot, joint] : build.parts()) {
			if (joint.is_joint() && joint.head == body && joint.body != body) {
				joints = images(standing_of(spot, joint), mirrors);
				break;
			}
		}
	}
	std::vector<std::array<bool, 3>> flips{ {} }; // the mirrors each image is across, as images() goes
	for (std::size_t axis = 0; axis < 3; ++axis) {
		if (mirrors.on[axis]) {
			for (std::size_t i = 0, count = flips.size(); i < count; ++i) {
				std::array<bool, 3> flip = flips[i];
				flip[axis] = !flip[axis];
				flips.push_back(flip);
			}
		}
	}
	for (std::size_t i = 1; i < all.size(); ++i) {
		Spot spot;
		const Part *found = ons.empty() ? nullptr : find_same(build, ons[i], spot);
		if (found != nullptr) {
			out[i] = found->body_of(moving);
			continue;
		}
		if (side >= 0) { // whatever has a face against that side of it
			const int its = flips[i][std::size_t(side / 2)] ? side ^ 1 : side;
			const Cell step = side_step(its ^ 1); // from the new part to what it is put on
			const Cell size = all[i].box();
			Cell low = all[i].at + step, high = all[i].at + size + Cell{ -1, -1, -1 } + step;
			const int axis = its / 2;
			(its % 2 != 0 ? high : low)[axis] = (its % 2 != 0 ? low : high)[axis];
			float most = 0;
			const Point box_low{ float(all[i].at.x), float(all[i].at.y), float(all[i].at.z) };
			for (const Spot &there : build.parts_in(low, high)) {
				for (const Face &face : build.part(there)->turned().faces) {
					if (face.side != its) {
						continue;
					}
					Point face_low, face_high;
					box_of(face.points, there.at, face_low, face_high);
					float shared = 1;
					for (int k = 0; k < 3; ++k) {
						if (k != axis) {
							shared *= std::max(0.0f, std::min(face_high[k], box_low[k] + float(size[k])) - std::max(face_low[k], box_low[k]));
						}
					}
					const float plane = box_low[axis] + (its % 2 != 0 ? 0.0f : float(size[axis]));
					if (std::fabs(face_low[axis] - plane) < kClose && shared > most) {
						most = shared;
						out[i] = build.part(there)->body_of(face.moving);
					}
				}
			}
			if (most > 0) {
				continue;
			}
		}
		if (!joints.empty() && (found = find_same(build, joints[i], spot)) != nullptr) {
			out[i] = found->head;
		}
	}
	return out;
}

} // namespace unp::building
