class_name VehicleEditor
extends CanvasLayer
## Where vehicles are built, opened at a workbench (World). It covers the world, which goes on
## behind it; the character stands still meanwhile. Everything here happens only on this computer,
## so it costs a shared world nothing, and the vehicle on the workbench is the same in every world
## and on every server (VehicleLibrary.current()). Players who build together (SharedBuild) tell
## only one another; at somebody else's vehicle `design` is a copy of theirs.
##
## This is the tools and the files. The parts are in UnpBuild (C++, VehicleDesign.build), what is
## drawn in EditorStage, the camera in EditorCamera, buttons and panels in VehicleEditorUi.
## Nothing here uses the physics; spawn() hands the parts to Vehicles.

signal closed

enum Tool {BUILD, DELETE, PAINT, MOVE}

const TAP := 0.25            # seconds: the delete key held longer only lends the tool
const SAVE_AFTER := 2.0      # seconds without a change, then a saved vehicle saves itself
const SLOTS := 10
## Which way these parts point: they turn to stand on what they are put on.
const POINTING := {&"servo": Vector3i.UP, &"servo_3x3": Vector3i.UP, &"hinge": Vector3i.UP, &"hinge_3x3": Vector3i.UP,
	&"dial": Vector3i.UP, &"knob": Vector3i.UP, &"pipe_small": Vector3i.BACK, &"pipe_large": Vector3i.BACK}

var design: VehicleDesign
var stage: EditorStage
var view := EditorCamera.new()
var ui: VehicleEditorUi
var tool := Tool.BUILD
var part := &"block"

var _player: Player
var _hud: Control
var _area_frame: Callable          # () -> Transform3D: the area of this workbench in the scene
var _vehicles: Vehicles            # of the world around the workbench, or null
var sharing: SharedBuild           # building together, or null
var _spawning := false
var _dialog: Control               # a question or the list of vehicles over the editor

var _tool_before := Tool.BUILD
var _turn := 0                     # how the part is turned (0..23)
var _turned_by_hand := false       # else POINTING parts turn by themselves
var _aim := {}                     # UnpBuild.cast() under the mouse
var _delete_key := false           # the key is down
var _delete_held := 0.0
var _delete_used := false          # something was deleted while it was
var _drag_from: Variant = null     # the part where deleting began (UnpBuild.get_part())
var _drag_to: Variant = null
var _arrow := -1                   # dragged with the move tool
var _arrow_start := 0.0
var _shift_start := Vector3i.ZERO
var _place := Vector3.ZERO         # cell 0 in the area as shown, metres
var _to_draw := {}                 # chunks that have changed since the last frame
var _save_in := INF
var _backed_up := -INF             # when (seconds)
var _reminded := false


func _ready() -> void:
	layer = 30
	visible = false
	set_process(false)
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse())
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if visible and section in ["interface", "controls", "editor"]:
			_show_settings())


func _exit_tree() -> void:
	if visible:
		VehicleLibrary.keep_current()
		get_tree().root.disable_3d = false


func is_open() -> bool:
	return visible


func open(player: Player, hud: Control, area_frame := Callable(), vehicles: Vehicles = null, shared_build: SharedBuild = null) -> void:
	if visible:
		return
	if ui == null:
		ui = VehicleEditorUi.new(self)
		add_child(ui)
		stage = ui.stage
	sharing = shared_build
	if sharing:
		sharing.set_editing(true)
		sharing.changed.connect(_on_sharing_changed)
		sharing.notice.connect(ui.say)
		sharing.visit_began.connect(_begin_visit)
		sharing.visit_ended.connect(_end_visit)
	_player = player
	_hud = hud
	_area_frame = area_frame
	_vehicles = vehicles
	_player.active = false
	_hud.visible = false
	visible = true
	set_process(true)
	_use(VehicleLibrary.current())
	get_tree().root.disable_3d = true   # the world isn't drawn behind it
	set_tool(Tool.BUILD)
	_show_settings()
	ui.show_sharing()
	UI.push_focus_scope(ui)
	_update_mouse()


func close() -> void:
	if not visible:
		return
	if is_instance_valid(_dialog):
		_dialog.queue_free()
	_take_thumbnail()
	VehicleLibrary.keep_current()
	if sharing:
		sharing.changed.disconnect(_on_sharing_changed)
		sharing.notice.disconnect(ui.say)
		sharing.visit_began.disconnect(_begin_visit)
		sharing.visit_ended.disconnect(_end_visit)
		sharing.set_editing(false)
	_stop_moving()
	_use(null)
	ui.clear()
	stage.set_background("light", null)   # lets go of the world
	visible = false
	set_process(false)
	get_tree().root.disable_3d = false
	UI.pop_focus_scope(ui)
	UI.clear_focus()
	_hud.visible = true
	_player.active = true
	_player.update_mouse_mode()
	closed.emit()


func _update_mouse() -> void:
	if not visible:
		return
	if Game.state != Game.State.IN_GAME:
		_stop_moving()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _is_busy() -> bool:
	return _spawning or is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion()


func is_centred() -> bool:
	return bool(Settings.get_value("editor", "auto_centre"))


# ------------------------------------------------------------------ building together

func is_visiting() -> bool:
	return design != null and design != VehicleLibrary.current()


func _begin_visit() -> void:
	_take_thumbnail()
	VehicleLibrary.keep_current()
	ui.close_panels()
	_use(sharing.visit.design)


func _end_visit(reason: String) -> void:
	if is_visiting():
		_use(VehicleLibrary.current())
		ui.say((reason + ". " if not reason.is_empty() else "") + "This is your own vehicle again.")


func _on_sharing_changed() -> void:
	ui.show_sharing()
	_refresh()


## False, and says so, at a vehicle that may only be looked at.
func _may_change() -> bool:
	if design.locked:
		ui.say("You can only watch. %s hasn't unlocked this vehicle for building." % Net.member_name(sharing.visit.host))
	return not design.locked


# ------------------------------------------------------------------ the vehicle

## Shows this one from now on. Null: none, the editor closes.
func _use(which: VehicleDesign) -> void:
	if design:
		design.changed.disconnect(_on_changed)
		design.replaced.disconnect(_on_replaced)
	design = which
	if design:
		view.design = design
		design.changed.connect(_on_changed)
		design.replaced.connect(_on_replaced)
		_on_replaced()


func _on_changed(chunks: Array) -> void:
	for chunk: Vector3i in chunks:   # drawn once per frame, however many steps come in
		_to_draw[chunk] = true
	if is_visiting():
		pass   # its owner sees to the files
	elif design.file.is_empty():
		if not _reminded:
			_reminded = true
			ui.say("Not saved yet: %s saves it. From then on it saves itself." % InputActions.text(&"quick_save"))
	else:
		_back_up()
		_save_in = SAVE_AFTER
	_refresh()


func _on_replaced() -> void:
	_to_draw.clear()
	stage.show_all(design.build)
	design.fixed = design.middle()
	_place = Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID
	_save_in = INF
	_backed_up = -INF
	_reminded = false
	_drag_from = null
	view.show_all()
	_refresh()


func _draw_changes() -> void:
	if not _to_draw.is_empty():
		stage.show_chunks(design.build, _to_draw.keys())
		_to_draw.clear()


## Keeps how the saved vehicle was before it is changed.
func _back_up() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _backed_up > VehicleLibrary.BACKUP_EVERY:
		_backed_up = now
		VehicleLibrary.back_up(design.file)


## Where the chosen part would go for what is under the mouse: {at, shape, turn, on_joint, joint}.
func target_for(aim: Dictionary) -> Dictionary:
	var shape := PartCatalog.number_of(part)
	var side: Vector3i = aim.side
	var turn := _turn_for(side)
	var size := UnpBuild.get_shape_size(shape, turn)
	var at: Vector3i = aim.free
	for axis in 3:
		if side[axis] < 0:
			at[axis] -= size[axis] - 1
		elif side[axis] == 0 and size[axis] > 1:   # its middle where the mouse is
			at[axis] = roundi(aim.point[axis] / VehicleDesign.GRID - size[axis] * 0.5)
	var on: Dictionary = design.build.get_part(aim.part)
	return {"at": at, "shape": shape, "turn": turn,
		"on_joint": true if aim.moving else on.on_joint, "joint": aim.part if aim.moving else on.joint}


func _turn_for(side: Vector3i) -> int:
	if _turned_by_hand or not POINTING.has(part):
		return _turn
	return UnpBuild.turn_toward(POINTING[part], side, _turn)


## The same part on the other sides of the mirrors, itself first. Parts are {at, shape, turn, …}.
func mirrored(one: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = [one]
	var tools := ui.tools
	for axis in 3:
		if not tools.mirror[axis]:
			continue
		for other: Dictionary in out.duplicate():
			var image: Dictionary = other.duplicate()
			image.at[axis] = tools.mirror_at[axis] - other.at[axis] - UnpBuild.get_shape_size(other.shape, other.turn)[axis]
			image.turn = UnpBuild.get_mirrored_turn(other.shape, other.turn, axis)
			if image.has("paint_at"):
				image.paint_at = UnpBuild.get_mirrored_paint(other.shape, other.turn, axis, other.paint_at)
			if image.get("on_joint", false):
				image.joint[axis] = tools.mirror_at[axis] - other.joint[axis] - 1
			if not out.any(func(known: Dictionary) -> bool: return known.at == image.at):
				out.append(image)
	return out


func place_on(aim: Dictionary) -> void:
	if aim.is_empty():
		return
	var target := target_for(aim)
	var problem := design.build.why_not(target.at, target.shape, target.turn)
	if not problem.is_empty():
		ui.say(problem)
		return
	design.edit(func(build: UnpBuild) -> void:
		for one in mirrored(target):
			var joint: Dictionary = build.get_part(one.joint) if one.on_joint else {}
			var on_joint: bool = not joint.is_empty() and joint.at == one.joint and UnpBuild.is_joint(joint.shape)
			build.place(one.at, one.shape, one.turn, on_joint, one.joint, 0xFFFFFF))


## The parts in the box two of them span (or just the one), with their mirror images.
func parts_between(from: Dictionary, to: Dictionary) -> Array[Dictionary]:
	var out := {}
	var box := _box_of(from, to)
	var cells: Array = [from.at] if from.at == to.at else design.build.get_parts_in(box[0], box[1] - Vector3i.ONE)
	for at: Vector3i in cells:
		for image in mirrored(design.build.get_part(at)):
			var there: Dictionary = design.build.get_part(image.at)
			if not there.is_empty() and there.at == image.at:
				out[there.at] = there
	var list: Array[Dictionary] = []
	list.assign(out.values())
	return list


## The cells two parts span: [low, high (the first one outside)].
func _box_of(from: Dictionary, to: Dictionary) -> Array[Vector3i]:
	var from_end: Vector3i = from.at + UnpBuild.get_shape_size(from.shape, from.turn)
	var to_end: Vector3i = to.at + UnpBuild.get_shape_size(to.shape, to.turn)
	return [(from.at as Vector3i).min(to.at), from_end.max(to_end)]


func delete_parts(parts: Array[Dictionary]) -> void:
	if parts.is_empty():
		return
	if parts.size() >= design.build.get_count():
		ui.say("One part has to stay, so there is something to build on.")
		return
	design.edit(func(build: UnpBuild) -> void:
		for one in parts:
			build.remove(one.at))


func paint_at(aim: Dictionary) -> void:
	if not aim.is_empty():
		design.edit(_paint.bind(design.build.get_part(aim.part), aim.paint))


func _paint(build: UnpBuild, one: Dictionary, paint: int) -> void:
	var color := ui.tools.color
	var scope := ui.tools.scope
	match scope:
		"outside":
			build.paint_outside(color)
		"all":
			build.paint_all(color)
		"same":
			build.replace_color(one.paint[paint], color)
		_:
			one["paint_at"] = paint
			for image in mirrored(one):
				var there := build.get_part(image.at)
				if there.is_empty() or there.at != image.at or there.shape != image.shape or (there.turn != image.turn and scope == "face"):
					continue
				for i in there.paint.size():
					if scope == "part" or i == image.paint_at:
						build.set_paint(image.at, i, color)


func turn_part(axis: int, back: bool) -> void:
	if not _aim.is_empty():   # from how it is shown
		_turn = _turn_for(_aim.side)
	_turn = UnpBuild.turn_around(_turn, axis, back)
	_turned_by_hand = true


func choose_part(id: StringName) -> void:
	if not PartCatalog.PARTS.has(id):
		return
	if id != part:
		part = id
		_turned_by_hand = false
	set_tool(Tool.BUILD)


func choose_slot(number: int) -> void:
	var id := ui.slot_part(number)
	if id.is_empty():
		ui.say("This slot is empty. %s opens the parts." % InputActions.text(&"editor_inventory"))
	else:
		choose_part(id)


static func put_in_slot(number: int, id: StringName) -> void:
	var bar: Array = (Settings.get_value("editor", "hotbar") as Array).duplicate()
	bar.resize(SLOTS)
	bar[number] = str(id)
	Settings.set_value("editor", "hotbar", bar)


func set_tool(to: Tool) -> void:
	tool = to
	_drag_from = null
	_arrow = -1
	refresh_tools()


func toggle_mirror() -> void:
	if ui.tools.has_mirror():
		ui.tools.set_mirror([false, false, false])
	else:
		ui.tools.mirror_at = design.build.get_low() + design.build.get_high() + Vector3i.ONE
		ui.tools.set_mirror([true, false, false])
	refresh_tools()


# ------------------------------------------------------------------ into the world

## Makes the vehicle in the world where it stands at the workbench, and leaves the editor.
func spawn() -> void:
	if _is_busy() or _vehicles == null or not _area_frame.is_valid() or not _may_change():
		return
	_spawning = true
	_stop_moving()
	ui.close_panels()
	var over := CanvasLayer.new()   # not in the editor, which closes before the screen goes
	over.layer = layer + 1
	get_parent().add_child(over)
	var screen := LoadingScreen.new()
	screen.plan("vehicle", [[&"vehicle", "Building the vehicle", 0.3]])
	over.add_child(screen)
	await screen.fade(1.0)
	screen.begin(&"vehicle")
	var area := _area_frame
	var cell := Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID
	var problem: String = await _vehicles.spawn(design.name, design.build.to_bytes(),
		func() -> Transform3D: return area.call() * Transform3D(Basis(), cell),
		func() -> Vector3: return area.call() * Vector3(0.0, 0.5, VehicleDesign.FRONT * 0.5))
	screen.end(&"vehicle")
	_spawning = false
	if problem.is_empty():
		await screen.complete()
		close()
	else:
		ui.say(problem)
	await screen.fade(0.0)
	over.queue_free()


# ------------------------------------------------------------------ new, save, load

func ask_new() -> void:
	if is_visiting():
		return
	_leave_vehicle("Start a new vehicle?", func() -> void: design.reset())


## Does it at once, or asks first what to do with a vehicle that was never saved.
func _leave_vehicle(title: String, action: Callable) -> void:
	if not design.file.is_empty():
		_take_thumbnail()
		if design.unsaved and VehicleLibrary.save(design) != OK:
			ui.say("Saving this vehicle failed, so it stays here.")
			return
	if not design.unsaved:
		action.call()
		return
	_dialog = UiDialog.ask(ui, title, "The vehicle on the workbench hasn't been saved.",
		{"Save first": func() -> void: save(action), "Don't save": action})


## Saves; a vehicle without a name gets one first. `then` runs once it is saved.
func save(then := Callable()) -> void:
	if is_visiting():
		save_as()
	elif design.file.is_empty():
		_ask_name("Save vehicle", design.name, then)
	else:
		_write(then)


## Goes on with a copy under another name; the one so far stays as it is now.
func save_as() -> void:
	if is_visiting():
		if _may_change():
			_save_copy()
		return
	if not design.file.is_empty() and design.unsaved:
		VehicleLibrary.save(design)
	_ask_name("Save as a new vehicle", design.name, Callable())


## A copy of somebody else's vehicle among the own ones.
func _save_copy() -> void:
	_dialog = UiDialog.ask_text(ui, "Save a copy", "What is it called?", design.name, "Save", func(entered: String) -> String:
		var problem := _why_not_called(entered)
		if not problem.is_empty():
			return problem
		var copy := VehicleDesign.new()
		copy.name = Storage.clean_name(entered)
		if not copy.take_parts(design.build.to_bytes()) or VehicleLibrary.save(copy) != OK:
			return "Saving failed."
		_take_thumbnail(copy)
		ui.say("Saved among your own vehicles")
		return "")


func _why_not_called(entered: String) -> String:
	var chosen := Storage.clean_name(entered)
	if chosen.is_empty():
		return "Enter a name."
	return "" if VehicleLibrary.find(chosen).is_empty() else "Another vehicle already has this name."


func _ask_name(title: String, text: String, then: Callable) -> void:
	_dialog = UiDialog.ask_text(ui, title, "What is it called?", text, "Save", func(entered: String) -> String:
		var problem := _why_not_called(entered)
		if not problem.is_empty():
			return problem
		design.name = Storage.clean_name(entered)
		design.file = ""
		_write(then)
		return "")


func _write(then: Callable) -> void:
	_save_in = INF
	var err := VehicleLibrary.save(design)
	if err != OK:
		ui.say("Saving failed (%s)" % error_string(err))
		return
	VehicleLibrary.keep_current()
	_take_thumbnail()
	_refresh()
	ui.say("Saved")
	if then.is_valid():
		then.call()


## A picture of the vehicle that is shown, for the file of `of` (or its own).
func _take_thumbnail(of: VehicleDesign = null) -> void:
	var file := (of if of else design).file
	if file.is_empty():
		return
	_draw_changes()
	var path := VehicleLibrary.thumbnail_path(file)
	var image := await EditorStage.take_picture(get_parent(), stage.get_meshes(), design.bounds(), stage.get_plain_material())
	if image and DirAccess.make_dir_recursive_absolute(path.get_base_dir()) == OK:
		image.save_webp(path, true, 0.85)


func ask_load() -> void:
	if is_visiting():
		return
	var picker := VehiclePicker.new()
	picker.chosen.connect(func(file: String) -> void:
		_leave_vehicle("Load another vehicle?", func() -> void:
			if not VehicleLibrary.load_into(design, file):
				ui.say("This vehicle can't be read.")))
	picker.backup_chosen.connect(func(file: String, backup: String) -> void:
		_leave_vehicle("Load another vehicle?", func() -> void:
			if VehicleLibrary.load_backup(design, file, backup):
				_take_thumbnail()
				ui.say("The backup is back. How it was before is a backup now.")
			else:
				ui.say("This backup can't be read.")))
	picker.deleted.connect(func(file: String) -> void:
		if design.file == file:   # what is on the workbench stays, as one that was never saved
			design.file = ""
			design.name = ""
			design.unsaved = true
			_save_in = INF
			_refresh())
	_dialog = picker
	ui.add_child(picker)


# ------------------------------------------------------------------ controls

## Keys that menus would take for themselves otherwise (Tab).
func _input(event: InputEvent) -> void:
	if event is InputEventKey and _takes_input() and InputActions.triggered(event, &"editor_inventory"):
		show_inventory(not ui.inventory.visible)
		get_viewport().set_input_as_handled()


func _takes_input() -> bool:
	return visible and Game.state == Game.State.IN_GAME and not Game.is_transitioning() and not _is_busy()


## Everything pressed while the editor is open is for the editor, apart from the performance numbers.
func _unhandled_input(event: InputEvent) -> void:
	if not visible or Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	for always: StringName in [&"toggle_performance", &"toggle_performance_graphs"]:
		if InputActions.triggered(event, always):
			return
	if not _is_busy():
		_take(event)
	if not event is InputEventMouseMotion or not view.gesture.is_empty():
		get_viewport().set_input_as_handled()


func _take(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		view.take_motion(event.screen_relative, get_window().size.y)
	elif event.is_action_released(&"editor_look") or event.is_action_released(&"editor_orbit") or event.is_action_released(&"editor_pan"):
		view.end(get_viewport())
	elif event.is_action_released(&"editor_place"):
		_release()
	elif event.is_action_released(&"editor_delete"):
		if _delete_key and tool == Tool.DELETE and (_delete_used or _delete_held > TAP):
			set_tool(_tool_before)
		_delete_key = false
	elif InputActions.is_escape(event):
		_go_back()
	elif _take_camera(event) or _take_tool(event) or _take_part(event):
		pass
	elif InputActions.triggered(event, &"undo", true):
		if _may_change():
			design.undo()
	elif InputActions.triggered(event, &"redo", true):
		if _may_change():
			design.redo()
	elif InputActions.triggered(event, &"quick_save"):
		save()
	elif InputActions.triggered(event, &"editor_spawn"):
		spawn()


func _take_camera(event: InputEvent) -> bool:
	for entry: Array in [[&"editor_pan", "pan"], [&"editor_orbit", "orbit"], [&"editor_look", "look"]]:
		if InputActions.triggered(event, entry[0]):
			_drag_from = null
			_arrow = -1
			view.begin(entry[1], get_viewport())
			return true
	if InputActions.triggered(event, &"editor_zoom_in"):
		view.dash(1.0)
	elif InputActions.triggered(event, &"editor_zoom_out"):
		view.dash(-1.0)
	elif InputActions.triggered(event, &"editor_centre"):
		view.show_all()
	else:
		return false
	return true


func _take_tool(event: InputEvent) -> bool:
	if InputActions.triggered(event, &"editor_delete"):
		if tool == Tool.DELETE:
			set_tool(Tool.BUILD)
		else:
			_tool_before = tool
			set_tool(Tool.DELETE)
			_delete_key = true
			_delete_held = 0.0
			_delete_used = false
	elif InputActions.triggered(event, &"editor_place"):
		_press(event)
	elif InputActions.triggered(event, &"editor_paint"):
		set_tool(Tool.PAINT if tool != Tool.PAINT else Tool.BUILD)
	elif InputActions.triggered(event, &"editor_move_tool"):
		set_tool(Tool.MOVE if tool != Tool.MOVE else Tool.BUILD)
	elif InputActions.triggered(event, &"editor_mirror"):
		toggle_mirror()
	else:
		return false
	return true


func _take_part(event: InputEvent) -> bool:
	var axis := 0
	for action: StringName in [&"editor_rotate_x", &"editor_rotate_y", &"editor_rotate_z"]:
		if InputActions.triggered(event, action):
			turn_part(axis, (event as InputEventWithModifiers).shift_pressed)
			return true
		axis += 1
	for i in SLOTS:
		if InputActions.triggered(event, StringName("editor_slot_%d" % (i + 1))):
			choose_slot(i)
			return true
	return false


## What Esc closes first.
func _go_back() -> void:
	if ui.inventory.visible:
		show_inventory(false)
	elif ui.settings_panel.visible or ui.people.visible:
		ui.close_panels()
	elif _drag_from != null:
		_drag_from = null
	elif tool != Tool.BUILD:
		set_tool(Tool.BUILD)
	else:
		close()


func show_inventory(on: bool) -> void:
	view.end(get_viewport())
	ui.close_panels()
	ui.inventory.visible = on
	if on:
		ui.inventory.search.grab_focus()
		ui.inventory.search.select_all()
	else:
		UI.clear_focus()


func _press(event: InputEvent) -> void:
	# Where it was clicked; with a key, where the mouse is.
	var point: Vector2 = (event as InputEventMouse).position if event is InputEventMouse else get_viewport().get_mouse_position()
	UI.clear_focus()
	_aim = _find_aim(point)
	if tool != Tool.MOVE and not _aim.is_empty() and not _may_change():
		return
	match tool:
		Tool.BUILD:
			place_on(_aim)
		Tool.PAINT:
			if not (event as InputEventWithModifiers).ctrl_pressed:
				paint_at(_aim)
			elif not _aim.is_empty():
				ui.tools.set_color(design.build.get_part(_aim.part).paint[_aim.paint])
		Tool.DELETE:
			if not _aim.is_empty():
				_drag_from = design.build.get_part(_aim.part)
				_drag_to = _drag_from
		Tool.MOVE:
			_arrow = _arrow_under(point)
			if _arrow >= 0:
				_shift_start = design.shift
				_arrow_start = _along_arrow(point)


func _release() -> void:
	if _drag_from != null and tool == Tool.DELETE:
		_delete_used = true
		delete_parts(parts_between(_drag_from, _drag_to))
	_drag_from = null
	_arrow = -1


# ------------------------------------------------------------------ the move tool

func _arrows_at() -> Vector3:
	return design.bounds().get_center()


## Which arrow is under a point of the screen: 0..2, or -1.
func _arrow_under(point: Vector2) -> int:
	var at := _arrows_at()
	var length := stage.arrow_length(at)
	var best := -1
	var nearest := 22.0
	for axis in 3:
		var tip := Vector3.ZERO
		tip[axis] = length
		var on_line := Geometry2D.get_closest_point_to_segment(point, _to_screen(at + tip * 0.15), _to_screen(at + tip))
		if on_line.distance_to(point) < nearest:
			nearest = on_line.distance_to(point)
			best = axis
	return best


## How far along the dragged arrow's line the mouse is, in the area (metres).
func _along_arrow(point: Vector2) -> float:
	var ray := _ray(point)
	var line := _arrows_at() + _place
	var way := Vector3.ZERO
	way[_arrow] = 1.0
	var points := Geometry3D.get_closest_points_between_segments(line - way * 400.0, line + way * 400.0, ray[0] + _place, ray[0] + _place + ray[1] * 800.0)
	return points[0][_arrow]


func _drag_arrow(point: Vector2) -> void:
	var wanted := _shift_start
	wanted[_arrow] += roundi((_along_arrow(point) - _arrow_start) / VehicleDesign.GRID)
	if wanted != design.shift:
		design.move_by(wanted - design.shift)
		_after_moving()


func _after_moving() -> void:
	design.settle(is_centred())
	# The vehicle moves and the camera stays, so in the vehicle's frame the camera moves back.
	var now := Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID
	view.shift(_place - now)
	_place = now
	if not design.file.is_empty():
		_save_in = SAVE_AFTER
	ui.tools.say_where(design.shift)
	_refresh()


func put_in_the_middle() -> void:
	design.fixed = design.middle()
	design.move_by(-design.shift)
	_after_moving()


# ------------------------------------------------------------------ every frame

func _stop_moving() -> void:
	view.end(get_viewport())
	_drag_from = null
	_arrow = -1
	if _delete_key:
		_delete_key = false
		set_tool(_tool_before)


func _process(delta: float) -> void:
	var playing := _takes_input()
	if not playing:
		_stop_moving()
	_delete_held += delta
	_save_in -= delta
	if _save_in <= 0.0:
		_save_in = INF
		if VehicleLibrary.save(design) != OK:
			ui.say("Saving failed. Is the disk full?")
		_refresh()
	# Ctrl+S and the like don't move anything, nor does typing in the search.
	view.step(delta, playing and not Input.is_key_pressed(KEY_CTRL) and get_viewport().gui_get_focus_owner() == null)
	if _arrow < 0:
		_place = _place.lerp(Vector3(design.place_in_area(is_centred())) * VehicleDesign.GRID, 1.0 - exp(-delta * 10.0))
	_draw_changes()
	stage.camera.transform = view.get_transform()
	if sharing:
		sharing.camera = stage.camera.transform
		stage.show_others(sharing.looks, delta)
	stage.place(_place, _area_frame.call() if _area_frame.is_valid() else Transform3D.IDENTITY)
	var point := get_viewport().get_mouse_position()
	_aim = _find_aim(point) if playing and view.gesture.is_empty() and get_viewport().gui_get_hovered_control() == null else {}
	if _arrow >= 0:
		_drag_arrow(point)
	_show_aim(point)


## From and way of what is under a point of the screen, in the vehicle's frame.
func _ray(point: Vector2) -> Array[Vector3]:
	var screen := get_viewport().get_visible_rect().size.max(Vector2.ONE)
	var pixel := point / screen * Vector2(stage.size)
	var into := stage.frame.global_transform.affine_inverse()
	return [into * stage.camera.project_ray_origin(pixel), into.basis * stage.camera.project_ray_normal(pixel)]


func _to_screen(at: Vector3) -> Vector2:
	return stage.camera.unproject_position(stage.frame.global_transform * at) / Vector2(stage.size) * get_viewport().get_visible_rect().size


func _find_aim(point: Vector2) -> Dictionary:
	var ray := _ray(point)
	return design.build.cast(ray[0], ray[1])


func _show_aim(point: Vector2) -> void:
	var marked: Array[Dictionary] = []
	var color := EditorStage.GHOST
	var fill := 0.35
	var box: Array[Vector3i] = [Vector3i.ZERO, Vector3i.ZERO]
	if tool == Tool.DELETE:
		color = EditorStage.DELETE
		fill = 0.6
		if _drag_from != null:
			if not _aim.is_empty():
				_drag_to = design.build.get_part(_aim.part)
			marked = parts_between(_drag_from, _drag_to)
			if _drag_to.at != _drag_from.at:
				box = _box_of(_drag_from, _drag_to)
		elif not _aim.is_empty():
			var one := design.build.get_part(_aim.part)
			marked = parts_between(one, one)
	elif tool == Tool.BUILD and not _aim.is_empty():
		var target := target_for(_aim)
		if not design.build.why_not(target.at, target.shape, target.turn).is_empty():
			color = EditorStage.REFUSED
		marked = mirrored(target)
	elif tool == Tool.PAINT and not _aim.is_empty():
		color = Color.hex((ui.tools.color << 8) | 0xFF)
		fill = 0.0
		marked = [design.build.get_part(_aim.part)]
	stage.show_parts(marked, color, fill)
	stage.show_box(box[0], box[1])
	if tool == Tool.MOVE:
		stage.show_arrows(true, _arrows_at(), _arrow if _arrow >= 0 else _arrow_under(point))
	else:
		stage.show_arrows(false)


# ------------------------------------------------------------------ what the interface shows

func _refresh() -> void:
	ui.show_design(design)
	_show_mirror()


func _show_mirror() -> void:
	var planes: Array = [null, null, null]
	for axis in 3:
		if ui.tools.mirror[axis]:
			planes[axis] = ui.tools.mirror_at[axis] * 0.5 * VehicleDesign.GRID
	stage.show_mirror(planes, design.bounds())


func refresh_tools() -> void:
	ui.show_tool(tool, part, design.shift)
	_show_mirror()


func _show_settings() -> void:
	stage.set_background(str(Settings.get_value("editor", "background")), _player.camera if _area_frame.is_valid() else null)
	ui.show_settings()
	refresh_tools()
