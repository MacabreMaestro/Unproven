class_name UiButton
extends Button
## Standard game button. Connect to `activated` (not `pressed`).
##
## With `requires_confirmation` on, the first press turns the label into a red
## "Are you sure?" (white outline); a second press within `confirm_timeout`
## emits `activated`. Otherwise it reverts. This is the default for any confirm-type action.

signal activated

@export var requires_confirmation := false
@export var confirm_text := "Are you sure?"
@export_range(0.5, 10.0, 0.5, "suffix:s") var confirm_timeout := 3.0

var _armed := false
var _idle_text := ""
var _timer: SceneTreeTimer


func _ready() -> void:
	pressed.connect(_on_pressed)
	visibility_changed.connect(_disarm)
	UI.palette_changed.connect(func(_p: UiPalette) -> void: _apply_armed_style())


func is_armed() -> bool:
	return _armed


func _on_pressed() -> void:
	if not requires_confirmation:
		activated.emit()
		return
	if _armed:
		_disarm()
		activated.emit()
	else:
		_arm()


func _arm() -> void:
	_armed = true
	_idle_text = text
	text = confirm_text
	_apply_armed_style()
	_timer = get_tree().create_timer(confirm_timeout, true)
	var my_timer := _timer
	my_timer.timeout.connect(func() -> void:
		if _timer == my_timer:
			_disarm())


func _disarm() -> void:
	if not _armed:
		return
	_armed = false
	_timer = null
	text = _idle_text
	_apply_armed_style()


func _apply_armed_style() -> void:
	var color_names: Array[StringName] = [&"font_color", &"font_hover_color", &"font_focus_color",
		&"font_pressed_color", &"font_hover_pressed_color"]
	if _armed:
		for color_name in color_names:
			add_theme_color_override(color_name, UI.palette.danger)
		add_theme_color_override(&"font_outline_color", UI.palette.danger_outline)
		add_theme_constant_override(&"outline_size", 6)
	else:
		for color_name in color_names:
			remove_theme_color_override(color_name)
		remove_theme_color_override(&"font_outline_color")
		remove_theme_constant_override(&"outline_size")
