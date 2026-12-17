class_name Weather
extends Node
## The world's weather (C++ UnpWeather): storms that form, wander and die away, regions of cloud and
## clear sky, wind that differs from place to place. This node knows what it is like around the
## player, lets it act on the world (wind on blocks, lightning), and holds its settings, which the
## game settings panel changes.
##
## Multiplayer: the weather at any place follows from the world's seed, its clock and the settings
## (see serialize()). Only those and the lightning strikes have to be sent; the host's count.

signal settings_changed
## A storm over the player has ended.
signal storm_passed(count: int)
signal lightning_strike(position: Vector3)

const BLEND := 60.0            # seconds in which new settings take over, so nothing jumps
const DRAG := 8.0              # gameplay multiplier on what the wind does to blocks
const HARMLESS_WIND := 9.0     # m/s: blocks feel nothing below it
const FULL_WIND := 14.0        # m/s: and everything from here on
const CALM: Array[float] = [0.0, 0.5, 0.3, 0.25]   # settings of worlds without storms
## The settings, each 0..1, in the order UnpWeather expects them.
const KEYS: Array[String] = ["storms", "intensity", "clouds", "wind"]
const DEFAULTS := {"storms": 0.4, "intensity": 0.5, "clouds": 0.4, "wind": 0.4}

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
## Around the player: what counts for the game.
var here := Conditions.new()
## Around the camera: what is seen and heard.
var look := Conditions.new()
## Answers questions about any place and moment; any thread may use it.
var core := UnpWeather.new()
## Shown instead of the real weather while photo mode wants it: null or Conditions.
var look_override: Conditions = null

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
	return {"automatic": automatic, "choices": choices.duplicate(), "from": Array(_from), "since": _since, "weathered": storms_weathered}


func deserialize(data: Dictionary) -> void:
	automatic = bool(data.get("automatic", true))
	var saved: Variant = data.get("choices")
	for key in KEYS:
		choices[key] = clampf(float(saved.get(key, DEFAULTS[key])) if saved is Dictionary else float(DEFAULTS[key]), 0.0, 1.0)
	_to = _wanted()
	var old: Variant = data.get("from")
	_from = PackedFloat32Array(old) if old is Array and old.size() == _to.size() else _to
	_since = float(data.get("since", clock - BLEND))
	storms_weathered = int(data.get("weathered", 0))
	settings_changed.emit()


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
	if here.tower > 0.45 and here.rain > 0.3:
		_strike_in -= delta * here.rain * here.tower
		if _strike_in <= 0.0:
			_strike_in = _rng.randf_range(2.5, 8.0)
			strike()


## A lightning strike: hits the tallest block (if it's exposed) or open ground near the player.
func strike() -> void:
	lighting.flash(1.3)
	var target_position: Vector3
	var block := blocks.highest_block() if blocks else -1
	var block_pos := blocks.get_transform_of(block).origin if block >= 0 else Vector3.ZERO
	if block >= 0 and block_pos.distance_to(player.feet_position()) < 1000.0 \
			and physics_world.get_height_above_ground(block_pos) > 3.0 and _rng.randf() < 0.65:
		target_position = block_pos
		var type := BlockCatalog.get_type(blocks.type_index_of(block))
		var mass := float(type.density) * pow(BlockCatalog.SIZE, 3.0)
		var kick := Vector3(_rng.randf_range(-1, 1), 1.5, _rng.randf_range(-1, 1)).normalized() * mass * 5.0
		physics_world.apply_impulse(block, kick)
	else:
		var angle := _rng.randf() * TAU
		var distance := _rng.randf_range(40.0, 900.0)
		target_position = physics_world.move_over_ground(player.feet_position(), Vector3(cos(angle), 0, sin(angle)) * distance)
		var world := physics_world.to_world(target_position)
		target_position = physics_world.from_world(world[0], maxf(0.0, physics_world.get_ground_height(target_position)), world[2])
	lightning_strike.emit(target_position)
