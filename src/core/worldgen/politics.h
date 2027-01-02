#pragma once
// Nations and what is in them: who owns the land, where people live, how places are joined, and
// where the fronts are. Part of the world map (world_map.h), made together with it, so that every
// world is built for the war it is meant for.
//
// The source of it is small: who owns each pixel (WorldMap::nation(), 0 = nobody) and the list of
// nations. Everything else (towns, key sites, roads and rails, fronts and the areas they need) is
// derived from that and the map by derive_politics(), the same way on every computer.
//
// Places are in map kilometres (world_map.h).
//
// The four great powers are written by hand (kGreatPowers); the minor nations are generated and
// shown in grey. Kinds of world:
//   War       two great powers at war, sharing a land front; the other two neutral
//   WorldWar  all four at war in two alliances, with a land front between the alliances
//   Peace     nobody at war (civilian work)
//   Sandbox   nobody at war, everything free
// Nothing is fought yet: these are the places it will be.

#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace unp::worldgen {

class WorldMap;

enum class WorldKind : std::uint8_t { War, WorldWar, Peace, Sandbox, Count };
enum class Difficulty : std::uint8_t { Easy, Normal, Hard, Count };

inline bool has_war(WorldKind kind) { return kind == WorldKind::War || kind == WorldKind::WorldWar; }

struct GreatPower {
	const char *name;
	std::uint32_t color; // 0xRRGGBB
};
inline constexpr std::array<GreatPower, 4> kGreatPowers{ {
		{ "Hallstrand", 0x4C78B8 },
		{ "Meridian", 0x4E9A57 },
		{ "Vostrel", 0xB8493F },
		{ "Aokai", 0xC9973A },
} };
inline constexpr std::uint32_t kNeutralColor = 0x9A9C9E;
// Nation numbers in the map's layer: 0 nobody, then the great powers, then the minor nations.
inline constexpr int kMaxNations = 40;
// How many of each a world can be given (WorldMapSettings). A war needs two great powers, a world
// war all four.
inline constexpr int kMinGreatPowers = 2;
inline constexpr int kMaxMinorNations = 30;

struct Nation {
	std::string name;
	int great = -1;            // index in kGreatPowers, -1 for a minor nation
	int side = 0;              // 0 neutral, 1 or 2 the sides of the war
	std::uint32_t color = kNeutralColor;
	float capital_x_km = 0.0f, capital_y_km = 0.0f;
	// Derived (derive_politics):
	float area_km2 = 0.0f;
	float population = 0.0f;
	float strength = 0.0f;     // land, coast and resources together; for balance and difficulty
	int coast_cells = 0;
	bool coastal = false;
};

enum class SettlementKind : std::uint8_t { Village, Town, City, Capital, Count };
enum SettlementFlag : std::uint8_t { kPort = 1, kRail = 2, kRoad = 4, kHub = 8 };

struct Settlement {
	float x_km = 0.0f, y_km = 0.0f;
	float population = 0.0f;   // imaginary, for its size
	float radius_km = 0.0f;    // the ground it covers
	std::uint32_t seed = 0;    // its own, for what is built there later
	std::uint8_t kind = 0;     // SettlementKind
	std::uint8_t nation = 0;
	std::uint8_t flags = 0;    // SettlementFlag
	std::string name;
};

// Key sites: real places in the world, each a target later on.
enum class SiteKind : std::uint8_t { Dock, Shipyard, Factory, Steelworks, Refinery, Airfield, RailYard, PowerStation, Research, Mine, OilField, Count };
struct Site {
	float x_km = 0.0f, y_km = 0.0f;
	std::uint8_t kind = 0;     // SiteKind
	std::uint8_t nation = 0;
	int settlement = -1;       // the town it belongs to; -1: out in the country (Mine, OilField)
};

enum class RouteKind : std::uint8_t { Rail, Road, DirtRoad, Count }; // Road: two lanes
struct Route {
	std::uint8_t kind = 0;     // RouteKind
	std::vector<float> points; // x, y, x, y ... (map km); never across an edge of the map
	int from = -1, to = -1;    // roads only: the crossings at its ends. No two roads share a way
};
// Where roads end or meet: in a settlement, or out in the country.
struct Crossing {
	float x_km = 0.0f, y_km = 0.0f;
	int settlement = -1;
};

// Ground set aside for what will be built or fought there. Circles.
enum class AreaKind : std::uint8_t { Urban, Industrial, Port, Airfield, Rail, Front, Count };
struct Area {
	float x_km = 0.0f, y_km = 0.0f, radius_km = 0.0f;
	std::uint8_t kind = 0;     // AreaKind
	std::uint8_t nation = 0;
};

// Where two nations at war meet on land.
struct Front {
	std::uint8_t a = 0, b = 0;
	float length_km = 0.0f;
	std::vector<float> points; // x, y, ... along it, not in order
	std::vector<float> lines;  // x, y, x, y: pieces that join up, each with the land of `a` on its left (+x right, +y down)
};

struct Politics {
	WorldKind kind = WorldKind::War;
	Difficulty difficulty = Difficulty::Normal;
	int player = 0;            // the nation suggested to the player (number in the layer), 0 = none
	std::vector<Nation> nations; // index = number in the layer; [0] is nobody
	// Derived:
	std::vector<Settlement> settlements;
	std::vector<Site> sites;
	std::vector<Route> routes;
	std::vector<Crossing> crossings;
	std::vector<Front> fronts;
	std::vector<Area> areas;
	std::vector<std::string> problems; // what check_politics() found; empty: as it should be

	bool empty() const { return nations.size() <= 1; }
	// Source only: nations and the player (the layer is the map's).
	std::vector<std::uint8_t> pack() const;
	bool unpack(const std::uint8_t *bytes, std::size_t size);
};

// Makes the nations of a map from scratch: territories, capitals, sides, the nation suggested to
// the player, then everything derived. How many there are is in the map's settings. Deterministic.
void generate_politics(WorldMap &map, WorldKind kind, Difficulty difficulty, std::uint64_t seed);
// Everything derived from the layer and the nations: towns, sites, routes, fronts, areas, and the
// strength of each nation. Call it after the layer was painted.
void derive_politics(WorldMap &map);
// What is wrong with them, for the world's kind: empty if nothing.
std::vector<std::string> check_politics(const WorldMap &map);
// The nations each nation shares a land border with, by number, in order.
std::vector<std::vector<int>> nation_borders(const WorldMap &map);
// The political map as a square picture like the map (RGBA8): nations in their colours, minor ones
// grey, borders, fronts, roads, rails and towns; alpha 0 at sea.
std::vector<std::uint8_t> politics_rgba(const WorldMap &map);

const char *settlement_kind_name(SettlementKind kind);
const char *site_kind_name(SiteKind kind);
const char *route_kind_name(RouteKind kind);
const char *area_kind_name(AreaKind kind);

} // namespace unp::worldgen
