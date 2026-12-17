#pragma once
// Decides which tiles of the ground are needed around a camera, builds them on worker threads and
// says which to draw. Each machine runs one for its own camera, so in multiplayer everybody only
// builds what they can see. Call everything from one thread.

#include "core/common/build_queue.h"
#include "core/worldgen/terrain_chunk.h"

#include <memory>
#include <unordered_map>
#include <vector>

namespace unp::worldgen {

struct TerrainView {
	double x = 0.0;
	double z = 0.0;
	double eye = 2.0;               // metres above the sea
	double above_ground = 2.0;      // high up, less detail is needed below
	double view_distance = 10000.0; // past it only what rises over the horizon is drawn
	double zoom = 1.0;              // 2 = everything looks twice as large
	// Level view direction and half the width of the view. Detail for a zoomed view is only
	// loaded inside it. half_angle >= pi: all around.
	double forward_x = 0.0;
	double forward_z = -1.0;
	double half_angle = 4.0;
};

class TerrainStreamer {
public:
	// Each level is drawn up to this many tile widths away. Under 4.1 levels couldn't blend.
	static constexpr double kRange = 4.2;

	TerrainStreamer(std::shared_ptr<const WorldSurface> surface, int cells, int threads);

	int cells() const { return m_cells; }
	// Distance at which level 0 has blended into level 1; doubles with every level.
	double base_range(double zoom) const { return kRange * m_cells * zoom; }

	// Works out what is needed for the view and queues what is missing, most visible first.
	void update(const TerrainView &view);
	// Next finished tile, if any. It counts as loaded from now on.
	bool take(ChunkMesh &out);
	// Tiles to draw, complete and without overlap, for the last update() and what was taken since.
	const std::vector<ChunkKey> &drawn();
	// Tiles that haven't been needed for a while. They are forgotten: free their meshes.
	std::vector<ChunkKey> expired();
	// Needed tiles that aren't loaded yet.
	int missing() const { return m_missing; }

private:
	struct Tile {
		bool loaded = false;
		int last_needed = 0;
	};
	struct Wanted {
		ChunkKey key;
		double urgency = 0.0; // lowest first
	};

	bool relevant(const ChunkKey &key, double &distance) const;
	bool refine(const ChunkKey &key, double distance, double reach) const;
	void need(const ChunkKey &key);
	bool draw(const ChunkKey &key);
	template <typename Fn>
	void for_roots(const Fn &fn) const;

	std::shared_ptr<const WorldSurface> m_surface;
	const int m_cells;
	int m_top_level = 0;
	TerrainView m_view;
	int m_round = 0;
	int m_missing = 0;
	bool m_drawn_stale = true;
	std::unordered_map<ChunkKey, Tile, ChunkKeyHash> m_tiles;
	std::vector<Wanted> m_wanted;
	std::vector<ChunkKey> m_drawn;

	BuildQueue<ChunkKey, ChunkKeyHash, ChunkMesh> m_queue; // last: its threads use the rest
};

} // namespace unp::worldgen
