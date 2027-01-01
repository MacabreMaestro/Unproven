class_name VehicleDrive
extends RefCounted
## The drivetrain of one Vehicle in the world: its engines, gearboxes, differentials, wheels and
## seats. The physics moves it (UnpPhysicsWorld.create_drive()); this tells it what the driver and
## the logic ask for, gives logic what it measures, and draws what turns: the wheels, the axles on
## their springs and the steering wheels.
##
## Every computer in a shared world simulates it from the same controls. Whoever drives sets them
## (Seating); the others are told them with the place of the vehicle (Vehicles).

const LINKED_STEER := deg_to_rad(45.0)   # how far logic turns a wheel at most
const LEAST_STEER := deg_to_rad(1.5)     # what the driver can steer at any speed
const SIDEWAYS := 4.5                    # m/s^2 the vehicle is steered to at most
const WHEEL_TURN := deg_to_rad(80.0)     # how far the steering wheel turns
const WHEEL_NUMBERS := 10                # of get_drive_wheels() for each wheel
const SPRING_EYES := 1.72                # cells above the bottom of an axle's box: what its springs hang from
const SPRING_LONG := 0.172               # m from there down to its beam
const COIL_TOP := 2.7                    # cells above the bottom of a suspension arm's box: what its spring hangs from
const COIL_LONG := 0.406                 # m from there down to its lower wishbone
const COIL_SHARE := 0.52                 # of what the wheel moves, the foot of the spring does
const BY_ITSELF := 1000                  # Drivetrain::kByItself
const MOST_GEARS := 8
const RUNS_ABOVE := 0.5                  # of a linked throttle (0 to 100): less, and the engine is off

## What the driver does: steering (-1 left to 1 right), throttle and brake (0 to 1).
var steering := 0.0
var throttle := 0.0
var brake := 0.0
var handbrake := false
var reverse := false
var picked := 1                          # the gear chosen with the shift keys: 1 the lowest, 0 none, -1 reverse
## UnpBuild.get_drive(): what it is made of.
var info := {}

var _vehicle: Vehicle
var _physics: UnpPhysicsWorld
var _drive := -1                         # in the physics, -1: nothing that turns
var _speed := 0.0                        # m/s forward
var _links: Dictionary                   # Vehicle.links
var _outputs := {}                       # an output -> [what, which]
var _linked: Array[String] = []          # the outputs that something takes
var _throttles: Array[String] = []       # what the throttle of each engine takes, "" for the driver's
var _locks: Array[String] = []           # and the lock of each differential, "" for its setting
var _gears: Array[String] = []           # and the gear of each gearbox, "" if it shifts by itself
var _transfers: Array[Array] = []        # [what its lock takes, what its range takes, locked, low (its settings)] of each transfer case
var _engines := PackedFloat32Array()     # get_drive_engines()
var _before := PackedFloat32Array()      # get_drive_wheels(), a step ago and now
var _now := PackedFloat32Array()
var _steer_before := 0.0                 # the steering wheels, as `steering`
var _steer_now := 0.0
var _parked := false                     # held by its handbrake, as nobody drives it
var _drawn := false                      # as in _now: nothing has moved since
var _wheels: Array[Array] = []           # [node, low (its box's corner from its middle), size, up, axle] for each wheel
var _axles: Array[Dictionary] = []       # {nodes: [beam, spring, spring], low, middle, axis, left, right, span}
var _arms: Array[Dictionary] = []        # {nodes: [hub, wishbones, spring], low, from, along (unit), long, wheels}
var _seats: Array[Array] = []            # [node, low, middle, axis] of the steering wheels


## `info_of`: baked.get_drive(). `add`: (mesh arrays, body) -> a node with that mesh on that body.
func _init(vehicle: Vehicle, physics: UnpPhysicsWorld, baked: UnpBakedVehicle, info_of: Dictionary, add: Callable) -> void:
	_vehicle = vehicle
	_physics = physics
	info = info_of
	_links = vehicle.links
	_drive = physics.create_drive(baked, vehicle.bodies, vehicle.settings)
	_find_outputs()
	for engine: Dictionary in info.engines:
		var takes := ""
		for at: Vector3i in engine.sections:   # any part of an engine can take it: the first linked
			if takes.is_empty():
				takes = _links.get(LogicKeys.key_of(at), "")
		_throttles.append(takes)
	for differential: Dictionary in info.differentials:
		_locks.append(_links.get(LogicKeys.key_of(differential.at), ""))
	for box: Dictionary in info.gearboxes:
		_gears.append(_links.get(LogicKeys.key_of(box.at), ""))
	for transfer: Dictionary in info.transfers:
		var at := LogicKeys.key_of(transfer.at)
		var own: Dictionary = vehicle.settings.get(at, {})
		_transfers.append([_links.get(at, ""), _links.get(at + "/in/Low Range", ""), own.get(&"lock", false) == true, own.get(&"range", false) == true])
	_now.resize((info.wheels as Array).size() * WHEEL_NUMBERS)
	_before = _now.duplicate()
	_engines.resize((info.engines as Array).size() * 2)
	_make_looks(baked, add)
	step()


## The logic part each of its machines is: {"x,y,z": id}, as Vehicle knows its controls.
static func kinds_of(info_of: Dictionary) -> Dictionary:
	var out := {}
	for engine: Dictionary in info_of.engines:
		for at: Vector3i in engine.sections:
			out[LogicKeys.key_of(at)] = &"crankshaft_small"   # (all engines have the same ports)
	for box: Dictionary in info_of.gearboxes:
		out[LogicKeys.key_of(box.at)] = &"gearbox_small"
	for transfer: Dictionary in info_of.transfers:
		out[LogicKeys.key_of(transfer.at)] = &"transfer_case"
	for differential: Dictionary in info_of.differentials:
		out[LogicKeys.key_of(differential.at)] = &"leaf_axle" if differential.axle else &"differential"
	for wheel: Dictionary in info_of.wheels:
		out[LogicKeys.key_of(wheel.at)] = &"wheel"
	for seat: Dictionary in info_of.seats:
		out[LogicKeys.key_of(seat.at)] = &"driver_seat"
	return out


# ------------------------------------------------------------------ what it is told

## Once a physics step, after the world's: reads how everything turned, and tells it what to do next.
func step() -> void:
	_before = _now
	_steer_before = _steer_now
	_steer_now = steering
	var motion := _physics.get_body_motion(_vehicle.bodies[0])
	var here := _vehicle.frame()
	_speed = (_physics.get_upright(here.origin) * motion[0]).dot(here.basis * (info.forward as Vector3))
	if _drive < 0:
		return
	_now = _physics.get_drive_wheels(_drive)
	_engines = _physics.get_drive_engines(_drive)
	_drawn = _drawn and _now == _before and _steer_now == _steer_before
	var driven := _vehicle.driver() != Vehicle.FREE
	var powered := false   # by logic alone
	for i in _throttles.size():
		var given := clampf(_vehicle.value_of(_throttles[i]), 0.0, 100.0) if not _throttles[i].is_empty() else 0.0
		powered = powered or given > RUNS_ABOVE
		if _throttles[i].is_empty():
			_physics.set_drive_engine(_drive, i, throttle if driven else 0.0, driven)
		else:
			_physics.set_drive_engine(_drive, i, given * 0.01, given > RUNS_ABOVE)
	for i in _locks.size():
		if not _locks[i].is_empty():
			_physics.set_drive_lock(_drive, i, _vehicle.value_of(_locks[i]) > 0.5)
	for i in _gears.size():
		if not _gears[i].is_empty():
			_physics.set_drive_gear(_drive, i, roundi(clampf(_vehicle.value_of(_gears[i]), -1.0, MOST_GEARS)))
	for i in _transfers.size():
		var takes: Array = _transfers[i]
		if not str(takes[0]).is_empty() or not str(takes[1]).is_empty():
			_physics.set_drive_transfer(_drive, i, _vehicle.value_of(takes[0]) > 0.5 if not str(takes[0]).is_empty() else takes[2],
				_vehicle.value_of(takes[1]) > 0.5 if not str(takes[1]).is_empty() else takes[3])
	for i in _wheels.size():
		var at := LogicKeys.key_of(info.wheels[i].at)
		var steers: String = _links.get(at, "")
		var brakes: String = _links.get(at + "/in/Brake", "")
		if not steers.is_empty() or not brakes.is_empty():
			_physics.set_drive_wheel(_drive, i,
				-clampf(deg_to_rad(_vehicle.value_of(steers)), -LINKED_STEER, LINKED_STEER) if not steers.is_empty() else NAN,
				clampf(_vehicle.value_of(brakes), 0.0, 100.0) * 0.01 if not brakes.is_empty() else NAN)
	# Left standing, a vehicle with a seat has its handbrake on; without one it rolls freely.
	_parked = not driven and not powered and not (info.seats as Array).is_empty()
	_physics.set_drive_controls(_drive, -steering * steer_limit(), brake if driven else 0.0,
		handbrake if driven else _parked, not reverse)


## How far (radians) the wheels turn at this speed: less the faster it goes, so that it isn't thrown over.
func steer_limit() -> float:
	return clampf(atan(SIDEWAYS * float(info.reach) / maxf(_speed * _speed, 0.01)), LEAST_STEER, maxf(float(info.most_steer), LEAST_STEER))


## Nobody drives it any more.
func let_go() -> void:
	steering = 0.0
	throttle = 0.0
	brake = 0.0
	handbrake = false
	reverse = false
	picked = 1


## Whether a gearbox is told its gear: then the throttle key only gives throttle, and the brake key
## only brakes.
func is_shifted() -> bool:
	return _gears.any(func(takes: String) -> bool: return not takes.is_empty())


## Whether anything takes the gear the driver picks.
func takes_picked() -> bool:
	return _linked.any(func(key: String) -> bool: return _outputs[key][0] == &"picked")


## The next gear up (1) or down (-1), by the driver.
func pick(step_by: int) -> void:
	picked = clampi(picked + step_by, -1, maxi(int(info.gears), 1))


# ------------------------------------------------------------------ what it measures

## m/s, the way the driver looks.
func speed() -> float:
	return _speed


## The gear of the first gearbox (1 the lowest, -1 reverse, 0 between two); 0 without one.
func gear(box := 0) -> int:
	return _physics.get_drive_gear(_drive, box) if _drive >= 0 and box < (info.gearboxes as Array).size() else 0


## In words, for the driver.
func gear_name() -> String:
	var now := gear()
	return "Drive" if now > 0 and bool(info.gearboxes[0].stepless) else gear_text(now)


## Whether any transfer case is in its low range.
func is_low() -> bool:
	for i in _transfers.size():
		if _drive >= 0 and _physics.is_drive_low(_drive, i):
			return true
	return false


func engine_count() -> int:
	return _throttles.size()


func rpm(engine: int) -> float:
	return _engines[engine * 2] if engine * 2 < _engines.size() else 0.0


## How hard an engine works, 0 to 1.
func load_of(engine: int) -> float:
	return _engines[engine * 2 + 1] if engine * 2 + 1 < _engines.size() else 0.0


## Of a wheel: how fast it turns (rad/s), slides over the ground (m/s), the weight on it (N), whether
## it is on the ground, what its tire holds there (of that weight) and how much of the ground is hard
## (rock, ice, a deck) or loose (sand, snow, mud): 0 to 1, the rest is soil.
func wheel_state(wheel: int) -> Dictionary:
	var at := wheel * WHEEL_NUMBERS
	return {"drop": _now[at], "steering": _now[at + 1], "speed": _now[at + 3], "slip": _now[at + 4], "load": _now[at + 5], "on_ground": _now[at + 6] > 0.5,
		"grip": _now[at + 7], "hard": _now[at + 8], "loose": _now[at + 9]}


## Where the wheels that are on the ground touch it: the middle of them, and how they
## do there. {"on": how many, "at": Vector3 (in the scene), "speed": m/s they roll, "slip": m/s the worst slides,
## "slip_at": where, "hard" and "loose": how much of what is under them is rock and ice, or sand, snow and mud,
## "slip_hard": and under the one that slides}.
func on_ground() -> Dictionary:
	var out := {"on": 0, "at": Vector3.ZERO, "speed": 0.0, "slip": 0.0, "slip_at": Vector3.ZERO, "hard": 0.0, "loose": 0.0, "slip_hard": 0.0}
	for i in (info.wheels as Array).size():
		var at := i * WHEEL_NUMBERS
		if _now[at + 6] < 0.5:
			continue
		var wheel: Dictionary = info.wheels[i]
		var touches := _vehicle.body_frame(wheel.body) * ((wheel.middle as Vector3) + Vector3.DOWN * (_now[at] + float(wheel.radius)))
		out.on += 1
		out.at += touches
		out.speed += absf(_now[at + 3]) * float(wheel.radius)
		out.hard += _now[at + 8]
		out.loose += _now[at + 9]
		if _now[at + 4] > out.slip:
			out.slip = _now[at + 4]
			out.slip_at = touches
			out.slip_hard = _now[at + 8]
	if out.on > 0:
		out.at /= out.on
		out.speed /= out.on
		out.hard /= out.on
		out.loose /= out.on
	return out


func _find_outputs() -> void:
	for i in (info.engines as Array).size():
		for at: Vector3i in info.engines[i].sections:
			_outputs[LogicKeys.key_of(at)] = [&"rpm", i]
			_outputs[LogicKeys.output(at, "Load")] = [&"load", i]
	for i in (info.gearboxes as Array).size():
		_outputs[LogicKeys.key_of(info.gearboxes[i].at)] = [&"gear", i]
	for i in (info.transfers as Array).size():
		_outputs[LogicKeys.key_of(info.transfers[i].at)] = [&"low", i]
	for i in (info.wheels as Array).size():
		_outputs[LogicKeys.key_of(info.wheels[i].at)] = [&"wheel", i]
	for seat: Dictionary in info.seats:
		_outputs[LogicKeys.key_of(seat.at)] = [&"steering", 0]
		for name: String in ["Throttle", "Brake", "Reverse", "Handbrake", "Speed"]:
			_outputs[LogicKeys.output(seat.at, name)] = [StringName(name.to_lower()), 0]
		_outputs[LogicKeys.output(seat.at, "Gear")] = [&"picked", 0]
	var taken := {}
	for from: String in _links.values():
		if _outputs.has(from) and not taken.has(from):
			taken[from] = true
			_linked.append(from)


func has_output(key: String) -> bool:
	return _outputs.has(key)


## What one of its outputs gives (LogicPorts).
func value_of(key: String) -> float:
	var what: Array = _outputs[key]
	match what[0]:
		&"rpm": return rpm(what[1])
		&"load": return load_of(what[1]) * 100.0
		&"gear": return float(_physics.get_drive_gear(_drive, what[1])) if _drive >= 0 else 0.0
		&"low": return 1.0 if _drive >= 0 and _physics.is_drive_low(_drive, what[1]) else 0.0
		&"picked": return float(picked)
		&"wheel": return _now[int(what[1]) * WHEEL_NUMBERS + 3] * float(info.wheels[what[1]].radius) * 3.6
		&"steering": return steering * 100.0
		&"throttle": return throttle * 100.0
		&"brake": return brake * 100.0
		&"reverse": return 1.0 if (gear() < 0 if is_shifted() else reverse) else 0.0
		&"handbrake": return 1.0 if is_handbrake_on() else 0.0
		&"speed": return _speed * 3.6
	return 0.0


func is_handbrake_on() -> bool:
	return handbrake if _vehicle.driver() != Vehicle.FREE else _parked


## Writes what its linked outputs give into `to`; whether any is new.
func give(to: Dictionary) -> bool:
	var changed := false
	for key in _linked:
		var value := value_of(key)
		if absf(float(to.get(key, INF)) - value) > 0.001:
			to[key] = value
			changed = true
	return changed


## The tip of one of its parts in the world, "" for any other.
func tip_of(key: String, kind: StringName) -> String:
	var name: String = LogicPorts.MACHINES.get(kind, "")
	var at := LogicKeys.cell(key)
	match kind:
		&"crankshaft_small":
			var i := int(_outputs[key][1])
			return "%s: %s" % [name, "%d rpm, load %d %%" % [roundi(rpm(i)), roundi(load_of(i) * 100.0)] if rpm(i) > 1.0 else "Off"]
		&"gearbox_small":
			var now := int(value_of(key))
			return "%s: %s" % [name, "Drive" if now > 0 and bool(info.gearboxes[int(_outputs[key][1])].stepless) else gear_text(now)]
		&"transfer_case":
			return "%s: %s" % [name, "Low Range" if value_of(key) > 0.5 else "High Range"]
		&"wheel":
			return "%s: %d km/h" % [name, roundi(value_of(key))]
		&"driver_seat":
			var who := _vehicle.occupant(seat_index(at))
			if who == Net.member:
				return ""   # one's own seat, in view from behind
			return "%s: %s" % [PartCatalog.title_of(kind), "Free" if who == Vehicle.FREE else Net.member_name(who)]
		&"differential", &"leaf_axle":
			for i in _locks.size():
				if info.differentials[i].at == at:
					var locked: bool = _vehicle.value_of(_locks[i]) > 0.5 if not _locks[i].is_empty() else (_vehicle.settings.get(key, {}) as Dictionary).get(&"lock", false) == true
					return "%s: %s" % [name, "Locked" if locked else "Open"]
	return ""


static func gear_text(gear_now: int) -> String:
	return "Reverse" if gear_now < 0 else "Neutral" if gear_now == 0 else "Gear %d" % gear_now


# ------------------------------------------------------------------ seats

## Which seat the part at a cell is, -1 if none.
func seat_index(at: Vector3i) -> int:
	return (info.seats as Array).find_custom(func(seat: Dictionary) -> bool: return seat.at == at)


# ------------------------------------------------------------------ drawing

func _make_looks(baked: UnpBakedVehicle, add: Callable) -> void:
	var grid := UnpBuild.get_grid()
	var parts := {}
	for part: Dictionary in baked.get_apart():
		parts[part.at] = part
	for wheel: Dictionary in info.wheels:
		var part: Dictionary = parts.get(wheel.at, {})
		if part.is_empty():   # in a hidden space
			_wheels.append([null])
			continue
		var axle := Vector3.UP.cross(wheel.forward).normalized()
		var size := float(wheel.radius) / float(wheel.box)
		var along := (part.axis as Vector3).abs()
		_wheels.append([add.call(part.mesh, wheel.body), (part.low as Vector3) - (wheel.middle as Vector3), Vector3.ONE * size + along * (1.0 - size), axle])
	for axle: Dictionary in info.axles:
		var part: Dictionary = parts.get(axle.at, {})
		if part.is_empty():
			continue
		var nodes := [add.call(part.mesh, axle.body)]
		for spring: Array in part.springs:
			nodes.append(add.call(spring, axle.body))
		var ends: Array[Vector3] = []
		for side: String in ["left", "right"]:
			var on: PackedInt32Array = axle[side]
			var way: Vector3 = (part.axis as Vector3) * (-1.0 if side == "left" else 1.0)
			ends.append(info.wheels[on[0]].middle if not on.is_empty() else (part.middle as Vector3) + way * 0.8)
		_axles.append({"nodes": nodes, "low": part.low, "middle": part.middle, "axis": part.axis, "left": axle.left, "right": axle.right,
			"span": maxf(absf((ends[1] - ends[0]).dot(part.axis)), 0.2), "eyes": (part.low as Vector3).y + SPRING_EYES * grid})
	for arm: Dictionary in info.arms:
		var part: Dictionary = parts.get(arm.at, {})
		if part.is_empty():
			continue
		var nodes := [add.call(part.mesh, arm.body)]
		for swings: Array in part.springs:
			nodes.append(add.call(swings, arm.body))
		var out: Vector3 = (arm.to as Vector3) - (arm.from as Vector3)
		_arms.append({"nodes": nodes, "low": part.low, "from": arm.from, "along": out.normalized(), "long": out.length(), "wheels": arm.wheels})
	for seat: Dictionary in info.seats:
		var part: Dictionary = parts.get(seat.at, {})
		if not part.is_empty():
			_seats.append([add.call(part.mesh, seat.body), (part.low as Vector3) - (part.middle as Vector3), part.middle, part.axis])


## Puts what turns where it is, `share` of the way from the step before the last to the last.
func draw(share: float) -> void:
	if _drawn:
		return
	_drawn = _now == _before and _steer_now == _steer_before
	var drops := PackedFloat32Array()
	drops.resize(_wheels.size())
	for i in _wheels.size():
		var at := i * WHEEL_NUMBERS
		drops[i] = lerpf(_before[at], _now[at], share)
		var look: Array = _wheels[i]
		if look[0] == null:
			continue
		var turn := Basis(Vector3.UP, lerp_angle(_before[at + 1], _now[at + 1], share)) * Basis(look[3], lerp_angle(_before[at + 2], _now[at + 2], share)) * Basis.from_scale(look[2])
		(look[0] as Node3D).transform = Transform3D(turn, (info.wheels[i].middle as Vector3) + Vector3.DOWN * drops[i]) * Transform3D(Basis(), look[1])
	for axle in _axles:
		var ends := [_mean(drops, axle.left), _mean(drops, axle.right)]
		if (axle.left as PackedInt32Array).is_empty():
			ends[0] = ends[1]
		elif (axle.right as PackedInt32Array).is_empty():
			ends[1] = ends[0]
		var axis: Vector3 = axle.axis
		var sloping := (axis * float(axle.span) + Vector3.DOWN * (float(ends[1]) - float(ends[0]))).normalized()
		var middle: Vector3 = axle.middle
		var beam := Transform3D(Basis(Quaternion(axis, sloping)), middle + Vector3.DOWN * (float(ends[0]) + float(ends[1])) * 0.5) * Transform3D(Basis(), (axle.low as Vector3) - middle)
		(axle.nodes[0] as Node3D).transform = beam
		for side in (axle.nodes as Array).size() - 1:   # each spring stretches from its eyes down to the beam
			var long := maxf(SPRING_LONG + float(ends[side]), 0.02) / SPRING_LONG
			var eyes := Vector3(0.0, axle.eyes, 0.0)
			(axle.nodes[side + 1] as Node3D).transform = Transform3D(Basis.from_scale(Vector3(1.0, long, 1.0)), eyes) * Transform3D(Basis(), (axle.low as Vector3) - eyes)
	for arm in _arms:
		var down := _mean(drops, arm.wheels)
		var low: Vector3 = arm.low
		var from: Vector3 = arm.from
		var slope: Vector3 = (arm.along as Vector3) * (down / float(arm.long))   # how much lower each metre further out is
		(arm.nodes[0] as Node3D).transform = Transform3D(Basis(), low + Vector3.DOWN * down)
		(arm.nodes[1] as Node3D).transform = Transform3D(Basis(Vector3(1.0, -slope.x, 0.0), Vector3.UP, Vector3(0.0, -slope.z, 1.0)), from) * Transform3D(Basis(), low - from)
		var top := Vector3(0.0, low.y + COIL_TOP * UnpBuild.get_grid(), 0.0)
		(arm.nodes[2] as Node3D).transform = Transform3D(Basis.from_scale(Vector3(1.0, maxf(COIL_LONG + down * COIL_SHARE, 0.05) / COIL_LONG, 1.0)), top) * Transform3D(Basis(), low - top)
	var turned := -lerpf(_steer_before, _steer_now, share) * WHEEL_TURN
	for seat in _seats:
		(seat[0] as Node3D).transform = Transform3D(Basis(seat[3], turned), seat[2]) * Transform3D(Basis(), seat[1])


static func _mean(drops: PackedFloat32Array, of: PackedInt32Array) -> float:
	var sum := 0.0
	for i in of:
		sum += drops[i]
	return sum / of.size() if not of.is_empty() else 0.0
