class_name VehicleEditorUi
extends Control
## The vehicle editor on the screen: the bar at the top, the hotbar, the tools on the right, the
## part's or body's options on the left, the keys in the bottom-left corner and the messages, over
## the stage. It only shows things and passes on what is clicked (VehicleEditor). None of its
## buttons takes the keyboard: keys are for building.

const NAME_LENGTH := 32            # letters of the name shown before it is cut short
const READOUT_TIME := 2.0          # seconds the hotbar says what was chosen with a key

var stage := EditorStage.new()
var icons := PartIcons.new()
var inventory: PartInventory
var tools := EditorToolPanel.new()
var part_panel := EditorPartPanel.new()
var logic_view := EditorLogicView.new()
var settings_panel := PanelContainer.new()
var people := EditorPeoplePanel.new()
var chat := EditorChat.new()          # of those who build together
var hints := KeyHints.new("show_editor_hint")

var _editor: VehicleEditor
var _title := Label.new()
var _not_saved := Label.new()
var _spawn: UiButton
var _new: UiButton
var _save: UiButton
var _save_as: UiButton
var _load: UiButton
var _people_button: Button
var _question := PanelContainer.new()   # an invitation and the like
var _undo: UiButton
var _redo: UiButton
var _size := Label.new()
var _message := Label.new()
var _message_tween: Tween
var _slots: Array[PartSlot] = []
var _readout := Label.new()
var _readout_tween: Tween
var _variants: PartVariants
var _shown_settings: Array[Callable] = []   # show the settings in their panel


func _init(editor: VehicleEditor) -> void:
	_editor = editor
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for view: SubViewport in [stage, stage.overlay]:   # the overlay over the vehicle
		var holder := SubViewportContainer.new()
		holder.set_anchors_preset(Control.PRESET_FULL_RECT)
		holder.stretch = true
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(holder)
		holder.add_child(view)
	add_child(logic_view)
	add_child(icons)
	_build_texts()
	_build_top()
	_build_hotbar()
	_build_tools()
	_build_settings()
	part_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	part_panel.position = Vector2(20, 190)
	part_panel.above = hints
	add_child(part_panel)
	add_child(hints)
	people.visible = false
	add_child(people)
	_put_top_right(people)
	add_child(chat)
	chat.place_in_corner()
	_question.theme_type_variation = &"TitleBlock"
	_question.visible = false
	add_child(_question)
	_question.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 190)
	_question.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_question.grow_vertical = Control.GROW_DIRECTION_BEGIN
	inventory = PartInventory.new(icons)
	inventory.visible = false
	inventory.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	inventory.grow_horizontal = Control.GROW_DIRECTION_BOTH
	inventory.grow_vertical = Control.GROW_DIRECTION_BOTH
	inventory.chosen.connect(func(id: StringName) -> void:
		_editor.choose_part(id)
		_editor.show_inventory(false))
	inventory.program_chosen.connect(func(data: Dictionary) -> void:
		_editor.choose_program(data)
		_editor.show_inventory(false))
	add_child(inventory)
	_variants = PartVariants.new(icons)
	add_child(_variants)


# ------------------------------------------------------------------ what it shows

func say(text: String) -> void:
	_message.text = text
	if _message_tween:
		_message_tween.kill()
	_message.modulate.a = 1.0
	_message_tween = create_tween()
	_message_tween.tween_interval(1.5 + text.length() * 0.035)
	_message_tween.tween_property(_message, "modulate:a", 0.0, 0.5)


func show_design(design: VehicleDesign) -> void:
	var visiting := _editor.is_visiting()
	_new.disabled = visiting or design.is_new()
	_load.disabled = visiting
	for button in [_save, _save_as]:
		button.disabled = design.locked
	_spawn.disabled = design.locked
	var full := "New Vehicle" if design.name.is_empty() else design.name
	if visiting:
		full = "%s  (%s's%s)" % [design.name, Net.member_name(_editor.sharing.visit.host), ", view only" if design.locked else ""]
	_title.text = full if full.length() <= NAME_LENGTH else full.left(NAME_LENGTH - 1) + "…"
	_title.tooltip_text = full
	_not_saved.visible = not visiting and design.unsaved
	_undo.disabled = design.locked or not design.build.can_undo()
	_redo.disabled = design.locked or not design.build.can_redo()
	show_size(design)


## The size of the vehicle (x, y, z in metres) and how many parts; while dragging, of the drag.
## The size of the vehicle, or with `count` >= 0 of what is being dragged out: metres, and in
## brackets blocks (cells).
func show_size(design: VehicleDesign, dragged := Vector3i.ZERO, count := -1) -> void:
	var cells := dragged
	if count < 0:
		cells = design.build.get_high() - design.build.get_low() + Vector3i.ONE if design.build.get_count() > 0 else Vector3i.ZERO
	_size.text = size_text(cells)


static func size_text(cells: Vector3i) -> String:
	var metres := Vector3(cells) * VehicleDesign.GRID
	return "x %.1f (%d)   y %.1f (%d)   z %.1f (%d) m" % [metres.x, cells.x, metres.y, cells.y, metres.z, cells.z]


func show_tool(tool: int, mirror_menu: bool, paint_menu: bool, part: StringName, shift: Vector3i) -> void:
	tools.show_tool(tool, mirror_menu, paint_menu)
	tools.say_where(shift)
	var placing := tool == VehicleEditor.Tool.PLACE
	for slot in _slots:
		slot.set_chosen(placing and not slot.id.is_empty() and slot.id == part)


func show_settings() -> void:
	var bar: Array = Settings.get_value("editor", "hotbar")
	for i in _slots.size():
		var id := PartCatalog.catalog_id(StringName(str(bar[i]))) if i < bar.size() else &""   # (kept by a version that had other parts)
		_slots[i].set_part(id if PartCatalog.PARTS.has(id) else &"")
	for show_setting in _shown_settings:
		show_setting.call()


## The keys for what is being done (the tool in use).
func show_hints(tool: int, pasting: bool) -> void:
	var key := InputActions.text
	var turn := "%s / %s / %s" % [key.call(&"editor_rotate_x"), key.call(&"editor_rotate_y"), key.call(&"editor_rotate_z")]
	var flip := "%s / %s / %s" % [key.call(&"editor_flip_x"), key.call(&"editor_flip_y"), key.call(&"editor_flip_z")]
	var lines: Array = []
	match tool:
		VehicleEditor.Tool.PLACE:
			lines = [[key.call(&"editor_place"), "Place; drag for a line or an area (Shift: a box)"],
				[turn, "Turn the part (Shift: the other way)"], [flip, "Mirror the part"],
				[key.call(&"editor_pick_color"), "Take the part under the mouse"],
				["%s / %s" % [key.call(&"editor_previous_size"), key.call(&"editor_next_size")], "Other sizes of the part"],
				["%s / 1-0" % key.call(&"editor_inventory"), "Parts, hotbar"]]
			if tools.made_of != 0:
				lines.append([key.call(&"editor_material"), "New parts are %s (Material tool)" % PartCatalog.MATERIALS[tools.made_of][0]])
		VehicleEditor.Tool.DELETE:
			lines = [[key.call(&"editor_place"), "Delete; drag over parts for many"], [key.call(&"editor_delete"), "Stop deleting"]]
		VehicleEditor.Tool.PAINT:
			lines = [[key.call(&"editor_place"), "Paint"], [key.call(&"editor_pick_color"), "Take the color of a face"], [key.call(&"editor_paint"), "Close"]]
		VehicleEditor.Tool.LOGIC:
			lines = [[key.call(&"editor_place"), "Drag between an output (right) and an input (left) to link them; drag a linked input to move it"],
				["Shift + " + key.call(&"editor_place"), "Move all of an output's links"],
				[key.call(&"editor_pick_color"), "Hold a link while Ctrl is held: click rings in turn"], [key.call(&"editor_logic"), "Close"]]
		VehicleEditor.Tool.TUNE:
			lines = [[key.call(&"editor_place"), "Choose a part"], [key.call(&"editor_tune"), "Close"]]
		VehicleEditor.Tool.BODIES:
			lines = [[key.call(&"editor_place"), "Choose a body"], [key.call(&"editor_bodies"), "Close"]]
		VehicleEditor.Tool.SELECT:
			if pasting:
				lines = [[key.call(&"editor_place"), "Drag the copy or an arrow to move it; click outside it to place it"], [turn, "Turn it"], [flip, "Mirror it"],
					["Esc", "Stop pasting"]]
			else:
				lines = [[key.call(&"editor_place"), "Select; Ctrl: one part, Shift: add or leave out"],
					["%s / %s / %s" % [key.call(&"editor_copy"), key.call(&"editor_cut"), key.call(&"editor_paste")], "Copy, cut, paste"],
					[key.call(&"editor_clear_selection"), "Delete the selection"]]
		VehicleEditor.Tool.MOVE:
			lines = [[key.call(&"editor_place"), "Drag an arrow"], [key.call(&"editor_move_tool"), "Close"]]
		VehicleEditor.Tool.MATERIAL:
			lines = [[key.call(&"editor_place"), "Make a part of the material; drag over parts for many"],
				[key.call(&"editor_pick_color"), "Take the material of a part"], [key.call(&"editor_material"), "Close"]]
		VehicleEditor.Tool.VOLUMES:
			lines = [[key.call(&"editor_place"), "Show the space under the mouse on the left, to choose its kind"], [key.call(&"editor_volumes"), "Close"]]
		VehicleEditor.Tool.STRETCH:
			lines = [[key.call(&"editor_place"), "Choose a part, then drag one of its flat sides"], ["Esc", "Let the part go"],
				[key.call(&"editor_stretch"), "Close"]]
	var keys := "%s%s%s%s %s %s" % [key.call(&"editor_forward"), key.call(&"editor_left"), key.call(&"editor_back"), key.call(&"editor_right"),
		key.call(&"editor_up"), key.call(&"editor_down")]
	if EditorCamera.orbit_mode():
		lines.append_array([["%s / %s / %s" % [key.call(&"editor_look"), key.call(&"editor_orbit"), key.call(&"editor_pan")], "Look, pan, orbit"],
			[keys, "Closer, around, over (%s: slowly)" % key.call(&"editor_slow")]])
	else:
		lines.append_array([["%s / %s / %s" % [key.call(&"editor_look"), key.call(&"editor_orbit"), key.call(&"editor_pan")], "Look, orbit, pan"],
			[keys, "Fly (%s: slowly)" % key.call(&"editor_slow")]])
	lines.append_array([
		["%s / %s / %s" % [key.call(&"undo"), key.call(&"redo"), key.call(&"editor_centre")], "Undo, redo, focus on build"],
		["%s / Esc" % key.call(&"editor_spawn"), "Spawn, exit"],
	])
	hints.set_hints(lines)


func slot_part(number: int) -> StringName:
	return _slots[number].id


## Says over the hotbar what is in a slot; for a while, unless `stay`.
func show_readout(id: StringName, stay := false) -> void:
	_readout.text = PartCatalog.short_title(id)
	if _readout_tween:
		_readout_tween.kill()
	_readout.modulate.a = 1.0 if not id.is_empty() else 0.0
	if not stay:
		_readout_tween = create_tween()
		_readout_tween.tween_interval(READOUT_TIME)
		_readout_tween.tween_property(_readout, "modulate:a", 0.0, 0.6)


## Nothing left of the last time the editor was open.
func clear() -> void:
	close_panels()
	part_panel.close()
	_variants.hide_now()
	if _message_tween:
		_message_tween.kill()
	_message.modulate.a = 0.0
	_readout.modulate.a = 0.0


## The panels at the top right and the inventory.
func close_panels() -> void:
	inventory.visible = false
	settings_panel.visible = false
	people.visible = false


## Whether the inventory or a panel at the top (settings, people) is open.
func any_panel_open() -> bool:
	return inventory.visible or settings_panel.visible or people.visible


## Who builds along, and what somebody asks: an invitation, or whether to go back to one.
func show_sharing() -> void:
	var sharing := _editor.sharing
	people.sharing = sharing
	chat.set_sharing(sharing if _editor.visible else null)
	chat.refresh()
	if people.visible:
		people.refresh()
	_question.visible = false
	_people_button.modulate = Color.WHITE
	if sharing == null or not sharing.is_possible():
		return
	if not sharing.companions().is_empty():
		_people_button.modulate = UI.palette.highlight
	if not sharing.visit.is_empty() and sharing.visit.state == "away":
		var host: int = sharing.visit.host
		_ask("Go back to %s's vehicle?" % Net.member_name(host), "Go Back", sharing.join.bind(host), "Leave", sharing.leave)
	elif not sharing.invitations.is_empty():
		var host: int = sharing.invitations.keys()[0]
		_ask("%s invites you to build together: %s" % [Net.member_name(host), sharing.invitations[host]], "Join", sharing.join.bind(host), "No", sharing.refuse.bind(host))


func _ask(text: String, yes: String, on_yes: Callable, no: String, on_no: Callable) -> void:
	for old in _question.get_children():
		_question.remove_child(old)
		old.queue_free()
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	_question.add_child(row)
	var label := Label.new()
	label.theme_type_variation = &"Body"
	label.text = text
	row.add_child(label)
	_add_button(row, yes, on_yes)
	_add_button(row, no, on_no)
	_question.visible = true


# ------------------------------------------------------------------ making it

func _build_texts() -> void:
	var corner := PanelContainer.new()
	corner.theme_type_variation = &"TextBlock"
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	corner.position = Vector2(20, 96)
	add_child(corner)
	_size.theme_type_variation = &"Body"
	corner.add_child(_size)
	# Over it, shown when the mouse is on it: a click opens the vehicle report.
	var report := Button.new()
	report.text = "Vehicle Report"
	report.focus_mode = Control.FOCUS_NONE
	report.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.8))
	report.add_theme_constant_override(&"outline_size", 8)
	var grey := StyleBoxFlat.new()
	grey.bg_color = Color(0.08, 0.09, 0.11, 0.78)
	grey.set_corner_radius_all(6)
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus"]:
		report.add_theme_stylebox_override(state, grey)
	report.modulate.a = 0.0
	report.mouse_entered.connect(func() -> void: report.modulate.a = 1.0)
	report.mouse_exited.connect(func() -> void: report.modulate.a = 0.0)
	report.pressed.connect(func() -> void: _editor.show_report())
	report.set_anchors_preset(Control.PRESET_FULL_RECT)
	corner.add_child(report)
	_message.add_theme_font_size_override(&"font_size", 24)
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_message.add_theme_constant_override(&"shadow_offset_y", 2)
	_message.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 170)
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_message.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_message.modulate.a = 0.0
	add_child(_message)


func _build_top() -> void:
	var bar := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = UI.palette.surface_strong
	style.border_color = UI.palette.border
	style.border_width_bottom = 2
	style.set_content_margin_all(14)
	bar.add_theme_stylebox_override(&"panel", style)
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 10)
	bar.add_child(row)
	_spawn = _add_button(row, "Spawn", _editor.spawn)
	_spawn.tooltip_text = "Places the vehicle in the world beyond the editor (%s)." % InputActions.text(&"editor_spawn")
	var leave := _add_button(row, "Exit", _editor.ask_close)
	leave.tooltip_text = "Back to the world (Esc)."
	var gap := Control.new()
	gap.custom_minimum_size.x = 12
	row.add_child(gap)
	_not_saved.text = "(not saved)"
	_not_saved.theme_type_variation = &"Body"
	_not_saved.add_theme_color_override(&"font_color", UI.palette.highlight)
	row.add_child(_not_saved)
	_title.theme_type_variation = &"Heading"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.mouse_filter = Control.MOUSE_FILTER_PASS   # for the whole name when it is cut short
	row.add_child(_title)
	_undo = _add_button(row, "Undo", func() -> void: _editor.undo())
	_redo = _add_button(row, "Redo", func() -> void: _editor.redo())
	_new = _add_button(row, "New Vehicle", _editor.ask_new)
	_save = _add_button(row, "Save", func() -> void: _editor.save())
	_save_as = _add_button(row, "Save As", _editor.save_as)
	_load = _add_button(row, "Load", _editor.ask_load)
	_people_button = _round_button("people", "Build together", func() -> void:
		var shown := people.visible
		_editor.close_tool_menus()
		close_panels()
		people.visible = not shown
		people.refresh())
	row.add_child(_people_button)
	row.add_child(_round_button("gear", "Editor settings", func() -> void:
		var shown := settings_panel.visible
		_editor.close_tool_menus()
		close_panels()
		settings_panel.visible = not shown))


func _build_hotbar() -> void:
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 6)
	_readout.theme_type_variation = &"Body"
	_readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_readout.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_readout.add_theme_constant_override(&"shadow_offset_y", 2)
	_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_readout.modulate.a = 0.0
	column.add_child(_readout)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override(&"separation", 6)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(bar)
	for i in VehicleEditor.SLOTS:
		var slot := PartSlot.new(icons, 84.0, str((i + 1) % 10))
		slot.takes_drops = true
		slot.pressed.connect(func() -> void: _editor.choose_slot(i))
		slot.dropped.connect(func(id: StringName, from: PartSlot) -> void:
			var other := _slots.find(from)
			var had := slot.id
			VehicleEditor.put_in_slot(i, id)
			if other >= 0 and other != i:   # from slot to slot: they change places
				VehicleEditor.put_in_slot(other, had))
		slot.hovered.connect(func(id: StringName) -> void:
			if inventory.visible:
				inventory.describe(id)
			if not id.is_empty():
				show_readout(id, true)
				if not _variants.is_for(slot) and not get_viewport().gui_is_dragging():
					_show_variants(i, slot))
		slot.mouse_exited.connect(func() -> void: show_readout(slot.id))
		bar.add_child(slot)
		_slots.append(slot)
	add_child(column)
	column.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 20)
	column.grow_horizontal = Control.GROW_DIRECTION_BOTH
	column.grow_vertical = Control.GROW_DIRECTION_BEGIN


## The other sizes of what is in a hotbar slot, above it: choosing one puts it there and picks it.
func _show_variants(number: int, slot: PartSlot) -> void:
	for connection in _variants.chosen.get_connections():
		_variants.chosen.disconnect(connection.callable)
	for connection in _variants.hovered.get_connections():
		_variants.hovered.disconnect(connection.callable)
	_variants.chosen.connect(func(id: StringName) -> void:
		VehicleEditor.put_in_slot(number, id)
		_editor.choose_part(id)
		show_readout(id))
	_variants.hovered.connect(func(id: StringName) -> void:
		show_readout(id, true)
		if inventory.visible:
			inventory.describe(id))
	_variants.show_for(slot.id, slot, true)


func _build_tools() -> void:
	add_child(tools)
	tools.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 20)
	tools.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tools.grow_vertical = Control.GROW_DIRECTION_BOTH
	tools.tool_chosen.connect(_editor.toggle_tool)
	tools.changed.connect(_editor.refresh_tools)
	tools.painting_wanted.connect(func() -> void:
		if _editor.tool != VehicleEditor.Tool.PAINT:
			_editor.set_tool(VehicleEditor.Tool.PAINT))
	tools.changed.connect(func() -> void: icons.set_tint(tools.color))
	icons.set_tint(tools.color)
	tools.centre_wanted.connect(_editor.put_in_the_middle)
	tools.clipboard_wanted.connect(_editor.use_clipboard)
	tools.plane_moving.connect(func(_axis: int) -> void: _editor.refresh_tools())
	part_panel.setting_changed.connect(_editor.change_setting)
	part_panel.primary_changed.connect(_editor.set_primary)
	part_panel.processor_wanted.connect(_editor.open_processor)
	part_panel.engine_wanted.connect(_editor.open_engine)
	part_panel.volume_kind_chosen.connect(_editor.set_volume_kind_of)


func _put_top_right(panel: Control) -> void:
	panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = -20
	panel.offset_right = -20
	panel.offset_top = 96


func _build_settings() -> void:
	settings_panel.theme_type_variation = &"TextBlock"
	settings_panel.visible = false
	add_child(settings_panel)
	_put_top_right(settings_panel)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(430, 0)
	column.add_theme_constant_override(&"separation", 12)
	settings_panel.add_child(column)
	var heading := Label.new()
	heading.text = "Editor Settings"
	column.add_child(heading)
	var caption := Label.new()
	caption.theme_type_variation = &"Body"
	caption.text = "Background"
	column.add_child(caption)
	var choice := HBoxContainer.new()
	choice.add_theme_constant_override(&"separation", 8)
	column.add_child(choice)
	for entry: Array in [["light", "Light Blue"], ["dark", "Dark Blue"], ["world", "Real World"]]:
		var button := _add_button(choice, entry[1], func() -> void: Settings.set_value("editor", "background", entry[0]))
		button.toggle_mode = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_shown_settings.append(func() -> void: button.set_pressed_no_signal(str(Settings.get_value("editor", "background")) == entry[0]))
	_add_switch(column, "Keep vehicle centered", "auto_centre",
		"On: the vehicle stays centered in front of the vehicle editor, just above the ground.\nOff: it stays in place as parts are added.",
		func() -> void: _editor.design.fixed = _editor.design.middle())
	_add_switch(column, "Orbit mode", "orbit",
		"On: W and S move closer to the point in the middle of the screen and further away, A and D go around it, Q and E over and under it. The middle mouse button pans.\nOff: the keys fly the camera the way it looks, and the middle mouse button orbits.",
		func() -> void: _editor.refresh_tools.call_deferred())
	_add_switch(column, "Show grid", "grid", "Thin lines on the borders of the blocks, on flat and sloping faces.")
	_add_switch(column, "Placement Indicators", "placement_indicators",
		"Arrows on servos, hinges and carriages for the way they move: one color for a positive angle or ahead (clockwise, right, up), another for the other way. Settings, Accessibility sets the colors. And thin blue lines on the edges of every glass part, to help place panes.")
	_add_switch(column, "Front and Back Marks", "front_and_back", "Shows which end of the vehicle and of the building area is the front.")
	_build_area_size(column)
	var steps := Label.new()
	steps.theme_type_variation = &"Body"
	column.add_child(steps)
	var slider := HSlider.new()
	slider.min_value = 20
	slider.max_value = 400
	slider.step = 10
	slider.focus_mode = Control.FOCUS_NONE
	slider.custom_minimum_size.y = 30
	slider.value_changed.connect(func(value: float) -> void: Settings.set_value("editor", "undo_steps", int(value)))
	_shown_settings.append(func() -> void:
		var value := int(Settings.get_value("editor", "undo_steps"))
		slider.set_value_no_signal(value)
		steps.text = "Undo Steps: %d" % value)
	column.add_child(slider)


## How large the building area of this vehicle editor is: each one has its own, for small or large vehicles.
func _build_area_size(column: Container) -> void:
	var title := Label.new()
	title.theme_type_variation = &"Body"
	title.text = "Building Area"
	column.add_child(title)
	var sliders: Array[HSlider] = []
	var values: Array[Label] = []
	for axis: int in [0, 2, 1]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 10)
		column.add_child(row)
		var name_of := Label.new()
		name_of.text = ["Width", "Height", "Length"][axis]
		name_of.theme_type_variation = &"Caption"
		name_of.custom_minimum_size.x = 64
		row.add_child(name_of)
		var slider := HSlider.new()
		slider.min_value = VehicleDesign.LEAST_AREA * VehicleDesign.GRID
		slider.max_value = VehicleDesign.AREA * VehicleDesign.GRID
		slider.step = 1.0
		slider.focus_mode = Control.FOCUS_NONE
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.value_changed.connect(func(value: float) -> void:
			var cells := _editor.design.area
			cells[axis] = roundi(value / VehicleDesign.GRID)
			_editor.area_wanted.emit(cells))
		row.add_child(slider)
		var said := Label.new()
		said.theme_type_variation = &"Caption"
		said.custom_minimum_size.x = 52
		said.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(said)
		sliders.append(slider)
		values.append(said)
	_shown_settings.append(func() -> void:
		if _editor.design == null:
			return
		var guest := Net.role == Net.Role.GUEST
		title.text = "Building Area (only the host changes it)" if guest else "Building Area"
		for i in 3:
			var metres: float = _editor.design.area[[0, 2, 1][i]] * VehicleDesign.GRID
			sliders[i].set_value_no_signal(metres)
			sliders[i].editable = not guest and _editor.station >= 0
			sliders[i].tooltip_text = "Each vehicle editor keeps its own size. The vehicle can't grow past it."
			values[i].text = "%d m" % roundi(metres))


func _add_switch(column: Container, text: String, key: String, tip: String, before := Callable()) -> void:
	var switch := CheckButton.new()
	switch.text = text
	switch.tooltip_text = tip
	switch.focus_mode = Control.FOCUS_NONE
	switch.toggled.connect(func(on: bool) -> void:
		if before.is_valid():
			before.call()
		Settings.set_value("editor", key, on))
	_shown_settings.append(func() -> void: switch.set_pressed_no_signal(bool(Settings.get_value("editor", key))))
	column.add_child(switch)


func _add_button(row: Container, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.text = text
	button.activated.connect(action)
	row.add_child(button)
	return button


func _round_button(icon: String, tip: String, action: Callable) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2.ONE * 54
	button.icon = UiIcons.get_icon(icon, UI.palette.text, 28)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.tooltip_text = tip
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = UI.palette.surface if state == &"normal" else UI.palette.surface_hover
		box.border_color = UI.palette.highlight if state.contains("pressed") else UI.palette.border if state == &"normal" else UI.palette.accent
		box.set_border_width_all(2)
		box.set_corner_radius_all(27)
		button.add_theme_stylebox_override(state, box)
	button.pressed.connect(action)
	return button
