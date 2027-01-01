#include "core/worldgen/fjords.h"

#include "core/worldgen/net.h"
#include "core/worldgen/noise.h"

#include <algorithm>
#include <cmath>

namespace unp::worldgen {

namespace {
constexpr double kApart = 6500.0;     // metres: about one try in a square this wide
constexpr double kStep = 320.0;       // metres between their points
constexpr double kSquare = 1600.0;    // metres, see m_near
constexpr float kMostHalf = 230.0f;   // metres
// Beyond their shores land counts as further from the coast than it is, more and more: a fjord
// changes the land beside it only for about a kilometre.
constexpr float kFades = 300.0f;
constexpr double kTouches = 1500.0;   // metres from its middle: nothing further away changes
constexpr float kFurthestIn = 6000.0f;
} // namespace

std::uint64_t Fjords::key(double x, double z) {
	return (std::uint64_t(std::uint32_t(std::int32_t(std::floor(x / kSquare)))) << 32) | std::uint32_t(std::int32_t(std::floor(z / kSquare)));
}

Fjords::Fjords(std::uint32_t seed, double size, const LandAt &land) :
		m_seed(seed), m_size(size), m_edge(net_cells(size / 190.0)) {
	const int cells = int(size / kApart);
	for (int cz = 0; cz < cells; ++cz) {
		for (int cx = 0; cx < cells; ++cx) {
			Rng rng((std::uint64_t(seed) << 32) ^ (std::uint64_t(std::uint32_t(cx)) << 16) ^ std::uint32_t(cz));
			const double x = (cx + double(rng.uniform())) * kApart - size * 0.5;
			const double z = (cz + double(rng.uniform())) * kApart - size * 0.5;
			const Land here = land(x, z);
			if (here.arctic > 0.6f && here.rugged < kRuggedest && std::fabs(here.coast) < float(kApart)) {
				walk(rng.next_u32(), x, z, land);
			}
		}
	}
	for (const Arm &arm : m_arms) {
		for (std::size_t i = 0; i + 1 < arm.points.size(); ++i) {
			const Point &a = arm.points[i];
			const Point &b = arm.points[i + 1];
			for (double z = std::floor((std::min(a.z, b.z) - kTouches) / kSquare) * kSquare; z <= std::max(a.z, b.z) + kTouches; z += kSquare) {
				for (double x = std::floor((std::min(a.x, b.x) - kTouches) / kSquare) * kSquare; x <= std::max(a.x, b.x) + kTouches; x += kSquare) {
					m_near[key(x + 1.0, z + 1.0)].push_back({ a, b });
				}
			}
		}
	}
}

void Fjords::walk(std::uint32_t seed, double x, double z, const LandAt &land) {
	Rng rng(seed);
	// Which way it is inland, and how much further from the coast each metre gets.
	const auto inland = [&](double at_x, double at_z, double &way_x, double &way_z) {
		constexpr double kApartBy = 120.0;
		way_x = double(land(at_x + kApartBy, at_z).coast - land(at_x - kApartBy, at_z).coast) / (2.0 * kApartBy);
		way_z = double(land(at_x, at_z + kApartBy).coast - land(at_x, at_z - kApartBy).coast) / (2.0 * kApartBy);
		const double length = std::sqrt(way_x * way_x + way_z * way_z);
		if (length > 1e-6) {
			way_x /= length;
			way_z /= length;
		}
		return length;
	};
	const double edge = m_size * 0.5 - double(kLongest) - 2.0 * kTouches;
	const auto fits = [&](double at_x, double at_z, const Land &there) {
		return there.arctic > 0.6f && there.rugged < kRuggedest && std::fabs(at_x) < edge && std::fabs(at_z) < edge;
	};
	// To the coast from there.
	double way_x = 0.0, way_z = 0.0;
	Land here = land(x, z);
	for (int i = 0; i < 10 && std::fabs(here.coast) > 12.0f; ++i) {
		const double steep = inland(x, z, way_x, way_z);
		const double go = std::clamp(double(here.coast) / std::max(steep, 0.3), -1500.0, 1500.0);
		x -= way_x * go;
		z -= way_z * go;
		if (std::fabs(x) > edge || std::fabs(z) > edge) {
			return;
		}
		here = land(x, z);
	}
	if (std::fabs(here.coast) > 12.0f || !fits(x, z, here) || inland(x, z, way_x, way_z) < 0.3) {
		return;
	}
	const double longest = 1500.0 + (double(kLongest) - 1500.0) * double(rng.uniform());
	const float mouth = 95.0f + (kMostHalf - 95.0f) * rng.uniform();
	Arm arm;
	arm.points.push_back({ x - way_x * 420.0, z - way_z * 420.0, 0.0f });
	arm.points.push_back({ x, z, 0.0f });
	double go_x = way_x, go_z = way_z;
	double bend = 0.0;
	for (double gone = kStep; gone < longest; gone += kStep) {
		inland(x, z, way_x, way_z);
		bend = 0.55 * bend + 0.55 * (double(rng.uniform()) - 0.5) * 2.0;
		const double next_x = go_x + 0.22 * way_x - go_z * bend;
		const double next_z = go_z + 0.22 * way_z + go_x * bend;
		const double length = std::max(std::sqrt(next_x * next_x + next_z * next_z), 1e-6);
		go_x = next_x / length;
		go_z = next_z / length;
		x += go_x * kStep;
		z += go_z * kStep;
		// Room for its shores too.
		bool low = true;
		for (const double aside : { 0.0, 700.0, -700.0 }) {
			low = low && fits(x - go_z * aside, z + go_x * aside, land(x - go_z * aside, z + go_x * aside));
		}
		if (!low || land(x, z).coast < 160.0f) { // mountains, or the sea on the other side
			break;
		}
		arm.points.push_back({ x, z, 0.0f });
	}
	if (arm.points.size() < 5) {
		return; // hardly more than a bay
	}
	for (std::size_t i = 0; i < arm.points.size(); ++i) {
		const float left = 1.0f - float(i) / float(arm.points.size() - 1);
		arm.points[i].half = 30.0f + (mouth - 30.0f) * left * (0.35f + 0.65f * left);
	}
	m_arms.push_back(std::move(arm));
}

float Fjords::coast(double x, double z, float coast) const {
	if (m_near.empty() || coast > kFurthestIn || coast < -1200.0f) {
		return coast;
	}
	const auto found = m_near.find(key(x, z));
	if (found == m_near.end()) {
		return coast;
	}
	float shore = 1e9f;
	for (const Piece &piece : found->second) {
		const double way_x = piece.b.x - piece.a.x, way_z = piece.b.z - piece.a.z;
		const double t = std::clamp(((x - piece.a.x) * way_x + (z - piece.a.z) * way_z) / (way_x * way_x + way_z * way_z), 0.0, 1.0);
		const double dx = x - piece.a.x - way_x * t, dz = z - piece.a.z - way_z * t;
		shore = std::min(shore, float(std::sqrt(dx * dx + dz * dz)) - (piece.a.half + (piece.b.half - piece.a.half) * float(t)));
	}
	if (shore > float(kTouches)) {
		return coast;
	}
	shore += 16.0f * net_noise(m_seed, x / m_size, z / m_size, m_edge);
	return std::min(coast, shore > 0.0f ? shore + shore * shore / kFades : shore);
}

} // namespace unp::worldgen
