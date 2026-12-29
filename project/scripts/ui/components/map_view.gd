class_name MapView
extends Control
## Shows a world map as a globe or unrolled flat, with an optional start marker, brush outline, nations,
## zoom, and turning or panning (see InputActions, "map_editor"). Its rivers, lakes and volcanoes
## appear a moment after the map, the smaller ones as you zoom in (MapDetails). Places are directions from the
## middle of the planet: unit vectors, see UnpWorldMap.direction_at().

signal pressed(at: Vector3)
signal dragged(at: Vector3)
signal released
signal hovered(at: Vector3)
signal unhovered
## With world_controls: the menu was asked for at this local position.
signal menu_requested(local: Vector2)
## "map_drag" pressed and let go again without moving the map: a click there.
signal clicked(local: Vector2)
## The rivers, lakes and volcanoes on show are now those of the map as it is.
signal details_shown

const DETAILS_AT_ONCE := 90.0     # about as many rivers, and as many lakes, show at zoom 1
const DETAILS_WAIT := 0.35        # seconds without a change before looking for them
const GLOBE_RADIUS := 0.43        # of the shorter side, at zoom 1
const AXIS := 1.09                # the axis reaches this many radii from the middle, as in the shader
const SPIN := 0.06                # radians per second
const CLICK_MOVE := 5.0           # pixels the mouse may move between press and release of a click
const REST := 4.0                 # seconds the globe stands still after the last input

## Off: a plain picture that ignores the mouse.
var interactive := false:
	set(value):
		interactive = value
		mouse_filter = Control.MOUSE_FILTER_STOP if value else Control.MOUSE_FILTER_IGNORE
## The globe turns slowly by itself, except while it is being used.
var spinning := false:
	set(value):
		spinning = value
## Shows the line the world turns around, with its poles.
var show_axis := false:
	set(value):
		show_axis = value
		_refresh()
var flat := false:
	set(value):
		flat = value
		_clamp_view()
		_details.queue_redraw()
		_refresh()
## Radius of the brush outline in radians; 0 hides it.
var brush_radius := 0.0:
	set(value):
		brush_radius = value
		_refresh()
## How far one can zoom in.
var max_zoom := 16.0
## The map while playing: "map_drag" (left button) moves it and "map_menu" (right button) asks
## for the menu, instead of the editor's painting and "map_pan".
var world_controls := false
## Hold back while the map is being worked on.
var busy := false
## Shows who owns the land, over the map (see show_map()).
var politics_shown := false:
	set(value):
		politics_shown = value
		_refresh()
## Dark, with a turning square, while a map is being made: over the old one, or instead of one.
var loading := false:
	set(value):
		loading = value
		_refresh()
## Where the start marker is (Vector3); null hides it.
var marker: Variant = null:
	set(value):
		marker = value
		_refresh()

var _map: UnpWorldMap
var _texture: ImageTexture
var _details: Control              # draws the mesh of MapDetails
var _details_material: ShaderMaterial
var _details_count := 1.0          # rivers or lakes, whichever are more
var _details_key := []             # the map and revision on show
var _unchanged := 0.0              # seconds since the map changed
var _zoom := 1.0
var _centre := Vector2(0.0, 0.3)   # longitude, latitude in the middle of the view, in radians
var _mouse: Variant = null         # local position while over the map
var _pressing := false
var _turning := false
var _click_moved := 0.0            # pixels moved since "map_drag" was pressed
var _picture: ColorRect
var _material: ShaderMaterial
var _marks: ColorRect              # brush and start marker, over everything
var _drawn_scale := 0.0
var _rest := 0.0                   # seconds until the globe turns again
var _poles: Array[Label] = []
var _politics: ImageTexture
var _politics_revision := -1
var _shade: ColorRect              # while loading
var _spinner: LoadingSquare


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	_material = ShaderMaterial.new()
	_material.shader = preload("res://assets/shaders/map_view.gdshader")
	_picture = ColorRect.new()
	_picture.material = _material
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picture.visible = false
	add_child(_picture)
	_details_material = ShaderMaterial.new()
	_details_material.shader = preload("res://assets/shaders/map_details.gdshader")
	_details = Control.new()
	_details.material = _details_material
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.set_anchors_preset(Control.PRESET_FULL_RECT)
	_details.draw.connect(_draw_details)
	add_child(_details)
	_marks = ColorRect.new()
	_marks.material = ShaderMaterial.new()
	(_marks.material as ShaderMaterial).shader = preload("res://assets/shaders/map_marks.gdshader")
	_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marks.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_marks)
	for pole: String in ["N", "S"]:
		var label := Label.new()
		label.text = pole
		label.theme_type_variation = &"Caption"
		label.visible = false
		add_child(label)
		_poles.append(label)
	_shade = ColorRect.new()
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shade.visible = false
	add_child(_shade)
	_spinner = LoadingSquare.new()
	_spinner.set_anchors_preset(Control.PRESET_CENTER)
	_spinner.visible = false
	add_child(_spinner)
	mouse_exited.connect(func() -> void:
		_mouse = null
		_refresh()
		unhovered.emit())
	resized.connect(_refresh)


func _process(delta: float) -> void:
	_unchanged += delta
	if _map and not busy and _unchanged > DETAILS_WAIT and is_visible_in_tree() and _details_key != _key():
		if MapDetails.is_ready(_map) or MapDetails.update(_map):
			_use_details()
	if not spinning:
		return
	_rest = REST if interactive and _rest > 0.0 and Input.get_mouse_button_mask() != 0 else maxf(0.0, _rest - delta)
	if is_visible_in_tree() and not flat and _rest <= 0.0:
		_centre.x = wrapf(_centre.x + SPIN * delta, -PI, PI)
		_refresh()


func show_map(map: UnpWorldMap) -> void:
	if map == null or not map.is_generated():
		_texture = null
		_map = null
	else:
		if map != _map:   # another map: the old rivers are wrong
			_map = map
			_details_key = []
		_unchanged = 0.0
		var image := map.get_picture()
		if _texture:
			_texture.update(image)
		else:
			_texture = ImageTexture.create_from_image(image)
			_material.set_shader_parameter(&"map", _texture)
		if _details_key.is_empty() and MapDetails.is_ready(map):
			_use_details()
	_politics_revision = -1
	_details.queue_redraw()
	_refresh()


## The nations as they are now (after painting them), if they are on show.
func update_politics() -> void:
	_politics_revision = -1
	_refresh()


func _use_politics() -> void:
	if not politics_shown or _map == null or _politics_revision == _map.get_revision():
		return
	_politics_revision = _map.get_revision()
	var image := _map.get_politics_picture()
	if image == null:
		return
	if _politics and _politics.get_size() == Vector2(image.get_size()):
		_politics.update(image)
	else:
		_politics = ImageTexture.create_from_image(image)
		_material.set_shader_parameter(&"politics", _politics)


func _key() -> Array:
	return [_map.get_instance_id(), _map.get_revision()]


## Shows what MapDetails knows now. While painting, that may be a little behind.
func _use_details() -> void:
	var ready := MapDetails.is_ready(_map)
	if not ready and not MapDetails.is_for(_map):
		return
	_details_count = maxf(1.0, MapDetails.count())
	_details_key = _key() if ready else [_map.get_instance_id()]
	_details.queue_redraw()
	_refresh()
	if ready:
		details_shown.emit()


func _draw_details() -> void:
	var mesh := MapDetails.mesh()
	if mesh == null or _details_key.is_empty() or _texture == null:
		return
	RenderingServer.canvas_item_set_custom_rect(_details.get_canvas_item(), true, Rect2(Vector2.ZERO, size))
	# The flat map goes on at both sides.
	for side: int in ([-1, 0, 1] if flat else [0]):
		_details.draw_mesh(mesh, null, Transform2D(0.0, Vector2(side * TAU * _scale(), 0.0)))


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


## The other way round: where a place is in this control, or null if it is behind the globe
## (unless `even_behind`).
func to_local(place: Vector3, even_behind := false) -> Variant:
	if flat:
		var longitude := wrapf(atan2(-place.z, place.x) - _centre.x, -PI, PI)
		return size * 0.5 + Vector2(longitude, _centre.y - asin(clampf(place.y, -1.0, 1.0))) * _scale()
	var seen := _turn().inverse() * place
	return size * 0.5 + Vector2(seen.x, -seen.y) * _scale() if seen.z > 0.0 or even_behind else null


func _gui_input(event: InputEvent) -> void:
	if not interactive or _texture == null:
		return
	if event is InputEventMouseButton:
		_rest = REST
		_use_controls(event, event.position)
		accept_event()
	elif event is InputEventMouseMotion:
		if _turning:
			_click_moved += event.relative.length()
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
	if world_controls:
		if InputActions.triggered(event, &"map_menu") and inside:
			menu_requested.emit(at)
		elif InputActions.triggered(event, &"map_drag") and inside:
			_turning = true
			_click_moved = 0.0
		elif event.is_action_released(&"map_drag") and _turning:
			_turning = false
			if _click_moved < CLICK_MOVE and inside:
				clicked.emit(at)
		elif InputActions.triggered(event, &"map_zoom_in") and inside:
			_zoom_at(at, 1.25)
		elif InputActions.triggered(event, &"map_zoom_out") and inside:
			_zoom_at(at, 0.8)
		else:
			return false
		_rest = REST
		return true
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
	_rest = REST
	return true


## The place under the cursor stays there (roughly, on the globe).
func _zoom_at(local: Vector2, factor: float) -> void:
	var p := local - size * 0.5
	var before := _scale()
	_zoom = clampf(_zoom * factor, 1.0, max_zoom)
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
	_shade.visible = loading
	_spinner.visible = loading
	_shade.color = UI.palette.background.darkened(0.35) if _texture == null else Color(0.0, 0.0, 0.0, 0.55)
	_spinner.position = (size - _spinner.size) * 0.5
	_picture.visible = _texture != null
	_details.visible = _texture != null
	_marks.visible = _texture != null
	if _texture == null:
		return
	var marks: ShaderMaterial = _marks.material
	for material: ShaderMaterial in [_material, _details_material, marks]:
		material.set_shader_parameter(&"flat_view", flat)
		material.set_shader_parameter(&"view_size", size)
		material.set_shader_parameter(&"scale", _scale())
		material.set_shader_parameter(&"centre", _centre)
		material.set_shader_parameter(&"turn", _turn())
	_details_material.set_shader_parameter(&"shown", clampf(DETAILS_AT_ONCE / _details_count * _zoom * _zoom, 0.0, 1.0))
	if flat and _drawn_scale != _scale():
		_drawn_scale = _scale()
		_details.queue_redraw()
	var brush: Variant = to_place(_mouse) if _mouse != null and brush_radius > 0.0 else null
	marks.set_shader_parameter(&"brush", Vector4(brush.x, brush.y, brush.z, brush_radius) if brush is Vector3 else Vector4.ZERO)
	marks.set_shader_parameter(&"marker", Vector4(marker.x, marker.y, marker.z, 1.0) if marker is Vector3 else Vector4.ZERO)
	_material.set_shader_parameter(&"axis", show_axis)
	_use_politics()
	_material.set_shader_parameter(&"politics_shown", politics_shown and _politics != null)
	for i in 2:   # just beyond the ends of the axis
		var pole := _turn().inverse() * (Vector3.UP if i == 0 else Vector3.DOWN)
		var label := _poles[i]
		label.visible = show_axis and not flat and (pole.z > 0.0 or Vector2(pole.x, pole.y).length() * AXIS > 1.0)
		label.position = size * 0.5 + Vector2(pole.x, -pole.y) * _scale() * (AXIS + 0.05) - label.get_minimum_size() * 0.5
	marks.set_shader_parameter(&"marker_color", UI.palette.highlight)
	_material.set_shader_parameter(&"space_color", UI.palette.background.darkened(0.35))


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and is_node_ready():
		_clamp_view()
