#pragma once
// Trees and bushes. Like everything that grows they follow from the seed and the place alone, so
// every player has the same forests and nothing about them is saved or sent.
//
// They are decided in blocks of 32 m (build_trees), which physics can ask for anywhere; for
// drawing, blocks are gathered into cells that are loaded around the camera (ForestStreamer).

#include "core/common/build_queue.h"
#include "core/worldgen/scatter.h"
#include "core/worldgen/world_surface.h"

#include <cstdint>
#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::worldgen {

// The order is that of the colours in tree_common.gdshaderinc and the models in TreeMeshes.
enum class TreeKind : std::uint8_t { Spruce, Pine, Oak, Birch, Maple, Gnarly, Cactus, Bush, DryBush, Palm, Rainforest, Fern, Jungle, Dead, Count };
constexpr int kTreeKinds = int(TreeKind::Count);
// How many models there are of each kind, and which is its first (tree_common.gdshaderinc has the
// same list the other way round).
constexpr int kTreeVariants[kTreeKinds] = { 3, 3, 4, 3, 4, 4, 8, 3, 2, 2, 4, 3, 2, 7 };
constexpr int kFirstTreeModel[kTreeKinds] = { 0, 3, 6, 10, 13, 17, 21, 29, 32, 34, 36, 40, 43, 45 };
constexpr int kTreeModels = 52;
// Dead wood (TreeKind::Dead): a trunk that lies there, one that still stands, a fallen branch, a thick
// old log, a stump, a short broken piece, a tree that the wind tore out with its roots.
constexpr int kFallenTrunk = 0, kStandingTrunk = 1, kFallenBranch = 2, kOldLog = 3, kStump = 4, kBrokenLog = 5, kUprooted = 6;
// Whether that lies along its own x and is solid there.
inline bool is_log(TreeKind kind, int variant) {
	return kind == TreeKind::Dead && variant != kStandingTrunk && variant != kFallenBranch && variant != kStump;
}

// Low things, only drawn close by: bushes, ferns and dead wood.
inline bool is_bush(TreeKind kind) { return kind == TreeKind::Bush || kind == TreeKind::DryBush || kind >= TreeKind::Fern; }

struct TreeItem {
	float x, y, z;     // from the block's or cell's corner; y = height of the ground
	float yaw;         // radians
	float height;      // metres
	float width;       // compared to the model's, about 1
	float arctic, desert; // 0..1
	float damp;        // 0..1, how much of a rainforest it stands in: moss, dark bark, rot
	float tilt;        // radians its own +x points up: what lies on a slope
	float chance;      // 0..1, random: small differences in colour and season
	TreeKind kind;
	std::uint8_t variant;
	bool under;        // part of the thick undergrowth of rainforest, drawn only near the camera
	int model() const { return kFirstTreeModel[int(kind)] + variant; }
};

// Radius of its trunk near the ground, metres. 0 for bushes (and fallen branches): they bend aside,
// nothing hits them. A log (is_log()) lies along its own x, `height` metres long.
float trunk_radius(const TreeItem &tree);

// How much of the ground trees cover there, 0..1. `slope`: rise per metre (0 if not known).
// Forests lie mostly in and around mountains and thin out slowly into open land, with stragglers
// everywhere; none on ice, beaches, steep ground or high up. Deserts have next to nothing; rainforest
// is thick almost everywhere.
float forest_cover(const WorldSurface &surface, double x, double z, const SurfacePoint &ground, float slope);

constexpr int kTreeBlock = 32; // metres
// Appends the trees of one block, places from its corner plus (offset_x, offset_z).
void build_trees(const WorldSurface &surface, std::int64_t block_x, std::int64_t block_z, float offset_x, float offset_z, std::vector<TreeItem> &out);

// A rectangle where trees and bushes were taken away. `yaw` turns it like a thing seen from above.
struct Clearing {
	double x = 0.0, z = 0.0;           // its middle
	double half_x = 0.0, half_z = 0.0; // metres
	double yaw = 0.0;
	bool holds(double px, double pz) const;
	double radius() const;
};

struct ForestCell {
	static constexpr int kSide = 256; // metres
	ScatterKey key;
	// In random order, trees before bushes before the undergrowth: drawing only the first part thins
	// a cell out evenly.
	std::vector<TreeItem> items;
	int trees = 0; // how many of them aren't bushes
	int sparse = 0; // how many of them aren't undergrowth
	float lowest = 0.0f;
	float highest = 0.0f; // tops of trees
	// Takes away what stands in it. False if nothing did.
	bool clear(const Clearing &area);
};
ForestCell build_forest(const WorldSurface &surface, const ScatterKey &key);

// Which cells a camera needs: all around, so turning round never shows a gap.
class ForestStreamer {
public:
	ForestStreamer(std::shared_ptr<const WorldSurface> surface, int threads);
	void update(double x, double z, double reach);
	bool take(ForestCell &out);
	std::vector<ScatterKey> expired(); // beyond reach: free them
	// Cells not loaded yet whose nearest corner is within `distance` of the camera.
	int missing(double distance) const;

private:
	double away(const ScatterKey &key) const;
	std::shared_ptr<const WorldSurface> m_surface;
	std::unordered_map<ScatterKey, bool, ScatterKeyHash> m_cells; // wanted ones -> loaded
	double m_x = 0.0, m_z = 0.0, m_reach = -1.0;
	BuildQueue<ScatterKey, ScatterKeyHash, ForestCell> m_queue; // last: its threads use the rest
};

} // namespace unp::worldgen
