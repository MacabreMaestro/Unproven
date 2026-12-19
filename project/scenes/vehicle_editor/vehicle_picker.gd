class_name VehiclePicker
extends Control
## The list of saved vehicles over the vehicle editor: load one or delete it. Esc closes it.

signal chosen(folder: String)

var _list: VBoxContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(UI.palette.background, 0.72)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TitleBlock"
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(900, 0)
	column.add_theme_constant_override(&"separation", 16)
	panel.add_child(column)
	var heading := Label.new()
	heading.theme_type_variation = &"Heading"
	heading.text = "Load vehicle"
	column.add_child(heading)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 440)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", 8)
	scroll.add_child(_list)
	var close := UiButton.new()
	close.text = "Close"
	close.activated.connect(queue_free)
	column.add_child(close)
	UI.push_focus_scope(self)
	refresh()


func _exit_tree() -> void:
	UI.pop_focus_scope(self)


func row_count() -> int:
	return _list.find_children("*", "PanelContainer", false, false).size()


func refresh() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	for meta in VehicleLibrary.list():
		_add_row(meta)
	if _list.get_child_count() == 0:
		var empty := Label.new()
		empty.theme_type_variation = &"Body"
		empty.text = "No saved vehicles yet."
		_list.add_child(empty)


func choose(folder: String) -> void:
	queue_free()
	chosen.emit(folder)


func _add_row(meta: Dictionary) -> void:
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 16)
	row.add_child(box)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(text)
	var title := Label.new()
	title.text = str(meta.get("name", meta.folder))
	text.add_child(title)
	var details := Label.new()
	details.theme_type_variation = &"Caption"
	var size: Variant = meta.get("size")
	var spans := "  ·  %.1f × %.1f × %.1f m" % size if size is Array and size.size() == 3 else ""
	details.text = "%d blocks%s  ·  %s" % [int(meta.get("blocks", 0)), spans, Storage.format_date(float(meta.get("saved", 0.0)))]
	text.add_child(details)
	var load_button := UiButton.new()
	load_button.text = "Load"
	load_button.custom_minimum_size = Vector2(140, 0)
	load_button.activated.connect(choose.bind(str(meta.folder)))
	box.add_child(load_button)
	var delete_button := UiButton.new()
	delete_button.text = "Delete"
	delete_button.requires_confirmation = true
	delete_button.custom_minimum_size = Vector2(230, 0)
	delete_button.activated.connect(func() -> void:
		if VehicleLibrary.delete(meta.folder) != OK:
			push_error("Deleting vehicle '%s' failed." % meta.folder)
		refresh())
	box.add_child(delete_button)
	_list.add_child(row)


func _input(event: InputEvent) -> void:
	if InputActions.is_escape(event) and not is_queued_for_deletion():
		get_viewport().set_input_as_handled()
		queue_free()
