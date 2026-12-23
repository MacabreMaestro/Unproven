class_name MapMarker
extends Control
## One sign on a map (MapMarkers): a place on the planet, a name and coordinates for the tooltip,
## and a look. The kinds below cover players (Arrow), fixed things such as vehicle editors (Pin) and
## waypoints (Drop); a new kind is a new subclass that draws itself and says where its point is.
##
##   marker.where  = func() -> Variant: returns the direction on the planet (Vector3), or null
##   marker.coords = func() -> String:  the coordinates shown when it is hovered
##
## The marker's own position is set by MapMarkers so that `tip_offset()` lands on the place.

## What sort of thing it marks (for menus and lookups): &"player", &"editor_station", &"waypoint", ...
var kind: StringName
## Shown above the coordinates when hovered: "You", "Vehicle editor", "Waypoint 2".
var title := ""
## Whatever the owner needs to find what it marks again (a waypoint's index, a member id).
var data: Variant = null
## Higher ones are drawn above and win when several are under the mouse.
var priority := 0
var where: Callable
var coords: Callable
## How far from its point (pixels) the mouse still counts as over it.
var hit_radius := 14.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE   # MapMarkers does the hovering for all of them


## Where its point is within the marker (local pixels): the tip of a pin or drop, an arrow's middle.
func tip_offset() -> Vector2:
	return size * 0.5


## Where the mouse is "over" it, relative to the point (a drop's round head stands above its tip).
func hit_centre() -> Vector2:
	return Vector2.ZERO


func coords_text() -> String:
	return coords.call() if coords.is_valid() else ""


# ------------------------------------------------------------------ kinds

## A player: an arrow pointing where they look. Set `heading` (radians on screen, 0 = up) each frame.
class Arrow extends MapMarker:
	const LENGTH := 11.0
	const GOLD := Color(1.0, 0.8, 0.25)
	var color := Color.WHITE
	var own := false   # a golden rim
	var heading := 0.0:
		set(value):
			if not is_equal_approx(value, heading):
				heading = value
				queue_redraw()

	func _init() -> void:
		super()
		custom_minimum_size = Vector2.ONE * LENGTH * 2.6
		size = custom_minimum_size
		hit_radius = 16.0

	func _draw() -> void:
		var at := size * 0.5
		var way := Vector2.UP.rotated(heading)
		var side := way.orthogonal()
		var corners := PackedVector2Array([at + way * LENGTH, at - way * LENGTH * 0.8 + side * LENGTH * 0.75,
			at - way * LENGTH * 0.35, at - way * LENGTH * 0.8 - side * LENGTH * 0.75])
		var rim := corners.duplicate()
		rim.append(corners[0])
		draw_polyline(rim, Color(0, 0, 0, 0.6), 5.0 if own else 3.5, true)
		draw_colored_polygon(corners, color)
		draw_polyline(rim, GOLD if own else color.darkened(0.25), 1.6, true)   # a smooth edge


## A fixed thing: a rounded square on a short stem, so that an arrow on the same place doesn't hide it.
class Pin extends MapMarker:
	const STEM := 20.0
	const HALF := 7.0
	var color := Color.WHITE
	var _box := StyleBoxFlat.new()

	func _init() -> void:
		super()
		custom_minimum_size = Vector2(HALF * 2.0 + 6.0, STEM + HALF * 2.0 + 4.0)
		size = custom_minimum_size
		_box.set_corner_radius_all(4)
		_box.border_color = Color(0, 0, 0, 0.55)
		_box.set_border_width_all(1)
		_box.anti_aliasing = true
		_box.shadow_color = Color(0, 0, 0, 0.35)
		_box.shadow_size = 3

	func tip_offset() -> Vector2:
		return Vector2(size.x * 0.5, size.y - 1.0)

	func hit_centre() -> Vector2:
		return Vector2(0.0, -STEM)

	func _draw() -> void:
		var foot := tip_offset()
		var head := foot - Vector2(0.0, STEM)
		draw_line(foot, head, Color(0, 0, 0, 0.55), 3.5, true)
		draw_line(foot, head, color.lightened(0.2), 1.5, true)
		_box.bg_color = color
		draw_style_box(_box, Rect2(head - Vector2.ONE * HALF, Vector2.ONE * HALF * 2.0))
		draw_line(head + Vector2(-3.0, 0.0), head + Vector2(3.0, 0.0), Color.WHITE, 1.5, true)
		draw_line(head + Vector2(0.0, -3.0), head + Vector2(0.0, 3.0), Color.WHITE, 1.5, true)


## A vehicle: a rounded badge with a small car on it; the bodies apart from the main one are smaller.
class Machine extends MapMarker:
	const HALF := 8.0
	var color := Color.WHITE
	var small := false:
		set(value):
			small = value
			queue_redraw()
	var _box := StyleBoxFlat.new()

	func _init() -> void:
		super()
		custom_minimum_size = Vector2.ONE * (HALF * 2.0 + 8.0)
		size = custom_minimum_size
		hit_radius = 11.0
		_box.set_corner_radius_all(5)
		_box.border_color = Color(0, 0, 0, 0.55)
		_box.set_border_width_all(1)
		_box.anti_aliasing = true
		_box.shadow_color = Color(0, 0, 0, 0.35)
		_box.shadow_size = 3

	func _draw() -> void:
		var at := size * 0.5
		var half := HALF * (0.7 if small else 1.0)
		_box.bg_color = color
		draw_style_box(_box, Rect2(at - Vector2.ONE * half, Vector2.ONE * half * 2.0))
		var unit := half / HALF
		var ink := Color(0.08, 0.08, 0.1)
		# A car from the side: its body, a cab on top, two wheels.
		draw_rect(Rect2(at + Vector2(-5.0, -1.0) * unit, Vector2(10.0, 3.5) * unit), ink)
		draw_rect(Rect2(at + Vector2(-2.5, -4.0) * unit, Vector2(5.0, 3.2) * unit), ink)
		for x: float in [-3.0, 3.0]:
			draw_circle(at + Vector2(x, 3.0) * unit, 1.7 * unit, ink, true, -1.0, true)


## A waypoint: a numbered teardrop, tip down. Built from a rotated rounded box (smooth edges and a
## soft shadow from the theme's style system) and a label in the game's font. Also used in the world
## (Waypoints), with `caption` (the distance) above it.
class Drop extends MapMarker:
	const SIDE := 17.0   # the square the drop is made of, before it is turned
	var _body := Panel.new()
	var _number := Label.new()
	var _caption := Label.new()
	var number := 1:
		set(value):
			number = value
			_number.text = str(value)
	var caption := "":
		set(value):
			caption = value
			_caption.text = value
			_caption.visible = not value.is_empty()
			_place_caption.call_deferred()   # once its text has been measured
	var color := Color(1.0, 0.78, 0.33):
		set(value):
			color = value
			_restyle()

	func _init() -> void:
		super()
		var reach := SIDE * sqrt(2.0)   # from the head's top to the tip
		custom_minimum_size = Vector2(reach + 4.0, reach + 4.0)
		size = custom_minimum_size
		_body.size = Vector2.ONE * SIDE
		_body.pivot_offset = _body.size * 0.5
		_body.rotation = PI * 0.25   # the sharp corner (bottom right) points down
		_body.position = Vector2(size.x * 0.5, reach * 0.5 + 2.0) - _body.size * 0.5
		_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_body)
		_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_number.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_number.add_theme_font_size_override(&"font_size", 13)
		_number.add_theme_color_override(&"font_color", Color(0.06, 0.06, 0.08))
		add_child(_number)
		_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_caption.add_theme_font_size_override(&"font_size", 14)
		_caption.add_theme_color_override(&"font_color", Color.WHITE)
		_caption.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.75))
		_caption.add_theme_constant_override(&"shadow_offset_x", 1)
		_caption.add_theme_constant_override(&"shadow_offset_y", 1)
		_caption.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_caption.visible = false
		add_child(_caption)
		number = 1
		_restyle()
		var box := Vector2.ONE * (SIDE + 10.0)   # roomier than the text: centring does the rest
		_number.custom_minimum_size = box
		_number.size = box
		_number.position = _body.position + _body.size * 0.5 - box * 0.5 + Vector2(0.0, -0.5)

	func _ready() -> void:
		_number.add_theme_font_override(&"font", get_theme_font(&"font", &"Button"))   # the bold one
		_caption.add_theme_font_override(&"font", get_theme_font(&"font", &"Button"))

	func _restyle() -> void:
		var box := StyleBoxFlat.new()
		box.bg_color = color
		box.corner_radius_top_left = int(SIDE * 0.5)
		box.corner_radius_top_right = int(SIDE * 0.5)
		box.corner_radius_bottom_left = int(SIDE * 0.5)
		box.corner_radius_bottom_right = 1
		box.border_color = Color(0, 0, 0, 0.5)
		box.set_border_width_all(1)
		box.anti_aliasing = true
		box.shadow_color = Color(0, 0, 0, 0.3)
		box.shadow_size = 3
		_body.add_theme_stylebox_override(&"panel", box)

	func tip_offset() -> Vector2:
		return Vector2(size.x * 0.5, SIDE * sqrt(2.0) + 2.0)

	func hit_centre() -> Vector2:
		return Vector2(0.0, -SIDE * 0.75)

	## Centred above the head.
	func _place_caption() -> void:
		if not is_instance_valid(_caption):
			return
		_caption.reset_size()
		_caption.position = Vector2(size.x * 0.5 - _caption.size.x * 0.5, -_caption.size.y + 2.0)
