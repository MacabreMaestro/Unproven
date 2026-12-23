class_name UiDialog
extends Control
## A question over the current screen. Everything behind it is blocked until it closes.
##   UiDialog.ask(self, "Save first?", "…", {"Save": save, "Leave": leave})
## Buttons run their Callable after the dialog has closed. Esc (or Cancel) just closes it.

signal closed

## The line of text of ask_text().
var field: LineEdit

var _row: HBoxContainer
var _required := false   # demand(): only its one answer closes it


static func ask(parent: Node, title: String, message: String, answers: Dictionary) -> UiDialog:
	var dialog := UiDialog.new()
	dialog._build(title, message, answers)
	parent.add_child(dialog)
	return dialog


## Asks for a line of text. `accept` gets it and returns "" to close the dialog, or what is wrong with it.
static func ask_text(parent: Node, title: String, message: String, text: String, button: String, accept: Callable) -> UiDialog:
	var dialog := UiDialog.new()
	dialog._build(title, message, {})
	dialog._add_field(text, button, accept)
	parent.add_child(dialog)
	dialog.field.grab_focus()
	dialog.field.select_all()
	return dialog


## Only says something.
static func tell(parent: Node, title: String, message: String) -> UiDialog:
	var dialog := UiDialog.new()
	dialog._build(title, message, {}, "OK")
	parent.add_child(dialog)
	return dialog


## Something that has to be done: one button, no Cancel, and Esc does nothing.
static func demand(parent: Node, title: String, message: String, button: String, action: Callable) -> UiDialog:
	var dialog := UiDialog.new()
	dialog._required = true
	dialog._build(title, message, {button: action}, "")
	parent.add_child(dialog)
	return dialog


func _build(title: String, message: String, answers: Dictionary, close_text := "Cancel") -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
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
	column.custom_minimum_size = Vector2(640, 0)
	column.add_theme_constant_override(&"separation", 16)
	panel.add_child(column)
	var heading := Label.new()
	heading.theme_type_variation = &"Heading"
	heading.text = title
	column.add_child(heading)
	var body := Label.new()
	body.theme_type_variation = &"Body"
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.text = message
	column.add_child(body)
	var row := HBoxContainer.new()
	_row = row
	row.add_theme_constant_override(&"separation", 12)
	column.add_child(row)
	for answer: String in answers:
		var action: Callable = answers[answer]
		_add_button(row, answer, func() -> void:
			close()
			action.call())
	if _required:
		return
	_add_button(row, close_text, close)
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "Press Esc to %s." % ("cancel" if not answers.is_empty() else "close")
	column.add_child(hint)


func _add_field(text: String, button: String, accept: Callable) -> void:
	field = LineEdit.new()
	field.text = text
	field.max_length = 48
	_row.add_sibling(field)
	_row.get_parent().move_child(field, _row.get_index())
	var problem := Label.new()
	problem.theme_type_variation = &"Caption"
	problem.add_theme_color_override(&"font_color", UI.palette.danger)
	problem.visible = false
	field.add_sibling(problem)
	var confirm := func() -> void:
		var wrong: String = accept.call(field.text)
		problem.text = wrong
		problem.visible = not wrong.is_empty()
		if wrong.is_empty():
			close()
	field.text_submitted.connect(func(_text: String) -> void: confirm.call())
	_add_button(_row, button, confirm)
	_row.move_child(_row.get_child(-1), 0)


func _add_button(row: Container, text: String, action: Callable) -> void:
	var button := UiButton.new()
	button.name = text.validate_node_name()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.activated.connect(action)
	row.add_child(button)


func _ready() -> void:
	UI.push_focus_scope(self)


func _exit_tree() -> void:
	UI.pop_focus_scope(self)


func close() -> void:
	closed.emit()
	queue_free()


func _input(event: InputEvent) -> void:
	if InputActions.is_escape(event) and not is_queued_for_deletion():
		get_viewport().set_input_as_handled()
		if not _required:
			close()
