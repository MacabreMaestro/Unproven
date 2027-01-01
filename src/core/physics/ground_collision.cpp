#include <Jolt/Jolt.h>

#include "core/physics/ground_collision.h"

#include "core/physics/frame.h"
#include "core/physics/layers.h"

#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Collision/Shape/HeightFieldShape.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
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

void GroundCollision::remove(const JPH::BodyID &body) {
	if (!body.IsInvalid()) {
		JPH::BodyInterface &bodies = m_system.GetBodyInterface();
		bodies.RemoveBody(body);
		bodies.DestroyBody(body);
	}
}

void GroundCollision::set_chart(const Chart &chart) {
	for (const auto &entry : m_tiles) {
		remove(entry.second.body);
	}
	m_tiles.clear();
	for (const auto &entry : m_rocks) {
		remove(entry.second.body);
	}
	m_rocks.clear();
	m_chart = chart;
}

void GroundCollision::set_taken(Taken taken) {
	m_taken = std::move(taken);
	for (auto &[key, rocks] : m_rocks) {
		remove(rocks.body);
		rocks.body = make_rocks(std::int32_t(key >> 32), std::int32_t(key & 0xffffffffu));
	}
}

std::vector<GroundRock> GroundCollision::rocks_in(std::int64_t cell_x, std::int64_t cell_z) const {
	std::vector<GroundRock> out;
	m_ground->rocks(cell_x, cell_z, out);
	if (m_taken) {
		out.erase(std::remove_if(out.begin(), out.end(), [this](const GroundRock &rock) { return m_taken(rock.x, rock.z); }), out.end());
	}
	return out;
}

std::vector<GroundRock> GroundCollision::solid_rocks() const {
	std::vector<GroundRock> out;
	for (const auto &[key, rocks] : m_rocks) {
		if (!rocks.body.IsInvalid()) {
			for (GroundRock &rock : rocks_in(std::int32_t(key >> 32), std::int32_t(key & 0xffffffffu))) {
				out.push_back(std::move(rock));
			}
		}
	}
	return out;
}

double GroundCollision::top_at(double x, double z, double ground) const {
	constexpr double kCell = GroundSource::kRockCell, kReach = GroundSource::kRockReach;
	double top = ground;
	for (std::int64_t cz = std::int64_t(std::floor((z - kReach) / kCell)); cz <= std::int64_t(std::floor((z + kReach) / kCell)); ++cz) {
		for (std::int64_t cx = std::int64_t(std::floor((x - kReach) / kCell)); cx <= std::int64_t(std::floor((x + kReach) / kCell)); ++cx) {
			for (const GroundRock &rock : rocks_in(cx, cz)) {
				const double px = x - rock.x, pz = z - rock.z;
				for (std::size_t t = 0; t + 2 < rock.triangles.size(); t += 3) {
					const float *a = &rock.points[std::size_t(rock.triangles[t]) * 3];
					const float *b = &rock.points[std::size_t(rock.triangles[t + 1]) * 3];
					const float *c = &rock.points[std::size_t(rock.triangles[t + 2]) * 3];
					const double area = double(b[0] - a[0]) * (c[2] - a[2]) - double(c[0] - a[0]) * (b[2] - a[2]);
					if (std::fabs(area) < 1e-9) {
						continue;
					}
					const double u = ((px - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (pz - a[2])) / area;
					const double v = ((b[0] - a[0]) * (pz - a[2]) - (px - a[0]) * (b[2] - a[2])) / area;
					if (u >= 0.0 && v >= 0.0 && u + v <= 1.0) {
						top = std::max(top, rock.altitude + a[1] + u * (b[1] - a[1]) + v * (c[1] - a[1]));
					}
				}
			}
		}
	}
	return top;
}

JPH::BodyID GroundCollision::make_rocks(std::int64_t cell_x, std::int64_t cell_z) {
	const std::vector<GroundRock> rocks = rocks_in(cell_x, cell_z);
	if (rocks.empty()) {
		return JPH::BodyID();
	}
	// One body that lies level on the planet where the first of them stands, like a tile.
	const JPH::RVec3 middle = to_jolt(m_chart.position({ rocks.front().x, rocks.front().altitude, rocks.front().z }));
	JPH::VertexList points;
	JPH::IndexedTriangleList triangles;
	for (const GroundRock &rock : rocks) {
		const JPH::Vec3 off(float(rock.x - rocks.front().x), float(rock.altitude - rocks.front().altitude), float(rock.z - rocks.front().z));
		const JPH::uint32 first = JPH::uint32(points.size());
		for (std::size_t i = 0; i + 2 < rock.points.size(); i += 3) {
			points.push_back(JPH::Float3(off.GetX() + rock.points[i], off.GetY() + rock.points[i + 1], off.GetZ() + rock.points[i + 2]));
		}
		for (std::size_t t = 0; t + 2 < rock.triangles.size(); t += 3) {
			triangles.push_back(JPH::IndexedTriangle(first + JPH::uint32(rock.triangles[t]), first + JPH::uint32(rock.triangles[t + 1]), first + JPH::uint32(rock.triangles[t + 2])));
		}
	}
	const JPH::ShapeSettings::ShapeResult shape = JPH::MeshShapeSettings(std::move(points), std::move(triangles)).Create();
	if (shape.HasError()) {
		return JPH::BodyID();
	}
	JPH::BodyCreationSettings body(shape.Get(), middle, upright_at(middle), JPH::EMotionType::Static, Layers::NON_MOVING);
	body.mFriction = 0.8f;
	return m_system.GetBodyInterface().CreateAndAddBody(body, JPH::EActivation::DontActivate);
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
	constexpr double kCell = GroundSource::kRockCell;
	radius += GroundSource::kRockReach;
	const std::int64_t rx1 = std::int64_t(std::floor((x + radius) / kCell));
	const std::int64_t rz1 = std::int64_t(std::floor((z + radius) / kCell));
	for (std::int64_t rz = std::int64_t(std::floor((z - radius) / kCell)); rz <= rz1; ++rz) {
		for (std::int64_t rx = std::int64_t(std::floor((x - radius) / kCell)); rx <= rx1; ++rx) {
			const auto [entry, added] = m_rocks.try_emplace(tile_key(rx, rz));
			if (added) {
				entry->second.body = make_rocks(rx, rz);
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
				remove(found->second.body);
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
			remove(it->second.body);
			it = m_tiles.erase(it);
		} else {
			++it;
		}
	}
	for (auto it = m_rocks.begin(); it != m_rocks.end();) {
		if (m_time - it->second.last_required > kKeepSeconds) {
			remove(it->second.body);
			it = m_rocks.erase(it);
		} else {
			++it;
		}
	}
}

} // namespace unp::physics
