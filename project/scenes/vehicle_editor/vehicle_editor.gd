class_name VehicleEditor
extends CanvasLayer
## Where vehicles are built, opened at a workbench (World). It covers the world, which goes on
## behind it undrawn; the character stands still meanwhile. Everything here happens only on this
## computer, so it costs a shared world nothing, and the vehicle on the workbench is the same in
## every world and on every server (VehicleLibrary.current()).
##
## Blocks go on the face under the mouse. Deleting: hold the key and click, or just tap it.
## Picking goes through the design's grid, so no physics is involved. Only blocks with a free side
## are drawn, in one go (MultiMesh).

signal closed

const BACKGROUNDS := {"light": Color(0.62, 0.78, 0.91), "dark": Color(0.085, 0.105, 0.15)}
const TAP := 0.25            # seconds: let go sooner, and the block under the mouse is deleted
const NEAREST := 0.4         # metres from what the camera looks at
const FURTHEST := 150.0
const TURN := 0.0065         # radians per pixel
const LIMIT := 1.5           # radians up and down
const DELETE_COLOR := Color(1.0, 0.13, 0.1)
const _SIDES: Array[Vector3i] = [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.UP, Vector3i.DOWN, Vector3i.FORWARD, Vector3i.BACK]

var design: VehicleDesign

var _player: Player
var _hud: Control
var _root: Control
var _viewport: SubViewport
var _environment: Environment
var _camera: Camera3D
var _picture: MultiMesh
var _cells: Array[Vector3i] = []   # drawn, by their number in the picture
var _numbers := {}                 # cell -> that number
var _outline: MeshInstance3D
var _outline_material: ShaderMaterial

var _title: Label
var _new: UiButton
var _undo: UiButton
var _redo: UiButton
var _background: UiButton
var _facts: Label
var _hint: Label
var _message: Label
var _message_tween: Tween
var _dialog: Control               # a question or the list of vehicles over the editor

var _focus := Vector3.ZERO         # what the camera turns around
var _yaw := 0.7
var _pitch := -0.45
var _distance := 2.5
var _eased := {}                   # focus and distance as shown, on their way to the above
var _aim := {}                     # VehicleDesign.find_along() under the mouse
var _turning := false
var _panning := false
var _deleting := false
var _delete_held := 0.0
var _delete_clicked := false       # while held: letting go doesn't delete as well


func _ready() -> void:
	layer = 30
	visible = false
	set_process(false)
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse())
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if visible and section in ["interface", "controls"]:
			_show_settings())


func _exit_tree() -> void:
	if visible:
		VehicleLibrary.keep_current()
		get_tree().root.disable_3d = false


func is_open() -> bool:
	return visible


func open(player: Player, hud: Control) -> void:
	if visible:
		return
	if _root == null:
		_build()
	design = VehicleLibrary.current()
	design.changed.connect(_on_changed)
	design.replaced.connect(_on_replaced)
	_player = player
	_hud = hud
	_player.active = false
	_hud.visible = false
	visible = true
	set_process(true)
	get_tree().root.disable_3d = true   # the world isn't drawn behind it
	_on_replaced()
	_show_settings()
	UI.push_focus_scope(_root)
	_update_mouse()


func close() -> void:
	if not visible:
		return
	if is_instance_valid(_dialog):
		_dialog.queue_free()
	VehicleLibrary.keep_current()
	design.changed.disconnect(_on_changed)
	design.replaced.disconnect(_on_replaced)
	_stop_moving()
	visible = false
	set_process(false)
	get_tree().root.disable_3d = false
	UI.pop_focus_scope(_root)
	UI.clear_focus()
	_hud.visible = true
	_player.active = true
	_player.update_mouse_mode()
	closed.emit()


func _update_mouse() -> void:
	if visible and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if Game.state != Game.State.IN_GAME:
		_stop_moving()


func _is_busy() -> bool:
	return is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion()


# ------------------------------------------------------------------ the vehicle

func _on_changed(cell: Vector3i) -> void:
	_show_cell(cell)
	for side in _SIDES:
		_show_cell(cell + side)
	_refresh()


func _on_replaced() -> void:
	_cells.clear()
	_numbers.clear()
	for cell: Vector3i in design.blocks:
		if _is_seen(cell):
			_numbers[cell] = _cells.size()
			_cells.append(cell)
	_draw_all()
	centre()
	_refresh()


func _is_seen(cell: Vector3i) -> bool:
	if not design.blocks.has(cell):
		return false
	for side in _SIDES:
		if not design.blocks.has(cell + side):
			return true
	return false


func _draw_all() -> void:
	_picture.instance_count = maxi(256, nearest_po2(_cells.size() + 1))
	for i in _cells.size():
		_picture.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(_cells[i]) * VehicleDesign.GRID))
	_picture.visible_instance_count = _cells.size()


func _show_cell(cell: Vector3i) -> void:
	var seen := _is_seen(cell)
	if seen == _numbers.has(cell):
		return
	if seen:
		_numbers[cell] = _cells.size()
		_cells.append(cell)
		if _cells.size() > _picture.instance_count:
			_draw_all()
			return
		_picture.set_instance_transform(_cells.size() - 1, Transform3D(Basis.IDENTITY, Vector3(cell) * VehicleDesign.GRID))
	else:   # the last one takes its number
		var number: int = _numbers[cell]
		var last: Vector3i = _cells.pop_back()
		_numbers.erase(cell)
		if last != cell:
			_cells[number] = last
			_numbers[last] = number
			_picture.set_instance_transform(number, Transform3D(Basis.IDENTITY, Vector3(last) * VehicleDesign.GRID))
	_picture.visible_instance_count = _cells.size()


func drawn_count() -> int:
	return _cells.size()


## Looks at the whole vehicle.
func centre() -> void:
	var box := design.bounds()
	_focus = box.get_center()
	_distance = clampf(box.size.length() * 1.5 + 1.2, NEAREST, FURTHEST)


## Puts a block on a face: {cell, face} as find_along() gives it.
func place_on(aim: Dictionary) -> void:
	if aim.is_empty():
		return
	var cell: Vector3i = aim.cell + aim.face
	var problem := design.why_not(cell)
	if problem.is_empty():
		design.place(cell)
	else:
		say(problem)


func delete_at(aim: Dictionary) -> void:
	if not aim.is_empty() and not design.remove(aim.cell):
		say("The last block stays, so there is something to build on.")


# ------------------------------------------------------------------ new, save, load

func ask_new() -> void:
	_unless_unsaved("Start a new vehicle?", func() -> void: design.reset())


## Does it at once, or asks first what to do with changes that aren't saved.
func _unless_unsaved(title: String, action: Callable) -> void:
	if not design.unsaved:
		action.call()
		return
	_dialog = UiDialog.ask(_root, title, "The vehicle on the workbench has changes that aren't saved.",
		{"Save first": func() -> void: save(action), "Don't save": action})


## Saves; a vehicle without a name gets one first. `then` runs once it is saved.
func save(then := Callable()) -> void:
	if not design.name.is_empty():
		_write(then)
		return
	_dialog = UiDialog.ask_text(_root, "Save vehicle", "What is it called?", "", "Save", func(text: String) -> String:
		var title := Storage.clean_name(text)
		if title.is_empty():
			return "Enter a name."
		if not VehicleLibrary.find(title).is_empty():
			return "Another vehicle already has this name."
		design.name = title
		_write(then)
		return "")


func _write(then: Callable) -> void:
	var err := VehicleLibrary.save(design)
	if err != OK:
		say("Saving failed (%s)" % error_string(err))
		return
	VehicleLibrary.keep_current()
	_refresh()
	say("Saved")
	if then.is_valid():
		then.call()


func ask_load() -> void:
	var picker := VehiclePicker.new()
	picker.chosen.connect(func(folder: String) -> void:
		_unless_unsaved("Load another vehicle?", func() -> void:
			if not VehicleLibrary.load_into(design, folder):
				say("This vehicle can't be read.")))
	_dialog = picker
	_root.add_child(picker)


# ------------------------------------------------------------------ controls

## Everything pressed while the editor is open is for the editor, apart from the performance numbers.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	for always: StringName in [&"toggle_performance", &"toggle_performance_graphs"]:
		if InputActions.triggered(event, always):
			return
	if not _is_busy():
		_take(event)
	if not event is InputEventMouseMotion or _turning or _panning:
		get_viewport().set_input_as_handled()


func _take(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion and _turning:
		_yaw = wrapf(_yaw - motion.screen_relative.x * TURN, -PI, PI)
		_pitch = clampf(_pitch - motion.screen_relative.y * TURN, -LIMIT, LIMIT)
	elif motion and _panning:
		var metres := 2.0 * _distance * tan(deg_to_rad(_camera.fov * 0.5)) / maxf(_root.get_window().size.y, 1.0)
		_focus += _camera.basis * Vector3(-motion.screen_relative.x, motion.screen_relative.y, 0.0) * metres
		_eased.focus = _focus
	elif motion:
		return
	elif event.is_action_released(&"editor_turn"):
		_turning = false
	elif event.is_action_released(&"editor_pan"):
		_panning = false
	elif event.is_action_released(&"editor_delete"):
		if _deleting and not _delete_clicked and _delete_held < TAP:
			delete_at(_aim)
		_deleting = false
	elif InputActions.is_escape(event):
		close()
	elif InputActions.triggered(event, &"editor_delete"):
		_deleting = true
		_delete_held = 0.0
		_delete_clicked = false
	elif InputActions.triggered(event, &"editor_place"):
		# Where it was clicked; with a key, where the mouse is.
		_aim_at((event as InputEventMouse).position if event is InputEventMouse else get_viewport().get_mouse_position())
		if _deleting:
			_delete_clicked = true
			delete_at(_aim)
		else:
			place_on(_aim)
	elif InputActions.triggered(event, &"editor_turn"):
		_turning = true
	elif InputActions.triggered(event, &"editor_pan"):
		_panning = true
	elif InputActions.triggered(event, &"editor_zoom_in"):
		_distance = maxf(_distance / 1.18, NEAREST)
	elif InputActions.triggered(event, &"editor_zoom_out"):
		_distance = minf(_distance * 1.18, FURTHEST)
	elif InputActions.triggered(event, &"editor_centre"):
		centre()
	elif InputActions.triggered(event, &"undo", true):
		design.undo()
	elif InputActions.triggered(event, &"redo", true):
		design.redo()
	elif InputActions.triggered(event, &"quick_save"):
		save()


func _stop_moving() -> void:
	_turning = false
	_panning = false
	_deleting = false


func _process(delta: float) -> void:
	var playing := Game.state == Game.State.IN_GAME and not _is_busy()
	if not playing:
		_stop_moving()
	_delete_held += delta
	if playing and not Input.is_key_pressed(KEY_CTRL):   # Ctrl+S and the like don't move anything
		var way := Vector3(Input.get_axis(&"editor_left", &"editor_right"), Input.get_axis(&"editor_down", &"editor_up"),
			Input.get_axis(&"editor_forward", &"editor_back"))
		var fast := 3.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
		_focus += Basis(Vector3.UP, _yaw) * way * delta * fast * maxf(_distance * 0.7, 0.6)
	_focus = _focus.clampf(-VehicleDesign.REACH * VehicleDesign.GRID * 1.2, VehicleDesign.REACH * VehicleDesign.GRID * 1.2)
	var share := 1.0 - exp(-delta * 14.0)
	_eased.focus = (_eased.get("focus", _focus) as Vector3).lerp(_focus, share)
	_eased.distance = lerpf(_eased.get("distance", _distance), _distance, share)
	_place_camera()
	if playing and not _turning and not _panning and get_viewport().gui_get_hovered_control() == null:
		_aim_at(get_viewport().get_mouse_position())
	else:
		_aim = {}
	_show_aim()


func _place_camera() -> void:
	var turn := Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
	_camera.transform = Transform3D(turn, _eased.focus + turn.z * float(_eased.distance))


## Finds what is under a point of the screen.
func _aim_at(point: Vector2) -> void:
	var screen := get_viewport().get_visible_rect().size.max(Vector2.ONE)
	var pixel := point / screen * Vector2(_viewport.size)
	_aim = design.find_along(_camera.project_ray_origin(pixel), _camera.project_ray_normal(pixel))


func _show_aim() -> void:
	_outline.visible = not _aim.is_empty()
	if _aim.is_empty():
		return
	var cell: Vector3i = _aim.cell if _deleting else _aim.cell + _aim.face
	_outline.position = Vector3(cell) * VehicleDesign.GRID
	_outline.scale = Vector3.ONE * (1.04 if _deleting else 0.985)
	_outline_material.set_shader_parameter(&"color", DELETE_COLOR if _deleting else Color(1, 1, 1, 0.9))
	_outline_material.set_shader_parameter(&"fill", 0.4 if _deleting else 0.2)


# ------------------------------------------------------------------ interface

func say(text: String) -> void:
	_message.text = text
	if _message_tween:
		_message_tween.kill()
	_message.modulate.a = 1.0
	_message_tween = create_tween()
	_message_tween.tween_interval(1.8)
	_message_tween.tween_property(_message, "modulate:a", 0.0, 0.5)


func _refresh() -> void:
	_title.text = ("New vehicle" if design.name.is_empty() else design.name) + ("  (not saved)" if design.unsaved else "")
	_new.disabled = design.is_new()
	_undo.disabled = not design.can_undo()
	_redo.disabled = not design.can_redo()
	var size := design.bounds().size
	_facts.text = "%d %s  ·  %.1f m wide  ·  %.1f m high  ·  %.1f m long" % [design.blocks.size(),
		"block" if design.blocks.size() == 1 else "blocks", size.x, size.y, size.z]


func _show_settings() -> void:
	var chosen := str(Settings.get_value("interface", "editor_background"))
	_environment.background_color = BACKGROUNDS.get(chosen, BACKGROUNDS.light)
	_background.text = "Dark background" if chosen != "dark" else "Light background"
	_hint.visible = bool(Settings.get_value("interface", "show_controls_hint"))
	var key := InputActions.text
	_hint.text = "\n".join([
		"%s: Place  ·  %s: Delete (tap, or hold and click)" % [key.call(&"editor_place"), key.call(&"editor_delete")],
		"%s: Turn  ·  %s: Move  ·  %s / %s: Zoom  ·  %s: Show all" % [key.call(&"editor_turn"), key.call(&"editor_pan"),
			key.call(&"editor_zoom_in"), key.call(&"editor_zoom_out"), key.call(&"editor_centre")],
		"%s %s %s %s: Move  ·  %s / %s: Up / down  ·  %s / %s: Undo / redo  ·  Esc: Exit" % [key.call(&"editor_forward"), key.call(&"editor_left"),
			key.call(&"editor_back"), key.call(&"editor_right"), key.call(&"editor_up"), key.call(&"editor_down"), key.call(&"undo"), key.call(&"redo")],
	])


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_build_stage()

	var bar := PanelContainer.new()
	bar.theme_type_variation = &"TitleBlock"
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_root.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 10)
	bar.add_child(row)
	_title = Label.new()
	_title.theme_type_variation = &"Heading"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_title)
	_undo = _add_button(row, "Undo", func() -> void: design.undo())
	_redo = _add_button(row, "Redo", func() -> void: design.redo())
	_background = _add_button(row, "", func() -> void:
		Settings.set_value("interface", "editor_background", "light" if str(Settings.get_value("interface", "editor_background")) == "dark" else "dark"))
	_new = _add_button(row, "New vehicle", ask_new)
	_add_button(row, "Save", func() -> void: save())
	_add_button(row, "Load", ask_load)
	_add_button(row, "Exit", close)

	var corner := PanelContainer.new()
	corner.theme_type_variation = &"TextBlock"
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	corner.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 24)
	corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_root.add_child(corner)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	corner.add_child(column)
	_facts = Label.new()
	_facts.theme_type_variation = &"Body"
	column.add_child(_facts)
	_hint = Label.new()
	_hint.theme_type_variation = &"Caption"
	column.add_child(_hint)

	_message = Label.new()
	_message.theme_type_variation = &"Heading"
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_message.add_theme_constant_override(&"shadow_offset_y", 2)
	_message.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 130)
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.modulate.a = 0.0
	_root.add_child(_message)


func _add_button(row: Container, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.theme_type_variation = &"SmallButton"
	button.text = text
	button.activated.connect(action)
	row.add_child(button)
	return button


func _build_stage() -> void:
	var holder := SubViewportContainer.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.stretch = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(holder)
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.handle_input_locally = false
	holder.add_child(_viewport)
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_COLOR
	var world_environment := WorldEnvironment.new()
	world_environment.environment = _environment
	_viewport.add_child(world_environment)
	_camera = Camera3D.new()
	_camera.fov = 50.0
	_camera.near = 0.02
	_camera.far = 500.0
	_viewport.add_child(_camera)

	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * VehicleDesign.GRID
	_picture = MultiMesh.new()
	_picture.transform_format = MultiMesh.TRANSFORM_3D
	_picture.mesh = mesh
	var material := ShaderMaterial.new()
	material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
	material.set_shader_parameter(&"grid", VehicleDesign.GRID)
	var blocks := MultiMeshInstance3D.new()
	blocks.multimesh = _picture
	blocks.material_override = material
	blocks.custom_aabb = AABB(Vector3.ONE * -60.0, Vector3.ONE * 120.0)   # it changes with every block
	_viewport.add_child(blocks)

	_outline_material = ShaderMaterial.new()
	_outline_material.shader = preload("res://assets/shaders/vehicle_outline.gdshader")
	_outline_material.set_shader_parameter(&"half_side", VehicleDesign.GRID * 0.5)
	_outline = MeshInstance3D.new()
	_outline.mesh = mesh
	_outline.material_override = _outline_material
	_outline.visible = false
	_viewport.add_child(_outline)
