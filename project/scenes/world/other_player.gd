class_name OtherPlayer
extends Node3D
## Another player, as this machine shows them: a body that follows what their machine says, a little
## late so that it moves smoothly, and their name above it. Their own machine moves them and checks
## what they bump into; here nothing is pushed by them and they push nothing.

const DELAY := 0.14        # seconds behind what was received last
const KEPT := 12           # positions remembered
const JUMP := 12.0         # metres between two positions: they were moved, not walking
const SHOWN_WITHIN := 4000.0
const NAME_WITHIN := 120.0

var member := 0
## Their feet in the scene, every frame.
var feet := Vector3.ZERO
var on_ground := false
var swimming := false
## Where they are in the world: [x, altitude, z].
var place := PackedFloat64Array()
var yaw := 0.0
var pitch := 0.0

var _physics: UnpPhysicsWorld
var _states: Array[Dictionary] = []   # oldest first: at (s), place, yaw, pitch, crouched, ground, swimming
var _body: MeshInstance3D
var _face: MeshInstance3D
var _label: Label3D
var _squat := 1.0


func setup(physics_world: UnpPhysicsWorld, who: int) -> void:
	_physics = physics_world
	member = who
	var color := Color.from_hsv(fposmod(who * 0.381966, 1.0), 0.55, 0.85)
	var look := StandardMaterial3D.new()
	look.albedo_color = color
	look.roughness = 0.8
	var body := CylinderMesh.new()
	body.radial_segments = 8   # plain polygons, like the world
	body.rings = 1
	body.top_radius = Player.RADIUS
	body.bottom_radius = Player.RADIUS
	body.height = Player.HEIGHT
	_body = MeshInstance3D.new()
	_body.mesh = body
	_body.material_override = look
	add_child(_body)
	# A visor, so you can see where they look.
	var visor := BoxMesh.new()
	visor.size = Vector3(0.42, 0.16, 0.2)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.06, 0.07, 0.09)
	dark.roughness = 0.25
	_face = MeshInstance3D.new()
	_face.mesh = visor
	_face.material_override = dark
	add_child(_face)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.pixel_size = 0.0035
	_label.font_size = 64
	_label.outline_size = 16
	_label.render_priority = 101           # over the clouds
	_label.outline_render_priority = 100
	_label.position.y = Player.HEIGHT + 0.35
	_label.visibility_range_end = NAME_WITHIN
	add_child(_label)
	visible = false


func set_title(text: String) -> void:
	_label.text = text


func is_known() -> bool:
	return not _states.is_empty()


## What their machine said last.
func take(state: Dictionary) -> void:
	state["at"] = Time.get_ticks_msec() / 1000.0
	if not _states.is_empty():
		var last: PackedFloat64Array = _states[-1].place
		if Vector3(state.place[0] - last[0], state.place[1] - last[1], state.place[2] - last[2]).length() > JUMP:
			_states.clear()
	_states.append(state)
	if _states.size() > KEPT:
		_states.pop_front()
	place = state.place


func _process(delta: float) -> void:
	if _states.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0 - DELAY
	while _states.size() > 2 and _states[1].at <= now:
		_states.pop_front()
	var a := _states[0]
	var b := _states[mini(1, _states.size() - 1)]
	var t := clampf((now - float(a.at)) / maxf(float(b.at) - float(a.at), 0.001), 0.0, 1.0)
	var p: PackedFloat64Array = a.place
	var q: PackedFloat64Array = b.place
	var frame := _physics.frame_at(lerpf(p[0], q[0], t), lerpf(p[1], q[1], t), lerpf(p[2], q[2], t))
	feet = frame.origin
	yaw = lerp_angle(a.yaw, b.yaw, t)
	pitch = lerpf(a.pitch, b.pitch, t)
	on_ground = b.ground
	swimming = b.swimming
	var camera := get_viewport().get_camera_3d()
	visible = camera != null and feet.distance_to(camera.global_position) < SHOWN_WITHIN
	if not visible:
		return
	global_transform = frame * Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO)
	_squat = move_toward(_squat, Player.CROUCHED_HEIGHT / Player.HEIGHT if b.crouched else 1.0, delta * 3.0)
	_body.scale.y = _squat
	_body.position.y = Player.HEIGHT * 0.5 * _squat
	_face.transform = Transform3D(Basis(Vector3.RIGHT, pitch * 0.6), Vector3(0.0, Player.EYE_HEIGHT * _squat, -Player.RADIUS * 0.85))
	_label.position.y = Player.HEIGHT * _squat + 0.35
