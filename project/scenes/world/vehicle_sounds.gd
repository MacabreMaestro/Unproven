class_name VehicleSounds
extends Node
## What vehicles sound like: every joint that moves whirrs from where it is, heavy duty ones with the
## hiss of their pistons and the turning of their gears; engines, gears and wheels as they turn
## (DriveSounds); controls click; hulls clang when they hit
## something, grate when they are dragged over the ground and splash into water. All of it follows
## from how things really move, so it is the same for everyone, whoever made them move.

const NEAR := 180.0              # metres: vehicles further off are silent
const MOST_JOINTS := 12          # that are heard at once, the nearest
const STARTS := 0.045            # share of a joint's full speed: faster than this it runs ...
const STOPS := 0.015             # ... slower than this, for REST seconds, it has come to rest
const REST := 0.10
const APART := 0.22              # s between two starts of one joint
const LOOK_AGAIN := 0.25         # s between two looks which vehicles are near
const CLANG := 1.3               # m/s lost in a moment: a knock
const CRASH := 5.5
const DRAGS := 0.5               # m/s over the ground
const CONTROL_APART := 0.05      # s between two ticks of a knob

class Joint:
	var body := 0
	var kind := &"hinge"        # or &"servo", &"carriage"
	var heavy := false
	var large := false
	var at := Vector3.ZERO       # in the frame of what it stands on
	var parent := 0
	var angle := 0.0
	var pace := 0.0              # share of its full speed, smoothed
	var running := false
	var rested := 0.0
	var started := 0.0           # s since it last started
	var loops: Array[SoundLoop] = []

class Machine:
	var vehicle: Vehicle
	var joints: Array[Joint] = []
	var near := true
	var speed := Vector3.INF     # of its main body, on the map
	var knock_in := 0.0
	var in_water := false
	var scrape: SoundLoop
	var drive: DriveSounds       # null without machines
	var low := Vector3.ZERO      # where it touches the ground, in the scene
	var drag := 0.0

var sounds: WorldSounds

var _all := {}                   # Vehicle id -> Machine
var _seen := false               # the vehicles that were there when the world opened are known
var _look_in := 0.0
var _heard_at := {}              # control -> when it last ticked


func update(delta: float) -> void:
	_find()
	_look_in -= delta
	var look := _look_in <= 0.0
	if look:
		_look_in = LOOK_AGAIN
	for machine: Machine in _all.values():
		var middle := machine.vehicle.frame() * machine.vehicle.bounds().get_center()
		if look:
			machine.near = middle.distance_to(sounds.ear) < NEAR + machine.vehicle.bounds().size.length()
		if machine.near:
			_joints(machine, delta)
			if machine.drive != null:
				machine.drive.update(delta)
			_drag(machine, delta)
		else:
			_hush(machine)


## Knocks are looked for at every step of the physics: between two frames there may be several.
func _physics_process(delta: float) -> void:
	if sounds.presence < 0.05:
		for machine: Machine in _all.values():
			machine.speed = Vector3.INF   # looked at anew afterwards
		return
	for machine: Machine in _all.values():
		if machine.near and is_instance_valid(machine.vehicle) and machine.vehicle.is_made():
			_knock(machine, delta)


func shift(move: Transform3D) -> void:
	for machine: Machine in _all.values():
		machine.low = move * machine.low


## Vehicles that came or went since the last frame.
func _find() -> void:
	var there := {}
	for vehicle: Vehicle in sounds.vehicles.all():
		if vehicle.is_made():
			there[vehicle.id] = vehicle
	for id: int in _all.keys():
		var machine: Machine = _all[id]
		if not is_instance_valid(machine.vehicle) or there.get(id) != machine.vehicle:   # a freed one equals null
			_forget(machine)
			_all.erase(id)
			if not there.has(id):
				sounds.play_at("cleared", machine.low)
	for id: int in there:
		if not _all.has(id):
			var machine := _take(there[id])
			_all[id] = machine
			if _seen:
				sounds.play_at("placed", machine.low, clampf(linear_to_db(machine.vehicle.bounds().size.length() / 6.0), -8.0, 3.0))
	_seen = true


func _take(vehicle: Vehicle) -> Machine:
	var out := Machine.new()
	out.vehicle = vehicle
	var bounds := vehicle.bounds()
	out.low = vehicle.frame() * (bounds.get_center() - Vector3(0.0, bounds.size.y * 0.5, 0.0))
	for i in range(1, vehicle.body_count()):
		var info := vehicle.info(i)
		if not vehicle.is_joint(i):
			continue
		var joint := Joint.new()
		joint.body = i
		joint.parent = int(info.parent)
		var id := String(PartCatalog.id_of(int(info.shape)))
		# A heavy duty servo turns on a hinge between two stops, but sounds like a servo.
		joint.kind = &"servo" if id.begins_with("servo") else StringName(info.kind)
		joint.heavy = id.contains("heavy")
		joint.large = id.contains("large")
		joint.at = (Vector3(info.joint) + Vector3(0.5, 0.5, 0.5)) * VehicleDesign.GRID
		joint.angle = vehicle.angle_of(i)
		joint.started = INF
		out.joints.append(joint)
	vehicle.control_moved.connect(_on_control.bind(vehicle))
	if vehicle.machines != null:
		out.drive = DriveSounds.new(sounds, vehicle)
	return out


func _forget(machine: Machine) -> void:
	_hush(machine)
	if is_instance_valid(machine.vehicle) and machine.vehicle.control_moved.is_connected(_on_control):
		machine.vehicle.control_moved.disconnect(_on_control)


func _hush(machine: Machine) -> void:
	for joint in machine.joints:
		_drop(joint)
		joint.running = false
	if machine.drive != null:
		machine.drive.hush()
	if machine.scrape != null:
		machine.scrape.queue_free()
		machine.scrape = null


func _drop(joint: Joint) -> void:
	for loop in joint.loops:
		loop.queue_free()
	joint.loops.clear()


# ------------------------------------------------------------------ joints

func _joints(machine: Machine, delta: float) -> void:
	var vehicle := machine.vehicle
	for joint in machine.joints:
		var angle := vehicle.angle_of(joint.body)
		var turned := angle - joint.angle
		joint.angle = angle
		# Its full speed: degrees or cells a second at 100.
		var full := Vehicle.MOST_SLIDE / VehicleDesign.GRID if joint.kind == &"carriage" else rad_to_deg(Vehicle.MOST_SPEED)
		var pace := absf(turned) / maxf(delta, 0.0001) / full
		joint.pace = lerpf(joint.pace, minf(pace, 1.5), 1.0 - exp(-delta * 14.0))
		joint.started += delta
		var at := vehicle.body_frame(vehicle.solid_of(joint.parent)) * joint.at
		if not joint.running and joint.pace > STARTS * (0.35 if joint.heavy else 1.0):
			joint.running = true
			joint.rested = 0.0
			if joint.started > APART:
				_start(joint, at)
			joint.started = 0.0
		elif joint.running:
			joint.rested = joint.rested + delta if joint.pace < STOPS * (0.35 if joint.heavy else 1.0) else 0.0
			if joint.rested > REST:
				joint.running = false
				if joint.started > APART:
					_stop(joint, at)
		_run(joint, at, delta)


func _start(joint: Joint, at: Vector3) -> void:
	if joint.heavy:
		sounds.play_at("piston", at, 1.5 if joint.large else 0.0, randf_range(0.93, 1.07) * (0.86 if joint.large else 1.0))
	else:
		sounds.play_at("joint_start", at, 0.0, randf_range(0.94, 1.06))


func _stop(joint: Joint, at: Vector3) -> void:
	if joint.heavy:
		sounds.play_at("piston_end", at, 1.5 if joint.large else 0.0, randf_range(0.93, 1.07) * (0.86 if joint.large else 1.0))
	else:
		sounds.play_at("joint_stop", at, 0.0, randf_range(0.94, 1.06))


## Its motor, and for a heavy duty one its gears too: higher and louder the faster it goes.
func _run(joint: Joint, at: Vector3, delta: float) -> void:
	if joint.running and joint.loops.is_empty() and _running() < MOST_JOINTS:
		for name in _loops_of(joint):
			joint.loops.append(SoundLoop.make(sounds, name, 16.0))
	if joint.loops.is_empty():
		return
	# Heavy duty joints are slow: a tenth of full speed is already quick for them.
	var pace := clampf(joint.pace * (5.0 if joint.heavy else 1.6), 0.0, 1.0)
	var strength := lerpf(0.45, 1.0, pace) if joint.running else 0.0
	var pitch := lerpf(0.62, 1.2, sqrt(pace)) * (0.84 if joint.large else 1.0)
	var silent := true
	for i in joint.loops.size():
		var loop := joint.loops[i]
		loop.drive(at, strength, delta, pitch if i == 0 else pitch * 0.9)
		silent = silent and not loop.playing
	if silent and not joint.running:
		_drop(joint)


func _loops_of(joint: Joint) -> PackedStringArray:
	if joint.kind == &"carriage":
		return ["carriage", "hydraulic"] if joint.heavy else ["carriage"]
	if joint.kind == &"servo":
		return ["servo_heavy", "gears"] if joint.heavy else ["servo"]
	return ["hydraulic", "gears"] if joint.heavy else ["hinge"]


func _running() -> int:
	var out := 0
	for machine: Machine in _all.values():
		for joint in machine.joints:
			out += int(not joint.loops.is_empty())
	return out


# ------------------------------------------------------------------ controls

func _on_control(key: String, value: float, vehicle: Vehicle) -> void:
	var control := vehicle.control_of(key)
	if control.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	var once := "%d/%s" % [vehicle.id, key]
	if now - float(_heard_at.get(once, -INF)) < CONTROL_APART:
		return
	if _heard_at.size() > 512:
		_heard_at.clear()
	_heard_at[once] = now
	var at := vehicle.body_frame(control.body) * ((Vector3(control.at) + Vector3(0.5, 0.5, 0.5)) * VehicleDesign.GRID)
	match control.kind:
		&"switch":
			sounds.play_at("switch", at, 0.0, 1.05 if value > 0.5 else 0.95)
		&"button":
			sounds.play_at("button_down" if value > 0.5 or not vehicle.is_push_button(key) else "button_up", at)
		&"knob":
			sounds.play_at("knob", at, 0.0, randf_range(0.97, 1.03))
		&"slider":
			sounds.play_at("slider", at, 0.0, randf_range(0.95, 1.05))


# ------------------------------------------------------------------ hulls

func _knock(machine: Machine, delta: float) -> void:
	var vehicle := machine.vehicle
	var physics := sounds.physics_world
	var speed := physics.get_body_motion(vehicle.bodies[0])[0]
	var before := machine.speed
	machine.speed = speed
	machine.knock_in -= delta
	if before == Vector3.INF:
		return
	var frame := vehicle.frame()
	var bounds := vehicle.bounds()
	var middle := frame * bounds.get_center()
	# Into the water.
	var level := physics.get_water_level(middle, true)
	var wet := level > physics.get_altitude(middle) - bounds.size.y * 0.25
	if wet and not machine.in_water and speed.y < -2.0 and level > physics.get_ground_height(middle) + 0.5:
		var size := bounds.size.length()
		sounds.play_at("splash_big", middle, clampf(linear_to_db(-speed.y / 7.0) + linear_to_db(size / 5.0), -8.0, 6.0), clampf(1.2 - size * 0.03, 0.6, 1.1))
	machine.in_water = wet
	var change := speed - before
	change.y += 9.81 * delta   # what gravity did isn't a knock
	var hard := change.length()
	if hard < CLANG or hard > 200.0 or machine.knock_in > 0.0 or wet:
		return
	machine.knock_in = 0.12
	# Where it was hit: the side it was going towards.
	var into := frame.basis.inverse() * (physics.get_upright(middle) * -change)
	var half := bounds.size * 0.5
	var at := frame * (bounds.get_center() + into.normalized() * into.normalized().abs().dot(half))
	var mass := float(vehicle.info(0).mass)
	var weight := smoothstep(200.0, 20000.0, mass)
	var force := smoothstep(CLANG, 14.0, hard)
	var name := "hit_big" if hard > CRASH * lerpf(1.3, 0.5, weight) else "hit_small"
	sounds.play_at(name, at, lerpf(-9.0, 5.0, force) + 3.0 * weight, lerpf(1.12, 0.78, weight) * randf_range(0.94, 1.06))


## Grating over the ground: something of it is right at the ground while it moves along.
func _drag(machine: Machine, delta: float) -> void:
	var vehicle := machine.vehicle
	var physics := sounds.physics_world
	var frame := vehicle.frame()
	var bounds := vehicle.bounds()
	var speed := machine.speed if machine.speed != Vector3.INF else Vector3.ZERO
	var pace := speed.length()
	var touches := false
	if pace > DRAGS and not machine.in_water and (machine.drive == null or not machine.drive.rolls):
		for corner in 4:   # of its underside, whichever side that is now
			var up := frame.basis.inverse() * physics.get_upright(frame.origin).y
			var side := Vector3.ZERO
			side[up.abs().max_axis_index()] = -signf(up[up.abs().max_axis_index()])
			var one := (up.abs().max_axis_index() + 1) % 3
			var two := (one + 1) % 3
			side[one] = 1.0 if corner & 1 else -1.0
			side[two] = 1.0 if corner & 2 else -1.0
			var at := frame * (bounds.get_center() + side * bounds.size * 0.5)
			if physics.get_height_above_ground(at) < 0.18:
				touches = true
				machine.low = at
				break
	else:
		machine.low = frame * (bounds.get_center() - Vector3(0.0, bounds.size.y * 0.5, 0.0))
	machine.drag = lerpf(machine.drag, 1.0 if touches else 0.0, 1.0 - exp(-delta * 10.0))
	if machine.drag > 0.05 and machine.scrape == null:
		machine.scrape = SoundLoop.make(sounds, "scrape", 10.0)
	if machine.scrape != null:
		machine.scrape.drive(machine.low, machine.drag * smoothstep(DRAGS, 8.0, pace), delta, lerpf(0.75, 1.2, smoothstep(0.5, 14.0, pace)))
		if machine.drag < 0.02 and not machine.scrape.playing:
			machine.scrape.queue_free()
			machine.scrape = null
