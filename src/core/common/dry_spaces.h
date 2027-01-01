#pragma once
// The spaces of a vehicle that are closed off on every side: no water is in them, whatever they sink
// into. Found when it is baked (building::Build::dry_spaces()), asked by the physics
// (PhysicsWorld::set_dry_spaces) and by the picture of the water (water_dry.gdshaderinc).

#include <cstdint>
#include <vector>

namespace unp {

struct DrySpaces {
	float low[3] = { 0, 0, 0 };    // metres, in the frame of the vehicle's body
	float step = 0;                // metres: side of one of its cubes
	int size[3] = { 0, 0, 0 };     // cubes along x, y and z
	std::vector<std::uint8_t> dry; // by x, then y, then z: 255 where it is closed off, else 0
	bool empty() const { return dry.empty(); }
	bool at(float x, float y, float z) const {
		const float in[3] = { (x - low[0]) / step, (y - low[1]) / step, (z - low[2]) / step };
		for (int i = 0; i < 3; ++i) {
			if (!(in[i] >= 0.0f && in[i] < float(size[i]))) {
				return false;
			}
		}
		return dry[std::size_t(in[0]) + std::size_t(size[0]) * (std::size_t(in[1]) + std::size_t(size[1]) * std::size_t(in[2]))] != 0;
	}
};

} // namespace unp
