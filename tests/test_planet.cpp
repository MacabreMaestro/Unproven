#include <doctest/doctest.h>

#include "core/common/planet.h"
#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

using namespace unp;
using namespace unp::worldgen;

TEST_CASE("chart: places and positions convert both ways, the ground curves like the Earth") {
	const Chart chart{ 1000.0, -2000.0 };
	Rng rng(3);
	for (int i = 0; i < 200; ++i) {
		const double reach = i < 100 ? 3000.0 : 3.0e6;
		const Place p{ chart.x + reach * (rng.uniform() - 0.5), i % 3 ? rng.uniform() * 3000.0 : 2.0e6, chart.z + reach * (rng.uniform() - 0.5) };
		const Vec3d v = chart.position(p);
		const Place back = chart.place(v);
		CHECK(std::fabs(back.x - p.x) < 1e-5);
		CHECK(std::fabs(back.z - p.z) < 1e-5);
		CHECK(std::fabs(back.altitude - p.altitude) < 1e-5);
		CHECK((v + Vec3d{ 0, kPlanetRadius, 0 }).length() == doctest::Approx(kPlanetRadius + p.altitude));
		const Upright q(Chart::up(v));
		CHECK(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w == doctest::Approx(1.0));
	}
	CHECK(chart.position({ 1000.0 + 10000.0, 0.0, -2000.0 }).y == doctest::Approx(-7.854).epsilon(0.001)); // 10 km: 7.85 m
	CHECK(chart.position({ 1000.0 + kPlanetCircumference / 2, 0.0, -2000.0 }).y == doctest::Approx(-2 * kPlanetRadius));
	CHECK(horizon_angle(1.7) * kPlanetRadius == doctest::Approx(4652.0).epsilon(0.01));
	CHECK(hidden_height(4000.0, 1.7) == 0.0);
	CHECK(hidden_height(200000.0, 1.7) == doctest::Approx(3000.0).epsilon(0.05));
	// Charts a few kilometres apart agree on shapes: a 100 m beam keeps its length.
	const Chart other{ 4000.0, 1000.0 };
	const Place a{ 5000.0, 10.0, 0.0 }, b{ 5070.0, 12.0, 71.0 };
	CHECK(std::fabs((chart.position(a) - chart.position(b)).length() - (other.position(a) - other.position(b)).length()) < 1e-4);
}

TEST_CASE("net: folds into a sphere and back, without seams") {
	CHECK(net_direction(0, 0).y == doctest::Approx(1.0));
	CHECK(net_direction(0.5, 0.5).y == doctest::Approx(-1.0));
	CHECK(net_direction(0.5, 0).x == doctest::Approx(1.0)); // the four turning points, on the equator
	CHECK(net_direction(0, -0.5).z == doctest::Approx(-1.0));
	Rng rng(5);
	double worst = 0.0;
	for (int i = 0; i < 4000; ++i) {
		const Vec3d d = Vec3d{ rng.uniform() - 0.5, rng.uniform() - 0.5, rng.uniform() - 0.5 }.normalized();
		double u, v;
		net_position(d, u, v);
		CHECK(std::fabs(u) <= 0.5);
		CHECK(std::fabs(v) <= 0.5);
		worst = std::max(worst, (net_direction(u, v) - d).length());
		// The same point of the sphere wherever the plane shows it.
		double x = u + 1.0 * rng.range_int(-3, 3), z = v + 1.0 * rng.range_int(-3, 3);
		double wx = x, wz = z;
		const bool turned = wrap_place(wx, wz, 1.0);
		CHECK((net_direction(x, z) - net_direction(wx, wz)).length() < 1e-9);
		double nx = u, nz = v;
		nearest_copy(nx, nz, x, z, 1.0);
		CHECK((net_direction(nx, nz) - d).length() < 1e-6);
		CHECK(std::hypot(nx - x, nz - z) <= 1.0);
		if (turned) {
			CHECK((net_direction(x + 1e-3, z) - net_direction(wx - 1e-3, wz)).length() < 1e-9);
		}
	}
	CHECK(worst < 1e-6);
	// Angles are kept: steps right and down are equally long and perpendicular.
	const Vec3d c = net_direction(0.13, -0.31);
	const Vec3d right = net_direction(0.1301, -0.31) - c;
	const Vec3d down = net_direction(0.13, -0.3099) - c;
	CHECK(right.length() == doctest::Approx(down.length()).epsilon(0.001));
	CHECK(std::fabs(right.dot(down)) < 0.001 * right.length() * right.length());
	CHECK(right.cross(down).dot(c) < 0.0); // seen from outside, not mirrored
	double north_x, north_z;
	net_north(0.0, 0.2, north_x, north_z);
	CHECK(north_z == doctest::Approx(-1.0));
	CHECK(circumference_km(net_side(40000.0)) == doctest::Approx(40000.0));
	CHECK(net_side(circumference_km(400000.0)) == 400000.0);
}

TEST_CASE("net noise: continues over every edge") {
	for (const int cells : { 2, 6, 34, 1000 }) {
		for (int k = 0; k < 200; ++k) {
			const double t = k / 200.0 - 0.5;
			const double e = 1e-9;
			for (const bool across : { false, true }) {
				const double u = across ? t : 0.5 - e;
				const double v = across ? 0.5 - e : t;
				double ou = across ? t : 0.5 + e;
				double ov = across ? 0.5 + e : t;
				wrap_place(ou, ov, 1.0);
				CHECK(std::fabs(net_noise(7, u, v, cells) - net_noise(7, ou, ov, cells)) < 1e-4);
				CHECK(std::fabs(net_noise(7, u, v, cells, cells * 2) - net_noise(7, ou, ov, cells, cells * 2)) < 1e-4);
				CHECK(std::fabs(net_shift(7, u, v, cells) + net_shift(7, ou, ov, cells)) < 1e-4);
			}
		}
	}
	float low = 1.0f, high = -1.0f;
	for (int i = 0; i < 4000; ++i) {
		const float n = gradient_fbm3(5, float(i) * 0.13f, float(i % 37) * 0.21f, float(i % 11) * 0.4f, 4);
		low = std::min(low, n);
		high = std::max(high, n);
	}
	CHECK(low < -0.5f);
	CHECK(high > 0.5f);
	CHECK(low > -1.3f);
	CHECK(high < 1.3f);
}
