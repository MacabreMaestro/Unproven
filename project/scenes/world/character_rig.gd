class_name CharacterRig
extends Node3D
## A person's body over the character's collision capsule (Player, OtherPlayer): a HumanBody (one
## skinned mesh) whose joints are worked out here every frame. Nothing is animated by hand:
## - the legs step only while the keys move the character (Player.move_state: one byte, the same
##   on other machines), at the pace the keys ask for: walk, run, sprint, crouched. Being carried
##   (a moving deck, a vehicle, a fall, a push) moves no legs;
## - each foot is put on what is below it by a ray, and on the stones lying there (they have no
##   colliders), at most as far up or down as the character climbs without jumping
##   (CharacterSettings::step_height), and tilted to the slope. The hips drop to let a foot reach;
## - the head turns with the look; the body follows behind it, turning only once the head is
##   turned far, or to walk; when walking sideways the hips turn part of the way and the steps
##   to the side are shorter. Turning on the spot the feet shuffle round;
## - crouching, sliding down a slope, being in the air and swimming are poses the body moves into
##   and out of at a set rate, and the gait follows the pace smoothly, so nothing snaps;
## - the arms swing against the legs, bend more and the hands close a little when running; in the
##   water they paddle in front, and the legs kick.

const STEP_HEIGHT := 0.45        # CharacterSettings::step_height
const PELVIS := HumanBody.STANDING_PELVIS - 0.025   # standing, knees a little bent
const CROUCHED_PELVIS := 0.58
const SLIDING_PELVIS := 0.72
const CROUCHED_LEAN := 0.75      # radians forward
const POSE_RATE := 2.6           # 1/s: a pose (crouched, in the air) is reached in under half a second
const SWIM_RATE := 1.7
const TURN_RATE := 3.2           # rad/s at most, the body turning after the head
const TURN_EASE := 3.4           # 1/s: how quickly it closes the gap
const HEAD_TURN := 1.2           # radians the head turns from the body; further, the body has to come
const BODY_LAGS := 0.85          # radians the head turns before the body follows, standing still
const SWIM_PIVOT := 1.15         # m above the feet: the body turns about here to lie in the water
const RAY_WITHIN := 60.0         # m from the camera: feet on what is below them; further, on the flat

## A foot came down on the ground (for footprints, Tracks): where the middle of its sole is and the
## way the body faces, in the scene; how fast they go.
signal foot_down(left: bool, at: Vector3, heading: Vector3, speed: float)

enum { PELVIS_J, WAIST_J, NECK_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R,
	SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R, FRONT, HEAD_UP, HEAD_FRONT,
	FOOT_L, FOOT_R, SOLE_L, SOLE_R, JOINTS }

## The stones lying on the ground (they have no colliders): WorldView's terrain, set by the world.
static var stones: UnpTerrainView

var body: HumanBody
var _physics: UnpPhysicsWorld
var _yaw := 0.0                  # the body's, about the way up
var _yaw_speed := 0.0
var _turning := false            # catching up with the head
var _speed := 0.0                # the pace the legs go at, smoothed
var _shuffle := 0.0              # stepping round on the spot
var _way := Vector3.FORWARD      # the way it walks, in the body's frame
var _phase := 0.0                # of the gait, in cycles
var _ground := PackedFloat32Array([0.0, 0.0])   # under each foot, relative to the feet
var _slope: Array[Vector3] = [Vector3.UP, Vector3.UP]
var _crouch := 0.0
var _slide := 0.0
var _swim := 0.0
var _air := 0.0
var _kick := 0.0
var _paddle := 0.0
var _curl := 0.3
var _shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
var _started := false
var _swinging: Array[bool] = [false, false]
var _was_moving := false


## `cloth`: the colour of their underwear.
func setup(physics: UnpPhysicsWorld, cloth: Color) -> void:
	_physics = physics
	body = HumanBody.new()
	body.name = "Body"
	add_child(body)
	body.setup(cloth)


## Shown or not; with its shadow only (first person) or all of it.
func show_as(shown: bool, shadow: GeometryInstance3D.ShadowCastingSetting) -> void:
	visible = shown
	if shadow != _shadow:
		_shadow = shadow
		body.set_shadow(shadow)


func is_fully_shown() -> bool:
	return visible and _shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON


## Once a frame. `motion`: velocity over what they stand on, in the parent's frame (m/s), or
## Vector3.INF if not known (other players). `look_yaw`, `look_pitch`: where they look, about the
## parent's way up. `move`: Player.move_state.
func animate(delta: float, motion: Vector3, on_ground: bool, crouched: bool, swimming: bool, look_yaw: float, look_pitch: float, move: int) -> void:
	if not visible or delta <= 0.0:
		return
	var keys := move & Player.MOVING != 0
	var sliding := move & Player.SLIDING != 0 and on_ground and not swimming
	var walk_way := TAU * float(move & 15) / 16.0   # from the look
	if not _started:   # the first time: as it is, not turning or easing into it
		_yaw = look_yaw
		_crouch = 1.0 if crouched else 0.0
		_swim = 1.0 if swimming else 0.0
		_started = true

	# The pace the keys ask for; slower if something holds them back (uphill, a wall: down to 60 %).
	var pace: float = Player.PACES[clampi((move >> 5) & 3, 0, 2)] * (Player.CROUCHED_SPEED if crouched else 1.0)
	var wanted := pace if keys and not sliding else 0.0
	if wanted > 0.0 and motion != Vector3.INF:
		wanted = clampf(Vector2(motion.x, motion.z).length(), wanted * 0.6, wanted)
	_speed = move_toward(_speed, wanted, 11.0 * delta)

	_turn(delta, keys, walk_way, look_yaw, swimming)
	basis = Basis(Vector3.UP, _yaw)
	if keys:
		var travel := wrapf(look_yaw + walk_way - _yaw, -PI, PI)
		_way = Vector3(-sin(travel), 0.0, -cos(travel))

	_crouch = move_toward(_crouch, 1.0 if crouched and not swimming else 0.0, POSE_RATE * delta)
	_slide = move_toward(_slide, 1.0 if sliding else 0.0, POSE_RATE * delta)
	_swim = move_toward(_swim, 1.0 if swimming else 0.0, SWIM_RATE * delta)
	_air = move_toward(_air, 1.0 if not on_ground and not swimming else 0.0, POSE_RATE * 1.4 * delta)
	var head_turn := clampf(wrapf(look_yaw - _yaw, -PI, PI), -HEAD_TURN, HEAD_TURN)
	var rising := motion.y if motion != Vector3.INF else 0.0

	var land := _on_land(delta, rising, look_pitch, head_turn)
	var joints := land
	if _swim > 0.001:
		var water := _in_water(delta, _speed if keys else 0.0, look_pitch, head_turn)
		joints = PackedVector3Array()
		joints.resize(JOINTS)
		for i in JOINTS:
			joints[i] = land[i].lerp(water[i], _swim)
	var running := smoothstep(2.5, 6.0, _speed)
	_curl = move_toward(_curl, lerpf(lerpf(0.3, 0.95, running * (1.0 - _air)), 0.12, _swim), 2.0 * delta)
	body.pose(joints, _curl)


## The body turns after the head: standing still once the head is turned far, walking toward the
## way it walks (sideways: part of the way), always smoothly.
func _turn(delta: float, keys: bool, walk_way: float, look_yaw: float, swimming: bool) -> void:
	var behind := wrapf(look_yaw - _yaw, -PI, PI)
	var target := _yaw
	if keys:
		var hips := wrapf(walk_way, -PI, PI)
		if absf(hips) > PI * 0.5 + 0.3:   # backwards and to a side: the hips turn the other way
			hips = wrapf(hips - signf(hips) * PI, -PI, PI)
		target = look_yaw + clampf(hips, -PI * 0.5, PI * 0.5) * (0.45 if not swimming else 0.0)
		_turning = false
	else:
		if absf(behind) > BODY_LAGS:
			_turning = true
		if _turning:
			target = look_yaw
			if absf(behind) < 0.08:
				_turning = false
	var gap := wrapf(target - _yaw, -PI, PI)
	# The head can't turn further than HEAD_TURN: the body is pulled round with it.
	if absf(behind) > HEAD_TURN:
		_yaw = wrapf(look_yaw - signf(behind) * HEAD_TURN, -PI, PI)
		gap = 0.0
	var speed := clampf(gap * TURN_EASE, -TURN_RATE, TURN_RATE)
	_yaw_speed = move_toward(_yaw_speed, speed, 12.0 * delta)
	_yaw = wrapf(_yaw + _yaw_speed * delta, -PI, PI)
	# Turning on the spot, the feet step round.
	_shuffle = move_toward(_shuffle, 0.0 if keys else smoothstep(0.35, 1.4, absf(_yaw_speed)), 3.0 * delta)


# ------------------------------------------------------------------ on land

func _on_land(delta: float, rising: float, look_pitch: float, head_turn: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var speed := maxf(_speed, 0.9 * _shuffle)
	var moving := smoothstep(0.1, 0.9, speed) * (1.0 - _air) * (1.0 - _slide)
	var running := smoothstep(2.5, 6.0, _speed) * (1.0 - _crouch * 0.6)
	var stance := lerpf(0.62, 0.3, running)            # share of a cycle each foot is on the ground
	var steps := clampf(1.7 + 0.42 * speed, 1.7, 4.3)   # per second
	var cycle := 2.0 * speed / steps                    # metres per cycle (two steps)
	var reach := minf(stance * cycle * 0.5, 0.48)       # how far a foot goes ahead and behind
	var way := _way if _speed > 0.05 else Vector3.RIGHT
	reach *= lerpf(0.4, 1.0, absf(way.z))              # side steps are short
	_phase = fposmod(_phase + delta * steps * 0.5 * (1.0 - _air), 1.0)
	var lift := lerpf(0.09, 0.22, running) * (1.0 - 0.35 * _crouch) * (0.5 if _shuffle > _speed else 1.0)

	var lean := lerpf(0.03 + 0.12 * running * moving, CROUCHED_LEAN, _crouch)
	lean = lerpf(lean, 0.3, _slide)
	var chest_lean := lean + 0.08 * _crouch
	# The hips rise and fall with the steps: a little, the eyes already bob (Player).
	var bob := moving * lerpf(0.012, -0.018, running) * cos(TAU * 2.0 * (_phase - stance * 0.5)) * (1.0 - 0.5 * _crouch)

	var feet: Array[Vector3] = []
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var p := fposmod(_phase + 0.5 * i, 1.0)
		var along := 0.0
		var up := 0.0
		var swing := 0.0
		if p < stance:
			along = lerpf(reach, -reach, p / stance)
		else:
			swing = (p - stance) / (1.0 - stance)
			along = lerpf(-reach, reach, smoothstep(0.0, 1.0, swing))
			up = sin(PI * swing) * lift
		var apart := lerpf(0.085, 0.065, running)
		var at := Vector3(side * apart, 0.0, 0.0) + Vector3(way.x * 0.6, 0.0, way.z) * along * moving
		# Sliding: one foot ahead of the other, side on.
		at = at.lerp(Vector3(side * 0.12, 0.0, -side * 0.18), _slide)
		var below := _ground_below(at, i) if _air < 0.99 else 0.0
		_ground[i] = move_toward(_ground[i], below, 5.0 * delta)
		# A foot that comes down leaves a print; so do both when the walk stops.
		var planted := _air < 0.3 and _swim < 0.3 and _slide < 0.3
		if planted and ((_swinging[i] and swing == 0.0 and moving > 0.3) or (_was_moving and moving < 0.05)):
			foot_down.emit(i == 0, global_transform * Vector3(at.x, _ground[i], at.z - 0.05), global_basis * Vector3.FORWARD, _speed)
		_swinging[i] = swing > 0.0
		feet.append(at + Vector3(0.0, HumanBody.ANKLE + _ground[i] + up * moving, 0.0))
		var sole := _slope[i].lerp(Vector3.UP, clampf(up * moving / 0.05, 0.0, 1.0)).normalized()
		j[SOLE_L + i] = sole
		j[FOOT_L + i] = (Vector3.FORWARD - sole * Vector3.FORWARD.dot(sole)).normalized()   # flat on the slope
	if moving > 0.3:
		_was_moving = true
	elif moving < 0.05:
		_was_moving = false
	var pelvis_height := lerpf(lerpf(PELVIS - 0.035 * running, CROUCHED_PELVIS, _crouch), SLIDING_PELVIS, _slide) + bob
	pelvis_height += clampf(minf(_ground[0], _ground[1]), -STEP_HEIGHT, 0.0) * (1.0 - _air)
	var pelvis := Vector3(0.0, pelvis_height, 0.1 * _crouch)
	var spine := Basis(Vector3.RIGHT, -lean)
	var upper := Basis(Vector3.RIGHT, -chest_lean)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + spine * Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + upper * Vector3.UP * HumanBody.CHEST_LENGTH
	j[FRONT] = Vector3.FORWARD
	var nod := clampf(look_pitch + chest_lean, -0.8, 0.7) - chest_lean   # as far as the neck lets it
	var head := Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, nod)
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD

	# In the air the legs come up a little, one ahead of the other.
	var falling := clampf(-rising / 12.0, 0.0, 1.0)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var hip := pelvis + spine * Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		var tucked := hip + Vector3(0.0, -lerpf(0.66, 0.8, falling), side * lerpf(0.11, 0.04, falling))
		var ankle := feet[i].lerp(tucked, _air)
		var at := 0 if i == 0 else 3
		j[HIP_L + at] = hip
		var reach_to := hip + (ankle - hip).limit_length(HumanBody.THIGH + HumanBody.SHIN - 0.001)
		j[KNEE_L + at] = _knee(hip, reach_to, Vector3(side * 0.04, 0.0, -1.0))
		j[ANKLE_L + at] = reach_to
		j[FOOT_L + i] = j[FOOT_L + i].lerp(Vector3(0.0, -0.45, -0.9), _air * 0.6)

	# The arms swing against the legs, more and more bent the faster it goes.
	var swing_arms := moving * lerpf(0.25, 0.6, running) * (0.4 + 0.6 * absf(way.z)) * (0.3 if _shuffle > _speed else 1.0)
	var bend := lerpf(lerpf(0.22 + 1.1 * running + 0.5 * _crouch, 0.45, _air), 0.5, _slide)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + upper * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		var angle := side * swing_arms * cos(TAU * _phase) + 0.12 * running * moving + 0.4 * _crouch
		var out := 0.1
		angle = lerpf(lerpf(angle, 0.3 + 0.5 * falling, _air), 0.35 - side * 0.3, _slide)
		out = lerpf(lerpf(out, 0.5 + 0.6 * falling, _air), 0.75, _slide)
		var elbow := shoulder + upper * _arm(side, out, angle) * HumanBody.UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + upper * _arm(side, out * 0.4, angle + bend) * HumanBody.FOREARM
	return j


## What is below a place in the body's frame (stones too), as a height relative to the feet.
## Keeps the slope there for the foot (`_slope`).
func _ground_below(at: Vector3, foot: int) -> float:
	var camera := get_viewport().get_camera_3d()
	if _physics == null or camera == null or camera.global_position.distance_to(global_position) > RAY_WITHIN:
		_slope[foot] = Vector3.UP
		return 0.0
	var from := global_transform * Vector3(at.x, STEP_HEIGHT + 0.3, at.z)
	var to := global_transform * Vector3(at.x, -STEP_HEIGHT - 0.1, at.z)
	var hit := _physics.raycast(from, to, -1)
	if not hit.get("hit", false):
		_slope[foot] = Vector3.UP
		return 0.0
	var position: Vector3 = hit.position
	var height := (global_transform.affine_inverse() * position).y
	var normal := (global_basis.inverse() * (hit.normal as Vector3)).normalized()
	# On the ground itself (not a deck), a stone there lifts the foot.
	if is_instance_valid(stones) and absf(_physics.get_height_above_ground(position)) < 0.05:
		var place := _physics.to_world(position)
		var top := stones.get_stone_top(place[0], place[2])
		if top > 0.0:
			height += top
			normal = Vector3.UP
	_slope[foot] = _slope[foot].slerp(normal if normal.y > 0.5 else Vector3.UP, 0.3).normalized()
	return clampf(height, -STEP_HEIGHT, STEP_HEIGHT)


# ------------------------------------------------------------------ in the water

## Treading water when still; when swimming, lying forward with the head up, paddling with the
## hands in front and kicking.
func _in_water(delta: float, speed: float, look_pitch: float, head_turn: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var swimming := smoothstep(0.3, 1.2, speed)
	_kick = fposmod(_kick + delta * lerpf(0.8, 1.8, swimming), 1.0)
	_paddle = fposmod(_paddle + delta * lerpf(0.6, 1.3, swimming), 1.0)
	var lying := clampf(0.75 - look_pitch * 0.6, 0.35, 1.6)
	var tilt := lerpf(0.15, lying, swimming)
	var turn := Basis(Vector3.RIGHT, -tilt)
	var pivot := Vector3(0.0, SWIM_PIVOT, 0.0)
	var pelvis := Vector3(0.0, PELVIS, 0.0)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + Vector3.UP * HumanBody.CHEST_LENGTH
	j[FRONT] = Vector3.FORWARD
	var head := Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, clampf(tilt * 0.8 + look_pitch * 0.3, -0.3, 1.1))
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var k := TAU * (_kick + 0.5 * i)
		var hip := pelvis + Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		# Kicking like a frog that pedals: knees come up and push back; still, slow circles.
		var kicking := Vector3(side * 0.04, -0.7 + 0.1 * cos(k), 0.05 + 0.2 * sin(k))
		var treading := Vector3(side * 0.04, -0.66 + 0.07 * cos(k), -0.08 + 0.13 * sin(k))
		var ankle := hip + treading.lerp(kicking, swimming)
		var at := 0 if i == 0 else 3
		j[HIP_L + at] = hip
		j[KNEE_L + at] = _knee(hip, ankle, Vector3(side * 0.04, 0.0, -1.0))
		j[ANKLE_L + at] = ankle
		j[FOOT_L + i] = Vector3(0.0, -0.6, -0.8).normalized()
		j[SOLE_L + i] = Vector3(0.0, 0.8, -0.6).normalized()
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		# Dog paddle: each hand goes round in front of the chest, reaching and pulling, one after
		# the other. Treading: the hands sweep to and fro out in front.
		var round := TAU * (_paddle + 0.5 * i)
		var reach_out := lerpf(1.05, 1.35, swimming) + lerpf(0.2, 0.35, swimming) * sin(round)
		var bend := lerpf(1.0, 0.85, swimming) - lerpf(0.25, 0.45, swimming) * cos(round)
		var out := lerpf(0.45, 0.22, swimming) + 0.08 * cos(round)
		var elbow := shoulder + _arm(side, out, reach_out) * HumanBody.UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + _arm(side, out * 0.3, reach_out + bend) * HumanBody.FOREARM
	# The whole body turns about the chest to lie in the water.
	for i: int in [PELVIS_J, WAIST_J, NECK_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R, SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R]:
		j[i] = pivot + turn * (j[i] - pivot)
	for i: int in [FRONT, HEAD_UP, HEAD_FRONT, FOOT_L, FOOT_R, SOLE_L, SOLE_R]:
		j[i] = turn * j[i]
	return j


# ------------------------------------------------------------------ limbs

## The knee, for a hip and an ankle within reach, bending toward `pole`.
func _knee(hip: Vector3, ankle: Vector3, pole: Vector3) -> Vector3:
	var to := ankle - hip
	var way := to.normalized() if to.length_squared() > 1e-8 else Vector3.DOWN
	var thigh := HumanBody.THIGH
	var shin := HumanBody.SHIN
	var d := clampf(to.length(), 0.05, thigh + shin - 0.001)
	var cosine := clampf((thigh * thigh + d * d - shin * shin) / (2.0 * thigh * d), -1.0, 1.0)
	var bend := pole - way * pole.dot(way)
	bend = bend.normalized() if bend.length_squared() > 1e-8 else Vector3.FORWARD
	return hip + way * thigh * cosine + bend * thigh * sqrt(1.0 - cosine * cosine)


## The way an arm points: `angle` forward from hanging down, `out` to its side.
func _arm(side: float, out: float, angle: float) -> Vector3:
	return Vector3(side * out, -cos(angle), -sin(angle)).normalized()
