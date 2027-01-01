class_name BodySounds
extends Node
## What people do that is heard, the player and everyone else alike: bare feet on whatever they
## stand on, landing, sliding, wading, swimming and climbing. A step is heard when and where the foot
## comes down (CharacterRig.foot_down), soft at a walk, a slap at a run.

const HARD_FROM := 3.0           # m/s: faster than this the foot slaps
const WADES_FROM := 0.05         # metres of water over the ground: a splash with the step
const WADES_DEEP := 0.22         # and from here on the legs push through it: no step is heard
const NO_STEP := 0.55            # of their height under water: they float more than they walk
const SURFACE_AGAIN := 1.5       # s: bobbing in and out of swimming is no splash each time
const SAME_STEP := 0.09          # metres: a foot set down where it already was
const HARD_LANDING := 3.0        # m/s
const HEAVY_LANDING := 12.0
const DIVE := 3.0                # m/s into the water: a splash of the whole body
const STROKE := 1.25             # metres swum between two strokes, and seconds at least
const STROKE_TIME := 0.75

class Body:
	var rig: CharacterRig
	var feet := Vector3.INF
	var ground := true
	var falling := 0.0       # m/s, the most since they left the ground
	var in_air := 0.0        # s
	var swimming := false
	var swum := 0.0
	var stroke_in := 0.0
	var changed_ago := 10.0  # s since they last began or stopped swimming
	var last := {}           # left -> where that foot last came down, in the world
	var climb := 0           # as CharacterRig.climb
	var climbed := 0.0
	var slide: SoundLoop

var sounds: WorldSounds

var _bodies := {}            # member (0: the player) -> Body


func update(delta: float) -> void:
	var player := sounds.player
	if player.rig() != null:
		_follow(0, player.rig(), player.feet_position(), player.is_on_ground(), player.is_swimming(), player.is_sliding() and not player.is_on_ground(), delta)
	for who: int in _bodies.keys():
		if who != 0 and sounds.shared.get_other(who) == null:
			_forget(who)
	for who in Net.others():
		var other := sounds.shared.get_other(who)
		if other != null and other.visible and other.is_known():
			_follow(who, other.rig(), other.feet, other.on_ground, other.swimming, false, delta)


func shift(move: Transform3D) -> void:
	for body: Body in _bodies.values():
		if body.feet != Vector3.INF:
			body.feet = move * body.feet


func _forget(who: int) -> void:
	var body: Body = _bodies[who]
	if body.slide != null:
		body.slide.queue_free()
	_bodies.erase(who)


func _follow(who: int, rig: CharacterRig, feet: Vector3, ground: bool, swimming: bool, sliding: bool, delta: float) -> void:
	var body: Body = _bodies.get(who)
	if body == null or body.rig != rig:
		body = Body.new()
		body.rig = rig
		body.ground = ground
		body.swimming = swimming
		_bodies[who] = body
		rig.foot_down.connect(_foot_down.bind(who))
	var moved := feet - body.feet if body.feet != Vector3.INF else Vector3.ZERO
	body.feet = feet
	if moved.length() > 6.0:   # put somewhere else
		body.ground = ground
		body.swimming = swimming
		return
	var up := sounds.physics_world.get_upright(feet).y
	var sinking := -moved.dot(up) / maxf(delta, 0.0001)
	_climb(body, feet)
	if body.climb != 0:
		body.ground = true
		body.in_air = 0.0
		body.falling = 0.0
	elif ground:
		if not body.ground and not swimming:
			_land(body, feet)
		body.in_air = 0.0
		body.falling = 0.0
	else:
		if body.ground and sinking < -1.5 and not swimming:   # off the ground, upward
			sounds.play_at("jump", feet, 0.0, randf_range(0.94, 1.06))
		body.in_air = body.in_air + delta if not swimming else 0.0   # bobbing on the waves isn't falling
		body.falling = maxf(lerpf(body.falling, sinking, minf(delta * 20.0, 1.0)), 0.0)
	body.ground = ground or body.climb != 0
	_swim(body, feet, swimming, moved, delta)
	if sliding or body.slide != null:
		if body.slide == null:
			body.slide = SoundLoop.make(sounds, "slide", 10.0)
		var pace := moved.length() / maxf(delta, 0.0001) if sliding else 0.0
		body.slide.drive(feet, smoothstep(0.3, 6.0, pace), delta, lerpf(0.8, 1.25, smoothstep(0.0, 10.0, pace)))


# ------------------------------------------------------------------ on land

func _foot_down(left: bool, at: Vector3, _heading: Vector3, speed: float, who: int) -> void:
	var body: Body = _bodies.get(who)
	if body == null or body.climb != 0 or body.swimming or sounds.presence < 0.05:
		return
	var place := sounds.physics_world.to_world(at)
	var real := Vector2(place[0], place[2])
	if real.distance_to(body.last.get(left, Vector2.INF)) < SAME_STEP and speed < 0.6:
		return
	body.last[left] = real
	step(at, speed)


## One step at `speed` (m/s).
func step(at: Vector3, speed: float) -> void:
	var under := ground_under(at)
	var hard := speed > HARD_FROM
	# A creep is nearly silent, a walk soft, a run loud, a sprint louder still.
	var db := lerpf(-7.0, 0.0, smoothstep(0.4, 1.7, speed)) if not hard else lerpf(-1.5, 3.5, smoothstep(HARD_FROM, 7.5, speed))
	var pitch := randf_range(0.93, 1.07) * lerpf(0.97, 1.04, smoothstep(1.0, 7.5, speed))
	if under.deep > WADES_DEEP:
		if under.deep < Player.HEIGHT * NO_STEP:
			var deep := smoothstep(WADES_DEEP, 0.9, under.deep)
			var surface := at + sounds.physics_world.get_upright(at).y * float(under.deep)
			sounds.play_at("wade", surface, lerpf(-7.0, 1.0, smoothstep(0.4, 4.5, speed)), pitch * lerpf(1.12, 0.88, deep))
		return   # the foot meets the bottom slowly
	if under.deep > WADES_FROM:
		sounds.play_at("splash_small", at, db - 7.0, pitch * 1.15)
		db -= 6.0
	var gait := "_hard" if hard else "_soft"
	sounds.play_at("step_" + str(under.kind) + gait, at, db, pitch)
	if under.wet > 0.05:   # the film of water on top of it
		sounds.play_at("step_wet" + gait, at, db + linear_to_db(under.wet) - 3.0, pitch)


## What is under a foot: {kind: the name of its step, wet: 0..1, deep: metres of water over it}.
func ground_under(at: Vector3) -> Dictionary:
	var physics := sounds.physics_world
	var out := {"kind": "soil", "wet": 0.0, "deep": 0.0}
	out.deep = maxf(0.0, physics.get_water_level(at) - physics.get_altitude(at))
	var rain := sounds.weather_effects.wetness()
	if absf(physics.get_height_above_ground(at)) > 0.12:   # something stands between: a deck, a rock, the editor
		var up := physics.get_upright(at).y
		var hit := physics.raycast(at + up * 0.25, at - up * 0.35)
		if hit.hit:
			var found := sounds.vehicles.vehicle_of_body(int(hit.body_id))
			out.kind = "rock"
			if not found.is_empty():
				out.kind = "wood" if (found[0] as Vehicle).material_at(found[1], hit.position, -up) == 1 else "metal"
			elif sounds.editor_near(at):
				out.kind = "metal"
			out.wet = rain * 0.6
			return out
	var place := physics.to_world(at)
	var terrain := sounds.view.get_terrain()
	if terrain != null and terrain.has_stone_at(place[0], place[2], 0.05):
		out.kind = "rock"
		out.wet = rain * 0.7
		return out
	if sounds.view.is_bare_stone(place[0], place[2]):   # where it takes no footprints either
		out.kind = "rock"
		out.wet = rain * 0.8
		return out
	var kind := sounds.view.ground_kind(place[0], place[2])   # rock, desert, arctic, cliff
	var beach := (1.0 - smoothstep(2.2, 4.2, place[1])) * (1.0 - kind.a) * (1.0 - 0.8 * kind.b)
	if kind.b > 0.5:
		out.kind = "snow"
	elif maxf(kind.g, beach) > 0.5:
		out.kind = "sand"
	elif kind.r + kind.g < 0.35:
		out.kind = "grass"
	if out.kind != "snow":
		out.wet = rain * (0.4 if out.kind in ["sand", "grass"] else 0.8)
	return out


func _land(body: Body, feet: Vector3) -> void:
	if body.in_air < 0.12 or body.falling < 1.2:
		return   # down a step
	var hit := smoothstep(HARD_LANDING, HEAVY_LANDING, body.falling)
	step(feet, lerpf(2.8, 8.0, smoothstep(1.2, 6.0, body.falling)))
	sounds.play_at("land", feet, lerpf(-9.0, 5.0, hit), lerpf(1.1, 0.85, hit))


func physics_up(at: Vector3) -> Vector3:
	return sounds.physics_world.get_upright(at).y


# ------------------------------------------------------------------ in water

func _swim(body: Body, feet: Vector3, swimming: bool, moved: Vector3, delta: float) -> void:
	body.changed_ago += delta
	if swimming != body.swimming:
		var bobbing := body.changed_ago < SURFACE_AGAIN
		body.changed_ago = 0.0
		body.swimming = swimming
		body.swum = 0.0
		if swimming and body.falling > DIVE:
			sounds.play_at("splash_big", feet, lerpf(-7.0, 3.0, smoothstep(DIVE, 16.0, body.falling)), randf_range(0.92, 1.08))
		elif not bobbing:
			sounds.play_at("wade", feet + physics_up(feet) * 1.2, -2.0, 0.9)
	if not swimming:
		return
	body.falling = 0.0
	body.swum += moved.length()
	body.stroke_in -= delta
	if body.swum < STROKE or body.stroke_in > 0.0:
		return
	body.swum = 0.0
	body.stroke_in = STROKE_TIME
	var physics := sounds.physics_world
	var up := physics.get_upright(feet).y
	var deep := physics.get_water_level(feet) - physics.get_altitude(feet)
	var fast := smoothstep(1.0, 3.5, moved.length() / maxf(delta, 0.0001))
	if deep > Player.HEIGHT + 0.35:
		sounds.play_at("swim_under", feet + up * 0.9, lerpf(-4.0, 1.0, fast), randf_range(0.9, 1.1))
	else:
		sounds.play_at("swim", feet + up * minf(deep, 1.4), lerpf(-4.0, 1.5, fast), randf_range(0.92, 1.1))


# ------------------------------------------------------------------ climbing

## A hand and the foot across from it take hold at every rung (CharacterRig.climb_at counts them).
func _climb(body: Body, feet: Vector3) -> void:
	var rig := body.rig
	var up := rig.global_basis.y
	if rig.climb != body.climb:
		if rig.climb == Climb.MANTLE:
			sounds.play_at("mantle", feet + up * 1.2, 0.0, randf_range(0.95, 1.05))
		elif rig.climb != 0:   # both hands
			sounds.play_at("rung", feet + up * 1.4, 1.0)
		body.climb = rig.climb
		body.climbed = rig.climb_at
	elif rig.climb != 0 and rig.climb != Climb.MANTLE and floorf(rig.climb_at) != floorf(body.climbed):
		body.climbed = rig.climb_at
		sounds.play_at("rung", feet + up * 1.5, randf_range(-2.5, 0.0), randf_range(0.93, 1.07))
		sounds.play_at("rung", feet + up * 0.2, randf_range(-5.0, -3.0), randf_range(0.8, 0.9))
