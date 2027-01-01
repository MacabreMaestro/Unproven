class_name OtherPlayer
extends Node3D
## Another player, as this machine shows them: a body that follows what their machine says, a little
## late so that it moves smoothly. Their name over them is drawn by NameTags. Their own machine moves
## them and checks what they bump into; here nothing is pushed by them and they push nothing.
## Their body is a CharacterRig, its underwear in their colour; its legs step exactly as fast as
## they move over what they stand on (their machine says so with every position), so on a moving
## deck they only walk when they walk.
##
## Each position comes with the time it was said by their clock. It is played back on that clock,
## a little late (enough for the unevenness of the network, measured as it goes), so it moves at
## the pace it was said however unevenly the news comes; between positions along a smooth curve;
## and if news is late, on the way it was going for a moment.
##
## On a vehicle (standing on it, climbing it, jumping about on it) their machine says where they are
## on it, and that is played back the same way in the frame of the vehicle as it is here: they stay
## on it however fast it goes, instead of lagging behind it by the time played back late. Climbing,
## the body is posed from the few numbers their machine says (CharacterRig.climb_*). In a seat, they
## are drawn in it as the vehicle is here, with their hands on its wheel.

const KEPT := 16           # positions remembered
const LEAST_DELAY := 0.07  # s behind their clock, at least and at most
const MOST_DELAY := 0.35
const AHEAD := 0.25        # s it goes on past the last news, the way it was going
const HELD_FOR := 0.35     # s without news (longer than news lost or late): they stood still
const SWIMS_AT := 1.2      # metres above where the feet would be: the middle of a swimmer
const JUMP := 12.0         # metres between two positions: they were moved, not walking
const SHOWN_WITHIN := 4000.0

var member := 0
## Their feet in the scene, every frame.
var feet := Vector3.ZERO
var on_ground := false
var swimming := false
## How they move over the world (m/s, in the scene).
var velocity := Vector3.ZERO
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
var _vehicles: Vehicles
var _states: Array[Dictionary] = []   # oldest first: at (s, their clock), place, yaw, pitch, crouched, ground, swimming, ...
var _rig: CharacterRig
var _squat := 1.0
var _said := -1            # their clock (ms, unwrapped) of the latest news
var _heard := 0.0          # ours, when it came
var _offset := INF         # s: our clock less theirs, for the quickest news yet
var _played := INF         # the offset played back by: follows _offset smoothly
var _jitter := 0.0         # s later than that news usually comes
var _delay := 0.12


func setup(physics_world: UnpPhysicsWorld, who: int, vehicles: Vehicles = null) -> void:
	_physics = physics_world
	_vehicles = vehicles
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


## What their machine said, at `said` by its clock (ms, wrapping at 65536).
func take(state: Dictionary, said: int) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _heard > 20.0:   # nothing for a long time: start over
		_said = -1
		_offset = INF
		_played = INF
	_heard = now
	var ms := said
	if _said >= 0:
		ms = _said + ((said - _said) % 65536 + 65536 + 32768) % 65536 - 32768
		if ms <= _said:
			_insert(state, ms / 1000.0)   # it came after later news (the fast way may change the order)
			return
	_said = ms
	var theirs := ms / 1000.0
	var late := now - theirs
	if late < _offset:
		_offset = late
	else:
		_offset += (late - _offset) * 0.01   # clocks drift and routes change: it follows slowly
	_jitter = lerpf(_jitter, late - _offset, 0.1)
	if absf(_played - _offset) > 0.5:
		_played = _offset
	state["at"] = theirs   # kept on their clock: always in the order said
	if not _states.is_empty():
		var last: Dictionary = _states[-1]
		var was: PackedFloat64Array = last.place
		if Vector3(state.place[0] - was[0], state.place[1] - was[1], state.place[2] - was[2]).length() > JUMP:
			_states.clear()
		elif float(state.at) - float(last.at) > HELD_FOR:
			# Nothing is said while nothing changes: it stood as it was until just before this.
			var held := last.duplicate()
			held["at"] = float(state.at) - SharedWorld.PLAYER_EVERY
			_states.append(held)
	_states.append(state)
	if _states.size() > KEPT:
		_states.pop_front()
	place = state.place


## News older than the latest: in its place, if it is still to be played and not had already.
func _insert(state: Dictionary, at: float) -> void:
	state["at"] = at
	for i in range(_states.size() - 1, -1, -1):
		var other_at := float(_states[i].at)
		if absf(other_at - at) < 0.0005:
			return
		if other_at < at:
			_states.insert(i + 1, state)
			return


func _process(delta: float) -> void:
	if _states.is_empty():
		return
	_delay = move_toward(_delay, clampf(SharedWorld.PLAYER_EVERY + 2.5 * _jitter + 0.02, LEAST_DELAY, MOST_DELAY), 0.1 * delta)
	_played = move_toward(_played, _offset, 0.1 * delta)   # never a jump in time
	var now := Time.get_ticks_msec() / 1000.0 - _played - _delay   # by their clock
	while _states.size() > 3 and float(_states[2].at) <= now:
		_states.pop_front()
	var k := -1   # the last position said by now
	for i in _states.size():
		if float(_states[i].at) <= now:
			k = i
	var a: Dictionary = _states[maxi(k, 0)]
	var b: Dictionary = a
	var t := 0.0
	var at: PackedFloat64Array = a.place
	if k >= 0 and k < _states.size() - 1:
		b = _states[k + 1]
		var before: Dictionary = _states[maxi(k - 1, 0)]
		var after: Dictionary = _states[mini(k + 2, _states.size() - 1)]
		var span := maxf(float(b.at) - float(a.at), 0.001)
		t = clampf((now - float(a.at)) / span, 0.0, 1.0)
		at = PackedFloat64Array()
		for axis in 3:
			at.append(_curve(before, a, b, after, axis, t, span))
	elif k == _states.size() - 1 and k > 0:
		# No news yet for now: on the way it was going, for a moment.
		var last: Dictionary = _states[k]
		var prior: Dictionary = _states[k - 1]
		var span := float(last.at) - float(prior.at)
		if span > 0.001 and span < 0.3:
			var on := minf(now - float(last.at), AHEAD) / span
			var p: PackedFloat64Array = prior.place
			at = PackedFloat64Array([at[0] + (at[0] - p[0]) * on, at[1] + (at[1] - p[1]) * on, at[2] + (at[2] - p[2]) * on])
	var frame := _physics.frame_at(at[0], at[1], at[2])
	# On a vehicle: where they are on it, played back the same way in its frame as it is here.
	var carrier := _carrier(a, b)
	if carrier != null:
		var local := _local_at(k, a, b, t, now)
		var spot := carrier.drawn_frame(int(a.ride[1])) * local
		frame = Transform3D(_physics.get_upright(spot), spot)
	var seat := _seat_of(b, carrier)
	if not seat.is_empty():
		frame = carrier.drawn_frame(seat.body) * (seat.frame as Transform3D)
	var moved := frame.origin.distance_to(feet)
	velocity = (frame.origin - feet) / maxf(delta, 0.001) if moved < JUMP else Vector3.ZERO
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
	_rig.jump_crouch = move_toward(_rig.jump_crouch, 1.0 if b.get("preparing", false) else 0.0, delta / Player.JUMP_CROUCH)
	var motion: Vector3 = (a.get("motion", Vector3.ZERO) as Vector3).lerp(b.get("motion", Vector3.ZERO), t)
	_rig.held_back = lerpf(a.get("held_back", 0.0), b.get("held_back", 0.0), t)
	_rig.cramped = b.get("cramped", false)
	_pose_climb(a, b, t, carrier)
	_rig.seated = not seat.is_empty()
	if _rig.seated:
		Seating.pose_in(_rig, carrier, carrier.driver() == member)
	_rig.animate(delta, motion, on_ground, bool(b.crouched), swimming, yaw, pitch, int(b.get("move", 0)))


## Not in a seat: their body is about by itself.
func is_loose() -> bool:
	return is_known() and not _rig.seated


## The middle of their body and its axes, y along it, as the water meets it (WaterMotion).
func body_frame() -> Transform3D:
	var frame := global_basis.orthonormalized()
	if swimming:   # lying in it
		frame = frame * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, PI * 0.5)
		return Transform3D(frame, feet + global_basis.y.normalized() * SWIMS_AT)
	return Transform3D(frame, feet + frame.y * Player.HEIGHT * 0.5)


## The vehicle both `a` and `b` say they are on (the same body of it), if it is here; else null.
func _carrier(a: Dictionary, b: Dictionary) -> Vehicle:
	if _vehicles == null or not a.has("ride") or not b.has("ride") or a.ride[0] != b.ride[0] or a.ride[1] != b.ride[1]:
		return null
	var vehicle := _vehicles.get_vehicle(int(a.ride[0]))
	return vehicle if vehicle != null and vehicle.is_made() and int(a.ride[1]) < vehicle.body_count() else null


## The seat they say they sit in (Vehicle.seat_place()), {} if in none: the nearest to where they are.
func _seat_of(b: Dictionary, carrier: Vehicle) -> Dictionary:
	var best := {}
	if carrier != null and b.get("sitting", false):
		var nearest := 0.3
		for i in carrier.seat_count():
			var place := carrier.seat_place(i)
			var away := (place.frame as Transform3D).origin.distance_to(b.ride[2])
			if place.body == int(b.ride[1]) and away < nearest:
				nearest = away
				best = place
	return best


## Where they are on the vehicle `a` and `b` say, between them (as _process() does with places): the
## same curve, through those either side that are on it too.
func _local_at(k: int, a: Dictionary, b: Dictionary, t: float, now: float) -> Vector3:
	var on := func(state: Dictionary) -> bool: return state.has("ride") and state.ride[0] == a.ride[0] and state.ride[1] == a.ride[1]
	var as_place := func(state: Dictionary) -> Dictionary:
		var local: Vector3 = state.ride[2]
		return {"at": state.at, "place": PackedFloat64Array([local.x, local.y, local.z])}
	var la: Vector3 = a.ride[2]
	if k >= 0 and k < _states.size() - 1:
		var before: Dictionary = _states[maxi(k - 1, 0)]
		var after: Dictionary = _states[mini(k + 2, _states.size() - 1)]
		var pa: Dictionary = as_place.call(a)
		var pb: Dictionary = as_place.call(b)
		var p0: Dictionary = as_place.call(before) if on.call(before) else pa
		var p3: Dictionary = as_place.call(after) if on.call(after) else pb
		var span := maxf(float(b.at) - float(a.at), 0.001)
		return Vector3(_curve(p0, pa, pb, p3, 0, t, span), _curve(p0, pa, pb, p3, 1, t, span), _curve(p0, pa, pb, p3, 2, t, span))
	if k == _states.size() - 1 and k > 0 and on.call(_states[k - 1]):
		var prior: Dictionary = _states[k - 1]
		var span := float(a.at) - float(prior.at)
		if span > 0.001 and span < 0.3:
			return la + (la - (prior.ride[2] as Vector3)) * (minf(now - float(a.at), AHEAD) / span)
	return la


## How the body climbs (CharacterRig.climb_*), between what `a` and `b` say.
func _pose_climb(a: Dictionary, b: Dictionary, t: float, carrier: Vehicle) -> void:
	var climb: Dictionary = b.get("climb", {})
	_rig.climb = int(climb.get("mode", Climb.NONE))
	if _rig.climb == Climb.NONE:
		return
	var was: Dictionary = a.get("climb", {})
	var along := int(was.get("mode", Climb.NONE)) == _rig.climb
	_rig.climb_mirror = climb.mirror
	_rig.climb_top = climb.top
	_rig.climb_at = lerpf(float(was.at), float(climb.at), t) if along else float(climb.at)
	_rig.climb_rung = climb.rung
	_rig.climb_edge = climb.edge
	_rig.climb_way = climb.way
	var turn: Quaternion = (was.turn as Quaternion).slerp(climb.turn, t) if along else climb.turn
	# Said in the frame of the vehicle that carries them (if any), else in their own.
	_rig.climb_basis = global_basis.inverse() * carrier.drawn_frame(int(b.ride[1])).basis * Basis(turn) if carrier != null else Basis(turn)


## Along a smooth curve from `a` to `b` (`t` 0..1 of `span` seconds), one axis of the place: it
## leaves each position going the way the ones either side of it lie.
static func _curve(before: Dictionary, a: Dictionary, b: Dictionary, after: Dictionary, axis: int, t: float, span: float) -> float:
	var pa: float = a.place[axis]
	var pb: float = b.place[axis]
	var leaving := (pb - float(before.place[axis])) / maxf(float(b.at) - float(before.at), 0.001)
	var arriving := (float(after.place[axis]) - pa) / maxf(float(after.at) - float(a.at), 0.001)
	var t2 := t * t
	var t3 := t2 * t
	return (2.0 * t3 - 3.0 * t2 + 1.0) * pa + (t3 - 2.0 * t2 + t) * span * leaving + (-2.0 * t3 + 3.0 * t2) * pb + (t3 - t2) * span * arriving
