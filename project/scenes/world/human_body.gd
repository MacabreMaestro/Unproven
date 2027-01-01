class_name HumanBody
extends Node3D
## A person 1.7 m tall: the low-poly body of assets/characters/human_body.res (flat faces; the
## underwear raised a little, the hair a mesh of its own, a mouth that opens; clothes over it, wear()), skinned to a skeleton of 41 bones (spine,
## head, legs and feet, arms, hands, two bones for each finger and the thumb, and at each elbow one turned half as far
## as the forearm, which the skin round the joint follows, so a bent elbow keeps its outside full).
##
## The skeleton's rest pose is the model's own pose: arms out a little below level, feet apart.
## CharacterRig works out where the joints go each frame and calls pose().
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
const SHOULDER_WIDTH := 0.192
const SHOULDER_DROP := 0.061     # below the neck's root
const UPPER_ARM := 0.29
const FOREARM := 0.23
const SHRUG := 0.1               # radians the collarbones turn up from the model's
const RAISED_SHRUG := 0.2        # and further, the arm raised over the head (the shoulder blade turns up with it)

const SKIN := Color(0.74, 0.53, 0.38)
const HAIR := Color(0.14, 0.1, 0.08)
const BODY_SHADER := preload("res://assets/shaders/body.gdshader")
# Surfaces: the body, the hair. One blend shape, the mouth open: the lower lip and the chin come down.
const MESH := preload("res://assets/characters/human_body.res")
## The clothes there are: each a mesh of its own over the body, skinned as the body under it is (made
## with the body, from its surface: body.py, bake.gd). wear() puts them on.
const CLOTHES := {
	&"shirt": preload("res://assets/characters/clothes/shirt.res"),
	&"pants": preload("res://assets/characters/clothes/pants.res"),
}
const COVERS := {&"shirt": 1, &"pants": 2}   # the bits of the body's triangles each hides (its mesh's blue)
const WORN := [&"shirt", &"pants"]           # what everyone wears, for now
const TROUSERS := Color(0.22, 0.26, 0.34)

enum { PELVIS, SPINE, CHEST, NECK_B, HEAD, THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R,
	CLAVICLE_L, UPPER_ARM_L, FOREARM_L, HAND_L, FINGERS_L,
	CLAVICLE_R = FINGERS_L + 10, UPPER_ARM_R, FOREARM_R, HAND_R, FINGERS_R,
	ELBOW_MID_L = FINGERS_R + 10, ELBOW_MID_R, BONES }

const _FINGER_NAMES: Array[String] = ["thumb", "index", "middle", "ring", "little"]

# Where the model's joints are, on its right side (+x; the left is the same, mirrored).
const _CENTRE_Z := 0.03          # the spine, front to back
const _HIP := Vector3(0.085, 0.88, 0.05)
const _KNEE := Vector3(0.12, 0.47, 0.06)
const _ANKLE := Vector3(0.16, 0.09, 0.09)
const _TOES := Vector3(0.19, 0.02, -0.08)
const _SHOULDER := Vector3(0.192, 1.382, 0.08)
const _ELBOW := Vector3(0.462, 1.282, 0.09)
const _WRIST := Vector3(0.677, 1.207, 0.06)
const _KNUCKLES := Vector3(0.752, 1.172, 0.045)
const _FINGER_ACROSS: Array[float] = [0.0, -0.035, -0.012, 0.012, 0.035]   # from the knuckles' middle, toward the back
const _FINGER_LENGTH: Array[float] = [0.06, 0.075, 0.08, 0.075, 0.065]
const _THUMB := Vector3(0.712, 1.172, 0.005)
const _THUMB_WAY := Vector3(0.45, -0.5, -0.74)
const _EYES := Vector3(0.0, 1.605, -0.08)   # between the eyes, at the face (first person: the camera)

var skeleton: Skeleton3D
var _mesh: MeshInstance3D
var _parent := PackedInt32Array()
var _rest := []                  # global rest transforms (Transform3D), by bone
var _local_rest := []            # rest relative to the parent
var _global := []                # this frame's
var _look: ShaderMaterial
var _clothes := {}               # worn: name -> its MeshInstance3D
var _first_person := false


## `cloth`: the colour of their underwear and shirt.
func setup(cloth: Color) -> void:
	skeleton = Skeleton3D.new()
	skeleton.name = "Skeleton"
	add_child(skeleton)
	_make_skeleton()
	_make_mesh(cloth)
	wear(WORN)


func set_shadow(mode: GeometryInstance3D.ShadowCastingSetting) -> void:
	_mesh.cast_shadow = mode
	for worn: MeshInstance3D in _clothes.values():
		worn.cast_shadow = mode


## Puts on these clothes (names from CLOTHES) and takes off any others; [] for none.
func wear(clothes: Array) -> void:
	for name: StringName in _clothes.keys():
		if not name in clothes:
			(_clothes[name] as MeshInstance3D).free()
			_clothes.erase(name)
	var covered := 0
	for name: StringName in clothes:
		if not CLOTHES.has(name):
			push_error("HumanBody.wear: no such clothes: %s" % name)
			continue
		covered |= COVERS[name]
		if not _clothes.has(name):
			_clothes[name] = _add_mesh(CLOTHES[name], String(name).capitalize())
	_look.set_shader_parameter(&"covered", covered)


## What they wear (names from CLOTHES).
func wearing() -> Array:
	return _clothes.keys()


## First person: the head and neck fold down into a smooth cap over the neck, for the camera only
## (the shadow keeps its head), so the camera inside the head sees the body below it.
func set_first_person(on: bool) -> void:
	if on == _first_person:
		return
	_first_person = on
	_look.set_shader_parameter(&"first_person", 1.0 if on else 0.0)
	_fold_head()


## Between the eyes, in this node's frame, as posed.
func eyes() -> Vector3:
	return (_global[HEAD] as Transform3D) * ((_rest[HEAD] as Transform3D).affine_inverse() * _EYES)


## Where its hips, neck, left and right hand, left and right foot are, in the scene, as last posed.
func ends() -> PackedVector3Array:
	var out := PackedVector3Array()
	for bone: int in [PELVIS, NECK_B, HAND_L, HAND_R, FOOT_L, FOOT_R]:
		out.append(global_transform * (_global[bone] as Transform3D).origin)
	return out


## How far the mouth is open, 0 (shut) to 1.
func set_mouth(open: float) -> void:
	_mesh.set_blend_shape_value(0, clampf(open, 0.0, 1.0))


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
	var place := func(b: int, from: Vector3, to: Vector3, facing: Vector3) -> void:
		rest[b] = Transform3D(frame(to - from, facing), from)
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
	var finger_way := hand_way   # the fingers run straight on from the hand
	for i in 2:
		var side := Vector3(-1.0 if i == 0 else 1.0, 1.0, 1.0)
		var at := 0 if i == 0 else 3
		place.call(THIGH_L + at, _HIP * side, _KNEE * side, front)
		place.call(SHIN_L + at, _KNEE * side, _ANKLE * side, front)
		# The foot lies level, as CharacterRig sets it (along the ground), so the sole is flat.
		place.call(FOOT_L + at, _ANKLE * side, (_ANKLE + (_TOES - _ANKLE) * Vector3(1.0, 0.0, 1.0)) * side, Vector3.UP)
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
		rest[ELBOW_MID_L + i] = _halfway(rest[UPPER_ARM_L + arm], rest[FOREARM_L + arm])
	return rest


## At the elbow, turned half as far as the forearm from the upper arm.
static func _halfway(upper: Transform3D, forearm: Transform3D) -> Transform3D:
	var q := upper.basis.get_rotation_quaternion().slerp(forearm.basis.get_rotation_quaternion(), 0.5)
	return Transform3D(Basis(q), forearm.origin)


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
		parent[ELBOW_MID_L + i] = UPPER_ARM_L + arm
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
		names[ELBOW_MID_L + i] = "elbow" + suffix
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
## `curl`: how far the fingers bend in (radians at each joint). `hands`: the frame of each hand, left
## and right, where they hold something (y along the hand, z its thumb's side); else they go on
## straight from the forearms.
func pose(j: PackedVector3Array, curl: float, hands: Array[Basis] = []) -> void:
	var front := j[CharacterRig.FRONT]
	_place(PELVIS, Transform3D(frame(j[CharacterRig.WAIST_J] - j[CharacterRig.PELVIS_J], front), j[CharacterRig.PELVIS_J]))
	var spine := j[CharacterRig.NECK_J] - j[CharacterRig.WAIST_J]
	var chest_front := j[CharacterRig.CHEST_FRONT]
	# The chest twists from the hips, the spine half as far.
	_set_basis(SPINE, frame(spine, front.normalized() + chest_front.normalized()))
	_set_basis(CHEST, frame(spine, chest_front))
	_set_basis(NECK_B, frame(j[CharacterRig.NECK_UP], j[CharacterRig.NECK_FRONT]))
	_set_basis(HEAD, frame(j[CharacterRig.HEAD_UP], j[CharacterRig.HEAD_FRONT]))
	var chest: Transform3D = _global[CHEST]
	for i in 2:
		var at := 0 if i == 0 else 3
		_aim(THIGH_L + at, j[CharacterRig.KNEE_L + at] - j[CharacterRig.HIP_L + at])
		_aim(SHIN_L + at, j[CharacterRig.ANKLE_L + at] - j[CharacterRig.KNEE_L + at])
		_set_basis(FOOT_L + at, frame(j[CharacterRig.FOOT_L + i], j[CharacterRig.SOLE_L + i]))
		var arm := 0 if i == 0 else CLAVICLE_R - CLAVICLE_L
		var side := -1.0 if i == 0 else 1.0
		# Shoulders held up a little, not slumped; more, the higher the arm is raised (or the armpit
		# would stretch out flat).
		var clavicle_way := (_local_rest[CLAVICLE_L + arm] as Transform3D).basis.y
		var raised := (chest.basis.inverse() * (j[CharacterRig.ELBOW_L + at] - j[CharacterRig.SHOULDER_L + at])).normalized().y
		var shrug := SHRUG + RAISED_SHRUG * smoothstep(-0.2, 0.9, raised)
		_aim(CLAVICLE_L + arm, chest.basis * (Basis(Vector3.BACK, -side * shrug) * clavicle_way))
		_aim(UPPER_ARM_L + arm, j[CharacterRig.ELBOW_L + at] - j[CharacterRig.SHOULDER_L + at])
		_aim(FOREARM_L + arm, j[CharacterRig.WRIST_L + at] - j[CharacterRig.ELBOW_L + at])
		_global[ELBOW_MID_L + i] = _halfway(_global[UPPER_ARM_L + arm], _global[FOREARM_L + arm])
		if hands.is_empty():
			_aim(HAND_L + arm, Vector3.ZERO)
		else:
			_set_basis(HAND_L + arm, hands[i])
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
	_fold_head()


# Where first person folds the head to: into the neck's root, as posed, so that nothing stands up
# before the eyes looking down.
func _fold_head() -> void:
	if not _first_person:
		return
	var neck: Transform3D = _global[NECK_B]
	_look.set_shader_parameter(&"neck_point", neck.origin - neck.basis.y * 0.03)
	_look.set_shader_parameter(&"neck_up", neck.basis.y)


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

func _make_mesh(cloth: Color) -> void:
	_look = ShaderMaterial.new()
	_look.shader = BODY_SHADER
	_look.set_shader_parameter(&"skin", SKIN)
	_look.set_shader_parameter(&"cloth", cloth)
	_look.set_shader_parameter(&"hair", HAIR)
	_look.set_shader_parameter(&"shirt", cloth)
	_look.set_shader_parameter(&"trousers", TROUSERS)
	_mesh = _add_mesh(MESH, "Mesh")


## A mesh skinned to the skeleton, drawn with the body's look.
func _add_mesh(mesh: Mesh, called: String) -> MeshInstance3D:
	var shown := MeshInstance3D.new()
	shown.name = called
	shown.mesh = mesh
	shown.material_override = _look
	shown.gi_mode = GeometryInstance3D.GI_MODE_DISABLED   # or its colours would light the ground, even unseen
	shown.extra_cull_margin = 2.0   # the pose takes it out of its rest box
	if _mesh != null:
		shown.cast_shadow = _mesh.cast_shadow
	skeleton.add_child(shown)
	shown.skeleton = NodePath("..")
	return shown
