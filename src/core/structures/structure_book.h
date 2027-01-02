#pragma once
// Everything that can stand in the world, from an office block to a fence: one list, one template.
// To add something: a line in Kind, a line in kBook and a function that builds it
// (structure_models.cpp). Drawing, collision, fading, damage, ruins, rebuilding, saving and multiplayer
// then work for it by themselves.

#include "core/structures/structure_kit.h"

#include <cstdint>

namespace unp::structures {

enum class Kind : std::uint8_t {
	// Homes
	Shack, Cottage, House, RowHouse, ApartmentHouse, DesertHouse, DesertBlock, StiltHouse, LongHouse,
	// Towns
	ShopHouse, DesertShop, CornerBuilding, OfficeLow, OfficeHigh, OfficeTower, TownHall, BellTower, Hospital, PublicHall, FireStation,
	FillingStation, MarketHall, Exchange, WaterTower, Substation,
	// Garages: one can drive into them
	Workshop, MotorPool, RuralHangar, Hangar,
	// Industry and farms
	WorksHall, Warehouse, Chimney, StorageTank, PowerStation, BlastFurnace, RefineryColumns, MineHeadframe, OilDerrick, Barn, Silo,
	// Coast
	HarborCrane, Lighthouse, Jetty,
	// War
	ControlTower, Lookout, CommandPost, Barracks, Tent, Bunker, CoastBunker, GunPit, Trench, Sandbags, BarbedWire, Hedgehog, DragonTeeth, BeachStakes,
	// Streets and land
	StreetLamp, PowerPole, Fence, FieldWall, RoadSign, TownSign, Bridge,
	Count
};
constexpr int kKinds = int(Kind::Count);

// How much it takes before it falls: hits from a 75 mm gun.
enum class Strength : std::uint8_t { Flimsy, Light, House, Solid, Heavy, Massive };

enum Trait : std::uint16_t {
	kOpen = 1,       // one can go or drive into it: its floor is the ground
	kKnockedOver = 2, // a vehicle runs it over instead of stopping at it
	kVanishes = 4,   // leaves no ruin, at most a splinter
	kSparks = 8,     // has power on it
	kLit = 16,       // throws light at night
	kLies = 32,      // follows the slope of the ground instead of standing upright
	kDug = 64,       // its floor lies below the ground, which is dug out for it (layout.h). Its ruin is the ground filled in again
};

struct Info {
	const char *name;       // for people
	Strength strength;
	std::uint16_t traits;
	float width, depth;     // of the ground it needs, in metres, from its middle to both sides
	float floor;            // metres its floor stands above the ground around it
};
const Info &info(Kind kind);
inline bool has(Kind kind, Trait trait) { return (info(kind).traits & trait) != 0; }

// What is left of a building from very far away: a box with a roof on it.
struct Block {
	float x = 0.0f, z = 0.0f;           // its middle
	float half_x = 0.0f, half_z = 0.0f;
	float eaves = 0.0f, ridge = 0.0f;   // heights of its walls and its top
	bool along_z = false;               // the way the ridge runs
	Slot wall = Slot::Primary, roof = Slot::Roof;
};
struct Model {
	Shape whole, ruin; // the ruin is empty for what vanishes without a trace
	std::vector<Block> whole_blocks, ruin_blocks; // the largest first
	float size = 0.0f; // metres: as wide and high as it looks
};
// How far away one is drawn, in metres at normal size on the screen: in detail up to `near`, in its large
// shapes up to `middle`, as blocks up to `reach`. Large things further than small ones.
struct Reach {
	float near = 0.0f, middle = 0.0f, reach = 0.0f;
};
Reach reach_of(Kind kind);
// Built when first asked for, then kept. Thread-safe.
const Model &model(Kind kind);

} // namespace unp::structures
