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
## - Walking (the keys move it): the feet step in turn, at the pace the keys ask for and as far as
##   the body really moves; each step lands where the hip will be halfway through the next stance,
##   on whatever is there, at most the step height up or down.
## - Standing: a foot left behind (pushed, carried off, the body turned away from it) steps back
##   under the hip, one foot at a time; turning on the spot the feet step round.
## - The head turns with the look. Standing, the body turns after it once it is turned a little;
##   turning fast, the head goes as far as the neck lets it and drags the body round. Walking, the
##   hips turn part of the way toward the way it walks.
## - Crouching, sliding, being in the air and swimming are poses it moves into and out of at a set
##   rate; in the air the feet let go, and land again where they are.

const STEP_HEIGHT := 0.45        # CharacterSettings::step_height
const PELVIS := HumanBody.STANDING_PELVIS - 0.025   # standing, knees a little bent
const CROUCHED_PELVIS := 0.58
const SLIDING_PELVIS := 0.72
const CROUCHED_LEAN := 0.75      # radians forward
const POSE_RATE := 2.6           # 1/s: a pose (crouched, in the air) is reached in under half a second
const SWIM_RATE := 1.7
const HEAD_TURN := 1.15          # radians the head turns from the body; further, it drags the body round
const BODY_FOLLOWS := 0.4        # radians the head turns before the body comes after it, standing
const TURN_EASE := 7.0           # 1/s: how quickly the body closes the gap to where it should face
const TURN_RATE := 8.0           # rad/s at most, catching up
const TURN_SMOOTH := 40.0        # rad/s^2: how quickly that speed changes
const FEET_APART := 0.09         # metres from the middle to each foot, standing
const FOOT_DRIFT := 0.2          # metres a standing foot may be from its place before it steps
const FOOT_TURN := 0.7           # radians a standing foot may point away from the body
const REACH := 0.5               # metres a step reaches ahead (or aside) of the hip at most
const STEP_TIME := 0.32          # seconds a step on the spot takes
const SWIM_PIVOT := 1.15         # m above the feet: the body turns about here to lie in the water
const RAY_WITHIN := 120.0        # m from the camera: feet on what is below them; further, on the flat
const TOE_OUT := 0.1             # radians each foot points outward

## A foot came down on something (footprints: Tracks): where the middle of its sole is and the way
## it points, in the scene; how fast they go.
signal foot_down(left: bool, at: Vector3, heading: Vector3, speed: float)

enum { PELVIS_J, WAIST_J, NECK_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R,
	SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R, FRONT, HEAD_UP, HEAD_FRONT,
	FOOT_L, FOOT_R, SOLE_L, SOLE_R, JOINTS }

## The world stands still (photo mode's pause): every body stays as it is, mid-step.
static var held := false

## The small things lying on the ground (stones have no colliders): WorldView's terrain, set by the world.
static var scatter: UnpTerrainView


## One foot: where it stands, in the frame of what it stands on (`anchor`: a body, or -1 the
## scene), or where it is going.
class Foot:
	var planted := false         # false: not on anything (just started, in the air, swimming)
	var anchor := -1
	var at := Vector3.ZERO       # the middle of the sole, on the surface
	var way := Vector3.FORWARD   # where it points
	var normal := Vector3.UP     # of the surface under it
	var swing := -1.0            # 0..1 while stepping; -1 standing
	var swing_time := 0.3        # seconds this step takes
	var from_anchor := -1        # where the step started
	var from_at := Vector3.ZERO
	var from_way := Vector3.FORWARD
	var to_at := Vector3.ZERO    # where it lands (scene, worked out again every frame)
	var to_normal := Vector3.UP
	var to_anchor := -1
	var gait := false            # a step of the walk (or one to stand right)


var body: HumanBody
var _physics: UnpPhysicsWorld
var _feet: Array[Foot] = [Foot.new(), Foot.new()]
var _frames := {}                # anchor -> its transform this frame
var _yaw := 0.0                  # the body's, about the way up
var _yaw_speed := 0.0
var _turning := false            # standing: catching up with the head
var _last_look := 0.0
var _anchor := -1                # what the body stands on
var _last_place := Vector3.INF   # where the body was last frame, in its anchor's frame
var _velocity := Vector3.ZERO    # over what it stands on, in the parent's frame, smoothed
var _speed := 0.0                # the pace the legs go at, smoothed
var _way := Vector3.FORWARD      # the way it walks, in the body's frame, smoothed
var _phase := 0.0                # of the walk, in cycles (two steps)
var _walking := 0.0              # 0..1: how much it walks (for the arms and the bob)
var _crouch := 0.0
var _slide := 0.0
var _swim := 0.0
var _air := 0.0
var _kick := 0.0
var _paddle := 0.0
var _curl := 0.3
var _shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
var _started := false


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


## Once a frame. `motion`: velocity over what they stand on, in the parent's frame (m/s), if known
## (the player); Vector3.INF to measure it here (everyone else). `look_yaw`, `look_pitch`: where
## they look, about the parent's way up. `move`: Player.move_state.
func animate(delta: float, motion: Vector3, on_ground: bool, crouched: bool, swimming: bool, look_yaw: float, look_pitch: float, move: int) -> void:
	if not visible or delta <= 0.0 or held:
		return
	var keys := move & Player.MOVING != 0
	var sliding := move & Player.SLIDING != 0 and on_ground and not swimming
	if not _started:   # the first time: as it is, not turning or easing into it
		_yaw = look_yaw
		_last_look = look_yaw
		_crouch = 1.0 if crouched else 0.0
		_swim = 1.0 if swimming else 0.0
		_started = true
	_frames.clear()

	_crouch = move_toward(_crouch, 1.0 if crouched and not swimming else 0.0, POSE_RATE * delta)
	_slide = move_toward(_slide, 1.0 if sliding else 0.0, POSE_RATE * delta)
	_swim = move_toward(_swim, 1.0 if swimming else 0.0, SWIM_RATE * delta)
	_air = move_toward(_air, 1.0 if not on_ground and not swimming else 0.0, POSE_RATE * 1.4 * delta)

	_measure(delta, motion)
	var walking := keys and not sliding and _air < 0.5 and _swim < 0.5
	# The pace the keys ask for; the legs go as fast as the body really moves, but at least a
	# little (pushing against a wall still walks).
	var pace: float = Player.PACES[clampi((move >> 5) & 3, 0, 2)] * (Player.CROUCHED_SPEED if crouched else 1.0)
	var moved := Vector2(_velocity.x, _velocity.z).length()
	_speed = move_toward(_speed, clampf(moved, pace * 0.35, pace * 1.2) if walking else 0.0, 9.0 * delta)
	_walking = move_toward(_walking, 1.0 if walking else 0.0, 4.0 * delta)
	_turn(delta, keys, TAU * float(move & 15) / 16.0, look_yaw, swimming)
	basis = Basis(Vector3.UP, _yaw)
	if keys:   # the way it walks, eased so a change of keys doesn't snap
		var travel := wrapf(look_yaw + TAU * float(move & 15) / 16.0 - _yaw, -PI, PI)
		_way = _blend(_way, Vector3(-sin(travel), 0.0, -cos(travel)), 1.0 - exp(-10.0 * delta))

	var head_turn := clampf(wrapf(look_yaw - _yaw, -PI, PI), -HEAD_TURN, HEAD_TURN)
	var land := _on_land(delta, walking, look_pitch, head_turn, motion.y if motion != Vector3.INF else _velocity.y)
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


# ------------------------------------------------------------------ what it stands on

## How fast the body goes over what it stands on (`_velocity`, the parent's frame), measured in
## that thing's frame unless given; and what that is (`_anchor`).
func _measure(delta: float, motion: Vector3) -> void:
	var under := _probe(global_position + global_basis.y * 0.5, 0.5 + STEP_HEIGHT + 0.3)
	var anchor: int = under.anchor if under.hit else _anchor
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
		foot.swing = -1.0


## Puts a foot down at a place in the scene, held by `anchor`.
func _plant(foot: Foot, at: Vector3, way: Vector3, normal: Vector3, anchor: int) -> void:
	var held := anchor if anchor < 0 or _physics.is_body_valid(anchor) else -1
	var back := _frame(held).affine_inverse()
	foot.planted = true
	foot.swing = -1.0
	foot.anchor = held
	foot.at = back * at
	foot.way = back.basis * way
	foot.normal = back.basis * normal


## Where a foot should land, from a place in the body's frame: on what is below it, or on the
## body's own level if nothing is (or it is too far from the camera to look).
func _landing(foot: Foot, local: Vector3) -> void:
	var top := global_transform * Vector3(local.x, STEP_HEIGHT + 0.3, local.z)
	var camera := get_viewport().get_camera_3d()
	if camera != null and camera.global_position.distance_to(global_position) < RAY_WITHIN:
		var hit := _probe(top, 2.0 * STEP_HEIGHT + 0.4)
		if hit.hit:
			foot.to_at = hit.position
			foot.to_normal = hit.normal if (hit.normal as Vector3).dot(global_basis.y) > 0.5 else global_basis.y
			foot.to_anchor = hit.anchor
			return
	foot.to_at = global_transform * Vector3(local.x, 0.0, local.z)
	foot.to_normal = global_basis.y
	foot.to_anchor = _anchor


# ------------------------------------------------------------------ turning

## The head turns with the look; the body comes after it (see the class description).
func _turn(delta: float, keys: bool, walk_way: float, look_yaw: float, swimming: bool) -> void:
	var look_speed := wrapf(look_yaw - _last_look, -PI, PI) / delta
	_last_look = look_yaw
	var neck := wrapf(look_yaw - _yaw, -PI, PI)
	var target := _yaw
	if keys:
		var hips := wrapf(walk_way, -PI, PI)
		if absf(hips) > PI * 0.5 + 0.3:   # backwards and to a side: the hips turn the other way
			hips = wrapf(hips - signf(hips) * PI, -PI, PI)
		target = look_yaw + clampf(hips, -PI * 0.5, PI * 0.5) * (0.45 if not swimming else 0.0)
		_turning = false
	else:
		if absf(neck) > BODY_FOLLOWS:
			_turning = true
		if _turning:
			target = look_yaw
			if absf(neck) < 0.05:
				_turning = false
	var wanted := clampf(wrapf(target - _yaw, -PI, PI) * TURN_EASE, -TURN_RATE, TURN_RATE)
	_yaw_speed = move_toward(_yaw_speed, wanted, TURN_SMOOTH * delta)
	_yaw = wrapf(_yaw + _yaw_speed * delta, -PI, PI)
	# The neck turns no further: past it, the body goes round with the head, as fast.
	neck = wrapf(look_yaw - _yaw, -PI, PI)
	if absf(neck) > HEAD_TURN:
		_yaw = wrapf(look_yaw - signf(neck) * HEAD_TURN, -PI, PI)
		if signf(look_speed) == signf(neck):
			_yaw_speed = look_speed


# ------------------------------------------------------------------ on land

func _on_land(delta: float, walking: bool, look_pitch: float, head_turn: float, rising: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var running := smoothstep(2.5, 6.0, _speed) * (1.0 - _crouch * 0.6)
	var stance := lerpf(0.62, 0.3, running)                        # share of a cycle each foot is down
	var steps := clampf(1.7 + 0.42 * _speed, 1.7, 4.3)             # per second
	var cycle := 2.0 / steps                                        # seconds for two steps
	if walking:
		_phase = fposmod(_phase + delta / cycle, 1.0)
	var lift := lerpf(0.09, 0.2, running) * (1.0 - 0.35 * _crouch)
	var lean := lerpf(0.03 + 0.12 * running * _walking, CROUCHED_LEAN, _crouch)
	lean = lerpf(lean, 0.3, _slide)
	var chest_lean := lean + 0.08 * _crouch
	# The hips rise and fall with the steps: a little, the eyes already bob (Player).
	var bob := _walking * lerpf(0.012, -0.018, running) * cos(TAU * 2.0 * (_phase - stance * 0.5)) * (1.0 - 0.5 * _crouch)
	var body_velocity := Basis(Vector3.UP, -_yaw) * _velocity
	body_velocity.y = 0.0
	var free := _air > 0.6 or _swim > 0.6 or _slide > 0.5

	# Where each foot is, in the body's frame.
	var feet: Array[Vector3] = []
	var soles: Array[Vector3] = []
	var ways: Array[Vector3] = []
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var foot := _feet[i]
		var apart := lerpf(FEET_APART, 0.07, running)
		var rest := Vector3(side * apart, 0.0, 0.0)
		if free:
			# Not standing on anything: as the pose has them (sliding: one ahead of the other).
			foot.planted = false
			foot.swing = -1.0
			feet.append(rest.lerp(Vector3(side * 0.12, 0.0, -side * 0.18), _slide) + Vector3.UP * HumanBody.ANKLE)
			soles.append(Vector3.UP)
			ways.append(Vector3.FORWARD)
			continue
		if not foot.planted:   # put down where it is
			_landing(foot, rest)
			_plant(foot, foot.to_at, global_basis * _toed(side), foot.to_normal, foot.to_anchor)
		_step_or_stand(foot, i, walking, rest, body_velocity, stance, cycle, delta)
		# Where it is now, in the scene.
		var at: Vector3
		var way: Vector3
		var normal: Vector3
		var up := 0.0
		if foot.swing >= 0.0:
			var t := smoothstep(0.0, 1.0, foot.swing)
			var from := _scene_of(foot.from_anchor, foot.from_at)
			at = from.lerp(foot.to_at, t)
			way = _frame(foot.from_anchor).basis * foot.from_way
			way = _blend(way, global_basis * _toed(side), t)
			normal = global_basis.y.lerp(foot.to_normal, t * t)
			# Up over whatever is between: clear of both ends.
			var climb := maxf(0.0, (foot.to_at - from).dot(global_basis.y))
			up = sin(PI * foot.swing) * (lift if foot.gait else lift * 0.6) + climb * sin(PI * minf(foot.swing * 1.5, 1.0)) * 0.5
		else:
			at = _scene_of(foot.anchor, foot.at)
			way = _frame(foot.anchor).basis * foot.way
			normal = _frame(foot.anchor).basis * foot.normal
		var local := global_transform.affine_inverse() * at
		var sole := (global_basis.inverse() * normal).normalized()
		sole = sole.lerp(Vector3.UP, clampf(up / 0.05, 0.0, 1.0)).normalized()
		feet.append(local + Vector3.UP * (HumanBody.ANKLE + up))
		soles.append(sole)
		var forward := global_basis.inverse() * way
		forward = (forward - sole * forward.dot(sole))
		ways.append(forward.normalized() if forward.length_squared() > 1e-6 else Vector3.FORWARD)

	var pelvis_height := lerpf(lerpf(PELVIS - 0.035 * running, CROUCHED_PELVIS, _crouch), SLIDING_PELVIS, _slide) + bob
	# Down to the lower foot when it stands lower than the body's feet (a step down, a slope).
	pelvis_height += clampf(minf(feet[0].y, feet[1].y) - HumanBody.ANKLE, -STEP_HEIGHT, 0.0) * (1.0 - _air)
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
		# The knee bends the way the foot points, a little out.
		var pole := ways[i] * Vector3(1.0, 0.0, 1.0) + Vector3(side * 0.04, 0.0, 0.0)
		j[KNEE_L + at] = _knee(hip, reach_to, pole if pole.length_squared() > 0.01 else Vector3.FORWARD)
		j[ANKLE_L + at] = reach_to
		j[SOLE_L + i] = soles[i]
		j[FOOT_L + i] = ways[i].lerp(Vector3(0.0, -0.45, -0.9), _air * 0.6).normalized()

	# The arms swing against the legs, more and more bent the faster it goes.
	var swing_arms := _walking * lerpf(0.25, 0.6, running) * (0.4 + 0.6 * absf(_way.z))
	var bend := lerpf(lerpf(0.22 + 1.1 * running + 0.5 * _crouch, 0.45, _air), 0.5, _slide)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + upper * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		var angle := side * swing_arms * cos(TAU * _phase) + 0.12 * running * _walking + 0.4 * _crouch
		var out := 0.1
		angle = lerpf(lerpf(angle, 0.3 + 0.5 * falling, _air), 0.35 - side * 0.3, _slide)
		out = lerpf(lerpf(out, 0.5 + 0.6 * falling, _air), 0.75, _slide)
		var elbow := shoulder + upper * _arm(side, out, angle) * HumanBody.UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + upper * _arm(side, out * 0.4, angle + bend) * HumanBody.FOREARM
	return j


## Lifts a foot when it is its turn in the walk, or when standing it has been left out of place;
## carries a lifted foot on toward where it should land, and puts it down there.
func _step_or_stand(foot: Foot, i: int, walking: bool, rest: Vector3, body_velocity: Vector3, stance: float, cycle: float, delta: float) -> void:
	var other := _feet[1 - i]
	var side := -1.0 if i == 0 else 1.0
	if foot.swing < 0.0:
		var p := fposmod(_phase + 0.5 * i, 1.0)
		var start := false
		var off := _offset(foot, i)
		if walking:
			# Its turn: the first moment of its swing in the cycle (running, both are up for a moment).
			start = p >= stance and p - stance < delta / cycle * 1.5
			foot.swing_time = (1.0 - stance) * cycle
			foot.gait = true
		elif other.swing < 0.0:
			# Standing: out of place, or turned away from the body, it steps back; and when the walk
			# has just stopped, the feet come together.
			var way := global_basis.inverse() * (_frame(foot.anchor).basis * foot.way)
			var turned := absf(Vector2(way.x, way.z).angle_to(Vector2(_toed(side).x, _toed(side).z)))
			var worse := off >= _offset(other, 1 - i)
			start = worse and (off > FOOT_DRIFT or turned > FOOT_TURN or (_walking > 0.0 and off > 0.08))
			foot.swing_time = STEP_TIME
			foot.gait = false
		# Dragged far off (carried, pushed): it steps now, whatever the walk says.
		if not start and other.swing < 0.0 and off > REACH + 0.25:
			start = true
			foot.swing_time = STEP_TIME
		if start:
			foot.swing = 0.0
			foot.from_anchor = foot.anchor
			foot.from_at = foot.at
			foot.from_way = foot.way
	if foot.swing < 0.0:
		return
	foot.swing = minf(foot.swing + delta / maxf(foot.swing_time, 0.05), 1.0)
	# Where it lands: under where the hip will be halfway through its next stance.
	var left := (1.0 - foot.swing) * foot.swing_time
	var ahead := body_velocity * (left + (stance * cycle * 0.5 if foot.gait else 0.0))
	ahead.x *= 0.6   # side steps are shorter
	_landing(foot, rest + ahead.limit_length(REACH))
	if foot.swing >= 1.0:
		_plant(foot, foot.to_at, global_basis * _toed(side), foot.to_normal, foot.to_anchor)
		foot_down.emit(i == 0, foot.to_at, global_basis * _toed(side), _speed)


## How far a standing foot is from its place under the hip (0 for one that is stepping).
func _offset(foot: Foot, i: int) -> float:
	if foot.swing >= 0.0 or not foot.planted:
		return 0.0
	var side := -1.0 if i == 0 else 1.0
	var at := global_transform.affine_inverse() * _scene_of(foot.anchor, foot.at)
	return Vector2(at.x - side * FEET_APART, at.z).length()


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
