class_name Vehicles
extends Node3D
## The vehicles of this world (Vehicle): makes them, saves them, and keeps them the same for everyone
## in it.
##
## Multiplayer: every computer makes the same vehicle from the same parts and moves it itself. One of
## them says where it really is, the one of the player nearest to it (its holder, whom the host
## names), and the others follow that. Opening, starting, knobs and removing are told to all.

## Somebody asked to take a vehicle back to the editor it came from (R).
signal return_asked(vehicle: Vehicle)
## The player wants to sit down in a seat (Seating).
signal sit_asked(vehicle: Vehicle, seat: int)

const DENSITY := 280.0           # kg/m^3 of a part
const MOST := 64                 # in one world
const MOST_BYTES := 60000        # of the parts of one, packed
const KEPT_BAKES := 8            # vehicles baked last that are kept for the next of the same parts
const MOST_IN_ALL := 300000      # of all together: what someone who joins has to be sent
const MOVES_EVERY := 1.0 / 15.0  # seconds
const PLACES_EVERY := 2.0        # seconds: also of those that stand still
const MOST_MOVES := 20           # vehicles in one message
const MOVE_BYTES := 50           # for each
const IN_THE_WAY := 0.4          # metres around the place of a new one in which a player is moved away
const LOOKS := 12.0              # metres from which one can clear one or take it back
const TURNS_FROM := 3.0          # metres from which one can turn a knob
const HOLD_AFTER := 0.3          # seconds: a knob held this long keeps turning
const KNOB_TOLD_EVERY := 0.1     # seconds, while one is turned
const GROUND_LOOKS := 8          # each way under a new one: where the ground is looked at
const MOST_UP := 1.0             # metres: further into the ground, it was meant to be
const CLEARS := 1.2              # metres around it without trees
const MOST_CLEARINGS := 1000
const MOST_SEATS := 256          # on one
const MOST_EXTRAS := 4096        # parts with settings or links on one
const PART_TIP_FROM := 6.0       # metres from which the tip of a part shows
const PART_TIP_EVERY := 0.1      # seconds

@export var physics_world: UnpPhysicsWorld
@export var reach: Reach
@export var player: Player
@export var forests: Forests
@export var hud: Hud
@export var shared: SharedWorld

var _all := {}                   # id -> Vehicle
var _baking := {}                # id -> {task, baked}; task -1: it was baked before
## The vehicles baked last ({parts, baked, controls}, the latest last), so the same one again is
## made at once: one spawned again and again, or many alike. Only the parts are baked, so changing
## settings or links doesn't make another. Forgotten with the world.
var _bakes: Array[Dictionary] = []
var _collider_view := false
var _moves_in := 0.0
var _places_in := 0.0
var _holders_in := 0.0
var _knob := {}                  # the knob being turned: {vehicle, key, way, held}
var _button := {}                # the button held down: {vehicle, key}
var _knob_told_in := 0.0
var _tip_in := INF               # seconds until it looks again whether the tip about R can be shown
var _part_tip_in := 0.0          # seconds until it looks again which part is looked at (not with Settings "interface", "tips" off)


func _ready() -> void:
	process_priority = 107   # after WorldView: the scene's origin may have moved


func count() -> int:
	return _all.size()


func all() -> Array:
	return _all.values()


func get_vehicle(id: int) -> Vehicle:
	return _all.get(id)


## [vehicle id, seat] of the seat a player is in, [] if they are in none (Seating.resume()).
func seat_of(who: int) -> Array:
	for vehicle: Vehicle in _all.values():
		for seat: int in vehicle.seated:
			if vehicle.seated[seat] == who:
				return [vehicle.id, seat]
	return []


## The vehicle a body in the physics is one of, and which of its bodies: [vehicle, index], or [] if none.
func vehicle_of_body(body_id: int) -> Array:
	if body_id < 0:
		return []
	for vehicle: Vehicle in _all.values():
		var index := vehicle.bodies.find(body_id)
		if index >= 0:
			return [vehicle, index]
	return []


## False while some are still being made.
func is_loaded() -> bool:
	return _baking.is_empty()


func _exit_tree() -> void:
	for id: int in _baking:
		WorkerThreadPool.wait_for_task_completion(_baking[id].task)
	_baking.clear()


# ------------------------------------------------------------------ making one

## Makes a vehicle from its parts (UnpBuild.to_bytes()). `frame_now` says where its cell 0 goes in the scene; `aside` gives
## {feet, look}: where the player goes if they stand in its place, and the way they then look. Takes a moment. Returns what is wrong, or "".
## `extras`: {settings, links} of its parts, as VehicleDesign has them.
func spawn(title: String, build_bytes: PackedByteArray, frame_now: Callable, aside: Callable, extras := {}) -> String:
	var parts := Vehicle.pack(build_bytes)
	if parts.size() > MOST_BYTES:
		return "This vehicle is too complex for the world (%d of at most %d kB)." % [parts.size() / 1000, MOST_BYTES / 1000]
	var fills := VehicleDesign.fills_of(_clean_settings(extras.get("settings")))
	var job := _baked_before(parts, fills)
	if job.is_empty():
		var task := WorkerThreadPool.add_task(func() -> void: job.merge(Vehicle.bake(parts, fills)))
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		_keep_baked(parts, fills, job)
	var baked: UnpBakedVehicle = job.get("baked")
	if baked == null:
		return "This vehicle can't be read."
	var frame: Transform3D = frame_now.call()   # only now: the scene's origin may have moved
	var bounds := baked.get_bounds()
	frame.origin += _out_of_ground(frame, bounds)
	var middle := frame * Transform3D(Basis(), bounds.get_center())
	var half := bounds.size * 0.5
	# Only someone it would be made on top of is moved: to the screen of the vehicle editor.
	var near := (middle.affine_inverse() * (player.feet_position() + Vector3.UP * 0.9)).abs()
	if near.x < half.x + IN_THE_WAY and near.y < half.y + 1.0 and near.z < half.z + IN_THE_WAY:
		var stand: Dictionary = aside.call()
		var to := physics_world.put_on_ground(stand.feet, 0.05)
		player.spawn(to, player.yaw_toward(stand.look, to), player.level_look().y)
	# The one made last from the same vehicle makes way for the new one.
	for other: Vehicle in _all.values():
		if other.is_made() and other.title == title and other.owner_key == Net.own_key() and _overlaps(other, middle, half):
			remove(other.id)
	if not physics_world.is_box_free(middle, half * 0.98):
		return "Something is in its place. Move it away, or look at it in the world and press %s to clear it." % InputActions.text(&"clear_vehicle")
	var bytes := parts.size()
	for other: Vehicle in _all.values():
		bytes += other.parts.size()
	if _all.size() >= MOST or bytes > MOST_IN_ALL:
		return "This world is full of vehicles. Clear one first: look at it and press %s." % InputActions.text(&"clear_vehicle")
	var vehicle := Vehicle.new()
	vehicle.id = (randi() & 0x7FFFFFFF) | 1
	vehicle.title = title
	vehicle.owner_key = Net.own_key()
	vehicle.parts = parts
	vehicle.settings = _clean_settings(extras.get("settings"))
	vehicle.links = _clean_links(extras.get("links"))
	vehicle.editor = int(extras.get("editor", -1))
	vehicle.holder = Net.member
	_all[vehicle.id] = vehicle
	add_child(vehicle)
	_clear_ground(frame, bounds)
	if not _make(vehicle, baked, frame, job.get("controls", [])):
		return "There is nothing solid on this vehicle."
	shared.tell_vehicle(_describe(vehicle))
	if not Settings.get_value("interface", "vehicle_tip_shown"):
		_tip_in = 0.5
	return ""


func _overlaps(other: Vehicle, middle: Transform3D, half: Vector3) -> bool:
	var into := middle.affine_inverse() * other.frame()
	return (into * other.bounds()).intersects(AABB(-half, half * 2.0))


func _make(vehicle: Vehicle, baked: UnpBakedVehicle, frame: Transform3D, controls: Array) -> bool:
	if not vehicle.make(physics_world, baked, frame, controls):
		_all.erase(vehicle.id)
		vehicle.queue_free()
		return false
	for i in vehicle.bodies.size():
		if vehicle.bodies[i] >= 0:
			reach.add(vehicle.bodies[i], _use.bind(vehicle, i), _does.bind(vehicle, i))
	if _collider_view:
		vehicle.set_collider_view(true)
	return true


## How far a new one has to go up, so that it doesn't begin in ground that is higher than the vehicle
## editor stands: held in there, it couldn't move until it had worked its way out.
func _out_of_ground(frame: Transform3D, bounds: AABB) -> Vector3:
	var up := physics_world.get_upright(frame * bounds.get_center()).y
	var most := 0.0
	for i in GROUND_LOOKS + 1:
		for k in GROUND_LOOKS + 1:
			var under := frame * (bounds.position + bounds.size * Vector3(float(i) / GROUND_LOOKS, 0.0, float(k) / GROUND_LOOKS))
			most = maxf(most, -physics_world.get_height_above_ground(under))
	return up * minf(most, MOST_UP)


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

## What "use" does at a point of one of its bodies, "" = nothing. A switch there is flipped, a
## button pressed for as long as "use" is held; knobs are turned instead. A free seat is sat in.
func _does(at: Vector3, vehicle: Vehicle, body: int) -> String:
	var seat := vehicle.seat_at(body, at, player.look_direction())
	if seat >= 0:
		return "Sit in the driver's seat" if vehicle.occupant(seat) == Vehicle.FREE and not player.is_seated() else ""
	if not vehicle.switch_at(body, at).is_empty():
		return "Flip the switch"
	if not vehicle.button_at(body, at).is_empty():
		return "Press the button"
	return "" if not vehicle.knob_at(body, at).is_empty() else vehicle.use_text(body)


func _use(at: Vector3, vehicle: Vehicle, body: int) -> void:
	var seat := vehicle.seat_at(body, at, player.look_direction())
	if seat >= 0:
		sit_asked.emit(vehicle, seat)
		return
	var switch := vehicle.switch_at(body, at)
	var button := vehicle.button_at(body, at)
	if not switch.is_empty():
		shared.tell_vehicle_knob(vehicle.id, switch, vehicle.flip_switch(switch))
	elif not button.is_empty():
		_let_go_of_button()
		if vehicle.is_push_button(button):
			_button = {"vehicle": vehicle, "key": button}
			vehicle.press_button(button, true)
			shared.tell_vehicle_knob(vehicle.id, button, 1.0)
		else:   # a toggle: others are told where it is now
			shared.tell_vehicle_knob(vehicle.id, button, vehicle.press_button(button, true))
	elif vehicle.is_usable(body) and vehicle.knob_at(body, at).is_empty():
		_set_used(vehicle, body, 0 if vehicle.used[body] != 0 else 1)


## The button held down comes up once "use" is let go of (or the player can't hold it any more).
func _let_go_of_button() -> void:
	if _button.is_empty():
		return
	var vehicle: Vehicle = _button.vehicle if is_instance_valid(_button.vehicle) else null
	if vehicle != null and _all.has(vehicle.id):
		vehicle.press_button(_button.key, false)
		shared.tell_vehicle_knob(vehicle.id, _button.key, 0.0)
	_button = {}


func _set_used(vehicle: Vehicle, body: int, state: int) -> void:
	vehicle.use(body, state)
	shared.tell_vehicle_used(vehicle.id, body, state)


## The vehicle the character looks at, or null.
func aimed_at() -> Vehicle:
	var aim := _aim(LOOKS)
	return aim.get("vehicle")


## What a ray from `from` to `to` meets first, as UnpPhysicsWorld.raycast says it: also the
## secondary bodies of vehicles, which touch nothing and which the physics' rays don't find.
func raycast(from: Vector3, to: Vector3) -> Dictionary:
	var hit := physics_world.raycast(from, to)
	var reach := float(hit.distance) if hit.hit else from.distance_to(to)
	for vehicle: Vehicle in _all.values():
		if not vehicle.is_made():
			continue
		# Far from the ray, whichever way its parts have turned: nothing to look for.
		var middle := vehicle.frame() * vehicle.bounds().get_center()
		var end := from + (to - from).normalized() * reach
		if middle.distance_to(Geometry3D.get_closest_point_to_segment(middle, from, end)) > vehicle.bounds().size.length():
			continue
		var ghost := vehicle.cast_ghosts(from, to)
		if not ghost.is_empty() and float(ghost.distance) < reach:
			hit = ghost
			reach = float(ghost.distance)
	return hit


## What the character looks at on a vehicle: {vehicle, body, point}, or {} for nothing.
func _aim(metres: float) -> Dictionary:
	var eye := player.eye_position()
	var hit := raycast(eye, eye + player.look_direction() * metres)
	if hit.hit:
		for vehicle: Vehicle in _all.values():
			var body := vehicle.bodies.find(hit.body_id)
			if body >= 0:
				return {"vehicle": vehicle, "body": body, "point": hit.position}
	return {}


## The knob the character looks at: {vehicle, key}, or {}.
func aimed_knob() -> Dictionary:
	var aim := _aim(TURNS_FROM)
	if aim.is_empty():
		return {}
	var key: String = (aim.vehicle as Vehicle).knob_at(aim.body, aim.point)
	return {} if key.is_empty() else {"vehicle": aim.vehicle, "key": key}


## Whether this player may clear a vehicle or take it back to an editor: their own, one its owner
## has unlocked, or any if they are the host or an admin.
func may_remove(vehicle: Vehicle) -> bool:
	return is_own(vehicle) or not vehicle.locked or Net.is_authority() or shared.share.get("admin", false) == true


func is_own(vehicle: Vehicle) -> bool:
	return vehicle.owner_key == Net.own_key()


## Only who made it locks or unlocks it.
func set_locked(vehicle: Vehicle, on: bool) -> void:
	if is_own(vehicle) and vehicle.locked != on:
		vehicle.locked = on
		shared.tell_vehicle_locked(vehicle.id, on)


## A vehicle locked or unlocked by `by` (Net.own_key() of who said it): only its owner may.
func take_locked(id: int, on: bool, by: String) -> bool:
	var vehicle: Vehicle = _all.get(id)
	if vehicle == null or (Net.role == Net.Role.HOST and by != vehicle.owner_key):
		return false
	vehicle.locked = on
	return true


func _unhandled_input(event: InputEvent) -> void:
	if not player.active or Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	for action: StringName in [&"vehicle_increase", &"vehicle_decrease"]:
		if event.is_action_released(action) and not _knob.is_empty() and _knob.action == action:
			_let_go_of_knob()
		elif InputActions.triggered(event, action):
			var knob := aimed_knob()
			if not knob.is_empty():
				get_viewport().set_input_as_handled()
				_let_go_of_knob()
				_knob = {"vehicle": knob.vehicle, "key": knob.key, "action": action, "way": 1.0 if action == &"vehicle_increase" else -1.0, "held": 0.0}
				(knob.vehicle as Vehicle).turn_knob(knob.key, _knob.way, 0.0)
				_tell_knob()
				return
	var clear := InputActions.triggered(event, &"clear_vehicle")
	var back := InputActions.triggered(event, &"return_vehicle")
	if not clear and not back:
		return
	var vehicle := aimed_at()
	if vehicle == null:
		return
	get_viewport().set_input_as_handled()
	var title := "this vehicle" if vehicle.title.is_empty() else "“%s”" % vehicle.title
	if not may_remove(vehicle):
		hud.show_toast("%s is locked: only who made it, or the host, can %s it" % ["This vehicle" if title == "this vehicle" else title, "clear" if clear else "take back"])
	elif clear:
		remove(vehicle.id)
		hud.show_toast("Cleared %s" % title, 2.0)
	else:
		return_asked.emit(vehicle)


func _turn_held_knob(delta: float) -> void:
	if _knob.is_empty():
		return
	var vehicle: Vehicle = _knob.vehicle
	if not is_instance_valid(vehicle) or not vehicle.is_made() or not Input.is_action_pressed(_knob.action):
		_let_go_of_knob()
		return
	_knob.held += delta
	if _knob.held > HOLD_AFTER:
		vehicle.turn_knob(_knob.key, _knob.way, delta)
		_knob_told_in -= delta
		if _knob_told_in <= 0.0:
			_tell_knob()


func _let_go_of_knob() -> void:
	if _knob.is_empty():
		return
	if is_instance_valid(_knob.vehicle):
		(_knob.vehicle as Vehicle).let_go_of_knob(_knob.key)
		_tell_knob()
	_knob = {}


func _tell_knob() -> void:
	_knob_told_in = KNOB_TOLD_EVERY
	var vehicle: Vehicle = _knob.vehicle
	shared.tell_vehicle_knob(vehicle.id, _knob.key, float(vehicle.knobs.get(_knob.key, 0.0)))


# ------------------------------------------------------------------ every step

func _physics_process(delta: float) -> void:
	_turn_held_knob(delta)
	if not _button.is_empty() and not (Input.is_action_pressed(&"use") and player.active and Game.state == Game.State.IN_GAME):
		_let_go_of_button()
	for vehicle: Vehicle in _all.values():
		if vehicle.is_made():
			vehicle.follow()
			for body in vehicle.take_blocked(delta):
				if vehicle.holder == Net.member:   # the other way; if that doesn't go either, it closes
					_set_used(vehicle, body, -1 if vehicle.used[body] == 1 and vehicle.opens_both_ways(body) else 0)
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


func _process(delta: float) -> void:
	_tip_in -= delta
	if _tip_in <= 0.0:
		_show_tip()
	_part_tip_in -= delta
	if _part_tip_in <= 0.0:
		_part_tip_in = PART_TIP_EVERY
		_show_part_tip()
	for id: int in _baking.keys():
		var task: int = _baking[id].task
		if task >= 0:
			if not WorkerThreadPool.is_task_completed(task):
				continue
			WorkerThreadPool.wait_for_task_completion(task)
			_keep_baked(_baking[id].parts, _baking[id].fills, _baking[id])
		var baked: UnpBakedVehicle = _baking[id].get("baked")
		var controls: Array = _baking[id].get("controls", [])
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
		if _make(vehicle, baked, frame, controls) and vehicle.used.count(0) == vehicle.used.size():   # as it stood
			physics_world.set_vehicle_place(vehicle.bodies, place, Vector3.ZERO, Vector3.ZERO, false)


## Once, after the first vehicle is spawned: what R and Backspace do, when the player looks at one.
func _show_tip() -> void:
	_tip_in = 0.25
	if not player.active or player.is_seated() or Game.state != Game.State.IN_GAME or aimed_at() == null:
		return
	_tip_in = INF
	Settings.set_value("interface", "vehicle_tip_shown", true)
	hud.show_toast("%s brings the vehicle you look at back to the vehicle editor, from its building area. %s clears it." %
		[InputActions.text(&"return_vehicle"), InputActions.text(&"clear_vehicle")], 7.0)


## The name and value of the part looked at, under the crosshair.
func _show_part_tip() -> void:
	var text := ""
	if player.active and Game.state == Game.State.IN_GAME and str(Settings.get_value("interface", "tips")) != "off" and not _all.is_empty():
		var aim := _aim(PART_TIP_FROM)
		if not aim.is_empty():
			var vehicle: Vehicle = aim.vehicle
			var key := vehicle.part_at(aim.body, aim.point, player.look_direction())
			text = vehicle.tip_of(key) if not key.is_empty() else ""
	hud.show_part_tip(text)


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
		out.erase("seated")   # who is in it now, not whoever plays later (Seating.describe())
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
			var build := UnpBuild.new()   # (saved by a version that kept settings and links by other cells)
			if build.take_bytes(Vehicle.unpack(said.parts)):
				var own := VehicleDesign.own_keys(build, _clean_settings(one.get("settings")), _clean_links(one.get("links")))
				said.settings = own[0]
				said.links = own[1]
			take(said)


func _describe(vehicle: Vehicle) -> Dictionary:
	return {"id": vehicle.id, "name": vehicle.title, "owner": vehicle.owner_key, "parts": vehicle.parts,
		"place": vehicle.get_place(), "used": vehicle.used, "settings": vehicle.settings, "links": vehicle.links, "knobs": vehicle.knobs,
		"locked": vehicle.locked, "editor": vehicle.editor, "seated": vehicle.seated}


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
	vehicle.settings = _clean_settings(said.get("settings"))
	vehicle.links = _clean_links(said.get("links"))
	vehicle.locked = said.get("locked", true) != false
	vehicle.editor = clampi(int(said.get("editor")), -1, 1000) if said.get("editor") is int or said.get("editor") is float else -1
	var knobs: Variant = said.get("knobs")
	if knobs is Dictionary:
		for key: Variant in knobs:
			if key is String and _is_key(key) and (knobs[key] is float or knobs[key] is int) and is_finite(knobs[key]):
				vehicle.knobs[key] = float(knobs[key])
	vehicle.holder = Net.host_member if Net.is_online() else Net.member
	var seated: Variant = said.get("seated")
	if seated is Dictionary:
		for seat: Variant in seated:
			if seat is int and seat >= 0 and seat < MOST_SEATS and seated[seat] is int:
				vehicle.set_occupant(seat, seated[seat])
	_all[id] = vehicle
	add_child(vehicle)
	var fills := VehicleDesign.fills_of(vehicle.settings)
	var job := _baked_before(parts, fills)
	if not job.is_empty():
		_baking[id] = {"task": -1, "baked": job.baked, "controls": job.controls}
		return true
	job = {"parts": parts, "fills": fills}
	_baking[id] = job
	job.task = WorkerThreadPool.add_task(func() -> void: job.merge(Vehicle.bake(parts, fills)))
	return true


## Whether a vehicle of these parts (UnpBuild bytes) and settings is baked already, so it can be made at once.
func is_baked(build_bytes: PackedByteArray, its_settings := {}) -> bool:
	return not _baked_before(Vehicle.pack(build_bytes), VehicleDesign.fills_of(its_settings)).is_empty()


## {baked, controls} of a vehicle of these parts (packed) baked before, or {}.
## `fills`: VehicleDesign.fills_of(), which change what is made too.
func _baked_before(parts: PackedByteArray, fills: Dictionary) -> Dictionary:
	for i in _bakes.size():
		if _bakes[i].parts == parts and _bakes[i].fills == fills:
			var found: Dictionary = _bakes[i]
			_bakes.remove_at(i)
			_bakes.append(found)   # the latest last
			return {"baked": found.baked, "controls": found.controls}
	return {}


func _keep_baked(parts: PackedByteArray, fills: Dictionary, job: Dictionary) -> void:
	if job.get("baked") == null:
		return
	_bakes.append({"parts": parts, "fills": fills, "baked": job.baked, "controls": job.get("controls", [])})
	while _bakes.size() > KEPT_BAKES:
		_bakes.pop_front()


## "x,y,z" of a part.
## A key of settings ("x,y,z"), or either end of a link (LogicKeys).
static func _is_key(key: String) -> bool:
	return key.length() <= 24 + LogicKeys.MOST_NAME and LogicKeys.is_valid(key)


## Settings as somebody sent them, without what doesn't belong there.
static func _clean_settings(said: Variant) -> Dictionary:
	var out := {}
	if not said is Dictionary:
		return out
	for key: Variant in said:
		if out.size() >= MOST_EXTRAS:
			break
		if key is String and _is_key(key) and LogicKeys.suffix(key).is_empty() and said[key] is Dictionary:
			var one := {}
			for name: Variant in said[key]:
				var value: Variant = said[key][name]
				var text: bool = (String(name) in ["name", "name_2", "name_3"] and value is String and value.length() <= LogicKeys.MOST_NAME) or \
					(name == "code" and value is String and value.length() <= LogicKeys.MOST_CODE)
				if (name is String or name is StringName) and String(name) in ["inputs", "layout"]:   # a processor's own
					var kept: Variant = LogicKeys.clean_inputs(value) if String(name) == "inputs" else LogicKeys.clean_layout(value)
					if kept != null:
						one[StringName(name)] = kept
				elif (name is String or name is StringName) and name.length() < 24 and (text or value is bool or ((value is float or value is int) and is_finite(value))):
					one[StringName(name)] = value
			out[key] = one
	return out


static func _clean_links(said: Variant) -> Dictionary:
	var out := {}
	if said is Dictionary:
		for key: Variant in said:
			if out.size() < MOST_EXTRAS and key is String and said[key] is String and _is_key(key) and _is_key(said[key]):
				out[key] = said[key]
	return out


## A player has gone: the push buttons they held come up.
func player_left(who: int) -> void:
	for vehicle: Vehicle in _all.values():
		if is_instance_valid(vehicle):
			vehicle.let_go_for(who)
			vehicle.leave_seats(who)


## `who` sat down in a seat or got up from it (Vehicle.FREE), as `from` says. The host decides who was
## first and tells whoever was late. Whether the others should hear of it.
func take_seat(id: int, seat: int, who: int, from: int) -> bool:
	var vehicle: Vehicle = _all.get(id)
	if vehicle == null or seat >= MOST_SEATS or (vehicle.is_made() and seat >= vehicle.seat_count()):
		return false
	var now := vehicle.occupant(seat)
	if from != Net.host_member:   # for oneself only
		if who == Vehicle.FREE and now != from:
			return false
		if who != Vehicle.FREE and who != from:
			return false
	if Net.role == Net.Role.HOST and who != Vehicle.FREE and now != Vehicle.FREE and now != who:
		shared.tell_vehicle_seat(id, seat, now, from)
		return false
	vehicle.set_occupant(seat, who)
	return true


func take_knob(id: int, key: String, value: float, from: int) -> bool:
	var vehicle: Vehicle = _all.get(id)
	if vehicle == null or not is_finite(value) or not _is_key(key):
		return false
	if vehicle.is_made():
		vehicle.set_knob(key, value, from)
	else:
		vehicle.knobs[key] = value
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
		if vehicle.driver() != Vehicle.FREE and shared.players().has(vehicle.driver()):   # whoever drives it
			vehicle.holder = vehicle.driver()
			said.append_array([vehicle.id, vehicle.holder])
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
			var vehicle: Vehicle = _all[said[i]]
			vehicle.holder = vehicle.driver() if vehicle.driver() != Vehicle.FREE else said[i + 1]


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
		var does := vehicle.machines   # and what its driver does
		buffer.put_8(roundi(does.steering * 127.0) if does != null else 0)
		buffer.put_u8(roundi(does.throttle * 255.0) if does != null else 0)
		buffer.put_u8(roundi(does.brake * 255.0) if does != null else 0)
		buffer.put_u8((1 if does.handbrake else 0) | (2 if does.reverse else 0) if does != null else 0)
		buffer.put_8(does.picked if does != null else 0)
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
		var steering := maxf(buffer.get_8() / 127.0, -1.0)
		var throttle := buffer.get_u8() / 255.0
		var brake := buffer.get_u8() / 255.0
		var flags := buffer.get_u8()
		var picked := clampi(buffer.get_8(), -1, VehicleDrive.MOST_GEARS)
		if vehicle == null or vehicle.holder != from or not is_place(place) or not motion[0].is_finite() or not motion[1].is_finite():
			continue
		fits = true
		if vehicle.is_made():
			if vehicle.machines != null and vehicle.driver() == from:
				vehicle.machines.steering = steering
				vehicle.machines.throttle = throttle
				vehicle.machines.brake = brake
				vehicle.machines.handbrake = flags & 1 != 0
				vehicle.machines.reverse = flags & 2 != 0
				vehicle.machines.picked = picked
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
