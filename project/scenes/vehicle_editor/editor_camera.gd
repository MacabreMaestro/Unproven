class_name EditorCamera
extends RefCounted
## How the camera of the vehicle editor moves, in the vehicle's frame (metres): flying, looking,
## orbiting around a point, panning. VehicleEditor hands it the input and puts the stage's camera
## where this says.

const TURN := 0.0045         # radians per pixel
const LIMIT := 1.55          # radians up and down
const SLOW := 0.2            # flying slowly
const FOV := 60.0            # degrees
const PAST_EDGE := 10.0      # metres it can go past the building area

var design: VehicleDesign
var gesture := ""            # "look", "orbit", "pan" while a button is held
var turn := Vector2(-0.45, 2.53)   # up and down, around
var area_offset := Vector3.ZERO    # where the vehicle's cell 0 is in the area (metres), VehicleEditor

var _at := Vector3.ZERO      # where it is going
var _shown_at := Vector3.ZERO
var _reach := 3.0            # metres to what it orbits around
var _mouse_before := Vector2.ZERO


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
	if flying:
		var way := Vector3(Input.get_axis(&"editor_left", &"editor_right"), 0.0, Input.get_axis(&"editor_forward", &"editor_back"))
		var speed := clampf(design.bounds().size.length() * 0.6, 3.0, 25.0) * (SLOW if Input.is_action_pressed(&"editor_slow") else 1.0)
		_at += (_basis() * way + Vector3.UP * Input.get_axis(&"editor_down", &"editor_up")).limit_length() * delta * speed
	_at = (_at + area_offset).clamp(area_low(), area_high()) - area_offset
	_shown_at = _shown_at.lerp(_at, 1.0 - exp(-delta * 16.0))


## How far the camera may go, in the area's frame (VehicleDesign): its box, and a little past it.
static func area_low() -> Vector3:
	var side := VehicleDesign.AREA * VehicleDesign.GRID
	return Vector3(-side * 0.5, 0.0, -side) - Vector3.ONE * PAST_EDGE


static func area_high() -> Vector3:
	var side := VehicleDesign.AREA * VehicleDesign.GRID
	return Vector3(side * 0.5, side, 0.0) + Vector3.ONE * PAST_EDGE
