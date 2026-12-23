class_name MapMarkers
extends Control
## The signs on a MapView (MapMarker and its kinds), its tooltip and its right-click menu. Lay it
## over the view (a child of it). Each frame it puts every marker on its place, hides those on the
## far side of the globe, and finds the one under the mouse: the tooltip names it and shows its
## coordinates, and `hovered_place_text()` gives them for a readout (the mouse's own place when no
## marker is under it).
##
## The menu: `open_menu(local, entries)` with entries [[text, callable, disabled], ...]. It remembers
## the place it was opened on; moving the mouse while it is open changes nothing.

signal menu_closed

var view: MapView
## The text for a plain place under the mouse (no marker): func(direction: Vector3) -> String.
var place_text: Callable

var _markers: Array[MapMarker] = []
var _hovered: MapMarker
var _mouse := Vector2.INF
var _tip: PanelContainer
var _tip_title: Label
var _tip_coords: Label
var _menu: PanelContainer
var _menu_list: VBoxContainer
var _menu_head: Label
var _menu_place: Variant = null
var _menu_marker: MapMarker


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_tooltip()
	_build_menu()
	if view:
		view.gui_input.connect(_on_view_input)
		view.mouse_exited.connect(func() -> void: _mouse = Vector2.INF)


func add(marker: MapMarker) -> MapMarker:
	_markers.append(marker)
	add_child(marker)
	move_child(marker, 0)   # under the tooltip and menu
	_sort()
	return marker


func remove(marker: MapMarker) -> void:
	_markers.erase(marker)
	if _hovered == marker:
		_hovered = null
	if _menu_marker == marker:
		_menu_marker = null
	marker.queue_free()


func markers_of(kind: StringName) -> Array[MapMarker]:
	return _markers.filter(func(m: MapMarker) -> bool: return m.kind == kind)


func hovered() -> MapMarker:
	return _hovered


## The marker the menu was opened on (or null), and the place it was opened on (Vector3 or null).
func menu_marker() -> MapMarker:
	return _menu_marker


func menu_place() -> Variant:
	return _menu_place


func is_menu_open() -> bool:
	return _menu.visible


## What the readout under the map should say: the hovered marker's coordinates, else the mouse's place.
func hovered_place_text() -> String:
	if _hovered:
		return _hovered.coords_text()
	var at: Variant = view.to_place(_mouse) if view and _mouse != Vector2.INF else null
	return place_text.call(at) if at is Vector3 and place_text.is_valid() else ""


func _sort() -> void:
	_markers.sort_custom(func(a: MapMarker, b: MapMarker) -> bool: return a.priority < b.priority)
	for i in _markers.size():
		move_child(_markers[i], i)


func _on_view_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_mouse = event.position
	elif event is InputEventMouseButton and event.pressed and _menu.visible:
		close_menu()


func _process(_delta: float) -> void:
	if view == null or not is_visible_in_tree():
		return
	var shown := view.has_map()
	var best: MapMarker = null
	var best_score := INF   # distance as a share of the marker's reach; the nearest wins
	for marker in _markers:
		var direction: Variant = marker.where.call() if marker.where.is_valid() else null
		var at: Variant = view.to_local(direction) if shown and direction is Vector3 else null
		marker.visible = at != null and Rect2(Vector2.ZERO, size).grow(40.0).has_point(at)
		if not marker.visible:
			continue
		marker.position = (at as Vector2) - marker.tip_offset()
		if _menu.visible or _mouse == Vector2.INF:
			continue
		var score := ((at as Vector2) + marker.hit_centre()).distance_to(_mouse) / marker.hit_radius
		if score < 1.0 and (score < best_score - 0.05 or (score < best_score + 0.05 and best != null and marker.priority > best.priority)):
			best = marker
			best_score = score
	if not _menu.visible:
		_hovered = best
	_show_tooltip()


# ------------------------------------------------------------------ tooltip

func _build_tooltip() -> void:
	_tip = PanelContainer.new()
	_tip.theme_type_variation = &"TooltipPanel"
	_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tip.visible = false
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 0)
	_tip.add_child(column)
	_tip_title = Label.new()
	_tip_title.theme_type_variation = &"TooltipLabel"
	column.add_child(_tip_title)
	_tip_coords = Label.new()
	_tip_coords.theme_type_variation = &"Caption"
	column.add_child(_tip_coords)
	add_child(_tip)


func _show_tooltip() -> void:
	_tip.visible = _hovered != null and _hovered.visible and not _menu.visible
	if not _tip.visible:
		return
	_tip_title.text = _hovered.title
	_tip_coords.text = _hovered.coords_text()
	_tip_coords.visible = not _tip_coords.text.is_empty()
	_tip.reset_size()
	var point := _hovered.position + _hovered.tip_offset() + _hovered.hit_centre()
	var at := point + Vector2(-_tip.size.x * 0.5, -_hovered.hit_radius - _tip.size.y - 6.0)
	_tip.position = at.clamp(Vector2.ZERO, (size - _tip.size).max(Vector2.ZERO))


# ------------------------------------------------------------------ menu

func _build_menu() -> void:
	_menu = PanelContainer.new()
	_menu.theme_type_variation = &"TooltipPanel"
	_menu.visible = false
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 2)
	_menu.add_child(column)
	_menu_head = Label.new()
	_menu_head.theme_type_variation = &"Caption"
	column.add_child(_menu_head)
	column.add_child(HSeparator.new())
	_menu_list = VBoxContainer.new()
	_menu_list.add_theme_constant_override(&"separation", 0)
	column.add_child(_menu_list)
	add_child(_menu)


## Opens the menu at `local` (on the view). entries: [[text, callable, disabled], ...]; an empty
## entry [] is a separator. The place and the marker under the mouse are kept as they are now.
func open_menu(local: Vector2, entries: Array) -> void:
	_menu_place = view.to_place(local) if view else null
	_menu_marker = _hovered
	_menu_head.text = _menu_marker.title + "  ·  " + _menu_marker.coords_text() if _menu_marker \
		else (place_text.call(_menu_place) if _menu_place is Vector3 and place_text.is_valid() else "Off the map")
	for child in _menu_list.get_children():
		child.queue_free()
	for entry: Array in entries:
		if entry.is_empty():
			_menu_list.add_child(HSeparator.new())
			continue
		var button := Button.new()
		button.theme_type_variation = &"MenuEntry"
		button.text = entry[0]
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.disabled = entry.size() > 2 and bool(entry[2])
		button.focus_mode = Control.FOCUS_NONE
		var action: Callable = entry[1]
		button.pressed.connect(func() -> void:
			close_menu()
			action.call())
		_menu_list.add_child(button)
	_menu.visible = true
	_tip.visible = false
	_menu.reset_size()
	_place_menu.call_deferred(local)


func _place_menu(local: Vector2) -> void:
	_menu.reset_size()
	_menu.position = (local + Vector2(6.0, 6.0)).clamp(Vector2.ZERO, (size - _menu.size).max(Vector2.ZERO))


func close_menu() -> void:
	if _menu.visible:
		_menu.visible = false
		menu_closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if _menu.visible and event.is_action_pressed(&"ui_cancel"):
		close_menu()
		get_viewport().set_input_as_handled()
