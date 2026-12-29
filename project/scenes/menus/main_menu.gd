extends Node3D
## Main menu: 3D background (spinning cube, soft-shadow lighting) + title block + buttons.
## Text comes from GameInfo/UiTitleBlock, so renaming the game never touches this scene.
## No button is focused on open: keyboard users press Tab to start navigating.
##   Continue    the world played last: a world of one's own (played alone or hosted), or the
##               server joined last if that came later and is still open
##   New World   Quick Start, a new world, or joining one (each world gets its own save)
##   Load World  every saved world: play, host, rename or delete

const LAST_JOINED_TOO_OLD := 7.0 * 86400.0   # seconds: a server joined that long ago isn't offered


## The server Continue would join, or 0: set once Steam says it is still open.
var continue_lobby := 0


func _ready() -> void:
	Game.set_state(Game.State.MAIN_MENU)
	(%Version as Label).text = GameInfo.short_version_string()

	var saves := SaveSystem.list_slots()
	var continue_button := %Continue as UiButton
	continue_button.activated.connect(continue_game)
	_show_continue()
	_check_last_joined()

	var new_game := %NewGame as UiButton
	new_game.tooltip_text = "Start a new world, or join one hosted by others."
	new_game.activated.connect(Game.open_play)

	var load_save := %LoadSave as UiButton
	load_save.disabled = saves.is_empty()
	load_save.tooltip_text = "No saved worlds available." if saves.is_empty() else "Play, host, rename or delete a saved world."
	load_save.activated.connect(Game.open_load_game)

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


## Joins the last server if it is the latest and still open, else plays the latest own world.
func continue_game() -> void:
	if continue_lobby != 0:
		Game.next = {"lobby": continue_lobby}
		Game.open_join()
	else:
		Game.continue_game()


func _show_continue() -> void:
	var button := %Continue as UiButton
	var slot := SaveSystem.latest_slot()
	if continue_lobby != 0:
		button.disabled = false
		button.tooltip_text = "Join \"%s\" again (joined last)." % str(Settings.get_value("multiplayer", "last_joined_name"))
	elif not slot.is_empty():
		button.disabled = false
		button.tooltip_text = "Play \"%s\" (last played)." % str(SaveSystem.read_meta(slot).get("name", "world"))
	else:
		button.disabled = true
		button.tooltip_text = "No saved worlds available."


## Offers the server joined last instead of the own world, if it was joined after that world was
## played and Steam says it is still open.
func _check_last_joined() -> void:
	var lobby := int(Settings.get_value("multiplayer", "last_joined_lobby"))
	var joined := float(Settings.get_value("multiplayer", "last_joined_time"))
	if lobby == 0 or Storage.now() - joined > LAST_JOINED_TOO_OLD or not SteamService.start():
		return
	var slot := SaveSystem.latest_slot()
	if not slot.is_empty() and float(SaveSystem.read_meta(slot).get("last_played", 0.0)) >= joined:
		return
	var about: Dictionary = await SteamService.check_lobby(lobby)
	if not is_inside_tree() or about.is_empty() or about.get("version") != Net.version() or int(about.players) >= int(about.most):
		return
	continue_lobby = lobby
	_show_continue()


## On the first start (or after the benchmark has changed) it has to be run once.
func ask_for_benchmark() -> UiDialog:
	return UiDialog.demand($UI/Root, "Performance Benchmark",
		"Before you play, Unproven measures how well this computer runs it. This takes about half a minute. "
		+ "The score is used in multiplayer to choose which computer hosts a world. "
		+ "You can run it again at any time under Settings → General.",
		"Run Benchmark", Game.open_benchmark)
