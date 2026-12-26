class_name HumanBody
extends Node3D
## A person 1.7 m tall, made in code: one closed mesh (no seams: limbs, neck, fingers and palm grow
## out of each other), skinned to a skeleton of 39 bones (spine, head, legs and feet, arms, hands
## and two bones for each finger and the thumb), shaded smooth. Wearing only underwear.
##
## The shape is smooth shapes melted together (shape(), UnpBodyShape), built once into a mesh every
## body shares; its rest pose stands with the arms a little out and the fingers apart, so that
## nothing that has to move apart is grown together. CharacterRig works out where the joints go each
## frame and calls pose(); the skeleton bends the mesh, each point following the bones of the shapes
## nearest it, so knees, elbows and the waist bend smoothly.
##
## Frames: x to the right, y up, -z forward. A bone's y runs along it.

const ANKLE := 0.07              # above the sole
const SHIN := 0.405
const THIGH := 0.405
const HIP_WIDTH := 0.085
const HIP_DROP := 0.02           # the hip joints, below the pelvis bone's root
const STANDING_PELVIS := ANKLE + SHIN + THIGH + HIP_DROP   # legs straight
const PELVIS_LENGTH := 0.16      # up to the waist
const SPINE_SHARE := 0.35        # of the way from the waist to the neck: the spine, then the chest
const CHEST_LENGTH := 0.37       # waist to neck
const NECK := 0.09
const SHOULDER_WIDTH := 0.165
const SHOULDER_DROP := 0.055     # below the neck's root
const UPPER_ARM := 0.28
const FOREARM := 0.25
const HAND := 0.085              # wrist to knuckles
const ARMS_OUT := 0.45           # radians from hanging straight down, at rest (clear of the body)

const SKIN := Color(0.74, 0.53, 0.38)
const BODY_SHADER := preload("res://assets/shaders/body.gdshader")
const CELL := 0.003              # metres: the grid the shape is sampled on
const TRIANGLES := 9000          # the mesh is simplified to about this many

enum { PELVIS, SPINE, CHEST, NECK_B, HEAD, THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R,
	CLAVICLE_L, UPPER_ARM_L, FOREARM_L, HAND_L, FINGERS_L,
	CLAVICLE_R = FINGERS_L + 10, UPPER_ARM_R, FOREARM_R, HAND_R, FINGERS_R, BONES = FINGERS_R + 10 }

const _FINGER_NAMES: Array[String] = ["thumb", "index", "middle", "ring", "little"]
const _FINGER_LENGTH: Array[float] = [0.058, 0.074, 0.081, 0.076, 0.061]
const _FINGER_ACROSS: Array[float] = [0.0, 0.026, 0.009, -0.009, -0.025]   # across the palm, toward the thumb
const _FINGER_THICK: Array[float] = [0.0105, 0.0088, 0.0092, 0.0086, 0.0076]
const _FINGER_SPREAD: Array[float] = [0.0, 0.13, 0.04, -0.06, -0.17]   # radians apart at rest; closed by pose()

static var _shared: ArrayMesh

var skeleton: Skeleton3D
var _mesh: MeshInstance3D
var _parent := PackedInt32Array()
var _rest := []                  # global rest transforms (Transform3D), by bone
var _local_rest := []            # rest relative to the parent
var _global := []                # this frame's


## `cloth`: the colour of their underwear.
func setup(cloth: Color) -> void:
	skeleton = Skeleton3D.new()
	skeleton.name = "Skeleton"
	add_child(skeleton)
	_make_skeleton()
	_make_mesh(cloth)


func set_shadow(mode: GeometryInstance3D.ShadowCastingSetting) -> void:
	_mesh.cast_shadow = mode


# ------------------------------------------------------------------ the skeleton

func _make_skeleton() -> void:
	_rest = _rest_pose()
	_parent = _parents()
	var names := _names()
	_local_rest.resize(BONES)
	_global.resize(BONES)
	for b in BONES:
		var rest: Transform3D = _rest[b]
		_local_rest[b] = rest if _parent[b] < 0 else (_rest[_parent[b]] as Transform3D).affine_inverse() * rest
		_global[b] = rest
		skeleton.add_bone(names[b])
	for b in BONES:
		if _parent[b] >= 0:
			skeleton.set_bone_parent(b, _parent[b])
		skeleton.set_bone_rest(b, _local_rest[b])
	skeleton.reset_bone_poses()


## Where every bone is at rest, in the body's frame (feet at the origin).
static func _rest_pose() -> Array:
	var rest := []
	rest.resize(BONES)
	var front := Vector3.FORWARD
	var place := func(b: int, at: Vector3, way: Vector3, facing: Vector3) -> void:
		rest[b] = Transform3D(frame(way, facing), at)
	var pelvis := Vector3(0.0, STANDING_PELVIS, 0.0)
	var waist := pelvis + Vector3.UP * PELVIS_LENGTH
	var neck := waist + Vector3.UP * CHEST_LENGTH
	place.call(PELVIS, pelvis, Vector3.UP, front)
	place.call(SPINE, waist, Vector3.UP, front)
	place.call(CHEST, waist + Vector3.UP * CHEST_LENGTH * SPINE_SHARE, Vector3.UP, front)
	place.call(NECK_B, neck, Vector3.UP, front)
	place.call(HEAD, neck + Vector3.UP * NECK, Vector3.UP, front)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var at := 0 if i == 0 else 3
		var hip := pelvis + Vector3(side * HIP_WIDTH, -HIP_DROP, 0.0)
		place.call(THIGH_L + at, hip, Vector3.DOWN, front)
		place.call(SHIN_L + at, hip + Vector3.DOWN * THIGH, Vector3.DOWN, front)
		place.call(FOOT_L + at, hip + Vector3.DOWN * (THIGH + SHIN), front, Vector3.UP)
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		var shoulder := neck + Vector3(side * SHOULDER_WIDTH, -SHOULDER_DROP, 0.0)
		var down := Vector3(side * sin(ARMS_OUT), -cos(ARMS_OUT), 0.0)
		place.call(CLAVICLE_L + arm, neck + Vector3(side * 0.025, -SHOULDER_DROP, 0.0), Vector3(side, 0.0, 0.0), front)
		place.call(UPPER_ARM_L + arm, shoulder, down, front)
		place.call(FOREARM_L + arm, shoulder + down * UPPER_ARM, down, front)
		var wrist := shoulder + down * (UPPER_ARM + FOREARM)
		place.call(HAND_L + arm, wrist, down, front)
		for f in 5:
			var base := _finger_base(side, f, wrist, down)
			var way := _finger_way(side, f, down)
			var first := FINGERS_L + arm + f * 2
			place.call(first, base, way, front)
			place.call(first + 1, base + way * _FINGER_LENGTH[f] * 0.55, way, front)
	return rest


static func _parents() -> PackedInt32Array:
	var parent := PackedInt32Array()
	parent.resize(BONES)
	parent[PELVIS] = -1
	parent[SPINE] = PELVIS
	parent[CHEST] = SPINE
	parent[NECK_B] = CHEST
	parent[HEAD] = NECK_B
	for i in 2:
		var at := 0 if i == 0 else 3
		parent[THIGH_L + at] = PELVIS
		parent[SHIN_L + at] = THIGH_L + at
		parent[FOOT_L + at] = SHIN_L + at
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		parent[CLAVICLE_L + arm] = CHEST
		parent[UPPER_ARM_L + arm] = CLAVICLE_L + arm
		parent[FOREARM_L + arm] = UPPER_ARM_L + arm
		parent[HAND_L + arm] = FOREARM_L + arm
		for f in 5:
			var first := FINGERS_L + arm + f * 2
			parent[first] = HAND_L + arm
			parent[first + 1] = first
	return parent


static func _names() -> Array[String]:
	var names: Array[String] = []
	names.resize(BONES)
	names[PELVIS] = "pelvis"
	names[SPINE] = "spine"
	names[CHEST] = "chest"
	names[NECK_B] = "neck"
	names[HEAD] = "head"
	for i in 2:
		var suffix := "_l" if i == 0 else "_r"
		var at := 0 if i == 0 else 3
		names[THIGH_L + at] = "thigh" + suffix
		names[SHIN_L + at] = "shin" + suffix
		names[FOOT_L + at] = "foot" + suffix
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		names[CLAVICLE_L + arm] = "clavicle" + suffix
		names[UPPER_ARM_L + arm] = "upper_arm" + suffix
		names[FOREARM_L + arm] = "forearm" + suffix
		names[HAND_L + arm] = "hand" + suffix
		for f in 5:
			names[FINGERS_L + arm + f * 2] = _FINGER_NAMES[f] + "1" + suffix
			names[FINGERS_L + arm + f * 2 + 1] = _FINGER_NAMES[f] + "2" + suffix
	return names


## Where a finger starts (the thumb: low on the palm, on the side the palm faces).
static func _finger_base(side: float, f: int, wrist: Vector3, down: Vector3) -> Vector3:
	var out := Vector3(side * cos(ARMS_OUT), sin(ARMS_OUT), 0.0)   # away from the body, across the hand
	if f == 0:
		return wrist + down * 0.028 + Vector3.FORWARD * 0.03 - out * 0.012
	return wrist + down * HAND + Vector3.FORWARD * _FINGER_ACROSS[f]


## The way a finger points at rest: fanned out (_FINGER_SPREAD) so they don't grow together.
static func _finger_way(side: float, f: int, down: Vector3) -> Vector3:
	if f == 0:
		var out := Vector3(side * cos(ARMS_OUT), sin(ARMS_OUT), 0.0)
		return (down * 0.85 + Vector3.FORWARD * 0.45 - out * 0.1).normalized()
	return (down * cos(_FINGER_SPREAD[f]) + Vector3.FORWARD * sin(_FINGER_SPREAD[f])).normalized()


## A bone's frame: y along `way`, z toward `front` as near as it can be.
static func frame(way: Vector3, front: Vector3) -> Basis:
	var y := way.normalized()
	var z := front - y * front.dot(y)
	if z.length_squared() < 1e-6:
		z = Vector3.UP - y * y.y if absf(y.y) < 0.9 else Vector3.BACK - y * y.z
	z = z.normalized()
	return Basis(y.cross(z), y, z)


# ------------------------------------------------------------------ posing

## The pose for this frame, from the joints CharacterRig worked out (in this node's frame).
## `curl`: how far the fingers bend in (radians at each joint).
func pose(j: PackedVector3Array, curl: float) -> void:
	var front := j[CharacterRig.FRONT]
	_place(PELVIS, Transform3D(frame(j[CharacterRig.WAIST_J] - j[CharacterRig.PELVIS_J], front), j[CharacterRig.PELVIS_J]))
	var spine := j[CharacterRig.NECK_J] - j[CharacterRig.WAIST_J]
	_aim(SPINE, spine)
	_aim(CHEST, spine)
	var head_up := j[CharacterRig.HEAD_UP]
	_aim(NECK_B, spine.normalized() + head_up.normalized() + front.normalized() * 0.12)   # a neck leans forward a little
	_set_basis(HEAD, frame(head_up, j[CharacterRig.HEAD_FRONT]))
	for i in 2:
		var at := 0 if i == 0 else 3
		_aim(THIGH_L + at, j[CharacterRig.KNEE_L + at] - j[CharacterRig.HIP_L + at])
		_aim(SHIN_L + at, j[CharacterRig.ANKLE_L + at] - j[CharacterRig.KNEE_L + at])
		_set_basis(FOOT_L + at, frame(j[CharacterRig.FOOT_L + i], j[CharacterRig.SOLE_L + i]))
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		_aim(CLAVICLE_L + arm, Vector3.ZERO)
		_aim(UPPER_ARM_L + arm, j[CharacterRig.ELBOW_L + at] - j[CharacterRig.SHOULDER_L + at])
		var forearm := j[CharacterRig.WRIST_L + at] - j[CharacterRig.ELBOW_L + at]
		_aim(FOREARM_L + arm, forearm)
		_aim(HAND_L + arm, Vector3.ZERO)
		var side := -1.0 if i == 0 else 1.0
		var hand: Transform3D = _global[HAND_L + arm]
		for f in 5:
			var first := FINGERS_L + arm + f * 2
			var bend := curl * (0.15 if f == 0 else 1.0)
			# Toward the palm, about the hand's z (its front, the thumb's side).
			var rest_way := ((_rest[HAND_L + arm] as Transform3D).basis.inverse() * (_rest[first] as Transform3D).basis.y)
			rest_way = Basis(Vector3.RIGHT, -_FINGER_SPREAD[f] * 0.8) * rest_way   # together, not fanned out as at rest
			var way := hand.basis * (Basis(Vector3.BACK, side * bend) * rest_way)
			_aim(first, way)
			var tip_way := hand.basis * (Basis(Vector3.BACK, side * bend * 2.0) * rest_way)
			_aim(first + 1, tip_way)
	for b in BONES:
		var local: Transform3D = _global[b] if _parent[b] < 0 else (_global[_parent[b]] as Transform3D).affine_inverse() * (_global[b] as Transform3D)
		skeleton.set_bone_pose_position(b, local.origin)
		skeleton.set_bone_pose_rotation(b, local.basis.get_rotation_quaternion())


## A bone turned the least way from its rest to point along `way` (zero: as at rest), carried
## along by its parent.
func _aim(b: int, way: Vector3) -> void:
	var parent: Transform3D = _global[_parent[b]]
	var local_rest: Transform3D = _local_rest[b]
	var turned := local_rest.basis
	if way.length_squared() > 1e-10:
		var from := local_rest.basis.y.normalized()
		var to := (parent.basis.inverse() * way).normalized()
		if from.dot(to) > -0.999:
			turned = Basis(Quaternion(from, to)) * local_rest.basis
	_global[b] = parent * Transform3D(turned, local_rest.origin)


## A bone with its own way of facing, where its parent puts it.
func _set_basis(b: int, basis: Basis) -> void:
	var parent: Transform3D = _global[_parent[b]]
	var local_rest: Transform3D = _local_rest[b]
	_global[b] = Transform3D(basis.orthonormalized(), parent * local_rest.origin)


func _place(b: int, transform: Transform3D) -> void:
	_global[b] = Transform3D(transform.basis.orthonormalized(), transform.origin)


## Where a bone's root is this frame (after pose()).
func bone_origin(b: int) -> Vector3:
	return (_global[b] as Transform3D).origin


# ------------------------------------------------------------------ the mesh

## The mesh every body shares (built once, the first time one is needed: about a second).
static func shared_mesh() -> ArrayMesh:
	if _shared == null:
		var started := Time.get_ticks_msec()
		var arrays := shape().build(CELL, TRIANGLES)
		_shared = ArrayMesh.new()
		_shared.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		print_verbose("HumanBody: %d triangles in %d ms" % [(arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3, Time.get_ticks_msec() - started])
	return _shared


func _make_mesh(cloth: Color) -> void:
	var look := ShaderMaterial.new()
	look.shader = BODY_SHADER
	look.set_shader_parameter(&"skin", SKIN)
	look.set_shader_parameter(&"cloth", cloth)
	_mesh = MeshInstance3D.new()
	_mesh.name = "Mesh"
	_mesh.mesh = shared_mesh()
	_mesh.material_override = look
	_mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED   # or its colours would light the ground, even unseen
	_mesh.extra_cull_margin = 2.0   # the pose takes it out of its rest box
	skeleton.add_child(_mesh)
	_mesh.skeleton = NodePath("..")


## The body as smooth shapes on the rest pose (UnpBodyShape): joined one after another, each melting
## into what is there over its blend; the eye sockets and the mouth cut out; paint 1 the underwear.
static func shape() -> UnpBodyShape:
	var rest := _rest_pose()
	var s := UnpBodyShape.new()
	var at := func(b: int) -> Vector3: return (rest[b] as Transform3D).origin
	# Torso.
	_egg(s, Vector3(0.0, 0.955, 0.005), Vector3(0.155, 0.105, 0.1), PELVIS, 0.0)
	for side: float in [-1.0, 1.0]:
		_egg(s, Vector3(side * 0.068, 0.905, 0.055), Vector3(0.075, 0.085, 0.06), PELVIS, 0.04)   # seat
	_egg(s, Vector3(0.0, 1.1, -0.008), Vector3(0.122, 0.12, 0.088), SPINE, 0.06)         # belly: the waist
	_egg(s, Vector3(0.0, 1.265, 0.008), Vector3(0.152, 0.15, 0.098), CHEST, 0.06)        # ribs
	for side: float in [-1.0, 1.0]:
		_egg(s, Vector3(side * 0.065, 1.3, -0.052), Vector3(0.07, 0.05, 0.04), CHEST, 0.035)     # chest
		_egg(s, Vector3(side * 0.08, 1.3, 0.042), Vector3(0.068, 0.095, 0.045), CHEST, 0.04)     # back
		s.join_cone(Vector3(side * 0.03, 1.445, 0.025), Vector3(side * 0.135, 1.398, 0.015), 0.035, 0.03, CHEST, 0.04)   # neck to shoulder
		s.join_cone(Vector3(side * 0.025, 1.405, -0.03), Vector3(side * 0.13, 1.4, -0.012), 0.012, 0.013, CHEST, 0.03)   # collarbone
	# Neck and head.
	var head: Vector3 = at.call(HEAD)
	s.join_cone(Vector3(0.0, 1.405, 0.018), head + Vector3(0.0, 0.01, 0.022), 0.052, 0.044, NECK_B, 0.03)
	_head_shape(s, head)
	# Legs.
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var o := 0 if i == 0 else 3
		var hip: Vector3 = at.call(THIGH_L + o)
		var knee: Vector3 = at.call(SHIN_L + o)
		var ankle: Vector3 = at.call(FOOT_L + o)
		s.join_cone(hip + Vector3(0.0, 0.03, 0.0), knee, 0.088, 0.05, THIGH_L + o, 0.05)
		_egg(s, hip.lerp(knee, 0.4) + Vector3(side * 0.005, 0.0, -0.025), Vector3(0.06, 0.14, 0.055), THIGH_L + o, 0.04)
		s.join_cone(knee, ankle + Vector3(0.0, 0.02, 0.0), 0.048, 0.03, SHIN_L + o, 0.03)
		_egg(s, knee + Vector3(0.0, 0.005, -0.035), Vector3(0.025, 0.03, 0.015), SHIN_L + o, 0.015)   # kneecap
		_egg(s, knee.lerp(ankle, 0.27) + Vector3(0.0, 0.0, 0.025), Vector3(0.045, 0.1, 0.042), SHIN_L + o, 0.04)   # calf
		s.join_cone(ankle, ankle + Vector3(0.0, -0.035, -0.02), 0.03, 0.03, FOOT_L + o, 0.025)
		_egg(s, ankle + Vector3(0.0, -0.042, 0.03), Vector3(0.03, 0.03, 0.035), FOOT_L + o, 0.025)       # heel
		_egg(s, ankle + Vector3(side * 0.004, -0.045, -0.045), Vector3(0.04, 0.027, 0.09), FOOT_L + o, 0.025)
		_egg(s, ankle + Vector3(side * 0.006, -0.055, -0.145), Vector3(0.047, 0.016, 0.04), FOOT_L + o, 0.02)   # toes
	s.cut_ellipsoid(Vector3(0.0, -0.3, -0.05), Basis.from_scale(Vector3(0.5, 0.3, 0.5)), 0.004)   # flat soles
	# Arms and hands.
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var a := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		var shoulder: Vector3 = at.call(UPPER_ARM_L + a)
		var elbow: Vector3 = at.call(FOREARM_L + a)
		var wrist: Vector3 = at.call(HAND_L + a)
		var down := (elbow - shoulder).normalized()
		var along := frame(down, Vector3.FORWARD)   # x: out from the palm's back, y: down the arm, z: forward
		_egg(s, shoulder + Vector3(side * 0.012, -0.022, 0.0), Vector3(0.052, 0.07, 0.053), UPPER_ARM_L + a, 0.035, along)   # shoulder
		s.join_cone(shoulder, elbow, 0.044, 0.033, UPPER_ARM_L + a, 0.03)
		_egg(s, shoulder.lerp(elbow, 0.55) + Vector3.FORWARD * 0.01, Vector3(0.033, 0.08, 0.036), UPPER_ARM_L + a, 0.03, along)
		s.join_cone(elbow, wrist, 0.034, 0.023, FOREARM_L + a, 0.025)
		_egg(s, elbow.lerp(wrist, 0.25), Vector3(0.037, 0.07, 0.032), FOREARM_L + a, 0.03, along)
		s.join_cone(wrist - down * 0.01, wrist + down * 0.02, 0.023, 0.02, HAND_L + a, 0.015)
		_egg(s, wrist + down * 0.047, Vector3(0.014, 0.048, 0.041), HAND_L + a, 0.015, along)   # palm
		for f in 5:
			var first := FINGERS_L + a + f * 2
			var base: Vector3 = at.call(first)
			var middle: Vector3 = at.call(first + 1)
			var way := (middle - base).normalized()
			var thick := _FINGER_THICK[f]
			var tip := base + way * (_FINGER_LENGTH[f] - thick * 0.8)
			if f == 0:
				_egg(s, (wrist + down * 0.02).lerp(base, 0.55), Vector3(0.017, 0.03, 0.018), HAND_L + a, 0.012, along)   # the thumb's ball
				s.join_cone(base - way * 0.01, middle, thick * 1.2, thick, first, 0.012)
			else:
				s.join_cone(base - way * 0.01, middle, thick * 1.05, thick * 0.95, first, 0.008)
			s.join_cone(middle, tip, thick * 0.95, thick * 0.78, first + 1, 0.004)
	# Underwear: round the hips, and a little way down each leg.
	s.paint_ellipsoid(Vector3(0.0, 0.945, 0.0), Basis.from_scale(Vector3(0.3, 0.085, 0.3)), 1)
	for i in 2:
		var hip: Vector3 = at.call(THIGH_L + (0 if i == 0 else 3))
		s.paint_ellipsoid(hip + Vector3(0.0, -0.06, 0.0), Basis.from_scale(Vector3(0.12, 0.09, 0.12)), 1)
	return s


## The skull, the face (brow, cheekbones, nose, closed eyes in their sockets, lips, chin, jaw) and
## the ears, about the head bone's root (the top of the neck).
static func _head_shape(s: UnpBodyShape, h: Vector3) -> void:
	_egg(s, h + Vector3(0.0, 0.095, 0.01), Vector3(0.073, 0.088, 0.096), HEAD, 0.03)        # skull
	_egg(s, h + Vector3(0.0, 0.06, -0.04), Vector3(0.064, 0.072, 0.055), HEAD, 0.03)        # face
	_egg(s, h + Vector3(0.0, 0.032, -0.052), Vector3(0.044, 0.03, 0.03), HEAD, 0.02)        # round the mouth
	for side: float in [-1.0, 1.0]:
		s.join_cone(h + Vector3(side * 0.05, 0.02, 0.008), h + Vector3(side * 0.016, -0.012, -0.056), 0.013, 0.012, HEAD, 0.018)   # jaw
		_egg(s, h + Vector3(side * 0.045, 0.055, -0.062), Vector3(0.02, 0.013, 0.017), HEAD, 0.015)   # cheekbone
	_egg(s, h + Vector3(0.0, -0.017, -0.068), Vector3(0.02, 0.015, 0.013), HEAD, 0.014)     # chin
	_egg(s, h + Vector3(0.0, 0.098, -0.082), Vector3(0.056, 0.011, 0.014), HEAD, 0.015)     # brow
	s.join_cone(h + Vector3(0.0, 0.087, -0.093), h + Vector3(0.0, 0.047, -0.113), 0.007, 0.0095, HEAD, 0.008)   # nose
	_egg(s, h + Vector3(0.0, 0.043, -0.101), Vector3(0.016, 0.008, 0.01), HEAD, 0.006)
	for side: float in [-1.0, 1.0]:
		s.cut_ellipsoid(h + Vector3(side * 0.031, 0.077, -0.094), Basis.from_scale(Vector3(0.017, 0.011, 0.016)), 0.006)
		_egg(s, h + Vector3(side * 0.031, 0.077, -0.084), Vector3(0.0135, 0.009, 0.009), HEAD, 0.003)   # eyelids
	_egg(s, h + Vector3(0.0, 0.016, -0.081), Vector3(0.022, 0.01, 0.01), HEAD, 0.006)       # lips
	s.cut_ellipsoid(h + Vector3(0.0, 0.016, -0.092), Basis.from_scale(Vector3(0.02, 0.0022, 0.009)), 0.002)
	for side: float in [-1.0, 1.0]:
		var turn := Basis(Vector3.RIGHT, -0.15)
		_egg(s, h + Vector3(side * 0.071, 0.062, 0.014), Vector3(0.007, 0.028, 0.017), HEAD, 0.005, turn)   # ear
		s.cut_ellipsoid(h + Vector3(side * 0.077, 0.059, 0.012), turn * Basis.from_scale(Vector3(0.005, 0.015, 0.009)), 0.003)


static func _egg(s: UnpBodyShape, centre: Vector3, radii: Vector3, bone: int, blend: float, turn := Basis()) -> void:
	s.join_ellipsoid(centre, Basis(turn.x * radii.x, turn.y * radii.y, turn.z * radii.z), bone, blend)
