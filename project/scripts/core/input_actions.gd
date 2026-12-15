class_name InputActions
extends RefCounted
## Default input actions, registered at runtime (from the Settings autoload) so they can be
## rebound and saved later. An action already defined in Project Settings → Input Map is
## left untouched.

const KEYS := {
	&"pause": [KEY_ESCAPE],
	&"toggle_debug_overlay": [KEY_F3],
	&"move_forward": [KEY_W],
	&"move_back": [KEY_S],
	&"move_left": [KEY_A],
	&"move_right": [KEY_D],
	&"jump": [KEY_SPACE],
	&"sprint": [KEY_SHIFT],
	&"build_toggle_mode": [KEY_B],
	&"build_rotate": [KEY_R],
	&"build_undo": [KEY_MASK_CTRL | KEY_Z],
	&"hotbar_1": [KEY_1],
	&"hotbar_2": [KEY_2],
	&"hotbar_3": [KEY_3],
	&"hotbar_4": [KEY_4],
	&"quick_save": [KEY_F5],
	&"toggle_controls_hint": [KEY_F1],
}

const MOUSE_BUTTONS := {
	&"build_place": [MOUSE_BUTTON_LEFT],
	&"build_cancel": [MOUSE_BUTTON_RIGHT],
	&"build_pick": [MOUSE_BUTTON_MIDDLE],
}


static func register_defaults() -> void:
	for action: StringName in KEYS:
		if _create(action):
			for code: int in KEYS[action]:
				var ev := InputEventKey.new()
				ev.physical_keycode = (code & KEY_CODE_MASK) as Key
				ev.ctrl_pressed = (code & KEY_MASK_CTRL) != 0
				InputMap.action_add_event(action, ev)
	for action: StringName in MOUSE_BUTTONS:
		if _create(action):
			for button: int in MOUSE_BUTTONS[action]:
				var ev := InputEventMouseButton.new()
				ev.button_index = button as MouseButton
				InputMap.action_add_event(action, ev)


## Returns true if the action was newly created (so defaults should be added).
static func _create(action: StringName) -> bool:
	if InputMap.has_action(action):
		return false
	InputMap.add_action(action)
	return true
