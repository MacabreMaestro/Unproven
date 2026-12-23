class_name Weather
extends Node
## The world's weather (C++ UnpWeather): storms that form, wander and die away, regions of cloud and
## clear sky, low fog, and wind that differ from place to place and with the climate. This node knows
## what it is like around the player and lets it act on the world (wind on what can move, lightning).
##
## The player can set any part of it by hand (game settings panel): `choices`. That weather forms
## around the player only (a "patch", LocalWeather in weather.h). Further away everything stays as it
## is by itself; go somewhere else, and it forms there and dissolves here.
##
## Multiplayer: the world's own weather follows from its seed and clock on every machine. Only each
## player's patches and the lightning strikes are sent (SharedWorld), so everybody near a player
## sees the same weather there. A strike is a small dictionary (see strike()) that is all anybody
## needs to draw the same bolt and the same mark on the ground; the recent ones are kept in
## `strikes` and saved with the world.

signal settings_changed
## This player's patches are others than before: the other players have to be told.
signal patches_changed
## A storm over the player has ended.
signal storm_passed
## A strike to draw (Lightning): see strike() for what it holds.
signal struck(strike: Dictionary)
## The same, only for those this machine made: the other players have to be told.
signal struck_here(strike: Dictionary)

const BLEND := 12.0            # seconds in which a patch forms or dissolves (kLocalBlend)
const MOVE_ON := 3000.0        # metres the player gets from the middle of a patch before a new one forms
const MOST_PATCHES := 8        # of one player
const FOREVER := 1e18
const PATCH_NUMBERS := 10      # per patch, see UnpWeather
const FULL_WIND_SPEED := 30.0  # m/s: 100 % (kFullWind)
const DRAG := 8.0              # gameplay multiplier on what the wind does to loose things
const HARMLESS_WIND := 9.0     # m/s: they feel nothing below it
const FULL_WIND := 14.0        # m/s: and everything from here on
## What can be set, each 0..1. `heading`: where the wind comes from, as a share of the compass
## (0 north, 0.25 east).
const KEYS: Array[String] = ["cloud", "rain", "fog", "wind", "heading"]
const CALM := {"cloud": 0.3, "rain": 0.0, "fog": 0.0, "wind": 0.0}
const STRIKES_KEPT := 300.0    # seconds of the clock a strike's mark lasts
const BOLT_HEIGHT := 1200.0    # m above the ground a bolt comes from
const STRIKING_DISTANCE := 90.0   # m: the bolt's last leap goes to the tallest thing this near

## What it is like at a place.
class Conditions:
	var cloud := 0.0   # share of the sky, 0..1
	var rain := 0.0    # 0..1
	var storm := 0.0   # 0..1, from the edge of a storm cloud to its middle
	var tower := 0.0   # 0..1, how high that cloud is
	var wind := Vector2.ZERO   # m/s, x and z, without gusts
	var fog := 0.0     # 0..1, how thick it is near the ground

	static func from(values: PackedFloat32Array) -> Conditions:
		var out := Conditions.new()
		out.cloud = values[0]
		out.rain = values[1]
		out.storm = values[2]
		out.tower = values[3]
		out.wind = Vector2(values[4], values[5])
		out.fog = values[6]
		return out

	func values() -> PackedFloat32Array:
		return PackedFloat32Array([cloud, rain, storm, tower, wind.x, wind.y, fog])

	## How rough the sea is, 0..1.
	## How rough the sea is, 0..1 (waves.h): from the wind, 26 m/s and more is the worst; a storm
	## cloud's gusts raise it too.
	func sea() -> float:
		return clampf(maxf(rain * tower * 1.2, wind.length() / 26.0), 0.0, 1.0)

	## How dark and grey it makes everything, 0..1.
	func gloom() -> float:
		return clampf(maxf(rain * 1.1, storm * 0.8) + 2.0 * maxf(0.0, cloud - 0.75), 0.0, 1.0)

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig
@export var player: Player

## The world's clock in seconds, and the time of day (0..1). Set by the world, every frame.
var clock := 0.0
var time_of_day := 0.5
## What this player has set by hand: key -> 0..1. What isn't in it takes its own course.
var choices := {}
## Off when the machine of a player nearby makes the lightning (SharedWorld).
var makes_lightning := true
## Around the player: what counts for the game.
var here := Conditions.new()
## Around the camera: what is seen and heard.
var look := Conditions.new()
var sea_state := -1.0     # how rough the sea is (Conditions.sea()), following the wind slowly; -1 before the first look
## Which way the waves run (waves.h: SeaHeading): from one of UnpPhysicsWorld.get_wave_headings()
## ways to another, `sea_turned` 0..1 of the way. They follow the wind's way over a minute and a half.
var sea_from := -1
var sea_to := -1
var sea_turned := 1.0
const SEA_TURN_TIME := 90.0   # seconds for the waves to take a new way
## Answers questions about any place and moment; any thread may use it.
var core := UnpWeather.new()
## The ground, for what stands on it where lightning strikes (trees). Set by World.
var surface: UnpWorldSurface
## Shown instead of the real weather while photo mode wants it: null or Conditions.
var look_override: Conditions = null
## Recent lightning strikes, oldest first (see strike()).
var strikes: Array[Dictionary] = []

## The patches of the other players: member -> PackedFloat64Array as UnpWeather takes them.
var others := {}

## Counts the times the weather changed at once, not bit by bit: its pictures are out of date then.
var jumps := 0

# This player's patches, oldest first; `until` FOREVER for the one that goes with them.
var _patches: Array[Dictionary] = []
var _moment := PackedFloat64Array()   # for UnpWeather, made once a frame
var _map: UnpWorldMap
var _stormy := 0.0      # seconds the player has been in a storm
var _strike_in := 5.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()


## `storms`: off for worlds that have only fair weather by themselves.
func setup(map: UnpWorldMap, storms: bool) -> void:
	_map = map
	core.create(map, storms)


# ------------------------------------------------------------------ weather set by hand

## Sets parts of the weather around the player: key (KEYS) -> 0..1, or null to let it take its own
## course again. It forms within BLEND seconds, or at once.
func choose(changes: Dictionary, at_once := false) -> void:
	for key: String in changes:
		if not key in KEYS:
			continue
		if changes[key] == null:
			choices.erase(key)
		else:
			choices[key] = clampf(float(changes[key]), 0.0, 1.0)
	if core.is_created():
		_keep_patches(at_once)
	if at_once and core.is_created():
		jumps += 1
		look = conditions_at(_camera_place())
		here = conditions_at(player.feet_position())
	settings_changed.emit()


## The weather at the player as `choices` would say it: what the sliders show for what isn't set.
func readings() -> Dictionary:
	return {"cloud": here.cloud, "rain": here.rain, "fog": here.fog, "wind": here.wind.length() / FULL_WIND_SPEED,
		"heading": fposmod(north().angle_to(-here.wind) / TAU, 1.0) if here.wind.length() > 0.1 else 0.0}


## Nothing but light clouds around the player. For tests and pictures.
func start_calm() -> void:
	choices.clear()
	choose(CALM, true)


## Sees to it that the weather this player wants is around them.
func _keep_patches(at_once := false) -> void:
	while not _patches.is_empty() and (clock > float(_patches[0].until) + BLEND or _patches.size() > MOST_PATCHES):
		_patches.pop_front()
		_moment.clear()
	var current: Dictionary = {} if _patches.is_empty() or _patches.back().until < FOREVER else _patches.back()
	var place := physics_world.to_world(player.feet_position())
	if choices.is_empty():
		if not current.is_empty():
			current.until = clock - (BLEND if at_once else 0.0)
			_tell_patches()
		return
	var wanted := {"choices": choices.duplicate(), "x": place[0], "z": place[2], "from": clock - (BLEND if at_once else 0.0), "until": FOREVER, "ground": ground_level(),
		"heading": fposmod(north().angle() + float(choices.heading) * TAU + PI, TAU) if choices.has("heading") else -1.0}
	if not current.is_empty():
		var same: bool = current.choices == choices
		if same and Vector2(place[0] - current.x, place[2] - current.z).length() < MOVE_ON:
			return
		if not same and not at_once and clock - float(current.from) < 2.0:   # a slider is being moved
			current.choices = wanted.choices
			current.heading = wanted.heading
			_tell_patches()
			return
		current.until = wanted.from
	_patches.append(wanted)
	_tell_patches()


func _tell_patches() -> void:
	_moment.clear()
	patches_changed.emit()


## This player's patches as UnpWeather takes them.
func own_patches() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for patch in _patches:
		out.append_array([patch.x, patch.z, patch.from, patch.until, patch.ground])
		for key: String in ["cloud", "rain", "fog", "wind"]:
			out.append(float(patch.choices.get(key, -1.0)))
		out.append(patch.heading)
	return out


## Another player's patches, from the network. An empty list: they have none any more.
func take_patches(who: int, patches: PackedFloat64Array) -> bool:
	if patches.size() % PATCH_NUMBERS != 0 or patches.size() > PATCH_NUMBERS * (MOST_PATCHES + 1):
		return false
	for i in patches.size():
		if not is_finite(patches[i]) or (i % PATCH_NUMBERS >= 5 and absf(patches[i]) > TAU):
			return false
	if patches.is_empty():
		others.erase(who)
	else:
		others[who] = patches
	_moment.clear()
	return true


## A player has gone: their weather dissolves.
func end_patches(who: int) -> void:
	var patches: PackedFloat64Array = others.get(who, PackedFloat64Array())
	for i in range(3, patches.size(), PATCH_NUMBERS):
		patches[i] = minf(patches[i], clock)
	if not patches.is_empty():
		take_patches(who, patches)


func _drop_old_patches() -> void:
	for who: int in others.keys():
		var patches: PackedFloat64Array = others[who]
		var last := 0.0
		for i in range(3, patches.size(), PATCH_NUMBERS):
			last = maxf(last, patches[i])
		if clock > last + BLEND * 2.0:
			take_patches(who, PackedFloat64Array())


## The weather at a moment of the clock, as UnpWeather takes it: now, if none is given.
func moment(at_clock := -1.0) -> PackedFloat64Array:
	if _moment.is_empty():
		_moment = PackedFloat64Array([0.0, 0.0])
		_moment.append_array(own_patches())
		for who: int in others:
			_moment.append_array(others[who])
	_moment[0] = clock if at_clock < 0.0 else at_clock
	_moment[1] = time_of_day
	return _moment.duplicate() if at_clock >= 0.0 else _moment


## Whether any player has set the wind somewhere.
func sets_wind() -> bool:
	for i in range(2, moment().size(), PATCH_NUMBERS):
		if _moment[i + 8] >= 0.0 or _moment[i + 9] >= 0.0:
			return true
	return false


func serialize() -> Dictionary:
	_forget_old_strikes()
	return {"choices": choices.duplicate(), "strikes": strikes.duplicate(true)}


## `mine`: the choices are this player's (a save of their own world), not the host's.
func deserialize(data: Dictionary, mine := true) -> void:
	strikes.clear()
	var saved_strikes: Variant = data.get("strikes")
	if saved_strikes is Array:
		for s: Variant in saved_strikes:
			if s is Dictionary and (s as Dictionary).has_all(["x", "y", "z", "clock", "seed"]):
				strikes.append(s)
	var saved: Variant = data.get("choices")
	choices.clear()
	_patches.clear()
	var taken := {}
	# Saves from before 0.1.39 had other settings, for the whole world: those are the natural weather now.
	if mine and saved is Dictionary and not data.has("automatic"):
		for key in KEYS:
			if saved.get(key) is float:
				taken[key] = saved[key]
	choose(taken, true)


# ------------------------------------------------------------------ what it is like

## The waves turn toward the way the wind blows: a new way once it is well off the one they
## run now (no back and forth for a wind along the line between two), never while turning.
func _turn_waves(delta: float) -> void:
	var count := UnpPhysicsWorld.get_wave_headings()
	var step := TAU / count
	var wind := here.wind
	var wanted := sea_to
	if wind.length() > 0.5:
		var angle := atan2(wind.y, wind.x)
		var nearest := posmod(roundi(angle / step), count)
		var off := absf(angle_difference(angle, sea_to * step))
		if sea_to < 0 or off > step * 0.75:
			wanted = nearest
	if sea_to < 0:
		sea_to = maxi(wanted, 0)
		sea_from = sea_to
		sea_turned = 1.0
	elif sea_turned < 1.0:
		sea_turned = minf(1.0, sea_turned + delta / SEA_TURN_TIME)
	elif wanted != sea_to:
		sea_from = sea_to
		sea_to = wanted
		sea_turned = 0.0
	MaterialLibrary.set_sea_heading(sea_from, sea_to, sea_turned)


## Clock of the waves and everything else that moves by itself in the shaders: they all repeat after an hour.
func sea_time() -> float:
	return fposmod(clock, 3600.0)


## Which way is north where the player is, along the map (x, z).
func north() -> Vector2:
	var place := physics_world.to_world(player.feet_position())
	var km := Vector2(place[0], place[2]) / 1000.0
	var right := _map.right_at(km)
	var out := Vector2(Vector3.UP.dot(right), Vector3.UP.dot(right.cross(_map.direction_at(km))))
	return out.normalized() if out.length_squared() > 1e-8 else Vector2.UP


## Altitude of the ground or the sea under the player.
func ground_level() -> float:
	return maxf(0.0, physics_world.get_ground_height(player.feet_position()))


func conditions_at(position: Vector3) -> Conditions:
	var place := physics_world.to_world(position)
	return Conditions.from(core.sample(place[0], place[2], moment()))


## Wind at a position, gusts included (m/s, level with the ground at the origin).
func wind_at(position: Vector3) -> Vector3:
	var place := physics_world.to_world(position)
	var wind := conditions_at(position).wind * UnpWeather.gust(place[0], place[2], clock)
	return Vector3(wind.x, 0.0, wind.y)


static func describe(conditions: Conditions) -> String:
	if conditions.rain > 0.6:
		return "Heavy storm" if conditions.tower > 0.5 else "Heavy rain"
	if conditions.rain > 0.25:
		return "Rain"
	if conditions.rain > 0.05:
		return "Light rain"
	if conditions.fog > 0.35:
		return "Fog"
	if conditions.fog > 0.12:
		return "Mist"
	for step: Array in [[0.85, "Overcast"], [0.55, "Mostly cloudy"], [0.25, "Partly cloudy"]]:
		if conditions.cloud > step[0]:
			return step[1]
	return "Clear"


func _camera_place() -> Vector3:
	var camera := get_viewport().get_camera_3d()
	return camera.global_position if camera else player.global_position


func _process(delta: float) -> void:
	if not core.is_created():
		return
	var real := look_override if look_override else conditions_at(_camera_place())
	var t := 1.0 if look_override else 1.0 - exp(-delta * 3.0)
	var now := look.values()
	var next := real.values()
	for i in now.size():
		now[i] = lerpf(now[i], next[i], t)
	look = Conditions.from(now)


func _physics_process(delta: float) -> void:
	if not core.is_created():
		return
	_keep_patches()
	_drop_old_patches()
	here = conditions_at(player.feet_position())
	var speed := here.wind.length()
	var drag := DRAG * smoothstep(HARMLESS_WIND, FULL_WIND, speed)
	if drag > 0.0:
		physics_world.apply_weather(core, moment(), drag)
	player.wind = here.wind
	# Waves take time to build up and to die down: about a minute from calm to the worst.
	sea_state = here.sea() if sea_state < 0.0 else move_toward(sea_state, here.sea(), delta / 60.0)
	_turn_waves(delta)
	physics_world.set_sea_state(sea_time(), sea_state, sea_from, sea_to, sea_turned)
	# A storm counts once it has really been there.
	if here.rain > 0.35 and here.tower > 0.4:
		_stormy += delta
	elif here.rain < 0.08:
		if _stormy > 20.0:
			storm_passed.emit()
		_stormy = 0.0
	# Lightning comes from tall storm clouds, rain or not (dry lightning): the taller, the more.
	var lightning := smoothstep(0.4, 0.9, here.tower) * smoothstep(0.15, 0.6, here.storm) * lerpf(0.6, 1.0, here.cloud)
	if makes_lightning and lightning > 0.05:
		_strike_in -= delta * lightning
		if _strike_in <= 0.0:
			_strike_in = _rng.randf_range(12.5, 40.0)   # a strike every 25 s or so under the worst of a storm
			strike()


## A lightning strike near the player. The bolt comes down towards a random place; halfway down
## it looks for the highest ground within 45 degrees of straight below (a hill) and makes for it.
## Its last leap, as real lightning's, goes to the tallest thing within STRIKING_DISTANCE: a tree
## top, a vehicle, a person or just a rise of the ground.
##
## The strike, as kept in `strikes` and sent to other players: x, y (altitude), z of where it hits,
## in world metres; the clock; the seed its shape and size are drawn from (Lightning).
func strike() -> void:
	var feet := player.feet_position()
	var angle := _rng.randf() * TAU
	var aim := physics_world.move_over_ground(feet, Vector3(cos(angle), 0, sin(angle)) * _rng.randf_range(60.0, 900.0))
	var world := physics_world.to_world(_tallest_near(_highest_below(aim, BOLT_HEIGHT * 0.5)))
	var record := {"x": world[0], "y": world[1], "z": world[2], "clock": clock, "seed": _rng.randi()}
	add_strike(record)
	struck_here.emit(record)


## Takes a strike, ours or another player's, and has it drawn.
func add_strike(record: Dictionary) -> void:
	var away := physics_world.from_world(record.x, record.y, record.z).distance_to(player.feet_position())
	if away < 3000.0:
		lighting.flash(lerpf(0.9, 0.4, away / 3000.0))
	strikes.append(record)
	_forget_old_strikes()
	struck.emit(record)


func _forget_old_strikes() -> void:
	while not strikes.is_empty() and (clock - float(strikes[0].clock) > STRIKES_KEPT or float(strikes[0].clock) > clock + 1.0):
		strikes.pop_front()


## The top of the tallest thing within STRIKING_DISTANCE of a place on the ground: trees, and
## whatever the physics world has there (vehicles, people, the ground itself). A little nearer
## counts as a little taller, so of things alike the nearest is hit.
func _tallest_near(at: Vector3) -> Vector3:
	var place := physics_world.to_world(at)
	var best := at
	var best_score := place[1]
	if surface:
		var trees := surface.get_trees(place[0], place[2], STRIKING_DISTANCE)
		for i in range(0, trees.size(), 5):
			var top := trees[i + 1] + trees[i + 4]
			var score := top - 0.02 * Vector2(trees[i] - place[0], trees[i + 2] - place[2]).length()
			if score > best_score:
				best_score = score
				best = physics_world.from_world(trees[i], top, trees[i + 2])
	const STEP := 15.0
	var up := physics_world.get_upright(at).y
	for j in range(-6, 7):
		for i in range(-6, 7):
			var offset := Vector2(i, j) * STEP
			if offset.length() > STRIKING_DISTANCE:
				continue
			var ground := physics_world.from_world(place[0] + offset.x, place[1] + 120.0, place[2] + offset.y)
			var hit := physics_world.raycast(ground, ground - up * 240.0)
			if not hit.get("hit", false):
				continue
			var top := physics_world.to_world(hit.position)
			var score: float = top[1] - 0.02 * offset.length()
			if score > best_score + 0.3:
				best_score = score
				best = hit.position
	return best


## The highest place within a cone below a point `drop` metres above `aim`: ground and sea
## in a grid.
func _highest_below(aim: Vector3, drop: float) -> Vector3:
	var aim_world := physics_world.to_world(aim)
	var ground := maxf(0.0, physics_world.get_ground_height(aim))
	var tip := ground + drop                 # altitude of the point the bolt branches from
	var best := physics_world.from_world(aim_world[0], ground, aim_world[2])
	var best_height := ground
	const STEPS := 8
	for j in range(-STEPS, STEPS + 1):
		for i in range(-STEPS, STEPS + 1):
			var offset := Vector2(i, j) * (drop / STEPS)
			var p := physics_world.from_world(aim_world[0] + offset.x, 0.0, aim_world[2] + offset.y)
			var h := maxf(0.0, physics_world.get_ground_height(p))
			if tip - h >= offset.length() and h > best_height + 0.5:
				best_height = h
				best = physics_world.from_world(aim_world[0] + offset.x, h, aim_world[2] + offset.y)
	return best
