#include <doctest/doctest.h>

#include "core/building/mirror.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <set>
#include <string>

using namespace unp::building;

namespace {

int shape_of(const std::string &name) {
	const int shape = find_shape(name);
	REQUIRE(shape >= 0);
	return shape;
}

Part part_of(const Standing &one) {
	Part part;
	part.shape = std::uint16_t(one.shape);
	part.turn = std::uint8_t(one.turn);
	part.size = one.size;
	return part;
}

bool near(const Point &a, const Point &b) { return (a - b).length() < 2e-3f; }

Point flipped(Point p, int axis, float size) {
	p[axis] = size - p[axis];
	return p;
}

Mirrors across_x(int at = 1) {
	Mirrors out;
	out.on[0] = true;
	out.at.x = at;
	return out;
}

} // namespace

// Everything a part is, checked against its image: what it looks like, where its shafts are and which
// way it turns. New parts are checked with the rest.
TEST_CASE("mirror: every part's image looks and works as in a mirror, and its image is the part again") {
	for (std::size_t s = 0; s < shapes().size(); ++s) {
		const Shape &shape = shapes()[s];
		for (int turn = 0; turn < kTurns; ++turn) {
			const Turned &here = shape.turned[std::size_t(turn)];
			for (int axis = 0; axis < 3; ++axis) {
				INFO(shape.name << " turn " << turn << " axis " << axis);
				const Shape::Mirror &mirror = shape.mirrors[std::size_t(turn)][std::size_t(axis)];
				REQUIRE(mirror.turn >= 0);
				REQUIRE(mirror.turn < kTurns);
				CHECK((mirror.shape < 0 || shape.frame)); // no part is another's other hand
				if (shape.faced && !is_mirrored(turn)) { // what the game draws on it is drawn turned, never mirrored
					CHECK_FALSE(is_mirrored(mirror.turn));
				}
				const Shape &other = mirror.shape < 0 ? shape : shapes()[std::size_t(mirror.shape)];
				const Turned &there = other.turned[std::size_t(mirror.turn)];
				REQUIRE(there.size == here.size);
				REQUIRE(there.faces.size() == here.faces.size());
				const float size = float(here.size[axis]);
				bool faces = true;
				for (const Face &face : here.faces) {
					const bool found = std::any_of(there.faces.begin(), there.faces.end(), [&](const Face &theirs) {
						return theirs.paint == mirror.paint[std::size_t(face.paint)] && near(theirs.normal, flipped(face.normal, axis, 0)) && theirs.moving == face.moving && theirs.points.size() == face.points.size() &&
								std::all_of(face.points.begin(), face.points.end(), [&](const Point &p) {
									return std::any_of(theirs.points.begin(), theirs.points.end(), [&](const Point &q) { return near(flipped(p, axis, size), q); });
								});
					});
					faces = faces && found;
				}
				CHECK(faces);
				for (const Shaft &shaft : here.shafts) {
					CHECK(std::any_of(there.shafts.begin(), there.shafts.end(), [&](const Shaft &theirs) {
						return theirs.hub == shaft.hub && near(theirs.at, flipped(shaft.at, axis, size)) && near(theirs.way, flipped(shaft.way, axis, 0));
					}));
				}
				if (shape.joint != Joint::kNone) { // turned by the same angle, what is on it ends in the image's place
					const Point p = here.joint_point + Point{ 0.3f, 1.1f, -0.7f };
					const auto moved = [&](const Turned &of, const Shape &form, const Point &from, float amount) {
						CHECK(form.low == shape.low);
						if (form.joint == Joint::kSlider) {
							return from + of.joint_axis * amount;
						}
						const Point k = of.joint_axis, v = from - of.joint_point;
						return of.joint_point + v * std::cos(amount) + k.cross(v) * std::sin(amount) + k * (k.dot(v) * (1.0f - std::cos(amount)));
					};
					CHECK(near(flipped(moved(here, shape, p, 0.8f), axis, size), moved(there, other, flipped(p, axis, size), 0.8f)));
				}
				if (shape.faced) { // alike only left to right: which way it looks and which way is up are mirrored
					for (const Point &way : { Point{ 0, 1, 0 }, Point{ 0, 0, 1 } }) {
						CHECK(near(turn_point(mirror.turn, way), flipped(turn_point(turn, way), axis, 0)));
					}
				}
				const Shape::Mirror &back = other.mirrors[std::size_t(mirror.turn)][std::size_t(axis)];
				if (shape.frame && is_mirrored(turn)) { // glass is alike both sides, so its frames never stand so
					continue;
				}
				CHECK((back.shape < 0 ? other.name : shapes()[std::size_t(back.shape)].name) == shape.name);
				CHECK(shape.same[std::size_t(back.turn)] == shape.same[std::size_t(turn)]);
				if (!is_mirrored(turn)) { // what needs no mirrored turn has none
					CHECK(back.turn == turn);
				}
			}
			// Each colour is where `same_paint` says in the first turn it is alike in.
			const int as = shape.same[std::size_t(turn)];
			CHECK(as <= turn);
			for (const Face &face : here.faces) {
				const std::vector<Face> &first = shape.turned[std::size_t(as)].faces;
				CHECK(std::any_of(first.begin(), first.end(), [&](const Face &theirs) {
					return near(theirs.normal, face.normal) && theirs.points.size() == face.points.size() &&
							std::all_of(face.points.begin(), face.points.end(), [&](const Point &p) {
								return std::any_of(theirs.points.begin(), theirs.points.end(), [&](const Point &q) { return near(p, q); });
							}) &&
							shape.same_paint[std::size_t(turn)][std::size_t(theirs.paint)] == face.paint;
				}));
			}
		}
	}
	const auto needs = [](const std::string &name) {
		const Shape &shape = shapes()[std::size_t(shape_of(name))];
		return is_mirrored(shape.mirrors[0][0].turn);
	};
	for (const std::string name : { "block", "wedge", "corner_2x2", "pyramid", "hinge", "hinge_bent", "hinge_heavy", "dial", "knob", "light", "processor", "driver_seat", "wheel", "leaf_axle", "glass_corner" }) {
		CAPTURE(name);
		CHECK_FALSE(needs(name));
	}
	for (const std::string name : { "servo", "servo_3x3", "servo_heavy", "servo_heavy_turned", "corner_1x2" }) {
		CAPTURE(name);
		CHECK(needs(name));
	}
}

// Settings and links go by one cell (Build::key_of()): if two parts could have the same, one would lose them.
TEST_CASE("mirror: whatever has settings or links has a cell of its own, however it is turned") {
	for (const Shape &shape : shapes()) {
		if (shape.joint == Joint::kNone && (shape.drive == Drive::kNone || shape.drive == Drive::kManifold) && !shape.faced) {
			continue;
		}
		for (int turn = 0; turn < kTurns; ++turn) {
			INFO(shape.name << " turn " << turn);
			const Turned &turned = shape.turned[std::size_t(turn)];
			Build build;
			REQUIRE(build.place({ 0, 0, 0 }, part_of({ {}, int(&shape - shapes().data()), turn, {} })));
			// Nothing of any kind goes into that cell.
			for (const char *name : { "block", "wedge", "corner", "pyramid", "panel_thin", "pipe_small" }) {
				for (int other = 0; other < kRotations; ++other) {
					CHECK(build.why_not(turned.key, shape_of(name), other) == Build::Refusal::kTaken);
				}
			}
		}
	}
	// A block that begins where a carriage's box does, in a cell the carriage leaves free.
	const Shape &carriage = shapes()[std::size_t(shape_of("carriage_heavy"))];
	int seen = 0;
	for (int turn = 0; turn < kTurns; ++turn) {
		Build build;
		REQUIRE(build.place({ 0, 0, 0 }, part_of({ {}, shape_of("carriage_heavy"), turn, {} })));
		if (build.why_not({ 0, 0, 0 }, shape_of("block"), 0) != Build::Refusal::kNone || turn == 0) {
			continue;
		}
		++seen;
		REQUIRE(build.place({ 0, 0, 0 }, part_of({ {}, shape_of("block"), 0, {} })));
		Spot at;
		const Part *part = build.keyed(carriage.turned[std::size_t(turn)].key, at);
		REQUIRE(part != nullptr);
		CHECK(part->form().name == "carriage_heavy");
		CHECK(build.keyed({ 0, 0, 0 }, at)->form().name == "block");
	}
	CHECK(seen > 0);
}

TEST_CASE("mirror: parts there no longer are become the same part mirrored, painted and turning as they were") {
	for (const char *name : { "corner_2x1", "corner_4x2", "corner_8x4", "inner_corner_2x1", "inner_corner_4x2", "inner_corner_8x4", "servo_heavy_turned_left",
				 "servo_heavy_turned_right", "servo_heavy_large_turned_left", "servo_heavy_large_turned_right" }) {
		CAPTURE(name);
		CHECK(find_shape(name) < 0);
		const Retired *was = find_retired(name);
		REQUIRE(was != nullptr);
		CHECK(was->shape >= 0);
		std::set<int> paints(was->paint.begin(), was->paint.end());
		CHECK(paints.size() == std::size_t(kPaints));
	}
	CHECK(find_retired("block") == nullptr);
	// A file that has one: written by hand, as format 6 did.
	const auto file = [](const std::string &name, int turn, bool joint) {
		std::vector<std::uint8_t> out{ 'U', 'N', 'P', 'B', 6, 1, std::uint8_t(name.size()) };
		out.insert(out.end(), name.begin(), name.end());
		out.insert(out.end(), { 5, 1, 2, 3, 4, 5 });          // colours
		out.insert(out.end(), { std::uint8_t(joint ? 1 : 0) }); // bodies
		if (joint) {
			out.push_back(9);
		}
		out.insert(out.end(), { 1, 0, std::uint8_t(turn), 0, 0, 0, 0, 0, 3, 5, 0, 1, 2, 3, 4, 0 }); // one part, each face its colour
		if (joint) {
			out.insert(out.end(), { 1, 1 });
		}
		return out;
	};
	for (int turn = 0; turn < kRotations; ++turn) {
		CAPTURE(turn);
		Build build;
		const std::vector<std::uint8_t> bytes = file("corner_2x1", turn, false);
		REQUIRE(build.take_bytes(bytes.data(), bytes.size()));
		REQUIRE(build.count() == 1);
		const auto &[spot, part] = *build.parts().begin();
		CHECK(part.form().name == "corner_1x2");
		CHECK(is_mirrored(spot.turn));
		std::set<std::uint32_t> colors(part.paint.begin(), part.paint.begin() + part.form().paints);
		CHECK(colors.size() == std::size_t(part.form().paints));
		// Kept as it now is.
		const std::vector<std::uint8_t> now = build.to_bytes();
		Build again;
		REQUIRE(again.take_bytes(now.data(), now.size()));
		CHECK(again.fingerprint() == build.fingerprint());
	}
	for (const std::string side : { "left", "right" }) {
		Build build;
		const std::vector<std::uint8_t> bytes = file("servo_heavy_turned_" + side, 0, true);
		REQUIRE(build.take_bytes(bytes.data(), bytes.size()));
		const std::vector<BodyPlan> plan = build.bodies();
		REQUIRE(plan.size() == 2);
		CHECK(plan[1].axis.y == doctest::Approx(1)); // as both had it
		CHECK(plan[1].low == doctest::Approx(side == "left" ? -3.1415926f : 0.0f));
		CHECK(plan[1].high == doctest::Approx(side == "left" ? 0.0f : 3.1415926f));
		CHECK(plan[1].primary);
	}
}

TEST_CASE("mirror: a part and its images go in together or not at all") {
	Build build;
	REQUIRE(build.place({ -5, 0, 0 }, part_of({ {}, shape_of("block"), 0, {} })));
	const auto plan = [&](const Standing &one, const Mirrors &mirrors) { return plan_placing(build, { images(one, mirrors) })[0]; };
	// Free on both sides.
	std::vector<Placing> fits = plan({ { 8, 0, 0 }, shape_of("servo_heavy_large"), 0, {} }, across_x());
	REQUIRE(fits.size() == 2);
	CHECK(fits[0].fit == Fit::kFits);
	CHECK(fits[1].fit == Fit::kFits);
	// The block is in the way of the image.
	fits = plan({ { 3, 0, 0 }, shape_of("servo_heavy_large"), 0, {} }, across_x());
	CHECK(fits[0].fit == Fit::kAlone);
	CHECK(fits[1].fit == Fit::kBlocked);
	CHECK_FALSE(fits[1].by_new);
	// The same block there already is no obstacle.
	fits = plan({ { 5, 0, 0 }, shape_of("block"), 0, {} }, across_x());
	CHECK(fits[0].fit == Fit::kFits);
	CHECK(fits[1].fit == Fit::kThere);
	// Into its own image; on the mirror it is its own image, unless it isn't alike both sides.
	fits = plan({ { 1, 3, 0 }, shape_of("servo_3x3"), 0, {} }, across_x(5));
	CHECK(fits[0].fit == Fit::kAlone);
	CHECK(fits[1].fit == Fit::kBlocked);
	CHECK(fits[1].by_new);
	fits = plan({ { 0, 3, 0 }, shape_of("block"), 0, {} }, across_x());
	CHECK(fits[1].fit == Fit::kThere);
	// Three mirrors: eight in all.
	Mirrors all;
	all.on = { true, true, true };
	fits = plan({ { 10, 10, 10 }, shape_of("servo"), 3, {} }, all);
	REQUIRE(fits.size() == 8);
	for (const Placing &fit : fits) {
		CHECK(fit.fit == Fit::kFits);
	}
}

TEST_CASE("mirror: what is where the image would be goes with a part, whatever it is") {
	const Mirrors mirrors = across_x(); // cell x and -x
	const auto names = [](const Build &build, const std::vector<Spot> &spots) {
		std::multiset<std::string> out;
		for (const Spot &spot : spots) {
			out.insert(build.part(spot)->form().name);
		}
		return out;
	};
	using Names = std::multiset<std::string>;
	Build build;
	const auto put = [&](const char *name, const Cell &at, int turn = 0, const Cell &size = {}) {
		REQUIRE(build.place(at, part_of({ at, shape_of(name), turn, size })));
		return Spot{ at, turn };
	};
	// A block here, a large servo there: either takes the other.
	const Spot block = put("block", { 6, 0, 1 });
	const Spot servo = put("servo_3x3", { -6, 0, 0 });
	CHECK(names(build, reached(build, { block }, mirrors, Reach::kAll)) == Names{ "block", "servo_3x3" });
	const Spot beside = put("block", { 5, 0, 2 });
	CHECK(names(build, reached(build, { servo }, mirrors, Reach::kAll)) == Names{ "block", "block", "servo_3x3" });
	CHECK(reached(build, { block }, mirrors, Reach::kInside).size() == 1); // the servo is larger
	CHECK(reached(build, { servo }, mirrors, Reach::kInside).size() == 3);
	(void)beside;
	// Two wedges that make a cube: both go with the block opposite, each alone with the wedge opposite it.
	const Shape &wedge = shapes()[std::size_t(shape_of("wedge"))];
	const Spot cube = put("block", { 3, 5, 0 });
	const Spot low = put("wedge", { -3, 5, 0 });
	int other = -1;
	for (int turn = 1; turn < kRotations && other < 0; ++turn) {
		other = build.why_not({ -3, 5, 0 }, shape_of("wedge"), turn) == Build::Refusal::kNone ? turn : -1;
	}
	REQUIRE(other >= 0);
	const Spot high = put("wedge", { -3, 5, 0 }, other);
	CHECK(names(build, reached(build, { cube }, mirrors, Reach::kAll)) == Names{ "block", "wedge", "wedge" });
	CHECK(names(build, reached(build, { low }, mirrors, Reach::kAll)) == Names{ "block", "wedge" });
	build.remove(cube);
	const Spot image = put("wedge", { 3, 5, 0 }, wedge.mirrors[0][0].turn);
	CHECK(reached(build, { image }, mirrors, Reach::kAll) == std::vector<Spot>{ image, low }); // not `high`, in the other half of the cube
	CHECK(reached(build, { high }, mirrors, Reach::kAll) == std::vector<Spot>{ high });
	// A long wedge and a stretched block that reach into it.
	const Spot small = put("block", { 3, 9, 0 });
	put("wedge_1x4", { -3, 9, -3 }, 0);
	CHECK(names(build, reached(build, { small }, mirrors, Reach::kAll)) == Names{ "block", "wedge_1x4" });
	const Spot tiny = put("block", { 3, 12, 0 });
	put("block", { -3, 12, -6 }, 0, { 1, 1, 9 });
	CHECK(reached(build, { tiny }, mirrors, Reach::kAll).size() == 2);
	// Glass and its frame.
	const Spot pane = put("glass", { 3, 15, 0 });
	put("glass", { -3, 15, 0 }, shapes()[std::size_t(shape_of("glass"))].mirrors[0][0].turn);
	CHECK(reached(build, { pane }, mirrors, Reach::kAll).size() == 2);
}

TEST_CASE("mirror: a square face is painted on whatever is opposite, another only on the same part turned the same") {
	const Mirrors mirrors = across_x();
	Build build;
	const auto put = [&](const char *name, const Cell &at, int turn = 0) {
		REQUIRE(build.place(at, part_of({ at, shape_of(name), turn, {} })));
		return Spot{ at, turn };
	};
	const auto paint_on = [&](const Spot &spot, int side, bool square = true) { // the colour of a face on that side
		for (const Face &face : build.part(spot)->turned().faces) {
			if (face.side == side && (!square || face.points.size() == 4)) {
				return face.paint;
			}
		}
		return -1;
	};
	const auto way = [](int side) {
		const Cell step = side_step(side);
		return Point{ float(step.x), float(step.y), float(step.z) };
	};
	// Blocks: the outer faces, not the inner ones.
	const Spot right = put("block", { 4, 0, 0 }), left = put("block", { -4, 0, 0 });
	std::vector<std::pair<Spot, int>> faces = mirrored_faces(build, right, paint_on(right, 1), way(1), mirrors);
	REQUIRE(faces.size() == 2);
	CHECK(faces[1] == std::pair{ left, paint_on(left, 0) });
	// A block and one side of a large servo, both ways round.
	const Spot small = put("block", { 6, 3, 1 }), servo = put("servo_3x3", { -6, 3, 0 });
	for (const int side : { 1, 5 }) {
		CAPTURE(side);
		faces = mirrored_faces(build, small, paint_on(small, 1), way(1), mirrors);
		REQUIRE(faces.size() == 2);
		CHECK(faces[1].first == servo);
	}
	faces = mirrored_faces(build, servo, paint_on(servo, 0), way(0), mirrors);
	REQUIRE(faces.size() == 2);
	CHECK(faces[1] == std::pair{ small, paint_on(small, 1) });
	// Its top is a round plate and what is round it, but square to look at: either paints the block's, and that one the plate.
	std::set<int> tops;
	for (const Face &face : build.part(servo)->turned().faces) {
		if (face.side == 3 && tops.insert(face.paint).second) {
			CHECK(mirrored_faces(build, servo, face.paint, way(3), mirrors)[1] == std::pair{ small, paint_on(small, 3) });
		}
	}
	CHECK(tops.size() == 2);
	faces = mirrored_faces(build, small, paint_on(small, 3), way(3), mirrors);
	REQUIRE(faces.size() == 2);
	CHECK(faces[1].first == servo);
	// A wedge and a block: the wedge's square sides are the block's; its slope and triangles aren't.
	const Spot cube = put("block", { 4, 6, 0 }), wedge = put("wedge", { -4, 6, 0 });
	int square = 0, odd = 0;
	for (const Face &face : build.part(wedge)->turned().faces) {
		const std::size_t found = mirrored_faces(build, wedge, face.paint, face.normal, mirrors).size();
		const bool flat = face.side >= 0 && face.points.size() == 4;
		(flat ? square : odd) += 1;
		CHECK(found == (flat ? 2u : 1u));
	}
	CHECK(square == 2);
	CHECK(odd == 3);
	int onto = 0;
	for (int side = 0; side < kSides; ++side) {
		onto += int(mirrored_faces(build, cube, paint_on(cube, side), way(side), mirrors).size()) - 1;
	}
	CHECK(onto == 2);
	// A pyramid and one turned as its image: every face; turned another way: only square faces, and it has none alike there.
	const Shape &form = shapes()[std::size_t(shape_of("pyramid"))];
	const Spot tip = put("pyramid", { 4, 9, 0 });
	const int image = form.mirrors[0][0].turn;
	const Spot same = put("pyramid", { -4, 9, 0 }, image);
	for (const Face &face : build.part(tip)->turned().faces) {
		faces = mirrored_faces(build, tip, face.paint, face.normal, mirrors);
		REQUIRE(faces.size() == 2);
		CHECK(faces[1] == std::pair{ same, form.mirrors[0][0].paint[std::size_t(face.paint)] });
	}
	build.remove(same);
	int turned = -1;
	for (int turn = 0; turn < kRotations && turned < 0; ++turn) {
		turned = form.same[std::size_t(turn)] != form.same[std::size_t(image)] ? turn : -1;
	}
	put("pyramid", { -4, 9, 0 }, turned);
	for (const Face &face : build.part(tip)->turned().faces) {
		CHECK(mirrored_faces(build, tip, face.paint, face.normal, mirrors).size() == 1);
	}
	// A control's own colours, which no face has: only on the same control.
	const Spot knob = put("knob", { 4, 12, 0 });
	put("block", { -4, 12, 0 });
	CHECK(mirrored_faces(build, knob, build.part(knob)->form().decor_from, {}, mirrors).size() == 1);
	build.remove(Cell{ -4, 12, 0 });
	put("knob", { -4, 12, 0 }, shapes()[std::size_t(shape_of("knob"))].mirrors[0][0].turn);
	CHECK(mirrored_faces(build, knob, build.part(knob)->form().decor_from, {}, mirrors).size() == 2);
}

TEST_CASE("mirror: an image goes on what is on its side") {
	const Mirrors mirrors = across_x();
	Build build;
	Part part = part_of({ {}, shape_of("block"), 0, {} });
	REQUIRE(build.place({ 0, 0, 0 }, part));
	for (const int x : { -1, 1, -2, 2, -3, 3 }) {
		REQUIRE(build.place({ x, 0, 0 }, part));
	}
	// A servo on either side: the other hand of it there; its foot is on the main body, both times.
	const Standing servo{ { 3, 1, 0 }, shape_of("servo"), 0, {} };
	const std::vector<Standing> servos = images(servo, mirrors);
	CHECK(mirrored_bodies(build, servo, 0, { { 3, 0, 0 }, 0 }, false, 3, mirrors) == std::vector<std::uint32_t>{ 0, 0 });
	for (const Standing &one : servos) {
		REQUIRE(build.place(one.at, part_of(one)));
	}
	const std::uint32_t right = build.part(servos[0].spot())->head, left = build.part(servos[1].spot())->head;
	REQUIRE(right != left);
	// On the head of one: its image on the head of the other.
	const Standing above{ { 3, 2, 0 }, shape_of("block"), 0, {} };
	CHECK(mirrored_bodies(build, above, right, servos[0].spot(), true, 3, mirrors) == std::vector<std::uint32_t>{ right, left });
	part.body = right;
	REQUIRE(build.place({ 3, 2, 0 }, part));
	// On that block, with nothing opposite: still on the other servo's head.
	const Standing higher{ { 3, 3, 0 }, shape_of("block"), 0, {} };
	CHECK(mirrored_bodies(build, higher, right, { { 3, 2, 0 }, 0 }, false, 3, mirrors) == std::vector<std::uint32_t>{ right, left });
	// With a wedge there, of another body: on that.
	Part wedge = part_of({ {}, shape_of("wedge"), 0, {} });
	wedge.body = left;
	for (int turn = 0; turn < kRotations; ++turn) {
		wedge.turn = std::uint8_t(turn);
		if (std::any_of(wedge.turned().faces.begin(), wedge.turned().faces.end(), [](const Face &face) { return face.side == 3 && face.points.size() == 4; })) {
			break;
		}
	}
	REQUIRE(build.place({ -3, 2, 0 }, wedge));
	CHECK(mirrored_bodies(build, higher, right, { { 3, 2, 0 }, 0 }, false, 3, mirrors) == std::vector<std::uint32_t>{ right, left });
	// Against a side of the main body that is nothing's mirror image.
	Part lone = part_of({ {}, shape_of("block"), 0, {} });
	lone.body = right;
	REQUIRE(build.place({ 9, 5, 0 }, lone));
	const Standing beside{ { 9, 6, 0 }, shape_of("block"), 0, {} };
	REQUIRE(build.place({ -9, 5, 0 }, part_of({ {}, shape_of("servo_heavy"), 0, {} })) == true);
	CHECK(mirrored_bodies(build, beside, right, { { 9, 5, 0 }, 0 }, false, 3, mirrors).size() == 2);
}

// Random parts on one side of random mirrors: all their images go in, and are found again from either side.
TEST_CASE("mirror: random parts and mirrors") {
	std::srand(7);
	const auto random = [](int most) { return std::rand() % most; };
	for (int round = 0; round < 60; ++round) {
		CAPTURE(round);
		Build build;
		Mirrors mirrors;
		for (int axis = 0; axis < 3; ++axis) {
			mirrors.on[std::size_t(axis)] = axis == round % 3 || random(3) == 0;
			mirrors.at[axis] = random(9) - 4;
		}
		int placed = 0;
		for (int tries = 0; tries < 60; ++tries) {
			Standing one{ { random(30) + 4, random(30) + 4, random(30) + 4 }, random(int(shapes().size())), random(kRotations), {} };
			if (shapes()[std::size_t(one.shape)].frame) {
				continue;
			}
			const std::vector<Standing> all = images(one, mirrors);
			const std::vector<Placing> fits = plan_placing(build, { all })[0];
			if (fits[0].fit != Fit::kFits) {
				continue;
			}
			CAPTURE(shapes()[std::size_t(one.shape)].name);
			for (std::size_t i = 0; i < all.size(); ++i) {
				REQUIRE(fits[i].fit == Fit::kFits); // the other side is as free as this one
				REQUIRE(build.place(all[i].at, part_of(all[i])));
			}
			++placed;
			std::vector<Spot> mine{ all[all.size() - 1].spot() };
			CHECK(reached(build, mine, mirrors, Reach::kAll).size() == all.size());
			CHECK(reached(build, mine, mirrors, Reach::kInside).size() == all.size());
		}
		CHECK(placed > 3);
		const std::vector<std::uint8_t> bytes = build.to_bytes();
		Build again;
		REQUIRE(again.take_bytes(bytes.data(), bytes.size()));
		CHECK(again.fingerprint() == build.fingerprint());
	}
}
