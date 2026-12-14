extends Node3D
## Main menu: 3D background (spinning cube, soft-shadow lighting) + title block + buttons.
## Text comes from GameInfo/UiTitleBlock, so renaming the game never touches this scene.
## No button is focused on open: keyboard users press Tab to start navigating.


func _ready() -> void:
	Game.set_state(Game.State.MAIN_MENU)
	(%Version as Label).text = GameInfo.short_version_string()

	var has_save := Game.has_save()
	var continue_button := %Continue as UiButton
	continue_button.disabled = not has_save
	continue_button.tooltip_text = "" if has_save else "No saved world yet."
	continue_button.activated.connect(Game.continue_game)

	var new_game := %NewGame as UiButton
	new_game.disabled = false
	new_game.tooltip_text = ""
	# Starting over replaces the single save slot, so ask first if there is one.
	new_game.requires_confirmation = has_save
	new_game.confirm_text = "Overwrite save?"
	new_game.activated.connect(func() -> void: Game.start_new_game())

	(%LoadSave as UiButton).tooltip_text = "Multiple save slots are coming soon."
	(%Settings as UiButton).activated.connect(Game.open_settings)
	(%About as UiButton).activated.connect(Game.open_about)
	(%Quit as UiButton).activated.connect(Game.quit_game)
