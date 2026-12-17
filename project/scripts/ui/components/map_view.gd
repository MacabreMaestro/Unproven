class_name MapView
extends Control
## Shows a world map as a globe or unrolled flat, with an optional start marker, brush outline,
## zoom, and turning or panning (see InputActions, "map_editor"). Places are directions from the
## middle of the planet: unit vectors, see UnpWorldMap.direction_at().

signal pressed(at: Vector3)
signal dragged(at: Vector3)
signal released
signal hovered(at: Vector3)
signal unhovered

const MAX_ZOOM := 16.0
const PICTURE_WIDTH := 2048
const GLOBE_RADIUS := 0.47        # of the shorter side, at zoom 1
const SPIN := 0.06                # radians per second

## Off: a plain picture that ignores the mouse.
var interactive := false:
	set(value):
		interactive = value
		mouse_filter = Control.MOUSE_FILTER_STOP if value else Control.MOUSE_FILTER_IGNORE
## The globe turns slowly by itself.
var spinning := false:
	set(value):
		spinning = value
		set_process(value)
var flat := false:
	set(value):
		flat = value
		_clamp_view()
		_refresh()
## Radius of the brush outline in radians; 0 hides it.
var brush_radius := 0.0:
	set(value):
		brush_radius = value
		_refresh()
## Where the start marker is (Vector3); null hides it.
var marker: Variant = null:
	set(value):
		marker = value
		_refresh()

var _texture: ImageTexture
var _zoom := 1.0
var _centre := Vector2(0.0, 0.3)   # longitude, latitude in the middle of the view, in radians
var _mouse: Variant = null         # local position while over the map
var _pressing := false
var _turning := false
var _picture: ColorRect
var _material: ShaderMaterial


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	set_process(false)
	_material = ShaderMaterial.new()
	_material.shader = preload("res://assets/shaders/map_view.gdshader")
	_picture = ColorRect.new()
	_picture.material = _material
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picture.visible = false
	add_child(_picture)
	mouse_exited.connect(func() -> void:
		_mouse = null
		_refresh()
		unhovered.emit())
	resized.connect(_refresh)


func _process(delta: float) -> void:
	if is_visible_in_tree() and not flat:
		_centre.x = wrapf(_centre.x + SPIN * delta, -PI, PI)
		_refresh()


func show_map(map: UnpWorldMap) -> void:
	if map == null or not map.is_generated():
		_texture = null
	else:
		var image := map.to_image(PICTURE_WIDTH)
		image.generate_mipmaps()
		if _texture:
			_texture.update(image)
		else:
			_texture = ImageTexture.create_from_image(image)
			_material.set_shader_parameter(&"map", _texture)
	_refresh()


func has_map() -> bool:
	return _texture != null


func reset_view() -> void:
	_zoom = 1.0
	_centre = Vector2(0.0, 0.3)
	_clamp_view()
	_refresh()


## Turns a place to the middle.
func look_at_place(at: Vector3) -> void:
	_centre = Vector2(atan2(-at.z, at.x), asin(clampf(at.y, -1.0, 1.0)))
	_clamp_view()
	_refresh()


## Pixels per radian in the middle of the view.
func _scale() -> float:
	if flat:
		return maxf(1.0, minf(size.x / TAU, size.y / PI)) * _zoom
	return maxf(1.0, minf(size.x, size.y) * GLOBE_RADIUS) * _zoom


## From the globe as seen (x right, y up, z toward the viewer) to directions on the map.
func _turn() -> Basis:
	var forward := Vector3(cos(_centre.y) * cos(_centre.x), sin(_centre.y), -cos(_centre.y) * sin(_centre.x))
	var east := Vector3(-sin(_centre.x), 0.0, -cos(_centre.x))
	return Basis(east, forward.cross(east), forward)


## The place at a local position, or null beside the map. With `clamped`, the nearest there is.
func to_place(local: Vector2, clamped := false) -> Variant:
	var p := (local - size * 0.5) / _scale()
	if flat:
		var latitude := _centre.y - p.y
		if absf(latitude) > PI * 0.5 and not clamped:
			return null
		latitude = clampf(latitude, -PI * 0.5, PI * 0.5)
		var longitude := _centre.x + p.x
		return Vector3(cos(latitude) * cos(longitude), sin(latitude), -cos(latitude) * sin(longitude))
	if p.length() > 1.0:
		if not clamped:
			return null
		p = p.normalized()
	return _turn() * Vector3(p.x, -p.y, sqrt(maxf(0.0, 1.0 - p.length_squared())))


func _gui_input(event: InputEvent) -> void:
	if not interactive or _texture == null:
		return
	if event is InputEventMouseButton:
		_use_controls(event, event.position)
		accept_event()
	elif event is InputEventMouseMotion:
		if _turning:
			var moved: Vector2 = event.relative / _scale()
			_centre.x = wrapf(_centre.x - moved.x / (1.0 if flat else maxf(cos(_centre.y), 0.25)), -PI, PI)
			_centre.y += moved.y
			_clamp_view()
		var place: Variant = to_place(event.position)
		_mouse = event.position if place != null else null
		if _pressing:
			dragged.emit(to_place(event.position, true))
		if place != null:
			hovered.emit(place)
		else:
			unhovered.emit()
		_refresh()
		accept_event()


## Keys work too, at the mouse position.
func _unhandled_key_input(event: InputEvent) -> void:
	if interactive and _texture != null and is_visible_in_tree():
		if _use_controls(event, _mouse if _mouse != null else Vector2(-1, -1)):
			get_viewport().set_input_as_handled()


func _use_controls(event: InputEvent, at: Vector2) -> bool:
	var inside := Rect2(Vector2.ZERO, size).has_point(at)
	var place: Variant = to_place(at) if inside else null
	if InputActions.triggered(event, &"map_paint") and place != null:
		_pressing = true
		pressed.emit(place)
	elif event.is_action_released(&"map_paint") and _pressing:
		_pressing = false
		released.emit()
	elif InputActions.triggered(event, &"map_pan") and inside:
		_turning = true
	elif event.is_action_released(&"map_pan") and _turning:
		_turning = false
	elif InputActions.triggered(event, &"map_zoom_in") and inside:
		_zoom_at(at, 1.25)
	elif InputActions.triggered(event, &"map_zoom_out") and inside:
		_zoom_at(at, 0.8)
	else:
		return false
	return true


## The place under the cursor stays there (roughly, on the globe).
func _zoom_at(local: Vector2, factor: float) -> void:
	var p := local - size * 0.5
	var before := _scale()
	_zoom = clampf(_zoom * factor, 1.0, MAX_ZOOM)
	if flat or p.length() < before:
		var moved := p / before - p / _scale()
		_centre.x = wrapf(_centre.x + moved.x / (1.0 if flat else maxf(cos(_centre.y), 0.25)), -PI, PI)
		_centre.y -= moved.y
	_clamp_view()
	_refresh()


func _clamp_view() -> void:
	var most := PI * 0.5
	if flat:   # never past the poles, if the map is higher than the view
		most = maxf(0.0, most - size.y * 0.5 / _scale())
	_centre.y = clampf(_centre.y, -most, most)


func _refresh() -> void:
	_picture.visible = _texture != null
	if _texture == null:
		return
	_material.set_shader_parameter(&"flat_view", flat)
	_material.set_shader_parameter(&"view_size", size)
	_material.set_shader_parameter(&"scale", _scale())
	_material.set_shader_parameter(&"centre", _centre)
	_material.set_shader_parameter(&"turn", _turn())
	var brush: Variant = to_place(_mouse) if _mouse != null and brush_radius > 0.0 else null
	_material.set_shader_parameter(&"brush", Vector4(brush.x, brush.y, brush.z, brush_radius) if brush is Vector3 else Vector4.ZERO)
	_material.set_shader_parameter(&"marker", Vector4(marker.x, marker.y, marker.z, 1.0) if marker is Vector3 else Vector4.ZERO)
	_material.set_shader_parameter(&"marker_color", UI.palette.highlight)
	_material.set_shader_parameter(&"space_color", UI.palette.background.darkened(0.35))


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and is_node_ready():
		_clamp_view()
