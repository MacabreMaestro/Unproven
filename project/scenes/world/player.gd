class_name Player
extends Node3D
## First-person player. Movement and collision are a C++ Jolt character (UnpPhysicsWorld);
## this script turns input into a desired velocity and places the camera, interpolated between
## physics ticks so it stays smooth at any frame rate. Reads mouse/FOV options from Settings live.

const EYE_HEIGHT := 1.62
const WALK_SPEED := 4.5
const SPRINT_SPEED := 7.5
const MOUSE_DEGREES_PER_PIXEL := 0.1
const RESPAWN_BELOW := -30.0

@export var physics_world: UnpPhysicsWorld

## Extra velocity added by the environment (storm wind), set by the world each tick.
var external_push := Vector3.ZERO
var yaw := 0.0     # radians, around +Y
var pitch := 0.0   # radians, clamped to ±89°

@onready var camera: Camera3D = $Camera

var _handle := -1
var _spawn_point := Vector3.ZERO
var _prev_feet := Vector3.ZERO
var _curr_feet := Vector3.ZERO
var _sensitivity := 1.0
var _invert_y := false
var _bob_time := 0.0


func _ready() -> void:
	_read_settings()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "gameplay":
			_read_settings())
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse_mode())
	_update_mouse_mode()


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Creates the physics character. Call once, after the terrain exists.
func spawn(feet_position: Vector3, look_yaw := 0.0, look_pitch := 0.0) -> void:
	_spawn_point = feet_position
	if _handle < 0:
		_handle = physics_world.create_character(feet_position)
	else:
		physics_world.set_character_position(_handle, feet_position)
	yaw = look_yaw
	pitch = look_pitch
	_prev_feet = feet_position
	_curr_feet = feet_position
	_place_camera(feet_position)


func feet_position() -> Vector3:
	return _curr_feet


func is_on_ground() -> bool:
	return _handle >= 0 and physics_world.is_character_on_ground(_handle)


func velocity() -> Vector3:
	return physics_world.get_character_velocity(_handle) if _handle >= 0 else Vector3.ZERO


func look_direction() -> Vector3:
	return -camera.global_basis.z


func _read_settings() -> void:
	_sensitivity = float(Settings.get_value("gameplay", "mouse_sensitivity"))
	_invert_y = bool(Settings.get_value("gameplay", "invert_y"))
	camera.fov = float(Settings.get_value("gameplay", "fov"))


func _update_mouse_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if Game.state == Game.State.IN_GAME else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var turn := deg_to_rad(MOUSE_DEGREES_PER_PIXEL) * _sensitivity
		yaw -= motion.screen_relative.x * turn
		pitch -= motion.screen_relative.y * turn * (-1.0 if _invert_y else 1.0)
		pitch = clampf(pitch, deg_to_rad(-89.0), deg_to_rad(89.0))


func _physics_process(delta: float) -> void:
	if _handle < 0:
		return
	# The world steps after us (higher priority), so this reads the result of the last step.
	_prev_feet = _curr_feet
	_curr_feet = physics_world.get_character_position(_handle)
	if _curr_feet.y < RESPAWN_BELOW:
		physics_world.set_character_position(_handle, _spawn_point)
		_prev_feet = _spawn_point
		_curr_feet = _spawn_point

	var input := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
	var speed := SPRINT_SPEED if Input.is_action_pressed(&"sprint") else WALK_SPEED
	var desired := (Basis(Vector3.UP, yaw) * Vector3(input.x, 0.0, input.y)) * speed
	var jump := Input.is_action_just_pressed(&"jump")
	physics_world.set_character_input(_handle, desired + external_push, jump)

	var horizontal_speed := Vector2(velocity().x, velocity().z).length()
	if is_on_ground() and horizontal_speed > 0.5:
		_bob_time += delta * horizontal_speed * 1.8
	else:
		_bob_time = lerpf(_bob_time, roundf(_bob_time / PI) * PI, 0.2)   # settle at a neutral phase


func _process(_delta: float) -> void:
	if _handle < 0:
		return
	_place_camera(_prev_feet.lerp(_curr_feet, Engine.get_physics_interpolation_fraction()))


func _place_camera(feet: Vector3) -> void:
	global_position = feet
	var bob := sin(_bob_time) * 0.035
	camera.position = Vector3(0.0, EYE_HEIGHT + bob, 0.0)
	camera.rotation = Vector3(pitch, yaw, 0.0)
