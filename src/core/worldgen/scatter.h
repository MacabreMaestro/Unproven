#pragma once
// Small things on the ground: grass, stones, shrubs, plants under water. Like the ground they follow from the seed
// and the place alone, so every player sees the same ones and nothing needs to be saved or sent.
// They come in square cells that are loaded within the second, shorter view distance.

#include "core/common/build_queue.h"
#include "core/worldgen/terrain_streamer.h"
#include "core/worldgen/world_surface.h"

#include <cstdint>
#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::worldgen {

// Four shapes of stone: round, flat, tall and pointed. On the floor of seas and lakes: seagrass in
// meadows, long strings of it here and there, and tall weeds. In rainforest: small ferns all over the ground.
enum class ScatterKind { Grass, Shrub, RoundStone, FlatStone, TallStone, PointedStone, Seagrass, Weed, SmallFern, LongGrass, Count };
inline bool is_stone(ScatterKind kind) { return kind >= ScatterKind::RoundStone && kind <= ScatterKind::PointedStone; }
inline bool grows_under_water(ScatterKind kind) { return kind == ScatterKind::Seagrass || kind == ScatterKind::Weed || kind == ScatterKind::LongGrass; }
constexpr int kScatterKinds = int(ScatterKind::Count);

struct ScatterItem {
	float x, y, z; // from the cell's corner; y = height
	float yaw;     // radians
	float scale;
	float stretch; // height compared to the width
	float arctic, desert; // 0..1
	float chance;  // 0..1, random: for small differences in looks
	float rock;    // 0..1, how rocky the ground is
	float slope_x, slope_z; // rise per metre of the ground there
	float deep = 0.0f; // metres of water over it, for plants in it
	float damp = 0.0f; // 0..1, how much of a rainforest it stands in
};

struct ScatterKey {
	std::int32_t x = 0;
	std::int32_t z = 0;
	bool operator==(const ScatterKey &o) const { return x == o.x && z == o.z; }
};
struct ScatterKeyHash {
	std::size_t operator()(const ScatterKey &k) const { return ChunkKeyHash()({ 0, k.x, k.z }); }
};

struct ScatterCell {
	static constexpr int kSide = 32; // metres
	ScatterKey key;
	// In random order: drawing only the first part thins a cell out evenly.
	std::vector<ScatterItem> items[kScatterKinds];
};

// Now and then a stone is a rock, taller than a man at times: solid (Forests), unlike the others. Rarest
// in the open, more of them where it is rocky or cold. The same ones build_scatter() has, first in its lists.
constexpr float kBigRock = 1.3f; // stones of this `scale` and more
struct BigRock {
	ScatterKind kind;
	ScatterItem item;
};
std::vector<BigRock> big_rocks(const WorldSurface &surface, const ScatterKey &key);
// Half their sides and their height, in units of `scale` (ScatterMeshes.stone).
constexpr float kStoneSize[4][3] = { { 0.95f, 0.72f, 0.85f }, { 1.15f, 0.4f, 0.95f }, { 0.7f, 1.05f, 0.62f }, { 0.8f, 1.2f, 0.7f } };

ScatterCell build_scatter(const WorldSurface &surface, const ScatterKey &key);

// Which cells a camera needs: all around within kAllAround, further away only in and just
// outside the view, so nothing pops up when the camera swings round.
class ScatterStreamer {
public:
	static constexpr double kAllAround = 40.0;
	static constexpr double kMargin = 0.25; // radians beyond the edge of the view

	ScatterStreamer(std::shared_ptr<const WorldSurface> surface, int threads);

	// `reach`: how far cells are loaded. Uses the view's position, direction and above_ground.
	void update(const TerrainView &view, double reach);
	bool take(ScatterCell &out);
	std::vector<ScatterKey> expired();
	int missing() const { return m_missing; }

private:
	struct Cell {
		bool loaded = false;
		int last_needed = 0;
	};
	std::shared_ptr<const WorldSurface> m_surface;
	std::unordered_map<ScatterKey, Cell, ScatterKeyHash> m_cells;
	int m_round = 0;
	int m_missing = 0;
	BuildQueue<ScatterKey, ScatterKeyHash, ScatterCell> m_queue; // last: its threads use the rest
};

} // namespace unp::worldgen
