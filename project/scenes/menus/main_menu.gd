extends Node3D
## Main menu: 3D background (spinning cube, soft-shadow lighting) + title block + buttons.
## Text comes from GameInfo/UiTitleBlock, so renaming the game never touches this scene.
## No button is focused on open: keyboard users press Tab to start navigating.


func _ready() -> void:
	Game.set_state(Game.State.MAIN_MENU)
	(%Version as Label).text = GameInfo.short_version_string()

	(%Settings as UiButton).activated.connect(Game.open_settings)
	(%About as UiButton).activated.connect(Game.open_about)
	(%Quit as UiButton).activated.connect(Game.quit_game)
	# Continue / Load Save / New Game: wired up when saves and the world exist.
