class_name ProcessorLibraryPage
extends Control
## Saving and loading processors (ProcessorLibrary), over a processor's page: one list of all the
## saved ones, newest first, each with its picture, size, inputs and outputs, and a search for when
## there are many. To load, click one. To save, Overwrite on one to save over it (asked first),
## Overwrite at the bottom to save over the one of this processor's name, or a new name and Save as
## New. Esc closes it.

signal loaded(data: Dictionary)
signal saved(title: String)

const MOST_SHOWN := 150            # rows at a time: a search finds the others

var saving := false
## What would be saved: {name, code, inputs}.
var current := {}

var _heading := Label.new()
var _search := LineEdit.new()
var _items := VBoxContainer.new()
var _more := Label.new()
var _new_name := LineEdit.new()
var _save_new := UiButton.new()
var _save_same := UiButton.new()
var _hint := Label.new()
var _dialog: Control


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(UI.palette.background, 0.8)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TitleBlock"
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(1000, 0)
	column.add_theme_constant_override(&"separation", 14)
	panel.add_child(column)
	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 12)
	column.add_child(top)
	_heading.theme_type_variation = &"Heading"
	_heading.text = "Save Processor" if saving else "Load Processor"
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_heading)
	_search.placeholder_text = "Search by name, input or output"
	_search.clear_button_enabled = true
	_search.custom_minimum_size.x = 360
	_search.text_changed.connect(func(_text: String) -> void: refresh())
	top.add_child(_search)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 520)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_items.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_items.add_theme_constant_override(&"separation", 8)
	scroll.add_child(_items)
	_more.theme_type_variation = &"Caption"
	column.add_child(_more)
	if saving:
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 12)
		column.add_child(row)
		_new_name.placeholder_text = "New name"
		_new_name.max_length = LogicKeys.MOST_NAME
		_new_name.text = str(current.get("name", ""))
		_new_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_new_name.text_changed.connect(func(_text: String) -> void: _show_buttons())
		_new_name.text_submitted.connect(func(_text: String) -> void:
			if not _save_new.disabled:
				_save_as(_new_name.text))
		row.add_child(_new_name)
		_save_new.text = "Save as New"
		_save_new.activated.connect(func() -> void: _save_as(_new_name.text))
		row.add_child(_save_new)
		_save_same.activated.connect(func() -> void: _save_as(str(current.get("name", ""))))
		row.add_child(_save_same)
		_hint.theme_type_variation = &"Caption"
		_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(_hint)
	var close := UiButton.new()
	close.text = "Close"
	close.activated.connect(queue_free)
	column.add_child(close)
	UI.push_focus_scope(self)
	refresh()
	if saving:
		_new_name.grab_focus()
		_new_name.select_all()
	else:
		_search.grab_focus()


func _exit_tree() -> void:
	UI.pop_focus_scope(self)


func refresh() -> void:
	for child in _items.get_children():
		_items.remove_child(child)
		child.queue_free()
	var all := ProcessorLibrary.list()
	var words := _search.text.strip_edges().to_lower().split(" ", false)
	var found: Array[Dictionary] = []
	for one in all:
		var text := ("%s %s %s" % [one.name, " ".join(one.inputs.map(func(entry: Array) -> String: return entry[0])), " ".join(one.outputs)]).to_lower()
		if Array(words).all(func(word: String) -> bool: return text.contains(word)):
			found.append(one)
	if found.is_empty():
		var empty := Label.new()
		empty.theme_type_variation = &"Body"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.text = "No saved processors match this search." if not words.is_empty() else (
			"No saved processors yet. Enter a name below and press Save as New." if saving else "No saved processors yet. Save one from a processor's page.")
		_items.add_child(empty)
	for one in found.slice(0, MOST_SHOWN):
		_items.add_child(_make_item(one))
	_more.visible = found.size() > MOST_SHOWN or not all.is_empty()
	_more.text = ("%d of %d shown: search to find the others." % [MOST_SHOWN, found.size()]) if found.size() > MOST_SHOWN else "%d saved." % all.size()
	_show_buttons()


func _make_item(one: Dictionary) -> Control:
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"SettingRow"
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	frame.add_child(row)
	var picture := ProcessorPicture.new(Vector2(150, 84))
	picture.show_program(one.code, one.inputs)
	row.add_child(picture)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(text)
	var title := Label.new()
	title.text = one.name
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(title)
	var details := Label.new()
	details.theme_type_variation = &"Caption"
	details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.text = describe(one) + "\n" + Storage.format_date(float(one.saved))
	text.add_child(details)
	var file: String = one.file
	var use := UiButton.new()
	use.text = "Overwrite" if saving else "Load"
	use.theme_type_variation = &"SmallButton"
	use.activated.connect(func() -> void: _use(one))
	row.add_child(use)
	var delete := UiButton.new()
	delete.text = "Delete"
	delete.theme_type_variation = &"SmallButton"
	delete.activated.connect(func() -> void:
		_dialog = UiDialog.ask(self, "Delete \"%s\"?" % one.name, "The saved processor is deleted for good. Processors already built with it keep their program.",
			{"Delete": func() -> void:
				ProcessorLibrary.delete(file)
				refresh()}))
	row.add_child(delete)
	return frame


## The size it goes in, its inputs and outputs, in a line or two.
static func describe(one: Dictionary) -> String:
	var inputs := PackedStringArray()
	for entry: Array in one.inputs:
		inputs.append(entry[0])
	return "Fits a %s  ·  Inputs: %s  ·  Outputs: %s" % [ProcessorLibrary.size_text(one.size),
		", ".join(inputs) if not inputs.is_empty() else "named after what is linked", ", ".join(one.outputs) if not (one.outputs as PackedStringArray).is_empty() else "none"]


func _use(one: Dictionary) -> void:
	if not saving:
		queue_free()
		loaded.emit(one)
		return
	_dialog = UiDialog.ask(self, "Overwrite \"%s\"?" % one.name, "It is replaced by this processor, under its name.", {"Overwrite": func() -> void: _save_as(one.name)})


## Whether a saved one has this name, and which.
func _taken(title: String) -> String:
	return ProcessorLibrary.find(LogicKeys.clean_name(title))


func _show_buttons() -> void:
	if not saving:
		return
	var title := str(current.get("name", ""))
	var same := _taken(title)
	_save_same.text = "Overwrite" if title.is_empty() else "Overwrite \"%s\"" % title
	_save_same.disabled = same.is_empty()
	var wanted := LogicKeys.clean_name(_new_name.text)
	_save_new.disabled = wanted.is_empty() or not _taken(wanted).is_empty()
	if wanted.is_empty():
		_hint.text = "Enter a name for a new saved processor, or click one above to save over it."
	elif not _taken(wanted).is_empty():
		_hint.text = "A saved processor is called \"%s\": %s, or choose another name." % [wanted, "press Overwrite to replace it" if Storage.same_name(wanted, title) else "press Overwrite on it above to replace it"]
	else:
		_hint.text = "Save as New keeps it as \"%s\"%s." % [wanted, "" if Storage.same_name(wanted, title) else " and gives this processor that name"]


func _save_as(title: String) -> void:
	title = LogicKeys.clean_name(title)
	if title.is_empty():
		return
	if ProcessorLibrary.save(title, str(current.get("code", "")), current.get("inputs", [])).is_empty():
		_dialog = UiDialog.tell(self, "Not saved", "The processor couldn't be written to your saved processors.")
		return
	queue_free()
	saved.emit(title)


func _unhandled_input(event: InputEvent) -> void:
	if InputActions.is_escape(event) and not is_instance_valid(_dialog):
		get_viewport().set_input_as_handled()
		queue_free()
