class_name WorldConfig
extends RefCounted
## A world's start conditions: chosen on the New World page, stored in each save's world.json.
## A config is a plain Dictionary (JSON-friendly); this class holds the rules for it.
##
##   name            world name, unique among saves
##   kind            "war" (two sides) | "world_war" (two alliances) | "peace" | "sandbox"
##   era             "1920s" | "ww2" | "cold_war": where technology starts (kept for later updates)
##   progress        "fixed" | "slow" | "standard" | "fast": how fast technology moves on (later)
##   difficulty      "easy" | "normal" | "hard": which nation you get
##   storms          whether storms come
##   cycle_minutes   one full day/night cycle in real minutes (half day, half night)
##   days_per_month  5..30; the seasons take a year of 12 months
##   size_km         how far it is around the world, 200..40,000 km
##   spawn_mode      "center" (mild climate) | "random" | "custom" (set in the map editor)
##   spawn_km        [x, y] start point on the map (map kilometres, see UnpWorldMap), filled in on creation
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
const START_LATITUDE := 33.0   # degrees north: neither ice nor desert, most of the time
const MAX_SEED_DIGITS := 15   # JSON numbers are exact up to 2^53, about 16 digits

## Settings of the generated map (see UnpWorldMap.generate). Size comes from size_km above, the
## kind of world and the difficulty from kind and difficulty.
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
## "min_km" the smallest world it fits on (a war needs room for two nations to meet on land).
const KIND_ORDER: Array[String] = ["war", "world_war", "peace", "sandbox"]
const KINDS := {
	"war": {"label": "War", "map": 0, "min_km": 400.0, "war": true,
		"summary": "Two great powers at war, meeting on a front where their continents join. The other two stay neutral."},
	"world_war": {"label": "World War", "map": 1, "min_km": 800.0, "war": true,
		"summary": "Two alliances of two great powers each, at war along a front on land."},
	"peace": {"label": "Peace", "map": 2, "min_km": MIN_SIZE_KM, "war": false,
		"summary": "No war: civilian work only."},
	"sandbox": {"label": "Sandbox", "map": 3, "min_km": MIN_SIZE_KM, "war": false,
		"summary": "No war, and everything is free."},
}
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

const SPAWN_MODES: Array[String] = ["center", "random", "custom"]

const _NAME_FIRST: Array[String] = ["Iron", "Grey", "Storm", "Ash", "Red", "North", "Stone", "Cold", "High", "Black",
	"Silver", "Amber", "Salt", "Long", "Far", "Wind", "Copper", "Frost", "Bright", "Deep"]
const _NAME_LAST: Array[String] = ["Reach", "March", "Coast", "Frontier", "Isles", "Expanse", "Shore", "Lands", "Divide",
	"Front", "Basin", "Range", "Sound", "Plains", "Strait", "Hollow", "Crossing", "Line", "Fields", "Haven"]


## A fresh config for a kind of world, with a new random name and seed.
static func create(kind := "war") -> Dictionary:
	var config := {
		"name": "",
		"kind": kind if KINDS.has(kind) else "war",
		"era": "ww2",
		"progress": "fixed",
		"difficulty": "normal",
		"storms": true,
		"cycle_minutes": DEFAULT_CYCLE_MINUTES,
		"days_per_month": DEFAULT_DAYS_PER_MONTH,
		"size_km": DEFAULT_SIZE_KM,
		"spawn_mode": "center",
		"spawn_km": [0.0, 0.0],
	}
	config.merge(MAP_DEFAULTS)
	config["seed"] = random_seed()
	return config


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
	out.days_per_month = clampi(int(out.days_per_month), MIN_DAYS_PER_MONTH, MAX_DAYS_PER_MONTH)
	out.size_km = clampf(float(out.size_km), MIN_SIZE_KM, MAX_SIZE_KM)
	out.seed = absi(int(out.seed))
	out.water_fraction = clampf(float(out.water_fraction), 0.4, 0.95)
	out.arctic_fraction = clampf(float(out.arctic_fraction), 0.0, 1.0)
	out.desert_fraction = clampf(float(out.desert_fraction), 0.0, 1.0 - out.arctic_fraction)
	out.rainforest_fraction = clampf(float(out.rainforest_fraction), 0.0, 1.0 - out.arctic_fraction - out.desert_fraction)
	out.continents = clampi(int(out.continents), 0, MAX_CONTINENTS)
	out.islands = clampf(float(out.islands), 0.0, 3.0)
	out.blank = bool(out.blank)
	if not str(out.spawn_mode) in SPAWN_MODES:
		out.spawn_mode = "center"
	var spawn: Variant = out.spawn_km
	if not (spawn is Array and spawn.size() == 2):
		out.spawn_km = [0.0, 0.0]
	return out


## The usual start: a good spot as close as possible to a mild latitude in the north.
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
