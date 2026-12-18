class_name Weather
extends Node
## The world's weather (C++ UnpWeather): storms that form, wander and die away, regions of cloud and
## clear sky, wind that differs from place to place. This node knows what it is like around the
## player, lets it act on the world (wind on blocks, lightning), and holds its settings, which the
## game settings panel changes.
##
## Multiplayer: the weather at any place follows from the world's seed, its clock and the settings
## (see serialize()). Only those, the host's, and the lightning strikes are sent (SharedWorld). A
## strike is a small dictionary (see strike()) that is all anybody needs to draw the same bolt and
## the same mark on the ground; the recent ones are kept in `strikes` and saved with the world.

signal settings_changed
## A storm over the player has ended.
signal storm_passed(count: int)
## A strike to draw (Lightning): see strike() for what it holds.
signal struck(strike: Dictionary)
## The same, only for those this machine made: the other players have to be told.
signal struck_here(strike: Dictionary)

const BLEND := 60.0            # seconds in which new settings take over, so nothing jumps
const DRAG := 8.0              # gameplay multiplier on what the wind does to blocks
const HARMLESS_WIND := 9.0     # m/s: blocks feel nothing below it
const FULL_WIND := 14.0        # m/s: and everything from here on
const CALM: Array[float] = [0.0, 0.5, 0.3, 0.25]   # settings of worlds without storms
## The settings, each 0..1, in the order UnpWeather expects them.
const KEYS: Array[String] = ["storms", "intensity", "clouds", "wind"]
const DEFAULTS := {"storms": 0.4, "intensity": 0.5, "clouds": 0.4, "wind": 0.4}
const STRIKES_KEPT := 300.0    # seconds of the clock a strike's mark lasts
const BOLT_HEIGHT := 1200.0    # m above the ground a bolt comes from

## What it is like at a place.
class Conditions:
	var cloud := 0.0   # share of the sky, 0..1
	var rain := 0.0    # 0..1
	var storm := 0.0   # 0..1, from the edge of a storm cloud to its middle
	var tower := 0.0   # 0..1, how high that cloud is
	var wind := Vector2.ZERO   # m/s, x and z, without gusts

	static func from(values: PackedFloat32Array) -> Conditions:
		var out := Conditions.new()
		out.cloud = values[0]
		out.rain = values[1]
		out.storm = values[2]
		out.tower = values[3]
		out.wind = Vector2(values[4], values[5])
		return out

	func values() -> PackedFloat32Array:
		return PackedFloat32Array([cloud, rain, storm, tower, wind.x, wind.y])

	## How rough the sea is, 0..1.
	func sea() -> float:
		return clampf(maxf(rain * tower * 1.5, (wind.length() - 7.0) / 18.0), 0.0, 1.0)

	## How dark and grey it makes everything, 0..1.
	func gloom() -> float:
		return clampf(maxf(rain * 1.1, storm * 0.8) + 2.0 * maxf(0.0, cloud - 0.75), 0.0, 1.0)

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig
@export var blocks: BlockStore
@export var player: Player

## The world's clock in seconds. Set by the world, every frame.
var clock := 0.0
## On: the weather takes its own course. Off: it follows `choices`.
var automatic := true
var choices := DEFAULTS.duplicate()
var storms_weathered := 0
## Off when the machine of a player nearby makes the lightning (SharedWorld).
var makes_lightning := true
## Around the player: what counts for the game.
var here := Conditions.new()
## Around the camera: what is seen and heard.
var look := Conditions.new()
## Answers questions about any place and moment; any thread may use it.
var core := UnpWeather.new()
## Shown instead of the real weather while photo mode wants it: null or Conditions.
var look_override: Conditions = null
## Recent lightning strikes, oldest first (see strike()).
var strikes: Array[Dictionary] = []

# The settings go from one set to the other, starting at a moment of the clock.
var _from := PackedFloat32Array()
var _to := PackedFloat32Array()
var _since := -BLEND
var _map: UnpWorldMap
var _stormy := 0.0      # seconds the player has been in a storm
var _strike_in := 5.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	_to = _wanted()
	_from = _to


func setup(map: UnpWorldMap) -> void:
	_map = map
	core.create(map.get_seed(), map.get_side_m())


# ------------------------------------------------------------------ settings

func _wanted() -> PackedFloat32Array:
	var out := PackedFloat32Array([1.0 if automatic else 0.0])
	for key in KEYS:
		out.append(float(choices[key]))
	return out


## The settings in effect right now, as UnpWeather takes them.
func settings() -> PackedFloat32Array:
	var t := smoothstep(0.0, 1.0, (clock - _since) / BLEND)
	var out := PackedFloat32Array()
	for i in _to.size():
		out.append(lerpf(_from[i], _to[i], t))
	return out


## Changes the weather: it grows into the new settings within a minute, or at once.
func choose(new_automatic: bool, new_choices := {}, at_once := false) -> void:
	_from = settings()
	automatic = new_automatic
	for key in KEYS:
		choices[key] = clampf(float(new_choices.get(key, choices[key])), 0.0, 1.0)
	_to = _wanted()
	_since = clock
	if at_once:
		_from = _to
		look = conditions_at(_camera_place())
		here = look
	settings_changed.emit()


func serialize() -> Dictionary:
	_forget_old_strikes()
	return {"automatic": automatic, "choices": choices.duplicate(), "from": Array(_from), "since": _since, "weathered": storms_weathered,
		"strikes": strikes.duplicate(true)}


func deserialize(data: Dictionary) -> void:
	storms_weathered = int(data.get("weathered", 0))
	strikes.clear()
	var saved_strikes: Variant = data.get("strikes")
	if saved_strikes is Array:
		for s: Variant in saved_strikes:
			if s is Dictionary and (s as Dictionary).has_all(["x", "y", "z", "clock", "seed"]):
				strikes.append(s)
	take_settings(data)


## Only the settings out of serialize(): from a save, or the host's.
func take_settings(data: Dictionary) -> void:
	automatic = bool(data.get("automatic", true))
	var saved: Variant = data.get("choices")
	for key in KEYS:
		choices[key] = clampf(float(saved.get(key, DEFAULTS[key])) if saved is Dictionary else float(DEFAULTS[key]), 0.0, 1.0)
	_to = _wanted()
	var old: Variant = data.get("from")
	_from = PackedFloat32Array(old) if old is Array and old.size() == _to.size() else _to
	_since = float(data.get("since", clock - BLEND))
	settings_changed.emit()


## What the natural weather is like around the player now, as settings (Weather.KEYS): what the
## sliders show while the weather is natural, and where they start when it is set by hand.
func natural_choices() -> Dictionary:
	var place := physics_world.to_world(player.feet_position())
	var values := core.natural_choices(place[0], place[2], clock)
	var out := {}
	for i in KEYS.size():
		out[KEYS[i]] = snappedf(values[i], 0.05) if values.size() == KEYS.size() else float(DEFAULTS[KEYS[i]])
	return out


## For worlds that start without storms.
func start_calm() -> void:
	automatic = false
	for i in KEYS.size():
		choices[KEYS[i]] = CALM[i]
	_to = _wanted()
	_from = _to
	settings_changed.emit()


# ------------------------------------------------------------------ what it is like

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


func conditions_at(position: Vector3) -> Conditions:
	var place := physics_world.to_world(position)
	return Conditions.from(core.sample(place[0], place[2], clock, settings()))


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
	here = conditions_at(player.feet_position())
	var speed := here.wind.length()
	var drag := DRAG * smoothstep(HARMLESS_WIND, FULL_WIND, speed)
	if drag > 0.0:
		physics_world.apply_weather(core, clock, settings(), drag)
	player.wind = here.wind
	physics_world.set_sea_state(sea_time(), here.sea())
	# A storm counts once it has really been there.
	if here.rain > 0.35 and here.tower > 0.4:
		_stormy += delta
	elif here.rain < 0.08:
		if _stormy > 20.0:
			storms_weathered += 1
			storm_passed.emit(storms_weathered)
		_stormy = 0.0
	if makes_lightning and here.tower > 0.45 and here.rain > 0.3:
		_strike_in -= delta * here.rain * here.tower
		if _strike_in <= 0.0:
			_strike_in = _rng.randf_range(2.5, 8.0)
			strike()


## A lightning strike near the player. The bolt comes down towards a random place; halfway down
## it looks for the highest thing within 45 degrees of straight below (a hill, a tree of blocks, a
## mast) and goes there. A block it hits gets a kick.
##
## The strike, as kept in `strikes` and sent to other players: x, y (altitude), z of where it hits,
## in world metres; the clock; the seed its shape is drawn from; the block it hit or -1.
func strike() -> void:
	var feet := player.feet_position()
	var angle := _rng.randf() * TAU
	var aim := physics_world.move_over_ground(feet, Vector3(cos(angle), 0, sin(angle)) * _rng.randf_range(60.0, 900.0))
	var target := _highest_below(aim, BOLT_HEIGHT * 0.5)
	var block: int = target[1]
	var hit: Vector3 = target[0]
	var world := physics_world.to_world(hit)
	var record := {"x": world[0], "y": world[1], "z": world[2], "clock": clock, "seed": _rng.randi(), "block": block}
	add_strike(record)
	struck_here.emit(record)


## Takes a strike, ours or another player's, and has it drawn.
func add_strike(record: Dictionary) -> void:
	var block := int(record.get("block", -1))
	if blocks.has_block(block):
		var mass := float(BlockCatalog.get_type(blocks.type_index_of(block)).density) * pow(BlockCatalog.SIZE, 3.0)
		var angle := float(int(record.seed) % 628) / 100.0   # the same on every machine
		physics_world.apply_impulse(block, Vector3(cos(angle), 1.5, sin(angle)).normalized() * mass * 5.0)
	if physics_world.from_world(record.x, record.y, record.z).distance_to(player.feet_position()) < 3000.0:
		lighting.flash(1.3)
	strikes.append(record)
	_forget_old_strikes()
	struck.emit(record)


func _forget_old_strikes() -> void:
	while not strikes.is_empty() and (clock - float(strikes[0].clock) > STRIKES_KEPT or float(strikes[0].clock) > clock + 1.0):
		strikes.pop_front()


## The highest place within a cone below a point `drop` metres above `aim`: [position, block or -1].
## Ground and sea in a grid, and the blocks.
func _highest_below(aim: Vector3, drop: float) -> Array:
	var aim_world := physics_world.to_world(aim)
	var ground := maxf(0.0, physics_world.get_ground_height(aim))
	var tip := ground + drop                 # altitude of the point the bolt branches from
	var best := physics_world.from_world(aim_world[0], ground, aim_world[2])
	var best_height := ground
	var best_block := -1
	const STEPS := 8
	for j in range(-STEPS, STEPS + 1):
		for i in range(-STEPS, STEPS + 1):
			var offset := Vector2(i, j) * (drop / STEPS)
			var p := physics_world.from_world(aim_world[0] + offset.x, 0.0, aim_world[2] + offset.y)
			var h := maxf(0.0, physics_world.get_ground_height(p))
			if tip - h >= offset.length() and h > best_height + 0.5:
				best_height = h
				best = physics_world.from_world(aim_world[0] + offset.x, h, aim_world[2] + offset.y)
	if blocks:
		var id := blocks.highest_block()
		if id >= 0:
			var at := blocks.get_transform_of(id).origin
			var w := physics_world.to_world(at)
			var away := Vector2(w[0] - aim_world[0], w[2] - aim_world[2]).length()
			var top := float(w[1]) + BlockCatalog.SIZE * 0.5
			if tip - top >= away and top > best_height - 1.0 and physics_world.get_height_above_ground(at) > 1.0:
				best = physics_world.from_world(w[0], top, w[2])
				best_block = id
	return [best, best_block]
