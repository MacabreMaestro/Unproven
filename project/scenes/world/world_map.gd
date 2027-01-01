class_name WorldMapScreen
extends CanvasLayer
## The map of the world, opened with "world_map" (M) while playing: a globe or unrolled flat, with
## an arrow for every player, pointing where they look, a sign for every vehicle editor, one for every
## vehicle (and its other bodies, where they are away from it; "show_vehicles_on_map") and the
## player's waypoints (Waypoints), all MapMarkers: hovering one names it and shows its coordinates.
## Drag with the left button to move the map; the right button opens a menu to teleport there,
## place a waypoint, remove the one under the mouse or clear them all. A click with the left button
## on a waypoint opens a menu to remove it or all of them, on any body of a vehicle one to take it
## back to its vehicle editor, clear it, or (one's own) lock or unlock it. The world runs on behind it.
##
## Everyone's arrow has the same colour on every machine (Net.color_of); one's own has a golden rim.

const AHEAD := 0.4           # km ahead of somebody, to see which way is forward on the map
const BODIES_APART := 20.0   # pixels: a vehicle's other bodies nearer to its main one than this aren't shown
const VEHICLE_COLOR := Color(0.45, 0.72, 1.0)

## "Return to Workbench" in a vehicle's menu.
signal return_asked(vehicle: Vehicle)

@export var physics_world: UnpPhysicsWorld
@export var editor_stations: EditorStations
var player: Player
var vehicles: Vehicles
var shared: SharedWorld
var map: UnpWorldMap
var waypoints: Waypoints

static var _flat := true     # as it was looked at last

var _root: Control
var _view: MapView
var _markers: MapMarkers
var _me_marker: MapMarker.Arrow
var _others := {}            # member -> MapMarker.Arrow
var _tabs: TabBar
var _me: Label
var _under_mouse: Label
var _wait: Label
var _task := -1              # draws the map's picture the first time
var _politics: CheckBox      # Political Overlay
var _politics_task := -1     # draws the nations the first time they are shown


func _ready() -> void:
	layer = 20
	visible = false
	_build()
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse())


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
	if _politics_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_politics_task)


func is_open() -> bool:
	return visible


func open() -> void:
	if visible or map == null:
		return
	visible = true
	player.active = false
	if not _view.has_map() and _task < 0:
		_task = WorkerThreadPool.add_task(map.update_picture, false, "Draw the map")
	UI.push_focus_scope(_root)
	_tabs.current_tab = 1 if _flat else 0
	_show_flat(_tabs.current_tab)
	_centre_on_me()
	_update_mouse()


func close() -> void:
	if not visible:
		return
	visible = false
	_markers.close_menu()
	UI.pop_focus_scope(_root)
	UI.clear_focus()
	player.active = true
	player.update_mouse_mode()


func _update_mouse() -> void:
	if visible and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	if InputActions.triggered(event, &"world_map"):
		if visible:
			close()
		elif player.active:
			open()
	elif visible and event.is_action_pressed(&"ui_cancel"):
		close()
	else:
		return
	get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_view.show_map(map)
	if _politics_task >= 0 and WorkerThreadPool.is_task_completed(_politics_task):
		WorkerThreadPool.wait_for_task_completion(_politics_task)
		_politics_task = -1
		_view.politics_shown = _politics.button_pressed
	if not visible:
		return
	_wait.visible = not _view.has_map()
	_me.text = "Position  " + _my_coords()
	_under_mouse.text = _markers.hovered_place_text()
	_under_mouse.visible = not _under_mouse.text.is_empty()
	_update_markers()


# ------------------------------------------------------------------ places

func _my_place() -> PackedFloat64Array:
	return physics_world.to_world(player.feet_position())


## Where a place of the world is on the planet, as MapView has it.
func _direction(place: PackedFloat64Array) -> Vector3:
	return map.direction_at(Vector2(place[0], place[2]) / 1000.0)


## "12.345° N  45.678° E  ·  120 m" (negative: below sea level).
static func place_text(at: Vector3, altitude: float) -> String:
	var latitude := rad_to_deg(asin(clampf(at.y, -1.0, 1.0)))
	var longitude := rad_to_deg(atan2(-at.z, at.x))
	return "%.3f° %s  %.3f° %s  ·  %d m" % [absf(latitude), "N" if latitude >= 0.0 else "S", absf(longitude), "E" if longitude >= 0.0 else "W",
		roundi(altitude)]


func _centre_on_me() -> void:
	_view.look_at_place(_direction(_my_place()))


func _show_flat(tab: int) -> void:
	_flat = tab == 1
	_view.flat = _flat


## Who owns the land: drawn on a worker the first time, then shown at once.
func set_politics_shown(on: bool) -> void:
	_politics.set_pressed_no_signal(on)
	if not on:
		_view.politics_shown = false
	elif _politics_task < 0:
		_politics_task = WorkerThreadPool.add_task(map.update_politics_picture, false, "Draw the nations")


# ------------------------------------------------------------------ markers

func _my_coords() -> String:
	return place_text(_direction(_my_place()), physics_world.get_altitude(player.feet_position()))


## The text for a plain place on the map: coordinates, height of the ground and its biome.
func _ground_text(at: Vector3) -> String:
	var km := map.position_of(at)
	var text := place_text(at, map.get_elevation_m(km)) + "  ·  " + map.get_biome_name(km)
	if _politics.button_pressed and map.is_land(km):
		var owner := map.get_nation_at(km)
		var name := "Unclaimed"
		for nation: Dictionary in map.get_politics().nations:
			if int(nation.id) == owner:
				name = str(nation.name)
		text += "  ·  " + name
	return text


func _make_markers() -> void:
	_me_marker = MapMarker.Arrow.new()
	_me_marker.kind = &"player"
	_me_marker.title = "You"
	_me_marker.own = true
	_me_marker.priority = 20
	_me_marker.where = func() -> Variant: return _direction(_my_place())
	_me_marker.coords = _my_coords
	_markers.add(_me_marker)


## Keeps the markers in step with the world: players coming and going, vehicle editors, waypoints.
func _update_markers() -> void:
	_me_marker.color = Net.color_of(Net.member)
	_me_marker.heading = _heading(_my_place(), player.level_look().x)
	# Other players.
	var present := {}
	for who: int in Net.others():
		var other := shared.get_other(who) if shared else null
		if other == null or not other.is_known():
			continue
		present[who] = true
		var arrow: MapMarker.Arrow = _others.get(who)
		if arrow == null:
			arrow = MapMarker.Arrow.new()
			arrow.kind = &"player"
			arrow.data = who
			arrow.priority = 10
			arrow.where = func() -> Variant:
				var o := shared.get_other(who)
				return _direction(o.place) if o else null
			arrow.coords = func() -> String:
				var o := shared.get_other(who)
				return place_text(_direction(o.place), float(o.place[1])) if o else ""
			_others[who] = _markers.add(arrow)
		arrow.title = Net.member_name(who)
		arrow.color = Net.color_of(who)
		arrow.heading = _heading(other.place, other.yaw)
	for who: int in _others.keys():
		if not present.has(who):
			_markers.remove(_others[who])
			_others.erase(who)
	# EditorStations.
	var benches := editor_stations.get_places()
	var pins := _markers.markers_of(&"editor_station")
	for i in range(benches.size(), pins.size()):
		_markers.remove(pins[i])
	for i in range(pins.size(), benches.size()):
		var pin := MapMarker.Pin.new()
		pin.kind = &"editor_station"
		pin.title = "Workbench"
		pin.color = EditorStations.COLOR
		pin.data = i
		pin.where = func() -> Variant:
			var all := editor_stations.get_places()
			return _direction(all[i]) if i < all.size() else null
		pin.coords = func() -> String:
			var all := editor_stations.get_places()
			return place_text(_direction(all[i]), float(all[i][1])) if i < all.size() else ""
		_markers.add(pin)
	_update_vehicles()
	# Waypoints, numbered in order.
	var count := waypoints.count() if waypoints else 0
	var drops := _markers.markers_of(&"waypoint")
	for i in range(count, drops.size()):
		_markers.remove(drops[i])
	for i in range(drops.size(), count):
		var drop := MapMarker.Drop.new()
		drop.kind = &"waypoint"
		drop.data = i
		drop.priority = 30
		drop.number = i + 1
		drop.title = "Waypoint %d" % (i + 1)
		drop.color = UI.palette.highlight
		drop.where = func() -> Variant: return _direction(waypoints.place_of(i)) if i < waypoints.count() else null
		drop.coords = func() -> String:
			if i >= waypoints.count():
				return ""
			var p := waypoints.place_of(i)
			return place_text(_direction(p), p[1])
		_markers.add(drop)


## A badge for each body of each vehicle: "hoo boy", "hoo boy body 1", ... A body's badge shows
## only where it doesn't stand on the main one's on the screen.
func _update_vehicles() -> void:
	var wanted := {}   # [id, body] -> true
	if vehicles and bool(Settings.get_value("interface", "show_vehicles_on_map")):
		for vehicle: Vehicle in vehicles.all():
			if not vehicle.is_made():
				continue
			var main: Variant = _view.to_local(_direction(physics_world.to_world(vehicle.body_frame(0).origin)), true)
			for body in vehicle.body_count():
				if body > 0 and main != null:
					var at: Variant = _view.to_local(_direction(physics_world.to_world(vehicle.body_frame(body).origin)), true)
					if at != null and (at as Vector2).distance_to(main) < BODIES_APART:
						continue
				wanted[[vehicle.id, body]] = true
	for marker: MapMarker in _markers.markers_of(&"vehicle"):
		if not wanted.erase(marker.data):
			_markers.remove(marker)
	for key: Array in wanted:
		var id: int = key[0]
		var body: int = key[1]
		var badge := MapMarker.Machine.new()
		badge.kind = &"vehicle"
		badge.data = key
		badge.priority = 5 if body == 0 else 4
		badge.small = body > 0
		badge.color = VEHICLE_COLOR if body == 0 else VEHICLE_COLOR.darkened(0.2)
		var vehicle := vehicles.get_vehicle(id)
		var called := vehicle.title if not vehicle.title.is_empty() else "Vehicle"
		badge.title = called if body == 0 else "%s body %d" % [called, body]
		var place := func() -> Variant:
			var now := vehicles.get_vehicle(id)
			return physics_world.to_world(now.body_frame(body).origin) if now and now.is_made() and body < now.body_count() else null
		badge.where = func() -> Variant:
			var p: Variant = place.call()
			return _direction(p) if p != null else null
		badge.coords = func() -> String:
			var p: Variant = place.call()
			return place_text(_direction(p), p[1]) if p != null else ""
		_markers.add(badge)


## The names of the vehicles' badges on the map now.
func vehicle_markers() -> PackedStringArray:
	return PackedStringArray(_markers.markers_of(&"vehicle").map(func(m: MapMarker) -> String: return m.title))


## Which way an arrow points on the screen (0: up), for somebody at `place` looking along `yaw`.
func _heading(place: PackedFloat64Array, yaw: float) -> float:
	var at: Variant = _view.to_local(_direction(place), true)
	if at == null:
		return 0.0
	var ahead := PackedFloat64Array([place[0] - sin(yaw) * AHEAD * 1000.0, 0.0, place[2] - cos(yaw) * AHEAD * 1000.0])
	var toward: Vector2 = _view.to_local(_direction(ahead), true) - at
	if _flat and absf(toward.x) > _view.size.x * 0.25:   # across the seam of the flat map
		toward.x = -signf(toward.x)
	return Vector2.UP.angle_to(toward) if toward.length_squared() > 1e-12 else 0.0


func _open_menu(local: Vector2) -> void:
	var over := _markers.hovered()
	var on_map := _view.to_place(local) is Vector3
	var full := waypoints == null or waypoints.count() >= Waypoints.MOST
	var entries: Array = [
		["Teleport Here", _teleport_to_menu, not on_map and over == null],
		["Place Waypoint", _place_waypoint, not on_map or full],
	]
	if over and over.kind == &"waypoint":
		entries.append(["Remove Waypoint %d" % (int(over.data) + 1), func() -> void: waypoints.remove(int(over.data))])
	entries.append([])
	entries.append(["Clear All Waypoints", func() -> void: waypoints.clear(), waypoints == null or waypoints.count() == 0])
	_markers.open_menu(local, entries)


## A left click: on a waypoint or a vehicle, its own small menu.
func _on_clicked(local: Vector2) -> void:
	var over := _markers.hovered()
	if over == null:
		return
	if over.kind == &"waypoint":
		_markers.open_menu(local, [
			["Remove Waypoint %d" % (int(over.data) + 1), func() -> void: waypoints.remove(int(over.data))],
			["Clear All Waypoints", func() -> void: waypoints.clear()],
		])
	elif over.kind == &"vehicle" and vehicles:
		var vehicle := vehicles.get_vehicle(int(over.data[0]))
		if vehicle == null or not vehicle.is_made():
			return
		var may := vehicles.may_remove(vehicle)
		var entries: Array = [
			["Return to Workbench", func() -> void: return_asked.emit(vehicle), not may],
			["Clear Vehicle", _ask_clear.bind(vehicle), not may],
		]
		if vehicles.is_own(vehicle):
			entries.append([])
			if vehicle.locked:
				entries.append(["Unlock Vehicle", func() -> void: vehicles.set_locked(vehicle, false)])
			else:
				entries.append(["Lock Vehicle", func() -> void: vehicles.set_locked(vehicle, true)])
		elif not may:
			entries.append(["Locked by its owner", Callable(), true])
		_markers.open_menu(local, entries)


func _ask_clear(vehicle: Vehicle) -> void:
	var title := "“%s”" % vehicle.title if not vehicle.title.is_empty() else "this vehicle"
	UiDialog.ask(_root, "Clear Vehicle?", "This removes %s from the world. It can't be undone; a saved copy in the vehicle editor stays." % title,
		{"Clear Vehicle": func() -> void:
			if is_instance_valid(vehicle) and vehicles.may_remove(vehicle):
				vehicles.remove(vehicle.id)})


## Where the menu was opened: on a marker its place, else the map's place there. World metres x, z.
func _menu_target() -> Variant:
	var over := _markers.menu_marker()
	var at: Variant = over.where.call() if over else _markers.menu_place()
	if not at is Vector3:
		return null
	var km := map.position_of(at)
	return Vector2(km.x, km.y) * 1000.0


func _place_waypoint() -> void:
	var target: Variant = _menu_target()
	if target is Vector2 and waypoints:
		waypoints.add(target.x, target.y)


## On the ground (or the water) there, the way it would be after walking there; the world loads
## around the character as it does after any long trip.
func _teleport_to_menu() -> void:
	var target: Variant = _menu_target()
	if target is Vector2:
		teleport(target.x, target.y)


## On the ground there, or swimming at the surface where it is under the sea, a lake or a river.
func teleport(x: float, z: float) -> void:
	var frame := physics_world.frame_at(x, 0.0, z)   # the nearest copy of the place: the shortest way
	var feet := physics_world.put_on_ground(frame.origin, 0.05)
	var surface := physics_world.get_water_level(feet)
	var up := physics_world.get_upright(feet).y
	var below := surface - physics_world.to_world(feet)[1]
	if below > 1.0:   # deep enough to swim: at the surface, as a swimmer floats
		feet += up * (below - 1.0)
	var look := player.level_look()
	player.spawn(feet, look.x, look.y)
	close()


# ------------------------------------------------------------------ construction

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TitleBlock"
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 40)
	_root.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	panel.add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override(&"separation", 18)
	column.add_child(head)
	var title := Label.new()
	title.text = "Map"
	title.theme_type_variation = &"Heading"
	head.add_child(title)
	_tabs = TabBar.new()
	_tabs.clip_tabs = false
	_tabs.add_tab("Globe")
	_tabs.add_tab("Flat")
	_tabs.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_tabs.tab_changed.connect(_show_flat)
	head.add_child(_tabs)
	_politics = CheckBox.new()
	_politics.text = "Political Overlay"
	_politics.tooltip_text = "Shows the nations, their towns, roads and rail lines, and the fronts."
	_politics.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_politics.toggled.connect(set_politics_shown)
	head.add_child(_politics)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gap)
	for button: Array in [["Center View", _centre_on_me], ["Close", close]]:
		var b := UiButton.new()
		b.text = button[0]
		b.custom_minimum_size = Vector2(150, 0)
		b.activated.connect(button[1])
		head.add_child(b)
	_view = MapView.new()
	_view.interactive = true
	_view.world_controls = true
	_view.show_axis = true
	_view.menu_requested.connect(_open_menu)
	_view.clicked.connect(_on_clicked)
	_view.max_zoom = 64.0
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_view)
	_markers = MapMarkers.new()
	_markers.view = _view
	_markers.place_text = _ground_text
	_view.add_child(_markers)
	_make_markers()
	_wait = Label.new()
	_wait.text = "Preparing map..."
	_wait.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_wait.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_view.add_child(_wait)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override(&"separation", 40)
	column.add_child(foot)
	_me = Label.new()
	_under_mouse = Label.new()
	foot.add_child(_me)
	foot.add_child(_under_mouse)
	var space := Control.new()
	space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(space)
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "%s: pan  ·  %s / %s: zoom  ·  %s: options" % [InputActions.text(&"map_drag"), InputActions.text(&"map_zoom_in"), InputActions.text(&"map_zoom_out"), InputActions.text(&"map_menu")]
	foot.add_child(hint)
