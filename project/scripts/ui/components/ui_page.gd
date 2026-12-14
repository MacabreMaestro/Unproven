class_name UiPage
extends Control
## Base for full-screen menu pages (Settings, About, ...).
## Esc (pause action) or ui_cancel → go_back(). Override go_back() for a different target.
##
## Normally a page is a scene of its own and "back" returns to the main menu. With `overlay`
## on (e.g. Settings opened from the in-game pause menu) it sits on top of the current scene
## instead: it leaves the game state alone, keeps Tab inside itself, and closing it just emits
## `closed` and frees the page.

signal closed

@export var overlay := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	if overlay:
		process_mode = Node.PROCESS_MODE_ALWAYS
		UI.push_focus_scope(self)
	else:
		Game.set_state(Game.State.MAIN_MENU)


func _exit_tree() -> void:
	if overlay:
		UI.pop_focus_scope(self)


func go_back() -> void:
	if overlay:
		closed.emit()
		queue_free()
	else:
		Game.goto_main_menu()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		go_back()
