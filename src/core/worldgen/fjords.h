#pragma once
// Fjords: short, winding arms of the sea on arctic coasts. Only where the land is low, never into
// mountains. Each one starts at the coast and is walked inland from there, so all of them are open
// to the sea and none leaves water standing by itself.

#include <cstdint>
#include <functional>
#include <unordered_map>
#include <vector>

namespace unp::worldgen {

class Fjords {
public:
	struct Point {
		double x = 0.0, z = 0.0;
		float half = 0.0f; // metres from its middle to its shore
	};
	struct Arm {
		std::vector<Point> points; // from the sea to its end
	};
	struct Land {
		float coast = 0.0f; // metres from the coast, negative at sea
		float arctic = 0.0f, rugged = 0.0f;
	};
	using LandAt = std::function<Land(double x, double z)>;

	static constexpr float kLongest = 5200.0f; // metres
	static constexpr float kRuggedest = 0.27f; // of the land they lie in: mountains begin at 0.36

	Fjords(std::uint32_t seed, double size, const LandAt &land);

	// The distance from the coast (metres) with their shores counted as coast. x, z on the map.
	float coast(double x, double z, float coast) const;
	const std::vector<Arm> &arms() const { return m_arms; }

private:
	struct Piece {
		Point a, b;
	};
	static std::uint64_t key(double x, double z);
	void walk(std::uint32_t seed, double x, double z, const LandAt &land);

	std::uint32_t m_seed;
	double m_size;
	int m_edge; // waves across the map
	std::vector<Arm> m_arms;
	std::unordered_map<std::uint64_t, std::vector<Piece>> m_near; // squares of the map -> what may reach into them
};

} // namespace unp::worldgen
