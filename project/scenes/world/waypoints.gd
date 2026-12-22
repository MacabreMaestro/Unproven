class_name Waypoints
extends Control
## The player's waypoints: places they marked on the map (WorldMapScreen, right-click), numbered
## in the order they were placed; removing one renumbers those after it. In the world each shows
## as a small numbered teardrop standing on its place, with the distance to it above. One that is
## off the screen waits at its edge; one beyond the horizon stays on it until you come nearer.
## Waypoint 1 is shown clearly and the others faintly, unless you look straight at one: then that
## one is clear and the rest faint. Settings interface.show_waypoints hides them in the world (the
## map always shows them).
##
## Multiplayer: each player's own. They are kept in that player's save and never sent.

signal changed

const MOST := 20
const DROP := 9.0              # pixels: radius of the round head
const MARGIN := 28.0           # pixels from the screen's edge
const LOOKED_AT := 0.05        # radians off the middle of the view: that one is in focus
const FAINT := 0.38
const ABOVE := 2.0             # metres over the ground the tip stands
const STACKED := 42.0          # pixels between marks that would cover each other
const PLANET_RADIUS := 40.0e6 / TAU   # as WorldView

var physics_world: UnpPhysicsWorld
var surface: UnpWorldSurface
var view: WorldView

var _places: Array[PackedFloat64Array] = []   # world metres: x, height of the ground or water, z
var _shown := true


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shown = bool(Settings.get_value("interface", "show_waypoints"))
	Settings.changed.connect(func(section: String, key: String, value: Variant) -> void:
		if section == "interface" and key == "show_waypoints":
			_shown = bool(value)
			queue_redraw())


func count() -> int:
	return _places.size()


## World metres: x, height, z.
func place_of(index: int) -> PackedFloat64Array:
	return _places[index]


## A new one at the end, on the ground (or the water) at x, z (world metres). False if there are
## already as many as there can be.
func add(x: float, z: float) -> bool:
	if _places.size() >= MOST:
		return false
	var height := maxf(surface.get_height(x, z), 0.0) if surface else 0.0
	_places.append(PackedFloat64Array([x, height, z]))
	changed.emit()
	return true


func remove(index: int) -> void:
	if index >= 0 and index < _places.size():
		_places.remove_at(index)
		changed.emit()


func clear() -> void:
	if not _places.is_empty():
		_places.clear()
		changed.emit()


func serialize() -> Array:
	return _places.map(func(p: PackedFloat64Array) -> Array: return Array(p))


func deserialize(data: Variant) -> void:
	_places.clear()
	if data is Array:
		for p: Variant in data:
			if p is Array and p.size() == 3 and _places.size() < MOST:
				_places.append(PackedFloat64Array([float(p[0]), float(p[1]), float(p[2])]))
	changed.emit()


## "350 m", "4.2 km", "120 km".
static func distance_text(metres: float) -> String:
	if metres < 1000.0:
		return "%d m" % roundi(metres)
	if metres < 10000.0:
		return "%.1f km" % (metres / 1000.0)
	return "%d km" % roundi(metres / 1000.0)


func _process(_delta: float) -> void:
	if _shown and not _places.is_empty() and is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	if not _shown or _places.is_empty() or physics_world == null:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := camera.global_position
	var forward := -camera.global_basis.z
	var up := physics_world.get_upright(eye).y
	var me := physics_world.to_world(eye)
	var altitude := maxf(view.altitude if view else 0.0, 1.0)
	# How far below the level the horizon is from up here.
	var horizon := -acos(PLANET_RADIUS / (PLANET_RADIUS + altitude))
	var marks: Array = []   # [index, screen position, distance, how far off the middle of the view]
	for i in _places.size():
		var p := _places[i]
		var at := physics_world.from_world(p[0], p[1] + ABOVE, p[2])
		var toward := (at - eye).normalized()
		# Beyond the horizon: on it.
		var rise := asin(clampf(toward.dot(up), -1.0, 1.0))
		if rise < horizon:
			var level := (toward - up * toward.dot(up)).normalized()
			toward = level * cos(horizon) + up * sin(horizon)
		var distance := Vector3(p[0] - me[0], p[1] - me[1], p[2] - me[2]).length()
		marks.append([i, _on_screen(camera, toward), distance, acos(clampf(toward.dot(forward), -1.0, 1.0))])
	# The one looked at, if any: the nearest to the middle, close enough to it.
	var focus := 0
	var best := LOOKED_AT
	for m: Array in marks:
		if m[3] < best:
			best = m[3]
			focus = m[0]
	# Those that would cover each other stand one above the other, nearest lowest.
	marks.sort_custom(func(a: Array, b: Array) -> bool: return a[2] < b[2])
	var placed: Array[Vector2] = []
	for m: Array in marks:
		var spot: Vector2 = m[1]
		for k in 8:
			var free := true
			for other in placed:   # the teardrop and the distance over it
				if absf(other.x - spot.x) < 46.0 and absf(other.y - spot.y) < STACKED:
					free = false
					break
			if free:
				break
			spot.y -= STACKED
		placed.append(spot)
		m[1] = spot
	# Faint ones first, the clear one over them.
	marks.sort_custom(func(a: Array, b: Array) -> bool: return (a[0] == focus) == false and (b[0] == focus))
	for m: Array in marks:
		draw_mark(self, m[1], m[0] + 1, 1.0 if m[0] == focus else FAINT, distance_text(m[2]))


## Where a direction from the camera is on the screen, kept within its edges.
func _on_screen(camera: Camera3D, toward: Vector3) -> Vector2:
	var rect := get_viewport_rect().grow(-MARGIN)
	var middle := rect.get_center()
	var local := camera.global_basis.inverse() * toward
	if local.z < -0.01:   # in front
		var at := camera.unproject_position(camera.global_position + toward * 100.0)
		if rect.has_point(at):
			return at
		return _to_edge(rect, middle, at - middle)
	return _to_edge(rect, middle, Vector2(local.x, -local.y) if Vector2(local.x, local.y).length() > 1e-4 else Vector2.DOWN)


static func _to_edge(rect: Rect2, middle: Vector2, way: Vector2) -> Vector2:
	var half := rect.size * 0.5
	var t := minf(half.x / maxf(absf(way.x), 1e-6), half.y / maxf(absf(way.y), 1e-6))
	return middle + way * t


## A numbered teardrop with its tip at `tip`, and `label` above it (if any). Also for the map.
static func draw_mark(on: CanvasItem, tip: Vector2, number: int, alpha: float, label := "") -> void:
	var head := tip + Vector2(0.0, -DROP * 1.9)
	var outline := PackedVector2Array()
	var steps := 18
	var spread := 0.62   # radians each side of straight down where the head meets the point
	for k in steps + 1:
		var a := PI * 0.5 + spread + (TAU - 2.0 * spread) * float(k) / steps
		outline.append(head + Vector2(cos(a), sin(a)) * DROP)
	outline.append(tip)
	var fill := Color(UI.palette.highlight, alpha)
	var dark := Color(0.0, 0.0, 0.0, 0.7 * alpha)
	var rim := outline.duplicate()
	rim.append(outline[0])
	on.draw_polyline(rim, dark, 3.5, true)
	on.draw_colored_polygon(outline, fill)
	var font := ThemeDB.fallback_font
	var text := str(number)
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	on.draw_string(font, head + Vector2(-wide * 0.5, 4.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.05, 0.05, 0.06, alpha))
	if not label.is_empty():
		var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		var at := head + Vector2(-width * 0.5, -DROP - 6.0)
		on.draw_string(font, at + Vector2(1.0, 1.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.0, 0.0, 0.0, 0.8 * alpha))
		on.draw_string(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1.0, 1.0, 1.0, alpha))
