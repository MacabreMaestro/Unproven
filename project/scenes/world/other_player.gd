class_name OtherPlayer
extends Node3D
## Another player, as this machine shows them: a body that follows what their machine says, a little
## late so that it moves smoothly. Their name over them is drawn by NameTags. Their own machine moves
## them and checks what they bump into; here nothing is pushed by them and they push nothing.
## Their body is a CharacterRig, its underwear in their colour; its legs step as their keys move
## them (their move state, one byte), so on a moving deck they only walk when they walk.

const DELAY := 0.14        # seconds behind what was received last
const KEPT := 12           # positions remembered
const JUMP := 12.0         # metres between two positions: they were moved, not walking
const SHOWN_WITHIN := 4000.0

var member := 0
## Their feet in the scene, every frame.
var feet := Vector3.ZERO
var on_ground := false
var swimming := false
## Where they are in the world: [x, altitude, z].
var place := PackedFloat64Array()
var yaw := 0.0
var pitch := 0.0
## Their name (NameTags).
var title := ""
## They are typing in Local chat; they are talking (voice).
var typing := false
var talking := false

var _physics: UnpPhysicsWorld
var _states: Array[Dictionary] = []   # oldest first: at (s), place, yaw, pitch, crouched, ground, swimming
var _rig: CharacterRig
var _squat := 1.0


func setup(physics_world: UnpPhysicsWorld, who: int) -> void:
	_physics = physics_world
	member = who
	var color := Net.color_of(who)
	_rig = CharacterRig.new()
	add_child(_rig)
	_rig.setup(physics_world, color)
	visible = false


func set_title(text: String) -> void:
	title = text


## Their body (its feet: footprints, Tracks).
func rig() -> CharacterRig:
	return _rig


## Just over their head, in the scene.
func head_position() -> Vector3:
	return global_position + global_basis.y * (Player.HEIGHT * _squat + 0.3)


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
	typing = b.get("typing", false)
	var camera := get_viewport().get_camera_3d()
	visible = camera != null and feet.distance_to(camera.global_position) < SHOWN_WITHIN
	if not visible:
		return
	global_transform = frame   # the body turns after their look itself (CharacterRig)
	_squat = move_toward(_squat, Player.CROUCHED_HEIGHT / Player.HEIGHT if b.crouched else 1.0, delta * 3.0)
	_rig.animate(delta, Vector3.INF, on_ground, bool(b.crouched), swimming, yaw, pitch, int(b.get("move", 0)))
