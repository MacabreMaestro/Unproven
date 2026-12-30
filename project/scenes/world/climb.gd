class_name Climb
extends Node
## Ladders and ledges. While climbing, the character is held where this puts it, every physics step
## (UnpPhysicsWorld.hold_character), in the frame of what it holds: a vehicle carries it however fast
## it goes and however it turns, and gravity and walking don't move it meanwhile. Its capsule lies
## along the ladder, so it is as narrow at any angle (through a hatch).
##
## Ladders are the parts with a "ladder" kind (grab handles, wide ones, ladders of rails); they touch
## nothing. Looking at one within reach, "use" takes hold of it. The grips in line with it on the same
## body (the same way out, on the same wall, each at most a cube above the last and at most two to its
## side) are one ladder. With three or more grips, or two a cube apart, it is climbed: forward up,
## back down, Jump lets go (with a push away from it). Otherwise it is only something to pull up on.
##   - Grips one above the other: a rung of every two, hand over hand (CharacterRig climbs them).
##   - Handles all in one narrow line: both hands on one, then both feet.
##   - Handles to either side in turn: each hand and foot on those of its side.
## Climbing starts head up: grips are the same either way up, so a ladder upside down is climbed the
## other way along it.
##
## At the top (or holding something too short to climb) they pull themselves up over it, where there
## is room to stand; the same as from a ledge grabbed in the air: jumping or falling toward a wall
## (forward held) whose top is LEDGE_LOW to LEDGE_HIGH above the feet.

enum { NONE, NARROW, WIDE, STAGGERED, MANTLE }   # how they hold on (CharacterRig.climb)

const STANDOFF := 0.25    # m from a ladder's grips out to the feet (the capsule's middle)
const GRIP_OUT := 0.12    # m from the wall out to a ladder's grips (parts.cpp: 0.6 of a cube)
const HANDS := 1.4        # m above the feet: the lowest a hand holds a rung (CharacterRig)
const UP_SPEED := 0.7     # m/s along a ladder
const DOWN_SPEED := 0.9
const SETTLE := 0.3       # s from where they were to their place on the ladder
const ABOVE := 2.05       # cubes from one grip of a ladder to the next, at most (one cube between)
const ASIDE := 2.1        # cubes a grip may be to the side of the one below it, and of the first
const LEDGE_LOW := 0.75   # m above the feet: a ledge grabbed from the air
const LEDGE_HIGH := 1.75
const TOP_LOW := 0.6      # and one pulled up onto from a ladder
const TOP_HIGH := 2.2
const LEDGE_FROM := 0.55  # m: a wall further ahead than this (from the feet) has no ledge to grab
const REGRAB := 0.6       # s after letting go before a ledge is grabbed by itself again
const JUMP_OFF := 1.6     # m/s away from a ladder, jumping off it
const PELVIS_UP := 0.9    # m from the feet up to the hips, pulling up (mantle_pelvis())
const MANTLE_TIMES: Array[float] = [0.0, 0.35, 0.6, 0.8, 1.0]
const LOOKED_EVERY := 0.25   # s: how often what a ladder aimed at leads to is looked at again

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var vehicles: Vehicles

var mode := NONE
var _vehicle: Vehicle            # what they hold (a ladder's, or a ledge's), null: the world
var _body := 0                   # which of its bodies
var _run := {}                   # the ladder: base, up, out, across (its frame's), r, top, mirror, u_low, u_high
var _u := 0.0                    # on a ladder: how far up it, in rungs (CharacterRig.climb_at)
var _u_was := 0.0
var _settle := SETTLE
var _from := Vector3.ZERO        # where they were when they took hold (the frame's)
var _from_up := Vector3.UP
var _mantle := {}                # start, up, ahead (the frame's), rise, edge, way (m), time (s)
var _t := 0.0                    # pulling up: 0..1 of the way
var _t_was := 0.0
var _let_go_at := -INF
var _aimed := {}                 # the ladder grip "use" would take: {vehicle, grip, at}
var _aim_key := ""               # and what holding it would do, looked at every LOOKED_EVERY
var _aim_does := ""
var _aim_in := 0.0


func is_climbing() -> bool:
	return mode != NONE


# ------------------------------------------------------------------ finding ladders

## For Reach: a ladder in reach along a line of sight from `eye` nearer than `nearest` (metres), as
## [does, action, detail]; [] for none.
func aim(eye: Vector3, direction: Vector3, nearest: float) -> Array:
	_aimed = {}
	if mode != NONE or player.character_handle() < 0 or player.is_seated():
		return []
	var way := direction.normalized()
	var chest := player.feet_position().lerp(player.eye_position(), Reach.CHEST)
	var best := minf(nearest, Reach.RADIUS * 2.0)
	for vehicle: Vehicle in vehicles.all():
		if not vehicle.is_made():
			continue
		var middle := vehicle.frame() * vehicle.bounds().get_center()
		if middle.distance_to(Geometry3D.get_closest_point_to_segment(middle, eye, eye + way * best)) > vehicle.bounds().size.length():
			continue
		var grips := vehicle.ladders()
		for i in grips.size():
			var into := vehicle.body_frame(grips[i].body).affine_inverse()
			var hit: Variant = (grips[i].box as AABB).intersects_ray(into * eye, into.basis * way)
			if hit == null:
				continue
			var at := vehicle.body_frame(grips[i].body) * (hit as Vector3)
			var distance := eye.distance_to(at)
			if distance < best and chest.distance_to(at) <= Reach.RADIUS:
				best = distance
				_aimed = {"vehicle": vehicle, "grip": i, "at": at}
	if _aimed.is_empty():
		return []
	var key := "%d/%d" % [_aimed.vehicle.id, _aimed.grip]
	_aim_in -= get_physics_process_delta_time()
	if key != _aim_key or _aim_in <= 0.0:
		_aim_key = key
		_aim_in = LOOKED_EVERY
		_aim_does = _does(_aimed.vehicle, _aimed.grip)
	if _aim_does.is_empty():
		return []
	return [_aim_does, _take_aimed, "Forward and back to climb, Jump to let go." if _aim_does == "Climb" else ""]


## What taking hold of a grip would do: "Climb", "Climb Up" (over the top from here), or "".
func _does(vehicle: Vehicle, grip: int) -> String:
	var plan := _plan(vehicle, _run_of(vehicle, grip))
	return "Climb" if plan.has("u") else "Climb Up" if plan.has("ledge") else ""


## How a ladder is taken from where they are: {u: how far up it they hold on} to climb it,
## {ledge: _ledge()} to pull up over its top at once (too short to climb from here), or {} neither.
func _plan(vehicle: Vehicle, run: Dictionary) -> Dictionary:
	if run.is_empty() or vehicle.bodies[run.body] < 0:
		return {}
	var u := _u_now(vehicle, run)
	if run.climbable and u <= float(run.u_high) + 0.25:
		u = clampf(u, run.u_low, run.u_high)
		var frame := vehicle.body_frame(run.body)
		var up: Vector3 = frame.basis * (run.up as Vector3)
		var handle := player.character_handle()
		for step in 8:   # where it fits: a little further up, from the floor at its foot
			var higher := minf(u + step * 0.5, run.u_high)
			if physics_world.character_fits(handle, frame * feet_on(run, higher), up, false):
				return {"u": higher}
			if higher >= float(run.u_high):
				break
	var ledge := _top_ledge(vehicle, run)
	return {"ledge": ledge} if not ledge.is_empty() else {}


func _take_aimed() -> void:
	if not _aimed.is_empty() and is_instance_valid(_aimed.vehicle):
		take(_aimed.vehicle, _aimed.grip)


## The ladder a grip is part of (see the top): {body, base (the middle of its line at the lowest
## grip, metres in the body's frame), up, out, across, r (m between rungs), top (the highest rung,
## the lowest 0), kind (NARROW, WIDE or STAGGERED), mirror (staggered: the lowest grip is on the
## right), climbable, u_low, u_high (how far up it they can be, in rungs)}; {} if it can't be held.
func _run_of(vehicle: Vehicle, grip: int) -> Dictionary:
	var grips := vehicle.ladders()
	if grip < 0 or grip >= grips.size():
		return {}
	var first: Dictionary = grips[grip]
	var frame := vehicle.body_frame(first.body)
	var up: Vector3 = first.up
	if (frame.basis * up).dot(player.global_basis.y) < 0.0:
		up = -up   # head up: grips are the same either way up
	var world_up := (frame.basis * up).normalized().dot(player.global_basis.y)
	if world_up < 0.3:
		return {}   # lying flat (or nearly): nothing to climb
	var out: Vector3 = first.out
	var across := up.cross(out).normalized()
	var grid := UnpBuild.get_grid()
	# Those in line with it: heights and how far to the side, in cubes from it.
	var line: Array[Vector3] = []   # (height, aside, kind)
	for other: Dictionary in grips:
		if int(other.body) != int(first.body) or (other.out as Vector3).dot(out) < 0.99 or absf((other.up as Vector3).dot(up)) < 0.99:
			continue
		var off: Vector3 = (other.at as Vector3) - (first.at as Vector3)
		if absf(off.dot(out)) > 0.05:
			continue   # not on the same wall
		line.append(Vector3(off.dot(up) / grid, off.dot(across) / grid, float(other.kind)))
	line.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.x < b.x)
	var own := Vector3(0.0, 0.0, float(first.kind))
	var run: Array[Vector3] = [own]
	for way: int in [1, -1]:   # up from it, then down
		var last := own
		while true:
			var next := Vector3.INF
			for other in line:
				var rise := (other.x - last.x) * way
				if rise < 0.5 or rise > ABOVE or absf(other.y - last.y) > ASIDE or absf(other.y) > ASIDE:
					continue
				if next == Vector3.INF or (other.x - next.x) * way < -0.01 or (absf(other.x - next.x) < 0.01 and absf(other.y) < absf(next.y)):
					next = other
			if next == Vector3.INF:
				break
			if way > 0:
				run.append(next)
			else:
				run.push_front(next)
			last = next
	var low := run[0].x
	var high := run[-1].x
	var gaps := 1.0
	var narrow := true
	var staggered := run.size() > 1
	var left := INF
	var right := -INF
	for i in run.size():
		left = minf(left, run[i].y)
		right = maxf(right, run[i].y)
		narrow = narrow and int(run[i].z) == 0 and absf(run[i].y) < 0.3
		if i > 0:
			gaps = maxf(gaps, run[i].x - run[i - 1].x)
			staggered = staggered and int(run[i].z) == 0 and absf(run[i].y - run[i - 1].y) > 1.5
	var middle := (left + right) * 0.5
	var r_cubes := 2.0 if gaps > 1.5 else 1.0
	var kind := NARROW if narrow else STAGGERED if staggered and int(run[0].z) == 0 else WIDE
	var top := roundi((high - low) / r_cubes)
	var climbable := run.size() >= 3 or (run.size() == 2 and high - low > 1.9)
	var bounds := hand_reach(kind, top)
	return {"body": int(first.body), "base": (first.at as Vector3) + up * low * grid + across * middle * grid, "up": up, "out": out,
		"across": across, "r": r_cubes * grid, "top": top, "kind": kind, "mirror": kind == STAGGERED and run[0].y > middle,
		"climbable": climbable, "u_low": bounds.x, "u_high": bounds.y}


## How far up a ladder (in rungs: CharacterRig.climb_at) the body can be while every hand holds a
## rung from 0 to `top`, from (x) and to (y).
static func hand_reach(kind: int, top: int) -> Vector2:
	var low := -INF
	var high := INF
	for hand: Vector3 in CharacterRig.climb_hands(kind):   # (phase, first rung, the share of a cycle it moves in)
		# Its rung is first + 2n from body position phase + 2n on (CharacterRig._limb()): it may begin
		# a move only if the rung it goes to is there.
		low = maxf(low, hand.x + 2.0 * ceilf(-hand.y / 2.0))
		var n := floorf((top - hand.y - 2.0) / 2.0) + 1.0   # the first move to a rung past the top
		high = minf(high, hand.x + 2.0 * n)
	return Vector2(low, maxf(high, low))


## The body's place on a ladder for `u` (rungs), in the frame of its body.
static func feet_on(run: Dictionary, u: float) -> Vector3:
	var r := float(run.r)
	return (run.base as Vector3) + (run.up as Vector3) * (u * r + r - HANDS) + (run.out as Vector3) * STANDOFF


## Where on a ladder the character is now, in rungs (the height of its feet along it).
func _u_now(vehicle: Vehicle, run: Dictionary) -> float:
	var local := vehicle.body_frame(run.body).affine_inverse() * player.feet_position()
	var r := float(run.r)
	return ((local - (run.base as Vector3)).dot(run.up) - (r - HANDS)) / r


# ------------------------------------------------------------------ taking hold

## Takes hold of a ladder grip: climbs it, or pulls up over its top from here. False if neither.
func take(vehicle: Vehicle, grip: int) -> bool:
	var run := _run_of(vehicle, grip)
	var plan := _plan(vehicle, run)
	if plan.has("ledge"):
		_start_mantle(plan.ledge)
		return true
	if not plan.has("u"):
		return false
	var u: float = plan.u
	var frame := vehicle.body_frame(run.body)
	_vehicle = vehicle
	_body = run.body
	_run = run
	_u = u
	_u_was = u
	_settle = 0.0
	_from = frame.affine_inverse() * player.feet_position()
	_from_up = (frame.basis.inverse() * player.global_basis.y).normalized()
	mode = run.kind
	_hold()
	return true


## Lets go: free, falling or standing where they are, with `push` (m/s, the scene's frame).
func let_go(push := Vector3.ZERO) -> void:
	if mode == NONE:
		return
	mode = NONE
	_vehicle = null
	_mantle = {}
	_let_go_at = Time.get_ticks_msec() / 1000.0
	if player.character_handle() >= 0:
		physics_world.let_go_character(player.character_handle(), push)


## The frame of what they hold, in the scene: its body's, or the scene's own (a ledge of the world).
func _frame() -> Transform3D:
	return _vehicle.body_frame(_body) if _vehicle != null else Transform3D.IDENTITY


func _held_by() -> int:
	return _vehicle.bodies[_body] if _vehicle != null else -1


## Puts them where they are held now (the physics keeps them there until told again).
func _hold() -> void:
	var feet: Vector3
	var up: Vector3
	if mode == MANTLE:
		var path := mantle_body(_t, _mantle.rise, _mantle.edge, _mantle.way)
		feet = (_mantle.start as Vector3) + (_mantle.up as Vector3) * path.x + (_mantle.ahead as Vector3) * path.y
		up = _mantle.up
	else:
		feet = feet_on(_run, _u)
		up = _run.up
		if _settle < SETTLE:   # from where they took hold, smoothly
			var share := smoothstep(0.0, 1.0, _settle / SETTLE)
			feet = _from.lerp(feet, share)
			up = _from_up.slerp(up, share).normalized()
	physics_world.hold_character(player.character_handle(), _held_by(), feet, up, false)


func _physics_process(delta: float) -> void:
	var handle := player.character_handle()
	if handle < 0:
		return
	if mode != NONE and (not physics_world.is_character_held(handle) or (_vehicle != null and not is_instance_valid(_vehicle))):
		mode = NONE   # put somewhere else, or what it held is gone
		_vehicle = null
		if physics_world.is_character_held(handle):
			physics_world.let_go_character(handle)
	var controlled := player.active and Game.state == Game.State.IN_GAME
	if mode == NONE:
		if controlled:
			_look_for_ledge()
		return
	if mode == MANTLE:
		_t_was = _t
		_t = minf(_t + delta / float(_mantle.time), 1.0)
		if _t >= 1.0:
			_hold()
			let_go()   # on the ledge: they stand there (or crouch, if only that fits)
			return
		_hold()
		return
	_u_was = _u
	_settle = minf(_settle + delta, SETTLE)
	var frame := _frame()
	var up: Vector3 = frame.basis * (_run.up as Vector3)
	if controlled and Input.is_action_just_pressed(&"jump"):
		let_go(frame.basis * (_run.out as Vector3) * JUMP_OFF + up * 0.5)
		return
	var keys := float(InputActions.held(&"move_forward")) - Input.get_action_strength(&"move_back") if controlled else 0.0
	if absf(keys) > 0.1 and _settle >= SETTLE:
		var speed := UP_SPEED if keys > 0.0 else DOWN_SPEED
		var next := clampf(_u + keys * speed / float(_run.r) * delta, _run.u_low, _run.u_high)
		if next != _u and physics_world.character_fits(handle, frame * feet_on(_run, next), up, false):
			_u = next
		elif keys < 0.0:
			# Down at its foot, or on something below: off it, onto what is there.
			if next == _u or physics_world.get_height_above_ground(frame * feet_on(_run, _u)) < 0.15 or _blocked_below(frame, up):
				let_go()
				return
		elif keys > 0.0 and _u >= float(_run.u_high) - 0.001:
			var ledge := _top_ledge(_vehicle, _run)
			if not ledge.is_empty():
				_start_mantle(ledge)
				return
	_hold()


func _blocked_below(frame: Transform3D, up: Vector3) -> bool:
	var feet := frame * feet_on(_run, _u)
	var hit := physics_world.raycast(feet + up * 0.3, feet - up * 0.15, -1)
	return hit.get("hit", false)


# ------------------------------------------------------------------ ledges

## In the air, going toward a wall with a ledge in reach: they grab it and pull up.
func _look_for_ledge() -> void:
	var handle := player.character_handle()
	if player.is_on_ground() or player.is_swimming() or physics_world.is_character_held(handle) \
			or not InputActions.held(&"move_forward") or Time.get_ticks_msec() / 1000.0 - _let_go_at < REGRAB:
		return
	var up := player.global_basis.y
	var rising := player.velocity().dot(up)
	if rising > 1.5 or rising < -7.0:
		return
	var ahead := player.global_basis * (Basis(Vector3.UP, player.yaw) * Vector3.FORWARD)
	var ledge := _ledge(player.feet_position(), up, ahead, LEDGE_LOW, LEDGE_HIGH, true)
	if not ledge.is_empty():
		_start_mantle(ledge)


## What is at the top of a ladder, from where they are on it: a ledge to pull up onto ({} if none).
func _top_ledge(vehicle: Vehicle, run: Dictionary) -> Dictionary:
	var frame := vehicle.body_frame(run.body)
	var up: Vector3 = (frame.basis * (run.up as Vector3)).normalized()
	var toward: Vector3 = -(frame.basis * (run.out as Vector3)).normalized()
	var feet := player.feet_position() if mode == NONE else frame * feet_on(run, _u)
	return _ledge(feet, up, toward, TOP_LOW, TOP_HIGH, false, STANDOFF + GRIP_OUT)


## A ledge ahead of `feet` (the scene) whose top is `low` to `high` along `up`, with room to stand on
## it: {start, up, ahead (the scene's), rise, edge (m to its edge), way (m to where they stand on
## it), body (physics id, -1 the world), to}; {} if there is none. `wall`: only with a wall under it,
## near enough to reach (a ledge grabbed in the air); `edge`: where the edge is if there is no wall.
func _ledge(feet: Vector3, up: Vector3, ahead: Vector3, low: float, high: float, wall: bool, edge := 0.25) -> Dictionary:
	var handle := player.character_handle()
	ahead = (ahead - up * ahead.dot(up)).normalized()
	if not ahead.is_finite() or ahead.length() < 0.5:
		return {}
	for reach: float in [0.32, 0.45, 0.6]:
		var top := physics_world.raycast(feet + up * (high + 0.3) + ahead * reach, feet + up * (low - 0.05) + ahead * reach, -1)
		if not top.get("hit", false) or (top.normal as Vector3).dot(up) < 0.75:
			continue
		var rise := ((top.position as Vector3) - feet).dot(up)
		if rise < low or rise > high:
			continue
		# The wall under it: where its edge is.
		var face := physics_world.raycast(feet + up * (rise - 0.08), feet + up * (rise - 0.08) + ahead * (reach + 0.1), -1)
		var to_edge := edge
		if face.get("hit", false) and (face.normal as Vector3).dot(ahead) < -0.5:
			to_edge = ((face.position as Vector3) - feet).dot(ahead)
		elif wall:
			continue
		if wall and to_edge > LEDGE_FROM:
			continue
		# Where they stand on it: a body's width past its edge, on what is there, with room above.
		for past: float in [Player.RADIUS + 0.12, Player.RADIUS + 0.3]:
			var way := maxf(to_edge + past, reach)
			var column := feet + ahead * way
			var floor := physics_world.raycast(column + up * (rise + 0.6), column + up * (rise - 0.2), -1)
			if not floor.get("hit", false) or (floor.normal as Vector3).dot(up) < 0.75:
				continue
			var stand: Vector3 = floor.position + up * 0.02
			var stand_rise := (stand - feet).dot(up)
			if stand_rise < low - 0.1 or stand_rise > high + 0.2:
				continue
			if not physics_world.character_fits(handle, stand, up, true):
				continue
			return {"start": feet, "up": up, "ahead": ahead, "rise": stand_rise, "edge": clampf(to_edge, 0.05, way), "way": way,
				"body": int(floor.get("body_id", -1))}
	return {}


func _start_mantle(ledge: Dictionary) -> void:
	# Held in the frame of what the ledge is on, if that is a vehicle; else the scene's.
	var of := vehicles.vehicle_of_body(int(ledge.body))
	_vehicle = of[0] if not of.is_empty() else null
	_body = of[1] if not of.is_empty() else 0
	var into := _frame().affine_inverse()
	_mantle = {"start": into * (ledge.start as Vector3), "up": (into.basis * (ledge.up as Vector3)).normalized(),
		"ahead": (into.basis * (ledge.ahead as Vector3)).normalized(), "rise": float(ledge.rise), "edge": float(ledge.edge),
		"way": float(ledge.way), "time": 0.75 + 0.25 * float(ledge.rise)}
	_t = 0.0
	_t_was = 0.0
	mode = MANTLE
	_hold()


## Where the hips are pulling up onto a ledge, `t` (0..1) of the way: (up from its top, out from its
## edge toward where they began), for a ledge `rise` above where the feet began `edge` ahead of
## them, stood on `way` ahead. CharacterRig poses the body round it; mantle_body() is where the feet are.
static func mantle_pelvis(t: float, rise: float, edge: float, way: float) -> Vector2:
	var keys: Array[Vector2] = [Vector2(PELVIS_UP - rise, edge), Vector2(-0.5, 0.22), Vector2(-0.05, 0.1), Vector2(0.35, -0.1),
		Vector2(PELVIS_UP, edge - way)]
	for i in range(1, keys.size()):   # never down on the way (a low ledge), nor back
		keys[i] = Vector2(maxf(keys[i].x, keys[i - 1].x), minf(keys[i].y, keys[i - 1].y))
	var s := smoothstep(0.0, 1.0, clampf(t, 0.0, 1.0))
	var k := 0
	while k < 3 and s > MANTLE_TIMES[k + 1]:
		k += 1
	var a := MANTLE_TIMES[k]
	var b := MANTLE_TIMES[k + 1]
	var pre := keys[maxi(k - 1, 0)]
	var post := keys[mini(k + 2, 4)]
	return keys[k].cubic_interpolate_in_time(keys[k + 1], pre, post, (s - a) / (b - a), b - a,
		(MANTLE_TIMES[maxi(k - 1, 0)] - a) if k > 0 else -0.25, (MANTLE_TIMES[mini(k + 2, 4)] - a) if k < 3 else b - a + 0.25)


## Where the feet are pulling up, from where they began: (up, ahead).
static func mantle_body(t: float, rise: float, edge: float, way: float) -> Vector2:
	var hips := mantle_pelvis(t, rise, edge, way)
	return Vector2(rise + hips.x - PELVIS_UP, edge - hips.y)


# ------------------------------------------------------------------ the body and other machines

## Sets how the body climbs (CharacterRig), between physics steps; nothing if they don't.
func pose(rig: CharacterRig) -> void:
	rig.climb = mode
	if mode == NONE:
		return
	var share := Engine.get_physics_interpolation_fraction()
	var state := describe(share)
	rig.climb_mirror = state.mirror
	rig.climb_at = state.at
	rig.climb_rung = state.rung
	rig.climb_top = state.top
	rig.climb_edge = state.edge
	rig.climb_way = state.way
	var frame := _vehicle.drawn_frame(_body) if _vehicle != null else Transform3D.IDENTITY
	rig.climb_basis = player.global_basis.inverse() * frame.basis * (state.basis as Basis)


## How they climb now (`share` of the way to the next physics step): {mode, mirror, at, rung, top,
## edge, way (CharacterRig's climb_*), basis (the ladder's or ledge's frame in the frame of what they hold:
## y up it, z out from it), vehicle (its id, 0: the world's), body}.
func describe(share := 1.0) -> Dictionary:
	var out := {"mode": mode, "mirror": false, "at": 0.0, "rung": 0.0, "top": 0, "edge": 0.0, "way": 0.0, "basis": Basis(), "vehicle": 0, "body": 0}
	if mode == NONE:
		return out
	var up: Vector3
	var back: Vector3
	if mode == MANTLE:
		out.at = lerpf(_t_was, _t, share)
		out.rung = _mantle.rise
		out.edge = _mantle.edge
		out.top = 0
		out.way = _mantle.way
		up = _mantle.up
		back = -(_mantle.ahead as Vector3)
	else:
		out.at = lerpf(_u_was, _u, share)
		out.rung = _run.r
		out.top = _run.top
		out.mirror = _run.mirror
		up = _run.up
		back = _run.out
	back = (back - up * back.dot(up)).normalized()
	out.basis = Basis(up.cross(back).normalized(), up, back)
	if _vehicle != null:
		out.vehicle = _vehicle.id
		out.body = _body
	return out


## The scene's origin moved: what is held in the scene's frame moves with it.
func shift(move: Transform3D) -> void:
	if mode == MANTLE and _vehicle == null:
		_mantle.start = move * (_mantle.start as Vector3)
		_mantle.up = (move.basis * (_mantle.up as Vector3)).normalized()
		_mantle.ahead = (move.basis * (_mantle.ahead as Vector3)).normalized()
