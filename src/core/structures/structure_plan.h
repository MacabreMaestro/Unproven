#pragma once
// Everything people built in a world: which places there are (from the map's politics), and each
// place's layout, worked out when somebody first looks there. The ground asks it how it was levelled
// (shape()), drawing and physics ask what stands where (in_square()). Thread-safe.
//
// A place never changes its number in a world, nor a structure its number in its place, so
// (place, number) names a structure for good: what became of it is kept by that name
// (structure_state.h). kPlanVersion goes up when the rules change so that the names mean
// something else.

#include "core/structures/layout.h"
#include "core/structures/places.h"
#include "core/worldgen/politics.h"

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

namespace unp::worldgen {
class WorldMap;
}

namespace unp::structures {

constexpr int kPlanVersion = 1;

using StructureId = std::uint64_t; // place << 24 | number
inline StructureId structure_id(std::uint32_t place, std::uint32_t number) { return (StructureId(place) << 24) | number; }
inline std::uint32_t place_of(StructureId id) { return std::uint32_t(id >> 24); }
inline std::uint32_t number_of(StructureId id) { return std::uint32_t(id & 0xffffffu); }

enum class PlaceKind : std::uint8_t { Town, Site, Road, Front };

// A structure where it stands on the endless plane (net.h).
struct Standing {
	StructureId id = 0;
	double x = 0.0, z = 0.0;
	float sin = 0.0f, cos = 1.0f;
	const Placed *what = nullptr;
};

class StructurePlan {
public:
	StructurePlan(const worldgen::WorldMap &map, const worldgen::WorldSurface &surface);
	~StructurePlan();
	StructurePlan(const StructurePlan &) = delete;
	StructurePlan &operator=(const StructurePlan &) = delete;

	struct Place {
		PlaceKind kind = PlaceKind::Town;
		double x = 0.0, z = 0.0;     // on the map, metres
		float reach = 0.0f;          // nothing of it is further away than this (half a square's side)
		int settlement = -1;         // Town: of the map's politics
		double town_x = 0.0, town_z = 0.0; // Town: its middle, on the best ground near there
		float radius = 1.0f;         // Town: of its houses
		int site = -1;               // Site: the same
		std::uint8_t nation = 0;
	};
	std::size_t place_count() const { return m_places.size(); }
	const Place &place(std::size_t i) const { return m_places[i]; }
	const Layout &layout(std::size_t i) const; // works it out if nobody asked before
	bool is_laid_out(std::size_t i) const;

	// Levels the ground there. On the map. `trenches`: false for a coarse view, which would catch
	// them here and there only.
	void shape(double x, double z, worldgen::SurfacePoint &point, bool trenches) const;

	// 0..1, how much a place is among the houses of a town.
	float settled(double x, double z, float beyond = 0.0f) const; // `beyond`: that much further out, in radii

	// The places whose reach touches a square of the endless plane, and how each lies there.
	struct Near {
		std::uint32_t place;
		double x, z;   // its middle on the plane
		bool turned;   // lies half way round
	};
	std::vector<Near> places_in(double x0, double z0, double side) const;
	// What stands with its middle in the square. `wait`: false leaves out places not laid out yet.
	void in_square(double x0, double z0, double side, std::vector<Standing> &out, bool wait = true) const;
	// One structure, as near to a place on the plane as the world repeats. False if there is none.
	bool find(StructureId id, double near_x, double near_z, Standing &out) const;

private:
	struct Source; // what a place is laid out from
	void add_town(int settlement);
	void add_site(int site);
	void add_roads();
	void add_fronts();
	void enter(std::uint32_t place); // in the squares it reaches
	// The levellest ground near where the map puts a place. The same for everybody who asks.
	enum class Wants : std::uint8_t { Room, Water, Sea, NoHouses }; // water near its edge; the sea there; to keep out of towns
	float settle(double x, double z, float around, float radius, Wants wants, double &out_x, double &out_z, int tries = 3) const; // how poor it is
	void settle_towns();
	void lay(std::size_t i, Layout &out) const;
	Region region_at(double x, double z) const;
	int builder(int nation) const;

	static constexpr double kSquare = 1024.0;
	static std::uint64_t key(std::int64_t x, std::int64_t z) { return (std::uint64_t(std::uint32_t(std::int32_t(x))) << 32) | std::uint32_t(std::int32_t(z)); }

	const worldgen::WorldSurface &m_surface;
	double m_size;
	std::uint64_t m_seed;
	worldgen::Politics m_politics;
	std::vector<Place> m_places;
	std::vector<Source> m_sources;
	struct Slot {
		std::once_flag once;
		std::unique_ptr<const Layout> layout;
		std::atomic<bool> done{ false };
	};
	std::unique_ptr<Slot[]> m_slots;
	std::unordered_map<std::uint64_t, std::vector<std::uint32_t>> m_squares;
	std::vector<std::uint32_t> m_town_place, m_site_place; // by settlement and site
};

} // namespace unp::structures
