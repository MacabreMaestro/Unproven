#pragma once
// Paints on a world map with a soft brush that is round on the sphere, with undo and redo.
//
// A stroke is begin_stroke(), any number of dab()s, end_stroke(). Within a stroke, overlapping
// dabs don't add up: the stroke blends once from the map as it was, so edges stay soft however
// slowly the brush moves. Heights follow the painted layers automatically (see relief.h).

#include "core/worldgen/relief.h"
#include "core/worldgen/world_map.h"

#include <memory>

namespace unp::worldgen {

enum class Brush {
	Ocean,
	Land,
	Plains,     // ruggedness
	Hills,
	Mountains,
	Grassland,  // biomes
	Desert,
	Arctic,
	Smooth,     // evens out coasts, biome borders and ruggedness
	Count
};

class MapPainter {
public:
	// Forget everything (call when the map is replaced).
	void reset();

	void begin_stroke(WorldMap &map, Brush brush);
	// `centre` is a direction (net.h), `radius` in radians; strength 0..1 (ocean and land always
	// apply fully).
	void dab(WorldMap &map, const Vec3d &centre, float radius, float strength);
	// Updates heights to show the stroke so far.
	void refresh(WorldMap &map);
	// Returns false (and leaves no undo step) if nothing changed.
	bool end_stroke(WorldMap &map);
	bool painting() const { return m_painting; }

	bool can_undo() const { return !m_undo.empty(); }
	bool can_redo() const { return !m_redo.empty(); }
	bool undo(WorldMap &map);
	bool redo(WorldMap &map);

private:
	static constexpr std::size_t kMaxSteps = 40;
	static constexpr std::size_t kMaxStepFloats = 48u * 1024u * 1024u; // ~190 MB over all steps

	struct Layers {
		std::vector<float> shape, arctic, desert, rugged;
	};
	// The layers inside one rectangle, as they were on the other side of an undo / redo.
	struct Step {
		int x0 = 0, y0 = 0, x1 = 0, y1 = 0; // half-open
		Layers layers;
		bool painted = false;
	};

	void apply(WorldMap &map, std::size_t pixel, float distance, float radius, float strength, float fillet, bool coast, float widths);
	const ReliefNoise &noise_for(const WorldMap &map);
	void swap_step(WorldMap &map, Step &step);
	bool move_step(WorldMap &map, std::vector<Step> &from, std::vector<Step> &to);

	bool m_painting = false;
	Brush m_brush = Brush::Land;
	std::uint32_t m_edge_seed = 0;
	std::unique_ptr<ReliefNoise> m_noise;
	std::shared_ptr<const SphereGrid> m_grid;
	Layers m_before;              // the map when the stroke began
	Layers m_target;              // Brush::Smooth: the blurred map
	std::vector<float> m_mask;    // how much of the stroke each pixel has received
	std::vector<Step> m_undo, m_redo;
};

} // namespace unp::worldgen
