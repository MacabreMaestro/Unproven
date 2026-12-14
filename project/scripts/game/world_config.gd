class_name WorldConfig
extends RefCounted
## A world's start conditions: chosen on the New World page, stored in each save's world.json.
## A config is a plain Dictionary (JSON-friendly); this class holds the rules for it.
##
##   name            world name shown on the Load page
##   preset          game mode: "default" | "creative" | "missions" | "warfare"
##   day_minutes     length of daytime (and of night) in real minutes; full cycle = 2x
##   days_per_month  5..30
##   size_km         side of the square world, 400..40,000 km
##   linked          day length drives days per month and world size
##   seed            world seed (digits): continents, islands, oceans
##   water_fraction  share of the map under water (map editor setting later; Earth ~0.7)
##   spawn_mode      "center" | "random" | "custom" (custom needs the map editor)
##   spawn_km        [x, y] chosen start point on the map (km from the centre), set on creation
##
## Linked scaling (log scale between the two anchors the slider spans):
##   1 min day  ->  5-day months,     400 x 400 km world
##   24 h day   ->  30-day months, 40,000 x 40,000 km world (about Earth's circumference)

const MIN_DAY_MINUTES := 1.0
const MAX_DAY_MINUTES := 1440.0
const MIN_DAYS_PER_MONTH := 5
const MAX_DAYS_PER_MONTH := 30
const MIN_SIZE_KM := 400.0
const MAX_SIZE_KM := 40000.0
const DEFAULT_WATER_FRACTION := 0.7
const MAP_RESOLUTION := 1024
const MAX_SEED_DIGITS := 18   # fits a 64-bit integer

const PRESET_ORDER: Array[String] = ["default", "creative", "missions", "warfare"]
## Each preset's world parameters, and the gameplay switches it implies. Missions, economy and
## war don't exist yet; their switches are stored so worlds keep their mode when they arrive.
const PRESETS := {
	"default": {
		"label": "Default",
		"summary": "A default world with a mix of both missions and war.",
		"day_minutes": 8.0, "linked": true,
		"storms": true, "missions": "mixed", "economy": true, "war": true,
	},
	"creative": {
		"label": "Creative",
		"summary": "A blank world, great for building freely. No storms.",
		"day_minutes": 8.0, "linked": true,
		"storms": false, "missions": "none", "economy": false, "war": false,
	},
	"missions": {
		"label": "Missions",
		"summary": "Frequent missions and tasks, a full economy, and no war-related missions.",
		"day_minutes": 8.0, "linked": true,
		"storms": true, "missions": "frequent", "economy": true, "war": false,
	},
	"warfare": {
		"label": "Warfare",
		"summary": "No civilian missions. All-out war: try to survive.",
		"day_minutes": 8.0, "linked": true,
		"storms": true, "missions": "war_only", "economy": true, "war": true,
	},
}

const SPAWN_MODES: Array[String] = ["center", "random", "custom"]


## A fresh config for a preset, with a new random seed.
static func create(preset_id := "default") -> Dictionary:
	var config := {
		"name": "",
		"preset": preset_id if PRESETS.has(preset_id) else "default",
		"seed": random_seed(),
		"water_fraction": DEFAULT_WATER_FRACTION,
		"spawn_mode": "center",
		"spawn_km": [0.0, 0.0],
	}
	config.merge(preset_parameters(config.preset), true)
	return config


## The world parameters a preset sets: day_minutes, days_per_month, size_km, linked.
static func preset_parameters(preset_id: String) -> Dictionary:
	var preset: Dictionary = PRESETS.get(preset_id, PRESETS["default"])
	var day: float = preset.day_minutes
	return {
		"day_minutes": day,
		"days_per_month": linked_days_per_month(day),
		"size_km": linked_size_km(day),
		"linked": bool(preset.linked),
	}


## True if the config's world parameters are exactly what the preset sets.
static func matches_preset(config: Dictionary, preset_id: String) -> bool:
	var target := preset_parameters(preset_id)
	return is_equal_approx(float(config.get("day_minutes", 0.0)), target.day_minutes) \
		and int(config.get("days_per_month", 0)) == target.days_per_month \
		and is_equal_approx(float(config.get("size_km", 0.0)), target.size_km) \
		and bool(config.get("linked", false)) == target.linked


## Gameplay switch from the config's preset, e.g. preset_flag(config, "storms").
static func preset_flag(config: Dictionary, flag: String) -> Variant:
	var preset: Dictionary = PRESETS.get(str(config.get("preset", "default")), PRESETS["default"])
	return preset.get(flag)


## 0 at a 1-minute day, 1 at a 24-hour day (log scale).
static func day_fraction(day_minutes: float) -> float:
	var d := clampf(day_minutes, MIN_DAY_MINUTES, MAX_DAY_MINUTES)
	return log(d / MIN_DAY_MINUTES) / log(MAX_DAY_MINUTES / MIN_DAY_MINUTES)


static func linked_days_per_month(day_minutes: float) -> int:
	return roundi(lerpf(MIN_DAYS_PER_MONTH, MAX_DAYS_PER_MONTH, day_fraction(day_minutes)))


static func linked_size_km(day_minutes: float) -> float:
	return snap_size_km(MIN_SIZE_KM * pow(MAX_SIZE_KM / MIN_SIZE_KM, day_fraction(day_minutes)))


## Rounds to values that read well: whole minutes, then 5 and 15 minute steps.
static func snap_day_minutes(minutes: float) -> float:
	var m := clampf(minutes, MIN_DAY_MINUTES, MAX_DAY_MINUTES)
	if m < 60.0:
		return maxf(MIN_DAY_MINUTES, roundf(m))
	if m < 180.0:
		return roundf(m / 5.0) * 5.0
	return minf(MAX_DAY_MINUTES, roundf(m / 15.0) * 15.0)


static func snap_size_km(km: float) -> float:
	var k := clampf(km, MIN_SIZE_KM, MAX_SIZE_KM)
	var step := 10.0 if k < 2000.0 else (100.0 if k < 10000.0 else 1000.0)
	return clampf(roundf(k / step) * step, MIN_SIZE_KM, MAX_SIZE_KM)


## Fills in anything missing and clamps everything into range (for configs read from saves).
static func sanitize(config: Dictionary) -> Dictionary:
	var out := create(str(config.get("preset", "default")))
	out.merge(config, true)
	if not PRESETS.has(str(out.preset)):
		out.preset = "default"
	out.name = str(out.name).strip_edges().left(48)
	out.day_minutes = clampf(float(out.day_minutes), MIN_DAY_MINUTES, MAX_DAY_MINUTES)
	out.days_per_month = clampi(int(out.days_per_month), MIN_DAYS_PER_MONTH, MAX_DAYS_PER_MONTH)
	out.size_km = clampf(float(out.size_km), MIN_SIZE_KM, MAX_SIZE_KM)
	out.linked = bool(out.linked)
	out.seed = absi(int(out.seed))
	out.water_fraction = clampf(float(out.water_fraction), 0.05, 0.95)
	if not str(out.spawn_mode) in SPAWN_MODES:
		out.spawn_mode = "center"
	var spawn: Variant = out.spawn_km
	if not (spawn is Array and spawn.size() == 2):
		out.spawn_km = [0.0, 0.0]
	return out


## A new 10-digit seed.
static func random_seed() -> int:
	return (randi() % 9 + 1) * 1_000_000_000 + randi() % 1_000_000_000


## Parses typed seed text: digits only, at most MAX_SEED_DIGITS. -1 if invalid.
static func parse_seed(text: String) -> int:
	var t := text.strip_edges()
	if t.is_empty() or t.length() > MAX_SEED_DIGITS or not t.is_valid_int() or t.begins_with("-") or t.begins_with("+"):
		return -1
	return t.to_int()


## "45 s", "16 min", "3 h 12 min", "2 d 6 h".
static func format_duration(minutes: float) -> String:
	if minutes < 1.0:
		return "%d s" % roundi(minutes * 60.0)
	var total := roundi(minutes)
	if total < 60:
		return "%d min" % total
	var days := total / 1440
	var hours := (total % 1440) / 60
	var mins := total % 60
	if days > 0:
		return "%d d %d h" % [days, hours] if hours > 0 else "%d d" % days
	return "%d h %d min" % [hours, mins] if mins > 0 else "%d h" % hours


## "1,490 km"
static func format_km(km: float) -> String:
	var s := str(roundi(km))
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return s + out + " km"
