class_name CharacterRig
extends Node3D
## A person's body, drawn over the character's collision capsule (Player, OtherPlayer): plain
## boxes on a skeleton worked out every frame. Nothing is animated by hand:
## - the legs step by how fast the character moves over what it stands on, so on a moving deck
##   they only step as fast as the character walks on it. Each foot is put on the ground below it
##   by a ray, at most as far up or down as the character climbs without jumping
##   (CharacterSettings::step_height): feet land on stairs and rocks;
## - the legs bend at the knee by two-bone IK; the hips go down to let a foot reach a lower step;
## - crouching, swimming and being in the air are poses the body moves into and out of at a set
##   rate, and the gait follows the speed smoothly, so nothing snaps;
## - the arms swing against the legs, and stroke while swimming.
## The parent's basis is the way up where the character stands; the body turns toward `facing`
## (radians about it) at a set rate.

const STEP_HEIGHT := 0.45        # CharacterSettings::step_height
const ANKLE := 0.08              # above the sole
const SHIN := 0.44
const THIGH := 0.44
const HIP_WIDTH := 0.09          # from the middle to each hip
const PELVIS := 0.93             # the hips above the feet, standing
const CROUCHED_PELVIS := 0.58
const CROUCHED_LEAN := 0.8       # radians forward
const WAIST := 0.2               # from the hips up to the waist
const CHEST := 0.34              # from the waist up to the neck
const SHOULDER_WIDTH := 0.165
const UPPER_ARM := 0.29
const FOREARM := 0.25
const POSE_RATE := 3.0           # 1/s: a pose (crouched, swimming, in the air) is reached in 1/3 s
const SWIM_RATE := 2.0
const TURN_RATE := 9.0           # rad/s
const SWIM_PIVOT := 1.2          # m above the feet: the body turns about here to lie in the water
const RAY_WITHIN := 60.0         # m from the camera: feet on what is below them; further, on the flat

enum { PELVIS_J, WAIST_J, NECK_J, HEAD_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R,
	SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R, FRONT, UP, FOOT_L, FOOT_R, HEAD_UP, JOINTS }

var _physics: UnpPhysicsWorld
var _parts := {}
var _yaw := 0.0
var _speed := 0.0                # smoothed, along the ground
var _way := Vector3.FORWARD      # the last way it went, in the body's frame
var _phase := 0.0                # of the gait, in cycles
var _ground := PackedFloat32Array([0.0, 0.0])   # under each foot, relative to the feet
var _crouch := 0.0
var _swim := 0.0
var _air := 0.0
var _kick := 0.0
var _stroke := 0.0
var _shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
var _turned := false


## `shirt`: the colour of their clothes.
func setup(physics: UnpPhysicsWorld, shirt: Material) -> void:
	_physics = physics
	var trousers := _flat(Color(0.18, 0.2, 0.26))
	var skin := _flat(Color(0.82, 0.62, 0.48))
	var boots := _flat(Color(0.16, 0.12, 0.1))
	for side: String in ["l", "r"]:
		_part("thigh_" + side, Vector3(0.13, THIGH, 0.14), trousers)
		_part("shin_" + side, Vector3(0.11, SHIN, 0.12), trousers)
		_part("foot_" + side, Vector3(0.1, 0.075, 0.25), boots)
		_part("upper_arm_" + side, Vector3(0.085, UPPER_ARM, 0.09), shirt)
		_part("forearm_" + side, Vector3(0.07, FOREARM, 0.075), skin)
		_part("hand_" + side, Vector3(0.06, 0.09, 0.08), skin)
	_part("hips", Vector3(0.27, WAIST + 0.06, 0.17), trousers)
	_part("chest", Vector3(0.3, CHEST, 0.19), shirt)
	_part("neck", Vector3(0.08, 0.08, 0.08), skin)
	var head := _part("head", Vector3(0.2, 0.245, 0.22), skin)
	var visor := MeshInstance3D.new()   # the eyes: where they look
	var band := BoxMesh.new()
	band.size = Vector3(0.21, 0.06, 0.03)
	visor.mesh = band
	visor.material_override = _flat(Color(0.07, 0.08, 0.1))
	visor.position = Vector3(0.0, 0.015, -0.105)
	visor.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	head.add_child(visor)
	_parts[&"visor"] = visor


## Shown or not; with its shadow only (first person) or all of it.
func show_as(shown: bool, shadow: GeometryInstance3D.ShadowCastingSetting) -> void:
	visible = shown
	if shadow == _shadow:
		return
	_shadow = shadow
	for part: MeshInstance3D in _parts.values():
		part.cast_shadow = shadow


func is_fully_shown() -> bool:
	return visible and _shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON


## Once a frame. `motion`: velocity over what they stand on, in the parent's frame (m/s).
func animate(delta: float, motion: Vector3, on_ground: bool, crouched: bool, swimming: bool, facing: float, look_pitch: float) -> void:
	if not visible or delta <= 0.0:
		return
	if not _turned:   # the first time: as it is, not turning or easing into it
		_yaw = facing
		_crouch = 1.0 if crouched else 0.0
		_swim = 1.0 if swimming else 0.0
		_turned = true
	_yaw += clampf(wrapf(facing - _yaw, -PI, PI), -TURN_RATE * delta, TURN_RATE * delta)
	_yaw = wrapf(_yaw, -PI, PI)
	basis = Basis(Vector3.UP, _yaw)
	var move := basis.inverse() * motion
	var flat := Vector3(move.x, 0.0, move.z)
	_speed = move_toward(_speed, flat.length(), 14.0 * delta)
	if flat.length() > 0.2:
		_way = flat.normalized()
	_crouch = move_toward(_crouch, 1.0 if crouched and not swimming else 0.0, POSE_RATE * delta)
	_swim = move_toward(_swim, 1.0 if swimming else 0.0, SWIM_RATE * delta)
	_air = move_toward(_air, 1.0 if not on_ground and not swimming else 0.0, POSE_RATE * 1.5 * delta)

	var land := _on_land(delta, move.y, look_pitch)
	var joints := land
	if _swim > 0.001:
		var water := _in_water(delta, flat.length(), look_pitch)
		joints = PackedVector3Array()
		joints.resize(JOINTS)
		for i in JOINTS:
			joints[i] = land[i].lerp(water[i], _swim)
	_pose(joints)


# ------------------------------------------------------------------ on land

func _on_land(delta: float, rising: float, look_pitch: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var moving := smoothstep(0.15, 1.0, _speed) * (1.0 - _air)
	var running := smoothstep(2.5, 6.0, _speed) * (1.0 - _crouch * 0.6)
	var stance := lerpf(0.6, 0.28, running)            # share of a cycle each foot is on the ground
	var steps := clampf(1.8 + 0.45 * _speed, 1.8, 4.4)  # per second
	var cycle := 2.0 * _speed / steps                   # metres per cycle (two steps)
	var reach := minf(stance * cycle * 0.5, 0.5)        # how far a foot goes ahead and behind
	_phase = fposmod(_phase + delta * steps * 0.5 * (1.0 - _air), 1.0)
	var lift := lerpf(0.1, 0.26, running) * (1.0 - 0.4 * _crouch)

	var lean := 0.04 + 0.14 * running * moving
	lean = lerpf(lean, CROUCHED_LEAN, _crouch)
	var chest_lean := lean + 0.1 * _crouch
	var bob := moving * lerpf(0.022, -0.03, running) * cos(TAU * 2.0 * (_phase - stance * 0.5)) * (1.0 - 0.5 * _crouch)

	# The feet: on the ground below them, stepping along the way it goes.
	var ankles: Array[Vector3] = []
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var p := fposmod(_phase + 0.5 * i, 1.0)
		var along := 0.0
		var up := 0.0
		if p < stance:
			along = lerpf(reach, -reach, p / stance)
		else:
			var t := (p - stance) / (1.0 - stance)
			along = lerpf(-reach, reach, smoothstep(0.0, 1.0, t))
			up = sin(PI * t) * lift
		var at := Vector3(side * lerpf(HIP_WIDTH, 0.07, running), 0.0, 0.0) + _way * along * moving
		_ground[i] = move_toward(_ground[i], _ground_below(at) if _air < 0.99 else 0.0, 6.0 * delta)
		ankles.append(at + Vector3(0.0, ANKLE + _ground[i] + up * moving, 0.0))
	var pelvis_height := lerpf(PELVIS - 0.05 * running, CROUCHED_PELVIS, _crouch) + bob
	pelvis_height += clampf(minf(_ground[0], _ground[1]), -STEP_HEIGHT, 0.0) * (1.0 - _air)
	var pelvis := Vector3(0.0, pelvis_height, 0.12 * _crouch)
	var spine := Vector3(0.0, cos(lean), -sin(lean))
	var upper := Vector3(0.0, cos(chest_lean), -sin(chest_lean))
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + spine * WAIST
	j[NECK_J] = j[WAIST_J] + upper * CHEST
	var head_turn := clampf(look_pitch + chest_lean, -0.8, 0.8) - chest_lean
	j[HEAD_UP] = Basis(Vector3.RIGHT, head_turn) * Vector3.UP
	j[HEAD_J] = j[NECK_J] + j[HEAD_UP] * 0.15
	j[FRONT] = Vector3.FORWARD
	j[UP] = Vector3.UP

	# In the air the legs come up a little, one ahead of the other.
	var falling := clampf(-rising / 12.0, 0.0, 1.0)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var hip := pelvis + Vector3(side * HIP_WIDTH, 0.0, 0.0)
		var tucked := hip + Vector3(side * 0.03, -lerpf(0.68, 0.84, falling), side * lerpf(0.12, 0.04, falling))
		var ankle := ankles[i].lerp(tucked, _air)
		var knee := _knee(hip, ankle, Vector3(side * 0.15, 0.0, -1.0))
		var at := 0 if i == 0 else 3
		j[HIP_L + at] = hip
		j[KNEE_L + at] = knee
		j[ANKLE_L + at] = hip + (ankle - hip).limit_length(THIGH + SHIN - 0.001)
		j[FOOT_L + i] = Vector3.FORWARD.lerp(Vector3(0.0, -0.5, -0.85), _air * 0.6)

	# The arms swing against the legs, more and more bent the faster it goes.
	var chest := Basis(Vector3.RIGHT, -chest_lean)
	var swing := moving * lerpf(0.3, 0.75, running) * (0.35 + 0.65 * absf(_way.z))
	var bend := lerpf(0.3 + 1.0 * running + 0.6 * _crouch, 0.4, _air)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + chest * Vector3(side * SHOULDER_WIDTH, -0.05, 0.0)
		var angle := side * swing * cos(TAU * _phase) + 0.45 * _crouch
		var out := 0.12
		angle = lerpf(angle, 0.3 + 0.5 * falling, _air)
		out = lerpf(out, 0.5 + 0.6 * falling, _air)
		var elbow := shoulder + chest * _arm(side, out, angle) * UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + chest * _arm(side, out * 0.5, angle + bend) * FOREARM
	return j


## The ground below a place in the body's frame, as a height relative to the feet.
func _ground_below(at: Vector3) -> float:
	var camera := get_viewport().get_camera_3d()
	if _physics == null or camera == null or camera.global_position.distance_to(global_position) > RAY_WITHIN:
		return 0.0
	var from := global_transform * Vector3(at.x, STEP_HEIGHT + 0.3, at.z)
	var to := global_transform * Vector3(at.x, -STEP_HEIGHT - 0.1, at.z)
	var hit := _physics.raycast(from, to, -1)
	if not hit.get("hit", false):
		return 0.0
	return clampf((global_transform.affine_inverse() * (hit.position as Vector3)).y, -STEP_HEIGHT, STEP_HEIGHT)


# ------------------------------------------------------------------ in the water

## Treading water when still; lying in it and swimming crawl when moving, along the look.
func _in_water(delta: float, speed: float, look_pitch: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var swimming := smoothstep(0.3, 1.5, speed)
	_kick = fposmod(_kick + delta * lerpf(1.0, 2.4, swimming), 1.0)
	_stroke = fposmod(_stroke + delta * lerpf(0.45, 0.8, swimming), 1.0)
	var lying := clampf(PI * 0.5 - 0.15 - look_pitch * 0.8, 0.9, 2.2)
	var turn := Basis(Vector3.RIGHT, -lerpf(0.25, lying, swimming))
	var pivot := Vector3(0.0, SWIM_PIVOT, 0.0)
	var pelvis := Vector3(0.0, PELVIS, 0.0)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + Vector3.UP * WAIST
	j[NECK_J] = j[WAIST_J] + Vector3.UP * CHEST
	j[HEAD_UP] = Basis(Vector3.RIGHT, clampf(lerpf(0.25, lying, swimming) * 0.6, 0.0, 0.9)) * Vector3.UP
	j[HEAD_J] = j[NECK_J] + j[HEAD_UP] * 0.15
	j[FRONT] = Vector3.FORWARD
	j[UP] = Vector3.UP
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var k := TAU * (_kick + 0.5 * i)
		var hip := pelvis + Vector3(side * HIP_WIDTH, 0.0, 0.0)
		var kicking := Vector3(0.0, -0.86, 0.16 * sin(k))
		var treading := Vector3(side * 0.05, -0.68 + 0.08 * cos(k), -0.1 + 0.15 * sin(k))
		var ankle := hip + treading.lerp(kicking, swimming)
		var at := 0 if i == 0 else 3
		j[HIP_L + at] = hip
		j[KNEE_L + at] = _knee(hip, ankle, Vector3(side * 0.15, 0.0, -1.0))
		j[ANKLE_L + at] = ankle
		j[FOOT_L + i] = Vector3(0.0, -0.6, -0.8).lerp(Vector3(0.0, -1.0, 0.25), swimming).normalized()
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + Vector3(side * SHOULDER_WIDTH, -0.05, 0.0)
		# Crawl: over the head, down under the body, back by the hips, and over the water again.
		var round := TAU * (_stroke + 0.5 * i)
		var crawl_elbow := _arm_round(side, 0.15, round)
		var crawl_wrist := _arm_round(side, 0.08, round + 0.75 - 0.45 * sin(round))
		# Treading: out to the sides, sweeping to and fro.
		var sweep := 0.35 * sin(TAU * _stroke * 1.5 + i * PI)
		var tread_elbow := Vector3(side * 0.75, -0.45, -0.45 + sweep).normalized()
		var tread_wrist := Vector3(side * 0.55, -0.25, -0.8 - sweep).normalized()
		var elbow := shoulder + tread_elbow.lerp(crawl_elbow, swimming).normalized() * UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + tread_wrist.lerp(crawl_wrist, swimming).normalized() * FOREARM
	# The whole body turns about the chest to lie in the water.
	for i: int in [PELVIS_J, WAIST_J, NECK_J, HEAD_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R, SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R]:
		j[i] = pivot + turn * (j[i] - pivot)
	for i: int in [FRONT, UP, FOOT_L, FOOT_R, HEAD_UP]:
		j[i] = turn * j[i]
	return j


# ------------------------------------------------------------------ the body

## The knee, for a hip and an ankle (out of reach: as far as the leg goes), bending toward `pole`.
func _knee(hip: Vector3, ankle: Vector3, pole: Vector3) -> Vector3:
	var to := ankle - hip
	var way := to.normalized() if to.length_squared() > 1e-8 else Vector3.DOWN
	var d := clampf(to.length(), 0.05, THIGH + SHIN - 0.001)
	var cosine := clampf((THIGH * THIGH + d * d - SHIN * SHIN) / (2.0 * THIGH * d), -1.0, 1.0)
	var bend := pole - way * pole.dot(way)
	bend = bend.normalized() if bend.length_squared() > 1e-8 else Vector3.FORWARD
	return hip + way * THIGH * cosine + bend * THIGH * sqrt(1.0 - cosine * cosine)


## The way an arm points: `angle` forward from hanging down, `out` to its side.
func _arm(side: float, out: float, angle: float) -> Vector3:
	return Vector3(side * out, -cos(angle), -sin(angle)).normalized()


## The same for a crawl stroke, round from straight over the head (0).
func _arm_round(side: float, out: float, angle: float) -> Vector3:
	return Vector3(side * out, cos(angle), -sin(angle)).normalized()


func _pose(j: PackedVector3Array) -> void:
	var front := j[FRONT]
	var up := j[UP]
	_bone(&"hips", j[PELVIS_J] - (j[WAIST_J] - j[PELVIS_J]).normalized() * 0.06, j[WAIST_J], front)
	_bone(&"chest", j[WAIST_J], j[NECK_J], front)
	var head_up := j[HEAD_UP].normalized()
	_bone(&"neck", j[NECK_J], j[NECK_J] + head_up * 0.08, front)
	var head_front := (front - head_up * front.dot(head_up)).normalized()
	_parts[&"head"].transform = Transform3D(Basis.looking_at(head_front, head_up), j[HEAD_J])
	for i in 2:
		var side := "l" if i == 0 else "r"
		var at := 0 if i == 0 else 3
		_bone(StringName("thigh_" + side), j[HIP_L + at], j[KNEE_L + at], front)
		_bone(StringName("shin_" + side), j[KNEE_L + at], j[ANKLE_L + at], front)
		var toe := j[FOOT_L + i].normalized()
		var sole := (j[KNEE_L + at] - j[ANKLE_L + at]).normalized()
		var foot_up := (sole - toe * sole.dot(toe)).normalized() if absf(sole.dot(toe)) < 0.98 else up
		_parts[StringName("foot_" + side)].transform = Transform3D(Basis.looking_at(toe, foot_up), j[ANKLE_L + at] + toe * 0.06 - foot_up * 0.045)
		_bone(StringName("upper_arm_" + side), j[SHOULDER_L + at], j[ELBOW_L + at], front)
		_bone(StringName("forearm_" + side), j[ELBOW_L + at], j[WRIST_L + at], front)
		var hand_way := (j[WRIST_L + at] - j[ELBOW_L + at]).normalized()
		_bone(StringName("hand_" + side), j[WRIST_L + at], j[WRIST_L + at] + hand_way * 0.09, front)


## Puts a part (a box along its y) from one joint to the next, its face toward `front`.
func _bone(name: StringName, from: Vector3, to: Vector3, front: Vector3) -> void:
	var along := to - from
	var y := along.normalized() if along.length_squared() > 1e-8 else Vector3.UP
	var x := y.cross(front)
	if x.length_squared() < 1e-6:
		x = y.cross(Vector3.UP if absf(y.y) < 0.9 else Vector3.RIGHT)
	x = x.normalized()
	_parts[name].transform = Transform3D(Basis(x, y, x.cross(y)), (from + to) * 0.5)


func _part(name: String, size: Vector3, material: Material) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	var part := MeshInstance3D.new()
	part.name = name
	part.mesh = box
	part.material_override = material
	part.gi_mode = GeometryInstance3D.GI_MODE_DISABLED   # or its colours would light the ground, even unseen
	add_child(part)
	_parts[StringName(name)] = part
	return part


func _flat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.75
	return m
