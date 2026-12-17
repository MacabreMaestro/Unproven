class_name Player
extends Node3D
## First-person player. Movement and collision are a C++ Jolt character (UnpPhysicsWorld);
## this script turns input into a desired velocity and places the camera, interpolated between
## physics ticks so it stays smooth at any frame rate. Reads mouse/FOV options from Settings live.
##
## Multiplayer: the body is driven only by what _physics_process hands to set_character_input()
## (a velocity and two buttons), which is all a client would have to send.

const EYE_HEIGHT := 1.62
const HEIGHT := 1.8
const RADIUS := 0.35
const WALK_SPEED := 4.5
const SPRINT_SPEED := 7.5
const ZOOM_FOV := 20.0
const WIND_EFFECT := 0.022        # share of the speed lost or won per m/s of wind from ahead or behind
const MOST_SLOWED := 0.5
const MOST_PUSHED := 0.25
const MOUSE_DEGREES_PER_PIXEL := 0.1

@export var physics_world: UnpPhysicsWorld

## Wind where they are (m/s, along the map's x and z), set by the weather each tick.
var wind := Vector2.ZERO
var yaw := 0.0     # radians, around the way up where they are
var pitch := 0.0   # radians, clamped to ±89°
## False while something else has the controls (photo mode): the character just stands there.
var active := true
## True while build mode is on: a zoom binding that also removes blocks doesn't zoom then.
var building := false

@onready var camera: Camera3D = $Camera

var _handle := -1
var _prev_feet := Vector3.ZERO
var _curr_feet := Vector3.ZERO
var _sensitivity := 1.0
var _invert_y := false
var _fov := 75.0
var _zoom := 0.0        # 0 = normal, 1 = fully zoomed in
var _bob_time := 0.0
var _body: MeshInstance3D


func _ready() -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = RADIUS
	mesh.bottom_radius = RADIUS
	mesh.height = HEIGHT
	_body = MeshInstance3D.new()
	_body.name = "Body"
	_body.mesh = mesh
	_body.position.y = HEIGHT * 0.5
	_body.material_override = MaterialLibrary.get_material(&"player")
	_body.gi_mode = GeometryInstance3D.GI_MODE_DISABLED   # or its color would light the ground, even unseen
	add_child(_body)
	show_body(false)
	_read_settings()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "gameplay":
			_read_settings())
	Game.state_changed.connect(func(_old: int, _new: int) -> void: update_mouse_mode())
	update_mouse_mode()


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Creates the physics character (the first time) and puts it at a scene position.
func spawn(feet: Vector3, look_yaw := 0.0, look_pitch := 0.0) -> void:
	if _handle < 0:
		_handle = physics_world.create_character(feet)
	else:
		physics_world.set_character_position(_handle, feet)
	yaw = look_yaw
	pitch = look_pitch
	_prev_feet = feet
	_curr_feet = feet
	_place_camera(feet)


func feet_position() -> Vector3:
	return _curr_feet


func is_on_ground() -> bool:
	return _handle >= 0 and physics_world.is_character_on_ground(_handle)


func is_swimming() -> bool:
	return _handle >= 0 and physics_world.is_character_swimming(_handle)


func velocity() -> Vector3:
	return physics_world.get_character_velocity(_handle) if _handle >= 0 else Vector3.ZERO


func look_direction() -> Vector3:
	return -camera.global_basis.z


## In first person only the body's shadow is visible. Photo mode shows or hides all of it.
func show_body(visible_to_camera: bool, shadow := true) -> void:
	_body.visible = visible_to_camera or shadow
	_body.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON if visible_to_camera
		else GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)


## The scene's origin moved (WorldView.origin_shifted).
func shift(move: Transform3D) -> void:
	if _handle < 0:
		return
	var step := move * _prev_feet - move * _curr_feet
	_curr_feet = physics_world.get_character_position(_handle)   # already moved, and exact
	_prev_feet = _curr_feet + step
	_place_camera(_prev_feet.lerp(_curr_feet, Engine.get_physics_interpolation_fraction()))


func _read_settings() -> void:
	_sensitivity = float(Settings.get_value("gameplay", "mouse_sensitivity"))
	_invert_y = bool(Settings.get_value("gameplay", "invert_y"))
	_fov = float(Settings.get_value("gameplay", "fov"))
	_apply_zoom()


func update_mouse_mode() -> void:
	if DisplayServer.get_name() == "headless" or not active:
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if Game.state == Game.State.IN_GAME else Input.MOUSE_MODE_VISIBLE


## How far a mouse movement turns a camera with this field of view: x = yaw, y = pitch, in
## radians. Slower when zoomed in, so aiming feels the same.
func mouse_turn(motion: InputEventMouseMotion, fov: float) -> Vector2:
	var turn := deg_to_rad(MOUSE_DEGREES_PER_PIXEL) * _sensitivity * minf(1.0, tan(deg_to_rad(fov) * 0.5) / tan(deg_to_rad(_fov) * 0.5))
	return Vector2(-motion.screen_relative.x, -motion.screen_relative.y * (-1.0 if _invert_y else 1.0)) * turn


func _unhandled_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion and active and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var turn := mouse_turn(motion, camera.fov)
		yaw = wrapf(yaw + turn.x, -PI, PI)
		pitch = clampf(pitch + turn.y, deg_to_rad(-89.0), deg_to_rad(89.0))


func _physics_process(delta: float) -> void:
	if _handle < 0:
		return
	# The world steps after us (higher priority), so this reads the result of the last step.
	_prev_feet = _curr_feet
	_curr_feet = physics_world.get_character_position(_handle)

	var input := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back") if active else Vector2.ZERO
	var speed := SPRINT_SPEED if Input.is_action_pressed(&"sprint") else WALK_SPEED
	var upright := physics_world.get_upright(_curr_feet)
	var way := Basis(Vector3.UP, yaw) * Vector3(input.x, 0.0, input.y)
	if not is_swimming():   # wind holds them back or helps, but never moves them by itself
		speed *= 1.0 + clampf(wind.dot(Vector2(way.x, way.z).normalized()) * WIND_EFFECT, -MOST_SLOWED, MOST_PUSHED)
	var desired := upright * way * speed
	var jump := active and Input.is_action_just_pressed(&"jump")
	var rise := active and Input.is_action_pressed(&"jump")
	physics_world.set_character_input(_handle, desired, jump, rise)

	var horizontal_speed := velocity().slide(upright.y).length()
	if is_on_ground() and horizontal_speed > 0.5:
		_bob_time += delta * horizontal_speed * 1.8
	else:
		_bob_time = lerpf(_bob_time, roundf(_bob_time / PI) * PI, 0.2)   # settle at a neutral phase


func _process(delta: float) -> void:
	if _handle < 0:
		return
	var target := 1.0 if active and Game.state == Game.State.IN_GAME and _zoom_held() else 0.0
	if _zoom != target:
		_zoom = move_toward(_zoom, target, delta * 5.0)
		_apply_zoom()
	_place_camera(_prev_feet.lerp(_curr_feet, Engine.get_physics_interpolation_fraction()))


## In build mode, the button that removes blocks doesn't zoom as well.
func _zoom_held() -> bool:
	return Input.is_action_pressed(&"zoom") and not (building and Input.is_action_pressed(&"build_remove"))


func _apply_zoom() -> void:
	camera.fov = lerpf(_fov, ZOOM_FOV, smoothstep(0.0, 1.0, _zoom))


func _place_camera(feet: Vector3) -> void:
	global_transform = Transform3D(physics_world.get_upright(feet), feet)
	var bob := sin(_bob_time) * 0.035
	camera.position = Vector3(0.0, EYE_HEIGHT + bob, 0.0)
	camera.rotation = Vector3(pitch, yaw, 0.0)
