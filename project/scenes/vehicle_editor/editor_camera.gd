class_name EditorCamera
extends RefCounted
## How the camera of the vehicle editor moves, in the vehicle's frame (metres): flying, looking,
## orbiting around a point, panning. VehicleEditor hands it the input and puts the stage's camera
## where this says.
##
## The keys fly it along its own axes, or, in orbit mode (Settings "editor", "orbit"), W and S go
## closer to the point in the middle of the screen and further away, A and D go around it, Q and E
## over and under it; the middle mouse button then pans instead of orbiting.

const TURN := 0.0045         # radians per pixel
const LIMIT := 1.55          # radians up and down
const SLOW := 0.2            # flying slowly
const FOV := 60.0            # degrees
const PAST_EDGE := 10.0      # metres it can go past the building area
const ORBIT_SPEED := 1.6     # radians a second around the point, with the keys
const NEAR := 0.3            # metres: the closest it goes to the point with the keys

var design: VehicleDesign
var gesture := ""            # "look", "orbit", "pan" while a button is held
var turn := Vector2(-0.45, 2.53)   # up and down, around
var area_offset := Vector3.ZERO    # where the vehicle's cell 0 is in the area (metres), VehicleEditor

var _at := Vector3.ZERO      # where it is going
var _shown_at := Vector3.ZERO
var _reach := 3.0            # metres to what it orbits around
var _mouse_before := Vector2.ZERO
var _orbiting_keys := false  # orbit keys held last frame: the point stays where it was


## Orbit mode: the keys go around a point instead of flying.
static func orbit_mode() -> bool:
	return bool(Settings.get_value("editor", "orbit"))


## The gesture a mouse button that orbits ("orbit") or pans ("pan") means now: orbit mode swaps them.
static func gesture_for(kind: String) -> String:
	if orbit_mode() and kind == "orbit":
		return "pan"
	if orbit_mode() and kind == "pan":
		return "orbit"
	return kind


func get_transform() -> Transform3D:
	return Transform3D(_basis(), _shown_at)


func _basis() -> Basis:
	return Basis.from_euler(Vector3(turn.x, turn.y, 0.0))


## Looks at the whole vehicle.
func show_all() -> void:
	var box := design.bounds()
	_reach = clampf(box.size.length() * 0.95 + 1.0, 1.2, 160.0)
	turn = Vector2(deg_to_rad(-26.0), deg_to_rad(145.0))
	_at = box.get_center() + _basis().z * _reach
	_shown_at = _at


## Moves it without easing: the vehicle's frame moved.
func shift(by: Vector3) -> void:
	_at += by
	_shown_at += by


func begin(kind: String, viewport: Viewport) -> void:
	if gesture.is_empty() and DisplayServer.get_name() != "headless":
		_mouse_before = viewport.get_mouse_position()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED   # it can't run against the edge of the screen
	gesture = kind
	_at = _shown_at
	if kind != "look":   # around what is in the middle of the screen
		_find_reach()


## How far the point in the middle of the screen is: what is there, or the middle of the vehicle.
func _find_reach() -> void:
	var ahead := design.build.cast(_at, -_basis().z)
	if not ahead.is_empty():
		_reach = maxf(ahead.distance, 0.1)
	else:
		_reach = maxf((design.bounds().get_center() - _at).dot(-_basis().z), 0.5)


func end(viewport: Viewport) -> void:
	if gesture.is_empty():
		return
	gesture = ""
	if DisplayServer.get_name() != "headless" and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		viewport.warp_mouse(_mouse_before)


## The mouse moved by this many pixels of the screen.
func take_motion(moved: Vector2, screen_height: float) -> void:
	if gesture == "pan":
		var metres := 2.0 * _reach * tan(deg_to_rad(FOV * 0.5)) / maxf(screen_height, 1.0)
		_at += _basis() * Vector3(-moved.x, moved.y, 0.0) * metres
		_shown_at = _at
	elif gesture == "look" or gesture == "orbit":
		var point := _at - _basis().z * _reach
		turn = Vector2(clampf(turn.x - moved.y * TURN, -LIMIT, LIMIT), wrapf(turn.y - moved.x * TURN, -PI, PI))
		if gesture == "orbit":
			_at = point + _basis().z * _reach
			_shown_at = _at


## Quickly forward (1) or back (-1), further if what is ahead is far away.
func dash(way: float) -> void:
	var ahead := design.build.cast(_at, -_basis().z)
	var far: float = ahead.distance if not ahead.is_empty() else (design.bounds().get_center() - _at).length()
	_at -= _basis().z * way * clampf(far * 0.22, 0.25, 15.0)


## Every frame. `flying`: the keys count.
func step(delta: float, flying: bool) -> void:
	var way := Vector3.ZERO
	if flying:
		way = Vector3(Input.get_axis(&"editor_left", &"editor_right"), Input.get_axis(&"editor_down", &"editor_up"), Input.get_axis(&"editor_forward", &"editor_back"))
	var slow := SLOW if Input.is_action_pressed(&"editor_slow") else 1.0
	if orbit_mode():
		_orbit(way if gesture.is_empty() else Vector3.ZERO, delta * slow)
	elif way != Vector3.ZERO:   # along its own axes: forward is where it looks, up is the top of the screen
		var speed := clampf(design.bounds().size.length() * 0.6, 3.0, 25.0) * slow
		_at += (_basis() * way).limit_length() * delta * speed
	_at = (_at + area_offset).clamp(area_low(), area_high()) - area_offset
	_shown_at = _shown_at.lerp(_at, 1.0 - exp(-delta * 16.0))


## Orbit mode, the keys: x around the point, y over and under it, z further from it.
func _orbit(way: Vector3, delta: float) -> void:
	var held := way != Vector3.ZERO
	if held and not _orbiting_keys:
		_at = _shown_at
		_find_reach()
	_orbiting_keys = held
	if not held:
		return
	var point := _at - _basis().z * _reach
	turn = Vector2(clampf(turn.x - way.y * ORBIT_SPEED * delta, -LIMIT, LIMIT), wrapf(turn.y + way.x * ORBIT_SPEED * delta, -PI, PI))
	_reach = clampf(_reach * exp(way.z * 1.5 * delta), NEAR, 200.0)
	_at = point + _basis().z * _reach
	_shown_at = _at


## How far the camera may go, in the area's frame (VehicleDesign): its box, and a little past it.
static func area_low() -> Vector3:
	var side := VehicleDesign.AREA * VehicleDesign.GRID
	return Vector3(-side * 0.5, 0.0, -side) - Vector3.ONE * PAST_EDGE


static func area_high() -> Vector3:
	var side := VehicleDesign.AREA * VehicleDesign.GRID
	return Vector3(side * 0.5, side, 0.0) + Vector3.ONE * PAST_EDGE
