class_name UiRename
extends LineEdit
## Turns a label into a text field until the new name is confirmed (Enter, or clicking
## elsewhere) or dropped (Esc). `commit` gets the new name and returns "" if it was accepted,
## or the reason it wasn't, which is shown as a tooltip and in red until the text changes.
##   UiRename.start(label, func(new_name: String) -> String: ...)

var _label: Label
var _commit: Callable
var _done := false


static func start(label: Label, commit: Callable) -> UiRename:
	var field := UiRename.new()
	field._label = label
	field._commit = commit
	field.text = label.text
	field.max_length = 48
	field.size_flags_horizontal = label.size_flags_horizontal
	label.add_sibling(field)
	label.visible = false
	field.grab_focus()
	field.edit()
	field.select_all()
	return field


func _ready() -> void:
	text_submitted.connect(func(_t: String) -> void: submit())
	focus_exited.connect(func() -> void: submit(true))
	text_changed.connect(func(_t: String) -> void: remove_theme_color_override(&"font_color"))


## `or_close`: give up instead of staying open when the name isn't accepted.
func submit(or_close := false) -> void:
	if _done or is_queued_for_deletion():
		return
	var new_name := text.strip_edges()
	if new_name == _label.text:
		_close()
		return
	var problem: String = _commit.call(new_name)
	if problem.is_empty():
		_label.text = new_name
		_close()
	elif or_close:
		_close()
	else:
		tooltip_text = problem
		add_theme_color_override(&"font_color", UI.palette.danger)


func _gui_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		accept_event()
		_close()


func _close() -> void:
	if _done:
		return
	_done = true
	_label.visible = true
	queue_free()
