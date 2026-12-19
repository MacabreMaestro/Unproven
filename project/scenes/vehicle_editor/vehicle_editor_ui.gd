class_name VehicleEditorUi
extends Control
## The vehicle editor on the screen: the bar at the top, the hotbar, the bar of tools, the panels and
## the messages, over the stage. It only shows things and passes on what is clicked (VehicleEditor).
## None of its buttons takes the keyboard: keys are for building.

var stage := EditorStage.new()
var icons := PartIcons.new()
var inventory: PartInventory
var tools := EditorToolPanel.new()
var settings_panel := PanelContainer.new()

var _editor: VehicleEditor
var _title := Label.new()
var _new: UiButton
var _undo: UiButton
var _redo: UiButton
var _facts := Label.new()
var _hint := Label.new()
var _message := Label.new()
var _message_tween: Tween
var _tool_buttons := {}            # VehicleEditor.Tool or "mirror" -> Button
var _slots: Array[PartSlot] = []
var _shown_settings: Array[Callable] = []   # show the settings in their panel


func _init(editor: VehicleEditor) -> void:
	_editor = editor
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var holder := SubViewportContainer.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.stretch = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	holder.add_child(stage)
	add_child(icons)
	_build_texts()
	_build_top()
	_build_hotbar()
	_build_tools()
	_build_settings()
	inventory = PartInventory.new(icons)
	inventory.visible = false
	inventory.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	inventory.grow_horizontal = Control.GROW_DIRECTION_BOTH
	inventory.grow_vertical = Control.GROW_DIRECTION_BOTH
	inventory.chosen.connect(func(id: StringName) -> void:
		_editor.choose_part(id)
		_editor.show_inventory(false))
	add_child(inventory)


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
	_title.text = ("New vehicle" if design.name.is_empty() else design.name) + ("  (not saved)" if design.file.is_empty() and design.unsaved else "")
	_new.disabled = design.is_new()
	_undo.disabled = not design.build.can_undo()
	_redo.disabled = not design.build.can_redo()
	var size_now := design.bounds().size
	var count := design.build.get_count()
	_facts.text = "%d %s  ·  %.1f m wide  ·  %.1f m high  ·  %.1f m long" % [count, "part" if count == 1 else "parts", size_now.x, size_now.y, size_now.z]


func show_tool(tool: VehicleEditor.Tool, part: StringName, shift: Vector3i) -> void:
	for kind: Variant in _tool_buttons:
		(_tool_buttons[kind] as Button).set_pressed_no_signal(tools.has_mirror() if kind is String else kind == tool)
	tools.show_for(tool == VehicleEditor.Tool.PAINT, tool == VehicleEditor.Tool.MOVE)
	tools.say_where(shift)
	for slot in _slots:
		slot.set_chosen(tool == VehicleEditor.Tool.BUILD and slot.id == part)


func show_settings() -> void:
	var bar: Array = Settings.get_value("editor", "hotbar")
	for i in _slots.size():
		var id := StringName(str(bar[i])) if i < bar.size() else &""
		_slots[i].set_part(id if PartCatalog.PARTS.has(id) else &"")
	for show_setting in _shown_settings:
		show_setting.call()
	_hint.visible = bool(Settings.get_value("interface", "show_controls_hint"))
	var key := InputActions.text
	_hint.text = "\n".join([
		"%s: Parts  ·  %s: Place  ·  %s / %s / %s: Rotate part" % [key.call(&"editor_inventory"), key.call(&"editor_place"),
			key.call(&"editor_rotate_y"), key.call(&"editor_rotate_x"), key.call(&"editor_rotate_z")],
		"%s: Delete (tap or hold, drag for many)  ·  %s: Color" % [key.call(&"editor_delete"), key.call(&"editor_paint")],
		"%s: Look  ·  %s: Orbit  ·  %s: Pan  ·  %s: Show all" % [key.call(&"editor_look"), key.call(&"editor_orbit"), key.call(&"editor_pan"), key.call(&"editor_centre")],
		"%s%s%s%s, %s / %s: Fly (%s: slowly)" % [key.call(&"editor_forward"), key.call(&"editor_left"),
			key.call(&"editor_back"), key.call(&"editor_right"), key.call(&"editor_up"), key.call(&"editor_down"), key.call(&"editor_slow")],
		"%s: Spawn  ·  %s / %s: Undo / redo  ·  Esc: Exit" % [key.call(&"editor_spawn"), key.call(&"undo"), key.call(&"redo")],
	])


func slot_part(number: int) -> StringName:
	return _slots[number].id


func close_panels() -> void:
	inventory.visible = false
	settings_panel.visible = false


# ------------------------------------------------------------------ making it

func _build_texts() -> void:
	var corner := PanelContainer.new()
	corner.theme_type_variation = &"TextBlock"
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	corner.position = Vector2(20, 112)
	add_child(corner)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	corner.add_child(column)
	_facts.theme_type_variation = &"Body"
	column.add_child(_facts)
	_hint.theme_type_variation = &"Caption"
	column.add_child(_hint)
	_message.add_theme_font_size_override(&"font_size", 24)
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_message.add_theme_constant_override(&"shadow_offset_y", 2)
	_message.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 130)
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
	_add_button(row, "Spawn", _editor.spawn).tooltip_text = "Puts the vehicle into the world"
	_title.theme_type_variation = &"Heading"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_title)
	_undo = _add_button(row, "Undo", func() -> void: _editor.design.undo())
	_redo = _add_button(row, "Redo", func() -> void: _editor.design.redo())
	_new = _add_button(row, "New vehicle", _editor.ask_new)
	_add_button(row, "Save", func() -> void: _editor.save())
	_add_button(row, "Save as", _editor.save_as)
	_add_button(row, "Load", _editor.ask_load)
	_add_button(row, "Exit", _editor.close)
	row.add_child(_round_button("gear", "Workbench settings", func() -> void:
		var shown := settings_panel.visible
		close_panels()
		settings_panel.visible = not shown))


func _build_hotbar() -> void:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override(&"separation", 6)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
				inventory.describe(id))
		bar.add_child(slot)
		_slots.append(slot)
	add_child(bar)
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 20)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN


func _build_tools() -> void:
	var side := HBoxContainer.new()
	side.add_theme_constant_override(&"separation", 12)
	side.alignment = BoxContainer.ALIGNMENT_END
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(side)
	side.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 20)
	side.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	side.grow_vertical = Control.GROW_DIRECTION_BOTH
	tools.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tools.changed.connect(_editor.refresh_tools)
	tools.centre_wanted.connect(_editor.put_in_the_middle)
	side.add_child(tools)
	var bar := VBoxContainer.new()
	bar.add_theme_constant_override(&"separation", 8)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.add_child(bar)
	for entry: Array in [[VehicleEditor.Tool.BUILD, "cube", "Build", &""], [VehicleEditor.Tool.DELETE, "delete", "Delete", &"editor_delete"],
			[VehicleEditor.Tool.PAINT, "paint", "Color", &"editor_paint"], [VehicleEditor.Tool.MOVE, "move", "Move the vehicle", &"editor_move_tool"],
			["mirror", "mirror", "Mirror", &"editor_mirror"]]:
		var tip: String = entry[2] + ("" if entry[3] == &"" else " (%s)" % InputActions.text(entry[3]))
		var button := _round_button(entry[1], tip, func() -> void:
			if entry[0] is String:
				_editor.toggle_mirror()
			else:
				_editor.set_tool(entry[0]), 8)
		button.toggle_mode = true
		bar.add_child(button)
		_tool_buttons[entry[0]] = button


func _build_settings() -> void:
	settings_panel.theme_type_variation = &"TextBlock"
	settings_panel.visible = false
	add_child(settings_panel)
	settings_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	settings_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	settings_panel.offset_left = -20
	settings_panel.offset_right = -20
	settings_panel.offset_top = 112
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(430, 0)
	column.add_theme_constant_override(&"separation", 12)
	settings_panel.add_child(column)
	var heading := Label.new()
	heading.text = "Workbench settings"
	column.add_child(heading)
	var caption := Label.new()
	caption.theme_type_variation = &"Body"
	caption.text = "Background"
	column.add_child(caption)
	var choice := HBoxContainer.new()
	choice.add_theme_constant_override(&"separation", 8)
	column.add_child(choice)
	for entry: Array in [["light", "Light blue"], ["dark", "Darker blue"], ["world", "Real world"]]:
		var button := _add_button(choice, entry[1], func() -> void: Settings.set_value("editor", "background", entry[0]))
		button.toggle_mode = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_shown_settings.append(func() -> void: button.set_pressed_no_signal(str(Settings.get_value("editor", "background")) == entry[0]))
	var centre_it := CheckButton.new()
	centre_it.text = "Keep the vehicle centered"
	centre_it.tooltip_text = "In front of the workbench, just above the ground, whatever you add.\nOff: it stays where it is while it grows."
	centre_it.focus_mode = Control.FOCUS_NONE
	centre_it.toggled.connect(func(on: bool) -> void:
		_editor.design.fixed = _editor.design.middle()
		Settings.set_value("editor", "auto_centre", on))
	_shown_settings.append(func() -> void: centre_it.set_pressed_no_signal(_editor.is_centred()))
	column.add_child(centre_it)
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
		steps.text = "Steps that can be undone: %d" % value)
	column.add_child(slider)


func _add_button(row: Container, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.text = text
	button.activated.connect(action)
	row.add_child(button)
	return button


func _round_button(icon: String, tip: String, action: Callable, corner := 27) -> Button:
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
		box.set_corner_radius_all(corner)
		button.add_theme_stylebox_override(state, box)
	button.pressed.connect(action)
	return button
