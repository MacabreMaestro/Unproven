#pragma once
// How far it is to the shore of the sea wherever something swims, floats or stands near one, for the
// waves that roll in there (core/common/surf.h). Kept in squares, measured on a thread of its own the
// first time something is there (none of these waves until that is done, a few hundredths of a second).

#include "core/common/ground_source.h"
#include "core/common/shore_distance.h"

#include <cstdint>
#include <future>
#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::physics {

class ShoreMap {
public:
	static constexpr double kTile = 128.0;   // metres
	static constexpr double kMargin = 112.0; // measured around it, more than the waves begin out at sea
	static constexpr double kStep = 4.0;    // the ground's own corners
	static constexpr std::size_t kMost = 48; // tiles kept

	explicit ShoreMap(std::shared_ptr<const GroundSource> ground) : m_ground(std::move(ground)) {}
	~ShoreMap();

	struct Shore {
		double out;      // metres from the shore, below 0 on land
		double way_x, way_z; // the way to the shore, a unit vector (0, 0 where there is none)
	};
	// Whether it is known there. Asking makes it known soon.
	bool at(double x, double z, Shore &out);
	// Waits until what has been asked for is measured (tests).
	void finish();

private:
	struct Tile {
		std::vector<float> out; // (kTile / kStep + 1) squared
		std::uint64_t asked = 0;
		bool ready = false;
	};
	void collect();

	std::shared_ptr<const GroundSource> m_ground;
	std::unordered_map<std::uint64_t, Tile> m_tiles;
	std::future<std::vector<float>> m_job;
	std::uint64_t m_measuring = 0;
	std::uint64_t m_clock = 0;
};

} // namespace unp::physics
