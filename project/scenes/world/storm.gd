class_name Storm
extends Node
## The coming storm: a repeating cycle CALM → WARNING → STORM → CALM...
## During a storm, gusting wind (C++ aerodynamic drag on every block) batters structures and
## lightning strikes, preferring the tallest block. Intensity comes from
## Settings → Gameplay → Storm intensity and can change mid-game.

signal phase_changed(phase: Phase)
signal storm_survived(count: int)
signal lightning_strike(position: Vector3)

enum Phase { CALM, WARNING, STORM }

## Tuning per intensity. wind = sustained speed (m/s) at 10 m height; gust = extra fraction;
## drag = gameplay multiplier on physical drag; strike = seconds between strikes (min, max).
const PROFILES := {
	"calm": {"calm": 240.0, "warning": 30.0, "storm": 45.0, "wind": 11.0, "gust": 0.25, "drag": 6.0, "strike": Vector2(12.0, 24.0)},
	"normal": {"calm": 150.0, "warning": 30.0, "storm": 60.0, "wind": 16.0, "gust": 0.35, "drag": 8.0, "strike": Vector2(6.0, 14.0)},
	"severe": {"calm": 90.0, "warning": 20.0, "storm": 80.0, "wind": 23.0, "gust": 0.5, "drag": 10.0, "strike": Vector2(3.0, 8.0)},
}
const PHASE_NAMES := {Phase.CALM: "Calm skies", Phase.WARNING: "Storm approaching", Phase.STORM: "Storm"}

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig
@export var blocks: BlockStore
@export var player: Player

## Off in Creative worlds: permanently calm, no wind or lightning.
var enabled := true
var phase: Phase = Phase.CALM
var time_left := 0.0
var storms_survived := 0
## 0..1, eases in and out; drives visuals (sky, rain, water) and wind strength.
var level := 0.0
## Current wind (m/s at 10 m), horizontal.
var wind_velocity := Vector3.ZERO
## How stormy it looks (0..1) whatever the storm does, or -1. Used by photo mode.
var look_override := -1.0

var _profile: Dictionary = PROFILES["normal"]
var _noise := FastNoiseLite.new()
var _time := 0.0
var _wind_angle := 0.0
var _strike_timer := 5.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_noise.frequency = 0.35
	set_seed(0)
	_read_intensity()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "gameplay" and key == "storm_intensity":
			_read_intensity())
	if time_left <= 0.0:
		_enter(Phase.CALM)


## Makes this world's wind. Together with serialize() it fixes the wind at any moment, so in
## multiplayer only the storm's state and the lightning strikes have to be sent.
func set_seed(world_seed: int) -> void:
	_rng.seed = world_seed
	_noise.seed = _rng.randi() & 0x7FFFFFFF
	_wind_angle = _rng.randf() * TAU


## How stormy it looks, 0..1.
func look() -> float:
	return look_override if look_override >= 0.0 else level


func phase_name() -> String:
	return PHASE_NAMES[phase] if enabled else "Storms off"


func phase_duration() -> float:
	return float(_profile[["calm", "warning", "storm"][phase]])


## Wind push applied to the player (a little, so storms are felt but never unfair).
func player_push() -> Vector3:
	return wind_velocity * 0.06 if phase == Phase.STORM else Vector3.ZERO


## Jump straight to a phase (debug / tests).
func skip_to(new_phase: Phase) -> void:
	_enter(new_phase)
	if new_phase == Phase.STORM:
		level = 1.0


func serialize() -> Dictionary:
	return {"phase": int(phase), "time_left": time_left, "survived": storms_survived, "wind_angle": _wind_angle, "time": _time}


func deserialize(data: Dictionary) -> void:
	phase = clampi(int(data.get("phase", 0)), 0, 2) as Phase
	time_left = float(data.get("time_left", phase_duration()))
	storms_survived = int(data.get("survived", 0))
	_wind_angle = float(data.get("wind_angle", _wind_angle))
	_time = float(data.get("time", 0.0))
	level = 1.0 if phase == Phase.STORM else 0.0
	phase_changed.emit(phase)


func _read_intensity() -> void:
	var key := str(Settings.get_value("gameplay", "storm_intensity"))
	_profile = PROFILES.get(key, PROFILES["normal"])


func _enter(new_phase: Phase) -> void:
	var previous := phase
	phase = new_phase
	time_left = phase_duration()
	if previous == Phase.STORM and new_phase == Phase.CALM:
		storms_survived += 1
		storm_survived.emit(storms_survived)
	phase_changed.emit(phase)


## Turns the storm cycle on or off (off = calm skies for good).
func set_enabled(on: bool) -> void:
	enabled = on
	if not on:
		phase = Phase.CALM
		level = 0.0
		wind_velocity = Vector3.ZERO
		if player:
			player.external_push = Vector3.ZERO
		phase_changed.emit(phase)


func _process(_delta: float) -> void:
	if lighting:
		lighting.set_storm_level(look())


func _physics_process(delta: float) -> void:
	if not enabled:
		return
	_time += delta
	time_left -= delta
	if time_left <= 0.0:
		_enter(([Phase.WARNING, Phase.STORM, Phase.CALM][phase]) as Phase)

	var target_level := 0.0
	match phase:
		Phase.WARNING:
			target_level = 0.45 * (1.0 - time_left / phase_duration())
		Phase.STORM:
			target_level = 1.0 if time_left > 8.0 else time_left / 8.0   # eases out at the end
	level = move_toward(level, target_level, delta * 0.2)

	# Wind: direction wanders, speed gusts (noise), scaled by how far the storm has built.
	_wind_angle += _noise.get_noise_1d(_time * 0.05) * delta * 0.4
	var gust := 1.0 + float(_profile.gust) * _noise.get_noise_1d(_time * 0.8 + 100.0)
	var speed := float(_profile.wind) * pow(level, 1.5) * gust
	wind_velocity = Vector3(cos(_wind_angle), 0.0, sin(_wind_angle)) * speed
	if phase == Phase.STORM and speed > 1.0:
		physics_world.apply_wind(wind_velocity, float(_profile.drag))
	if player:
		player.external_push = player_push()

	if phase == Phase.STORM and level > 0.5:
		_strike_timer -= delta
		if _strike_timer <= 0.0:
			var interval: Vector2 = _profile.strike
			_strike_timer = _rng.randf_range(interval.x, interval.y)
			strike()


## A lightning strike: hits the tallest block (if it's exposed) or open ground near the player.
func strike() -> void:
	var target_position: Vector3
	var block := blocks.highest_block() if blocks else -1
	var block_pos := blocks.get_transform_of(block).origin if block >= 0 else Vector3.ZERO
	if block >= 0 and physics_world.get_height_above_ground(block_pos) > 3.0 and _rng.randf() < 0.65:
		target_position = block_pos
		var type := BlockCatalog.get_type(blocks.type_index_of(block))
		var mass := float(type.density) * pow(BlockCatalog.SIZE, 3.0)
		var kick := Vector3(_rng.randf_range(-1, 1), 1.5, _rng.randf_range(-1, 1)).normalized() * mass * 5.0
		physics_world.apply_impulse(block, kick)
	else:
		var center := player.feet_position() if player else Vector3.ZERO
		var angle := _rng.randf() * TAU
		var distance := _rng.randf_range(25.0, 70.0)
		target_position = physics_world.move_over_ground(center, Vector3(cos(angle), 0, sin(angle)) * distance)
		var world := physics_world.to_world(target_position)
		target_position = physics_world.from_world(world[0], maxf(0.0, physics_world.get_ground_height(target_position)), world[2])
	if lighting:
		lighting.flash(1.3)
	lightning_strike.emit(target_position)
