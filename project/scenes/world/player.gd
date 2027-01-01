class_name Player
extends Node3D
## First-person player. Movement and collision are a C++ Jolt character (UnpPhysicsWorld);
## this script turns input into a desired velocity and places the camera, interpolated between
## physics ticks so it stays smooth at any frame rate. Reads mouse/FOV options from Settings live.
##
## Multiplayer: each player's own machine moves them; the others are told where they are
## (SharedWorld) and show them as an OtherPlayer.
##
## Keys that are held down can be made to switch on and off instead (InputActions.held).
##
## First or third person ("camera_view"): in third person the camera hangs behind and above,
## doesn't bob with the steps and follows jumps and falls a little late, so they look smooth.
##
## The body is a CharacterRig over the collision capsule; the capsule itself is drawn only in the
## collider view (F3). In first person the camera is where the body's eyes are (the body's head and
## neck fold away for it: HumanBody.set_first_person), so looking down shows the body.

const EYE_HEIGHT := 1.55
const HEIGHT := 1.68              # the collision capsule (CharacterSettings::height); the body is 1.7 m
const CROUCHED_HEIGHT := 0.88     # the same as CharacterSettings::crouched_height
const CROUCHED_EYE := 0.72
const CROUCHED_SPEED := 0.7       # share of the speed left while crouching
const SWIM_LEVEL := 0.2           # radians either way of level the look can be and still swim level
const RADIUS := 0.175            # the same as CharacterSettings::radius: through 0.4 m doorways
const WALK_SPEED := 1.6          # holding the walk key
const RUN_SPEED := 4.5           # the usual pace: a jog
const SPRINT_SPEED := 7.5
const THIRD_PERSON_DISTANCE := 3.6
const THIRD_PERSON_RISE := 0.45   # above the eyes
const WATER_CLEARANCE := 0.3      # m the camera behind stays above the water while the head is out
const THIRD_PERSON_LAG := 6.0     # 1/s: how quickly the camera catches up with jumps and falls
const ZOOM_FOV := 20.0
const ZOOM_STEPS := 5
const WADING := 0.6                # share of the speed left with the shins in water: a sprint is about a jog
const WADING_DEEP := 0.5           # and up to the chest: about as fast as they swim
const HEAD_OUT := 0.14             # m the eyes stay above the water swimming along its surface
const WIND_EFFECT := 0.022        # share of the speed lost or won per m/s of wind from ahead or behind
const MOST_SLOWED := 0.5
const MOST_PUSHED := 0.25
const MOUSE_DEGREES_PER_PIXEL := 0.1
# On the ground the keys don't set the speed at once: the legs speed up, slow down and turn the
# way a person does, so the walk starts, stops and turns with them (CharacterRig steps with it).
const SPEED_UP := 6.0             # m/s^2: a walk in a quarter of a second, a run in three quarters
const SLOW_DOWN := 9.0
const VEER := 7.0                 # rad/s the way they go turns toward the way the keys ask
const LEAP_CLEARS := 0.12         # m over the top of something low they jump over (Climb.low_ahead())
const LEAST_LEAP := 2.5           # m/s they go over it at least, from standing right against it
const JUMP_CROUCH := 0.12         # s the knees bend before a jump leaves the ground
const HELD: Array[StringName] = [&"move_forward", &"sprint", &"crouch", &"zoom"]
## move_state: the way the keys move them, in 16ths of a turn from the look (bits 0-3); keys held
## (bit 4); the pace, 0 walk 1 run 2 sprint (bits 5-6); sliding down a slope (bit 7). One byte,
## all the legs need, here and on other machines (OtherPlayer).
const MOVING := 16
const SLIDING := 128
const PACES: Array[float] = [WALK_SPEED, RUN_SPEED, SPRINT_SPEED]
const CLOTH := Color(0.52, 0.56, 0.64)   # their underwear

@export var physics_world: UnpPhysicsWorld
## Ladders and ledges (world.tscn's Climb): how the body climbs, when it does.
@export var climb: Climb

## Seats of vehicles (world.tscn's Seating). In one, the character is this node in the seat's frame,
## tilted as it is, and yaw and pitch are from the way it faces.
@export var seating: Seating

## Wind where they are (m/s, along the map's x and z), set by the weather each tick.
var wind := Vector2.ZERO
var yaw := 0.0     # radians, around the way up where they are
var pitch := 0.0   # radians, clamped to ±89°
## How the legs go (see MOVING): set every physics tick.
var move_state := 0
## False while something else has the controls (photo mode): the character just stands there.
var active := true
var third_person := false
## While photo mode is on it says whether the character is in the picture; null: the view decides.
var in_picture: Variant = null

@onready var camera: Camera3D = $Camera

var _handle := -1
var _ground_repairs := 0
var _prev_feet := Vector3.ZERO
var _curr_feet := Vector3.ZERO
var _sensitivity := 1.0
var _invert_y := false
var _zoom := CameraZoom.new(75.0, ZOOM_FOV)
var _zoom_steps := 0          # zoomed in with the wheel, ZOOM_STEPS = fully; stays until undone
var _body: MeshInstance3D         # the collision capsule, drawn in the collider view
var _rig: CharacterRig
var _collider_view := false
var _inside := false              # first person: the camera is in the body's head
var _view_eye := Vector3(0.0, EYE_HEIGHT, 0.0)   # first person: where the camera is, in this frame (eased)
var _eye := EYE_HEIGHT            # eases between standing and crouching
var _swim_eye := 0.0              # third person: how much lower than standing the head is, swimming
var _camera_rise := 0.0           # third person: how far the camera lags behind the feet, up or down
var _last_feet := Vector3.ZERO
var _going := Vector3.ZERO        # what the legs give along the ground, eased (as the keys' way below)
var _jump_wait := -1.0            # s since the knees began to bend for a jump; -1: not
## How they move over what they stand on, in their own frame (m/s): what their legs step to, here
## and on other machines (SharedWorld sends it).
var motion := Vector3.ZERO
## The way the keys go, forward or partly forward, in the scene (what Climb climbs); zero for none.
var heading := Vector3.ZERO


func _ready() -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 8   # plain polygons, like the world
	mesh.rings = 1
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
	_rig = CharacterRig.new()
	_rig.name = "Rig"
	add_child(_rig)
	_rig.setup(physics_world, CLOTH)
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
	if is_seated():
		seating.taken_away()
	yaw = look_yaw
	pitch = look_pitch
	_prev_feet = feet
	_curr_feet = feet
	_place_camera(feet)


## The yaw that looks along `look` (in the scene) for one standing at `at`.
func yaw_toward(look: Vector3, at: Vector3) -> float:
	var local := Basis(physics_world.get_upright(at)).inverse() * look
	return atan2(-local.x, -local.z) if Vector2(local.x, local.z).length() > 0.01 else yaw


func feet_position() -> Vector3:
	return _curr_feet


func is_seated() -> bool:
	return seating != null and seating.is_seated()


## Where they look (yaw, pitch) about the way up where they are, in a seat too.
func level_look() -> Vector2:
	if not is_seated():
		return Vector2(yaw, pitch)
	var way := Basis(physics_world.get_upright(_curr_feet)).inverse() * (seating.frame().basis * (Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3.FORWARD))
	return Vector2(atan2(-way.x, -way.z), asin(clampf(way.y, -1.0, 1.0)))


func is_on_ground() -> bool:
	return _handle >= 0 and physics_world.is_character_on_ground(_handle)


## True while the ground is too steep to hold them and they slip down it.
func is_sliding() -> bool:
	return _handle >= 0 and physics_world.is_character_sliding(_handle)


func is_swimming() -> bool:
	return _handle >= 0 and physics_world.is_character_swimming(_handle)


## The body drawn over the character (its feet: footprints, Tracks).
func rig() -> CharacterRig:
	return _rig


## The character in the physics world (UnpPhysicsWorld), -1 before it is first put down.
func character_handle() -> int:
	return _handle


func velocity() -> Vector3:
	return physics_world.get_character_velocity(_handle) if _handle >= 0 else Vector3.ZERO


func look_direction() -> Vector3:
	return -camera.global_basis.z


## Whether the camera sees all of the body, its head too (first person folds the head away).
func is_body_shown() -> bool:
	return (_body.visible or _rig.visible) and not _inside


## In first person the body shows without its head (the camera is in it); photo mode shows or hides
## all of it. Worked out every frame, so no change of view can leave it wrong.
func _show_body() -> void:
	var shown: bool = in_picture != false
	_inside = not third_person and in_picture == null
	_body.visible = shown and _collider_view
	_rig.show_as(shown and not _collider_view, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	_rig.body.set_first_person(_inside)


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
	_choose_fov()


## Each view has a field of view of its own. Asked every frame, so no change of view can leave the
## last one's behind.
func _choose_fov() -> void:
	var wanted := float(Settings.get_value("gameplay", "fov" if not third_person else "fov_vehicle" if is_seated() else "fov_third"))
	if wanted != _zoom.normal_fov:
		_zoom.normal_fov = wanted
		_zoom.apply(camera)


func update_mouse_mode() -> void:
	if DisplayServer.get_name() == "headless" or not active:
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if Game.state == Game.State.IN_GAME else Input.MOUSE_MODE_VISIBLE


## The field of view of the view they have now, without zoom (degrees, vertical).
func normal_fov() -> float:
	return _zoom.normal_fov


## How far a mouse movement turns a camera with this field of view: x = yaw, y = pitch, in
## radians. Slower when zoomed in, so aiming feels the same.
func mouse_turn(motion: InputEventMouseMotion, fov: float) -> Vector2:
	var turn := deg_to_rad(MOUSE_DEGREES_PER_PIXEL) * _sensitivity * minf(1.0, tan(deg_to_rad(fov) * 0.5) / tan(deg_to_rad(_zoom.normal_fov) * 0.5))
	return Vector2(-motion.screen_relative.x, -motion.screen_relative.y * (-1.0 if _invert_y else 1.0)) * turn


func _unhandled_input(event: InputEvent) -> void:
	if _is_controlled():
		InputActions.feed(event, HELD)
		if event.is_action_pressed(&"zoom"):   # the zoom button (or key) ends wheel zoom
			_zoom_steps = 0
		elif InputActions.triggered(event, &"zoom_in"):
			_zoom_steps = mini(_zoom_steps + 1, ZOOM_STEPS)
		elif InputActions.triggered(event, &"zoom_out"):
			_zoom_steps = maxi(_zoom_steps - 1, 0)
	var motion := event as InputEventMouseMotion
	if motion and active and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var turn := mouse_turn(motion, camera.fov)
		yaw = wrapf(yaw + turn.x, -PI, PI)
		pitch = clampf(pitch + turn.y, deg_to_rad(-89.0), deg_to_rad(89.0))


func _is_controlled() -> bool:
	return active and Game.state == Game.State.IN_GAME   # a menu doesn't stop a shared world


func _physics_process(delta: float) -> void:
	if _handle < 0:
		return
	# The world steps after us (higher priority), so this reads the result of the last step.
	_prev_feet = _curr_feet
	_curr_feet = physics_world.get_character_position(_handle)
	var repairs := physics_world.get_character_ground_repairs(_handle)
	if repairs != _ground_repairs:   # should never happen: say so, it was put right
		push_warning("The ground under the character didn't match the world and was rebuilt (%d times so far)." % repairs)
		_ground_repairs = repairs

	var controlled := _is_controlled()
	if not controlled:
		InputActions.let_go(HELD)
	elif Input.is_action_pressed(&"move_back"):
		InputActions.let_go([&"move_forward"])
	controlled = controlled and not is_seated()   # the keys drive (Seating)
	var input := Vector2.ZERO
	if controlled:
		input = Vector2(Input.get_axis(&"move_left", &"move_right"), Input.get_action_strength(&"move_back") - float(InputActions.held(&"move_forward"))).limit_length()
	# Walk wins over Sprint, so that both bound to the same Shift (an older saved binding) still walk.
	# Nobody swims backward: back (or partly back), they paddle, as slowly as with Walk.
	var pace := 0 if controlled and (Input.is_action_pressed(&"walk") or (is_swimming() and input.y > 0.1)) else 2 if controlled and InputActions.held(&"sprint") else 1
	var speed := PACES[pace]
	move_state = (pace << 5) | (SLIDING if is_sliding() else 0)
	if input.length() > 0.1:
		move_state |= MOVING | (roundi(fposmod(atan2(-input.x, -input.y), TAU) / TAU * 16.0) % 16)
	var way := Basis(Vector3.UP, yaw) * Vector3(input.x, 0.0, input.y)
	heading = global_basis * way.normalized() if input.y < -0.1 else Vector3.ZERO
	if is_swimming():
		# Swimming goes the way they look, up or down too: straight down to dive, up to surface.
		# Within SWIM_LEVEL of level it stays level, so looking about at the surface doesn't sink them.
		var slope := signf(pitch) * maxf(absf(pitch) - SWIM_LEVEL, 0.0) * (PI * 0.5) / (PI * 0.5 - SWIM_LEVEL)
		way = Basis(Vector3.UP, yaw) * (Basis(Vector3.RIGHT, slope) * Vector3(input.x, 0.0, input.y))
	var crouch := controlled and InputActions.held(&"crouch")
	if is_crouched():
		speed *= CROUCHED_SPEED
	if is_on_ground() and not is_swimming():
		speed *= wading(physics_world.get_water_level(_curr_feet) - physics_world.get_altitude(_curr_feet))
	if not is_swimming():   # wind holds them back or helps, but never moves them by itself
		speed *= 1.0 + clampf(wind.dot(Vector2(way.x, way.z).normalized()) * WIND_EFFECT, -MOST_SLOWED, MOST_PUSHED)
	var jump_key := controlled and (Input.is_action_pressed(&"jump") or Input.is_action_just_pressed(&"jump"))   # however short
	# On the ground a jump waits a moment while the knees bend; in the water the key swims up at once.
	var jump := false
	if is_swimming():
		jump = jump_key
		_jump_wait = -1.0
	elif _jump_wait >= 0.0:
		_jump_wait += delta
		if _jump_wait >= JUMP_CROUCH:
			jump = true
			_jump_wait = -1.0
			var over := climb.low_ahead() if climb != null else 0.0
			if over > 0.0:
				physics_world.leap_character(_handle, over + LEAP_CLEARS, way.normalized() * maxf(_going.length(), LEAST_LEAP))
	elif jump_key and is_on_ground() and (climb == null or not climb.climb_up()):
		_jump_wait = 0.0
	var wanted := way * speed
	if is_on_ground() and not is_swimming() and not is_sliding():
		_going = _ease_walk(_going, wanted, delta)
	else:
		# Steering in the air or swimming is the physics' own; landing, the legs go on as fast as
		# the body comes down.
		var over_ground := global_basis.inverse() * (velocity() - physics_world.get_character_ground_velocity(_handle))
		_going = Vector3(over_ground.x, 0.0, over_ground.z)
		if is_swimming():
			_going = wanted
	# Along the ground where they stand: the physics turns it to the way up there itself.
	physics_world.set_character_input(_handle, _going if is_on_ground() and not is_sliding() else wanted, jump, jump_key, crouch, crouch, pace == 2)   # (in the water, crouch swims down as jump swims up)
	physics_world.set_character_body_up(_handle, _rig.body_up())


func _process(delta: float) -> void:
	if _handle < 0:
		return
	if _is_controlled() and Input.is_action_just_pressed(&"camera_view"):
		set_third_person(not third_person)
	var held_zoom := _is_controlled() and InputActions.held(&"zoom")
	_choose_fov()
	_zoom.update_to(camera, 1.0 if held_zoom else float(_zoom_steps) / ZOOM_STEPS, delta)
	if not is_seated():   # what they stand on turns them with it
		yaw = wrapf(yaw + physics_world.get_character_ground_turn(_handle) * delta, -PI, PI)
	_show_body()
	var crouched := is_crouched()
	_eye = move_toward(_eye, CROUCHED_EYE if crouched else EYE_HEIGHT, delta * 4.0)
	_body.scale.y = _eye / EYE_HEIGHT
	_body.position.y = HEIGHT * 0.5 * _body.scale.y
	var feet := _prev_feet.lerp(_curr_feet, Engine.get_physics_interpolation_fraction())
	# Third person: the camera keeps some of its height when the feet go up or down quickly.
	var up := physics_world.get_upright(feet).y
	_camera_rise -= (feet - _last_feet).dot(up) if _last_feet.distance_to(feet) < 5.0 else 0.0
	_camera_rise = clampf(_camera_rise * exp(-delta * THIRD_PERSON_LAG), -0.8, 0.8)
	_last_feet = feet
	# First person: the camera goes with the body's eyes (as it was posed last frame, a little eased).
	var eyes := _rig.eyes()
	if is_swimming():
		# Along the surface they hold their head up, so the view doesn't dip in and out of the water.
		var level := physics_world.get_water_level(feet) - physics_world.get_altitude(feet)
		var at_surface := 1.0 - smoothstep(0.3, 0.55, level - eyes.y)
		eyes.y = maxf(eyes.y, lerpf(eyes.y, level + HEAD_OUT, at_surface))
	_swim_eye = move_toward(_swim_eye, minf(eyes.y - _eye, 0.0) if is_swimming() else 0.0, delta * 2.0)
	_view_eye = _view_eye.lerp(eyes, 1.0 - exp(-25.0 * delta)) if _view_eye.distance_to(eyes) < 1.0 else eyes
	_place_camera(feet)
	# Its legs step as fast as it moves over what it stands on: a moving deck doesn't count.
	var over_ground := velocity() - physics_world.get_character_ground_velocity(_handle)
	_rig.jump_crouch = clampf(_jump_wait / JUMP_CROUCH, 0.0, 1.0) if _jump_wait >= 0.0 else 0.0
	motion = global_basis.inverse() * over_ground
	_rig.held_back = physics_world.get_character_held_back(_handle)
	_rig.cramped = physics_world.is_character_cramped(_handle)
	if climb != null:
		climb.pose(_rig)
	if seating != null:
		seating.pose(_rig)
	_rig.animate(delta, motion, is_on_ground(), crouched, is_swimming(), yaw, pitch, move_state)


## The knees are bending for a jump (the moment before it leaves the ground).
func is_preparing_jump() -> bool:
	return _jump_wait >= 0.0


## Share of their speed left in water that stands this high above their feet (m).
static func wading(deep: float) -> float:
	return lerpf(lerpf(1.0, WADING, smoothstep(0.06, 0.3, deep)), WADING_DEEP, smoothstep(0.5, 1.0, deep))


## The velocity the legs give, eased toward what the keys ask: it speeds up and slows down over a
## moment, and turns at most VEER radians a second (slowing down first to go back the other way).
static func _ease_walk(going: Vector3, wanted: Vector3, delta: float) -> Vector3:
	var speed := going.length()
	var target := wanted.length()
	if speed < 0.3 or target < 0.01:   # from standing, or stopping: straight toward it
		return going.move_toward(wanted, (SPEED_UP if target > speed else SLOW_DOWN) * delta)
	var way := going / speed
	var to := wanted / target
	if way.dot(to) < -0.2:
		return going.move_toward(Vector3.ZERO, SLOW_DOWN * delta)
	var angle := way.angle_to(to)
	way = to if angle < 0.001 else way.slerp(to, minf(1.0, VEER * delta / angle)).normalized()
	return way * move_toward(speed, target, (SPEED_UP if target > speed else SLOW_DOWN) * delta)


func is_crouched() -> bool:
	return _handle >= 0 and physics_world.is_character_crouched(_handle)


## Where the character's eyes are: what it aims from, in first and third person.
func eye_position() -> Vector3:
	return global_transform * (_first_person_eye() if not third_person else Vector3(0.0, _eye, 0.0))


# The first-person camera, in this frame: at the body's eyes, but not in a wall the head leans
# toward, nor up in something low overhead (crouched, the body's head is above the capsule).
func _first_person_eye() -> Vector3:
	if physics_world == null:
		return _view_eye
	var eye := _view_eye
	var top := (CROUCHED_HEIGHT if is_crouched() else HEIGHT) - 0.1
	if eye.y > top:
		var low := Vector3(eye.x, top, eye.z)
		eye = low + Vector3.UP * _room(low, Vector3.UP, eye.y - top)
	var middle := Vector3(0.0, eye.y, 0.0)
	var out := Vector3(eye.x, 0.0, eye.z)
	if out.length() > 0.001:
		eye = middle + out.normalized() * _room(middle, out.normalized(), out.length())
	return eye


# How far it is clear from `from` along `way` (this frame), up to `most`, keeping 0.1 m off.
func _room(from: Vector3, way: Vector3, most: float) -> float:
	var start := global_transform * from
	var hit := physics_world.raycast(start, global_transform * (from + way * (most + 0.1)), -1)
	return most if not hit.get("hit", false) else clampf(start.distance_to(hit.position) - 0.1, 0.0, most)


func set_third_person(on: bool) -> void:
	third_person = on
	_camera_rise = 0.0


## The collider view (F3): the body is drawn as its collision cylinder in a flat colour.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	if on:
		var flat := ShaderMaterial.new()
		flat.shader = preload("res://assets/shaders/collider.gdshader")
		flat.set_shader_parameter(&"color", Color(0.95, 0.55, 0.2))
		_body.material_override = flat
	else:
		_body.material_override = MaterialLibrary.get_material(&"player")


func _place_camera(feet: Vector3) -> void:
	if is_seated():
		global_transform = seating.frame()
		camera.rotation = Vector3(pitch, yaw, 0.0)
		if third_person:   # behind the vehicle, level
			camera.global_transform = seating.camera_behind(yaw, pitch)
		else:
			camera.position = _first_person_eye()
		return
	global_transform = Transform3D(physics_world.get_upright(feet), feet)
	camera.rotation = Vector3(pitch, yaw, 0.0)
	if not third_person:
		camera.position = _first_person_eye()
		return
	# Behind and above the head, pulled in where the ground or something solid is in the way.
	var eye := Vector3(0.0, _eye + _swim_eye + THIRD_PERSON_RISE + _camera_rise, 0.0)
	var back := camera.basis.z * THIRD_PERSON_DISTANCE
	var from := global_transform * eye
	var to := global_transform * (eye + back)
	var hit := physics_world.raycast(from, to, -1)
	var reach := 1.0
	if hit.get("hit", false):
		reach = clampf((from.distance_to(hit.position) - 0.3) / THIRD_PERSON_DISTANCE, 0.1, 1.0)
	var at := global_transform * (eye + back * reach)
	var above := physics_world.get_height_above_ground(at)
	if above < 0.3:   # never under the ground
		at += global_transform.basis.y * (0.3 - above)
	# Nor under the water while the head is out of it: swimming and looking up would put the camera
	# right at the surface, and the slightest turn would take it in and out of the water.
	var level := physics_world.get_water_level(at)
	var height := physics_world.get_altitude(at)
	if height < level + WATER_CLEARANCE and physics_world.get_altitude(global_transform * Vector3(0.0, _eye, 0.0)) > level:
		at += global_transform.basis.y * (level + WATER_CLEARANCE - height)
	camera.global_position = at
