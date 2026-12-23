class_name Waypoints
extends Control
## The player's waypoints: places they marked on the map (WorldMapScreen, right-click), numbered
## in the order they were placed; removing one renumbers those after it. In the world each shows
## as a small numbered teardrop standing on its place, with the distance to it above. One that is
## off the screen waits at its edge; one beyond the horizon stays on it until you come nearer.
## Waypoint 1 is shown clearly and the others faintly, unless you look straight at one: then that
## one is clear and the rest faint. The nearest copy of a place counts (the world repeats), so the
## way to it is always the shortest one round the planet. Places nearer than the horizon stand on
## the ground where they are, also seen from the air; only the planet itself hides them. They show
## with the HUD, and in photo mode while its panel is shown (H hides both). Settings interface.show_waypoints hides them in the world (the
## map always shows them).
##
## Multiplayer: each player's own. They are kept in that player's save and never sent.

signal changed

const MOST := 20
const MARGIN := 28.0           # pixels from the screen's edge
const LOOKED_AT := 0.05        # radians off the middle of the view: that one is in focus
const FAINT := 0.38
const ABOVE := 2.0             # metres over the ground the tip stands
const STACKED := 42.0          # pixels between marks that would cover each other
const PLANET_RADIUS := 40.0e6 / TAU   # as WorldView

var physics_world: UnpPhysicsWorld
var surface: UnpWorldSurface

## Whether the screen shows them at all now (the HUD is up, or photo mode with its panel): set by World.
var _seen: Callable = func() -> bool: return true
var _places: Array[PackedFloat64Array] = []   # world metres: x, height of the ground or water, z
var _marks: Array[MapMarker.Drop] = []
var _shown := true


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shown = bool(Settings.get_value("interface", "show_waypoints"))
	Settings.changed.connect(func(section: String, key: String, value: Variant) -> void:
		if section == "interface" and key == "show_waypoints":
			_shown = bool(value))


## `seen`: func() -> bool, whether the HUD (or photo mode's panel) is on screen.
func set_seen(seen: Callable) -> void:
	_seen = seen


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
	var show: bool = _shown and not _places.is_empty() and physics_world != null and is_visible_in_tree() and bool(_seen.call())
	for i in _marks.size():
		_marks[i].visible = false
	if show:
		_place_marks()


## Places the marks: on their places, at the screen's edge when off it, on the horizon when the
## planet is in the way.
func _place_marks() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	while _marks.size() < _places.size():
		var mark := MapMarker.Drop.new()
		mark.color = UI.palette.highlight
		add_child(mark)
		_marks.append(mark)
	var eye := camera.global_position
	var forward := -camera.global_basis.z
	var up := physics_world.get_upright(eye).y
	var me := physics_world.to_world(eye)
	var eye_altitude := maxf(physics_world.get_altitude(eye), 0.5)
	var centre := eye - up * (PLANET_RADIUS + eye_altitude)   # of the planet, as seen from here
	var list: Array = []   # [index, screen position, distance, how far off the middle of the view]
	for i in _places.size():
		var p := _places[i]
		var at := physics_world.frame_at(p[0], p[1] + ABOVE, p[2]).origin   # the nearest copy
		var there := physics_world.to_world(at)
		var distance := Vector2(float(there[0]) - float(me[0]), float(there[2]) - float(me[2])).length()
		var toward := (at - eye).normalized()
		# Hidden by the planet: further round it than both horizons together. Then on the horizon.
		var apart := (eye - centre).angle_to(at - centre)
		var reach := acos(PLANET_RADIUS / (PLANET_RADIUS + eye_altitude)) + acos(PLANET_RADIUS / (PLANET_RADIUS + maxf(p[1] + ABOVE, 0.0)))
		if apart > reach:
			var level := (toward - up * toward.dot(up)).normalized()
			var dip := -acos(PLANET_RADIUS / (PLANET_RADIUS + eye_altitude))
			toward = level * cos(dip) + up * sin(dip)
		list.append([i, _on_screen(camera, toward), distance, acos(clampf(toward.dot(forward), -1.0, 1.0))])
	# The one looked at, if any: the nearest to the middle, close enough to it. Else waypoint 1.
	var focus := 0
	var best := LOOKED_AT
	for m: Array in list:
		if m[3] < best:
			best = m[3]
			focus = m[0]
	# Those that would cover each other stand one above the other, nearest lowest.
	list.sort_custom(func(a: Array, b: Array) -> bool: return a[2] < b[2])
	var placed: Array[Vector2] = []
	for m: Array in list:
		var spot: Vector2 = m[1]
		for k in 8:
			var free := true
			for other in placed:   # the drop and the distance over it
				if absf(other.x - spot.x) < 46.0 and absf(other.y - spot.y) < STACKED:
					free = false
					break
			if free:
				break
			spot.y -= STACKED
		placed.append(spot)
		var mark := _marks[m[0]]
		mark.visible = true
		mark.number = m[0] + 1
		var text := distance_text(m[2])
		if mark.caption != text:
			mark.caption = text
		mark.modulate.a = 1.0 if m[0] == focus else FAINT
		mark.position = spot - mark.tip_offset()
		mark.z_index = 1 if m[0] == focus else 0   # the clear one over the faint ones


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
