class_name UiPage
extends Control
## Base for full-screen menu pages (Settings, About, ...).
## Esc (pause action) or ui_cancel → go_back(). Override go_back() for a different target.

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	Game.set_state(Game.State.MAIN_MENU)


func go_back() -> void:
	Game.goto_main_menu()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		go_back()
