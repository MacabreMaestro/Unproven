class_name MapView
extends Control
## Shows a world map, as large as fits (always square), with an optional start marker, brush
## outline, wheel zoom and panning (middle or right mouse button). Positions in signals are map
## pixels.

signal pressed(pixel: Vector2)
signal dragged(pixel: Vector2)
signal released
signal hovered(pixel: Vector2)
signal unhovered

const MAX_ZOOM := 8.0

## Off: a plain picture that ignores the mouse.
var interactive := false:
	set(value):
		interactive = value
		mouse_filter = Control.MOUSE_FILTER_STOP if value else Control.MOUSE_FILTER_IGNORE
## Radius of the brush outline in map pixels; 0 hides it.
var brush_radius := 0.0:
	set(value):
		brush_radius = value
		queue_redraw()
## Start marker in map widths from the centre; null hides it.
var marker: Variant = null:
	set(value):
		marker = value
		queue_redraw()

var _texture: ImageTexture
var _zoom := 1.0
var _center := Vector2(0.5, 0.5)   # of the visible part, 0..1
var _mouse: Variant = null
var _pressing := false
var _panning := false


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	mouse_exited.connect(func() -> void:
		_mouse = null
		queue_redraw()
		unhovered.emit())
	resized.connect(queue_redraw)


func show_map(map: UnpWorldMap) -> void:
	if map == null or not map.is_generated():
		_texture = null
	else:
		var image := map.to_image()
		if _texture and Vector2i(_texture.get_size()) == image.get_size():
			_texture.update(image)
		else:
			_texture = ImageTexture.create_from_image(image)
	queue_redraw()


func has_map() -> bool:
	return _texture != null


func reset_view() -> void:
	_zoom = 1.0
	_center = Vector2(0.5, 0.5)
	queue_redraw()


## The square the map is drawn in.
func map_rect() -> Rect2:
	var side := minf(size.x, size.y)
	return Rect2((size - Vector2.ONE * side) * 0.5, Vector2.ONE * side)


func to_pixel(local: Vector2) -> Vector2:
	var rect := map_rect()
	var uv := (local - rect.get_center()) / (rect.size.x * _zoom) + _center
	return uv * _resolution() - Vector2(0.5, 0.5)


func _to_local(uv: Vector2) -> Vector2:
	var rect := map_rect()
	return rect.get_center() + (uv - _center) * rect.size.x * _zoom


func _resolution() -> float:
	return float(_texture.get_width()) if _texture else 1.0


func _gui_input(event: InputEvent) -> void:
	if not interactive or _texture == null:
		return
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if event.pressed and map_rect().has_point(event.position):
					_pressing = true
					pressed.emit(to_pixel(event.position))
				elif not event.pressed and _pressing:
					_pressing = false
					released.emit()
			MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT:
				_panning = event.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					_zoom_at(event.position, 1.25)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_zoom_at(event.position, 0.8)
		accept_event()
	elif event is InputEventMouseMotion:
		if _panning:
			_center -= event.relative / (map_rect().size.x * _zoom)
			_clamp_view()
		_mouse = event.position if map_rect().has_point(event.position) else null
		if _pressing:
			dragged.emit(to_pixel(event.position))
		if _mouse != null:
			hovered.emit(to_pixel(event.position))
		else:
			unhovered.emit()
		queue_redraw()
		accept_event()


func _zoom_at(local: Vector2, factor: float) -> void:
	var rect := map_rect()
	var offset := (local - rect.get_center()) / rect.size.x
	var fixed := offset / _zoom + _center   # this map point stays under the cursor
	_zoom = clampf(_zoom * factor, 1.0, MAX_ZOOM)
	_center = fixed - offset / _zoom
	_clamp_view()
	queue_redraw()


func _clamp_view() -> void:
	var half := 0.5 / _zoom
	_center = _center.clamp(Vector2(half, half), Vector2(1.0 - half, 1.0 - half))


func _draw() -> void:
	var rect := map_rect()
	if _texture == null:
		draw_rect(rect, UI.palette.surface_strong)
		return
	var res := _resolution()
	var visible_part := Rect2((_center - Vector2.ONE * 0.5 / _zoom) * res, Vector2.ONE * res / _zoom)
	draw_texture_rect_region(_texture, rect, visible_part)
	if marker is Vector2:
		var at := _to_local(marker + Vector2(0.5, 0.5))
		if rect.grow(-6.0).has_point(at):
			draw_circle(at, 9.0, Color.BLACK)
			draw_circle(at, 7.0, UI.palette.highlight)
	if brush_radius > 0.0 and _mouse != null:
		var radius := brush_radius / res * rect.size.x * _zoom
		draw_arc(_mouse, radius, 0.0, TAU, 64, Color(0, 0, 0, 0.7), 4.0, true)
		draw_arc(_mouse, radius, 0.0, TAU, 64, Color.WHITE, 1.6, true)
