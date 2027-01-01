#pragma once
// Collision with the ground, only where something can touch it: small tiles (Jolt height fields)
// are made around moving bodies and players and dropped when nothing needs them. Nothing exists
// below the surface; whatever ends up there is brought back up (PhysicsWorld::raise_buried).
//
// Later: tunnels need places where that rule doesn't hold. This class and raise_buried() are the
// only two that know the ground is closed.
#include <Jolt/Jolt.h>

#include <Jolt/Physics/Body/BodyID.h>

#include "core/common/ground_source.h"
#include "core/common/planet.h"

#include <cstddef>
#include <functional>
#include <memory>
#include <unordered_map>
#include <utility>
#include <vector>

namespace JPH {
class PhysicsSystem;
}

namespace unp::physics {

class GroundCollision {
public:
	static constexpr int kTileMeters = 16;

	GroundCollision(JPH::PhysicsSystem &system, std::shared_ptr<const GroundSource> ground);
	~GroundCollision();
	GroundCollision(const GroundCollision &) = delete;
	GroundCollision &operator=(const GroundCollision &) = delete;

	const GroundSource &ground() const { return *m_ground; }
	// Drops all tiles; new ones are placed for this chart.
	void set_chart(const Chart &chart);
	// Makes sure the square x, z +- radius (places, see planet.h) is solid, and the same along the
	// way from there by `ahead_x`, `ahead_z`: where something is about to be. Nothing to its sides
	// or behind it. Cheap if it already is.
	void require(double x, double z, double radius, double ahead_x = 0.0, double ahead_z = 0.0);
	// Call once per step: drops tiles that haven't been required for a few seconds.
	void advance(float dt);
	std::size_t tile_count() const { return m_tiles.size(); }
	// The corner (least x and z) of each tile there is, in metres.
	std::vector<std::pair<double, double>> tile_corners() const;
	// Rocks for which this is true (their middles) aren't there. Takes effect at once.
	using Taken = std::function<bool(double x, double z)>;
	void set_taken(Taken taken);
	// The top of the rock that stands over a place, or `ground` if there is none.
	double top_at(double x, double z, double ground) const;
	// Every rock that is solid now.
	std::vector<GroundRock> solid_rocks() const;
	// Whether a body is one of the ground's tiles (not a rock).
	static bool is_tile(std::uint64_t user_data) { return user_data == kTileTag; }
	// Drops the tiles in the square, to be made again when needed: for a tile that turned out to
	// disagree with the ground (see CharacterController::update).
	void rebuild(double x, double z, double radius);

private:
	static constexpr std::uint64_t kTileTag = 0x47524f554e44ull; // "GROUND"
	struct Tile {
		JPH::BodyID body;
		double last_required = 0.0;
	};
	struct Rocks {
		JPH::BodyID body; // none: no rock stands there
		double last_required = 0.0;
	};
	void require_square(double x, double z, double radius);
	std::vector<GroundRock> rocks_in(std::int64_t cell_x, std::int64_t cell_z) const;
	JPH::BodyID make_rocks(std::int64_t cell_x, std::int64_t cell_z);
	void remove(const JPH::BodyID &body);
	JPH::BodyID make_tile(std::int64_t x, std::int64_t z);

	JPH::PhysicsSystem &m_system;
	std::shared_ptr<const GroundSource> m_ground;
	Chart m_chart;
	std::unordered_map<std::uint64_t, Tile> m_tiles;
	std::unordered_map<std::uint64_t, Rocks> m_rocks; // by squares of GroundSource::kRockCell
	Taken m_taken;
	std::vector<float> m_heights;
	double m_time = 0.0;
	double m_next_sweep = 0.0;
};

} // namespace unp::physics
