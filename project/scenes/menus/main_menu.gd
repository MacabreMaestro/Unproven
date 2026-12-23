extends Node3D
## Main menu: 3D background (spinning cube, soft-shadow lighting) + title block + buttons.
## Text comes from GameInfo/UiTitleBlock, so renaming the game never touches this scene.
## No button is focused on open: keyboard users press Tab to start navigating.
##   Continue   plays the most recently played world
##   Load World  lists every saved world (play / delete)
##   Multiplayer  host a saved world, or join a friend
##   New Game   opens the New World page (each world gets its own save, nothing is overwritten)


func _ready() -> void:
	Game.set_state(Game.State.MAIN_MENU)
	(%Version as Label).text = GameInfo.short_version_string()

	var saves := SaveSystem.list_slots()
	var playable := saves.filter(SaveSystem.is_playable)
	var continue_button := %Continue as UiButton
	continue_button.disabled = playable.is_empty()
	continue_button.tooltip_text = "No saved worlds available." if playable.is_empty() \
		else "Play \"%s\" (last played)." % str(playable[0].get("name", "world"))
	continue_button.activated.connect(func() -> void: Game.continue_game())

	var load_save := %LoadSave as UiButton
	load_save.disabled = saves.is_empty()
	load_save.tooltip_text = "No saved worlds available." if saves.is_empty() else "Play, rename or delete a saved world."
	load_save.activated.connect(Game.open_load_game)

	var new_game := %NewGame as UiButton
	new_game.disabled = false
	new_game.tooltip_text = "Configure and create a new world."
	new_game.activated.connect(Game.open_new_world)

	(%Multiplayer as UiButton).tooltip_text = "Host a world or join one hosted by others."
	(%Multiplayer as UiButton).activated.connect(Game.open_multiplayer)

	(%Settings as UiButton).activated.connect(Game.open_settings)
	(%About as UiButton).activated.connect(Game.open_about)
	(%Quit as UiButton).activated.connect(Game.quit_game)
	if not Game.menu_message.is_empty():
		UiDialog.tell($UI/Root, "Game Ended", Game.menu_message)
		Game.menu_message = ""
	# Not in tests (their settings are never saved, so it would come every time) or on a server.
	if PerformanceBenchmark.is_needed() and not "--default-settings" in OS.get_cmdline_user_args() \
			and not DedicatedServer.is_one() and DisplayServer.get_name() != "headless":
		ask_for_benchmark()


## On the first start (or after the benchmark has changed) it has to be run once.
func ask_for_benchmark() -> UiDialog:
	return UiDialog.demand($UI/Root, "Performance Benchmark",
		"Before you play, Unproven measures how well this computer runs it. This takes about half a minute. "
		+ "The score is used in multiplayer to choose which computer hosts a world. "
		+ "You can run it again at any time under Settings → General.",
		"Run Benchmark", Game.open_benchmark)
