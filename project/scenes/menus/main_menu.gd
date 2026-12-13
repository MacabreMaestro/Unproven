extends Node3D
## Main menu: 3D background (spinning cube) + title block + buttons.
## Text comes from GameInfo so renaming the game never touches this scene.

@onready var _title: Label = %Title
@onready var _subtitle: Label = %Subtitle
@onready var _version: Label = %Version
@onready var _new_game: Button = %NewGame


func _ready() -> void:
	Game.set_state(Game.State.MAIN_MENU)
	_title.text = GameInfo.title()
	_subtitle.text = GameInfo.TAGLINE
	_version.text = GameInfo.version_string()

	_new_game.disabled = not Game.has_world_scene()
	_new_game.tooltip_text = "" if Game.has_world_scene() else "World comes in a later milestone"
	_focus_first_enabled_button()


func _focus_first_enabled_button() -> void:
	for button: Button in [%NewGame, %PhysicsTest, %Settings, %Quit]:
		if not button.disabled:
			button.grab_focus()
			return


func _on_new_game_pressed() -> void:
	Game.start_new_game()


func _on_physics_test_pressed() -> void:
	Game.open_physics_test()


func _on_quit_pressed() -> void:
	Game.quit_game()
