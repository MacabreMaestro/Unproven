#include "core/vehicles/tires.h"

#include <doctest/doctest.h>

#include <initializer_list>
#include <utility>

using namespace unp;
using namespace unp::vehicles;

namespace {
constexpr float kLoad = 12263.0f, kRadius = 0.45f, kWidth = 0.18f; // a quarter of a 5 t truck
GroundMix only(float GroundMix::*kind) {
	GroundMix out;
	out.hard = 0;
	out.*kind = 1;
	return out;
}
Traction on(Tire tire, float GroundMix::*kind, float wet = 0, float width = kWidth, float air = 1) { return traction(tire, only(kind), wet, kLoad, kRadius, width, air); }
} // namespace

TEST_CASE("tires: each is best where it is made for, and none is best everywhere") {
	const auto best = [](float GroundMix::*kind) {
		int out = 0;
		for (int t = 1; t < kTires; ++t) {
			out = on(Tire(t), kind).grip > on(Tire(out), kind).grip ? t : out;
		}
		return Tire(out);
	};
	CHECK(best(&GroundMix::hard) == Tire::kRoad);
	CHECK(best(&GroundMix::soil) == Tire::kMud);
	CHECK(best(&GroundMix::mud) == Tire::kMud);
	CHECK(best(&GroundMix::sand) == Tire::kSand);
	CHECK(best(&GroundMix::snow) == Tire::kSnow);
	CHECK(best(&GroundMix::ice) == Tire::kSnow);
	CHECK(on(Tire::kRoad, &GroundMix::hard).rolling < on(Tire::kMud, &GroundMix::hard).rolling);
	CHECK(on(Tire::kAllTerrain, &GroundMix::hard).grip == doctest::Approx(0.9)); // as a truck drove before there were kinds
	CHECK(on(Tire::kAllTerrain, &GroundMix::hard).rolling == doctest::Approx(0.015));
}

TEST_CASE("tires: wet ground, width, air and mixed ground") {
	for (int t = 0; t < kTires; ++t) {
		for (float GroundMix::*kind : { &GroundMix::hard, &GroundMix::soil, &GroundMix::snow, &GroundMix::mud, &GroundMix::ice }) {
			CHECK(on(Tire(t), kind, 1).grip < on(Tire(t), kind).grip);
		}
	}
	// Wide or with little air: better on sand, worse on a road.
	for (const auto &[width, air] : { std::pair{ 0.36f, 1.0f }, std::pair{ kWidth, 0.5f } }) {
		CHECK(on(Tire::kSand, &GroundMix::sand, 0, width, air).grip > on(Tire::kSand, &GroundMix::sand).grip);
		CHECK(on(Tire::kSand, &GroundMix::sand, 0, width, air).rolling < on(Tire::kSand, &GroundMix::sand).rolling);
		CHECK(on(Tire::kRoad, &GroundMix::hard, 0, width, air).rolling > on(Tire::kRoad, &GroundMix::hard).rolling);
	}
	// Between two kinds it is between them, and nothing at all is hard ground.
	GroundMix half;
	half.hard = 0.5f, half.snow = 0.5f;
	const float mixed = traction(Tire::kAllTerrain, half, 0, kLoad, kRadius, kWidth).grip;
	CHECK(mixed < on(Tire::kAllTerrain, &GroundMix::hard).grip);
	CHECK(mixed > on(Tire::kAllTerrain, &GroundMix::snow).grip);
	GroundMix none;
	none.hard = 0;
	CHECK(traction(Tire::kAllTerrain, none, 0, 0, kRadius, 0).grip == doctest::Approx(0.9));
}
