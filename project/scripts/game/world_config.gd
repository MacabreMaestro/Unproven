class_name WorldConfig
extends RefCounted
## A world's start conditions: chosen on the New World page, stored in each save's world.json.
## A config is a plain Dictionary (JSON-friendly); this class holds the rules for it.
##
##   name            world name, unique among saves
##   kind            "war" (two sides) | "world_war" (two alliances) | "peace" | "sandbox"
##   era             "1920s" | "ww2" | "cold_war": where technology starts (kept for later updates)
##   progress        "fixed" | "slow" | "standard" | "fast": how fast technology moves on (later)
##   difficulty      "easy" | "normal" | "hard": which nation is suggested to you
##   storms          whether storms come: always, but for worlds made when that could be chosen
##   cycle_minutes   one full day/night cycle in real minutes (half day, half night)
##   days_per_month  5..30; the seasons take a year of 12 months
##   size_km         how far it is around the world, 200..40,000 km
##   main_nations    2..4 of the great powers (a world war always has all four)
##   neutral_nations how many neutral nations; AUTO = as many as fit the land that is left
##   ship_boost      km/h added to every ship's own speed when it travels; AUTO = fits the world's size
##   aircraft_boost  the same for aircraft. Both are only kept for now: nothing travels yet
##   spawn_km        [x, y] where the first vehicle editor stands (map kilometres, see UnpWorldMap), filled in on creation
##   and the map settings (MAP_DEFAULTS), used when the map is generated from its seed

const MIN_CYCLE_MINUTES := 1.0
const DEFAULT_CYCLE_MINUTES := 16.0
const MAX_CYCLE_MINUTES := 1440.0
const MIN_DAYS_PER_MONTH := 5
const DEFAULT_DAYS_PER_MONTH := 15
const MAX_DAYS_PER_MONTH := 30
const MONTHS_PER_YEAR := 12
const MIN_SIZE_KM := 200.0
const DEFAULT_SIZE_KM := 800.0
const MAX_SIZE_KM := 40000.0         # as large as the Earth
const LARGE_WORLD_KM := 1600.0       # larger than this must be chosen on purpose (in Advanced)
const FINE_MAP_ABOVE_KM := 4000.0    # maps of larger worlds have more pixels
const MAX_CONTINENTS := 20
const AUTO := -1
const MIN_MAIN_NATIONS := 2
const MAX_MAIN_NATIONS := 4
const MAX_NEUTRAL_NATIONS := 30
const SHIP_KMH := 55.0               # an average ship of the Second World War, 30 knots
const AIRCRAFT_KMH := 400.0          # an average aircraft of it, cruising
const AIRCRAFT_LEAD := 1.5           # how much faster than ships aircraft travel in the end
const MAX_BOOST := 3.0               # the most that can be chosen, in times of what fits the size
const KMH_PER_KNOT := 1.852
const START_LATITUDE := 33.0   # degrees north: neither ice nor desert, most of the time
const MAX_SEED_DIGITS := 15   # JSON numbers are exact up to 2^53, about 16 digits

## Settings of the generated map (see UnpWorldMap.generate). Size comes from size_km above, the
## kind of world, the difficulty and the numbers of nations from the keys of those names.
const MAP_DEFAULTS := {
	"seed": 1,
	"water_fraction": 0.7,
	"arctic_fraction": 0.25,
	"desert_fraction": 0.25,
	"rainforest_fraction": 0.1,
	"continents": 0,
	"islands": 1.0,
	"blank": false,
}

## The kinds of world, in the order shown. "map" is the number UnpWorldMap knows it by;
## "min_km" the smallest world it fits on (a war needs room for two nations to meet on land);
## "preset" what choosing it sets, with SAME_PRESET. All of it can be changed afterwards.
const KIND_ORDER: Array[String] = ["war", "world_war", "peace", "sandbox"]
const KINDS := {
	"war": {"label": "War", "map": 0, "min_km": 400.0, "war": true,
		"preset": {"era": "ww2", "progress": "fixed", "difficulty": "normal", "size_km": 400.0, "water_fraction": 0.55, "cycle_minutes": 16.0},
		"summary": "Two great powers at war, meeting on a front where their continents join. The other two stay neutral."},
	"world_war": {"label": "World War", "map": 1, "min_km": 800.0, "war": true,
		"preset": {"era": "ww2", "progress": "slow", "difficulty": "normal", "size_km": 800.0, "water_fraction": 0.55, "cycle_minutes": 16.0},
		"summary": "Two alliances of two great powers each, at war along a front on land."},
	"peace": {"label": "Peace", "map": 2, "min_km": MIN_SIZE_KM, "war": false,
		"preset": {"era": "1920s", "progress": "standard", "difficulty": "normal", "size_km": 800.0, "water_fraction": 0.7, "cycle_minutes": 24.0},
		"summary": "No war: civilian work only."},
	"sandbox": {"label": "Sandbox", "map": 3, "min_km": MIN_SIZE_KM, "war": false,
		"preset": {"era": "cold_war", "progress": "fixed", "difficulty": "easy", "size_km": 800.0, "water_fraction": 0.7, "cycle_minutes": 24.0},
		"summary": "No war, and everything is free."},
}
const SAME_PRESET := {"days_per_month": DEFAULT_DAYS_PER_MONTH, "main_nations": MAX_MAIN_NATIONS, "neutral_nations": AUTO,
	"ship_boost": float(AUTO), "aircraft_boost": float(AUTO)}
const ERA_ORDER: Array[String] = ["1920s", "ww2", "cold_war"]
const ERAS := {"1920s": "1920s", "ww2": "Second World War", "cold_war": "Cold War"}
const PROGRESS_ORDER: Array[String] = ["fixed", "slow", "standard", "fast"]
const PROGRESS := {"fixed": "Fixed", "slow": "Slow", "standard": "Standard", "fast": "Fast"}
const DIFFICULTY_ORDER: Array[String] = ["easy", "normal", "hard"]
const DIFFICULTIES := {"easy": "Easy", "normal": "Normal", "hard": "Hard"}
const SIZE_ORDER: Array[String] = ["small", "standard", "large"]
const SIZES := {"small": 400.0, "standard": DEFAULT_SIZE_KM, "large": LARGE_WORLD_KM}
const SIZE_LABELS := {"small": "Small", "standard": "Standard", "large": "Large"}
## Worlds made before there were kinds had a game mode.
const _KIND_OF_PRESET := {"default": "war", "creative": "sandbox", "missions": "peace", "warfare": "war"}

const _NAME_FIRST: Array[String] = ["Iron", "Grey", "Storm", "Ash", "Red", "North", "Stone", "Cold", "High", "Black",
	"Silver", "Amber", "Salt", "Long", "Far", "Wind", "Copper", "Frost", "Bright", "Deep"]
const _NAME_LAST: Array[String] = ["Reach", "March", "Coast", "Frontier", "Isles", "Expanse", "Shore", "Lands", "Divide",
	"Front", "Basin", "Range", "Sound", "Plains", "Strait", "Hollow", "Crossing", "Line", "Fields", "Haven"]


## A fresh config for a kind of world, with a new random name and seed.
static func create(kind := "war") -> Dictionary:
	var config := {
		"name": "",
		"kind": kind if KINDS.has(kind) else "war",
		"storms": true,
		"spawn_km": [0.0, 0.0],
	}
	config.merge(MAP_DEFAULTS)
	config.merge(preset(config.kind), true)
	config["seed"] = random_seed()
	return config


## Everything that choosing a kind of world sets.
static func preset(kind: String) -> Dictionary:
	return (KINDS.get(kind, KINDS["war"]).preset as Dictionary).merged(SAME_PRESET)


## Whether a config still has all the values of its kind's preset.
static func is_preset(config: Dictionary) -> bool:
	var wanted := preset(str(config.kind))
	for key: String in wanted:
		if wanted[key] is float:
			if not is_equal_approx(float(config[key]), wanted[key]):
				return false
		elif config[key] != wanted[key]:
			return false
	return true


## What fits a world of this size, in km/h: a constant added to every ship's own speed, so that an
## average one goes round the world in about an hour (a quarter of it in 15 minutes). Added and
## not multiplied, so that a ship that is 5 knots faster stays 5 knots faster.
static func fitting_ship_boost(size_km: float) -> float:
	return maxf(0.0, roundf(size_km - SHIP_KMH))


## For aircraft: an average one stays AIRCRAFT_LEAD times as fast as an average ship.
static func fitting_aircraft_boost(size_km: float) -> float:
	return maxf(0.0, roundf(size_km * AIRCRAFT_LEAD - AIRCRAFT_KMH))


## The km/h a config adds to ships and to aircraft.
static func ship_boost(config: Dictionary) -> float:
	return float(config.ship_boost) if float(config.ship_boost) >= 0.0 else fitting_ship_boost(float(config.size_km))


static func aircraft_boost(config: Dictionary) -> float:
	return float(config.aircraft_boost) if float(config.aircraft_boost) >= 0.0 else fitting_aircraft_boost(float(config.size_km))


## The most that can be chosen for a world of this size.
static func most_ship_boost(size_km: float) -> float:
	return size_km * MAX_BOOST


static func most_aircraft_boost(size_km: float) -> float:
	return size_km * AIRCRAFT_LEAD * MAX_BOOST


static func kind_label(config: Dictionary) -> String:
	return str((KINDS.get(str(config.get("kind", "")), KINDS["war"]) as Dictionary).label)


static func has_war(config: Dictionary) -> bool:
	return bool((KINDS.get(str(config.get("kind", "")), KINDS["war"]) as Dictionary).war)


## The smallest world this kind fits on.
static func min_size_km(kind: String) -> float:
	return float((KINDS.get(kind, KINDS["war"]) as Dictionary).min_km)


## "small", "standard" or "large" when the size is one of those, else "".
static func size_choice(size_km: float) -> String:
	for id: String in SIZE_ORDER:
		if is_equal_approx(size_km, SIZES[id]):
			return id
	return ""


## The config's map settings, as UnpWorldMap.generate() takes them.
static func map_settings(config: Dictionary) -> Dictionary:
	var size_km := float(config.size_km)
	var out := {"size_km": size_km, "resolution": 2048 if size_km > FINE_MAP_ABOVE_KM else 1024}
	for key: String in MAP_DEFAULTS:
		out[key] = config[key]
	out["kind"] = int((KINDS.get(str(config.kind), KINDS["war"]) as Dictionary).map)
	out["difficulty"] = maxi(0, DIFFICULTY_ORDER.find(str(config.difficulty)))
	out["great_powers"] = MAX_MAIN_NATIONS if str(config.kind) == "world_war" else int(config.main_nations)
	out["minor_nations"] = int(config.neutral_nations)
	return out


## Copies a map's own settings into the config, size included.
static func adopt_map(config: Dictionary, map: UnpWorldMap) -> void:
	var settings := map.get_settings()
	for key: String in MAP_DEFAULTS:
		config[key] = settings[key]
	config.size_km = settings.size_km


## True if generating from the config's settings would give this map.
static func describes_map(config: Dictionary, map: UnpWorldMap) -> bool:
	var actual := map.get_settings()
	var wanted := map_settings(config)
	for key: String in wanted:
		if wanted[key] is float:
			if absf(float(wanted[key]) - float(actual[key])) > 0.0001:
				return false
		elif wanted[key] != actual[key]:
			return false
	return true


## 0 at the shortest cycle, 1 at the longest (log scale).
static func cycle_fraction(minutes: float) -> float:
	var m := clampf(minutes, MIN_CYCLE_MINUTES, MAX_CYCLE_MINUTES)
	return log(m / MIN_CYCLE_MINUTES) / log(MAX_CYCLE_MINUTES / MIN_CYCLE_MINUTES)


static func days_per_year(config: Dictionary) -> int:
	return int(config.days_per_month) * MONTHS_PER_YEAR


## Rounds to values that read well: whole minutes, then 5 and 15 minute steps.
static func snap_cycle_minutes(minutes: float) -> float:
	var m := clampf(minutes, MIN_CYCLE_MINUTES, MAX_CYCLE_MINUTES)
	var step := 1.0 if m < 60.0 else (5.0 if m < 180.0 else 15.0)
	return clampf(snappedf(m, step), MIN_CYCLE_MINUTES, MAX_CYCLE_MINUTES)


static func snap_size_km(km: float) -> float:
	var step := 10.0 if km < 1000.0 else (100.0 if km < 10000.0 else 500.0)
	return clampf(snappedf(km, step), MIN_SIZE_KM, MAX_SIZE_KM)


## A world name like "Iron Reach", not yet taken by a save.
static func random_name() -> String:
	for attempt in 40:
		var name := "%s %s" % [_NAME_FIRST[randi() % _NAME_FIRST.size()], _NAME_LAST[randi() % _NAME_LAST.size()]]
		if SaveSystem.find_slot(name).is_empty():
			return name
	return SaveSystem.unused_name()


## Fills in anything missing and clamps everything into range (for configs read from saves).
static func sanitize(config: Dictionary) -> Dictionary:
	var out := create()
	out.merge({"water_fraction": MAP_DEFAULTS.water_fraction, "size_km": DEFAULT_SIZE_KM}, true)   # not the preset's
	for key: String in out:
		if config.has(key):
			out[key] = config[key]
	if config.has("jungle_fraction") and not config.has("rainforest_fraction"):   # its old name
		out.rainforest_fraction = config.jungle_fraction
	if not config.has("kind") and config.has("preset"):   # from before there were kinds
		out.kind = _KIND_OF_PRESET.get(str(config.preset), "war")
		out.storms = str(config.preset) != "creative"
	if not KINDS.has(str(out.kind)):
		out.kind = "war"
	if not ERAS.has(str(out.era)):
		out.era = "ww2"
	if not PROGRESS.has(str(out.progress)):
		out.progress = "fixed"
	if not DIFFICULTIES.has(str(out.difficulty)):
		out.difficulty = "normal"
	out.storms = bool(out.storms)
	out.name = Storage.clean_name(str(out.name))
	out.cycle_minutes = clampf(float(out.cycle_minutes), MIN_CYCLE_MINUTES, MAX_CYCLE_MINUTES)
	out.main_nations = MAX_MAIN_NATIONS if out.kind == "world_war" else clampi(int(out.main_nations), MIN_MAIN_NATIONS, MAX_MAIN_NATIONS)
	out.neutral_nations = clampi(int(out.neutral_nations), AUTO, MAX_NEUTRAL_NATIONS)
	out.days_per_month = clampi(int(out.days_per_month), MIN_DAYS_PER_MONTH, MAX_DAYS_PER_MONTH)
	out.size_km = clampf(float(out.size_km), MIN_SIZE_KM, MAX_SIZE_KM)
	out.ship_boost = _boost(out.ship_boost, most_ship_boost(out.size_km))
	out.aircraft_boost = _boost(out.aircraft_boost, most_aircraft_boost(out.size_km))
	out.seed = absi(int(out.seed))
	out.water_fraction = clampf(float(out.water_fraction), 0.4, 0.95)
	out.arctic_fraction = clampf(float(out.arctic_fraction), 0.0, 1.0)
	out.desert_fraction = clampf(float(out.desert_fraction), 0.0, 1.0 - out.arctic_fraction)
	out.rainforest_fraction = clampf(float(out.rainforest_fraction), 0.0, 1.0 - out.arctic_fraction - out.desert_fraction)
	out.continents = clampi(int(out.continents), 0, MAX_CONTINENTS)
	out.islands = clampf(float(out.islands), 0.0, 3.0)
	out.blank = bool(out.blank)
	var spawn: Variant = out.spawn_km
	if not (spawn is Array and spawn.size() == 2):
		out.spawn_km = [0.0, 0.0]
	return out


static func _boost(value: Variant, most: float) -> float:
	return clampf(float(value), 0.0, most) if float(value) >= 0.0 else float(AUTO)


## Where a world begins: a good spot as close as possible to a mild latitude in the north.
static func default_start(map: UnpWorldMap) -> Vector2:
	var latitude := deg_to_rad(START_LATITUDE)
	var best := Vector2.ZERO
	var off := INF
	for i in 24:   # all the way around, the first green one near enough
		var wanted := Vector3(cos(latitude), sin(latitude), 0.0).rotated(Vector3.UP, TAU * i / 24.0)
		var found := map.find_spawn(map.position_of(wanted))
		var angle := map.direction_at(found).angle_to(wanted)
		if map.get_biome_name(found) != "Grassland":
			angle += PI
		if angle < off - 0.02:
			off = angle
			best = found
		if off < 0.05:
			break
	return best


## A start point as it is stored in spawn_km: whole metres, which survive being written as text.
static func start_to_array(km: Vector2) -> Array:
	return [roundf(km.x * 1000.0) / 1000.0, roundf(km.y * 1000.0) / 1000.0]   # whole metres, exactly as JSON stores them


## A new 10-digit seed.
static func random_seed() -> int:
	return (randi() % 9 + 1) * 1_000_000_000 + randi() % 1_000_000_000


## Parses typed seed text: digits only, at most MAX_SEED_DIGITS. -1 if invalid.
static func parse_seed(text: String) -> int:
	var t := text.strip_edges()
	if t.is_empty() or t.length() > MAX_SEED_DIGITS or digits_only(t) != t:
		return -1
	return t.to_int()


static func digits_only(text: String) -> String:
	var out := ""
	for c in text:
		if c >= "0" and c <= "9":
			out += c
	return out


## A span of real time: "45 s", "7 min 30 s", "3 h 12 min", "2 d 6 h".
static func format_duration(minutes: float) -> String:
	var seconds := roundi(minutes * 60.0)
	if seconds < 3600:
		var parts: PackedStringArray = []
		if seconds >= 60:
			parts.append("%d min" % (seconds / 60))
		if seconds % 60 > 0 or seconds == 0:
			parts.append("%d s" % (seconds % 60))
		return " ".join(parts)
	var total := roundi(minutes)
	var days := total / 1440
	var hours := (total % 1440) / 60
	var mins := total % 60
	if days > 0:
		return "%s d %d h" % [group_digits(days), hours] if hours > 0 else "%s d" % group_digits(days)
	return "%d h %d min" % [hours, mins] if mins > 0 else "%d h" % hours


## "1,000 km"
static func format_km(km: float) -> String:
	return group_digits(roundi(km)) + " km"


## "345 km/h (186 kn)"
static func format_speed(kmh: float) -> String:
	return "%s km/h (%s kn)" % [group_digits(roundi(kmh)), group_digits(roundi(kmh / KMH_PER_KNOT))]


## "400 km around"
static func format_size(size_km: float) -> String:
	return "%s around" % format_km(size_km)


## "40° N, 12° W"
static func format_place(direction: Vector3) -> String:
	var latitude := rad_to_deg(asin(clampf(direction.y, -1.0, 1.0)))
	var longitude := rad_to_deg(atan2(-direction.z, direction.x))
	return "%d° %s, %d° %s" % [absi(roundi(latitude)), "N" if latitude >= 0.0 else "S", absi(roundi(longitude)), "E" if longitude >= 0.0 else "W"]


static func group_digits(value: int) -> String:
	var s := str(value)
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return s + out
