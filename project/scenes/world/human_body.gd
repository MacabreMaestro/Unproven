class_name HumanBody
extends Node3D
## A person 1.7 m tall, made in code: one mesh, skinned to a skeleton of 39 bones (spine, head,
## legs and feet, arms, hands and two bones for each finger and the thumb). Plain flat faces, like
## the world: more of them where they matter (face, hands), few elsewhere. Wearing only underwear.
##
## The mesh is built standing, arms a little out (its rest pose). CharacterRig works out where the
## joints go each frame and calls pose(); the skeleton bends the mesh at the joints, with weights
## shared across each joint so knees, elbows and the waist bend smoothly.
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
const NECK := 0.08
const SHOULDER_WIDTH := 0.165
const SHOULDER_DROP := 0.055     # below the neck's root
const UPPER_ARM := 0.28
const FOREARM := 0.25
const HAND := 0.085              # wrist to knuckles
const ARMS_OUT := 0.18           # radians from hanging straight down, at rest

const SKIN := Color(0.62, 0.45, 0.34)

enum { PELVIS, SPINE, CHEST, NECK_B, HEAD, THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R,
	CLAVICLE_L, UPPER_ARM_L, FOREARM_L, HAND_L, FINGERS_L,
	CLAVICLE_R = FINGERS_L + 10, UPPER_ARM_R, FOREARM_R, HAND_R, FINGERS_R, BONES = FINGERS_R + 10 }

const _FINGER_NAMES: Array[String] = ["thumb", "index", "middle", "ring", "little"]
const _FINGER_LENGTH: Array[float] = [0.058, 0.074, 0.081, 0.076, 0.061]
const _FINGER_ACROSS: Array[float] = [0.0, 0.026, 0.009, -0.009, -0.025]   # across the palm, toward the thumb
const _FINGER_THICK: Array[float] = [0.0115, 0.0095, 0.0098, 0.0092, 0.0082]

var skeleton: Skeleton3D
var _mesh: MeshInstance3D
var _parent := PackedInt32Array()
var _bone_names: Array[String] = []
var _rest := []                  # global rest transforms (Transform3D), by bone
var _local_rest := []            # rest relative to the parent
var _global := []                # this frame's

# Built up by the mesh makers.
var _points := PackedVector3Array()
var _normals := PackedVector3Array()
var _colors := PackedColorArray()
var _bones := PackedInt32Array()
var _weights := PackedFloat32Array()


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
	_parent.resize(BONES)
	_rest.resize(BONES)
	_bone_names.resize(BONES)
	var front := Vector3.FORWARD
	var pelvis := Vector3(0.0, STANDING_PELVIS, 0.0)
	var waist := pelvis + Vector3.UP * PELVIS_LENGTH
	var chest := waist + Vector3.UP * CHEST_LENGTH * SPINE_SHARE
	var neck := waist + Vector3.UP * CHEST_LENGTH
	var head := neck + Vector3.UP * NECK
	_bone(PELVIS, "pelvis", -1, pelvis, Vector3.UP, front)
	_bone(SPINE, "spine", PELVIS, waist, Vector3.UP, front)
	_bone(CHEST, "chest", SPINE, chest, Vector3.UP, front)
	_bone(NECK_B, "neck", CHEST, neck, Vector3.UP, front)
	_bone(HEAD, "head", NECK_B, head, Vector3.UP, front)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var suffix := "_l" if i == 0 else "_r"
		var at := 0 if i == 0 else 3
		var hip := pelvis + Vector3(side * HIP_WIDTH, -HIP_DROP, 0.0)
		_bone(THIGH_L + at, "thigh" + suffix, PELVIS, hip, Vector3.DOWN, front)
		_bone(SHIN_L + at, "shin" + suffix, THIGH_L + at, hip + Vector3.DOWN * THIGH, Vector3.DOWN, front)
		_bone(FOOT_L + at, "foot" + suffix, SHIN_L + at, hip + Vector3.DOWN * (THIGH + SHIN), front, Vector3.UP)
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		var shoulder := neck + Vector3(side * SHOULDER_WIDTH, -SHOULDER_DROP, 0.0)
		var root := neck + Vector3(side * 0.025, -SHOULDER_DROP, 0.0)
		var down := Vector3(side * sin(ARMS_OUT), -cos(ARMS_OUT), 0.0)
		_bone(CLAVICLE_L + arm, "clavicle" + suffix, CHEST, root, Vector3(side, 0.0, 0.0), front)
		_bone(UPPER_ARM_L + arm, "upper_arm" + suffix, CLAVICLE_L + arm, shoulder, down, front)
		_bone(FOREARM_L + arm, "forearm" + suffix, UPPER_ARM_L + arm, shoulder + down * UPPER_ARM, down, front)
		var wrist := shoulder + down * (UPPER_ARM + FOREARM)
		_bone(HAND_L + arm, "hand" + suffix, FOREARM_L + arm, wrist, down, front)
		for f in 5:
			var base := _finger_base(side, f, wrist, down)
			var way := _finger_way(side, f, down)
			var first := FINGERS_L + arm + f * 2
			var length := _FINGER_LENGTH[f]
			_bone(first, _FINGER_NAMES[f] + "1" + suffix, HAND_L + arm, base, way, front)
			_bone(first + 1, _FINGER_NAMES[f] + "2" + suffix, first, base + way * length * 0.55, way, front)
	_local_rest.resize(BONES)
	_global.resize(BONES)
	for b in BONES:
		var rest: Transform3D = _rest[b]
		_local_rest[b] = rest if _parent[b] < 0 else (_rest[_parent[b]] as Transform3D).affine_inverse() * rest
		_global[b] = rest
		skeleton.add_bone(_bone_names[b])
	for b in BONES:
		if _parent[b] >= 0:
			skeleton.set_bone_parent(b, _parent[b])
		skeleton.set_bone_rest(b, _local_rest[b])
	skeleton.reset_bone_poses()


func _bone(index: int, name: String, parent: int, at: Vector3, way: Vector3, front: Vector3) -> void:
	_bone_names[index] = name
	_parent[index] = parent
	_rest[index] = Transform3D(frame(way, front), at)


## Where a finger starts (the thumb: low on the palm, on the side the palm faces).
func _finger_base(side: float, f: int, wrist: Vector3, down: Vector3) -> Vector3:
	var out := Vector3(side * cos(ARMS_OUT), sin(ARMS_OUT), 0.0)   # away from the body, across the hand
	if f == 0:
		return wrist + down * 0.028 + Vector3.FORWARD * 0.03 - out * 0.012
	return wrist + down * HAND + Vector3.FORWARD * _FINGER_ACROSS[f]


func _finger_way(side: float, f: int, down: Vector3) -> Vector3:
	if f == 0:
		var out := Vector3(side * cos(ARMS_OUT), sin(ARMS_OUT), 0.0)
		return (down * 0.85 + Vector3.FORWARD * 0.45 - out * 0.1).normalized()
	return down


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
	_aim(NECK_B, spine.normalized() + head_up.normalized() + front.normalized() * 0.35)   # a neck leans forward a little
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

func _make_mesh(cloth: Color) -> void:
	var skin := SKIN
	_torso(skin, cloth)
	_head(skin)
	for i in 2:
		_leg(i, skin, cloth)
		_arm(i, skin)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _points
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_COLOR] = _colors
	arrays[Mesh.ARRAY_BONES] = _bones
	arrays[Mesh.ARRAY_WEIGHTS] = _weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var look := StandardMaterial3D.new()
	look.vertex_color_use_as_albedo = true
	look.vertex_color_is_srgb = true
	look.roughness = 0.8
	_mesh = MeshInstance3D.new()
	_mesh.name = "Mesh"
	_mesh.mesh = mesh
	_mesh.material_override = look
	_mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED   # or its colours would light the ground, even unseen
	_mesh.extra_cull_margin = 2.0   # the pose takes it out of its rest box
	skeleton.add_child(_mesh)
	_mesh.skeleton = NodePath("..")


## A ring of points round `at`: across `u` (radius ru) and `v` (rv), the first point toward v.
func _ring(at: Vector3, u: Vector3, v: Vector3, ru: float, rv: float, sides: int, bones: Array, color: Color) -> Dictionary:
	var points := PackedVector3Array()
	for k in sides:
		var a := TAU * k / sides
		points.append(at + u * sin(a) * ru + v * cos(a) * rv)
	return {"at": at, "points": points, "bones": bones, "color": color}


## Joins rings one after another into a tube, closed at either end if asked.
func _loft(rings: Array[Dictionary], close_start: bool, close_end: bool) -> void:
	for r in rings.size() - 1:
		var a: Dictionary = rings[r]
		var b: Dictionary = rings[r + 1]
		var pa: PackedVector3Array = a.points
		var pb: PackedVector3Array = b.points
		var middle := ((a.at as Vector3) + (b.at as Vector3)) * 0.5
		var n := pa.size()
		for k in n:
			var k2 := (k + 1) % n
			_triangle([pa[k], pa[k2], pb[k2]], [a.bones, a.bones, b.bones], a.color, middle)
			_triangle([pa[k], pb[k2], pb[k]], [a.bones, b.bones, b.bones], a.color, middle)
	if close_start:
		_cap(rings[0], rings[1].at)
	if close_end:
		_cap(rings[-1], rings[-2].at)


func _cap(ring: Dictionary, inside: Vector3) -> void:
	var points: PackedVector3Array = ring.points
	var centre := Vector3.ZERO
	for p in points:
		centre += p
	centre /= points.size()
	var n := points.size()
	for k in n:
		_triangle([centre, points[k], points[(k + 1) % n]], [ring.bones, ring.bones, ring.bones], ring.color, inside)


## A flat triangle facing away from `inside`. `bones`: per corner, [[bone, weight], ...].
func _triangle(corners: Array, bones: Array, color: Color, inside: Vector3) -> void:
	var a: Vector3 = corners[0]
	var b: Vector3 = corners[1]
	var c: Vector3 = corners[2]
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 1e-14:
		return
	var out := ((a + b + c) / 3.0 - inside)
	var order := [0, 1, 2]
	if normal.dot(out) > 0.0:   # Godot's front faces go round clockwise, seen from outside
		order = [0, 2, 1]
	else:
		normal = -normal
	normal = normal.normalized()
	for i: int in order:
		_points.append(corners[i])
		_normals.append(normal)
		_colors.append(color)
		var weights: Array = bones[i]
		for slot in 4:
			if slot < weights.size():
				_bones.append(int(weights[slot][0]))
				_weights.append(float(weights[slot][1]))
			else:
				_bones.append(0)
				_weights.append(0.0)


## Two bones shared across a joint at `t` = 0.5 (0: all `a`, 1: all `b`).
static func _blend(a: int, b: int, t: float) -> Array:
	t = clampf(t, 0.0, 1.0)
	if t <= 0.0:
		return [[a, 1.0]]
	if t >= 1.0:
		return [[b, 1.0]]
	return [[a, 1.0 - t], [b, t]]


func _torso(skin: Color, cloth: Color) -> void:
	var u := Vector3.RIGHT
	var v := Vector3.FORWARD
	var pelvis := STANDING_PELVIS
	var waist := pelvis + PELVIS_LENGTH
	var chest := waist + CHEST_LENGTH * SPINE_SHARE
	# height, half width, half depth, forward of the middle, colour.
	var rows := [
		[pelvis - 0.1, 0.075, 0.06, 0.0, cloth],
		[pelvis - 0.06, 0.145, 0.095, 0.0, cloth],
		[pelvis + 0.0, 0.16, 0.105, 0.0, cloth],
		[pelvis + 0.06, 0.158, 0.1, 0.0, skin],
		[waist - 0.03, 0.14, 0.092, 0.005, skin],
		[waist + 0.04, 0.138, 0.094, 0.01, skin],
		[chest + 0.05, 0.152, 0.105, 0.012, skin],
		[chest + 0.13, 0.165, 0.112, 0.014, skin],
		[chest + 0.19, 0.19, 0.1, 0.008, skin],      # the shoulders
		[waist + CHEST_LENGTH - 0.025, 0.14, 0.075, 0.0, skin],
		[waist + CHEST_LENGTH + 0.005, 0.055, 0.052, 0.0, skin],
	]
	var rings: Array[Dictionary] = []
	for row: Array in rows:
		var y: float = row[0]
		var bones: Array
		if y < waist - 0.04:
			bones = [[PELVIS, 1.0]]
		elif y < chest:
			bones = _blend(PELVIS, SPINE, inverse_lerp(waist - 0.04, chest - 0.02, y))
		else:
			bones = _blend(SPINE, CHEST, inverse_lerp(chest - 0.02, chest + 0.08, y))
		var ring := _ring(Vector3(0.0, y, -float(row[3])), u, v, row[1], row[2], 10, bones, row[4])
		# Flatter front and back: a body, not a pipe.
		var points: PackedVector3Array = ring.points
		for k in points.size():
			var a := TAU * k / points.size()
			points[k] += v * cos(a) * absf(cos(a)) * 0.012 * (1.0 if y > waist else 0.0) - v * 0.006 * absf(sin(2.0 * a))
		ring.points = points
		rings.append(ring)
	_loft(rings, true, false)
	# The neck, into the head.
	var neck := waist + CHEST_LENGTH
	var neck_rings: Array[Dictionary] = []
	for row: Array in [[neck - 0.01, 0.05, 0.05], [neck + 0.04, 0.047, 0.05], [neck + NECK + 0.02, 0.048, 0.052]]:
		var y: float = row[0]
		neck_rings.append(_ring(Vector3(0.0, y, 0.005), u, v, row[1], row[2], 8,
			_blend(CHEST, NECK_B, inverse_lerp(neck - 0.02, neck + 0.03, y)) if y < neck + 0.05 else _blend(NECK_B, HEAD, inverse_lerp(neck + 0.05, neck + NECK + 0.02, y)), skin))
	_loft(neck_rings, false, false)


## The head: rounder at the back, with a chin, a mouth line, a nose, brows over sunken eyes, and ears.
func _head(skin: Color) -> void:
	var u := Vector3.RIGHT
	var v := Vector3.FORWARD
	var base := STANDING_PELVIS + PELVIS_LENGTH + CHEST_LENGTH + NECK
	# above the head bone, half width, half depth, forward of the middle.
	var rows := [
		[-0.005, 0.045, 0.05, 0.0],
		[0.022, 0.058, 0.072, 0.006],   # under the jaw
		[0.042, 0.068, 0.088, 0.009],   # chin and mouth
		[0.07, 0.076, 0.096, 0.012],    # the nose's tip
		[0.095, 0.08, 0.099, 0.014],    # eyes
		[0.12, 0.083, 0.101, 0.015],    # brows
		[0.148, 0.082, 0.099, 0.012],
		[0.172, 0.07, 0.086, 0.008],
		[0.186, 0.046, 0.058, 0.005],
		[0.193, 0.015, 0.02, 0.004],
	]
	var sides := 14
	var rings: Array[Dictionary] = []
	for row: Array in rows:
		var h: float = row[0]
		var ring := _ring(Vector3(0.0, base + h, -float(row[3])), u, v, row[1], row[2], sides, [[HEAD, 1.0]], skin)
		var points: PackedVector3Array = ring.points
		for k in sides:
			var a := TAU * k / sides
			var toward := cos(a)       # 1: straight ahead
			var push := 0.0
			var ahead := maxf(0.0, toward - 0.95) * 20.0   # the middle of the face only
			if is_equal_approx(h, 0.07):
				push += 0.024 * ahead    # the nose
			elif is_equal_approx(h, 0.095):
				push += 0.01 * ahead     # its bridge, between the eyes
			elif is_equal_approx(h, 0.12):
				push += 0.003 * float(toward > 0.6)   # brows
			elif is_equal_approx(h, 0.042):
				push += 0.004 * ahead    # chin
			points[k] += v * push
			# The back of the head reaches further back than the face does forward.
			if toward < 0.0 and h > 0.09:
				points[k] += v * toward * 0.008
		ring.points = points
		rings.append(ring)
	_loft(rings, false, true)
	# Ears: small flat flaps on either side, level with the eyes and nose.
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var ear: Array[Dictionary] = []
		for row: Array in [[0.07, 0.006, 0.014], [0.1, 0.008, 0.02], [0.125, 0.006, 0.014]]:
			ear.append(_ring(Vector3(side * 0.08, base + float(row[0]), 0.004), u, v, row[1], row[2], 6, [[HEAD, 1.0]], skin))
		_loft(ear, true, true)


func _leg(i: int, skin: Color, cloth: Color) -> void:
	var side := -1.0 if i == 0 else 1.0
	var at := 0 if i == 0 else 3
	var thigh := THIGH_L + at
	var shin := SHIN_L + at
	var foot := FOOT_L + at
	var x := side * HIP_WIDTH
	var hip := STANDING_PELVIS - HIP_DROP
	var knee := hip - THIGH
	var ankle := knee - SHIN
	var u := Vector3.RIGHT
	var v := Vector3.FORWARD
	# height, half width, half depth, back of the middle, colour.
	var rows := [
		[hip + 0.05, 0.08, 0.085, 0.0, cloth, [[PELVIS, 1.0]]],
		[hip - 0.06, 0.082, 0.085, 0.0, cloth, _blend(PELVIS, thigh, 0.75)],
		[hip - 0.12, 0.078, 0.08, 0.005, skin, [[thigh, 1.0]]],
		[hip - 0.24, 0.067, 0.07, 0.003, skin, [[thigh, 1.0]]],
		[knee + 0.06, 0.054, 0.056, 0.0, skin, _blend(thigh, shin, 0.15)],
		[knee, 0.05, 0.054, -0.005, skin, _blend(thigh, shin, 0.5)],
		[knee - 0.05, 0.047, 0.052, 0.0, skin, _blend(thigh, shin, 0.85)],
		[knee - 0.12, 0.052, 0.058, 0.012, skin, [[shin, 1.0]]],   # calf
		[knee - 0.24, 0.042, 0.045, 0.006, skin, [[shin, 1.0]]],
		[ankle + 0.04, 0.032, 0.034, 0.0, skin, _blend(shin, foot, 0.2)],
		[ankle, 0.031, 0.034, 0.0, skin, _blend(shin, foot, 0.6)],
	]
	var rings: Array[Dictionary] = []
	for row: Array in rows:
		rings.append(_ring(Vector3(x, row[0], float(row[3])), u, v, row[1], row[2], 8, row[5], row[4]))
	_loft(rings, false, true)
	# The foot: heel to toes, flat below, higher at the instep.
	var bottom := 0.0
	var foot_rows := [
		[0.055, 0.03, 0.03, 0.045],    # behind the ankle (negative: ahead of it), half width, height of the middle, half height
		[0.035, 0.036, 0.04, 0.042],
		[-0.03, 0.041, 0.038, 0.038],
		[-0.1, 0.045, 0.028, 0.027],   # ball of the foot
		[-0.145, 0.043, 0.02, 0.019],
		[-0.175, 0.035, 0.014, 0.012], # toes
	]
	var feet: Array[Dictionary] = []
	for row: Array in foot_rows:
		var ring := _ring(Vector3(x + side * 0.005, bottom + float(row[2]), float(row[0])), u, Vector3.UP, row[1], row[3], 8, [[foot, 1.0]], skin)
		var points: PackedVector3Array = ring.points
		for k in points.size():
			points[k].y = maxf(points[k].y, bottom + 0.003)   # flat sole
		ring.points = points
		feet.append(ring)
	_loft(feet, true, true)


func _arm(i: int, skin: Color) -> void:
	var side := -1.0 if i == 0 else 1.0
	var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
	var upper := UPPER_ARM_L + arm
	var fore := FOREARM_L + arm
	var hand := HAND_L + arm
	var shoulder: Vector3 = (_rest[upper] as Transform3D).origin
	var down := Vector3(side * sin(ARMS_OUT), -cos(ARMS_OUT), 0.0)
	var out := Vector3(side * cos(ARMS_OUT), sin(ARMS_OUT), 0.0)   # across the arm, away from the body
	var v := Vector3.FORWARD
	# along from the shoulder, half thickness out, half thickness front, bones.
	var rows := [
		[-0.015, 0.042, 0.05, [[CLAVICLE_L + arm, 1.0]]],
		[0.02, 0.05, 0.055, _blend(CLAVICLE_L + arm, upper, 0.6)],   # shoulder
		[0.07, 0.05, 0.048, [[upper, 1.0]]],
		[0.17, 0.042, 0.044, [[upper, 1.0]]],
		[UPPER_ARM - 0.03, 0.038, 0.038, _blend(upper, fore, 0.2)],
		[UPPER_ARM + 0.02, 0.036, 0.037, _blend(upper, fore, 0.75)],
		[UPPER_ARM + 0.08, 0.039, 0.036, [[fore, 1.0]]],
		[UPPER_ARM + FOREARM - 0.02, 0.026, 0.03, _blend(fore, hand, 0.25)],
		[UPPER_ARM + FOREARM, 0.022, 0.03, _blend(fore, hand, 0.7)],
	]
	var rings: Array[Dictionary] = []
	for row: Array in rows:
		rings.append(_ring(shoulder + down * float(row[0]), out, v, row[1], row[2], 8, row[3], skin))
	_loft(rings, true, false)
	# The palm: flat, wider at the knuckles.
	var wrist := shoulder + down * (UPPER_ARM + FOREARM)
	var palm: Array[Dictionary] = []
	for row: Array in [[0.0, 0.013, 0.03], [0.045, 0.015, 0.039], [HAND - 0.005, 0.013, 0.04], [HAND + 0.008, 0.011, 0.037]]:
		palm.append(_ring(wrist + down * float(row[0]) + v * 0.002, out, v, row[1], row[2], 6, [[hand, 1.0]], skin))
	_loft(palm, false, true)
	# Fingers and the thumb: two bones each, round and thin, closed at the tips.
	for f in 5:
		var first := FINGERS_L + arm + f * 2
		var base: Vector3 = (_rest[first] as Transform3D).origin
		var way: Vector3 = (_rest[first] as Transform3D).basis.y
		var across: Vector3 = (_rest[first] as Transform3D).basis.x
		var front: Vector3 = (_rest[first] as Transform3D).basis.z
		var length := _FINGER_LENGTH[f]
		var r := _FINGER_THICK[f]
		var finger: Array[Dictionary] = []
		for row: Array in [[-0.012, 1.0, [[hand, 1.0]]], [0.0, 1.0, _blend(hand, first, 0.6)],
				[length * 0.55, 0.95, _blend(first, first + 1, 0.5)], [length - 0.006, 0.8, [[first + 1, 1.0]]], [length, 0.5, [[first + 1, 1.0]]]]:
			finger.append(_ring(base + way * float(row[0]), across, front, r * float(row[1]), r * float(row[1]) * 0.9, 5, row[2], skin))
		_loft(finger, false, true)
