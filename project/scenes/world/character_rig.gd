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
## - Held back by a wall or something heavy they push (held_back), the legs go on on the spot: they step
##   as fast as the keys ask, and the feet slip back under the body as it doesn't go forward.
## - A state has to last a moment to count (OFF_FOR, SLIDE_FOR): something the body rubs against can take
##   it off the ground and put it back every other frame, and the pose doesn't follow that.
## - Climbing (Climb) is a pose of its own, eased into and out of: on a ladder the hands and feet
##   go from rung to rung in turn as the body goes up it (climb_at), each a rung of every two;
##   pulling up over a ledge, the body is posed round the ledge's edge. Both are worked out from
##   the few numbers in climb_*, so another machine poses them the same (OtherPlayer).

const STEP_HEIGHT := 0.45        # CharacterSettings::step_height: how far below the body to look for ground
const PELVIS := HumanBody.STANDING_PELVIS   # at most: lower if the legs can't reach (their straight length)
const LEG := HumanBody.THIGH + HumanBody.SHIN
const SOFT_FROM := 0.992         # of a leg's length: further, it straightens less and less (_soft_reach)
const ANKLE_DOWN := 0.95         # radians the foot points down from square to the shin, at most,
const ANKLE_UP := 0.6            # and up
const SWING_FLEX := 0.08         # a swinging foot's toes are this far (rad) down from square to the shin
const FOOT_ROLL := 14.0          # 1/s: a foot that lands rolls onto the ground heel first; one lifted, to the shin
const WALK_DIP := 0.045          # m the hips are lower walking (knees softer), more running
const RUN_DIP := 0.08
const WALK_REACH := 0.75         # m a foot goes back under the body while it is down, walking
const RUN_REACH := 0.95
const CROUCHED_PELVIS := 0.37
const CROUCHED_BACK := 0.15      # m the hips go back, crouched, over the feet
const CROUCHED_LEAN := 0.62      # radians forward
const SLIDING_PELVIS := 0.72
const LEAST_LEG := 0.25          # m from hip to ankle at the least: the legs never fold into the body
const POSE_RATE := 2.6           # 1/s: a pose (crouched, sliding) is reached in under half a second
const SWIM_RATE := 1.7
const HEAD_TURN := 1.58          # radians the head turns from the chest at most (the neck, a little past a right angle)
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
const HEEL_BACK := 0.05          # the back of the heel, behind the ankle
const MOUTH_GAIN := 7.0          # how far the mouth opens per unit of loudness (RMS) above QUIET
const QUIET := 0.012
const FEET_AHEAD := 0.06         # the middle of the soles, ahead of the hips, standing
const TOE_DROP := 0.07           # the toes' joint, below the ankle
const SWIM_PIVOT := 1.15         # m above the feet: the body turns about here to lie in the water
const RAY_WITHIN := 120.0        # m from the camera: feet on what is below them; further, on the flat
const TOE_OUT := 0.08            # radians each foot points outward
const BODY_LAG := 10.0           # 1/s: how quickly the body's height catches up with the capsule's
const MOST_LAG := 0.3            # m it may be behind
const LAND_HOLD := 0.05          # s on the ground, after a fall, before the legs take it as landed
const FOOT_SPEED := Vector2(8.0, 1.3)   # m/s a foot moves at most against the body: standing, and more per m/s of the pace
const ARM_SPEED := 14.0          # 1/s: how fast the arms' swing changes at most (a stride starting over as they land)
const OFF_FOR := 0.12            # s off the ground before it counts, unless they jumped
const JUMPED := 1.0              # m/s up: they did
const SLIDE_FOR := 0.15          # s of sliding, or of not sliding, before that counts
const ON_THE_SPOT := 0.85        # of the pace, held back: how fast the legs go
const MOST_TURN_SPEED := 10.0    # rad/s the hips turn at most (a flung mouse: they don't overshoot)
const FOOT_TWIST := 0.7          # radians a foot on the ground may be turned from the body at most
const FEET_OUT := 0.17           # m a foot may be out to its side from its place, at most
const FEET_IN := 0.06            # and in toward the other
const FEET_ALONG := 0.5          # ahead or behind, walking (more running: FEET_ALONG_RUN)
const FEET_ALONG_RUN := 0.78
const FOOT_LOST := 0.35          # m above or below the slope: a foot standing there is put down again
const REACH_DOWN := 10.0         # 1/s: the hips lower this quickly for a foot further down,
const REACH_UP := 1.6            # and come back up this slowly (so on a slope they stay down, step to step)
const STROKE_RATE := 1.6         # 1/s: from treading water to swimming and back
const LIE_RATE := 2.5            # 1/s: how quickly the body lies down in the water or rises
const NECK_TWIST := 0.55         # of the head's turn from the chest that the neck takes
const CLIMB_RATE := 4.0          # 1/s: into and out of climbing
const SEAT_HEIGHT := 0.4         # m from the floor under a seat to where the hips are on its cushion (parts.h, kSeatHips)
const WHEEL_AHEAD := Vector3(0.0, 0.39, -0.44)   # from those to the middle of the steering wheel (kSeatHand)
const WHEEL_FOOT := Vector3(0.0, -0.34, -0.8)    # and to the foot of its column (kSeatFoot)
const WHEEL_RADIUS := 0.212      # m
const WHEEL_SLIP := 0.45         # of the wheel's turn that the hands go round with it: it slips through them, or the arms wouldn't reach
const HAND_HOLD := Vector2(0.07, 0.036)   # m from the wrist to what a hand is round: along the hand, and off its palm
const ARM := HumanBody.UPPER_ARM + HumanBody.FOREARM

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

## The vehicles they may stand on, set by the world.
static var vehicles: Vehicles

## 0..1: how far into bending the knees for a jump (Player, the moment before it jumps).
var jump_crouch := 0.0
## How much of the way they walk something ahead takes from them (0..1); and no room to be upright in the
## water: they stay lying (both from the physics, or as their machine says).
var held_back := 0.0
var cramped := false
## Climbing (Climb sets these every frame before animate(); OtherPlayer as their machine says): how
## they hold on (Climb.NONE, NARROW, WIDE, STAGGERED or MANTLE). On a ladder: how far up it the body
## is, in rungs (climb_at), metres between rungs (climb_rung), the highest rung (climb_top, the lowest
## 0) and whether the lowest is on the right (climb_mirror, staggered handles). Pulling up: how far
## (climb_at, 0..1), how high the ledge is above where the feet began (climb_rung), how far ahead its
## edge was (climb_edge) and where they stand on it (climb_way). climb_basis: the ladder's or ledge's
## frame in the parent's: y up it, z out from it toward the body.
var climb := 0
var climb_mirror := false
var climb_at := 0.0
var climb_rung := 0.2
var climb_top := 0
var climb_edge := 0.25
var climb_way := 0.5
var climb_basis := Basis()
## In a driver's seat (Seating), its frame being the parent's (Vehicle.seat_place()): how far round
## the steering wheel is (radians, to the right) and how far each pedal is down (0..1).
var seated := false
var seat_turn := 0.0
var seat_throttle := 0.0
var seat_brake := 0.0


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
	var follow := 0.0            # 1: held near square to the shin (swinging), 0: on the ground's slope
	var loose := Vector3.ZERO    # not standing: where the ankle is, in the body's frame
	var shown := Vector3.INF     # the ankle as last shown, there (less how far the body's height lags)


var body: HumanBody
var _physics: UnpPhysicsWorld
var _feet: Array[Foot] = [Foot.new(), Foot.new()]
var _frames := {}                # anchor -> where it is drawn this frame
var _solids := {}                # and where the physics has it, which is a step further on
var _yaw := 0.0                  # the hips', about the way up
var _yaw_speed := 0.0
var _backward := false           # walking backwards (the keys go back)
var _chest := 0.0                # the chest's turn from the hips, easing
var _duty := 0.58                # share of the cycle a foot is down, easing
var _arm_swing := 0.0            # how far the arms swing, easing
var _arm_ahead: Array[float] = [0.0, 0.0]   # and where each is in it, -1..1
var _flight := 0.0               # 0..1: in the air from a run (the stride held), else hanging
var _slip := Vector3.ZERO        # held back: how fast the feet slip under the body, the parent's frame
var _off_for := 0.0              # s since the ground was last touched
var _slides := false             # sliding, once it has lasted
var _slide_time := 0.0           # s it has been otherwise
var _air_time := 0.0             # s off the ground
var _ground_time := 0.0          # s on it
var _hands: Array[Basis] = []    # on the steering wheel, in the seat's frame (HumanBody.pose())
var _reach_drop := 0.0           # m the hips are lowered for the legs to reach the feet, easing
var _wave := 0.0                 # the arms' waving, falling (cycles)
var _reach := 0.0                # 0..1: the arms reaching up, going up in a jump, easing
var _stroke := 0.0               # 0 treading water, 1 swimming, easing
var _lie := 0.15                 # radians the body lies forward in the water, easing
var _tilt := 0.0                 # and this frame (with the breaststroke's rise)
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
var _stroke_phase := 0.0         # through the arms' stroke (cycles)
var _flutter := 0.0              # through the kick (cycles)
var _crawl := 0.0                # 0 breaststroke, 1 front crawl, easing
var _curl := 0.03
var _loud := 0.0                 # how far the voice would open the mouth, fading unless heard again
var _mouth := 0.0
var _shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
var _started := false
var _climb := 0.0                # 0..1: into climbing, easing
var _climb_joints := PackedVector3Array()   # the last climbing pose, in its frame (eased out of)
var _climb_frame := Basis()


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
		ankle = hip + (ankle - hip).limit_length(LEG * SOFT_FROM)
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


## The way the body's head points, in the character's frame: upright on land, lying along the
## way it swims in the water (the capsule lies with it: UnpPhysicsWorld.set_character_body_up).
func body_up() -> Vector3:
	return Vector3.UP.slerp(Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, -_tilt) * Vector3.UP, _swim)


## Between the body's eyes, in the parent's frame, as last posed.
func eyes() -> Vector3:
	return transform * (body.transform * body.eyes())


## What of the body water meets, in the scene: the middle of its torso, the way up it, both hands, both feet.
func wet_parts() -> PackedVector3Array:
	var ends := body.ends()
	return PackedVector3Array([ends[0].lerp(ends[1], 0.5), (ends[1] - ends[0]).normalized(), ends[2], ends[3], ends[4], ends[5]])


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
	_slide_time = _slide_time + delta if (move & Player.SLIDING != 0) != _slides else 0.0
	if _slide_time > SLIDE_FOR:
		_slides = not _slides
	var up_now := global_position.dot(global_basis.y)
	if not _started:   # the first time: as it is, not turning or easing into it
		_yaw = look_yaw
		_last_look = look_yaw
		_crouch = 1.0 if crouched else 0.0
		_swim = 1.0 if swimming else 0.0
		_height = up_now
		_started = true
	_frames.clear()
	_solids.clear()
	_climb = move_toward(_climb, 1.0 if climb != 0 or seated else 0.0, CLIMB_RATE * delta)
	if climb != 0 or seated:
		_climb_frame = climb_basis.orthonormalized() if not seated else Basis()
		_climb_joints = _climbing(look_yaw, look_pitch) if not seated else _sitting(look_yaw, look_pitch)
		# The hips face it, so that they let go of it facing it.
		var facing := _climb_frame * Vector3.FORWARD
		if Vector2(facing.x, facing.z).length() > 0.1:
			_yaw = atan2(-facing.x, -facing.z)
			_yaw_speed = 0.0
		_height = up_now
		if _climb >= 1.0:   # all climbing: nothing else to work out
			basis = Basis(Vector3.UP, _yaw)
			var turn := basis.inverse() * _climb_frame
			var held := PackedVector3Array()
			held.resize(JOINTS)
			for i in JOINTS:
				held[i] = turn * _climb_joints[i]
			_let_go()
			for i in 2:
				_feet[i].loose = held[ANKLE_L + 3 * i]
				_feet[i].shown = _feet[i].loose
			_air_time = 1.0   # let go of in the air, the legs hang from where they are
			_swim = 1.0 if swimming else 0.0   # out of the water: it stands on what it climbed
			_last_place = Vector3.INF
			if seated:
				body.pose(held, 0.95, [turn * _hands[0], turn * _hands[1]])   # round the steering wheel
			else:
				body.pose(held, 0.05)
			_speak(delta)
			return

	# Touching the ground for a moment while falling (a frame's contact, fast) isn't landing: after
	# a while in the air it counts once it has lasted LAND_HOLD.
	_ground_time = _ground_time + delta if on_ground else 0.0
	on_ground = on_ground and (_air_time < 0.25 or _ground_time >= LAND_HOLD)
	# Nor is a moment off it without a jump being in the air.
	_off_for = 0.0 if on_ground else _off_for + delta
	var going_up := (motion.y if motion != Vector3.INF else _velocity.y) > JUMPED
	on_ground = on_ground or (_air_time == 0.0 and _off_for < OFF_FOR and not going_up and not swimming and climb == 0 and _climb == 0.0)
	var sliding := _slides and on_ground and not swimming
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
	if absf(up_now - _height) > 1.0:
		_height = up_now
	_height = lerpf(_height, up_now, 1.0 - exp(-(BODY_LAG if on_ground else 40.0) * delta))
	_height = clampf(_height, up_now - MOST_LAG, up_now + MOST_LAG)

	var pace: float = Player.PACES[clampi((move >> 5) & 3, 0, 2)] * (Player.CROUCHED_SPEED if crouched else 1.0)
	_slip = Basis(Vector3.UP, look_yaw + TAU * float(move & 15) / 16.0) * Vector3.FORWARD * (pace * ON_THE_SPOT * held_back) \
		if keys and on_ground and not sliding and not swimming else Vector3.ZERO
	var moved := Vector2(_velocity.x + _slip.x, _velocity.z + _slip.z).length()
	var walking := (keys or moved > 0.3) and not sliding and _air < 0.5 and _swim < 0.5
	# The legs go as fast as the body really moves (and the feet slip), but at least a little while the
	# keys ask for it.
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
		var water := _in_water(delta, keys, clampi((move >> 5) & 3, 0, 2), look_pitch, look, absf(wrapf(TAU * float(move & 15) / 16.0, -PI, PI)) > BACK_FROM)
		joints = PackedVector3Array()
		joints.resize(JOINTS)
		for i in JOINTS:
			joints[i] = land[i].lerp(water[i], _swim)
	if _climb > 0.0 and _climb_joints.size() == JOINTS:   # into or out of climbing
		var turn := basis.inverse() * _climb_frame
		var share := smoothstep(0.0, 1.0, _climb)
		var from := joints.duplicate()
		for i in JOINTS:
			joints[i] = joints[i].lerp(turn * _climb_joints[i], share)
		# The arms turn from one to the other: from hanging down to over the head, straight between
		# would take the hands through the shoulders.
		for at: int in [0, 3]:
			var elbow := _blend(from[ELBOW_L + at] - from[SHOULDER_L + at], turn * (_climb_joints[ELBOW_L + at] - _climb_joints[SHOULDER_L + at]), share)
			var wrist := _blend(from[WRIST_L + at] - from[ELBOW_L + at], turn * (_climb_joints[WRIST_L + at] - _climb_joints[ELBOW_L + at]), share)
			joints[ELBOW_L + at] = joints[SHOULDER_L + at] + elbow * HumanBody.UPPER_ARM
			joints[WRIST_L + at] = joints[ELBOW_L + at] + wrist * HumanBody.FOREARM
	var running := smoothstep(2.3, 4.0, _speed)
	_curl = move_toward(_curl, lerpf(0.03, 0.08, running * (1.0 - _air)), 1.0 * delta)   # nearly flat
	body.pose(joints, _curl)
	_speak(delta)


## The mouth: opens quickly with the voice, shuts a little slower.
func _speak(delta: float) -> void:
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
	# Looked for where the physics has what it stands on, and moved to where that is drawn.
	var start := _solid(_anchor) * (_frame(_anchor).affine_inverse() * from)
	var hit := _physics.raycast(start, start + down * depth, -1)
	var found := {"hit": false, "anchor": -1}
	if hit.get("hit", false):
		var anchor := -1 if absf(_physics.get_height_above_ground(hit.position)) < 0.05 else int(hit.body_id)
		var move := _frame(anchor) * _solid(anchor).affine_inverse()
		found = {"hit": true, "position": move * (hit.position as Vector3), "normal": move.basis * (hit.normal as Vector3), "anchor": anchor}
	if is_instance_valid(scatter) and (not found.hit or found.anchor == -1):
		var stone := scatter.cast_down_on_scatter(from, depth)
		if stone.get("hit", false) and (not found.hit or (stone.position as Vector3).dot(-down) > (found.position as Vector3).dot(-down)):
			found = {"hit": true, "position": stone.position, "normal": stone.normal, "anchor": -1}
	return found


## Where an anchor is drawn this frame (the scene's own frame for -1, or a body that is gone): between
## two physics steps, like the body, or the feet would shake on whatever moves.
func _frame(anchor: int) -> Transform3D:
	if anchor < 0:
		return Transform3D.IDENTITY
	if not _frames.has(anchor):
		var of := vehicles.vehicle_of_body(anchor) if is_instance_valid(vehicles) else []
		_frames[anchor] = (of[0] as Vehicle).frame_between(of[1]) if not of.is_empty() else _solid(anchor)
	return _frames[anchor]


## Where the physics has it.
func _solid(anchor: int) -> Transform3D:
	if anchor < 0:
		return Transform3D.IDENTITY
	if not _solids.has(anchor):
		_solids[anchor] = _physics.get_body_transform(anchor) if _physics.is_body_valid(anchor) else Transform3D.IDENTITY
	return _solids[anchor]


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
	if keys and swimming:
		# Swimming, the body faces the way it swims (keys that go back: it treads, facing the look).
		var way := wrapf(walk_way, -PI, PI)
		_backward = false
		target = look_yaw + (way if absf(way) < BACK_FROM else 0.0)
		_turning = false
	elif keys:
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
	_yaw_speed = clampf(_yaw_speed, -MOST_TURN_SPEED, MOST_TURN_SPEED)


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
	var body_velocity := Basis(Vector3.UP, -_yaw) * (_velocity + _slip)
	body_velocity.y = 0.0
	var sprinting := smoothstep(4.8, 7.5, _speed)
	# Shorter steps to the side (the legs would cross or do the splits) and crouched.
	var aside := absf(body_velocity.x) / maxf(body_velocity.length(), 0.01)
	var backward := clampf(body_velocity.z / maxf(body_velocity.length(), 0.01), 0.0, 1.0)
	var step_reach := lerpf(WALK_REACH, RUN_REACH, running) * lerpf(1.0, 0.45, aside) * lerpf(1.0, 0.7, backward) * lerpf(1.0, 0.5, _crouch)
	var steps := clampf(_speed * duty * 2.0 / step_reach, 1.6, 3.6)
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
		homes.append(_home(i, running))
	if free:
		_stepping = false
	else:
		for i in 2:
			var foot := _feet[i]
			if foot.planted and not foot.swinging and _slip != Vector3.ZERO:
				foot.at -= _frame(foot.anchor).basis.inverse() * (get_parent().global_basis * _slip) * delta
			if foot.planted and not foot.swinging:
				# Standing far above or below the slope it is on (put down on nothing below it while
				# the body was still coming down, or the ground went): down again under the body.
				var local := global_transform.affine_inverse() * _scene_of(foot.anchor, foot.at)
				if absf(local.y - _slope_at(local)) > FOOT_LOST:
					foot.planted = false
					foot.loose = Vector3.ZERO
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
					var ahead := body_velocity * (maxf(left, 0.0) * (1.0 - foot.swing_from) * cycle + (duty * cycle * 0.45 * (1.0 - 0.6 * held_back) if walking else 0.0))   # (held back: not into the wall)
					ahead.x *= 0.7   # side steps are shorter
					var target := _bounded(i, homes[i] + ahead.limit_length(REACH), homes[i], running)
					var side := -1.0 if i == 0 else 1.0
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
	var height := lerpf(PELVIS - _walk * lerpf(WALK_DIP, RUN_DIP, running), CROUCHED_PELVIS + 0.08 * _walk, _crouch)
	height = lerpf(height, SLIDING_PELVIS, _slide) - 0.1 * _prepare + bob + _dip
	var feet: Array[Vector3] = []
	var soles: Array[Vector3] = []
	var ways: Array[Vector3] = []
	for i in 2:
		_foot_now(i, running, feet, soles, ways, free)
	# No foot jumps from one place to another (put down anew on a step the body just went up, or
	# landing): it goes there, quickly.
	var lag := Vector3.UP * (_height - global_position.dot(global_basis.y))
	for i in 2:
		if not free and _feet[i].shown != Vector3.INF:
			feet[i] = _feet[i].shown.move_toward(feet[i] - lag, (FOOT_SPEED.x + FOOT_SPEED.y * _speed) * delta) + lag
	if not free:
		# No higher than the legs reach straight down to the feet (standing: the knees straight; a
		# foot lower on a slope or a step: down to it), and at most 0.15 m lower for it.
		var straight := INF
		for i in 2:
			var side := -1.0 if i == 0 else 1.0
			var across := Vector2(sway + side * HumanBody.HIP_WIDTH - feet[i].x, CROUCHED_BACK * _crouch + 0.02 - feet[i].z).limit_length(0.12)
			straight = minf(straight, feet[i].y + sqrt((LEG * SOFT_FROM) ** 2 - across.length_squared()) + HumanBody.HIP_DROP)
		# Eased, so the hips don't jump each time the lower foot changes (up a slope, over steps):
		# the heel comes up for what is left over.
		var drop := height - clampf(straight, height - 0.15, height)
		_reach_drop = lerpf(_reach_drop, drop, 1.0 - exp(-(REACH_DOWN if drop > _reach_drop else REACH_UP) * delta))
		height -= _reach_drop
	else:
		_reach_drop = lerpf(_reach_drop, 0.0, 1.0 - exp(-6.0 * delta))
	height += _height - global_position.dot(global_basis.y)   # behind the capsule
	# Never so low that a leg folds up into the body: a foot on the ground holds the hips up; a
	# swinging foot (up a slope, over a step) stays below them instead of lifting them.
	if not free:
		for i in 2:
			if not _feet[i].swinging:
				height = maxf(height, feet[i].y + HumanBody.HIP_DROP + LEAST_LEG)
		for i in 2:
			if _feet[i].swinging:
				feet[i].y = minf(feet[i].y, height - HumanBody.HIP_DROP - LEAST_LEG)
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
	j[NECK_FRONT] = Basis(Vector3.UP, lerpf(chest_turn, head_turn, NECK_TWIST)) * Vector3.FORWARD
	var nod := clampf(look_pitch + chest_lean, -0.8, 1.05) - chest_lean   # as far as the neck lets it
	var head := Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, nod)
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD

	# The legs. In the air they hang, pushed straight when going up fast, the knees giving a
	# little at the top; falling a while, the knees come up a little and the legs paddle slowly.
	var falling := smoothstep(2.0, 9.0, -_rising) * _air if free else 0.0
	_wave = fposmod(_wave + delta * 0.8, 1.0)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var hip := pelvis + spine * Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		var at := 0 if i == 0 else 3
		var ankle := feet[i]
		var way := ways[i]
		var sole := soles[i]
		if free:
			var stretch := clampf(_rising / 3.0, 0.0, 1.0)
			var hanging := hip + Vector3(side * 0.02, -lerpf(0.7, 0.79, stretch), lerpf(0.07, 0.02, stretch) + (-0.07 if i == 0 else 0.04))
			var w := TAU * (_wave + 0.5 * i)
			hanging = hanging.lerp(hip + Vector3(side * 0.05, -0.6 + 0.04 * sin(w), (0.1 if i == 0 else -0.03) + 0.05 * cos(w)), falling * (1.0 - _flight))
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
			foot.shown = ankle - lag
			var pointed := clampf(_rising / 3.0, 0.0, 1.0) * (1.0 - _slide) * (1.0 - _flight) + _flight * maxf(-_forward_of(i, duty), 0.0) * 0.6
			way = Vector3(side * 0.05, -0.15 - 0.55 * pointed, -1.0).normalized()
			sole = Vector3(0.0, 1.0, 0.15 + 0.55 * pointed).normalized()
		else:
			_feet[i].loose = ankle
			_feet[i].shown = ankle - lag
			# Too far from the hip (the foot behind, the body risen): the heel comes up, the toes stay.
			# A foot ahead of the hip (reaching down a slope) rocks back on its heel instead, the
			# toes up, and rolls flat as the body comes over it; the one turns into the other
			# smoothly as the foot passes under the hip.
			var reach := LEG * SOFT_FROM
			_feet[i].pitch = 0.0
			if hip.distance_to(ankle) > reach:
				var axis := sole.cross(way).normalized()
				var toe := ankle + way * FOOT_LENGTH - sole * TOE_DROP
				var heel := ankle - sole * HumanBody.ANKLE - way * HEEL_BACK
				var ahead := smoothstep(-0.06, 0.06, hip.z - ankle.z)
				var heel_up := _rock(hip, ankle, toe, axis, 1.1, reach)
				var toes_up := _rock(hip, ankle, heel, -axis, ANKLE_UP, reach)
				ankle = (toe + (ankle - toe).rotated(axis, heel_up)).lerp(heel + (ankle - heel).rotated(axis, -toes_up), ahead)
				var turn := lerpf(heel_up, -toes_up, ahead)
				way = way.rotated(axis, turn)
				sole = sole.rotated(axis, turn)
				_feet[i].pitch = heel_up * (1.0 - ahead)
		j[HIP_L + at] = hip
		var reach_to := _soft_reach(hip, ankle)
		# The knee bends the way the foot points.
		var pole := way * Vector3(1.0, 0.0, 1.0)
		var knee := _knee(hip, reach_to, pole if pole.length_squared() > 0.01 else Vector3.FORWARD)
		j[KNEE_L + at] = knee
		# The ankle bends only so far (a slope, the heel up behind on it, a swing): from square to
		# the shin, down at most ANKLE_DOWN, up at most ANKLE_UP.
		# A swinging foot is held near square to the shin, not to the ground it is coming down on:
		# it lands heel first and then rolls onto the slope (FOOT_ROLL), rather than tipping over to
		# the slope just before it lands.
		var shin := (reach_to - knee).normalized()
		# About the foot's own side to side: the shin and the foot can lie nearly in line (a foot far
		# behind, crouched, its heel up), and an axis across both of them would turn the foot sideways.
		var axis := way.cross(sole)
		var foot_i := _feet[i]
		foot_i.follow = 0.0 if free else lerpf(foot_i.follow, 1.0 if foot_i.swinging else 0.0, 1.0 - exp(-FOOT_ROLL * delta))
		if axis.length_squared() > 1e-6:
			axis = axis.normalized()
			var flex := asin(clampf(way.dot(shin), -1.0, 1.0))
			var past := flex - clampf(flex, -ANKLE_UP, ANKLE_DOWN)
			if past != 0.0:
				way = way.rotated(axis, past)
				sole = sole.rotated(axis, past)
		if foot_i.follow > 0.001:
			# Square to the shin, about the foot's own side to side (steady whichever way the shin
			# points: behind the body in a swing it can lie nearly along the foot).
			var across := way.cross(sole)
			across = (across - shin * across.dot(shin)).normalized()
			var leg_way := across.cross(shin).rotated(across, -SWING_FLEX)
			way = way.slerp(leg_way, foot_i.follow).normalized()
			sole = sole.slerp(across.cross(leg_way), foot_i.follow)
			sole = (sole - way * sole.dot(way)).normalized()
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
	# Going up in a jump the arms reach up (half as far from a run), easing up and back down.
	var reaching := (1.0 - 0.5 * _flight) * (1.0 - _slide) if free and _rising > 0.8 and _swim < 0.5 else 0.0
	_reach = move_toward(_reach, reaching, (2.6 if reaching > _reach else 1.6) * delta)
	var reach := smoothstep(0.0, 1.0, _reach)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + upper * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		_arm_ahead[i] = move_toward(_arm_ahead[i], _forward_of(1 - i, duty), ARM_SPEED * delta)
		var angle := _arm_swing * _arm_ahead[i] + 0.08 * running * _walk + 0.3 * _crouch - 0.5 * _prepare
		var out := 0.13
		# Falling, the arms go out and wave slowly for balance, each its own way.
		var w := TAU * (_wave + 0.3 * i)
		angle = lerpf(lerpf(angle, 0.25 + 0.4 * falling + 0.3 * falling * sin(w), _air * (1.0 - _flight)), 0.35 - side * 0.3, _slide)
		out = lerpf(lerpf(out, 0.4 + 0.5 * falling + 0.15 * falling * cos(w * 1.3), _air * (1.0 - _flight)), 0.75, _slide)
		var fore := lerpf(angle + bend + maxf(angle, 0.0) * 0.4, 2.75, reach)
		angle = lerpf(angle, 2.5, reach)
		out = lerpf(out, 0.24, reach)
		var elbow := shoulder + upper * _arm(side, out, angle) * HumanBody.UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + upper * _arm(side, out * 0.5, fore) * HumanBody.FOREARM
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
		up = sin(PI * s) * (1.0 + 0.5 * running * (1.0 - s)) / (1.0 + 0.4 * running) * lift + climb * sin(PI * minf(s * 1.5, 1.0)) * 0.6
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
	# Never far from under its hip, nor turned far from the body (a fast spin, a sharp turn at a
	# run, a flung mouse): a foot on the ground slides and turns with it, rather than the leg
	# stretching off to the side or twisting round.
	var bounded := _bounded(i, local, _home(i, running), running)
	var toed := _toed(side)
	var turned := Vector2(toed.x, toed.z).angle_to(Vector2(forward.x, forward.z))
	if absf(turned) > FOOT_TWIST:
		forward = forward.rotated(Vector3.UP, turned - signf(turned) * FOOT_TWIST)
		forward = (forward - sole * forward.dot(sole)).normalized()
	if not foot.swinging and (bounded.distance_squared_to(local) > 1e-6 or absf(turned) > FOOT_TWIST):
		var back := _frame(foot.anchor).affine_inverse()
		foot.at = back * (global_transform * bounded)
		foot.way = back.basis * (global_basis * forward)
	local = bounded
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


## Where foot `i` stands, in the body's frame, standing still (the middle of its sole).
func _home(i: int, running: float) -> Vector3:
	return Vector3((-1.0 if i == 0 else 1.0) * lerpf(FEET_APART, 0.075, running), 0.0, -FEET_AHEAD)


## A place for foot `i` (the body's frame) brought within the legs' range round its home: a little
## out to its side, less in toward the other (never across it), further ahead and behind.
func _bounded(i: int, local: Vector3, home: Vector3, running: float) -> Vector3:
	var side := -1.0 if i == 0 else 1.0
	var off := Vector2(local.x - home.x, local.z - home.z)
	var across := FEET_OUT if off.x * side > 0.0 else FEET_IN
	var along := lerpf(FEET_ALONG, FEET_ALONG_RUN, running)
	var reach := Vector2(off.x / across, off.y / along)
	var out := local
	if reach.length_squared() > 1.0:
		reach = reach.normalized()
		out = Vector3(home.x + reach.x * across, local.y, home.z + reach.y * along)
	out.x = side * maxf(side * out.x, 0.05)
	return out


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

## Treading water when still or going slowly (the walk pace). Swimming at a jog, a breaststroke:
## the arms reach forward together, sweep out wide, come in under the chin and shoot forward
## again. Sprinting, a front crawl: each arm in turn pulls back under the body to the hip, comes
## out with the elbow high as that shoulder rolls up, and reaches forward into the water again.
## Both kick the same way, the legs straight and the feet pointed, beating up and down. The body
## lies along the way it swims, head down for a dive, and every change eases (STROKE_RATE,
## LIE_RATE).
func _in_water(delta: float, keys: bool, pace: int, look_pitch: float, look: float, back: bool) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	_stroke = move_toward(_stroke, 1.0 if keys and pace > 0 else 0.0, STROKE_RATE * delta)
	_crawl = move_toward(_crawl, 1.0 if keys and pace == 2 else 0.0, STROKE_RATE * delta)
	var swimming := smoothstep(0.0, 1.0, _stroke)
	var crawl := smoothstep(0.0, 1.0, _crawl)
	var wading := 1.0 if keys else 0.0   # treading, going along: a little more forward (or, going back, back)
	_kick = fposmod(_kick + delta * lerpf(0.8, 1.1, wading), 1.0)
	_paddle = fposmod(_paddle + delta * lerpf(0.6, 0.8, wading), 1.0)
	_stroke_phase = fposmod(_stroke_phase + delta * lerpf(0.7, 0.62, crawl), 1.0)
	_flutter = fposmod(_flutter + delta * lerpf(1.5, 1.9, crawl), 1.0)
	var c := _stroke_phase
	# Along the way it swims: level at the surface, pointing down to dive, up to surface.
	var going := Basis(Vector3.UP, -_yaw) * _velocity
	var climb := atan2(going.y, maxf(Vector2(going.x, going.z).length(), 0.05)) * smoothstep(0.3, 1.0, going.length())
	var lying := clampf(lerpf(1.2, 1.45, crawl) - climb, 0.05, 3.05)
	var upright := 0.15 + (-0.4 if back else 0.15) * wading
	_lie = lerpf(_lie, lerpf(upright if not cramped else 1.4, lying, swimming), 1.0 - exp(-LIE_RATE * delta))
	var breath := (0.5 - 0.5 * cos(TAU * c)) * (1.0 - crawl)   # breaststroke: the chest comes up as the hands come in
	var tilt := _lie - 0.14 * swimming * breath
	_tilt = tilt
	var turn := Basis(Vector3.RIGHT, -tilt)
	# The crawl rolls the body toward the arm that pulls, so the other shoulder comes up.
	var roll := 0.42 * sin(TAU * (c - 0.5)) * crawl * swimming
	var shoulders := Basis(Vector3.UP, roll)
	var hips := Basis(Vector3.UP, roll * 0.4)
	var pivot := Vector3(0.0, SWIM_PIVOT, 0.0)
	var pelvis := Vector3(0.0, PELVIS, 0.0)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + Vector3.UP * HumanBody.CHEST_LENGTH
	j[FRONT] = hips * Vector3.FORWARD
	j[CHEST_FRONT] = shoulders * Vector3.FORWARD
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var k := TAU * (_kick + 0.5 * i)
		var hip := pelvis + hips * Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		# Treading: the feet go round in slow circles, one after the other.
		var treading := Vector3(side * 0.04, -0.66 + 0.07 * cos(k), -0.08 + 0.13 * sin(k))
		# The kick: the legs nearly straight, beating in turn; the knee gives a little going up.
		var beat := sin(TAU * (_flutter + 0.5 * i))
		var kicking := Vector3(side * 0.05, -0.78 + 0.035 * maxf(beat, 0.0), 0.11 * beat)
		var ankle := hip + treading.lerp(kicking, swimming)
		var at := 0 if i == 0 else 3
		j[HIP_L + at] = hip
		j[KNEE_L + at] = _knee(hip, ankle, Vector3(side * 0.04, 0.0, -1.0))
		j[ANKLE_L + at] = ankle
		# Pointed: down a little treading, straight on from the shin swimming (never bent back).
		var foot := Basis(Vector3.RIGHT, -lerpf(0.55, 1.35, swimming))
		j[FOOT_L + i] = foot * Vector3.FORWARD
		j[SOLE_L + i] = foot * Vector3.UP
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var shoulder := j[NECK_J] + shoulders * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		# Treading: the hands sweep to and fro out in front.
		var round := TAU * (_paddle + 0.5 * i)
		var tread_up := _arm(side, 0.45 + 0.08 * cos(round), 1.05 + 0.2 * sin(round))
		var tread_fore := _arm(side, 0.135, 2.05 + 0.2 * sin(round) - 0.25 * cos(round))
		# The strokes: the upper arm's angle forward from hanging down and how far out, then the
		# forearm's (lying, past a right angle is ahead of the head).
		var breast := _cyclic(_BREASTSTROKE, c)
		var front := _cyclic(_CRAWL, c + 0.5 * i, true)
		var up_way := _blend(tread_up, _blend(_arm(side, breast.y, breast.x), shoulders * _arm(side, front.y, front.x), crawl), swimming)
		var fore_way := _blend(tread_fore, _blend(_arm(side, breast.w, breast.z), shoulders * _arm(side, front.w, front.z), crawl), swimming)
		var elbow := shoulder + up_way * HumanBody.UPPER_ARM
		var at := 0 if i == 0 else 3
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = elbow
		j[WRIST_L + at] = elbow + fore_way * HumanBody.FOREARM
	# The whole body turns about the chest to lie in the water.
	for i: int in [PELVIS_J, WAIST_J, NECK_J, HIP_L, KNEE_L, ANKLE_L, HIP_R, KNEE_R, ANKLE_R, SHOULDER_L, ELBOW_L, WRIST_L, SHOULDER_R, ELBOW_R, WRIST_R]:
		j[i] = pivot + turn * (j[i] - pivot)
	for i: int in [FRONT, FOOT_L, FOOT_R, SOLE_L, SOLE_R, CHEST_FRONT]:
		j[i] = turn * j[i]
	# The head looks where they look, as far as the neck lets it from the chest lying as it does
	# (turned about the chest's own way up, so it turns rather than rolls). The neck takes some.
	var chest := turn * shoulders
	var seen := chest.inverse() * (Basis(Vector3.UP, look) * Basis(Vector3.RIGHT, look_pitch) * Vector3.FORWARD)
	var head_turn := clampf(atan2(-seen.x, -seen.z), -HEAD_TURN, HEAD_TURN)
	var head_nod := clampf(asin(clampf(seen.y, -1.0, 1.0)), -0.5, lerpf(1.25, 0.8, crawl * swimming))
	var head := chest * Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, head_nod)
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD
	j[NECK_UP] = chest * (Basis(Vector3.RIGHT, 0.4 * head_nod) * Vector3.UP)
	j[NECK_FRONT] = chest * (Basis(Vector3.UP, head_turn * NECK_TWIST) * Vector3.FORWARD)
	return j


# ------------------------------------------------------------------ climbing

## The hands' turns on a ladder, [left, right], each (phase, first rung, share): its rung is first + 2n
## while the body is up to phase + 2n rungs up it, and it moves to the next (two rungs on) while the
## body goes the share of a rung on from there (_limb()). Hand over hand on a ladder, each with the
## foot on the other side; on a narrow one both hands, then both feet.
static func climb_hands(kind: int) -> Array[Vector3]:
	if kind == Climb.NARROW:
		return [Vector3(0.0, 1.0, 0.8), Vector3(0.15, 1.0, 0.8)]
	return [Vector3(1.0, 2.0, 0.9), Vector3(0.0, 1.0, 0.9)]


## The feet's, the same way: low enough under the hands to stand on rungs near the bottom of the body.
static func climb_feet(kind: int, rung: float) -> Array[Vector3]:
	var first := _lowest_foot(rung)
	if kind == Climb.NARROW:
		return [Vector3(1.0, first + 1, 0.8), Vector3(1.15, first + 1, 0.8)]
	return [Vector3(0.1, first, 0.85), Vector3(1.1, first + 1, 0.85)]


## The rung the left foot stands on with the body at the foot of the ladder: low enough under the
## hands to stand on rungs near the bottom of the body, even (the left hand's rungs: staggered handles).
static func _lowest_foot(rung: float) -> int:
	var first := roundi((0.02 - Climb.HANDS + rung) / rung)
	return first - posmod(first, 2)


## A hand or foot `limb` (climb_hands()) with the body `u` rungs up: (the rung it was last on, 0..1 of
## its way to the next).
static func _limb(u: float, limb: Vector3) -> Vector2:
	var x := u - limb.x
	var round := floorf(x / 2.0)
	return Vector2(limb.y + 2.0 * round, smoothstep(0.0, 1.0, clampf((x - 2.0 * round) / limb.z, 0.0, 1.0)))


## The climbing pose, in the ladder's or ledge's frame (climb_basis): y up it, -z toward it.
func _climbing(look_yaw: float, look_pitch: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var mantle := climb == Climb.MANTLE
	var t := clampf(climb_at, 0.0, 1.0)   # pulling up
	var r := maxf(climb_rung, 0.05)        # on a ladder
	var u := climb_at
	var hands := climb_hands(climb)
	var feet := climb_feet(climb, r)
	if climb_mirror:
		hands.reverse()
		feet.reverse()
	var grip_z := -Climb.STANDOFF
	var hand_x := 0.045 if climb == Climb.NARROW else 0.2 if climb == Climb.STAGGERED else 0.17
	var foot_x := 0.065 if climb == Climb.NARROW else 0.2 if climb == Climb.STAGGERED else 0.11
	# Pulling up: the ledge's edge (its top, above the wall under it) from the feet, the hips by it.
	var edge := Vector3.ZERO
	var pelvis: Vector3
	var lean := 0.1
	if mantle:
		var moved := Climb.mantle_body(t, climb_rung, climb_edge, climb_way)
		var hips := Climb.mantle_pelvis(t, climb_rung, climb_edge, climb_way)
		edge = Vector3(0.0, climb_rung - moved.x, -(climb_edge - moved.y))
		pelvis = edge + Vector3(0.0, hips.x, hips.y)
		lean = 0.15 + 0.55 * smoothstep(0.45, 0.7, t) * (1.0 - smoothstep(0.85, 1.0, t))
	else:
		# As high as the lowest rung the feet stand on lets the legs reach it, all the way up.
		pelvis = Vector3(0.0, _rung_height(_lowest_foot(r), 0.0, r) + HumanBody.ANKLE + 0.72, 0.0)
	var spine := Basis(Vector3.RIGHT, -lean)
	var upper := Basis(Vector3.RIGHT, -lean * 0.8)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + spine * Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + upper * Vector3.UP * HumanBody.CHEST_LENGTH
	j[FRONT] = Vector3.FORWARD
	j[CHEST_FRONT] = upper * Vector3.FORWARD
	# The head looks where they look, as far as the neck lets it.
	var seen := climb_basis.orthonormalized().inverse() * (Basis(Vector3.UP, look_yaw) * Basis(Vector3.RIGHT, look_pitch) * Vector3.FORWARD)
	seen = upper.inverse() * seen
	var head_turn := clampf(atan2(-seen.x, -seen.z), -HEAD_TURN * 0.8, HEAD_TURN * 0.8)
	var nod := clampf(asin(clampf(seen.y, -1.0, 1.0)), -0.8, 1.0)
	var head := upper * Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, nod)
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD
	j[NECK_UP] = upper * (Basis(Vector3.RIGHT, 0.3 * nod) * Vector3.UP)
	j[NECK_FRONT] = upper * (Basis(Vector3.UP, head_turn * NECK_TWIST) * Vector3.FORWARD)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var at := 0 if i == 0 else 3
		var hip := pelvis + spine * Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		var ankle: Vector3
		var way := Vector3.FORWARD
		var sole := Vector3.UP
		if mantle:
			# Against the wall under the edge (or on the ground there), then up onto the ledge (the
			# right foot first), then standing on it under the hips.
			var wall := Vector3(side * 0.11, maxf(pelvis.y - 0.78, edge.y - climb_rung + HumanBody.ANKLE), edge.z + 0.13)
			var stand := Vector3(side * FEET_APART, HumanBody.ANKLE, pelvis.z + HEEL - FEET_AHEAD)
			var on_ledge := edge + Vector3(side * 0.1, HumanBody.ANKLE, -0.16)
			if i == 1:
				var up_on := smoothstep(0.45, 0.72, t)
				ankle = wall.lerp(on_ledge, up_on) + Vector3(0.0, 0.12, 0.1) * sin(PI * up_on)
				ankle = ankle.lerp(stand, smoothstep(0.85, 1.0, t))
			else:
				var up_on := smoothstep(0.7, 0.95, t)
				ankle = wall.lerp(stand, up_on) + Vector3(0.0, 0.15, 0.08) * sin(PI * up_on)
			way = Vector3(0.0, -0.25 * (1.0 - smoothstep(0.8, 1.0, t)), -1.0).normalized()
			sole = Vector3(0.0, 1.0, -way.y).normalized()
		else:
			# On rungs, toes on them; below the ladder's lowest, hanging.
			var hanging := hip + Vector3(side * 0.03, -0.78, -0.05)
			var limb := _limb(u, feet[i])
			var low := int(limb.x)
			var spots: Array[Vector3] = []
			for k: int in [low, low + 2]:
				spots.append(Vector3(side * foot_x, _rung_height(k, u, r) + HumanBody.ANKLE + 0.01, grip_z + 0.11) if k >= 0 and k <= climb_top else hanging)
			ankle = spots[0].lerp(spots[1], limb.y) + Vector3(0.0, 0.04, 0.12) * sin(PI * limb.y)
			var dangling := 0.0
			if low < 0:
				dangling = 1.0 - limb.y if low + 2 >= 0 and low + 2 <= climb_top else 1.0
			way = Vector3.FORWARD.lerp(Vector3(0.0, -0.4, -1.0).normalized(), dangling).normalized()
			sole = Vector3.UP.lerp(Vector3(0.0, 1.0, 0.4).normalized(), dangling).normalized()
		var reach_to := _soft_reach(hip, ankle)
		j[HIP_L + at] = hip
		j[KNEE_L + at] = _knee(hip, reach_to, Vector3(side * 0.25, 0.0, -1.0))
		j[ANKLE_L + at] = reach_to
		j[FOOT_L + i] = way
		j[SOLE_L + i] = sole
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var at := 0 if i == 0 else 3
		var shoulder := j[NECK_J] + upper * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		var wrist: Vector3
		if mantle:
			# On the ledge's top, until standing; then down at the sides.
			var on_top := edge + Vector3(side * 0.2, 0.04, -0.05)
			var down := shoulder + Vector3(side * 0.08, -0.5, 0.02)
			wrist = on_top.lerp(down, smoothstep(0.82, 1.0, t))
		else:
			var limb := _limb(u, hands[i])
			var held := lerpf(_rung_height(limb.x, u, r), _rung_height(limb.x + 2.0, u, r), limb.y)
			wrist = Vector3(side * hand_x, held - 0.05, grip_z + 0.06) + Vector3(0.0, 0.0, 0.1) * sin(PI * limb.y)
		var to := wrist - shoulder
		if to.length() > ARM - 0.005:   # never past the arm's length
			wrist = shoulder + to.normalized() * (ARM - 0.005)
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = _elbow(shoulder, wrist, Vector3(side * 0.8, -0.5, 0.5))
		j[WRIST_L + at] = wrist
	return j


## Sitting in a driver's seat, in its frame: y up its back, -z the way it faces, from the floor under
## the hips. Both hands hold the steering wheel's rim (_hands), the feet are by the pedals.
func _sitting(look_yaw: float, look_pitch: float) -> PackedVector3Array:
	var j := PackedVector3Array()
	j.resize(JOINTS)
	var seat := Vector3(0.0, SEAT_HEIGHT, 0.0)
	var pelvis := seat + Vector3(0.0, 0.1, 0.02)
	var spine := Basis(Vector3.RIGHT, 0.1)   # leaning back
	var upper := Basis(Vector3.RIGHT, -0.06)
	j[PELVIS_J] = pelvis
	j[WAIST_J] = pelvis + spine * Vector3.UP * HumanBody.PELVIS_LENGTH
	j[NECK_J] = j[WAIST_J] + upper * Vector3.UP * HumanBody.CHEST_LENGTH
	j[FRONT] = spine * Vector3.FORWARD
	j[CHEST_FRONT] = upper * Vector3.FORWARD
	var head_turn := clampf(wrapf(look_yaw, -PI, PI), -HEAD_TURN * 0.9, HEAD_TURN * 0.9)
	var nod := clampf(look_pitch, -0.8, 1.0)
	var head := Basis(Vector3.UP, head_turn) * Basis(Vector3.RIGHT, nod)
	j[HEAD_UP] = head * Vector3.UP
	j[HEAD_FRONT] = head * Vector3.FORWARD
	j[NECK_UP] = Basis(Vector3.RIGHT, 0.3 * nod - 0.06) * Vector3.UP
	j[NECK_FRONT] = Basis(Vector3.UP, head_turn * NECK_TWIST) * Vector3.FORWARD
	var wheel := seat + WHEEL_AHEAD
	var column := (WHEEL_AHEAD - WHEEL_FOOT).normalized()
	_hands.resize(2)
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var at := 0 if i == 0 else 3
		var hip := pelvis + Vector3(side * HumanBody.HIP_WIDTH, -HumanBody.HIP_DROP, 0.0)
		# The right foot is on the throttle or, braking, moves over to the brake.
		var press := maxf(seat_throttle, seat_brake) if i == 1 else 0.0
		var ankle := Vector3(side * 0.13 - (0.08 * seat_brake if i == 1 else 0.0), 0.12, -0.56 - 0.03 * press)
		ankle = _soft_reach(hip, ankle)
		j[HIP_L + at] = hip
		j[KNEE_L + at] = _knee(hip, ankle, Vector3(side * 0.35, 1.0, -0.4))
		j[ANKLE_L + at] = ankle
		var way := Vector3(side * 0.12, 0.3 - 0.35 * press, -1.0).normalized()
		j[FOOT_L + i] = way
		j[SOLE_L + i] = (Vector3.UP - way * way.y).normalized()
		var shoulder := j[NECK_J] + upper * Vector3(side * HumanBody.SHOULDER_WIDTH, -HumanBody.SHOULDER_DROP, 0.0)
		# The palm on the rim's outside, the thumb along it, the fingers round its far side.
		var out := Vector3(side, 0.0, 0.0).rotated(column, side * 0.05 - seat_turn * WHEEL_SLIP)
		var grip := wheel + out * WHEEL_RADIUS + column * 0.014
		var fingers := (grip - shoulder).normalized().slerp(-column, 0.45)
		fingers = (fingers - out * fingers.dot(out)).normalized()
		_hands[i] = HumanBody.frame(fingers, out.cross(column) * -side)
		var wrist := grip - fingers * HAND_HOLD.x + out * HAND_HOLD.y
		wrist = shoulder + (wrist - shoulder).limit_length(ARM - 0.005)
		j[SHOULDER_L + at] = shoulder
		j[ELBOW_L + at] = _elbow(shoulder, wrist, Vector3(side * 0.7, -1.0, 0.2))
		j[WRIST_L + at] = wrist
	return j


## How high rung `k` of a ladder is above the feet, the body `u` rungs up it, `r` metres apart.
static func _rung_height(k: float, u: float, r: float) -> float:
	return (k - u) * r - r + Climb.HANDS


## The elbow, for a shoulder and a wrist within reach, bending toward `pole`.
static func _elbow(shoulder: Vector3, wrist: Vector3, pole: Vector3) -> Vector3:
	var to := wrist - shoulder
	var way := to.normalized() if to.length_squared() > 1e-8 else Vector3.DOWN
	var upper := HumanBody.UPPER_ARM
	var fore := HumanBody.FOREARM
	var d := clampf(to.length(), 0.05, upper + fore - 0.00005)
	var cosine := clampf((upper * upper + d * d - fore * fore) / (2.0 * upper * d), -1.0, 1.0)
	var bend := pole - way * pole.dot(way)
	bend = bend.normalized() if bend.length_squared() > 1e-8 else Vector3.BACK
	return shoulder + way * upper * cosine + bend * upper * sqrt(1.0 - cosine * cosine)


# The breaststroke's arms through one stroke (evenly spaced, round again): the upper arm's angle
# forward from hanging down (past a right angle: over the head, which lying is ahead) and how far
# out; the forearm's angle and how far out (less than nothing: in toward the other hand). Ahead,
# the arms stay a little short of straight up, or the armpits would stretch out flat.
const _BREASTSTROKE: Array[Vector4] = [
	Vector4(2.72, 0.16, 2.95, -0.05),  # gliding, reaching ahead, the hands together
	Vector4(2.68, 0.45, 2.9, 0.3),     # the hands part
	Vector4(2.4, 0.85, 2.25, 0.55),    # wide, the forearms pulling back
	Vector4(1.6, 0.55, 2.85, -0.55),   # in under the chest, the hands together under the chin
	Vector4(2.35, 0.22, 2.9, -0.15),   # shot forward
	Vector4(2.72, 0.15, 2.95, -0.05)]
# The crawl's arm, the same way, one arm's whole round: the upper arm goes on round over the back
# (its angle runs on down past hanging, through behind, to ahead again: a turn less), the elbow
# high and out; the forearm hangs from it and swings forward.
const _CRAWL: Array[Vector4] = [
	Vector4(2.75, 0.22, 2.9, 0.18),    # in the water ahead of its shoulder, reaching
	Vector4(2.45, 0.2, 2.05, 0.0),     # the catch: elbow high, the forearm down
	Vector4(1.8, 0.28, 1.3, -0.15),    # pulling under the chest
	Vector4(0.95, 0.22, 0.65, 0.0),    # pushing back
	Vector4(0.2, 0.15, 0.12, 0.05),    # the hand by the thigh
	Vector4(-0.75, 0.55, 0.25, 0.3),   # out: the elbow comes up
	Vector4(-1.75, 0.95, 1.35, 0.6),   # over, high and wide, the hand hanging near the water
	Vector4(-2.7, 0.75, 2.5, 0.5)]     # reaching forward beside the head to go in


## Through evenly spaced keys that go round (0..1 once round), smoothly (Catmull-Rom). `turning`:
## the keys' first value is an angle that goes a whole turn down each time round.
static func _cyclic(keys: Array[Vector4], t: float, turning := false) -> Vector4:
	var n := keys.size()
	var f := fposmod(t, 1.0) * n
	var k := int(f)
	var at := func(m: int) -> Vector4:
		var key: Vector4 = keys[posmod(m, n)]
		if turning:
			key.x -= TAU * floorf(float(m) / n)
		return key
	return (at.call(k) as Vector4).cubic_interpolate(at.call(k + 1), at.call(k - 1), at.call(k + 2), f - k)


# ------------------------------------------------------------------ limbs

## How far (radians, at most `most`) the foot must turn about `pivot` (on `axis`) for its ankle to
## come within `reach` of the hip.
static func _rock(hip: Vector3, ankle: Vector3, pivot: Vector3, axis: Vector3, most: float, reach: float) -> float:
	var low := 0.0
	var high := most
	for k in 8:
		var mid := (low + high) * 0.5
		if hip.distance_to(pivot + (ankle - pivot).rotated(axis, mid)) > reach:
			low = mid
		else:
			high = mid
	return high


## Where a leg from `hip` reaches toward `ankle`: all the way up to SOFT_FROM of its length, past
## that less and less further, never quite straight (else a little further wants a lot more of the
## knee, and it snaps straight and back each stride).
static func _soft_reach(hip: Vector3, ankle: Vector3) -> Vector3:
	var to := ankle - hip
	var d := to.length()
	var soft := LEG * SOFT_FROM
	if d <= soft:
		return ankle
	var room := LEG - soft
	return hip + to / d * (soft + room * (1.0 - exp(-(d - soft) / room)))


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
