class_name WaterMotion
extends Node3D
## Everything that moves in water stirs it the same way, whatever it is and however large: people,
## animals, blocks, vehicles, ships, falling in, wading, driving through, surfacing. Rings, wakes and
## swell come from one simulation of the surface on the graphics card (water_motion.glsl), which the
## sea, lakes and rivers add to their own waves (water_motion.gdshaderinc); water thrown up is drawn
## by WaterSplashes.
##
## What it needs to know of a mover are kMoverNumbers numbers (UnpPhysicsWorld.get_water_movers): where
## it is, how long, wide and high it is, how far in the water, how it moves. All bodies of the physics
## are in there by themselves. People are added each frame as they are drawn (add_person(): torso, hands
## and feet), as is anything else that isn't a body of the physics here (add_mover()).
##
## Cost: three squares of water around the camera (LEVELS), each coarser and wider, so a ship costs no
## more than a swimmer. A mover stirs the squares its size suits. A square in which nothing has moved
## for a while isn't worked out and the water's shaders leave it out; with nothing in the water at all
## this costs next to nothing.
##
## Rivers: the squares are carried along by the current where the camera is, so rings drift down the
## river and what stands still in it has a wake.
##
## Vehicles keep water out of their closed spaces (UnpBakedVehicle.get_dry_spaces()): show_dry().
##
## Multiplayer: every machine works it out from what it sees moving. Nothing is sent.

## Each square: metres to a cell (a divisor of 4096), metres per second its waves run (as real ones
## of the length it shows do), what is left of a wave after a second, seconds a wave may last, what is
## left of foam after a second, the highest wave.
const LEVELS: Array[Array] = [
	[0.125, 1.15, 0.5, 8.0, 0.5, 0.3],
	[1.0, 3.2, 0.72, 25.0, 0.8, 1.0],
	[4.0, 7.5, 0.9, 80.0, 0.93, 3.0],
]
const NAMES: Array[StringName] = [&"motion_near", &"motion_middle", &"motion_far"]
const CENTRES: Array[StringName] = [&"motion_near_centre", &"motion_middle_centre", &"motion_far_centre"]
const DRY: Array[StringName] = [&"dry_spaces_0", &"dry_spaces_1", &"dry_spaces_2", &"dry_spaces_3"]
const SIZES: Array[Array] = [[128, 128, 128], [256, 128, 128], [256, 256, 256], [512, 256, 256]]   # cells along a side, per Settings.QUALITY_TIERS
const STEP := 1.0 / 60.0         # seconds
const MOST_STEPS := 3            # to a frame: slower than that, the water runs slower
const MOST_MOVERS := 24
const REPEATS := 4096.0          # metres after which places repeat (WorldView.ORIGIN_STEP is a multiple)
const PUSH := 1.1                # of the water it displaces, what a mover raises
const FROTH := 0.8               # foam left by what has run over a place fast
const JUMP := 4.0                # metres in a frame, and more than its speed: it was put there, it didn't move
const FALLS_IN := 1.2            # m/s from which something falling in splashes
const LAPS := 0.5                # m/s over its waterline from which drops fly off it
const PEOPLE_TO := 60.0          # metres from the camera within which people stir the water
const LIMBS_TO := 25.0           # and their hands and feet by themselves
const MOST_LIMB_SPEED := 9.0     # m/s (a pose that jumps is no stroke)
const RUNS := 2.2                # m/s through the water from which it is thrown up
const FLOATS := 16               # numbers to a mover in the shader's buffer
const NUMBERS := UnpPhysicsWorld.kMoverNumbers

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var view: WorldView
@export var lighting: LightingRig
@export var vehicles: Vehicles

var splashes := WaterSplashes.new()

var _device: RenderingDevice
var _shader := RID()
var _pipeline := RID()
var _buffer := RID()
var _maps: Array[Array] = []       # per square: [written to, read from], RIDs, owned by the rendering thread
var _sets: Array[RID] = []
var _shown: Array[Texture2DRD] = []
var _sizes: Array = SIZES[2]
var _corners: Array[Vector2i] = [Vector2i.MAX, Vector2i.MAX, Vector2i.MAX]
var _still := PackedFloat32Array([1e6, 1e6, 1e6])   # seconds since something stirred each square
var _known := {}                   # a mover's number -> [x, z, along x, along z, metres of water displaced, above, when it splashes next]
var _others := PackedFloat64Array()
var _limbs := {}                   # the number of a hand or foot -> its place in the world last frame, and the frame
var _frame := 0
var _drift := Vector2.ZERO         # how far the current has carried the squares
var _behind := 0.0                 # seconds not yet worked out
var _held := false
var _dry_shown := []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	process_priority = 103   # after the vehicles, the player and the view
	add_child(splashes)
	_device = RenderingServer.get_rendering_device()
	if _device == null:   # headless
		set_process(false)
		return
	for i in LEVELS.size():
		_shown.append(Texture2DRD.new())
		_maps.append([])
		_sets.append(RID())
	_read_quality()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "graphics" and key == "quality":
			_read_quality())
	for material in _waters():
		for i in LEVELS.size():
			material.set_shader_parameter(NAMES[i], _shown[i])


func _exit_tree() -> void:
	if _device:
		for material in _waters():
			material.set_shader_parameter(&"motion_shown", Vector3.ZERO)
			material.set_shader_parameter(&"dry_count", 0)
			for name_ in NAMES + DRY:
				material.set_shader_parameter(name_, null)
		for texture in _shown:
			texture.texture_rd_rid = RID()
		RenderingServer.call_on_render_thread(_free_all.bind(_device, _maps, _sets, [_pipeline, _shader, _buffer]))


static func _free_all(device: RenderingDevice, maps: Array[Array], sets: Array[RID], rest: Array) -> void:
	for rid: RID in sets:
		if rid.is_valid() and device.uniform_set_is_valid(rid):
			device.free_rid(rid)
	for pair in maps:
		for rid: RID in pair:
			device.free_rid(rid)
	for rid: RID in rest:
		if rid.is_valid():
			device.free_rid(rid)


static func _waters() -> Array[ShaderMaterial]:
	return [MaterialLibrary.water(), MaterialLibrary.get_material(&"inland_water") as ShaderMaterial, MaterialLibrary.get_material(&"inland_water_turned") as ShaderMaterial]


func _read_quality() -> void:
	_sizes = SIZES[maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))]
	for i in LEVELS.size():
		_corners[i] = Vector2i.MAX
		_still[i] = 1e6
	RenderingServer.call_on_render_thread(_make_maps.bind(_sizes.duplicate()))


## The world stands still (photo mode's pause).
func set_held(on: bool) -> void:
	_held = on


## Something that isn't in the physics here, for this frame: `number` stays the same from frame to
## frame (above 2^32), `middle` in the scene, `frame` its axes, `half` half its size along them,
## `velocity` in the scene.
func add_mover(number: int, middle: Vector3, frame: Basis, half: Vector3, velocity: Vector3) -> void:
	_others.append_array(physics_world.make_water_mover(number, middle, frame, half, velocity))


## Someone, for this frame, where their body is drawn: `who` they are (a peer's number), `velocity` in the scene.
func add_person(who: int, rig: CharacterRig, velocity: Vector3) -> void:
	var eye := get_viewport().get_camera_3d().global_position
	var away := eye.distance_to(rig.global_position)
	if away > PEOPLE_TO or not physics_world.is_near_water(rig.global_position, Player.HEIGHT + 0.3):
		return
	var number := (1 << 33) + who * 8
	var parts := rig.wet_parts()
	var way := parts[1]
	var upright := physics_world.get_upright(parts[0]).y
	var stands := absf(way.dot(upright))   # else it lies in the water, and the legs hardly stir it
	var side := way.cross(upright)
	side = side.normalized() if side.length() > 0.05 else way.cross(Vector3.RIGHT if absf(way.x) < 0.9 else Vector3.BACK).normalized()
	add_mover(number, parts[0] - way * 0.35 * stands, Basis(side, way, side.cross(way)), Vector3(Player.RADIUS, lerpf(0.55, Player.HEIGHT * 0.5, stands), Player.RADIUS), velocity)
	if away > LIMBS_TO:
		return
	var step := maxf(get_process_delta_time(), 1e-3)
	for i in 4:
		var at := parts[2 + i]
		var place := physics_world.to_world(at)
		var last: Array = _limbs.get(number + 1 + i, [])
		_limbs[number + 1 + i] = [place, _frame]
		if last.is_empty() or _frame - int(last[1]) > 2:
			continue
		var was := physics_world.from_world(last[0][0], last[0][1], last[0][2])
		var moves := (at - was) / step
		if moves.length() < MOST_LIMB_SPEED + velocity.length():
			add_mover(number + 1 + i, at, Basis.IDENTITY, Vector3.ONE * (0.07 if i < 2 else 0.09), moves)


## The scene's origin moved.
func shift(move: Transform3D) -> void:
	splashes.shift(move)


## How many movers stirred the water in the last frame (for tests and the performance view).
func count() -> int:
	return _known.size()


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if _held or camera == null:
		_others.clear()
		return
	var started := PerfStats.begin()
	var at := camera.global_position
	var movers := PackedFloat64Array()
	_frame += 1
	if player != null and not player.is_seated():
		add_person(0, player.rig(), player.velocity())
	if _limbs.size() > 64:
		for number: int in _limbs.keys():
			if _frame - int(_limbs[number][1]) > 2:
				_limbs.erase(number)
	if view.altitude_above_ground < 2000.0:
		movers = physics_world.get_water_movers(at, float(_sizes[2]) * float(LEVELS[2][0]) * 0.5, MOST_MOVERS)
		movers.append_array(_others)
	_others.clear()
	_show_dry(at)
	if movers.is_empty() and _still[0] > LEVELS[0][3] and _still[1] > LEVELS[1][3] and _still[2] > LEVELS[2][3]:
		if not _known.is_empty():
			_known.clear()
		splashes.update(physics_world.get_upright(at), _splash_color(), delta)
		PerfStats.end(&"Water ripples", started)
		return
	var flow: Vector2 = physics_world.get_water(at).get("flow", Vector2.ZERO)
	if flow == Vector2.ZERO and not movers.is_empty():
		flow = Vector2(movers[13], movers[14])
	_behind = minf(_behind + delta, STEP * MOST_STEPS)
	var steps := int(_behind / STEP)
	_behind -= steps * STEP
	var bodies := _follow(movers, flow, at, delta)
	if steps > 0:
		_drift = (_drift + flow * STEP * steps).posmod(REPEATS)
		_work_out(bodies, steps, camera)
	_show(steps)
	splashes.update(physics_world.get_upright(at), _splash_color(), delta)
	PerfStats.end(&"Water ripples", started)


## What each mover did since the last frame: [x, z, along x, along z, metres of water displaced: before,
## then the same now, half its length, half its width, speed through the water, how much of it is in].
func _follow(movers: PackedFloat64Array, flow: Vector2, eye: Vector3, delta: float) -> Array[PackedFloat64Array]:
	var out: Array[PackedFloat64Array] = []
	var known := {}
	for k in movers.size() / NUMBERS:
		var o := k * NUMBERS
		var number := int(movers[o])
		var at := Vector2(movers[o + 1], movers[o + 2])
		var above := movers[o + 4]
		var high := movers[o + 5]
		var along := Vector2(movers[o + 6], movers[o + 7])
		var long := movers[o + 8]
		var wide := movers[o + 9]
		var velocity := Vector3(movers[o + 10], movers[o + 11], movers[o + 12])
		# The deeper, the less of it shows at the surface.
		var reach := maxf(wide * 2.0, 0.2)
		var pushed := reach * (exp(minf(above + high, 0.0) / reach) - exp(minf(above - high, 0.0) / reach))
		var now := PackedFloat64Array([at.x, at.y, along.x, along.y, pushed])
		var was: Array = _known.get(number, [])
		if was.is_empty() or Vector2(was[0], was[1]).distance_to(at) > JUMP + 2.0 * velocity.length() * delta:
			was = [at.x, at.y, along.x, along.y, pushed, above, 0.0]
		var through := Vector2(velocity.x, velocity.z) - Vector2(movers[o + 13], movers[o + 14])
		var next := _splash(was, movers, o, through, eye, delta)
		known[number] = [at.x, at.y, along.x, along.y, pushed, above, next]
		if pushed <= 0.001 and was[4] <= 0.001:
			continue
		if Vector2(was[2], was[3]).dot(along) < 0.0:   # the same line the other way round
			was[2] = -was[2]
			was[3] = -was[3]
		var one := PackedFloat64Array([was[0], was[1], was[2], was[3], was[4]])
		one.append_array(now)
		one.append_array([long, wide, through.length(), clampf(pushed / minf(reach, 2.0 * high), 0.0, 1.0)])
		out.append(one)
	_known = known
	return out


## Water thrown up by a mover, where it falls in or runs through the surface. Returns in how many
## seconds it may throw up more.
func _splash(was: Array, movers: PackedFloat64Array, o: int, through: Vector2, eye: Vector3, delta: float) -> float:
	var above := movers[o + 4]
	var high := movers[o + 5]
	var long := movers[o + 8]
	var wide := movers[o + 9]
	var wait: float = was[6] - delta
	var at := physics_world.from_world(movers[o + 1], movers[o + 3], movers[o + 2])
	var size := sqrt(long * wide)
	if eye.distance_to(at) > 60.0 + size * 160.0:
		return wait
	var upright := physics_world.get_upright(at)
	var along := Vector2(movers[o + 6], movers[o + 7])
	var across := Vector2(-along.y, along.x)
	var down := -movers[o + 11]
	if was[5] > high and above <= high and down > FALLS_IN:
		# Fell in: one crown for a small thing, a ring of them for what is long or large.
		var force := clampf(down / 9.0, 0.15, 1.6)
		var many := clampi(roundi((long + wide) / maxf(wide, 0.6)), 1, 10) if long + wide > 1.4 else 1
		var each := clampf(minf(size, wide * 1.3) * 1.5 * force, 0.12, 14.0)
		for i in many:
			var angle := TAU * i / many + _rng.randf_range(-0.2, 0.2)
			var from := (along * cos(angle) * long + across * sin(angle) * wide) * (0.85 if many > 1 else 0.0)
			var out := upright * Vector3(from.x, 0.0, from.y).normalized() * down * 0.25 if many > 1 else Vector3.ZERO
			splashes.add(at + upright * Vector3(from.x, 0.0, from.y), each * _rng.randf_range(0.8, 1.15), out, 1.0)
		return 0.25
	var speed := through.length()
	if wait > 0.0 or above >= high or above <= -high:
		return wait
	# Drops fly off it all along its waterline, outwards, the more the faster it goes through the water or
	# dips into it: mostly off the sides that meet the water.
	var dips := absf(down)
	var lively := speed + 1.5 * dips
	if lively > LAPS:
		var go := through / maxf(speed, 0.01)
		var many := clampi(roundi((long + wide) * 0.6 + 0.8), 1, 8)
		var drops := clampf((0.05 + 0.035 * lively) * pow(maxf(size, 0.05), 0.4), 0.03, 0.9)
		for i in many:
			var angle := _rng.randf() * TAU
			var c := Vector2(cos(angle), sin(angle))
			c /= pow(pow(absf(c.x), 2.5) + pow(absf(c.y), 2.5), 0.4)   # as round as the water takes it for (water_motion.glsl)
			var from := along * c.x * long + across * c.y * wide
			var outward := (along * c.x * wide + across * c.y * long).normalized()
			if speed > dips and outward.dot(go) < _rng.randf_range(-0.5, 0.4):
				continue
			var out := (outward * 0.5 + go * 0.25) * minf(lively, 6.0) * 0.5
			splashes.add(at + upright * Vector3(from.x, 0.0, from.y), drops * _rng.randf_range(0.6, 1.3), upright * Vector3(out.x, 0.0, out.y), 0.0)
	if speed < RUNS:
		return 0.12 + 0.05 * sqrt(size) if lively > LAPS else 0.0
	# Runs through the surface: thrown up off what goes first, and to the sides.
	var way := through / speed
	var ahead := absf(way.dot(along)) * long + absf(way.dot(across)) * wide
	var side := absf(way.dot(across)) * long + absf(way.dot(along)) * wide
	var deep := clampf(high - above, 0.0, 2.0 * high)
	var force := smoothstep(RUNS * 0.7, RUNS + 7.0 * sqrt(maxf(side, 0.15)), speed)
	var each := clampf(minf(deep, side * 1.6) * lerpf(0.35, 1.0, force), 0.06, 7.0)
	var many := clampi(roundi(side / maxf(each * 1.5, 0.2)), 1, 5)
	var beside := Vector2(-way.y, way.x)
	for i in many:
		var share := _rng.randf_range(-1.0, 1.0)
		var from := way * ahead * (1.0 - 0.35 * share * share) + beside * side * share
		var out := (way * 0.45 + beside * share * 0.5) * speed * 0.6
		splashes.add(at + upright * Vector3(from.x, 0.0, from.y), each * _rng.randf_range(0.7, 1.2), upright * Vector3(out.x, speed * 0.08, out.y), 0.0)
	return clampf(0.9 * ahead / speed, 0.07, 0.35)


func _splash_color() -> Color:
	var light := lighting.cloud_color / 0.62
	return Color(clampf(light.x, 0.01, 1.2) * 0.88, clampf(light.y, 0.01, 1.2) * 0.92, clampf(light.z, 0.01, 1.2) * 0.95, 0.85)


## The squares each mover stirs, and how much: the one its width suits, or part of that and of the next.
func _shares(wide: float) -> Vector3:
	var on := clampf(log(maxf(wide, 0.01) / 0.55) / log(8.0), 0.0, 2.0)
	return Vector3(maxf(0.0, 1.0 - on), 1.0 - minf(absf(on - 1.0), 1.0), maxf(0.0, on - 1.0))


func _work_out(bodies: Array[PackedFloat64Array], steps: int, camera: Camera3D) -> void:
	var data := PackedFloat32Array()
	var jobs: Array[Array] = []
	var stirred := [false, false, false]
	var focus := _focus(camera)
	var corners: Array[Vector2i] = []
	for i in LEVELS.size():
		var cell: float = LEVELS[i][0]
		var place := (focus[i] - _drift).posmod(REPEATS)
		corners.append(Vector2i(floori(place.x / cell), floori(place.y / cell)) - Vector2i.ONE * int(_sizes[i]) / 2)
	for s in steps:
		var from := float(s) / steps
		var to := float(s + 1) / steps
		var drift_now := _drift
		for i in LEVELS.size():
			var cell: float = LEVELS[i][0]
			var side: float = cell * _sizes[i]
			var corner := Vector2(corners[i]) * cell
			var first := data.size() / FLOATS
			for body in bodies:
				var share := _share_in(body, i, corners)
				if share <= 0.0:
					continue
				var a := _local(Vector2(lerpf(body[0], body[5], from), lerpf(body[1], body[6], from)) - drift_now, corner)
				var b := _local(Vector2(lerpf(body[0], body[5], to), lerpf(body[1], body[6], to)) - drift_now, corner)
				var turn_a := Vector2(lerpf(body[2], body[7], from), lerpf(body[3], body[8], from)).normalized()
				var turn_b := Vector2(lerpf(body[2], body[7], to), lerpf(body[3], body[8], to)).normalized()
				var pushed_a := lerpf(body[4], body[9], from)
				var pushed_b := lerpf(body[4], body[9], to)
				# What is smaller than a cell is spread over one, as shallow as that makes it.
				var long := maxf(body[10], cell * 0.8)
				var wide := maxf(body[11], cell * 0.8)
				var raise := PUSH * (1.0 + 0.4 * i) * share * float(body[10] * body[11]) / (long * wide)
				if body[12] > 0.05 or absf(pushed_b - pushed_a) > 1e-4 or turn_a.distance_squared_to(turn_b) > 1e-8:
					stirred[i] = true
				var froth := smoothstep(1.4, 5.0 + 3.0 * sqrt(body[11]), body[12]) * minf(float(body[13]) * 3.0, 1.0) * share * STEP * FROTH * body[12] / maxf(2.0 * body[10], 0.6)
				froth += clampf(absf(pushed_b - pushed_a) / STEP - 1.0, 0.0, 4.0) * 0.02 * share
				data.append_array([b.x, b.y, turn_b.x, turn_b.y, a.x, a.y, turn_a.x, turn_a.y, long, wide, pushed_b * raise, pushed_a * raise, froth, 0.0, 0.0, 0.0])
			var count := data.size() / FLOATS - first
			if stirred[i]:
				_still[i] = 0.0
			elif s == 0:
				_still[i] += steps * STEP
			if _still[i] > LEVELS[i][3]:
				_corners[i] = Vector2i.MAX
				data.resize(first * FLOATS)
				continue
			var before := _corners[i] if _corners[i] != Vector2i.MAX else corners[i] + Vector2i.ONE * int(_sizes[i]) * 2   # nothing of it counts
			jobs.append([i, _push_constants(i, corners[i], before, first, count)])
			_corners[i] = corners[i]
	if not jobs.is_empty():
		RenderingServer.call_on_render_thread(_run.bind(data.to_byte_array(), jobs))


## A place on the water as metres from a square's corner.
func _local(place: Vector2, corner: Vector2) -> Vector2:
	return (place - corner + Vector2.ONE * REPEATS * 0.25).posmod(REPEATS) - Vector2.ONE * REPEATS * 0.25


func _share_in(body: PackedFloat64Array, level: int, corners: Array[Vector2i]) -> float:
	var shares := _shares(body[11])
	var share := shares[level]
	# Out of a finer square, it shows in this one instead.
	for finer in level:
		if shares[finer] > 0.0 and not _is_in(body, finer, corners):
			share += shares[finer] if level == finer + 1 or not _is_in(body, level - 1, corners) else 0.0
	return share if _is_in(body, level, corners) else 0.0


func _is_in(body: PackedFloat64Array, level: int, corners: Array[Vector2i]) -> bool:
	var cell: float = LEVELS[level][0]
	var side: float = cell * _sizes[level]
	var at := _local(Vector2(body[5], body[6]) - _drift, Vector2(corners[level]) * cell) - Vector2.ONE * side * 0.5
	return maxf(absf(at.x), absf(at.y)) < side * 0.45 + (float(body[10]) if level == 2 else 0.0)


## Where each square lies: around the camera, a little ahead; in a zoomed view, around what is looked at.
func _focus(camera: Camera3D) -> Array[Vector2]:
	var place := physics_world.to_world(camera.global_position)
	var at := Vector2(place[0], place[2])
	var way3 := physics_world.get_upright(camera.global_position).inverse() * -camera.global_basis.z
	var way := Vector2(way3.x, way3.z)
	var out: Array[Vector2] = []
	var height: float = place[1] - (view.water_top if view.water_top > -1e5 else 0.0)
	var looked := clampf(height / maxf(-way3.y, 0.002), 0.0, 900.0) if height > 0.0 else 0.0
	for i in LEVELS.size():
		var side: float = LEVELS[i][0] * _sizes[i]
		var ahead := side * 0.15
		if view.zoom > 2.0 and looked > side * 0.3:
			ahead = looked
		out.append(at + way * ahead)
	return out


func _push_constants(level: int, corner: Vector2i, before: Vector2i, first: int, count: int) -> PackedByteArray:
	var cell: float = LEVELS[level][0]
	var ints := PackedInt32Array([corner.x, corner.y, before.x, before.y, _sizes[level], int(REPEATS / cell), first, count])
	var courant: float = LEVELS[level][1] * STEP / cell
	var floats := PackedFloat32Array([cell, courant * courant, pow(LEVELS[level][2], STEP), pow(LEVELS[level][2], STEP * 0.5),
		pow(LEVELS[level][4], STEP), LEVELS[level][5], 0.0, 0.0])
	return ints.to_byte_array() + floats.to_byte_array()


## Tells the water's shaders where the squares are now.
func _show(steps: int) -> void:
	var shown := Vector3.ZERO
	for i in LEVELS.size():
		shown[i] = 1.0 - smoothstep(float(LEVELS[i][3]) * 0.7, float(LEVELS[i][3]), _still[i])
	var centres: Array[Vector2] = []
	for i in LEVELS.size():
		centres.append((Vector2(_corners[i] + Vector2i.ONE * int(_sizes[i]) / 2) * float(LEVELS[i][0])).posmod(REPEATS) if _corners[i] != Vector2i.MAX else Vector2.ZERO)
	for material in _waters():
		material.set_shader_parameter(&"motion_shown", shown)
		material.set_shader_parameter(&"motion_share", clampf(_behind / STEP, 0.0, 1.0))
		material.set_shader_parameter(&"motion_drift", _drift)
		if steps > 0:
			for i in LEVELS.size():
				material.set_shader_parameter(CENTRES[i], centres[i])


## The closed spaces of the vehicles nearest the camera that lie in water, for the water's shaders.
func _show_dry(eye: Vector3) -> void:
	var near := []
	for vehicle: Vehicle in vehicles.all():
		var dry := vehicle.dry_spaces()
		if dry.is_empty():
			continue
		var frame := vehicle.frame()
		var middle := frame * ((dry.low as Vector3) + (dry.size as Vector3) * 0.5)
		var half := (dry.size as Vector3).length() * 0.5
		var away := eye.distance_to(middle) - half
		if away < view.object_distance() and physics_world.is_near_water(middle, half):
			near.append([away, vehicle, dry])
	if near.is_empty() and _dry_shown.is_empty():
		return
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	near.resize(mini(near.size(), DRY.size()))
	var frames: Array[Projection] = []
	var spaces := []
	for one: Array in near:
		var dry: Dictionary = one[2]
		var box := Transform3D(Basis.from_scale(dry.size), dry.low)
		frames.append(Projection(((one[1] as Vehicle).drawn_frame(0) * box).affine_inverse()))
		spaces.append(dry.texture)
	frames.resize(DRY.size())
	for material in _waters():
		material.set_shader_parameter(&"dry_count", near.size())
		material.set_shader_parameter(&"dry_from_scene", frames)
		if spaces != _dry_shown:
			for i in DRY.size():
				material.set_shader_parameter(DRY[i], spaces[i] if i < spaces.size() else null)
	_dry_shown = spaces


# ------------------------------------------------------------------ on the rendering thread

func _make_maps(sizes: Array) -> void:
	if not _shader.is_valid():
		var file: RDShaderFile = load("res://assets/shaders/water_motion.glsl")
		_shader = _device.shader_create_from_spirv(file.get_spirv())
		_pipeline = _device.compute_pipeline_create(_shader)
		_buffer = _device.storage_buffer_create(FLOATS * 4 * MOST_MOVERS * 2 * MOST_STEPS * LEVELS.size())
	for i in LEVELS.size():
		var old := _maps[i]
		if _sets[i].is_valid() and _device.uniform_set_is_valid(_sets[i]):
			_device.free_rid(_sets[i])
		var format := RDTextureFormat.new()
		format.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		format.width = sizes[i]
		format.height = sizes[i]
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		var nothing := PackedByteArray()
		nothing.resize(int(sizes[i]) * int(sizes[i]) * 8)
		var pair := [_device.texture_create(format, RDTextureView.new(), [nothing]), _device.texture_create(format, RDTextureView.new(), [nothing])]
		var uniforms: Array[RDUniform] = []
		for k in 2:
			var image := RDUniform.new()
			image.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
			image.binding = k
			image.add_id(pair[1 - k])
			uniforms.append(image)
		var list := RDUniform.new()
		list.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		list.binding = 2
		list.add_id(_buffer)
		uniforms.append(list)
		_sets[i] = _device.uniform_set_create(uniforms, _shader, 0)
		_maps[i] = pair
		_shown[i].texture_rd_rid = pair[0]
		for rid: RID in old:
			_device.free_rid(rid)


func _run(movers: PackedByteArray, jobs: Array[Array]) -> void:
	if not _pipeline.is_valid():
		return
	if not movers.is_empty():
		_device.buffer_update(_buffer, 0, movers.size(), movers)
	for job in jobs:
		var level: int = job[0]
		var groups := int(_sizes[level]) / 8
		var constants: PackedByteArray = job[1]
		var list := _device.compute_list_begin()
		_device.compute_list_bind_compute_pipeline(list, _pipeline)
		_device.compute_list_bind_uniform_set(list, _sets[level], 0)
		_device.compute_list_set_push_constant(list, constants, constants.size())
		_device.compute_list_dispatch(list, groups, groups, 1)
		_device.compute_list_end()
		var side := float(_sizes[level])
		_device.texture_copy(_maps[level][0], _maps[level][1], Vector3.ZERO, Vector3.ZERO, Vector3(side, side, 1.0), 0, 0, 0, 0)
