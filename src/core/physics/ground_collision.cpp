#include <Jolt/Jolt.h>

#include "core/physics/ground_collision.h"

#include "core/physics/frame.h"
#include "core/physics/layers.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/Shape/HeightFieldShape.h>
#include <Jolt/Physics/PhysicsSystem.h>

#include <algorithm>
#include <cmath>

namespace unp::physics {

namespace {

constexpr double kKeepSeconds = 1.0;
constexpr double kFurthestAhead = 600.0; // metres
// Jolt needs an even number of samples. 5 make 4 cells; the last row and column are left open.
constexpr int kSamples = GroundCollision::kTileMeters / kGroundCell + 2;

std::uint64_t tile_key(std::int64_t x, std::int64_t z) {
	return (std::uint64_t(std::uint32_t(std::int32_t(x))) << 32) | std::uint32_t(std::int32_t(z));
}

} // namespace

GroundCollision::GroundCollision(JPH::PhysicsSystem &system, std::shared_ptr<const GroundSource> ground) :
		m_system(system), m_ground(std::move(ground)), m_heights(std::size_t(kSamples) * kSamples) {}

GroundCollision::~GroundCollision() { set_chart(m_chart); }

void GroundCollision::remove(const Tile &tile) {
	if (!tile.body.IsInvalid()) {
		JPH::BodyInterface &bodies = m_system.GetBodyInterface();
		bodies.RemoveBody(tile.body);
		bodies.DestroyBody(tile.body);
	}
}

void GroundCollision::set_chart(const Chart &chart) {
	for (const auto &entry : m_tiles) {
		remove(entry.second);
	}
	m_tiles.clear();
	m_chart = chart;
}

JPH::BodyID GroundCollision::make_tile(std::int64_t x, std::int64_t z) {
	m_ground->heights(x * kTileMeters, z * kTileMeters, kSamples, m_heights.data());
	for (int i = 0; i < kSamples; ++i) {
		m_heights[std::size_t(kSamples - 1) * kSamples + i] = JPH::HeightFieldShapeConstants::cNoCollisionValue;
		m_heights[std::size_t(i) * kSamples + kSamples - 1] = JPH::HeightFieldShapeConstants::cNoCollisionValue;
	}
	JPH::HeightFieldShapeSettings settings(m_heights.data(), JPH::Vec3::sZero(), JPH::Vec3(float(kGroundCell), 1.0f, float(kGroundCell)), kSamples);
	settings.mBitsPerSample = 16; // within millimetres of the mesh
	const JPH::ShapeSettings::ShapeResult shape = settings.Create();
	if (shape.HasError()) {
		return JPH::BodyID();
	}
	// Each tile lies flat on the planet: level at its middle (its edges are off by 0.02 mm).
	constexpr float kHalf = 0.5f * kTileMeters;
	const JPH::RVec3 middle = to_jolt(m_chart.position({ double(x * kTileMeters) + kHalf, 0.0, double(z * kTileMeters) + kHalf }));
	const JPH::Quat level = upright_at(middle);
	JPH::BodyCreationSettings body(shape.Get(), middle - level * JPH::Vec3(kHalf, 0, kHalf), level, JPH::EMotionType::Static, Layers::NON_MOVING);
	body.mFriction = 0.8f;
	body.mUserData = kTileTag;
	return m_system.GetBodyInterface().CreateAndAddBody(body, JPH::EActivation::DontActivate);
}

void GroundCollision::require(double x, double z, double radius, double ahead_x, double ahead_z) {
	if (!(std::fabs(x) < 1e8 && std::fabs(z) < 1e8 && std::fabs(ahead_x) < 1e8 && std::fabs(ahead_z) < 1e8)) {
		return; // not a real position
	}
	require_square(x, z, radius);
	const double length = std::hypot(ahead_x, ahead_z);
	const double far = std::min(length, kFurthestAhead);
	const double step = std::max(radius, 1.0);
	for (double at = step; length > 0.1 && at < far + step; at += step) {
		const double share = std::min(at, far) / length;
		require_square(x + ahead_x * share, z + ahead_z * share, radius);
	}
}

std::vector<std::pair<double, double>> GroundCollision::tile_corners() const {
	std::vector<std::pair<double, double>> out;
	for (const auto &entry : m_tiles) {
		out.emplace_back(double(std::int32_t(entry.first >> 32)) * kTileMeters, double(std::int32_t(entry.first & 0xffffffffu)) * kTileMeters);
	}
	return out;
}

void GroundCollision::require_square(double x, double z, double radius) {
	const std::int64_t x1 = std::int64_t(std::floor((x + radius) / kTileMeters));
	const std::int64_t z1 = std::int64_t(std::floor((z + radius) / kTileMeters));
	for (std::int64_t tz = std::int64_t(std::floor((z - radius) / kTileMeters)); tz <= z1; ++tz) {
		for (std::int64_t tx = std::int64_t(std::floor((x - radius) / kTileMeters)); tx <= x1; ++tx) {
			const auto [entry, added] = m_tiles.try_emplace(tile_key(tx, tz));
			if (added) {
				entry->second.body = make_tile(tx, tz);
			}
			entry->second.last_required = m_time;
		}
	}
}

void GroundCollision::rebuild(double x, double z, double radius) {
	const std::int64_t x1 = std::int64_t(std::floor((x + radius) / kTileMeters));
	const std::int64_t z1 = std::int64_t(std::floor((z + radius) / kTileMeters));
	for (std::int64_t tz = std::int64_t(std::floor((z - radius) / kTileMeters)); tz <= z1; ++tz) {
		for (std::int64_t tx = std::int64_t(std::floor((x - radius) / kTileMeters)); tx <= x1; ++tx) {
			const auto found = m_tiles.find(tile_key(tx, tz));
			if (found != m_tiles.end()) {
				remove(found->second);
				m_tiles.erase(found);
			}
		}
	}
}

void GroundCollision::advance(float dt) {
	m_time += dt;
	if (m_time < m_next_sweep) {
		return;
	}
	m_next_sweep = m_time + 0.25;
	for (auto it = m_tiles.begin(); it != m_tiles.end();) {
		if (m_time - it->second.last_required > kKeepSeconds) {
			remove(it->second);
			it = m_tiles.erase(it);
		} else {
			++it;
		}
	}
}

} // namespace unp::physics
