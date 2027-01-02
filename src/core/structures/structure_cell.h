#pragma once
// A square of the world as it is drawn: what stands in it, its streets and roads laid over the ground,
// and the order in which it is given up with distance. Made on worker threads (StructureStreamer).

#include "core/common/build_queue.h"
#include "core/structures/structure_plan.h"
#include "core/worldgen/scatter.h"

#include <cstdint>
#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::structures {

struct CellItem {
	StructureId id = 0;
	float x = 0.0f, y = 0.0f, z = 0.0f; // from the cell's corner; y = altitude
	float sin = 0.0f, cos = 1.0f, roll = 0.0f, pitch = 0.0f;
	Kind kind = Kind::House;
	std::uint8_t row = 0, nation = 0, chance = 0;
	bool prepared = false;
	float wire_x = 0.0f, wire_y = 0.0f, wire_z = 0.0f; // the foot of the pole its wires run to, if `wired`
	StructureId wired = 0;
};

// Streets as triangles, clockwise from above.
struct WayMesh {
	std::vector<float> positions; // x, y, z from the cell's corner
	std::vector<float> places;    // metres across from the middle and along, for each corner
	std::vector<std::uint8_t> looks; // what it is (WayLook), half its width in 1/8 m, which lies on top, its own number
	std::vector<std::int32_t> indices;
};
enum class WayLook : std::uint8_t { Dirt, Paved, Main, Concrete, Walk, Patch = 16, Desert = 32 }; // Patch is added where ways meet, Desert where it is one

struct StructureCell {
	static constexpr int kSide = 512;
	worldgen::ScatterKey key; // its number: corner = key * kSide
	std::vector<CellItem> items; // those drawn furthest first
	WayMesh near;  // on every triangle of the ground
	WayMesh far;   // plain bands
	float lowest = 0.0f, highest = 0.0f;
};

StructureCell build_structure_cell(const worldgen::WorldSurface &surface, const worldgen::ScatterKey &key);

class StructureStreamer {
public:
	StructureStreamer(std::shared_ptr<const worldgen::WorldSurface> surface, int threads);
	void update(double x, double z, double reach);
	bool take(StructureCell &out);
	std::vector<worldgen::ScatterKey> expired(); // beyond reach: free them
	int missing(double distance) const;          // cells within `distance` that aren't there yet

private:
	double away(const worldgen::ScatterKey &key) const;
	std::shared_ptr<const worldgen::WorldSurface> m_surface;
	std::unordered_map<worldgen::ScatterKey, bool, worldgen::ScatterKeyHash> m_cells; // wanted ones -> there
	double m_x = 0.0, m_z = 0.0, m_reach = -1.0;
	BuildQueue<worldgen::ScatterKey, worldgen::ScatterKeyHash, StructureCell> m_queue; // last: its threads use the rest
};

} // namespace unp::structures
