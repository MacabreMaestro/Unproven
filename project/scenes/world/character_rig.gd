class_name CharacterRig
extends Node3D
## A person's body over the character's collision capsule (Player, OtherPlayer, and later the
## people of the world): a HumanBody (one skinned mesh) whose joints are worked out here every
## frame. Nothing is animated by hand, and nothing but what every machine already knows is needed:
## where the character is, where it looks, whether it is on the ground, crouched or swimming, and
## Player.move_state (one byte: the way the keys move it, whether they do, the pace, sliding).
##
## Feet stand on things. A foot that comes down stays where it landed, held in the frame of what it
## landed on (the ground, a deck, a vehicle: whatever the ray under it hits, or a stone lying there,
## by the stone's own model), until it steps again. So on a moving deck or in a turning vehicle the
## feet go with it, and the legs only move when the body moves over it. How fast the body moves
## over what it stands on is measured in that same frame, so a person carried along takes no steps,
## and another machine's character steps just like the local one.
##
## The walk is one cycle that both legs share: each foot is down for part of it and swings through
## the rest, the right half a cycle after the left, so the legs always move as a pair. The cycle
## runs as fast as the body moves; each swing lands where the hip will be halfway through the
## foot's next stance. When the body stands still the cycle runs on only until both feet are back
## under the hips (after a walk, a push, a turn on the spot), then stops.
##
## - Feet follow the ground only a little: a foot lands at most FOOT_RISE above or below the slope
##   the body stands on, somewhere nearby that is within that, or at that limit. The body's own
##   height follows the capsule's smoothly, so steps and bumps don't jolt it.
## - It never steps sideways. Walking, the hips turn to face the way the keys move it (or, for keys
##   that go back, away from it: it walks backwards), quickly, on a spring that doesn't overshoot;
##   the neck turns the head to the look (nearly a right angle each way) and the chest eases into a
##   share of the turn between them. Standing, the hips follow once the look is far enough round.
## - Crouching, sliding, being in the air and swimming are poses it moves into and out of at a set
##   rate. Before a jump the knees bend (jump_crouch). A jump from a run keeps the stride in the
##   air, and the front foot lands first with the cycle going on from it; from standing, the legs
##   push off straight and hang. The arms swing with the cycle itself, so they move as smoothly as
##   it does.

const STEP_HEIGHT := 0.45        # CharacterSettings::step_height: how far below the body to look for ground
const PELVIS := HumanBody.STANDING_PELVIS   # at most: lower if the legs can't reach (their straight length)
const LEG := HumanBody.THIGH + HumanBody.SHIN
const WALK_DIP := 0.045          # m the hips are lower walking (knees softer), more running
const RUN_DIP := 0.08
const WALK_REACH := 0.75         # m a foot goes back under the body while it is down, walking
const RUN_REACH := 0.95
const CROUCHED_PELVIS := 0.47
const CROUCHED_BACK := 0.12      # m the hips go back, crouched, over the feet
const CROUCHED_LEAN := 0.45      # radians forward
const SLIDING_PELVIS := 0.72
const LEAST_LEG := 0.34          # m from hip to ankle at the least: the legs never fold into the body
const POSE_RATE := 2.6           # 1/s: a pose (crouched, sliding) is reached in under half a second
const SWIM_RATE := 1.7
const HEAD_TURN := 1.45          # radians the head turns from the chest at most (the neck, nearly a right angle)
const CHEST_TURN := 0.45         # and the chest from the hips
const CHEST_SHARE := 0.35        # of the look's turn from the hips that the chest takes
const BODY_FOLLOWS := 0.75       # radians the look is turned from the hips, standing, before they follow
const TURN_SPRING := 70.0        # 1/s^2: how hard the hips are pulled round standing (critically damped)
const WALK_SPRING := 220.0       # walking: the hips lead every change of the keys
const BACK_FROM := 1.85          # radians from the look: keys further round than this walk backwards
const CHEST_RATE := 9.0          # 1/s: how quickly the chest takes up its share between the hips and the look
const FEET_APART := 0.1          # metres from the middle to each foot, standing
const FOOT_DRIFT := 0.14         # metres a standing foot may be from its place before it steps
const SETTLE := 0.05             # or, once it has stood still SETTLE_TIME, this far
const SETTLE_TIME := 0.5
const FOOT_TURN := 0.6           # radians a standing foot may point away from the body
const REACH := 0.55              # metres a step reaches ahead (or aside) of the hip at most
const STEP_TIME := 0.3           # seconds a step takes, standing (turning on the spot, a push)
const FOOT_RISE := 0.1           # metres a foot lands above or below the slope the body stands on
const FOOT_LENGTH := 0.175       # ankle to toes, along the ground
const HEEL := 0.07               # the ankle, behind the middle of the sole
const MOUTH_GAIN := 7.0          # how far the mouth opens per unit of loudness (RMS) above QUIET
const QUIET := 0.012
const FEET_AHEAD := 0.06         # the middle of the soles, ahead of the hips, standing
const TOE_DROP := 0.07           # the toes' joint, below the ankle
const SWIM_PIVOT := 1.15         # m above the feet: the body turns about here to lie in the water
const RAY_WITHIN := 120.0        # m from the camera: feet on what is below them; further, on the flat
const TOE_OUT := 0.08            # radians each foot points outward
const BODY_LAG := 10.0           # 1/s: how quickly the body's height catches up with the capsule's
const MOST_LAG := 0.3            # m it may be behind

## A foot came down on something (footprints: Tracks): where the middle of its sole is and the way
## it points, in the scene; how fast they go.
signal foot_down(left: bool, at: Vector3, heading: Vector3, speed: float)

enum { PELVIS_J, WAIST_J, NECK_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R,
	SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R, FRONT, HEAD_UP, HEAD_FRONT,
	FOOT_L, FOOT_R, SOLE_L, SOLE_R, CHEST_FRONT, NECK_UP, NECK_FRONT, JOINTS }

## The world stands still (photo mode's pause): every body stays as it is, mid-step.
static var held := false

## The small things lying on the ground (stones have no colliders): WorldView's terrain, set by the world.
static var scatter: UnpTerrainView

## 0..1: how far into bending the knees for a jump (Player, the moment before it jumps).
var jump_crouch := 0.0


## One foot: where it stands, in the frame of what it stands on (`anchor`: a body, or -1 the
## scene), or where it is going.
class Foot:
	var planted := false         # false: not on anything (just started, in the air, swimming)
	var anchor := -1
	var at := Vector3.ZERO       # the middle of the sole, on the surface
	var way := Vector3.FORWARD   # where it points
	var normal := Vector3.UP     # of the surface under it
	var swinging := false
	var swing_from := 0.0        # the cycle's phase (this foot's) when it lifted
	var from_anchor := -1        # where the step started
	var from_at := Vector3.ZERO
	var from_way := Vector3.FORWARD
	var from_pitch := 0.0        # the heel was this far up (radians) when it lifted
	var from_local := Vector3.ZERO   # where it lifted, in the body's frame then
	var to_at := Vector3.ZERO    # where it lands (scene, worked out again every frame)
	var to_normal := Vector3.UP
	var to_anchor := -1
	var pitch := 0.0             # the heel up, this frame
	var loose := Vector3.ZERO    # not standing: where the ankle is, in the body's frame


var body: HumanBody
var _physics: UnpPhysicsWorld
var _feet: Array[Foot] = [Foot.new(), Foot.new()]
var _frames := {}                # anchor -> its transform this frame
var _yaw := 0.0                  # the hips', about the way up
var _yaw_speed := 0.0
var _backward := false           # walking backwards (the keys go back)
var _chest := 0.0                # the chest's turn from the hips, easing
var _duty := 0.58                # share of the cycle a foot is down, easing
var _arm_swing := 0.0            # how far the arms swing, easing
var _flight := 0.0               # 0..1: in the air from a run (the stride held), else hanging
var _air_time := 0.0             # s off the ground
var _was_free := false
var _turning := false            # standing: the hips catching up with the look
var _last_look := 0.0
var _anchor := -1                # what the body stands on
var _ground_normal := Vector3.UP # of what it stands on, in the body's frame
var _last_place := Vector3.INF   # where the body was last frame, in its anchor's frame
var _velocity := Vector3.ZERO    # over what it stands on, in the parent's frame, smoothed
var _phase := 0.0                # of the walk, in cycles; the left foot's (the right's is half a cycle on)
var _stepping := false           # the cycle runs
var _walk := 0.0                 # 0..1: how much it walks (the dip, the bob, the arms)
var _still := 0.0                # seconds it has stood still, not stepping or turning
var _recheck := 0.0              # seconds since the ground under the standing feet was looked at
var _speed := 0.0                # the pace the legs go at, smoothed
var _height := 0.0               # the body's height along the way up, behind the capsule's
var _dip := 0.0                  # m the hips give on landing, and how fast
var _dip_speed := 0.0
var _rising := 0.0               # m/s up, the last moment in the air
var _crouch := 0.0
var _slide := 0.0
var _swim := 0.0
var _air := 0.0
var _prepare := 0.0
var _kick := 0.0
var _paddle := 0.0
var _curl := 0.03
var _loud := 0.0                 # how far the voice would open the mouth, fading unless heard again
var _mouth := 0.0
var _shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
var _started := false


## `cloth`: the colour of their underwear.
func setup(physics: UnpPhysicsWorld, cloth: Color) -> void:
	_physics = physics
	body = HumanBody.new()
	body.name = "Body"
	add_child(body)
	body.setup(cloth)
	body.pose(standing_pose(), 0.03)   # never the model's T: standing until it is first moved


## A plain standing pose in the body's frame: what it shows before it is first moved.
static func standing_pose() -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var pelvis := Vector3(0.0, PELVIS - 0.005, 0.0)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + Basis(Vector3.RIGHT, -0.04) * Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + Basis(Vector3.RIGHT, -0.04) * Vector3.UP * HumanBody.CHEST_LENGTH
	for i: int in [FRONT, HEAD_FRONT, CHEST_FRONT, NECK_FRONT]:
		j[i] = Vector3.FORWARD
	j[HEAD_UP] = Vector3.UP
	j[NECK_UP] = Basis(Vector3.RIGHT, -0.08) * Vector3.UP
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var at := 0 if i == 0 else 3
		var hip := pelvis + Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		var ankle := Vector3(side * FEET_APART, HumanBody.ANKLE, HEEL - FEET_AHEAD)
		ankle = hip + (ankle - hip).limit_length(LEG - 0.0001)
		j[HIP_L + at] = hip
		j[KNEE_L + at] = _knee(hip, ankle, _toed(side))
		j[ANKLE_L + at] = ankle
		j[FOOT_L + i] = _toed(side)
		j[SOLE_L + i] = Vector3.UP
		var shoulder := j[NECK_J] + Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		var elbow := shoulder + _arm(side, 0.13, 0.04) * HumanBody.UPPER_ARM
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + _arm(side, 0.07, 0.25) * HumanBody.FOREARM
	return j


## Their voice, as loud as this (RMS of what was just heard or said): the mouth opens with it.
func hear(loudness: float) -> void:
	_loud = maxf(_loud, clampf((loudness - QUIET) * MOUTH_GAIN, 0.0, 1.0))


## Between the body's eyes, in the parent's frame, as last posed.
func eyes() -> Vector3:
	return transform * (body.transform * body.eyes())


## Shown or not; with its shadow only or all of it.
func show_as(shown: bool, shadow: GeometryInstance3D.ShadowCastingSetting) -> void:
	visible = shown
	if shadow != _shadow:
		_shadow = shadow
		body.set_shadow(shadow)


## Once a frame. `motion`: velocity over what they stand on, in the parent's frame (m/s), if known
## (the player); Vector3.INF to measure it here (everyone else). `look_yaw`, `look_pitch`: where
## they look, about the parent's way up. `move`: Player.move_state.
func animate(delta: float, motion: Vector3, on_ground: bool, crouched: bool, swimming: bool, look_yaw: float, look_pitch: float, move: int) -> void:
	if not visible or delta <= 0.0 or held:
		return
	var keys := move & Player.MOVING != 0
	var sliding := move & Player.SLIDING != 0 and on_ground and not swimming
	var up_now := global_position.dot(global_basis.y)
	if not _started:   # the first time: as it is, not turning or easing into it
		_yaw = look_yaw
		_last_look = look_yaw
		_crouch = 1.0 if crouched else 0.0
		_swim = 1.0 if swimming else 0.0
		_height = up_now
		_started = true
	_frames.clear()

	_crouch = move_toward(_crouch, 1.0 if crouched and not swimming else 0.0, POSE_RATE * delta)
	_slide = move_toward(_slide, 1.0 if sliding else 0.0, POSE_RATE * delta)
	_swim = move_toward(_swim, 1.0 if swimming else 0.0, SWIM_RATE * delta)
	var was_up := _air > 0.5
	_air = move_toward(_air, 1.0 if not on_ground and not swimming else 0.0, POSE_RATE * 1.6 * delta)
	_air_time = _air_time + delta if not on_ground and not swimming else 0.0
	# The knees bend for a jump; on the run, only a little (the stride carries it).
	_prepare = move_toward(_prepare, jump_crouch * (1.0 - 0.75 * smoothstep(2.3, 4.0, _speed)) if on_ground else 0.0, 10.0 * delta)

	_measure(delta, motion)
	var rising := motion.y if motion != Vector3.INF else _velocity.y
	if not on_ground:
		_rising = rising
	elif was_up and _air <= 0.5:   # landed: the knees give with the fall
		_dip_speed = -minf(maxf(-_rising, 0.0) * 0.4, 2.5)
	# The body's height follows the capsule's smoothly (it climbs steps at once); far off, it jumps.
	if absf(up_now - _height) > 1.0 or swimming:
		_height = up_now
	_height = lerpf(_height, up_now, 1.0 - exp(-(BODY_LAG if on_ground else 40.0) * delta))
	_height = clampf(_height, up_now - MOST_LAG, up_now + MOST_LAG)

	var moved := Vector2(_velocity.x, _velocity.z).length()
	var walking := (keys or moved > 0.3) and not sliding and _air < 0.5 and _swim < 0.5
	# The legs go as fast as the body really moves, but at least a little while the keys ask for
	# it (pushing against a wall still walks).
	var pace: float = Player.PACES[clampi((move >> 5) & 3, 0, 2)] * (Player.CROUCHED_SPEED if crouched else 1.0)
	_speed = move_toward(_speed, maxf(moved, pace * 0.35 if keys else 0.0) if walking else 0.0, 12.0 * delta)
	_walk = move_toward(_walk, 1.0 if walking and _speed > 0.2 else 0.0, 4.0 * delta)
	_turn(delta, keys and not sliding, TAU * float(move & 15) / 16.0, look_yaw, swimming)
	basis = Basis(Vector3.UP, _yaw)

	var look := wrapf(look_yaw - _yaw, -PI, PI)   # from the hips
	_still = _still + delta if not walking and not _stepping and absf(_yaw_speed) < 0.2 and _air == 0.0 else 0.0
	_recheck += delta
	if _recheck > 0.5 and not _stepping:
		_recheck = 0.0
		_settle()
	var land := _on_land(delta, walking, look, look_pitch)
	var joints := land
	if _swim > 0.001:
		var water := _in_water(delta, moved if keys else 0.0, look_pitch, look)
		joints = PackedVector3Array()
		joints.resize(JOINTS)
		for i in JOINTS:
			joints[i] = land[i].lerp(water[i], _swim)
	var running := smoothstep(2.3, 4.0, _speed)
	_curl = move_toward(_curl, lerpf(0.03, 0.08, running * (1.0 - _air)), 1.0 * delta)   # nearly flat
	body.pose(joints, _curl)
	# The mouth: opens quickly with the voice, shuts a little slower.
	_mouth = move_toward(_mouth, _loud, (14.0 if _loud > _mouth else 8.0) * delta)
	_loud = move_toward(_loud, 0.0, 10.0 * delta)
	body.set_mouth(_mouth)


# ------------------------------------------------------------------ what it stands on

## How fast the body goes over what it stands on (`_velocity`, the parent's frame), measured in
## that thing's frame unless given; and what that is (`_anchor`) and its slope.
func _measure(delta: float, motion: Vector3) -> void:
	var under := _probe(global_position + global_basis.y * 0.5, 0.5 + STEP_HEIGHT + 0.3)
	var anchor: int = under.anchor if under.hit else _anchor
	if under.hit and (under.normal as Vector3).dot(global_basis.y) > 0.6:
		_ground_normal = _ground_normal.lerp(global_basis.inverse() * (under.normal as Vector3), 1.0 - exp(-8.0 * delta)).normalized()
	var place := _frame(anchor).affine_inverse() * global_position
	var measured := Vector3.ZERO
	if anchor == _anchor and _last_place != Vector3.INF:
		if place.distance_to(_last_place) < 3.0:
			measured = get_parent().global_basis.inverse() * (_frame(anchor).basis * (place - _last_place)) / delta
		else:
			_let_go()   # moved far at once: put down again, wherever it is now
	_anchor = anchor
	_last_place = place
	var wanted := motion if motion != Vector3.INF else measured
	_velocity = _velocity.lerp(wanted, 1.0 - exp(-12.0 * delta))


## What is straight below `from` (in the scene) within `depth`: {hit, position, normal, anchor}.
## The anchor is the body hit, or -1 for the ground and what lies on it (stones, by their models).
func _probe(from: Vector3, depth: float) -> Dictionary:
	var down := -global_basis.y
	var hit := _physics.raycast(from, from + down * depth, -1)
	var found := {"hit": false, "anchor": -1}
	if hit.get("hit", false):
		var ground := absf(_physics.get_height_above_ground(hit.position)) < 0.05
		found = {"hit": true, "position": hit.position, "normal": hit.normal, "anchor": -1 if ground else int(hit.body_id)}
	if is_instance_valid(scatter) and (not found.hit or found.anchor == -1):
		var stone := scatter.cast_down_on_scatter(from, depth)
		if stone.get("hit", false) and (not found.hit or (stone.position as Vector3).dot(-down) > (found.position as Vector3).dot(-down)):
			found = {"hit": true, "position": stone.position, "normal": stone.normal, "anchor": -1}
	return found


## Where an anchor is this frame (the scene's own frame for -1, or a body that is gone).
func _frame(anchor: int) -> Transform3D:
	if anchor < 0:
		return Transform3D.IDENTITY
	if not _frames.has(anchor):
		_frames[anchor] = _physics.get_body_transform(anchor) if _physics.is_body_valid(anchor) else Transform3D.IDENTITY
	return _frames[anchor]


func _scene_of(anchor: int, at: Vector3) -> Vector3:
	return _frame(anchor) * at


## Both feet off whatever they stood on: put down again under the body when it next stands.
func _let_go() -> void:
	for foot in _feet:
		foot.planted = false
		foot.swinging = false
	_stepping = false


## Puts a foot down at a place in the scene, held by `anchor`.
func _plant(foot: Foot, at: Vector3, way: Vector3, normal: Vector3, anchor: int) -> void:
	var held_by := anchor if anchor < 0 or _physics.is_body_valid(anchor) else -1
	var back := _frame(held_by).affine_inverse()
	foot.planted = true
	foot.swinging = false
	foot.anchor = held_by
	foot.at = back * at
	foot.way = back.basis * way
	foot.normal = back.basis * normal


## Height of the slope the body stands on, at a place in its frame.
func _slope_at(local: Vector3) -> float:
	return -(_ground_normal.x * local.x + _ground_normal.z * local.z) / maxf(_ground_normal.y, 0.5)


## Where a foot should land, from a place in the body's frame (`home`: its place standing): on what
## is below it if that is within FOOT_RISE of the slope; else on what is nearer home that is; else
## at that limit. Too far from the camera to look, on the slope.
func _landing(foot: Foot, local: Vector3, home: Vector3) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera != null and camera.global_position.distance_to(global_position) < RAY_WITHIN:
		var first := {}
		for place: Vector3 in [local, local.lerp(home, 0.5), home]:
			var slope := _slope_at(place)
			var hit := _probe(global_transform * Vector3(place.x, slope + FOOT_RISE + 0.35, place.z), 2.0 * FOOT_RISE + 0.7)
			if not hit.hit:
				continue
			var height := (global_transform.affine_inverse() * (hit.position as Vector3)).y - slope
			if absf(height) <= FOOT_RISE:
				var normal: Vector3 = hit.normal if (hit.normal as Vector3).dot(global_basis.y) > 0.6 else global_basis.y
				foot.to_at = hit.position
				foot.to_normal = global_basis * _ground_normal.lerp(global_basis.inverse() * normal, 0.6).normalized()
				foot.to_anchor = hit.anchor
				return
			if first.is_empty():
				first = {"place": place, "height": height, "anchor": hit.anchor}
		if not first.is_empty():
			var place: Vector3 = first.place
			foot.to_at = global_transform * Vector3(place.x, _slope_at(place) + clampf(first.height, -FOOT_RISE, FOOT_RISE), place.z)
			foot.to_normal = global_basis * _ground_normal
			foot.to_anchor = first.anchor
			return
	foot.to_at = global_transform * Vector3(local.x, _slope_at(local), local.z)
	foot.to_normal = global_basis * _ground_normal
	foot.to_anchor = _anchor


# ------------------------------------------------------------------ turning

## The hips: standing, they follow the look once it is far enough round; walking, they turn part
## of the way toward the way it walks. On a critically damped spring; past what the chest and neck
## can take, the look drags them round.
func _turn(delta: float, keys: bool, walk_way: float, look_yaw: float, swimming: bool) -> void:
	var look_speed := wrapf(look_yaw - _last_look, -PI, PI) / delta
	_last_look = look_yaw
	var look := wrapf(look_yaw - _yaw, -PI, PI)
	var target := _yaw
	var spring := TURN_SPRING
	if keys and not swimming:
		# The hips face the way it goes; keys that go back walk backwards, the hips facing away
		# from it (a little either way of the line between, it keeps to what it was doing).
		var way := wrapf(walk_way, -PI, PI)
		_backward = absf(way) > BACK_FROM + (-0.15 if _backward else 0.15)
		target = look_yaw + (wrapf(way - signf(way) * PI, -PI, PI) if _backward else way)
		spring = WALK_SPRING
		_turning = false
	else:
		if absf(look) > BODY_FOLLOWS or keys:
			_turning = true
		if _turning:
			target = look_yaw
			if absf(look) < 0.04 and absf(_yaw_speed) < 0.3:
				_turning = false
	var step := minf(delta, 0.05)
	var off := wrapf(target - _yaw, -PI, PI)
	_yaw_speed += (spring * off - 2.0 * sqrt(spring) * _yaw_speed) * step
	_yaw = wrapf(_yaw + _yaw_speed * step, -PI, PI)
	# No further than the chest and neck can turn: past it, the hips go round with the look.
	look = wrapf(look_yaw - _yaw, -PI, PI)
	var most := HEAD_TURN + CHEST_TURN
	if absf(look) > most:
		_yaw = wrapf(look_yaw - signf(look) * most, -PI, PI)
		if signf(look_speed) == signf(look):
			_yaw_speed = look_speed


# ------------------------------------------------------------------ on land

func _on_land(delta: float, walking: bool, look: float, look_pitch: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var running := smoothstep(2.3, 4.0, _speed) * (1.0 - _crouch * 0.6)
	# Share of a cycle each foot is down; steps a second, as many as keep the way a foot goes back
	# under the body while it is down within the legs' reach.
	# Changing pace changes these slowly: the stride lengthens or shortens, it doesn't start over.
	_duty = move_toward(_duty, lerpf(lerpf(0.58, 0.3, running), 0.24, smoothstep(5.5, 7.5, _speed)), 1.2 * delta)
	var duty := _duty
	var body_velocity := Basis(Vector3.UP, -_yaw) * _velocity
	body_velocity.y = 0.0
	var sprinting := smoothstep(4.8, 7.5, _speed)
	# Shorter steps to the side (the legs would cross or do the splits) and crouched.
	var aside := absf(body_velocity.x) / maxf(body_velocity.length(), 0.01)
	var backward := clampf(body_velocity.z / maxf(body_velocity.length(), 0.01), 0.0, 1.0)
	var step_reach := lerpf(WALK_REACH, RUN_REACH, running) * lerpf(1.0, 0.45, aside) * lerpf(1.0, 0.7, backward) * lerpf(1.0, 0.5, _crouch)
	var steps := clampf(_speed * duty * 2.0 / step_reach, 1.6, 3.9)
	var cycle := 2.0 / steps if walking else STEP_TIME / (1.0 - duty)
	# Off the ground (more than a moment: not a bump), swimming or sliding, the feet let go.
	var free := _air_time > 0.06 or _swim > 0.6 or _slide > 0.5
	var flying := smoothstep(1.8, 3.5, body_velocity.length()) * (1.0 - _swim) * (1.0 - _slide)
	_flight = move_toward(_flight, flying if free else 0.0, 3.0 * delta)
	if free and not _was_free:
		_let_go()   # they land where they are then, not where they stood
	var landed := _was_free and not free
	_was_free = free

	# The cycle.
	var homes: Array[Vector3] = []
	for i in 2:
		homes.append(Vector3((-1.0 if i == 0 else 1.0) * lerpf(FEET_APART, 0.075, running), 0.0, -FEET_AHEAD))
	if free:
		_stepping = false
	else:
		for i in 2:
			if not _feet[i].planted:   # put down where it is
				var local := _feet[i].loose + Vector3.FORWARD * HEEL if _feet[i].loose != Vector3.ZERO else homes[i]   # the ankle's: the sole's middle
				_landing(_feet[i], Vector3(local.x, 0.0, local.z), homes[i])
				_plant(_feet[i], _feet[i].to_at, global_basis * _toed(-1.0 if i == 0 else 1.0), _feet[i].to_normal, _feet[i].to_anchor)
		if landed and walking:
			# Down from a jump on the way: the foot in front lands first and the cycle goes on
			# from it (the other is half a cycle on: still in its swing, running).
			var front := 0 if _feet[0].loose.z < _feet[1].loose.z else 1
			_phase = fposmod(-0.5 * front, 1.0)
			_stepping = true
			if 0.5 >= duty:
				_lift(1 - front, 0.5)
		if not _stepping:
			var need := [_needs_step(0, homes[0]), _needs_step(1, homes[1])]
			if walking or need[0] or need[1]:
				# The first step: the foot that is further out of place, or the one on the side it
				# goes to, or the one behind.
				var lead := 1
				var off: Array[float] = [_offset(0, homes[0]), _offset(1, homes[1])]
				if walking and body_velocity.length() > 0.2 and absf(off[0] - off[1]) < 0.05:
					var way := body_velocity.normalized()
					lead = 1 if way.x > 0.5 else 0 if way.x < -0.5 else (0 if _local_foot(0).dot(way) < _local_foot(1).dot(way) else 1)
				else:
					lead = 0 if off[0] > off[1] else 1
				_phase = fposmod(duty - 0.5 * lead, 1.0)
				_stepping = true
				_lift(lead, duty)
		if _stepping:
			var last := _phase
			_phase = fposmod(_phase + delta / cycle, 1.0)
			for i in 2:
				var p := fposmod(_phase + 0.5 * i, 1.0)
				var was := fposmod(last + 0.5 * i, 1.0)
				var foot := _feet[i]
				if foot.swinging:
					var left := 1.0 - (p - foot.swing_from) / maxf(1.0 - foot.swing_from, 0.05)
					if p < was:   # the swing is over: down
						left = 0.0
					# Where it lands: under where the hip will be halfway through its next stance.
					var ahead := body_velocity * (maxf(left, 0.0) * (1.0 - foot.swing_from) * cycle + (duty * cycle * 0.45 if walking else 0.0))
					ahead.x *= 0.7   # side steps are shorter
					var target := homes[i] + ahead.limit_length(REACH)
					var side := -1.0 if i == 0 else 1.0
					target.x = side * maxf(side * target.x, 0.05)   # never across the other
					_landing(foot, target, homes[i])
					if left <= 0.0:
						_plant(foot, foot.to_at, global_basis * _toed(side), foot.to_normal, foot.to_anchor)
						foot_down.emit(i == 0, foot.to_at, global_basis * _toed(side), _speed)
				elif walking and p >= duty and p < duty + 0.6 * (1.0 - duty):
					_lift(i, p)   # its turn (or the pace changed: it goes as soon as it can)
				elif not walking and p >= duty and (was < duty or p < was) and not _feet[1 - i].swinging and _needs_step(i, homes[i]):
					_lift(i, p)   # standing: only if it is out of place, and one foot at a time
			# Both down and in place, not walking: the cycle stops.
			if not walking and not _feet[0].swinging and not _feet[1].swinging and not _needs_step(0, homes[0]) and not _needs_step(1, homes[1]):
				_stepping = false

	# The hips: lower walking and crouched, bobbing with the steps; with the lower foot, and behind
	# the capsule's height when it climbs.
	var bob := _walk * lerpf(0.02, -0.025, running) * cos(TAU * 2.0 * (_phase - duty * 0.5)) * (1.0 - 0.5 * _crouch)
	var sway := _walk * lerpf(0.018, 0.006, running) * -cos(TAU * (_phase - duty * 0.5)) * (1.0 - _crouch)
	var turn_hips := _walk * 0.08 * -cos(TAU * (_phase - (1.0 + duty) * 0.5))
	_dip_speed += (-150.0 * _dip - 2.0 * sqrt(150.0) * _dip_speed) * minf(delta, 0.05)
	_dip += _dip_speed * minf(delta, 0.05)
	var height := lerpf(PELVIS - _walk * lerpf(WALK_DIP, RUN_DIP, running), CROUCHED_PELVIS + 0.1 * _walk, _crouch)
	height = lerpf(height, SLIDING_PELVIS, _slide) - 0.1 * _prepare + bob + _dip
	var feet: Array[Vector3] = []
	var soles: Array[Vector3] = []
	var ways: Array[Vector3] = []
	for i in 2:
		_foot_now(i, running, feet, soles, ways, free)
	if not free:
		# No higher than the legs reach straight down to the feet (standing: the knees straight; a
		# foot lower on a slope or a step: down to it), and at most 0.15 m lower for it.
		var straight := INF
		for i in 2:
			var side := -1.0 if i == 0 else 1.0
			var across := Vector2(sway + side * HumanBody.HIP_WIDTH - feet[i].x, CROUCHED_BACK * _crouch + 0.02 - feet[i].z).limit_length(0.12)
			straight = minf(straight, feet[i].y + sqrt((LEG - 0.0003) ** 2 - across.length_squared()) + HumanBody.HIP_DROP)
		height = clampf(straight, height - 0.15, height)
	height += _height - global_position.dot(global_basis.y)   # behind the capsule
	# Never so low that a leg folds up into the body.
	if not free:
		height = maxf(height, maxf(feet[0].y, feet[1].y) + HumanBody.HIP_DROP + LEAST_LEG)
	var lean := lerpf(0.04 + 0.1 * running * _walk, CROUCHED_LEAN - 0.15 * _walk, _crouch) + 0.15 * _prepare
	lean = lerpf(lean, 0.3, _slide)
	var pelvis := Vector3(sway, height, CROUCHED_BACK * _crouch + 0.04 * _prepare)
	var hips := Basis(Vector3.UP, turn_hips)
	var spine := hips * Basis(Vector3.RIGHT, -lean)
	# The chest: a share of the look's turn, back against the hips' swing; a little of its nod.
	_chest = lerpf(_chest, clampf(look * CHEST_SHARE, -CHEST_TURN, CHEST_TURN), 1.0 - exp(-CHEST_RATE * delta))
	var chest_turn := _chest - turn_hips * 0.7
	var chest_lean := lean + 0.06 * _crouch + clampf(-look_pitch, -0.4, 0.8) * 0.15
	var upper := Basis(Vector3.UP, chest_turn) * Basis(Vector3.RIGHT, -chest_lean)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + spine * Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + upper * Vector3.UP * HumanBody.CHEST_LENGTH
	j[FRONT] = hips * Vector3.FORWARD
	j[CHEST_FRONT] = upper * Vector3.FORWARD
	# The neck goes with the chest, but stands straighter when the body leans far (crouched), so
	# the head doesn't have to turn up so far on it.
	j[NECK_UP] = Basis(Vector3.UP, chest_turn) * Basis(Vector3.RIGHT, -chest_lean * 0.45 - 0.06) * Vector3.UP
	var head_turn := clampf(look - chest_turn, -HEAD_TURN, HEAD_TURN) + chest_turn
	# The neck points with the chest, but twists a little of the way with the head (the skin
	# between them would crease).
	j[NECK_FRONT] = Basis(Vector3.UP, lerpf(chest_turn, head_turn, 0.35)) * Vector3.FORWARD
	var nod := clampf(look_pitch + chest_lean, -0.7, 0.95) - chest_lean   # as far as the neck lets it
	var head := Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, nod)
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD

	# The legs. In the air they hang, pushed straight when going up fast, the knees giving a
	# little at the top, reaching down for the ground when falling.
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var hip := pelvis + spine * Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		var at := 0 if i == 0 else 3
		var ankle := feet[i]
		var way := ways[i]
		var sole := soles[i]
		if free:
			var stretch := clampf(absf(_rising) / 3.0, 0.0, 1.0)
			var hanging := hip + Vector3(side * 0.02, -lerpf(0.7, 0.79, stretch), lerpf(0.07, 0.02, stretch) + (-0.07 if i == 0 else 0.04))
			# From a run, the stride is held: the leg in front reaching, the one behind folded up.
			var ahead := _forward_of(i, duty)
			hanging = hanging.lerp(hip + Vector3(side * 0.02, -(0.66 + 0.06 * ahead), -0.3 * ahead), _flight)
			if _swim > 0.6 or _slide > 0.5:
				hanging = hip + Vector3(0.0, -0.78, 0.0)
				if _slide > 0.5:
					hanging = Vector3(side * 0.12, HumanBody.ANKLE, -side * 0.18)
			var foot := _feet[i]
			if foot.loose == Vector3.ZERO:
				foot.loose = ankle
			foot.loose = foot.loose.lerp(hanging, 1.0 - exp(-10.0 * delta))
			ankle = foot.loose
			var pointed := clampf(_rising / 3.0, 0.0, 1.0) * (1.0 - _slide) * (1.0 - _flight) + _flight * maxf(-_forward_of(i, duty), 0.0) * 0.6
			way = Vector3(side * 0.05, -0.15 - 0.55 * pointed, -1.0).normalized()
			sole = Vector3(0.0, 1.0, 0.15 + 0.55 * pointed).normalized()
		else:
			_feet[i].loose = ankle
			# Too far from the hip (the foot behind, the body risen): the heel comes up, the toes stay.
			var reach := LEG - 0.0001
			if hip.distance_to(ankle) > reach:
				var axis := sole.cross(way).normalized()
				var toe := ankle + way * FOOT_LENGTH - sole * TOE_DROP
				var low := 0.0
				var high := 1.1
				for k in 8:
					var mid := (low + high) * 0.5
					if hip.distance_to(toe + (ankle - toe).rotated(axis, mid)) > reach:
						low = mid
					else:
						high = mid
				ankle = toe + (ankle - toe).rotated(axis, high)
				way = way.rotated(axis, high)
				sole = sole.rotated(axis, high)
				_feet[i].pitch = high
			else:
				_feet[i].pitch = 0.0
		j[HIP_L + at] = hip
		var reach_to := hip + (ankle - hip).limit_length(LEG - 0.0001)
		# The knee bends the way the foot points.
		var pole := way * Vector3(1.0, 0.0, 1.0)
		j[KNEE_L + at] = _knee(hip, reach_to, pole if pole.length_squared() > 0.01 else Vector3.FORWARD)
		j[ANKLE_L + at] = reach_to
		j[SOLE_L + i] = sole
		j[FOOT_L + i] = way

	# The arms swing with the legs, each with the leg on the other side; more bent the faster it
	# goes, out a little from the hips.
	# They swing with the cycle (smooth whatever the feet do), each with the leg on the other side:
	# a little walking and jogging, more sprinting; held as they were in a jump from a run.
	var swinging_arms := _walk if not free else _flight
	_arm_swing = move_toward(_arm_swing, lerpf(0.28, 0.62, sprinting) * swinging_arms, 0.8 * delta)
	var bend := lerpf(lerpf(0.2 + (0.95 + 0.35 * sprinting) * running * _walk + 0.35 * _crouch, 0.5, _air * (1.0 - _flight)), 0.5, _slide)
	var falling := clampf(-_rising / 8.0, 0.0, 1.0) * _air
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + upper * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		var angle := _arm_swing * _forward_of(1 - i, duty) + 0.08 * running * _walk + 0.3 * _crouch - 0.5 * _prepare
		var out := 0.13
		angle = lerpf(lerpf(angle, 0.25 + 0.4 * falling, _air * (1.0 - _flight)), 0.35 - side * 0.3, _slide)
		out = lerpf(lerpf(out, 0.4 + 0.5 * falling, _air * (1.0 - _flight)), 0.75, _slide)
		var elbow := shoulder + upper * _arm(side, out, angle) * HumanBody.UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + upper * _arm(side, out * 0.5, angle + bend + maxf(angle, 0.0) * 0.4) * HumanBody.FOREARM
	return j


## How far forward leg `i` is in the cycle, -1 (behind) to 1 (in front), smoothly: in front as it
## lands, under the hip in the middle of its stance, behind as it lifts.
func _forward_of(i: int, duty: float) -> float:
	return cos(TAU * (fposmod(_phase + 0.5 * i, 1.0) - duty * 0.5 + 0.25))


## Lifts foot `i` off the ground now, at its phase `p`.
func _lift(i: int, p: float) -> void:
	var foot := _feet[i]
	foot.swinging = true
	foot.swing_from = minf(p, 0.95)
	foot.from_anchor = foot.anchor
	foot.from_at = foot.at
	foot.from_way = foot.way
	foot.from_pitch = foot.pitch
	foot.from_local = global_transform.affine_inverse() * _scene_of(foot.anchor, foot.at)


## Where foot `i` is this frame, in the body's frame: the ankle, the sole's way up and the way
## the foot points (appended to the arrays).
func _foot_now(i: int, running: float, feet: Array[Vector3], soles: Array[Vector3], ways: Array[Vector3], free: bool) -> void:
	var foot := _feet[i]
	var side := -1.0 if i == 0 else 1.0
	if free or not foot.planted:
		feet.append(foot.loose if foot.loose != Vector3.ZERO else Vector3(side * FEET_APART, HumanBody.ANKLE, HEEL - FEET_AHEAD))
		soles.append(Vector3.UP)
		ways.append(_toed(side))
		return
	var at: Vector3
	var way: Vector3
	var normal: Vector3
	var up := 0.0
	var pitch := 0.0
	if foot.swinging:
		var p := fposmod(_phase + 0.5 * i, 1.0)
		var s := clampf((p - foot.swing_from) / maxf(1.0 - foot.swing_from, 0.05), 0.0, 1.0)
		var t := smoothstep(0.0, 1.0, s)
		# Walking, the foot swings from where it left the ground; running, from where it left it
		# under the body, which has gone on since (it doesn't trail behind).
		var from := _scene_of(foot.from_anchor, foot.from_at).lerp(global_transform * foot.from_local, running)
		at = from.lerp(foot.to_at, t)
		way = _blend(_frame(foot.from_anchor).basis * foot.from_way, global_basis * _toed(side), t)
		normal = (global_basis.y).lerp(foot.to_normal, t * t).normalized()
		# Up over whatever is between: clear of both ends.
		# Running, the heel comes up high behind early in the swing, then the foot reaches forward.
		var lift := lerpf(0.06, 0.3, running) * (1.0 - 0.3 * _crouch) * (1.0 if _walk > 0.3 else 0.7)
		var climb := maxf(0.0, (foot.to_at - from).dot(global_basis.y))
		up = sin(PI * s) * (1.0 + 0.8 * running * (1.0 - s)) / (1.0 + 0.4 * running) * lift + climb * sin(PI * minf(s * 1.5, 1.0)) * 0.6
		pitch = foot.from_pitch * (1.0 - smoothstep(0.0, 0.5, s)) + 0.15 * sin(PI * s) * running
	else:
		at = _scene_of(foot.anchor, foot.at)
		way = _frame(foot.anchor).basis * foot.way
		normal = _frame(foot.anchor).basis * foot.normal
	var local := global_transform.affine_inverse() * at
	var sole := (global_basis.inverse() * normal).normalized()
	sole = sole.lerp(Vector3.UP, clampf(up / 0.05, 0.0, 1.0)).normalized()
	var forward := global_basis.inverse() * way
	forward = forward - sole * forward.dot(sole)
	forward = forward.normalized() if forward.length_squared() > 1e-6 else _toed(side)
	if pitch > 0.0:   # the heel still up from leaving the ground, or the toes down in a run's swing
		var axis := sole.cross(forward).normalized()
		forward = forward.rotated(axis, pitch)
		sole = sole.rotated(axis, pitch)
	feet.append(local + sole * HumanBody.ANKLE - forward * HEEL + Vector3.UP * up)
	soles.append(sole)
	ways.append(forward)


## The ground under a standing foot can change while it stands (finer ground loaded in, dug,
## built on): it goes down on it again where it is.
func _settle() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or camera.global_position.distance_to(global_position) > RAY_WITHIN:
		return
	for foot in _feet:
		if not foot.planted or foot.swinging:
			continue
		var at := _scene_of(foot.anchor, foot.at)
		var hit := _probe(at + global_basis.y * (FOOT_RISE + 0.2), 2.0 * FOOT_RISE + 0.4)
		if hit.hit and (hit.position as Vector3).distance_to(at) > 0.01:
			_plant(foot, hit.position, _frame(foot.anchor).basis * foot.way, _frame(foot.anchor).basis * foot.normal, hit.anchor)


## Whether standing foot `i` should step: out of place, or turned away from the body.
func _needs_step(i: int, home: Vector3) -> bool:
	var foot := _feet[i]
	if not foot.planted or foot.swinging:
		return false
	var way := global_basis.inverse() * (_frame(foot.anchor).basis * foot.way)
	var toed := _toed(-1.0 if i == 0 else 1.0)
	var turned := absf(Vector2(way.x, way.z).angle_to(Vector2(toed.x, toed.z)))
	var off := _offset(i, home)
	return off > FOOT_DRIFT or turned > FOOT_TURN or (_walk > 0.05 and off > 0.06) or (_still > SETTLE_TIME and off > SETTLE)


## Where standing foot `i` is, in the body's frame, on the level.
func _local_foot(i: int) -> Vector3:
	var at := global_transform.affine_inverse() * _scene_of(_feet[i].anchor, _feet[i].at)
	return Vector3(at.x, 0.0, at.z)


## How far a standing foot is from its place under the hip (0 for one that is stepping).
func _offset(i: int, home: Vector3) -> float:
	if _feet[i].swinging or not _feet[i].planted:
		return 0.0
	var at := _local_foot(i)
	return Vector2(at.x - home.x, at.z - home.z).length()


## Turns direction `a` toward `b` by `t` (0..1). Vector3.slerp loses its axis when the two are
## almost the same (an error each time); nearly opposite, it has none to turn about either.
static func _blend(a: Vector3, b: Vector3, t: float) -> Vector3:
	var na := a.normalized()
	var nb := b.normalized()
	var facing := na.dot(nb)
	if facing > 0.995 or facing < -0.995:
		var mixed := na.lerp(nb, t)
		return mixed.normalized() if mixed.length_squared() > 1e-6 else (na if t < 0.5 else nb)
	return na.slerp(nb, t).normalized()


## The way a foot points, in the body's frame: forward, a little out.
static func _toed(side: float) -> Vector3:
	return Vector3(side * sin(TOE_OUT), 0.0, -cos(TOE_OUT))


# ------------------------------------------------------------------ in the water

## Treading water when still; when swimming, lying forward with the head up, paddling with the
## hands in front and kicking.
func _in_water(delta: float, speed: float, look_pitch: float, look: float) -> PackedVector3Array:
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
	j[CHEST_FRONT] = Vector3.FORWARD
	j[NECK_UP] = Basis(Vector3.RIGHT, 0.35 * tilt) * Vector3.UP   # the head held up out of the water
	j[NECK_FRONT] = Vector3.FORWARD
	var head := Basis(Vector3.UP, clampf(look, -HEAD_TURN, HEAD_TURN)) * Basis(Vector3.RIGHT, clampf(tilt * 0.8 + look_pitch * 0.3, -0.3, 1.1))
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
	for i: int in [FRONT, HEAD_UP, HEAD_FRONT, FOOT_L, FOOT_R, SOLE_L, SOLE_R, CHEST_FRONT, NECK_UP, NECK_FRONT]:
		j[i] = turn * j[i]
	return j


# ------------------------------------------------------------------ limbs

## The knee, for a hip and an ankle within reach, bending toward `pole`.
static func _knee(hip: Vector3, ankle: Vector3, pole: Vector3) -> Vector3:
	var to := ankle - hip
	var way := to.normalized() if to.length_squared() > 1e-8 else Vector3.DOWN
	var thigh := HumanBody.THIGH
	var shin := HumanBody.SHIN
	var d := clampf(to.length(), 0.05, thigh + shin - 0.00005)
	var cosine := clampf((thigh * thigh + d * d - shin * shin) / (2.0 * thigh * d), -1.0, 1.0)
	var bend := pole - way * pole.dot(way)
	bend = bend.normalized() if bend.length_squared() > 1e-8 else Vector3.FORWARD
	return hip + way * thigh * cosine + bend * thigh * sqrt(1.0 - cosine * cosine)


## The way an arm points: `angle` forward from hanging down, `out` to its side.
static func _arm(side: float, out: float, angle: float) -> Vector3:
	return Vector3(side * out, -cos(angle), -sin(angle)).normalized()
