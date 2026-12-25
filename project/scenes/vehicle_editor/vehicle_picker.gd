class_name VehiclePicker
extends Control
## The saved vehicles over the vehicle editor, as a list or a gallery, with a search: load one, go back
## to a backup of it, or delete it. With `saving` on, the Save As screen: overwrite one (asked first),
## or enter a new name and Save as New. Esc closes it (from the backups: goes back to the vehicles).

signal chosen(file: String)
signal backup_chosen(file: String, backup: String)
signal deleted(file: String)
signal save_chosen(title: String, file: String)   # saving: under this name, over this file ("" for a new one)

var saving := false
var current_name := ""             # saving: what the vehicle is called now

var _heading := Label.new()
var _search := LineEdit.new()
var _new_name := LineEdit.new()
var _save_new := UiButton.new()
var _hint := Label.new()
var _dialog: Control
var _items := VBoxContainer.new()
var _view := UiButton.new()
var _back := UiButton.new()
var _of := ""                      # the vehicle whose backups are shown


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
	column.custom_minimum_size = Vector2(1140, 0)
	column.add_theme_constant_override(&"separation", 16)
	panel.add_child(column)
	var top := HBoxContainer.new()
	column.add_child(top)
	_heading.theme_type_variation = &"Heading"
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_heading)
	top.add_theme_constant_override(&"separation", 12)
	_search.placeholder_text = "Search by name"
	_search.clear_button_enabled = true
	_search.custom_minimum_size.x = 320
	_search.text_changed.connect(func(_text: String) -> void: refresh())
	top.add_child(_search)
	_view.theme_type_variation = &"SmallButton"
	_view.activated.connect(func() -> void:
		Settings.set_value("editor", "gallery", not bool(Settings.get_value("editor", "gallery")))
		refresh())
	top.add_child(_view)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 560)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_items.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_items)
	if saving:
		var naming := HBoxContainer.new()
		naming.add_theme_constant_override(&"separation", 12)
		column.add_child(naming)
		_new_name.placeholder_text = "New name"
		_new_name.text = current_name
		_new_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_new_name.text_changed.connect(func(_text: String) -> void: _show_naming())
		_new_name.text_submitted.connect(func(_text: String) -> void:
			if not _save_new.disabled:
				_save_new_one())
		naming.add_child(_new_name)
		_save_new.text = "Save as New"
		_save_new.activated.connect(_save_new_one)
		naming.add_child(_save_new)
		_hint.theme_type_variation = &"Caption"
		_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(_hint)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	column.add_child(row)
	_back.text = "Back"
	_back.activated.connect(_leave_backups)
	_back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_back)
	var close := UiButton.new()
	close.text = "Close"
	close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close.activated.connect(queue_free)
	row.add_child(close)
	UI.push_focus_scope(self)
	refresh()
	if saving:
		_new_name.grab_focus()
		_new_name.select_all()
		_show_naming()


func _exit_tree() -> void:
	UI.pop_focus_scope(self)


func count() -> int:
	return _items.get_child(0).get_child_count() if _items.get_child_count() > 0 and _items.get_child(0) is Container else 0


func refresh() -> void:
	for child in _items.get_children():
		_items.remove_child(child)
		child.queue_free()
	var gallery := bool(Settings.get_value("editor", "gallery")) and _of.is_empty()
	_view.text = "List View" if gallery else "Gallery View"
	_view.visible = _of.is_empty()
	_search.visible = _of.is_empty()
	_back.visible = not _of.is_empty()
	_heading.text = ("Save Vehicle As" if saving else "Load Vehicle") if _of.is_empty() else "Backups of %s" % VehicleLibrary.read_meta(VehicleLibrary.path_of(_of)).get("name", "")
	var found := VehicleLibrary.list() if _of.is_empty() else VehicleLibrary.list_backups(_of)
	var words := _search.text.strip_edges().to_lower().split(" ", false)
	if _of.is_empty() and not words.is_empty():
		found = found.filter(func(meta: Dictionary) -> bool:
			var title := str(meta.get("name", meta.file)).to_lower()
			return Array(words).all(func(word: String) -> bool: return title.contains(word)))
	if found.is_empty():
		var empty := Label.new()
		empty.theme_type_variation = &"Body"
		empty.text = ("No saved vehicles match this search." if not words.is_empty() else
			"No saved vehicles yet. Enter a name below and press Save as New." if saving else "No saved vehicles yet.") if _of.is_empty() \
			else "No backups yet. One is kept whenever you begin to change a saved vehicle, and every ten minutes while you build."
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_items.add_child(empty)
		return
	var holder: Container = HFlowContainer.new() if gallery else VBoxContainer.new()
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: StringName in [&"separation", &"h_separation", &"v_separation"]:
		holder.add_theme_constant_override(side, 12)
	_items.add_child(holder)
	for meta in found:
		holder.add_child(_make_item(meta, gallery))


func choose(file: String) -> void:
	queue_free()
	if _of.is_empty():
		chosen.emit(file)
	else:
		backup_chosen.emit(_of, file)


func show_backups(file: String) -> void:
	_of = file
	refresh()


func _leave_backups() -> void:
	_of = ""
	refresh()


func _make_item(meta: Dictionary, gallery: bool) -> Control:
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"SettingRow"
	var box: BoxContainer = VBoxContainer.new() if gallery else HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 8 if gallery else 16)
	frame.add_child(box)
	if _of.is_empty():
		var picture := TextureRect.new()
		picture.custom_minimum_size = Vector2(330, 248) if gallery else Vector2(108, 81)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		var path := VehicleLibrary.thumbnail_path(meta.file)
		if FileAccess.file_exists(path):
			var image := Image.load_from_file(path)
			if image:
				picture.texture = ImageTexture.create_from_image(image)
		box.add_child(picture)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(text)
	var title := Label.new()
	title.text = str(meta.get("name", meta.file)) if _of.is_empty() else Storage.format_date(float(meta.get("saved", 0.0)))
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = 200
	text.add_child(title)
	var details := Label.new()
	details.theme_type_variation = &"Caption"
	var size: Variant = meta.get("size")
	var spans := "  ·  %.1f × %.1f × %.1f m" % size if size is Array and size.size() == 3 else ""
	var parts := int(meta.get("parts", 0))
	details.text = "%d %s%s" % [parts, "part" if parts == 1 else "parts", spans]
	if _of.is_empty():
		details.text += ("\n" if gallery else "  ·  ") + Storage.format_date(float(meta.get("saved", 0.0)))
	text.add_child(details)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 8)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(buttons)
	if saving:
		var called := str(meta.get("name", meta.file))
		var file := str(meta.file)
		_add_button(buttons, "Overwrite", func() -> void:
			_dialog = UiDialog.ask(self, "Overwrite \"%s\"?" % called, "It is replaced by this vehicle, under its name. How it was is kept among its backups.",
				{"Overwrite": func() -> void:
					queue_free()
					save_chosen.emit(called, file)}))
		return frame
	_add_button(buttons, "Load" if _of.is_empty() else "Restore", choose.bind(str(meta.file)))
	if _of.is_empty():
		_add_button(buttons, "Backups", show_backups.bind(str(meta.file)))
		var delete := _add_button(buttons, "Delete", func() -> void:
			if VehicleLibrary.delete(meta.file) != OK:
				push_error("Deleting vehicle '%s' failed." % meta.file)
			deleted.emit(str(meta.file))
			refresh())
		delete.requires_confirmation = true
		delete.confirm_text = "Sure?"
	return frame


## Save as New: only for a name no saved vehicle has (one that has it is overwritten from the list).
func _show_naming() -> void:
	var wanted := Storage.clean_name(_new_name.text)
	var taken := not wanted.is_empty() and not VehicleLibrary.find(wanted).is_empty()
	_save_new.disabled = wanted.is_empty() or taken
	if wanted.is_empty():
		_hint.text = "Enter a name for a new saved vehicle, or press Overwrite on one above to save over it."
	elif taken:
		_hint.text = "A saved vehicle is called \"%s\": press Overwrite on it above to replace it, or choose another name." % wanted
	else:
		_hint.text = "Save as New keeps it as \"%s\"." % wanted


func _save_new_one() -> void:
	var wanted := Storage.clean_name(_new_name.text)
	if wanted.is_empty() or not VehicleLibrary.find(wanted).is_empty():
		return
	queue_free()
	save_chosen.emit(wanted, "")


func _add_button(row: Container, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.theme_type_variation = &"SmallButton"
	button.text = text
	button.activated.connect(action)
	row.add_child(button)
	return button


func _input(event: InputEvent) -> void:
	if InputActions.is_escape(event) and not is_queued_for_deletion() and not is_instance_valid(_dialog):
		get_viewport().set_input_as_handled()
		if _of.is_empty():
			queue_free()
		else:
			_leave_backups()
