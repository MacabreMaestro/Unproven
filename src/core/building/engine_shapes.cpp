#include "core/building/engine_shapes.h"

#include <utility>

#include "core/building/engines.h"

#include <algorithm>
#include <cmath>

namespace unp::building {

namespace {

constexpr float kPi = 3.14159265f;
constexpr std::uint32_t kCase = 0x6E7378, kBarrel = 0x85898D, kHeadIron = 0x4A4E53, kBright = 0xB4B8BC, kOpening = 0x1C1D1F;
constexpr float kShaftRadius = 0.2f; // cells, as shafts have

// Where ports are: how high up a cylinder (of its height above the crankcase), and how far out and high (of
// its width) what goes on it is.
struct PortForm {
	float up, out, half;
};
constexpr std::array<PortForm, kServices> kPorts = { { { 0.70f, 0.26f, 0.13f }, { 0.55f, 0.12f, 0.05f }, { 0.30f, 0.12f, 0.055f }, { 0.70f, 0.26f, 0.12f } } };
bool on_intake(Service kind) { return kind == Service::kAir || kind == Service::kFuel; }

using Flat = std::pair<float, float>;

// Everything here is around the shaft, which is along z from 0: made into the box of the part at the end.
class Pen {
public:
	EngineDrawing out;
	Seen seen = Seen::kAlways; // of what is drawn next

	// What `draw` draws: details, or what is there in their place from far away.
	template <typename Draw>
	void only(Seen when, const Draw &draw) {
		const Seen before = std::exchange(seen, when);
		draw();
		seen = before;
	}

	void side(std::vector<Point> points, const Point &toward, int paint) {
		Point normal;
		for (std::size_t i = 2; i < points.size(); ++i) {
			normal = normal + (points[i - 1] - points[0]).cross(points[i] - points[0]);
		}
		if (normal.length() < 1e-7f) {
			return;
		}
		normal = normal.normalized();
		if (normal.dot(toward) < 0) {
			std::reverse(points.begin(), points.end());
			normal = normal * -1.0f;
		}
		out.sides.push_back({ std::move(points), normal, paint, seen });
	}

	// Something round along `axis` from `foot`: (how thick, how far along) one after the other.
	void round(const Point &foot, const Point &axis, const std::vector<Flat> &profile, int count, int paint, int first_cap = -1, int last_cap = -1) {
		const Point u = axis.cross(std::fabs(axis.z) < 0.9f ? Point{ 0, 0, 1 } : Point{ 1, 0, 0 }).normalized(), v = axis.cross(u);
		const auto at = [&](const Flat &ring, int i) {
			const float angle = 2.0f * kPi * (float(i) + 0.5f) / float(count);
			return foot + axis * ring.second + (u * std::cos(angle) + v * std::sin(angle)) * ring.first;
		};
		for (std::size_t k = 0; k + 1 < profile.size(); ++k) {
			const Flat &a = profile[k], &b = profile[k + 1];
			for (int i = 0; i < count; ++i) {
				const float angle = 2.0f * kPi * float(i + 1) / float(count);
				const Point toward = (u * std::cos(angle) + v * std::sin(angle)) * (b.second - a.second) - axis * (b.first - a.first);
				side({ at(a, i), at(a, i + 1), at(b, i + 1), at(b, i) }, toward, paint);
			}
		}
		for (const auto &[ring, way, cap] : { std::tuple{ profile.front(), -1.0f, first_cap }, std::tuple{ profile.back(), 1.0f, last_cap } }) {
			if (cap >= 0) {
				std::vector<Point> points;
				for (int i = 0; i < count; ++i) {
					points.push_back(at(ring, i));
				}
				side(std::move(points), axis * way, cap);
			}
		}
	}

	// A convex outline across the shaft, along it from z0 to z1.
	void along(const std::vector<Point> &outline, float z0, float z1, int paint, bool ends = true) {
		Point middle;
		for (const Point &p : outline) {
			middle = middle + p * (1.0f / float(outline.size()));
		}
		const auto at = [](Point p, float z) {
			p.z = z;
			return p;
		};
		for (std::size_t i = 0; i < outline.size(); ++i) {
			const Point &a = outline[i], &b = outline[(i + 1) % outline.size()];
			side({ at(a, z0), at(b, z0), at(b, z1), at(a, z1) }, (a + b) * 0.5f - middle, paint);
		}
		for (const auto &[z, way] : { std::pair{ z0, -1.0f }, std::pair{ z1, 1.0f } }) {
			std::vector<Point> points;
			for (const Point &p : outline) {
				points.push_back(at(p, z));
			}
			if (ends) {
				side(std::move(points), { 0, 0, way }, paint);
			}
		}
	}

	// Into whole cells: the shaft goes through the middle of one.
	void fit(float length) {
		Point low{ -0.5f, -0.5f, 0 }, high{ 0.5f, 0.5f, length };
		bool first = true;
		for (const std::vector<Point> &solid : out.solids) {
			for (const Point &p : solid) {
				for (int axis = 0; axis < 2; ++axis) {
					low[axis] = first ? p[axis] : std::min(low[axis], p[axis]);
					high[axis] = first ? p[axis] : std::max(high[axis], p[axis]);
				}
				first = false;
			}
		}
		for (int axis = 0; axis < 2; ++axis) {
			low[axis] = std::floor(low[axis] + 0.5f + 0.01f) - 0.5f;
			high[axis] = std::ceil(high[axis] + 0.5f - 0.01f) - 0.5f;
		}
		out.size = { int(std::lround(high.x - low.x)), int(std::lround(high.y - low.y)), int(std::lround(length)) };
		const Point shift{ -low.x, -low.y, 0 };
		out.middle = shift + Point{ 0, 0, 0.5f * length };
		for (std::vector<Point> &solid : out.solids) {
			for (Point &p : solid) {
				p = p + shift;
			}
		}
		for (EngineDrawing::Side &one : out.sides) {
			for (Point &p : one.points) {
				p = p + shift;
			}
		}
		for (Shaft &shaft : out.shafts) {
			shaft.at = shaft.at + shift;
		}
		for (Port &port : out.ports) {
			port.at = port.at + shift;
		}
	}
};

// One cylinder: what is out from the shaft, across it and along it. Heights from the crankcase (0) to its top (1).
struct Stand {
	Point out, across;
	float flat = 0, height = 1, wide = 1, middle = 0; // `wide`: a cylinder's room along the shaft
	Stand(float angle, float flat_, float reach, float wide_) :
			out{ std::sin(angle), std::cos(angle), 0 }, across{ std::cos(angle), -std::sin(angle), 0 }, flat(flat_), height(reach - flat_), wide(wide_), middle(0.5f * wide_) {}
	Point at(float a, float up, float z = 0.0f) const { return out * (flat + up * height) + across * (a * wide) + Point{ 0, 0, middle + z * wide }; }
	std::vector<Point> outline(const std::vector<Flat> &points) const {
		std::vector<Point> out_;
		for (const Flat &p : points) {
			out_.push_back(at(p.first, p.second));
		}
		return out_;
	}
	// Corners of a box: across, up and all along.
	std::vector<Point> box(float a0, float a1, float up0, float up1) const {
		std::vector<Point> out_;
		for (const float a : { a0, a1 }) {
			for (const float up : { up0, up1 }) {
				for (const float z : { -0.5f, 0.5f }) {
					out_.push_back(at(a, up, z));
				}
			}
		}
		return out_;
	}
};

// A ridge along the shaft, half round.
std::vector<Flat> ridge(float middle, float half, float foot, float top) {
	std::vector<Flat> out;
	for (int i = 0; i <= 6; ++i) {
		const float angle = kPi * float(i) / 6.0f;
		out.push_back({ middle + half * std::cos(angle), foot + (top - foot) * std::sin(angle) });
	}
	return out;
}

std::vector<Flat> block(float half, float foot, float top, float cut) { // its upper edges cut off
	return { { -half, foot }, { half, foot }, { half, top - cut }, { half - cut, top }, { -half + cut, top }, { -half, top - cut } };
}

void draw_cylinder(Pen &pen, const Stand &on, int size, const Crank &crank, float intake) {
	const int count = size == 0 ? 12 : size == 1 ? 14 : 16;
	const auto upright = [&](float a, float z, const std::vector<Flat> &profile, int sides, int paint, int cap) { // thickness by its width, heights as they are
		std::vector<Flat> real;
		for (const Flat &p : profile) {
			real.push_back({ p.first * on.wide, p.second * on.height });
		}
		pen.round(on.at(a, 0, z), on.out, real, sides, paint, -1, cap);
	};
	const auto lengthwise = [&](const std::vector<Flat> &outline, float half, int paint) {
		pen.along(on.outline(outline), on.middle - half * on.wide, on.middle + half * on.wide, paint);
	};

	// The barrel, its foot rounded off: fins for the air to cool, or a smooth jacket of coolant.
	std::vector<Flat> barrel;
	if (crank.liquid) {
		barrel = { { 0.33f, 0 }, { 0.38f, 0.02f }, { 0.42f, 0.06f }, { 0.435f, 0.11f }, { 0.435f, 0.37f }, { 0.455f, 0.39f }, { 0.455f, 0.43f }, { 0.435f, 0.45f }, { 0.435f, 0.56f }, { 0.41f, 0.60f }, { 0.37f, 0.62f } };
	} else {
		barrel = { { 0.33f, 0 }, { 0.39f, 0.02f }, { 0.41f, 0.06f }, { 0.39f, 0.10f }, { 0.34f, 0.12f } };
		const int fins = size == 0 ? 6 : 8;
		const float step = 0.48f / float(fins);
		for (int i = 0; i < fins; ++i) {
			const float foot = 0.13f + step * float(i);
			barrel.insert(barrel.end(), { { 0.45f, foot + 0.3f * step }, { 0.45f, foot + 0.55f * step }, { 0.35f, foot + 0.85f * step } });
		}
	}
	pen.only(Seen::kNear, [&] { upright(0, 0, barrel, count, kBarrelPaint, -1); });
	pen.only(Seen::kFar, [&] { upright(0, 0, { { 0.43f, 0 }, { 0.43f, 0.62f } }, 6, kBarrelPaint, -1); });

	// The head on it.
	const auto plug = [&](float a, float foot, float top) {
		pen.seen = Seen::kNear;
		upright(a, 0, { { 0.045f, foot }, { 0.045f, foot + 0.5f * (top - foot) }, { 0.025f, foot + 0.55f * (top - foot) }, { 0.025f, top } }, 6, kFittingPaint, kOpeningPaint);
		pen.seen = Seen::kAlways;
	};
	const auto cam_cover = [&](float middle, float half, float foot) {
		pen.only(Seen::kNear, [&] { lengthwise(ridge(middle, half, foot, 1.0f), 0.5f, kCoverPaint); });
		pen.only(Seen::kFar, [&] { lengthwise({ { middle - half, foot }, { middle + half, foot }, { middle + 0.5f * half, 0.98f }, { middle - 0.5f * half, 0.98f } }, 0.5f, kCoverPaint); });
	};
	switch (crank.head) {
		case Head::kOverhead:
			lengthwise(block(0.44f, 0.61f, 0.81f, 0.04f), 0.47f, kHeadPaint);
			lengthwise({ { -0.29f, 0.81f }, { 0.29f, 0.81f }, { 0.29f, 0.92f }, { 0.2f, 1.0f }, { -0.2f, 1.0f }, { -0.29f, 0.92f } }, 0.45f, kCoverPaint);
			for (const float z : { -0.3f, 0.3f }) { // its push rods, up from the cams in the crankcase
				pen.only(Seen::kNear, [&] { pen.round(on.at(intake * 0.42f, 0, z), on.out, { { 0.035f * on.wide, 0 }, { 0.035f * on.wide, 0.62f * on.height } }, 6, kFittingPaint); });
			}
			plug(-intake * 0.37f, 0.78f, 0.92f);
			break;
		case Head::kSide:
			// Its valves stand beside the cylinder; the head is a lid.
			lengthwise({ { intake * 0.05f, 0.05f }, { intake * 0.43f, 0.05f }, { intake * 0.43f, 0.62f }, { intake * 0.05f, 0.62f } }, 0.33f, kHeadPaint);
			lengthwise(block(0.455f, 0.61f, 0.72f, 0.03f), 0.47f, kHeadPaint);
			lengthwise(block(0.38f, 0.72f, 0.79f, 0.03f), 0.41f, kCoverPaint);
			for (const float a : { -0.3f, 0.3f }) {
				for (const float z : { -0.32f, 0.0f, 0.32f }) {
					pen.only(Seen::kNear, [&] { upright(a, z, { { 0.04f, 0.78f }, { 0.04f, 0.82f } }, 6, kFittingPaint, kFittingPaint); });
				}
			}
			plug(0, 0.78f, 0.94f);
			break;
		case Head::kSingleCam:
			lengthwise(block(0.45f, 0.61f, 0.82f, 0.05f), 0.49f, kHeadPaint);
			cam_cover(0, 0.25f, 0.82f);
			plug(-intake * 0.37f, 0.79f, 0.93f);
			break;
		case Head::kTwinCam:
			lengthwise(block(0.46f, 0.61f, 0.81f, 0.03f), 0.49f, kHeadPaint);
			cam_cover(-0.27f, 0.17f, 0.81f);
			cam_cover(0.27f, 0.17f, 0.81f);
			plug(0, 0.79f, 0.9f);
			break;
	}

	// Where manifolds go on.
	for (int i = 0; i < kServices; ++i) {
		const Service kind = Service(i);
		if (kind == Service::kCoolant && !crank.liquid) {
			continue;
		}
		const PortForm &form = kPorts[std::size_t(i)];
		const float way = on_intake(kind) ? intake : -intake, r = form.half * 0.8f * on.wide;
		const float from = 0.36f * on.wide, to = kCylinderHalf * on.wide;
		pen.only(Seen::kNear, [&] { pen.round(on.at(0, form.up), on.across * way, { { r, from }, { r, to }, { r * 0.62f, to } }, 8, kFittingPaint, -1, kOpeningPaint); });
	}
}

std::vector<Point> around(int sides, float flat, float first) { // an outline of so many sides, one of them at the angle `first`
	std::vector<Point> out;
	for (int i = 0; i < sides; ++i) {
		const float angle = first + (float(i) + 0.5f) * 2.0f * kPi / float(sides), r = flat / std::cos(kPi / float(sides));
		out.push_back({ r * std::sin(angle), r * std::cos(angle), 0 });
	}
	return out;
}

} // namespace

EngineDrawing draw_engine(const Shape &form, std::uint32_t setup) {
	const Crank crank = Crank::of(setup);
	const EngineSize &size = kEngineSize[std::size_t(form.engine_size)];
	const CrankForm made = crank_form(form, crank);
	const float length = float(size.length), half = 0.5f * float(size.across);
	const float first = form.radial ? made.angles[0] : float(crank.roll) * kPi / 6.0f;
	Pen pen;
	const std::vector<Point> outline = around(made.sides, made.flat, first);

	// What is in the way of others: a square, as wide as one side of six; all of it with cylinders all around.
	std::vector<Point> &middle = pen.out.solids.emplace_back();
	for (const float z : { 0.0f, length }) {
		if (form.radial) {
			for (const Point &p : outline) {
				middle.push_back({ p.x, p.y, z });
			}
		} else {
			middle.insert(middle.end(), { { -half, -half, z }, { half, -half, z }, { half, half, z }, { -half, half, z } });
		}
	}

	pen.along(outline, 0, length, kCasePaint);
	const float flange = form.radial ? 0.55f * made.flat : 0.62f * made.flat, proud = 0.03f * std::sqrt(length);
	pen.seen = Seen::kNear;
	for (const auto &[z, way] : { std::pair{ 0.0f, -1.0f }, std::pair{ length, 1.0f } }) { // where the shaft comes out
		pen.round({ 0, 0, z }, { 0, 0, way }, { { flange, 0 }, { flange * 0.94f, proud } }, 16, kHeadPaint, -1, kHeadPaint);
		pen.only(Seen::kFar, [&] { pen.round({ 0, 0, z }, { 0, 0, way }, { { flange, 0 }, { flange * 0.94f, proud } }, 8, kHeadPaint, -1, kHeadPaint); });
		pen.round({ 0, 0, z }, { 0, 0, way }, { { kShaftRadius, proud }, { kShaftRadius, 2.0f * proud } }, 8, kFittingPaint, -1, kFittingPaint);
		pen.out.shafts.push_back({ { 0, 0, z }, { 0, 0, way } });
	}
	if (!form.radial) {
		for (int i = 0; i < 6; ++i) { // a cover where there could be a cylinder
			if (crank.mask >> i & 1u) {
				continue;
			}
			const float angle = (float(i) + 0.5f * float(crank.roll)) * kPi / 3.0f;
			const Point up{ std::sin(angle), std::cos(angle), 0 }, across{ std::cos(angle), -std::sin(angle), 0 };
			const float wide = 0.36f * float(size.across), deep = 0.36f * length, out = 0.04f * length;
			const auto at = [&](float a, float z, float o) { return up * (made.flat + o) + across * a + Point{ 0, 0, 0.5f * length + z }; };
			std::array<Point, 4> foot, top;
			for (int k = 0; k < 4; ++k) {
				const float a = k == 1 || k == 2 ? wide : -wide, z = k >= 2 ? deep : -deep;
				foot[std::size_t(k)] = at(a, z, 0);
				top[std::size_t(k)] = at(a * (1.0f - out / wide), z * (1.0f - out / deep), out);
			}
			for (std::size_t k = 0; k < 4; ++k) {
				const std::size_t next = (k + 1) % 4;
				pen.side({ foot[k], foot[next], top[next], top[k] }, (foot[k] + foot[next]) * 0.5f - at(0, 0, 0) + up, kCasePaint);
			}
			pen.side({ top[0], top[1], top[2], top[3] }, up, kCasePaint);
		}
	}
	pen.seen = Seen::kAlways;
	for (std::size_t i = 0; i < made.angles.size(); ++i) {
		const Stand on(made.angles[i], made.flat, made.reach, length);
		const bool other = (crank.sides >> (form.radial ? 0 : made.slots[i]) & 1u) != 0;
		const float intake = other ? -1.0f : 1.0f;
		pen.out.solids.push_back(on.box(-kCylinderHalf, kCylinderHalf, 0, 1));
		draw_cylinder(pen, on, form.engine_size, crank, intake);
		for (int k = 0; k < kServices; ++k) {
			const Service kind = Service(k);
			if (kind == Service::kCoolant && !crank.liquid) {
				continue;
			}
			Port port;
			port.kind = kind;
			port.slot = made.slots[i];
			port.way = on.across * (on_intake(kind) ? intake : -intake);
			port.at = on.at(0, kPorts[std::size_t(k)].up) + port.way * (kCylinderHalf * on.wide);
			port.out = on.out;
			pen.out.ports.push_back(port);
		}
	}
	pen.out.colors = { kCase, kBarrel, kHeadIron, Shape::kPlacedColor, kBright, kOpening };
	pen.fit(length);
	return pen.out;
}

EngineDrawing draw_manifold(const Shape &form, std::uint32_t setup) {
	const Fitting fitting = Fitting::of(setup);
	Shape engine; // the section it is for
	engine.drive = Drive::kEngine;
	engine.engine_size = fitting.size;
	engine.radial = fitting.radial > 0;
	Crank crank;
	crank.roll = fitting.roll;
	crank.count = std::max(0, fitting.radial - 1);
	crank.mask = engine.radial ? 0 : 1u << fitting.slot;
	const CrankForm made = crank_form(engine, crank);
	const float length = float(kEngineSize[std::size_t(fitting.size)].length);
	const Stand on(made.angles[std::size_t(engine.radial ? fitting.slot : 0)], made.flat, made.reach, length);
	const PortForm &port = kPorts[std::size_t(form.service)];
	const float way = on_intake(form.service) == !fitting.other ? 1.0f : -1.0f;
	Pen pen;
	const float half = port.half * length / on.height; // as heights go
	pen.out.solids.push_back(on.box(way * kCylinderHalf, way * (kCylinderHalf + port.out), port.up - half, port.up + half));

	// The tube, on to those of the cylinders before and after it, and what leads from it to the port.
	const float r = port.half * length, middle = kCylinderHalf + port.out - port.half;
	const Point axis = on.at(way * middle, port.up) - Point{ 0, 0, on.middle };
	pen.only(Seen::kFar, [&] { pen.round(axis, { 0, 0, 1 }, { { r, 0 }, { r, length } }, 4, kTubePaint, kTubePaint, kTubePaint); });
	pen.seen = Seen::kNear;
	pen.round(axis, { 0, 0, 1 }, { { r, 0 }, { r, length } }, 10, kTubePaint, kTubePaint, kTubePaint);
	const Point foot = on.at(way * kCylinderHalf, port.up);
	const float neck = (middle - kCylinderHalf) * length;
	if (neck > 0.02f) {
		pen.round(foot, on.across * way, { { r * 1.12f, 0 }, { r * 1.12f, 0.03f * length }, { r * 0.85f, 0.03f * length }, { r * 0.85f, neck } }, 8, kFlangePaint);
	}
	for (const float z : { 0.06f, 0.88f }) { // bands around it
		pen.round(axis + Point{ 0, 0, z * length }, { 0, 0, 1 }, { { r, 0 }, { r * 1.08f, 0 }, { r * 1.08f, 0.06f * length }, { r, 0.06f * length } }, 10, kFlangePaint);
	}
	Port own;
	own.kind = form.service;
	own.slot = fitting.slot;
	own.at = foot;
	own.way = on.across * -way;
	own.out = on.out;
	pen.out.ports.push_back(own);
	constexpr std::array<std::uint32_t, kServices> kTubes = { 0xA9AEB3, 0x9C6B30, 0x35506B, 0x6B4A3A };
	pen.out.colors = { kTubes[std::size_t(form.service)], kHeadIron };
	pen.fit(length);
	return pen.out;
}

} // namespace unp::building
