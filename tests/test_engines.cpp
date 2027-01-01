#include <Jolt/Jolt.h> // must be first

#include <doctest/doctest.h>

#include "core/building/drive_plan.h"
#include "core/building/engines.h"
#include "core/building/mirror.h"

#include <algorithm>
#include <cmath>
#include <string>

using namespace unp::building;

namespace {
Part part_of(const char *name, int turn = 0, std::uint32_t setup = 0) {
	Part out;
	const int shape = find_shape(name);
	REQUIRE(shape >= 0);
	out.shape = std::uint16_t(shape);
	out.turn = std::uint8_t(turn);
	out.setup = setup;
	return out;
}
void put(Build &build, const Cell &at, const Part &part) {
	REQUIRE(build.why_not(at, part.shape, part.turn, part.make()) == Build::Refusal::kNone);
	REQUIRE(build.place(at, part));
}
std::uint32_t with(const char *name, int turn, std::initializer_list<int> places, bool liquid = false, Head head = Head::kOverhead) {
	Layout layout;
	for (const int place : places) {
		layout.places |= 1u << place;
	}
	layout.cylinders = int(places.size());
	layout.head = head;
	layout.liquid = liquid;
	return setup_of(find_shape(name), turn, layout);
}
// Sections in a row along z, their crankcases' low corners at `at` and on.
std::vector<Spot> row(Build &build, const char *name, const Cell &at, int count, std::uint32_t setup) {
	std::vector<Spot> out;
	const Part part = part_of(name, 0, setup), bare = part_of(name);
	const int length = bare.turned().size.z;
	for (int i = 0; i < count; ++i) {
		const Cell low = Build::refit_at({ at + Cell{ 0, 0, i * length }, 0 }, bare, setup);
		put(build, low, part);
		out.push_back({ low, 0 });
	}
	return out;
}
int count_of(const Build &build, const char *name) {
	return int(std::count_if(build.parts().begin(), build.parts().end(), [&](const auto &one) { return one.second.form().name == name; }));
}
const char *const kSections[] = { "crankshaft_small", "crankshaft_medium", "crankshaft_large", "crankshaft_huge", "radial_small", "radial_medium", "radial_large" };
} // namespace

TEST_CASE("engines: an arrangement reads back as it was set, however a section is turned") {
	for (const char *name : { "crankshaft_small", "radial_medium" }) {
		const int shape = find_shape(name);
		const bool radial = shapes()[std::size_t(shape)].radial;
		for (int turn = 0; turn < kTurns; ++turn) {
			CAPTURE(std::string(name));
			CAPTURE(turn);
			for (std::uint32_t bits = 0; bits < 64; ++bits) {
				for (const bool edge : { false, true }) {
					Layout layout;
					layout.radial = radial;
					layout.head = Head(bits % 4);
					layout.liquid = bits % 3 == 0;
					if (radial) {
						layout.places = 1u << (3 * (bits % 4));
						layout.intakes = edge ? 1u : 0u;
						layout.cylinders = kCounts[bits % 5];
					} else {
						for (int i = 0; i < 6; ++i) {
							if (bits >> i & 1u) {
								layout.places |= 1u << (2 * i + (edge ? 1 : 0));
								layout.intakes |= (bits * 7 >> i & 1u) ? 1u << (2 * i + (edge ? 1 : 0)) : 0u;
								++layout.cylinders;
							}
						}
						layout.edge = edge;
					}
					const std::uint32_t setup = setup_of(shape, turn, layout);
					REQUIRE(setup_fits(shapes()[std::size_t(shape)], setup));
					const Layout back = layout_of(shape, turn, setup);
					REQUIRE(back == layout);
					// Its cylinders point where it says.
					if (bits % 16 == 5) {
						Point up, right;
						const Turned &made = turned_of(shape, turn, Make{ {}, setup });
						const Point along = made.shafts[0].way;
						engine_frame(std::fabs(along.x) > 0.5f ? 0 : std::fabs(along.y) > 0.5f ? 1 : 2, up, right);
						for (const Port &port : made.ports) {
							const float angle = std::atan2(port.out.dot(right), port.out.dot(up)) * 6.0f / 3.14159265f;
							const int place = (int(std::lround(angle)) + 12) % 12;
							if (!radial) {
								REQUIRE((layout.places >> place & 1u) == 1u);
								const Point next = right * std::cos(float(place) * 0.5235988f) - up * std::sin(float(place) * 0.5235988f);
								const bool onward = port.way.dot(next) > 0;
								const bool in = port.kind == Service::kAir || port.kind == Service::kFuel;
								REQUIRE(onward == ((layout.intakes >> place & 1u) == (in ? 1u : 0u)));
							}
						}
					}
				}
			}
		}
	}
	CHECK_FALSE(setup_fits(shapes()[std::size_t(find_shape("block"))], 1));
	CHECK_FALSE(setup_fits(shapes()[std::size_t(find_shape("crankshaft_small"))], 1u << 25));
	CHECK_FALSE(setup_fits(shapes()[std::size_t(find_shape("crankshaft_small"))], 1u << 17)); // a count is for radials
	CHECK_FALSE(setup_fits(shapes()[std::size_t(find_shape("radial_small"))], 4u << 17));     // eleven are too many for a small one
}

TEST_CASE("engines: every section stays in its box, keeps its key and its crankcase, and weighs more with cylinders") {
	for (const char *name : kSections) {
		CAPTURE(std::string(name));
		const int shape = find_shape(name);
		const Shape &form = shapes()[std::size_t(shape)];
		const int ways = form.radial ? kRadialCounts[std::size_t(form.engine_size)] : 128;
		for (int way = 0; way < ways; way += form.radial ? 1 : 9) {
			Crank crank;
			crank.head = Head(way % 4);
			crank.liquid = way % 2 == 1;
			if (form.radial) {
				crank.count = way;
			} else {
				crank.mask = std::uint32_t(way) & 63u;
				crank.roll = way >> 6;
				crank.sides = crank.mask & 0b010101u;
			}
			const std::uint32_t setup = crank.setup();
			const int turn = (way * 7) % kTurns;
			CAPTURE(way);
			REQUIRE(can_make(shape, turn, Make{ {}, setup }));
			const Turned &made = turned_of(shape, turn, Make{ {}, setup }), &bare = form.turned[std::size_t(turn)];
			for (const Hull &hull : made.hulls) {
				for (const Point &p : hull.points) {
					for (int axis = 0; axis < 3; ++axis) {
						REQUIRE(p[axis] > -0.02f);
						REQUIRE(p[axis] < float(made.size[axis]) + 0.02f);
					}
				}
			}
			for (const Face &face : made.faces) { // as they say they look, and flat
				Point normal;
				for (std::size_t i = 2; i < face.points.size(); ++i) {
					normal = normal + (face.points[i - 1] - face.points[0]).cross(face.points[i] - face.points[0]);
				}
				REQUIRE(normal.normalized().dot(face.normal) > 0.99f);
				REQUIRE(face.paint < form.paints);
			}
			CHECK(int(made.hulls.size()) == 1 + cylinders_of(form, setup));
			CHECK(int(made.ports.size()) == cylinders_of(form, setup) * (crank.liquid ? 4 : 3));
			// The same cell of the crankcase whatever is on it.
			const Point of_made = made.joint_point - Point{ float(made.key.x), float(made.key.y), float(made.key.z) };
			const Point of_bare = bare.joint_point - Point{ float(bare.key.x), float(bare.key.y), float(bare.key.z) };
			CHECK((of_made - of_bare).length() < 0.01f);
			if (!form.radial && crank.mask != 0) {
				CHECK(engine_mass(form, setup) > engine_mass(form, 0) * 1.5f);
			}
		}
	}
}

TEST_CASE("engines: changing cylinders takes what is in their way, and undo brings all of it back") {
	Build build;
	build.begin();
	const std::vector<Spot> sections = row(build, "crankshaft_small", { 0, 0, 0 }, 4, 0);
	put(build, { 0, 2, 1 }, part_of("block"));
	put(build, { 1, 0, 1 }, part_of("block")); // beside the crankcase: in no cylinder's way on top
	build.end(10);
	const std::uint64_t before = build.fingerprint();
	std::vector<Build::Refit> line;
	for (const Spot &one : sections) {
		line.push_back({ one, with("crankshaft_small", 0, { 0 }) });
	}
	REQUIRE(build.refit_cost(line).size() == 1);
	CHECK(build.refit_cost(line)[0].at == Cell{ 0, 2, 1 });
	CHECK(build.fingerprint() == before);
	build.begin();
	REQUIRE(build.refit(line));
	const Step step = build.end(10);
	CHECK(build.count() == 5);
	const std::uint64_t after = build.fingerprint();
	// Somebody else building along has the same.
	Build other;
	REQUIRE(other.take_bytes(build.to_bytes().data(), build.to_bytes().size()));
	CHECK(other.fingerprint() == after);
	build.undo();
	CHECK(build.fingerprint() == before);
	REQUIRE(other.take_bytes(build.to_bytes().data(), build.to_bytes().size()));
	const std::vector<std::uint8_t> sent = Build::step_to_bytes(step);
	Step done;
	REQUIRE(other.take_step(sent.data(), sent.size(), done));
	CHECK(other.fingerprint() == after);
	build.redo();
	CHECK(build.fingerprint() == after);

	// Manifolds: one for each cylinder of a bank, once.
	const Spot first{ { 0, 0, 0 }, 0 };
	const std::vector<ManifoldSpot> air = manifolds_for(build, first, { 0.5f, 2.0f, 0.5f }, find_shape("manifold_air"));
	REQUIRE(air.size() == 4);
	CHECK(manifolds_for(build, first, { 0.5f, 2.0f, 0.5f }, find_shape("manifold_coolant")).empty()); // air-cooled: no port
	build.begin();
	for (const ManifoldSpot &one : air) {
		put(build, one.at, part_of("manifold_air", one.turn, one.setup));
	}
	build.end(10);
	CHECK(manifolds_for(build, first, { 0.5f, 2.0f, 0.5f }, find_shape("manifold_air")).empty());
	CHECK(manifolds_on(build, engine_at(build, first)).size() == 4);
	const std::uint64_t dressed = build.fingerprint();
	for (Build::Refit &one : line) {
		one.setup = with("crankshaft_small", 0, { 3, 9 });
	}
	CHECK(build.refit_cost(line).size() == 5); // the four manifolds and the block beside the crankcase
	build.begin();
	REQUIRE(build.refit(line));
	build.end(10);
	CHECK(count_of(build, "manifold_air") == 0);
	CHECK(count_of(build, "block") == 0);
	build.undo();
	CHECK(build.fingerprint() == dressed);
	// Another head keeps them.
	for (Build::Refit &one : line) {
		one.setup = with("crankshaft_small", 0, { 0 }, true, Head::kTwinCam);
	}
	CHECK(build.refit_cost(line).empty());
}

TEST_CASE("engines: manifolds find their ports on every kind of section") {
	for (const char *name : kSections) {
		const Shape &form = shapes()[std::size_t(find_shape(name))];
		const int counts = form.radial ? kRadialCounts[std::size_t(form.engine_size)] : 1;
		for (int i = 0; i < 12 * counts; ++i) {
			const int turn = i * 7 % kTurns;
			CAPTURE(std::string(name));
			CAPTURE(turn);
			Crank crank;
			crank.liquid = true;
			crank.count = i % counts;
			crank.mask = form.radial ? 0 : 63u;
			crank.roll = i / counts % (form.radial ? 4 : 2);
			crank.sides = i % 5 == 0 ? (form.radial ? 1u : 0b010110u) : 0u;
			CAPTURE(crank.setup());
			Build build;
			put(build, {}, part_of(name, turn, crank.setup()));
			const int cylinders = cylinders_of(form, crank.setup());
			const Turned &made = build.part(Spot{ {}, turn })->turned();
			for (const char *manifold : { "manifold_air", "manifold_fuel", "manifold_coolant", "manifold_exhaust" }) {
				CAPTURE(std::string(manifold));
				int placed = 0;
				for (const Port &port : made.ports) { // pointed at every cylinder in turn
					const Point point = made.joint_point + port.out * (0.5f * float(made.size.x));
					for (const ManifoldSpot &one : manifolds_for(build, { {}, turn }, point, find_shape(manifold))) {
						put(build, one.at, part_of(manifold, one.turn, one.setup)); // (none is in another's way, or a cylinder's)
						++placed;
					}
				}
				CHECK(placed == cylinders);
			}
			CHECK(int(manifolds_on(build, { { {}, turn } }).size()) == 4 * cylinders);
			const DrivePlan plan = plan_drive(build, build.bodies());
			REQUIRE(plan.engines.size() == 1);
			for (const int served : plan.engines[0].made.served) {
				CHECK(served == cylinders);
			}
		}
	}
}

TEST_CASE("engines: sections in a row are one engine, with the power its parts give it") {
	Build build;
	row(build, "crankshaft_small", { 0, 0, 0 }, 6, with("crankshaft_small", 0, { 0 }));
	CHECK(engine_at(build, { { 0, 0, 3 }, 0 }).size() == 6);
	DrivePlan plan = plan_drive(build, build.bodies());
	REQUIRE(plan.engines.size() == 1);
	CHECK(plan.engines[0].sections.size() == 6);
	CHECK(plan.engines[0].made.cylinders == 6);
	CHECK(engine_spec(plan.engines[0]).peak_torque() == doctest::Approx(268.6).epsilon(0.01));
	CHECK(engine_spec(plan.engines[0]).limit == doctest::Approx(2800));
	CHECK(build.body_solids(build.bodies(), 0).size() == 2); // its crankcase and its one row of cylinders

	// Bare ones are a shaft; some of another size are an engine of their own, on the same shaft.
	Build both;
	row(both, "crankshaft_small", { 0, 0, 0 }, 2, 0);
	plan = plan_drive(both, both.bodies());
	CHECK(plan.engines.empty());
	CHECK(plan.problems.size() == 1);
	CHECK(plan.problems[0].what == DrivePlan::Trouble::kNoCylinders);
	row(both, "crankshaft_medium", { -1, -1, 2 }, 2, with("crankshaft_medium", 0, { 11, 1 }));
	row(both, "crankshaft_small", { 0, 0, -3 }, 3, with("crankshaft_small", 0, { 0 }));
	plan = plan_drive(both, both.bodies());
	REQUIRE(plan.engines.size() == 2);
	CHECK(plan.engines[0].node == plan.engines[1].node);
	CHECK(plan.engines[0].node >= 0);

	// Larger ones are stronger and slower; better heads and manifolds help, coolant only what needs it.
	const auto power = [](const char *name, std::initializer_list<Service> served, bool liquid, Head head) {
		EnginePower made;
		Crank crank;
		crank.mask = 1;
		crank.liquid = liquid;
		crank.head = head;
		made.add(shapes()[std::size_t(find_shape(name))], crank.setup());
		for (const Service one : served) {
			made.served[std::size_t(one)] = 1;
		}
		DrivePlan::Engine engine;
		engine.made = made;
		return engine_spec(engine).power();
	};
	float last = 0;
	for (const char *name : { "crankshaft_small", "crankshaft_medium", "crankshaft_large", "crankshaft_huge" }) {
		const float now = power(name, {}, false, Head::kOverhead);
		CHECK(now > last * 1.5f);
		last = now;
	}
	const float bare = power("crankshaft_small", {}, false, Head::kOverhead);
	CHECK(power("crankshaft_small", { Service::kAir }, false, Head::kOverhead) == doctest::Approx(bare * 1.1f));
	CHECK(power("crankshaft_small", {}, true, Head::kOverhead) == doctest::Approx(bare * 0.8f));
	CHECK(power("crankshaft_small", { Service::kCoolant }, true, Head::kOverhead) == doctest::Approx(bare * 1.15f));
	CHECK(power("crankshaft_small", {}, false, Head::kSide) < bare);
	CHECK(power("crankshaft_small", {}, false, Head::kSingleCam) > bare);
	CHECK(power("crankshaft_small", {}, false, Head::kTwinCam) > power("crankshaft_small", {}, false, Head::kSingleCam));
}

TEST_CASE("engines: mirrored, a section has its cylinders on the other side") {
	const std::uint32_t setup = with("crankshaft_small", 0, { 2 });
	const int shape = find_shape("crankshaft_small");
	Mirrors mirrors;
	mirrors.on[0] = true;
	const Standing image = mirrored({ { 5, 0, 0 }, shape, 0, {}, setup }, mirrors, 0);
	CHECK(image.setup == setup);
	CHECK(layout_of(shape, image.turn, image.setup).places == 1u << 10);
	// In the mirror it is its own image: nothing in its own way.
	const Standing middle{ { 0, 0, 0 }, shape, 0, {}, with("crankshaft_small", 0, { 0 }) };
	mirrors.at = { 1, 0, 0 };
	CHECK(same_part(middle, mirrored(middle, mirrors, 0)));
	const Standing bare{ { 0, 0, 0 }, shape, 0, {}, 0 };
	CHECK(same_part(bare, mirrored(bare, mirrors, 0)));
}

TEST_CASE("engines: those of before 0.3.17 load as sections with the same cylinders") {
	// As an old file has them: a part of a name there no longer is, in the format of then.
	const auto old = [](const std::string &name, const std::vector<std::pair<Cell, int>> &at, bool boxed_in) {
		Build build;
		for (const auto &[cell, turn] : at) {
			put(build, cell, part_of("crankshaft_small", turn));
		}
		if (boxed_in) {
			put(build, { 2, 1, 0 }, part_of("block"));
		}
		std::vector<std::uint8_t> bytes = build.to_bytes();
		const std::string now = "crankshaft_small";
		const auto found = std::search(bytes.begin(), bytes.end(), now.begin(), now.end());
		REQUIRE(found != bytes.end());
		*(found - 1) = std::uint8_t(name.size());
		const auto after = bytes.erase(found, found + std::ptrdiff_t(now.size()));
		bytes.insert(after, name.begin(), name.end());
		bytes[4] = 7;
		return bytes;
	};
	const struct {
		const char *name;
		Cell crank; // in its box as it was
		int cylinders;
	} known[] = { { "engine_small", { 0, 0, 0 }, 1 }, { "engine_small_v60", { 1, 0, 0 }, 2 }, { "engine_small_v90", { 1, 0, 0 }, 2 }, { "engine_small_flat", { 2, 0, 0 }, 2 },
		{ "engine_small_radial_3", { 2, 2, 0 }, 3 }, { "engine_small_radial_5", { 2, 2, 0 }, 5 }, { "engine_small_radial_7", { 2, 2, 0 }, 7 }, { "engine_small_radial_9", { 2, 2, 0 }, 9 } };
	for (const auto &one : known) {
		CAPTURE(std::string(one.name));
		const std::vector<std::uint8_t> bytes = old(one.name, { { { 0, 0, 0 }, 0 }, { { 0, 0, 1 }, 0 } }, false);
		Build build;
		REQUIRE(build.take_bytes(bytes.data(), bytes.size()));
		CHECK(build.count() == 2);
		const DrivePlan plan = plan_drive(build, build.bodies());
		REQUIRE(plan.engines.size() == 1);
		CHECK(plan.engines[0].made.cylinders == 2 * one.cylinders);
		CHECK(plan.engines[0].sections[0] == one.crank);
		REQUIRE(build.moved_keys().size() == 2);
		Spot at;
		for (const auto &[was, now] : build.moved_keys()) {
			CHECK(build.keyed(now, at) != nullptr);
			CHECK(now == was + one.crank);
		}
	}
	// Where its cylinders have no room now, its crankshaft stays.
	const std::vector<std::uint8_t> bytes = old("engine_small_v90", { { { 0, 0, 0 }, 0 } }, true);
	Build build;
	REQUIRE(build.take_bytes(bytes.data(), bytes.size()));
	CHECK(build.count() == 2);
	CHECK(plan_drive(build, build.bodies()).engines.empty());
}
