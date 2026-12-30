class_name Seating
extends Node
## Sitting in the seats of vehicles, and driving from one. While seated, the character is held in the
## seat (UnpPhysicsWorld.hold_character), so the vehicle carries it however it goes; the camera and
## the look go with the seat (Player), the body sits in it with its hands on the wheel (CharacterRig).
##
## The movement keys drive: forward is the throttle, back brakes and, once the vehicle stands,
## reverses; left and right steer. Where a gearbox is told its gear, forward and back are only throttle
## and brake, and the shift keys pick the gear. Letting go of them all at a standstill holds it there. Whoever is in
## the first taken seat drives (Vehicle.driver()), the others are passengers.
##
## Multiplayer: one sits down at once here and tells the others; if somebody else was first, the host
## says so (Vehicles.take_seat()) and one gets up again.

const STILL := 0.5              # m/s: slower than this it can change between forward and reverse
const HELD_BELOW := 0.4         # m/s: with no key down it is braked to a stand
const THROTTLE_RATES := Vector2(2.5, 6.0)   # shares of its travel a second: pressing, letting go
const BRAKE_RATES := Vector2(5.0, 10.0)
const STEER_RATES := Vector2(1.6, 2.6)      # away from straight ahead, back to it
const OUT_TO: Array[float] = [0.6, 0.8, 1.0, 1.3, 1.6, 2.0, 2.5, 3.0]   # m from the seat to where one gets out
const DROP := 4.0               # m the ground there may be below the seat
const SHOWN_EVERY := 0.1        # s between new numbers on the screen
const RESUMES_FOR := 20.0       # s to wait for the vehicle one was in when the world was saved

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var vehicles: Vehicles
@export var shared: SharedWorld
@export var hud: Hud

var _vehicle: Vehicle
var _seat := -1
var _body := 0                  # of the vehicle: the solid one the seat goes with
var _place := Transform3D()     # the seat's frame in that body's (Vehicle.seat_place())
var _who := 0                   # as whom (Net.member: it changes when the world is opened to others)
var _shown_in := 0.0
var _resume := {}               # {vehicle, seat, until}: sat there when the world was saved


func _ready() -> void:
	vehicles.sit_asked.connect(sit)


func is_seated() -> bool:
	return _vehicle != null and is_instance_valid(_vehicle) and _vehicle.is_made()


## The vehicle they sit in, or null.
func vehicle() -> Vehicle:
	return _vehicle if is_seated() else null


func is_driving() -> bool:
	return is_seated() and _vehicle.driver() == Net.member


## [vehicle id, seat] to save with the player, [] when not in one.
func describe() -> Array:
	return [_vehicle.id, _seat] if is_seated() else []


## Back into the seat they were saved in, once its vehicle is made.
func resume(saved: Variant) -> void:
	if saved is Array and saved.size() == 2 and (saved[0] is int or saved[0] is float) and (saved[1] is int or saved[1] is float):
		_resume = {"vehicle": int(saved[0]), "seat": int(saved[1]), "until": RESUMES_FOR}


# ------------------------------------------------------------------ sitting down and getting up

## Sits down in a seat. False if it can't be.
func sit(on: Vehicle, seat: int) -> bool:
	if is_seated() or not on.is_made() or seat < 0 or seat >= on.seat_count() or on.occupant(seat) != Vehicle.FREE or player.character_handle() < 0:
		return false
	if player.climb != null:
		player.climb.let_go()
	var place := on.seat_place(seat)
	_vehicle = on
	_seat = seat
	_body = place.body
	_place = place.frame
	_who = Net.member
	on.set_occupant(seat, _who)
	shared.tell_vehicle_seat(on.id, seat, _who)
	player.yaw = 0.0
	player.pitch = 0.0
	_hold()
	_shown_in = 0.0
	hud.show_seated(true, on.machines != null and on.machines.takes_picked())
	return true


## Gets up and out, beside the vehicle or where there is room in it.
func leave() -> void:
	if not is_seated():
		return
	var look := player.level_look()
	var out := _way_out()
	var on := _vehicle
	physics_world.hold_character(player.character_handle(), on.bodies[_body], on.body_frame(_body).affine_inverse() * (out.feet as Vector3), on.body_frame(_body).basis.inverse() * (out.up as Vector3), out.crouched)
	taken_away()
	physics_world.let_go_character(player.character_handle())   # it goes on as fast as the vehicle does
	player.yaw = look.x
	player.pitch = look.y


## No longer in the seat, wherever the character is now.
func taken_away() -> void:
	if _vehicle != null and is_instance_valid(_vehicle) and _vehicle.occupant(_seat) == _who:
		_vehicle.set_occupant(_seat, Vehicle.FREE)
		shared.tell_vehicle_seat(_vehicle.id, _seat, Vehicle.FREE)
	_vehicle = null
	_seat = -1
	hud.show_seated(false)


## Where they get out: {feet, up (the scene's), crouched}. The nearest place with a floor that is
## clear from the seat; else the nearest with a floor; else on top of the vehicle.
func _way_out() -> Dictionary:
	var handle := player.character_handle()
	var seat := _vehicle.body_frame(_body) * _place
	var up := physics_world.get_upright(seat.origin).y
	var chest := seat * Vector3(0.0, CharacterRig.SEAT_HEIGHT + 0.5, 0.0)
	var found := {}
	for out in OUT_TO:
		for way: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD]:
			var along := seat.basis * way
			along = (along - up * along.dot(up)).normalized()
			if not along.is_finite() or along.length() < 0.5:
				continue
			var above := chest + along * out
			var floor := physics_world.raycast(above, above - up * DROP, -1)
			if not floor.get("hit", false) or (floor.normal as Vector3).dot(up) < 0.6:
				continue
			var feet: Vector3 = (floor.position as Vector3) + up * 0.03
			var stands := physics_world.character_fits(handle, feet, up, false)
			if not stands and not physics_world.character_fits(handle, feet, up, true):
				continue
			var there := {"feet": feet, "up": up, "crouched": not stands}
			if not physics_world.raycast(chest, above, -1).get("hit", false):
				return there
			if found.is_empty():
				found = there
	if not found.is_empty():
		return found
	var bounds := _vehicle.bounds()
	var middle := _vehicle.frame() * bounds.get_center()
	return {"feet": middle + up * (bounds.size.length() * 0.5 + 0.1), "up": up, "crouched": false}


func _hold() -> void:
	physics_world.hold_character(player.character_handle(), _vehicle.bodies[_body], _place.origin, _place.basis.y, true)


# ------------------------------------------------------------------ every step

func _physics_process(delta: float) -> void:
	var handle := player.character_handle()
	if handle < 0:
		return
	if _vehicle != null and not is_seated():   # it is gone
		taken_away()
		physics_world.let_go_character(handle)
	if not _resume.is_empty():
		_try_resume(delta)
	if not is_seated():
		return
	if _who != Net.member:   # the world was opened to others, or is one's own again
		if _vehicle.occupant(_seat) == _who:
			_vehicle.set_occupant(_seat, Net.member)
			shared.tell_vehicle_seat(_vehicle.id, _seat, Net.member)
		_who = Net.member
	if _vehicle.occupant(_seat) != _who:   # somebody else was in it first
		hud.show_toast("That seat is taken", 2.0)
		leave()
		return
	if not physics_world.is_character_held(handle):   # put somewhere else
		taken_away()
		return
	_hold()
	if is_driving():
		_drive(delta, player.active and Game.state == Game.State.IN_GAME)


func _try_resume(delta: float) -> void:
	_resume.until -= delta
	var on := vehicles.get_vehicle(_resume.vehicle)
	if on == null or _resume.until < 0.0:
		_resume = {}
	elif on.is_made():
		var look := Vector2(player.yaw, player.pitch)
		var seat: int = _resume.seat
		_resume = {}
		if sit(on, seat):
			player.yaw = look.x
			player.pitch = look.y


## The keys to what the driver does (VehicleDrive).
func _drive(delta: float, controlled: bool) -> void:
	var machines := _vehicle.machines
	var ahead := float(InputActions.held(&"move_forward")) if controlled else 0.0
	var back := Input.get_action_strength(&"move_back") if controlled else 0.0
	var side := Input.get_axis(&"move_left", &"move_right") if controlled else 0.0
	var speed := machines.speed()
	var throttle := 0.0
	var brake := 0.0
	if machines.is_shifted():   # which way it goes is up to the gear it is told
		machines.reverse = false
		throttle = ahead
		brake = back if back > 0.05 else 1.0 if ahead < 0.05 and absf(speed) < HELD_BELOW else 0.0
	elif back > 0.05:
		if ahead > 0.05 or speed > STILL or int(machines.info.gears) == 0:   # (nothing can reverse it)
			brake = back
		else:
			machines.reverse = true
			throttle = back
	elif ahead > 0.05:
		if speed < -STILL:
			brake = ahead
		else:
			machines.reverse = false
			throttle = ahead
	elif absf(speed) < HELD_BELOW:
		brake = 1.0
	machines.throttle = _ease(machines.throttle, throttle, THROTTLE_RATES, delta)
	machines.brake = _ease(machines.brake, brake, BRAKE_RATES, delta)
	var outward := absf(side) > absf(machines.steering) or side * machines.steering < 0.0
	machines.steering = move_toward(machines.steering, side, (STEER_RATES.x if outward and side * machines.steering >= 0.0 else STEER_RATES.y) * delta)
	machines.handbrake = controlled and Input.is_action_pressed(&"handbrake")


static func _ease(now: float, to: float, rates: Vector2, delta: float) -> float:
	return move_toward(now, to, (rates.x if to > now else rates.y) * delta)


func _unhandled_input(event: InputEvent) -> void:
	if is_seated() and player.active and Game.state == Game.State.IN_GAME and not Game.is_transitioning() and InputActions.triggered(event, &"leave_seat"):
		get_viewport().set_input_as_handled()
		leave()
	elif is_driving() and player.active and Game.state == Game.State.IN_GAME and _vehicle.machines.takes_picked():
		if InputActions.triggered(event, &"shift_up"):
			_vehicle.machines.pick(1)
		elif InputActions.triggered(event, &"shift_down"):
			_vehicle.machines.pick(-1)


func _process(delta: float) -> void:
	_shown_in -= delta
	if _shown_in > 0.0 or not is_seated():
		return
	_shown_in = SHOWN_EVERY
	hud.show_drive(_vehicle.machines, is_driving())


# ------------------------------------------------------------------ the body and the camera

## The seat's frame in the scene, as it is drawn this frame.
func frame() -> Transform3D:
	return (_vehicle.frame_between(_body) * _place).orthonormalized()


## [vehicle, its body, where in that body's frame] they are held, for the others (SharedWorld).
func riding() -> Array:
	return [_vehicle, _body, _place.origin]


func pose(rig: CharacterRig) -> void:
	rig.seated = is_seated()
	if rig.seated:
		pose_in(rig, _vehicle, is_driving())


## How the body of anyone in a seat of `on` goes with its wheel and pedals.
static func pose_in(rig: CharacterRig, on: Vehicle, drives: bool) -> void:
	rig.seat_turn = on.machines.steering * VehicleDrive.WHEEL_TURN if drives else 0.0
	rig.seat_throttle = on.machines.throttle if drives else 0.0
	rig.seat_brake = on.machines.brake if drives else 0.0


## Third person: level, behind the vehicle as they look (from the way the seat faces), far enough
## away to see all of it, and in front of whatever else is there.
func camera_behind(yaw: float, pitch: float) -> Transform3D:
	var bounds := _vehicle.bounds()
	var middle := _vehicle.frame_between(0) * bounds.get_center()
	var level := Basis(physics_world.get_upright(middle))
	var ahead := level.inverse() * (frame().basis * Vector3.FORWARD)
	var heading := atan2(-ahead.x, -ahead.z) if Vector2(ahead.x, ahead.z).length() > 0.05 else 0.0
	var basis := level * Basis(Vector3.UP, heading + yaw) * Basis(Vector3.RIGHT, pitch)
	var from := middle + level.y * (bounds.size.y * 0.5 + 0.4)
	var far := maxf(Player.THIRD_PERSON_DISTANCE, bounds.size.length() * 0.5 + 3.0)
	var clear := _clear_along(from, basis.z, far + 0.3) - 0.3
	var at := from + basis.z * maxf(clear, 0.5)
	var above := physics_world.get_height_above_ground(at)
	if above < 0.3:
		at += level.y * (0.3 - above)
	var under := physics_world.get_water_level(at) + Player.WATER_CLEARANCE - physics_world.get_altitude(at)
	if under > 0.0 and physics_world.get_altitude(from) > physics_world.get_water_level(from):
		at += level.y * under
	return Transform3D(basis, at)


## How far it is clear from a point, but for the vehicle itself.
func _clear_along(from: Vector3, way: Vector3, most: float) -> float:
	var gone := 0.0
	for tries in 8:
		var hit := physics_world.raycast(from + way * gone, from + way * most, _vehicle.bodies[0])
		if not hit.get("hit", false):
			return most
		gone += float(hit.distance)
		if not _vehicle.bodies.has(hit.body_id):
			return gone
		gone += 0.1
		if gone >= most:
			return most
	return most
