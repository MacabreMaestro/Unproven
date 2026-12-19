class_name WorldMapScreen
extends CanvasLayer
## The map of the world, opened with "world_map" (M) while playing: a globe or unrolled flat, with
## an arrow for every player, pointing where they look, and a sign for every workbench. The world
## runs on behind it.
##
## Everyone's arrow has the same colour on every machine (Net.color_of); one's own has a golden rim.

const ARROW := 11.0          # pixels, from its middle to its tip
const NEAR_ARROW := 16.0     # how near the mouse must be to it
const AHEAD := 0.4           # km ahead of somebody, to see which way is forward on the map
const GOLD := Color(1.0, 0.8, 0.25)

@export var physics_world: UnpPhysicsWorld
@export var workbenches: Workbenches
var player: Player
var shared: SharedWorld
var map: UnpWorldMap

static var _flat := true     # as it was looked at last

var _root: Control
var _view: MapView
var _signs: Control          # arrows and workbenches, over the map
var _tabs: TabBar
var _me: Label
var _under_mouse: Label
var _wait: Label
var _at: Variant = null      # the place the mouse is over
var _mouse := Vector2.INF   # over the map; INF: elsewhere
var _task := -1              # draws the map's picture the first time


func _ready() -> void:
	layer = 20
	visible = false
	_build()
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse())


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)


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
	if not visible:
		return
	_wait.visible = not _view.has_map()
	_me.text = "You are at  " + place_text(_direction(_my_place()), physics_world.get_altitude(player.feet_position()))
	_under_mouse.text = "Under the mouse  " + (place_text(_at, map.get_elevation_m(map.position_of(_at))) + "  ·  " + map.get_biome_name(map.position_of(_at)) if _at != null else "–")
	_signs.queue_redraw()


# ------------------------------------------------------------------ places

func _my_place() -> PackedFloat64Array:
	return physics_world.to_world(player.feet_position())


## Where a place of the world is on the planet, as MapView has it.
func _direction(place: PackedFloat64Array) -> Vector3:
	return map.direction_at(Vector2(place[0], place[2]) / 1000.0)


## "12.34° N  45.67° E,  120 m high" (or deep).
static func place_text(at: Vector3, altitude: float) -> String:
	var latitude := rad_to_deg(asin(clampf(at.y, -1.0, 1.0)))
	var longitude := rad_to_deg(atan2(-at.z, at.x))
	return "%.3f° %s  %.3f° %s,  %d m %s" % [absf(latitude), "N" if latitude >= 0.0 else "S", absf(longitude), "E" if longitude >= 0.0 else "W",
		roundi(absf(altitude)), "high" if altitude >= -0.5 else "deep"]


func _centre_on_me() -> void:
	_view.look_at_place(_direction(_my_place()))


func _show_flat(tab: int) -> void:
	_flat = tab == 1
	_view.flat = _flat


# ------------------------------------------------------------------ signs

func _draw_signs() -> void:
	if not _view.has_map():
		return
	for place: PackedFloat64Array in workbenches.get_places():
		var at: Variant = _view.to_local(_direction(place))
		if at != null:
			_draw_workbench(at)
	var named := ""
	var named_at := Vector2.ZERO
	for who: int in Net.others():
		var other := shared.get_other(who)
		if other and other.is_known():
			var at: Variant = _draw_arrow(other.place, other.yaw, Net.color_of(who), false)
			if at != null and at.distance_to(_mouse) < NEAR_ARROW:
				named = Net.member_name(who)
				named_at = at
	var mine: Variant = _draw_arrow(_my_place(), player.yaw, Net.color_of(Net.member), true)   # over the others
	if mine != null and mine.distance_to(_mouse) < NEAR_ARROW:
		named = "You"
		named_at = mine
	if not named.is_empty():
		var font := _signs.get_theme_default_font()
		var wide := font.get_string_size(named, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		var box := Rect2(named_at + Vector2(-wide * 0.5 - 8.0, -ARROW - 34.0), Vector2(wide + 16.0, 25.0))
		_signs.draw_rect(box, Color(UI.palette.surface_strong, 0.92))
		_signs.draw_string(font, box.position + Vector2(8.0, 18.0), named, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, UI.palette.text)


## Returns where it is, or null if that side of the globe can't be seen.
func _draw_arrow(place: PackedFloat64Array, yaw: float, color: Color, own: bool) -> Variant:
	var at: Variant = _view.to_local(_direction(place))
	if at == null:
		return null
	var ahead := PackedFloat64Array([place[0] - sin(yaw) * AHEAD * 1000.0, 0.0, place[2] - cos(yaw) * AHEAD * 1000.0])
	var toward: Vector2 = _view.to_local(_direction(ahead), true) - at
	if _flat and absf(toward.x) > _view.size.x * 0.25:   # across the seam of the flat map
		toward.x = -signf(toward.x)
	var way := toward.normalized() if toward.length_squared() > 1e-12 else Vector2.UP
	var side := way.orthogonal()
	var corners := PackedVector2Array([at + way * ARROW, at - way * ARROW * 0.8 + side * ARROW * 0.75, at - way * ARROW * 0.35, at - way * ARROW * 0.8 - side * ARROW * 0.75])
	var rim := corners.duplicate()
	rim.append(corners[0])
	rim.append(corners[1])
	_signs.draw_polyline(rim, Color(0, 0, 0, 0.75), 7.0 if own else 4.5, true)
	_signs.draw_colored_polygon(PackedVector2Array([corners[0], corners[1], corners[2]]), color)
	_signs.draw_colored_polygon(PackedVector2Array([corners[0], corners[2], corners[3]]), color)
	if own:
		_signs.draw_polyline(rim, GOLD, 3.0, true)
	return at


## A pin that stands on its place, so that an arrow there doesn't cover it.
func _draw_workbench(foot: Vector2) -> void:
	var half := 5.5
	var at := foot + Vector2(0.0, -24.0)
	_signs.draw_line(foot, at, Color(0, 0, 0, 0.75), 4.0)
	_signs.draw_line(foot, at, Workbenches.COLOR, 1.5)
	_signs.draw_rect(Rect2(at - Vector2.ONE * (half + 2.0), Vector2.ONE * (half + 2.0) * 2.0), Color(0, 0, 0, 0.75))
	_signs.draw_rect(Rect2(at - Vector2.ONE * half, Vector2.ONE * half * 2.0), Workbenches.COLOR)
	_signs.draw_line(at + Vector2(-2.5, 0.0), at + Vector2(2.5, 0.0), Color.WHITE, 1.5)
	_signs.draw_line(at + Vector2(0.0, -2.5), at + Vector2(0.0, 2.5), Color.WHITE, 1.5)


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
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gap)
	for button: Array in [["Show me", _centre_on_me], ["Close", close]]:
		var b := UiButton.new()
		b.text = button[0]
		b.custom_minimum_size = Vector2(150, 0)
		b.activated.connect(button[1])
		head.add_child(b)
	_view = MapView.new()
	_view.interactive = true
	_view.show_axis = true
	_view.max_zoom = 64.0
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_view.hovered.connect(func(at: Vector3) -> void: _at = at)
	_view.unhovered.connect(func() -> void: _at = null)
	_view.mouse_exited.connect(func() -> void: _mouse = Vector2.INF)
	_view.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			_mouse = event.position)
	column.add_child(_view)
	_signs = Control.new()
	_signs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_signs.set_anchors_preset(Control.PRESET_FULL_RECT)
	_signs.draw.connect(_draw_signs)
	_view.add_child(_signs)
	_wait = Label.new()
	_wait.text = "Drawing the map ..."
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
	hint.text = "%s: turn or move  ·  %s / %s: zoom" % [InputActions.text(&"map_pan"), InputActions.text(&"map_zoom_in"), InputActions.text(&"map_zoom_out")]
	foot.add_child(hint)
