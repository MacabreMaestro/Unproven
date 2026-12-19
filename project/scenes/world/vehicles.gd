class_name Vehicles
extends Node3D
## The vehicles of this world (Vehicle): makes them, saves them, and keeps them the same for everyone
## in it.
##
## Multiplayer: every computer makes the same vehicle from the same parts and moves it itself. One of
## them says where it really is, the one of the player nearest to it (its holder, whom the host
## names), and the others follow that. Opening, starting and removing are told to all.

const DENSITY := 280.0           # kg/m^3 of a part
const MOST := 64                 # in one world
const MOST_BYTES := 60000        # of the parts of one, packed
const MOST_IN_ALL := 300000      # of all together: what someone who joins has to be sent
const MOVES_EVERY := 1.0 / 15.0  # seconds
const PLACES_EVERY := 2.0        # seconds: also of those that stand still
const MOST_MOVES := 20           # vehicles in one message
const MOVE_BYTES := 45           # for each
const LOOKS := 12.0              # metres from which one can remove one
const CLEARS := 1.2              # metres around it without trees
const MOST_CLEARINGS := 1000

@export var physics_world: UnpPhysicsWorld
@export var reach: Reach
@export var player: Player
@export var forests: Forests
@export var hud: Hud
@export var shared: SharedWorld

var _all := {}                   # id -> Vehicle
var _baking := {}                # id -> {task, baked}
var _collider_view := false
var _moves_in := 0.0
var _places_in := 0.0
var _holders_in := 0.0
var _remove_asked: Array[int] = [0, -10000]   # vehicle, when (ms)


func _ready() -> void:
	process_priority = 107   # after WorldView: the scene's origin may have moved


func count() -> int:
	return _all.size()


func all() -> Array:
	return _all.values()


func get_vehicle(id: int) -> Vehicle:
	return _all.get(id)


## False while some are still being made.
func is_loaded() -> bool:
	return _baking.is_empty()


func _exit_tree() -> void:
	for id: int in _baking:
		WorkerThreadPool.wait_for_task_completion(_baking[id].task)
	_baking.clear()


# ------------------------------------------------------------------ making one

## Makes a vehicle from its parts (UnpBuild.to_bytes()). `frame_now` says where its cell 0 goes in the scene; `aside` is
## where the player goes if they stand in its place. Takes a moment. Returns what is wrong, or "".
func spawn(title: String, build_bytes: PackedByteArray, frame_now: Callable, aside: Callable) -> String:
	var parts := Vehicle.pack(build_bytes)
	if parts.size() > MOST_BYTES:
		return "This vehicle is too complex for the world (%d of at most %d kB)." % [parts.size() / 1000, MOST_BYTES / 1000]
	var job := {}
	var task := WorkerThreadPool.add_task(func() -> void: job.baked = Vehicle.bake(parts))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	var baked: UnpBakedVehicle = job.baked
	if baked == null:
		return "This vehicle can't be read."
	var frame: Transform3D = frame_now.call()   # only now: the scene's origin may have moved
	var bounds := baked.get_bounds()
	var middle := frame * Transform3D(Basis(), bounds.get_center())
	var half := bounds.size * 0.5
	var near := (middle.affine_inverse() * (player.feet_position() + Vector3.UP * 0.9)).abs()
	if near.x < half.x + 0.5 and near.y < half.y + 1.0 and near.z < half.z + 0.5:
		player.spawn(physics_world.put_on_ground(aside.call(), 0.05), player.yaw, player.pitch)
	# The one made last from the same vehicle makes way for the new one.
	for other: Vehicle in _all.values():
		if other.is_made() and other.title == title and other.owner_key == Net.own_key() and _overlaps(other, middle, half):
			remove(other.id)
	if not physics_world.is_box_free(middle, half * 0.98):
		return "Something is in its place. Move it away, or look at it in the world and press %s twice to remove it." % InputActions.text(&"remove_vehicle")
	var bytes := parts.size()
	for other: Vehicle in _all.values():
		bytes += other.parts.size()
	if _all.size() >= MOST or bytes > MOST_IN_ALL:
		return "This world is full of vehicles. Remove one first: look at it and press %s twice." % InputActions.text(&"remove_vehicle")
	var vehicle := Vehicle.new()
	vehicle.id = (randi() & 0x7FFFFFFF) | 1
	vehicle.title = title
	vehicle.owner_key = Net.own_key()
	vehicle.parts = parts
	vehicle.holder = Net.member
	_all[vehicle.id] = vehicle
	add_child(vehicle)
	_clear_ground(frame, bounds)
	if not _make(vehicle, baked, frame):
		return "There is nothing solid on this vehicle."
	shared.tell_vehicle(_describe(vehicle))
	return ""


func _overlaps(other: Vehicle, middle: Transform3D, half: Vector3) -> bool:
	var into := middle.affine_inverse() * other.frame()
	return (into * other.bounds()).intersects(AABB(-half, half * 2.0))


func _make(vehicle: Vehicle, baked: UnpBakedVehicle, frame: Transform3D) -> bool:
	if not vehicle.make(physics_world, baked, frame):
		_all.erase(vehicle.id)
		vehicle.queue_free()
		return false
	for i in vehicle.bodies.size():
		if vehicle.bodies[i] >= 0:
			reach.add(vehicle.bodies[i], _use.bind(vehicle, i), _does.bind(vehicle, i))
	if _collider_view:
		vehicle.set_collider_view(true)
	return true


## Trees and bushes that would stand in it are gone for good.
func _clear_ground(frame: Transform3D, bounds: AABB) -> void:
	var middle := frame * bounds.get_center()
	if physics_world.get_height_above_ground(middle) > bounds.size.y * 0.5 + 30.0:
		return
	var at := physics_world.to_world(middle)
	var level := physics_world.get_upright(middle).inverse() * frame.basis
	forests.clear_area(PackedFloat64Array([at[0], at[2], bounds.size.x * 0.5 + CLEARS, bounds.size.z * 0.5 + CLEARS, level.get_euler().y]))


func remove(id: int, tell := true) -> void:
	var vehicle: Vehicle = _all.get(id)
	if vehicle == null:
		return
	for body in vehicle.bodies:
		reach.forget(body)
	vehicle.remove()
	_all.erase(id)
	if tell:
		shared.tell_vehicle_gone(id)


# ------------------------------------------------------------------ using them

## What "use" does at a point of one of its bodies, "" = nothing.
func _does(at: Vector3, vehicle: Vehicle, body: int) -> String:
	if vehicle.is_pivot(body):
		return "Open" if vehicle.used[body] == 0 else "Close"
	var rotor := vehicle.rotor_at(body, at)
	return "" if rotor < 0 else ("Start" if vehicle.used[rotor] == 0 else "Stop")


func _use(at: Vector3, vehicle: Vehicle, body: int) -> void:
	var which := body if vehicle.is_pivot(body) else vehicle.rotor_at(body, at)
	if which > 0:
		_set_used(vehicle, which, 0 if vehicle.used[which] != 0 else 1)


func _set_used(vehicle: Vehicle, body: int, state: int) -> void:
	vehicle.use(body, state)
	shared.tell_vehicle_used(vehicle.id, body, state)


## The vehicle the character looks at, or null.
func aimed_at() -> Vehicle:
	var eye := player.eye_position()
	var hit := physics_world.raycast(eye, eye + player.look_direction() * LOOKS)
	if hit.hit:
		for vehicle: Vehicle in _all.values():
			if vehicle.bodies.has(hit.body_id):
				return vehicle
	return null


func may_remove(vehicle: Vehicle) -> bool:
	return vehicle.owner_key == Net.own_key() or Net.is_authority() or shared.share.get("admin", false) == true


func _unhandled_input(event: InputEvent) -> void:
	if not player.active or Game.state != Game.State.IN_GAME or Game.is_transitioning() or not InputActions.triggered(event, &"remove_vehicle"):
		return
	var vehicle := aimed_at()
	if vehicle == null:
		return
	get_viewport().set_input_as_handled()
	var title := "this vehicle" if vehicle.title.is_empty() else "“%s”" % vehicle.title
	if not may_remove(vehicle):
		hud.show_toast("Only who made %s, or the host, can remove it" % title)
	elif _remove_asked[0] == vehicle.id and Time.get_ticks_msec() - _remove_asked[1] < 3000:
		remove(vehicle.id)
	else:
		_remove_asked = [vehicle.id, Time.get_ticks_msec()]
		hud.show_toast("Press %s again to remove %s" % [InputActions.text(&"remove_vehicle"), title], 3.0)


# ------------------------------------------------------------------ every step

func _physics_process(delta: float) -> void:
	for vehicle: Vehicle in _all.values():
		if vehicle.is_made():
			vehicle.follow()
			for body in vehicle.take_blocked(delta):
				if vehicle.holder == Net.member:   # the other way; if that doesn't go either, it closes
					_set_used(vehicle, body, -1 if vehicle.used[body] == 1 else 0)
	if not Net.is_online() or not shared.is_ready:
		return
	_moves_in -= delta
	_places_in -= delta
	if _moves_in <= 0.0:
		_moves_in = MOVES_EVERY
		_tell_moves()
	_holders_in -= delta
	if _holders_in <= 0.0 and Net.is_authority():
		_holders_in = 1.0
		_name_holders()


func shift(move: Transform3D) -> void:
	for vehicle: Vehicle in _all.values():
		vehicle.shift(move)


func _process(_delta: float) -> void:
	for id: int in _baking.keys():
		if not WorkerThreadPool.is_task_completed(_baking[id].task):
			continue
		WorkerThreadPool.wait_for_task_completion(_baking[id].task)
		var baked: UnpBakedVehicle = _baking[id].get("baked")
		_baking.erase(id)
		var vehicle: Vehicle = _all.get(id)
		if vehicle == null or vehicle.is_made():
			continue
		if baked == null:
			_all.erase(id)
			vehicle.queue_free()
			continue
		var place := vehicle.place
		var frame := physics_world.frame_at(place[0], place[1], place[2])
		frame.basis *= Basis(Quaternion(place[3], place[4], place[5], place[6]).normalized())
		_clear_ground(frame, baked.get_bounds())
		if _make(vehicle, baked, frame) and vehicle.used.count(0) == vehicle.used.size():   # as it stood
			physics_world.set_vehicle_place(vehicle.bodies, place, Vector3.ZERO, Vector3.ZERO, false)


func set_collider_view(on: bool) -> void:
	_collider_view = on
	for vehicle: Vehicle in _all.values():
		vehicle.set_collider_view(on)


# ------------------------------------------------------------------ saved with the world

func serialize() -> Array:
	return _all.values().map(func(vehicle: Vehicle) -> Dictionary:
		var out := _describe(vehicle)
		out.parts = Marshalls.raw_to_base64(out.parts)
		out.place = Array(out.place)
		out.used = Array(out.used)
		return out)


func deserialize(saved: Variant) -> void:
	for id: int in _all.keys():
		remove(id, false)
	if not saved is Array:
		return
	for one: Variant in (saved as Array).slice(0, MOST):
		if one is Dictionary and one.get("parts") is String and one.get("place") is Array and one.get("used") is Array:
			var said: Dictionary = one.duplicate()
			said.parts = Marshalls.base64_to_raw(one.parts)
			said.place = PackedFloat64Array(one.place)
			said.used = PackedInt32Array(one.used)
			take(said)


func _describe(vehicle: Vehicle) -> Dictionary:
	return {"id": vehicle.id, "name": vehicle.title, "owner": vehicle.owner_key, "parts": vehicle.parts,
		"place": vehicle.get_place(), "used": vehicle.used}


# ------------------------------------------------------------------ told by others

## A vehicle as _describe() says it; it appears a moment later. False if it isn't a sound one.
func take(said: Dictionary) -> bool:
	var id := int(said.get("id", 0))
	var parts: Variant = said.get("parts")
	var place: Variant = said.get("place")
	var used: Variant = said.get("used")
	if id <= 0 or _all.has(id) or _all.size() >= MOST or not parts is PackedByteArray or parts.size() > MOST_BYTES \
			or not place is PackedFloat64Array or not used is PackedInt32Array or not is_place(place):
		return false
	var vehicle := Vehicle.new()
	vehicle.id = id
	vehicle.title = str(said.get("name", "")).left(80)
	vehicle.owner_key = str(said.get("owner", "")).left(80)
	vehicle.parts = parts
	vehicle.place = place
	vehicle.used = used
	vehicle.holder = Net.host_member if Net.is_online() else Net.member
	_all[id] = vehicle
	add_child(vehicle)
	var job := {}
	_baking[id] = job
	job.task = WorkerThreadPool.add_task(func() -> void: job.baked = Vehicle.bake(parts))
	return true


static func is_place(place: PackedFloat64Array) -> bool:
	if place.size() != 7:
		return false
	for value in place:
		if not is_finite(value):
			return false
	return absf(place[0]) < 1e10 and absf(place[2]) < 1e10 and absf(place[1]) < 1e6 \
		and absf(Quaternion(place[3], place[4], place[5], place[6]).length() - 1.0) < 0.2


func take_used(id: int, body: int, state: int) -> bool:
	var vehicle: Vehicle = _all.get(id)
	if vehicle == null or body <= 0 or body > 4096:
		return false
	if vehicle.is_made():
		vehicle.use(body, state)
	else:
		if vehicle.used.size() <= body:
			vehicle.used.resize(body + 1)
		vehicle.used[body] = clampi(state, -1, 1)
	return true


## The host names who holds which: the nearest player. It only changes if another is clearly nearer.
func _name_holders() -> void:
	var said := PackedInt32Array()
	for vehicle: Vehicle in _all.values():
		if not vehicle.is_made():
			continue
		var at := vehicle.frame() * vehicle.bounds().get_center()
		var now := shared.distance_to(vehicle.holder, at)
		for who in shared.players():
			var away := shared.distance_to(who, at)
			if now == INF or away < now * 0.7 - 1.0:
				now = away
				vehicle.holder = who
		said.append_array([vehicle.id, vehicle.holder])
	if not said.is_empty():
		shared.tell_vehicle_holders(said)


func take_holders(said: PackedInt32Array) -> void:
	for i in range(0, said.size() - 1, 2):
		if _all.has(said[i]):
			(_all[said[i]] as Vehicle).holder = said[i + 1]


## Where those held here are: all now and then, else only those on the move.
func _tell_moves() -> void:
	var every := _places_in <= 0.0
	if every:
		_places_in = PLACES_EVERY
	var awake := {}
	for body in physics_world.get_awake_bodies():
		awake[body] = true
	var buffer := StreamPeerBuffer.new()
	var told := 0
	for vehicle: Vehicle in _all.values():
		if not vehicle.is_made() or vehicle.holder != Net.member or told >= MOST_MOVES:
			continue
		var moving := awake.has(vehicle.bodies[0])
		if not moving and not every:
			continue
		told += 1
		var place := vehicle.get_place()
		buffer.put_32(vehicle.id)
		buffer.put_u8(1 if moving else 0)
		buffer.put_double(place[0])
		buffer.put_double(place[2])
		buffer.put_float(place[1])
		for i in range(3, 7):
			buffer.put_half(place[i])
		for part in physics_world.get_body_motion(vehicle.bodies[0]):
			for axis in 3:
				buffer.put_half(part[axis])
	if told > 0:
		shared.tell_vehicle_moves(buffer.data_array)


func take_moves(from: int, data: PackedByteArray) -> bool:
	if data.size() % MOVE_BYTES != 0:
		return false
	var buffer := StreamPeerBuffer.new()
	buffer.data_array = data
	var fits := false
	for n in data.size() / MOVE_BYTES:
		var vehicle: Vehicle = _all.get(buffer.get_32())
		var moving := buffer.get_u8() != 0
		var x := buffer.get_double()
		var z := buffer.get_double()
		var place := PackedFloat64Array([x, buffer.get_float(), z])
		for i in 4:
			place.append(buffer.get_half())
		var motion: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
		for k in 2:
			for axis in 3:
				motion[k][axis] = buffer.get_half()
		if vehicle == null or vehicle.holder != from or not is_place(place) or not motion[0].is_finite() or not motion[1].is_finite():
			continue
		fits = true
		if vehicle.is_made():
			_follow_word(vehicle, place, motion, moving)
		else:
			vehicle.place = place
	return fits


## Small differences are put right bit by bit, big ones at once.
func _follow_word(vehicle: Vehicle, place: PackedFloat64Array, motion: Array[Vector3], moving: bool) -> void:
	var there := physics_world.frame_at(place[0], place[1], place[2])
	var here := physics_world.get_body_transform(vehicle.bodies[0])
	var off := there.origin.distance_to(here.origin)
	var turn := there.basis.get_rotation_quaternion() * Quaternion(place[3], place[4], place[5], place[6]).normalized()
	if not moving and off < 0.03 and turn.angle_to(here.basis.get_rotation_quaternion()) < 0.02:
		return
	physics_world.set_vehicle_place(vehicle.bodies, place, motion[0], motion[1], moving, 0.3 if moving and off < 2.0 else 1.0)
