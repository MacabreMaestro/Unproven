class_name HumanBody
extends Node3D
## A person 1.7 m tall: the low-poly body of HumanModel (about 1,200 flat faces, hair and underwear
## painted on), skinned to a skeleton of 39 bones (spine, head, legs and feet, arms, hands and two
## bones for each finger and the thumb).
##
## The skeleton's rest pose is the model's own pose: arms out a little below level, feet apart.
## Each point of the model follows the bones nearest it (shared across a joint, so knees, elbows and
## the waist bend smoothly). CharacterRig works out where the joints go each frame and calls pose().
##
## Frames: x to the right, y up, -z forward. A bone's y runs along it.

# The rig's measures (CharacterRig), from the model: straight legs, the arms' lengths.
const ANKLE := 0.09              # above the sole
const SHIN := 0.383
const THIGH := 0.41
const HIP_WIDTH := 0.085
const HIP_DROP := 0.02           # the hip joints, below the pelvis bone's root
const STANDING_PELVIS := ANKLE + SHIN + THIGH + HIP_DROP   # legs straight
const PELVIS_LENGTH := 0.16      # up to the waist
const SPINE_SHARE := 0.35        # of the way from the waist to the neck: the spine, then the chest
const CHEST_LENGTH := 0.38       # waist to neck
const NECK := 0.08
const SHOULDER_WIDTH := 0.17
const SHOULDER_DROP := 0.07      # below the neck's root
const UPPER_ARM := 0.29
const FOREARM := 0.23

const SKIN := Color(0.74, 0.53, 0.38)
const HAIR := Color(0.14, 0.1, 0.08)
const BODY_SHADER := preload("res://assets/shaders/body.gdshader")
const HumanModel := preload("res://scenes/world/human_model.gd")
const BLEND := 0.025             # metres: how far beyond the nearest bone others still share a point

enum { PELVIS, SPINE, CHEST, NECK_B, HEAD, THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R,
	CLAVICLE_L, UPPER_ARM_L, FOREARM_L, HAND_L, FINGERS_L,
	CLAVICLE_R = FINGERS_L + 10, UPPER_ARM_R, FOREARM_R, HAND_R, FINGERS_R, BONES = FINGERS_R + 10 }

const _FINGER_NAMES: Array[String] = ["thumb", "index", "middle", "ring", "little"]

# Where the model's joints are, on its right side (+x; the left is the same, mirrored).
const _CENTRE_Z := 0.03          # the spine, front to back
const _HIP := Vector3(0.085, 0.88, 0.05)
const _KNEE := Vector3(0.12, 0.47, 0.06)
const _ANKLE := Vector3(0.16, 0.09, 0.09)
const _TOES := Vector3(0.19, 0.02, -0.08)
const _SHOULDER := Vector3(0.17, 1.37, 0.08)
const _ELBOW := Vector3(0.44, 1.27, 0.09)
const _WRIST := Vector3(0.655, 1.195, 0.06)
const _KNUCKLES := Vector3(0.73, 1.16, 0.045)
const _FINGER_ACROSS: Array[float] = [0.0, -0.035, -0.012, 0.012, 0.035]   # from the knuckles' middle, toward the back
const _FINGER_LENGTH: Array[float] = [0.06, 0.075, 0.08, 0.075, 0.065]
const _THUMB := Vector3(0.69, 1.16, 0.005)
const _THUMB_WAY := Vector3(0.45, -0.5, -0.74)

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
	_rest = _rest_and_ends()[0]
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


## Where every bone is at rest, in the body's frame (feet at the origin), and where each ends:
## [transforms, ends].
static func _rest_and_ends() -> Array:
	var rest := []
	var ends := []
	rest.resize(BONES)
	ends.resize(BONES)
	var front := Vector3.FORWARD
	var place := func(b: int, from: Vector3, to: Vector3, facing: Vector3) -> void:
		rest[b] = Transform3D(frame(to - from, facing), from)
		ends[b] = to
	var pelvis := Vector3(0.0, STANDING_PELVIS, _CENTRE_Z)
	var waist := pelvis + Vector3.UP * PELVIS_LENGTH
	var chest := waist + Vector3.UP * CHEST_LENGTH * SPINE_SHARE
	var neck := waist + Vector3.UP * CHEST_LENGTH
	var head := neck + Vector3.UP * NECK
	place.call(PELVIS, pelvis, waist, front)
	place.call(SPINE, waist, chest, front)
	place.call(CHEST, chest, neck, front)
	place.call(NECK_B, neck, head, front)
	place.call(HEAD, head, head + Vector3.UP * 0.2, front)
	var hand_way := (_KNUCKLES - _WRIST).normalized()
	var finger_way := (hand_way + Vector3.DOWN * 0.6).normalized()   # the fingers hang a little
	for i in 2:
		var side := Vector3(-1.0 if i == 0 else 1.0, 1.0, 1.0)
		var at := 0 if i == 0 else 3
		place.call(THIGH_L + at, _HIP * side, _KNEE * side, front)
		place.call(SHIN_L + at, _KNEE * side, _ANKLE * side, front)
		place.call(FOOT_L + at, _ANKLE * side, _TOES * side, Vector3.UP)
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		var shoulder := _SHOULDER * side
		place.call(CLAVICLE_L + arm, Vector3(side.x * 0.025, shoulder.y, shoulder.z), shoulder, front)
		place.call(UPPER_ARM_L + arm, shoulder, _ELBOW * side, front)
		place.call(FOREARM_L + arm, _ELBOW * side, _WRIST * side, front)
		place.call(HAND_L + arm, _WRIST * side, _KNUCKLES * side, front)
		for f in 5:
			var base := _THUMB if f == 0 else _KNUCKLES + Vector3.BACK * _FINGER_ACROSS[f]
			var way := _THUMB_WAY.normalized() if f == 0 else finger_way
			var middle := base + way * _FINGER_LENGTH[f] * 0.55
			var first := FINGERS_L + arm + f * 2
			place.call(first, base * side, middle * side, front)
			place.call(first + 1, middle * side, (base + way * _FINGER_LENGTH[f]) * side, front)
	return [rest, ends]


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
		_aim(FOREARM_L + arm, j[CharacterRig.WRIST_L + at] - j[CharacterRig.ELBOW_L + at])
		_aim(HAND_L + arm, Vector3.ZERO)
		var side := -1.0 if i == 0 else 1.0
		var hand: Transform3D = _global[HAND_L + arm]
		for f in 5:
			var first := FINGERS_L + arm + f * 2
			var bend := curl * (0.15 if f == 0 else 1.0)
			# Toward the palm, about the hand's z (its front, the thumb's side).
			var rest_way := (_rest[HAND_L + arm] as Transform3D).basis.inverse() * (_rest[first] as Transform3D).basis.y
			_aim(first, hand.basis * (Basis(Vector3.BACK, side * bend) * rest_way))
			_aim(first + 1, hand.basis * (Basis(Vector3.BACK, side * bend * 2.0) * rest_way))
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


# ------------------------------------------------------------------ the mesh

## The mesh every body shares (made the first time one is needed).
static func shared_mesh() -> ArrayMesh:
	if _shared != null:
		return _shared
	var points := PackedVector3Array()
	var values := HumanModel.POINTS
	for k in range(0, values.size(), 3):
		points.append(Vector3(values[k], values[k + 1], values[k + 2]))
	var skin := _weights(points)
	var bones: PackedInt32Array = skin[0]
	var weights: PackedFloat32Array = skin[1]
	var triangles := HumanModel.TRIANGLES
	var corners := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var corner_bones := PackedInt32Array()
	var corner_weights := PackedFloat32Array()
	for t in range(0, triangles.size(), 3):
		var a := points[triangles[t]]
		var normal := (points[triangles[t + 2]] - a).cross(points[triangles[t + 1]] - a).normalized()
		var paint := Color(HumanModel.PAINT[t / 3] / 255.0, 0.0, 0.0)
		for k in 3:
			var p: int = triangles[t + k]
			corners.append(points[p])
			normals.append(normal)
			colors.append(paint)
			for w in 4:
				corner_bones.append(bones[p * 4 + w])
				corner_weights.append(weights[p * 4 + w])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = corners
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_BONES] = corner_bones
	arrays[Mesh.ARRAY_WEIGHTS] = corner_weights
	_shared = ArrayMesh.new()
	_shared.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _shared


## The bones each point follows, four to a point, and how much: [bones, weights]. A point goes
## with the bones nearest it; those within about BLEND of the nearest share it.
static func _weights(points: PackedVector3Array) -> Array:
	var both: Array = _rest_and_ends()
	var rest: Array = both[0]
	var ends: Array = both[1]
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	for p in points:
		var near: Array[Vector2] = []   # (bone, distance)
		for b in BONES:
			if not _may_take(b, p):
				continue
			var from: Vector3 = (rest[b] as Transform3D).origin
			var to: Vector3 = ends[b]
			var along := clampf((p - from).dot(to - from) / maxf((to - from).length_squared(), 1e-8), 0.0, 1.0)
			near.append(Vector2(b, p.distance_to(from.lerp(to, along))))
		near.sort_custom(func(x: Vector2, y: Vector2) -> bool: return x.y < y.y)
		var share: Array[float] = []
		var total := 0.0
		for k in 4:
			var w := exp(-(near[k].y - near[0].y) / BLEND) if k < near.size() else 0.0
			share.append(w if w > 0.02 else 0.0)
			total += share[k]
		for k in 4:
			bones.append(int(near[k].x) if share[k] > 0.0 else 0)
			weights.append(share[k] / total)
	return [bones, weights]


## Whether a bone may move a point at all: no bone of one side takes a point of the other; legs
## take only what is below the hips, arms what is beyond the shoulder, fingers what is beyond the
## knuckles (the thumb: beyond the wrist).
static func _may_take(b: int, p: Vector3) -> bool:
	if b <= HEAD:
		return true
	var right := (b >= THIGH_R and b <= FOOT_R) or b >= CLAVICLE_R
	var x := p.x if right else -p.x
	if x < -0.02:
		return false
	if b <= FOOT_R:
		return p.y < _HIP.y + 0.06
	var limb := b - (CLAVICLE_R - CLAVICLE_L if right else 0)
	if limb == CLAVICLE_L:
		return x > 0.02
	if limb < FINGERS_L:
		return x > _SHOULDER.x - 0.06
	var hand_way := (_KNUCKLES - _WRIST).normalized()
	var mirrored := Vector3(x, p.y, p.z)
	if limb < FINGERS_L + 2:   # the thumb
		return (mirrored - _WRIST).dot(hand_way) > 0.02
	return (mirrored - _KNUCKLES).dot(hand_way) > -0.012


func _make_mesh(cloth: Color) -> void:
	var look := ShaderMaterial.new()
	look.shader = BODY_SHADER
	look.set_shader_parameter(&"skin", SKIN)
	look.set_shader_parameter(&"cloth", cloth)
	look.set_shader_parameter(&"hair", HAIR)
	_mesh = MeshInstance3D.new()
	_mesh.name = "Mesh"
	_mesh.mesh = shared_mesh()
	_mesh.material_override = look
	_mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED   # or its colours would light the ground, even unseen
	_mesh.extra_cull_margin = 2.0   # the pose takes it out of its rest box
	skeleton.add_child(_mesh)
	_mesh.skeleton = NodePath("..")
