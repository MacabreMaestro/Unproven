extends Node
## Automated UI checks (run by tools/run_tests.ps1, headless):
##   godot --headless --path project res://scenes/tests/ui_self_test.tscn -- --default-settings
## Instances the real main menu and drives it with synthetic key events.
## Prints "UI SELF TEST PASS" and exits 0, or lists failures and exits 1.

const MainMenuScene := preload("res://scenes/menus/main_menu.tscn")

var _failures: PackedStringArray = []


func _ready() -> void:
	await _run()
	if _failures.is_empty():
		print("UI SELF TEST PASS")
	else:
		print("UI SELF TEST FAIL\n  - " + "\n  - ".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, message: String) -> bool:
	if not condition:
		_failures.append(message)
	return condition


func _focused_name() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.name) if owner else "<none>"


func _key(keycode: Key, shift := false, ctrl := false) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = keycode
		ev.physical_keycode = keycode
		ev.shift_pressed = shift
		ev.ctrl_pressed = ctrl
		ev.pressed = pressed
		Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame


## Mouse click at the centre of `control`, press and release on different frames (like a real click).
func _click(control: Control) -> void:
	var canvas_pos := control.get_global_rect().get_center()
	var screen_pos: Vector2 = get_viewport().get_final_transform() * canvas_pos
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = screen_pos
		ev.global_position = screen_pos
		ev.pressed = pressed
		Input.parse_input_event(ev)
		for i in 3:
			await get_tree().process_frame


## The interface's sounds: all computed, each with its place in SoundBook, on a volume that exists and
## can be set; buttons click, except where it is hushed.
func _test_sounds() -> void:
	for i in 3000:
		if Sounds.is_ready_to_play():
			break
		await get_tree().process_frame
	_check(Sounds.is_ready_to_play(), "Sounds: they weren't all computed")
	for name in UnpSounds.get_names():
		var how := SoundBook.of(name)
		_check(how.size() == 5 and AudioServer.get_bus_index(how[SoundBook.BUS]) > 0, "Sounds: %s has no place in SoundBook" % name)
		_check(Sounds.stream(name) != null, "Sounds: %s can't be played" % name)
	for name: String in SoundBook.HOW:
		_check(name in UnpSounds.get_names() or name + "_soft" in UnpSounds.get_names(), "Sounds: SoundBook has %s, which doesn't exist" % name)
	for bus: String in Settings.DEFAULTS.audio:
		_check(AudioServer.get_bus_index(bus) >= 0, "Sounds: no volume %s" % bus)
	Settings.set_value("audio", "Environment", 0.5, false)
	_check(absf(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Environment")) - linear_to_db(0.5)) < 0.1, "Sounds: the Environment volume does nothing")
	Settings.set_value("audio", "Environment", 1.0, false)
	var button := Button.new()
	add_child(button)
	await get_tree().process_frame
	var clicks := func() -> float: return Sounds._heard_at.get("ui_click", -1.0)
	for hushed: bool in [true, false]:
		await get_tree().create_timer(0.1).timeout
		var before: float = clicks.call()
		Sounds.hushed = hushed
		button.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
		_check((clicks.call() == before) == hushed, "Sounds: a button %s" % ("clicked where it is hushed" if hushed else "didn't click"))
	button.free()


func _run() -> void:
	# Saves live in a scratch folder for the whole test: real saves are never read or touched.
	SaveSystem.root = "user://test_saves_ui"
	MapLibrary.root = "user://test_maps_ui"
	Storage.use_trash = false
	_clear_test_saves()

	# The menu is added as the current scene so UI's Tab navigation scopes to it.
	var menu := MainMenuScene.instantiate()
	get_tree().root.add_child.call_deferred(menu)
	await get_tree().process_frame
	get_tree().current_scene = menu
	for i in 3:
		await get_tree().process_frame

	_check(get_viewport().gui_get_focus_owner() == null, "a control has focus on open (%s)" % _focused_name())

	# Tab order: disabled buttons are skipped; reading order top-left → bottom-right; wraps.
	# (Which buttons are enabled depends on whether a save exists, so derive the list.)
	var enabled: Array[String] = []
	for button: Button in menu.get_node("UI/Root/Margin/Columns/Left/ButtonArea/Buttons").get_children():
		if not button.disabled:
			enabled.append(str(button.name))
	_check(enabled.has("NewGame") and enabled.has("Settings"), "main menu: New World / Settings not enabled")
	_check(not menu.has_node("%Multiplayer") and menu.get_node("%NewGame").get_index() < menu.get_node("%LoadSave").get_index(),
		"main menu: Multiplayer is still there, or New World isn't above Load World")
	var expected := enabled.duplicate()
	expected.append(enabled[0])   # wraps around
	for name: String in expected:
		await _key(KEY_TAB)
		_check(_focused_name() == name, "Tab: expected %s, got %s" % [name, _focused_name()])
	await _key(KEY_TAB, true)
	_check(_focused_name() == enabled[-1], "Shift+Tab from the first: expected %s (wrap), got %s" % [enabled[-1], _focused_name()])
	await _key(KEY_TAB, true)
	_check(_focused_name() == enabled[-2], "Shift+Tab: expected %s, got %s" % [enabled[-2], _focused_name()])

	# Confirmation button: first activation arms it (red "Are you sure?"), it reverts on timeout.
	var probe := UiButton.new()
	probe.name = "Probe"
	probe.text = "Delete"
	probe.requires_confirmation = true
	probe.confirm_timeout = 0.5
	var activations := [0]
	probe.activated.connect(func() -> void: activations[0] += 1)
	menu.get_node("UI/Root").add_child(probe)
	await get_tree().process_frame

	probe.grab_focus()
	await _key(KEY_ENTER)   # Enter activates the focused button
	_check(probe.is_armed() and probe.text == "Are you sure?", "Enter didn't arm the confirm button (text '%s')" % probe.text)
	_check(probe.get_theme_color(&"font_color") == UI.palette.danger, "armed text isn't the palette danger colour")
	_check(probe.get_theme_constant(&"outline_size") == 0, "armed text has an outline")
	_check(activations[0] == 0, "confirm button fired on the first press")
	await _key(KEY_ENTER)
	_check(activations[0] == 1, "second press didn't confirm (activations %d)" % activations[0])
	_check(not probe.is_armed() and probe.text == "Delete", "button didn't reset after confirming")

	probe.pressed.emit()
	await get_tree().create_timer(0.8).timeout
	_check(not probe.is_armed() and probe.text == "Delete", "armed button didn't revert after its timeout")
	_check(activations[0] == 1, "timeout fired the action")

	# Mouse clicks: every clickable control must respond to a normal click (press + release
	# on different frames), whatever keyboard focus is doing.
	var clicks := [0]
	var plain := UiButton.new()
	plain.name = "PlainProbe"
	plain.text = "Click me"
	plain.position = Vector2(900, 300)
	plain.size = Vector2(300, 60)
	plain.activated.connect(func() -> void: clicks[0] += 1)
	menu.get_node("UI/Root").add_child(plain)
	await get_tree().process_frame
	await _click(plain)
	_check(clicks[0] == 1, "mouse click didn't activate a button (clicks %d)" % clicks[0])
	await _click(plain)
	_check(clicks[0] == 2, "second mouse click didn't activate a button (clicks %d)" % clicks[0])
	_check(get_viewport().gui_get_focus_owner() != plain, "mouse click left a focus highlight on the button")

	var toggle := CheckButton.new()
	toggle.position = Vector2(900, 420)
	toggle.size = Vector2(300, 60)
	menu.get_node("UI/Root").add_child(toggle)
	await get_tree().process_frame
	await _click(toggle)
	_check(toggle.button_pressed, "mouse click didn't toggle a CheckButton")

	# Palette swap reaches the theme.
	UI.set_palette(UiPalette.ember())
	_check(get_tree().root.theme == UI.theme, "root theme not replaced on palette change")
	UI.set_palette(UiPalette.storm())

	await _test_benchmark_question(menu)
	await _test_settings_page(menu)
	await _test_controls()
	await _test_sounds()
	var slot: String = await _test_new_world_page()
	await _test_map_editor()
	await _test_nations()
	await _test_load_page(slot)
	_test_tidying()
	await _test_vehicles()
	await _test_multiplayer_page()
	await _test_play_and_join()
	await _test_first_entry()
	_clear_test_saves()


## Steam is never started headless: the page must say so and offer nothing that can't work.
func _test_multiplayer_page() -> void:
	var page: MultiplayerPage = load("res://scenes/menus/multiplayer_page.tscn").instantiate()
	get_tree().root.add_child(page)
	for i in 3:
		await get_tree().process_frame
	_check(page._status.text == SteamService.problem and not SteamService.problem.is_empty(), "the multiplayer page doesn't say why Steam is off")
	_check(page._create.disabled, "a server could be created without Steam")
	page.create_server()
	_check(Net.role == Net.Role.ALONE, "a server was created without asking")
	if page.has_node("CreateDialog"):
		(page.get_node("CreateDialog") as UiDialog).close()
	page._access.select(1)
	page._password.text = "x"
	_check(page.chosen_options().password == "" and page.chosen_options().friends == false, "invitation only with a password")
	_check(page._most.max_value == 32.0, "a server can't have 32 players")
	_check(page._tabs.get_tab_count() == 4, "the multiplayer page should have four tabs")
	var setup: Control = load("res://scenes/server/server_setup.tscn").instantiate()
	get_tree().root.add_child(setup)
	await get_tree().process_frame
	_check(setup.chosen_options().public and not setup.chosen_options().moves and setup._slots[0] == "", "a public server doesn't start out as it should")
	setup.queue_free()
	_check(not (await Net.host()).is_empty() and Net.role == Net.Role.ALONE, "hosting without Steam didn't fail cleanly")
	page.queue_free()
	await get_tree().process_frame


## The New World cards, and the Join page without Steam.
func _test_play_and_join() -> void:
	var play: PlayPage = await _open_page("res://scenes/menus/play_page.tscn")
	var cards := play.cards()
	_check(cards.size() == 3 and cards[0].disabled and not cards[1].disabled and not cards[2].disabled,
		"New World cards: Quick Start should be off, New World and Join on")
	var join: JoinPage = await _open_page("res://scenes/menus/join_page.tscn")
	_check(join._status.text == SteamService.problem and join.shown_servers().is_empty() and join._join_button.disabled,
		"Join: without Steam it should say why and offer nothing")
	join.set_search("anything")
	join.set_show(JoinPage.Show.FRIENDS)
	_check(join._empty.visible, "Join: the empty list says nothing")
	join.queue_free()   # (opening it freed the cards page)
	await get_tree().process_frame


## On a first start the benchmark has to be run: one button, and Esc doesn't get past it.
func _test_benchmark_question(menu: Node) -> void:
	_check(PerformanceBenchmark.is_needed(), "the benchmark isn't asked for without a score")
	_check(PerformanceBenchmark.score_for(2.0, 1.0) == 2000 and PerformanceBenchmark.overall(4000, 1000) == 2000, "benchmark scores don't add up")
	var dialog: UiDialog = menu.ask_for_benchmark()
	await get_tree().process_frame
	var buttons := dialog.find_children("*", "UiButton", true, false)
	_check(buttons.size() == 1 and (buttons[0] as UiButton).text == "Run Benchmark", "the benchmark question has other answers: %s" % [buttons.map(func(b: UiButton) -> String: return b.text)])
	await _key(KEY_ESCAPE)
	_check(is_instance_valid(dialog) and not dialog.is_queued_for_deletion(), "Esc closed the benchmark question")
	if is_instance_valid(dialog):
		dialog.queue_free()
	await get_tree().process_frame


## The field of view of versions that had only one goes to every view.
func _test_old_field_of_view() -> void:
	var old: Node = (load("res://autoload/settings.gd") as GDScript).new()
	old._cfg.set_value("gameplay", "fov", 88.0)
	old._forget_old()
	_check(old.get_value("gameplay", "fov_third") == 88.0 and old.get_value("gameplay", "fov_vehicle") == 88.0, "Settings: an old field of view didn't go to every view")
	old._cfg.set_value("gameplay", "fov_vehicle", 70.0)
	old._forget_old()
	_check(old.get_value("gameplay", "fov") == 88.0 and old.get_value("gameplay", "fov_vehicle") == 70.0, "Settings: a chosen field of view was written over")
	old.free()


func _test_settings_page(menu: Node) -> void:
	_test_old_field_of_view()
	var page: Control = load("res://scenes/menus/settings_menu.tscn").instantiate()
	get_tree().root.add_child(page)
	get_tree().current_scene = page
	menu.queue_free()
	for i in 3:
		await get_tree().process_frame
	var apply: UiButton = page.get_node("%Apply")
	var close: UiButton = page.get_node("%Close")
	var reset: UiButton = page.get_node("%Reset")
	_check(apply.disabled, "Settings: Apply isn't greyed out on open")
	_check(not close.requires_confirmation, "Settings: Close asks for confirmation with no changes")

	var toggles := page.find_children("*", "CheckButton", true, false)
	_check(not toggles.is_empty(), "Settings: no toggles found on the General tab")
	if toggles.is_empty():
		return
	var toggle: CheckButton = toggles[0]
	var before := bool(Settings.get_value("interface", "show_controls_hint"))
	await _click(toggle)
	_check(not apply.disabled, "Settings: Apply still greyed out after a change")
	_check(close.requires_confirmation, "Settings: Close doesn't warn about unsaved changes")
	_check(bool(Settings.get_value("interface", "show_controls_hint")) == before, "Settings: change took effect before Apply")
	_check(toggle.text == ("On" if not before else "Off"), "Settings: toggle text didn't follow its state")
	await _click(toggle)
	_check(apply.disabled, "Settings: undoing the change didn't grey Apply out again")
	await _click(toggle)
	await _click(apply)
	_check(bool(Settings.get_value("interface", "show_controls_hint")) != before, "Settings: Apply didn't apply the change")
	_check(apply.disabled and not close.requires_confirmation, "Settings: footer didn't reset after Apply")

	reset.trigger()
	reset.trigger()   # confirm
	_check(not apply.disabled, "Settings: Reset didn't stage the defaults")
	_check(bool(Settings.get_value("interface", "show_controls_hint")) != before, "Settings: Reset applied without Apply")
	_check((page.get_node("%InfoBody") as Label).text.contains("defaults"), "Settings: Reset didn't explain itself in the info panel")
	await _click(apply)
	_check(bool(Settings.get_value("interface", "show_controls_hint")) == bool(Settings.DEFAULTS.interface.show_controls_hint),
		"Settings: applying the defaults didn't restore them")


	# Opened over a paused world, the benchmark can't be started (it would end that world).
	var bench: UiButton = page.find_children("*", "UiButton", true, false).filter(
		func(b: UiButton) -> bool: return b.text == "Run").front()
	_check(bench != null and not bench.disabled, "Settings: benchmark isn't available from the main menu")
	var over: Control = load("res://scenes/menus/settings_menu.tscn").instantiate()
	over.overlay = true
	get_tree().root.add_child(over)
	await get_tree().process_frame
	bench = over.find_children("*", "UiButton", true, false).filter(
		func(b: UiButton) -> bool: return b.text == "Run").front()
	_check(bench != null and bench.disabled, "Settings: benchmark can be started over a running world")
	over.queue_free()
	_check(PerformanceBenchmark.recommended(1000).get("name") == "Medium" and PerformanceBenchmark.recommended(0).is_empty()
		and PerformanceBenchmark.recommended(50).get("name") == "Low" and PerformanceBenchmark.recommended(9000).get("name") == "Ultra",
		"Benchmark: the recommended settings don't follow the score")
	for preset: Dictionary in PerformanceBenchmark.PRESETS:   # only settings that exist, with values of their kind
		for key: String in preset.values:
			_check(typeof(Settings.DEFAULTS.graphics.get(key)) == typeof(preset.values[key]), "Benchmark: preset %s sets %s wrongly" % [preset.name, key])
	# Colour vision: the menus' good and bad colours follow it.
	Settings.set_value("interface", "color_vision", "contrast", false)
	_check(UI.palette.success == ColorVision.SKY and ColorVision.positive() == ColorVision.SKY, "Colour vision: contrast isn't used")
	Settings.set_value("interface", "color_vision", "standard", false)
	_check(UI.palette.success != ColorVision.SKY, "Colour vision: standard didn't come back")


## Rebinding, the way a player does it: click a box, press keys.
func _test_controls() -> void:
	var page: Control = await _open_page("res://scenes/menus/settings_menu.tscn")
	var tabs: TabContainer = page.get_node("%Tabs")
	tabs.current_tab = 3
	var rows := {}
	for row: UiKeyBindings in page.find_children("*", "UiKeyBindings", true, false):
		rows[row.action] = row
	_check(rows.size() == InputActions.action_ids().size(), "Controls: %d of %d controls are listed" % [rows.size(), InputActions.action_ids().size()])
	for section: UiCollapsible in page.find_children("*", "UiCollapsible", true, false):
		_check(not section.is_open(), "Controls: group '%s' doesn't start collapsed" % section.header.text)
		if section.is_ancestor_of(rows[&"redo"]):
			section.header.button_pressed = true
	for i in 2:
		await get_tree().process_frame
	var redo: UiKeyBindings = rows[&"redo"]
	_check(redo.boxes[0].text == "Ctrl+Y" and redo.boxes[1].text == "Ctrl+Shift+Z" and redo.boxes[2].text == "-",
		"Controls: redo shows %s" % [redo.boxes.map(func(b: Button) -> String: return b.text)])

	# An empty box listens at once; a combination; Apply makes it work.
	await _click(redo.boxes[2])
	await _key(KEY_F7)
	_check(redo.boxes[2].text == "F7" and not redo.is_busy(), "Controls: empty box didn't take a key (%s)" % redo.boxes[2].text)
	# A filled box asks first; Esc cancels without leaving the page.
	await _click(redo.boxes[2])
	_check(redo.is_busy() and redo.boxes[2].text.begins_with("Replace"), "Controls: filled box doesn't ask before replacing")
	await _key(KEY_ESCAPE)
	_check(not redo.is_busy() and redo.boxes[2].text == "F7" and page.is_inside_tree(), "Controls: Esc didn't cancel")
	# A binding that is taken warns and needs another click.
	await _click(redo.boxes[2])
	await _click(redo.boxes[2])
	await _key(KEY_P)
	_check(redo.is_busy() and redo._message.text.containsn("photo mode"), "Controls: no warning for a key in use (%s)" % redo._message.text)
	await _click(redo.boxes[2])
	_check(redo.boxes[2].text == "P", "Controls: confirming a shared key didn't keep it")
	# A modifier by itself.
	await _click(redo.boxes[2])
	await _click(redo.boxes[2])
	await _key(KEY_ALT)
	_check(redo.boxes[2].text == "Alt", "Controls: a modifier alone wasn't accepted (%s)" % redo.boxes[2].text)
	await _click(page.get_node("%Apply"))
	var alt := InputActions.to_event("key:%d" % KEY_ALT)
	alt.pressed = true
	_check(alt.is_action_pressed(&"redo"), "Controls: Apply didn't change the binding")
	# A control that is held, as a switch: on with one press, off with the next.
	var press := InputActions.to_event("key:%d@left" % KEY_SHIFT)   # Sprint is Left Shift (Walk is Right Shift)
	press.pressed = true
	var sprint: Array[StringName] = [&"sprint"]
	Settings.set_value("toggles", "sprint", true)
	InputActions.feed(press, sprint)
	_check(InputActions.held(&"sprint"), "Controls: a toggled key isn't on after one press")
	InputActions.feed(press, sprint)
	_check(not InputActions.held(&"sprint"), "Controls: a toggled key isn't off after two presses")
	Settings.set_value("toggles", "sprint", false)
	page._load_defaults()
	_check(redo.boxes[2].text == "-", "Controls: Reset didn't restore the default bindings")
	await _click(page.get_node("%Apply"))

	# Ctrl+Shift+Z redoes and doesn't also undo; holding Shift doesn't block other keys.
	var combo := InputActions.to_event("ctrl+shift+key:%d" % KEY_Z)
	combo.pressed = true
	_check(InputActions.triggered(combo, &"redo") and not InputActions.triggered(combo, &"undo"), "Controls: Ctrl+Shift+Z isn't just redo")
	var sprinting := InputActions.to_event("shift+key:%d" % KEY_P)
	sprinting.pressed = true
	_check(InputActions.triggered(sprinting, &"photo_mode"), "Controls: Shift blocks other keys")
	# The defaults never clash.
	for action in InputActions.action_ids():
		for binding: String in InputActions.defaults_for(action):
			if not binding.is_empty():
				var others := InputActions.conflicts(action, binding, InputActions.defaults_for)
				_check(others.is_empty(), "Controls: default %s of %s is shared with %s" % [InputActions.binding_text(binding), action, others])


## The chat's commands (ChatCommands): finding them by name or short form, what is suggested, help.
func _test_chat_commands() -> void:
	var commands := ChatCommands.new()
	var ran: Array[String] = []
	var help := commands.add("help", ["h", "?"], "[command]", "Lists the commands.", "", func(args: PackedStringArray) -> void: ran.append("help " + " ".join(args)))
	help.completes = commands.names_beginning
	commands.add("clear", ["cl"], "", "Clears this tab.", "Only here.", func(_args: PackedStringArray) -> void: ran.append("clear"))
	var secret := commands.add("announce", ["a"], "<message>", "Tells everyone.", "", func(_args: PackedStringArray) -> void: ran.append("announce"))
	var allowed := [false]
	secret.allowed = func() -> bool: return allowed[0]
	_check(commands.find("/H") == help and commands.find("cl") != null and commands.find("announce") == null, "Chat commands: found by the wrong names")
	var first: Array[String] = []
	for one: Array in commands.suggestions("/"):
		first.append(str(one[0]))
	_check(first == ["/help ", "/clear "], "Chat commands: / suggests %s" % [first])
	_check(commands.suggestions("/c").size() == 1 and str(commands.suggestions("/help c")[0][0]) == "/help clear", "Chat commands: the suggestions after /help are wrong")
	_check(commands.run("/help clear").is_empty() and commands.run("/cl").is_empty() and ran == ["help clear", "clear"], "Chat commands: ran %s" % [ran])
	_check(not commands.run("/nothing").is_empty() and not commands.run("/announce hi").is_empty(), "Chat commands: an unknown or forbidden command ran")
	allowed[0] = true
	_check(commands.run("/a hi").is_empty() and ran.back() == "announce" and commands.help_lines().size() == 3, "Chat commands: an allowed command didn't run")
	_check(commands.help_about("clear").contains("Only here.") and commands.help_about("clear").contains("/cl"), "Chat commands: /help clear says %s" % commands.help_about("clear"))
	_check(not ChatCommands.is_command("hello /x") and ChatCommands.is_command(" /x"), "Chat commands: what is a command is wrong")


## Building a vehicle: the catalogue and the files, then the editor with its tools, keys and questions.
## (What parts do together is tested in C++: tests/test_building.cpp.)
func _test_vehicles() -> void:
	VehicleLibrary.root = "user://test_vehicles"
	_clear_vehicles()
	_test_export()
	_test_chat_commands()
	_test_part_catalog()
	_test_vehicle_files()
	_test_logic()
	_test_ports()
	var player := Player.new()
	var hud := Control.new()
	add_child(hud)
	var editor := VehicleEditor.new()
	add_child(editor)
	var state := Game.state
	Game.set_state(Game.State.IN_GAME)
	editor.open(player, hud)
	await get_tree().process_frame
	_check(editor.is_open() and not player.active and not hud.visible and get_tree().root.disable_3d, "Vehicle editor: opening it didn't take over")
	_check(editor.design.is_new() and editor.ui._new.disabled, "Vehicle editor: 'New vehicle' isn't greyed out at first")
	await _test_editor_tools(editor)
	await _test_shared_and_stretched(editor)
	_test_mirror(editor)
	await _test_area_and_tuning(editor)
	await _test_drive_parts(editor)
	await _test_engines(editor)
	await _test_processor_tools(editor)
	_test_tiles()
	_test_commands()
	await _test_logic_board(editor)
	await _test_editor_files(editor)
	await _key(KEY_ESCAPE)
	_check(editor.is_open() and editor._is_busy(), "Vehicle editor: Esc left changes that aren't saved without asking")
	_answer(editor._dialog, "Don't Save")
	await get_tree().process_frame
	_check(not editor.is_open() and player.active and hud.visible and not get_tree().root.disable_3d, "Vehicle editor: Esc didn't give everything back")
	VehicleLibrary._current = null
	_check(VehicleLibrary.current().build.get_count() == 2 and VehicleLibrary.current().unsaved, "Vehicle editor: the vehicle editor forgot its vehicle")
	Game.set_state(state)
	editor.queue_free()
	hud.queue_free()
	player.free()
	_clear_vehicles()


func _test_part_catalog() -> void:
	for id: StringName in PartCatalog.PARTS:
		_check(PartCatalog.number_of(id) >= 0, "Parts: '%s' has no shape" % id)
		_check(PartCatalog.SECTIONS.has(PartCatalog.PARTS[id][1]), "Parts: '%s' is in no tab" % id)
		# (A lamp's explains its color number too.)
		_check(PartCatalog.description_of(id).length() < (500 if id in LogicKeys.LAMPS else 125), "Parts: the description of '%s' is long" % id)
		_check(PartCatalog.search(PartCatalog.title_of(id))[0] == id, "Parts: searching for '%s' finds something else first" % PartCatalog.title_of(id))
	_check(is_equal_approx(PartCatalog.BLOCK_MASS, Vehicles.DENSITY * pow(VehicleDesign.GRID, 3)), "Parts: a block's mass in strengths is not what the world weighs it")
	# Styles: a whole number in its range, and every one has something to show.
	var styled := VehicleDesign.new()
	styled.edit(func(b: UnpBuild) -> void: b.place(Vector3i(0, 1, 0), PartCatalog.number_of(&"switch"), 0, 0, 0, 0xFFFFFF))
	styled.set_setting(Vector3i(0, 1, 0), &"style", 1.6)
	_check(styled.get_setting(Vector3i(0, 1, 0), &"style") == 2.0, "Parts: a switch's style is %s, not the nearest one" % styled.get_setting(Vector3i(0, 1, 0), &"style"))
	for entry: Array in [[&"switch", 3], [&"button", 3], [&"indicator", 3], [&"bulb", 2]]:
		for style in int(entry[1]):
			_check(PartVisuals.moving_mesh(entry[0], style).get_surface_count() == 1, "Parts: style %d of '%s' shows nothing" % [style, entry[0]])
	_check(PartVisuals.still_mesh(&"bulb", 1, 1).get_surface_count() == 1, "Parts: the caged bulb has no cage")
	for id: StringName in LogicKeys.LAMPS:
		_check(LogicPorts.of(id, func(_name: StringName, otherwise: Variant) -> Variant: return otherwise).size() == 2, "Parts: '%s' doesn't take a colour and On" % id)
	for id: StringName in [&"servo", &"servo_3x3", &"hinge", &"hinge_bent", &"hinge_3x3", &"hinge_half", &"hinge_bent_half", &"hinge_heavy", &"hinge_heavy_large", &"servo_heavy", &"servo_heavy_turned",
			&"servo_heavy_large", &"servo_heavy_large_turned"]:
		_check(PartCatalog.torque_of(id) > 0.0, "Parts: '%s' has no strength" % id)
	_check(PartCatalog.torque_of(&"servo_3x3") >= 2.0 * PartCatalog.torque_of(&"servo"), "Parts: the large servo is not twice as strong as the small one")
	_check(PartCatalog.torque_of(&"hinge_heavy") < PartCatalog.torque_of(&"hinge_3x3") and PartCatalog.torque_of(&"hinge_heavy") > PartCatalog.torque_of(&"hinge"), "Parts: the small heavy duty hinge is not between the small and large hinges")
	_check(PartCatalog.torque_of(&"hinge_heavy_large") > 3.0 * PartCatalog.torque_of(&"hinge_3x3"), "Parts: the large heavy duty hinge is not far stronger than the large hinge")
	_check(UnpBuild.get_shape_rods(PartCatalog.number_of(&"hinge_heavy_large"), 7).size() == 2, "Parts: the large heavy duty hinge has no pistons")
	for id: StringName in [&"servo_heavy", &"servo_heavy_large"]:   # cylinders of their own, no pistons drawn by the game
		_check(UnpBuild.get_shape_rods(PartCatalog.number_of(id), 0).is_empty() and UnpBuild.get_shape_rods(PartCatalog.number_of(&"hinge_heavy"), 0).size() == 1,
			"Parts: '%s' has pistons drawn by the game, or the heavy duty hinge has none" % id)
	# Carriages: a force, their ports a position in blocks, and tracks that stretch.
	_check(PartCatalog.strength_text(&"carriage", 100.0).begins_with("8,000 N:") and PartCatalog.torque_of(&"carriage_heavy") > PartCatalog.torque_of(&"carriage"),
		"Parts: a carriage's strength reads " + PartCatalog.strength_text(&"carriage", 100.0))
	var carriage_ports := LogicPorts.of(&"carriage_heavy", func(_name: StringName, otherwise: Variant) -> Variant: return otherwise)
	_check(carriage_ports.size() == 2 and carriage_ports.all(func(port: Dictionary) -> bool: return port.name == "Position"), "Logic: a carriage's ports aren't its position")
	_check(LogicPorts.source_name(&"carriage", "", func(_name: StringName, otherwise: Variant) -> Variant: return otherwise) == "Carriage position", "Logic: a carriage's output isn't named")
	for id: StringName in [&"track", &"track_heavy"]:
		_check(bool(UnpBuild.get_shape_info(PartCatalog.number_of(id)).stretchy) and int(UnpBuild.get_shape_info(PartCatalog.number_of(id)).track) > 0, "Parts: '%s' isn't a track that stretches" % id)
	_check(int(UnpBuild.get_shape_info(PartCatalog.number_of(&"carriage_heavy")).rides) == int(UnpBuild.get_shape_info(PartCatalog.number_of(&"track_heavy")).track), "Parts: the heavy duty carriage doesn't ride the heavy duty track")
	_check(PartCatalog.strength_text(&"hinge", 100.0).begins_with("12,000 N m"), "Parts: the strength of a hinge reads " + PartCatalog.strength_text(&"hinge", 100.0))
	var frames := 0   # every frame of every edge of glass, which the inventory knows as the frame
	for name: String in UnpBuild.get_shapes():
		if name.begins_with("frame_"):
			frames += 1
			_check(PartCatalog.catalog_id(StringName(name)) == &"frame" and UnpBuild.get_shape_info(PartCatalog.number_of(StringName(name))).frame, "Parts: '%s' isn't a frame" % name)
	_check(frames > 20, "Parts: %d frames" % frames)
	_check(UnpBuild.get_shapes().size() == PartCatalog.PARTS.size() + frames, "Parts: %d shapes, %d in the inventory" % [UnpBuild.get_shapes().size(), PartCatalog.PARTS.size()])
	for was: StringName in [&"corner_4x2", &"servo_heavy_turned_left", &"servo_heavy_large_turned_right"]:   # no longer parts of their own
		_check(PartCatalog.number_of(was) < 0 and PartCatalog.PARTS.has(PartCatalog.catalog_id(was)), "Parts: '%s' has become '%s'" % [was, PartCatalog.catalog_id(was)])
	for family: StringName in PartCatalog.FAMILIES:
		for id: StringName in PartCatalog.FAMILIES[family]:
			_check(PartCatalog.PARTS.has(id) and PartCatalog.family_of(id) == family, "Parts: '%s' isn't of the family '%s'" % [id, family])
	for query: Array in [["door", [&"hinge"]], ["turntable", [&"servo_3x3"]], ["elbow", [&"pipe_small_bend", &"pipe_large_bend"]],
			["banana", []], ["WEDGE 1x8", [&"wedge_1x8", &"glass_slope_1x8"]], ["window frame", [&"frame"]],
			["decoration", []]]:
		_check(PartCatalog.search(query[0]) == Array(query[1], TYPE_STRING_NAME, &"", null), "Parts: '%s' finds %s" % [query[0], PartCatalog.search(query[0])])
	_check(PartCatalog.search_families("ramp") == Array([&"wedge"], TYPE_STRING_NAME, &"", null), "Parts: 'ramp' finds the families %s" % [PartCatalog.search_families("ramp")])
	_check(PartCatalog.search("", "Controls").size() == 12 and PartCatalog.search("pipe", "Blocks").is_empty(), "Parts: a tab shows parts of another one")


func _test_vehicle_files() -> void:
	var design := VehicleDesign.new()
	var block := PartCatalog.number_of(&"block")
	_check(design.is_new() and design.bounds().size.is_equal_approx(Vector3.ONE * VehicleDesign.GRID), "Vehicles: a new one isn't one block")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	design.edit(func(build: UnpBuild) -> void:
		for i in 3000:
			build.place(Vector3i(rng.randi() % 40, rng.randi() % 20, rng.randi() % 60), rng.randi() % PartCatalog.PARTS.size(), rng.randi() % 24, 0, 0, rng.randi() % 5))
	var bytes := design.build.to_bytes()
	design.name = "Test Car"
	design.shift = Vector3i(3, 4, -5)
	_check(VehicleLibrary.save(design) == OK and not design.unsaved, "Vehicles: saving failed")
	var loaded := VehicleDesign.new()
	_check(VehicleLibrary.load_into(loaded, VehicleLibrary.find("test car")) and loaded.build.to_bytes() == bytes and loaded.name == "Test Car"
		and loaded.shift == design.shift, "Vehicles: another one came back")
	_check(VehicleLibrary.list()[0].parts == design.build.get_count(), "Vehicles: the list has the wrong number of parts")
	_check(not loaded.take_parts(PackedByteArray([1, 2, 3])) and loaded.build.to_bytes() == bytes, "Vehicles: something unreadable was taken")
	# Where it stands: in the middle, a block above the ground, and never outside the area.
	design.shift = Vector3i.ZERO
	var low := design.place_in_area(true) + design.build.get_low()
	var high := design.place_in_area(true) + design.build.get_high()
	_check(low.y == VehicleDesign.ABOVE and high.z == -1 and absi(low.x + high.x + 1) <= 1, "Vehicles: it isn't centred: %s to %s" % [low, high])
	design.shift = Vector3i(9999, -9999, -9999)
	design.settle(true)
	high = design.place_in_area(true) + design.build.get_high()
	low = design.place_in_area(true) + design.build.get_low()
	_check(high.x == VehicleDesign.AREA / 2 - 1 and low.y == 0 and low.z == -VehicleDesign.AREA, "Vehicles: moved out of the area: %s to %s" % [low, high])
	# Backups: how it was before comes back, and can be undone in turn.
	var file := loaded.file
	VehicleLibrary.back_up(file)
	VehicleLibrary.back_up(file)
	_check(VehicleLibrary.list_backups(file).size() == 1, "Vehicles: %d backups of one state" % VehicleLibrary.list_backups(file).size())
	loaded.edit(func(build: UnpBuild) -> void: build.place(Vector3i(0, 60, 0), block, 0, 0, 0, 0))
	OS.delay_msec(5)
	VehicleLibrary.save(loaded)
	_check(VehicleLibrary.load_backup(loaded, file, VehicleLibrary.list_backups(file)[0].file) and loaded.build.to_bytes() == bytes
		and VehicleLibrary.list_backups(file).size() == 2, "Vehicles: the backup didn't come back")
	# Vehicles of older versions.
	var old := VehicleDesign.new()
	_check(VehicleLibrary._take_old(old, {"format": 1, "parts": {"block": [0, 0, 0, 1, 0, 0, 1, 1, 0]}}) and old.build.get_count() == 3, "Vehicles: an old one can't be read")


## The kinds of ports: named inputs and outputs, slider panels, lights, unusual links, colours, and
## knobs and sliders moved by their "Set" inputs in a vehicle.
func _test_ports() -> void:
	var design := VehicleDesign.new()
	var panel := Vector3i(0, 1, 0)
	var lamp := Vector3i(2, 1, 0)
	var flip := Vector3i(4, 1, 0)
	var chip := Vector3i(6, 1, 0)
	var dial := Vector3i(9, 1, 0)
	var push := Vector3i(11, 1, 0)
	var turn := Vector3i(13, 1, 0)
	var key := VehicleDesign.key_of
	design.edit(func(build: UnpBuild) -> void:
		build.place(panel, PartCatalog.number_of(&"slider"), 0, 0, 0, 0)
		build.place(lamp, PartCatalog.number_of(&"light"), 0, 0, 0, 0)
		build.place(flip, PartCatalog.number_of(&"switch"), 0, 0, 0, 0)
		build.place(chip, PartCatalog.number_of(&"processor_2x2"), 0, 0, 0, 0)
		build.place(dial, PartCatalog.number_of(&"dial"), 0, 0, 0, 0)
		build.place(push, PartCatalog.number_of(&"button"), 0, 0, 0, 0)
		build.place(turn, PartCatalog.number_of(&"button"), 0, 0, 0, 0))
	design.set_setting(turn, &"toggle", true)
	var pressed := LogicPorts.of(&"button", design.setting_of(push))
	var turned := LogicPorts.of(&"button", design.setting_of(turn))
	_check(design.id_at(push) == &"button" and pressed.size() == 2 and pressed[0].name == "Press" and pressed[1].kind == LogicPorts.Kind.SWITCH and
		turned[0].name == "Set" and turned[1].name == "On", "Ports: a button's ports: %s, %s" % [pressed, turned])
	_check(LogicKeys.is_valid("1,2,3/in/Light") and not LogicKeys.is_valid("1,2,3/in/") and LogicKeys.slot("1,2,3/in/Light") == 0 and
		LogicKeys.input_name("1,2,3/in/Light") == "Light", "Ports: a named input's key")
	var second: String = key.call(panel) + "/out/Slider 2"
	var third: String = key.call(panel) + "/out/Slider 3"
	_check(design.apply_extra(["link", key.call(dial), third]) and design.source_name(second) == "Slider 2", "Ports: a slider panel's third slider")
	design.set_setting(panel, &"name_2", "Pitch")
	design.set_setting(panel, &"count", 2.0)
	design.prune_extras()
	_check(design.source_name(second) == "Pitch" and not design.links.has(key.call(dial)), "Ports: a slider no longer there kept its link: %s" % design.links)
	_check(design.apply_extra(["link", LogicKeys.named_input(lamp, "On"), key.call(flip)]) and design.apply_extra(["link", key.call(lamp), key.call(flip)]),
		"Ports: a light's inputs")
	_check(design.is_unusual(key.call(lamp)) and not design.is_unusual(LogicKeys.named_input(lamp, "On")), "Ports: a switch as a colour isn't marked")
	design.apply_extra(["link", key.call(lamp), second])
	_check(not design.is_unusual(key.call(lamp)), "Ports: a number as a colour is marked")
	_check(not design.apply_extra(["link", LogicKeys.named_input(flip, "Light"), second]) and design.apply_extra(["link", key.call(flip), second]),
		"Ports: a switch's inputs")
	design.apply_extra(["link", key.call(flip), ""])
	_check(design.apply_extra(["link", LogicKeys.input(chip, 1), second]) and design.apply_extra(["link", LogicKeys.named_input(lamp, "On"), LogicKeys.output(chip, "Output")]),
		"Ports: a large processor's links")
	design.apply_extra(["link", LogicKeys.named_input(dial, "Light"), key.call(flip)])
	design.apply_extra(["link", LogicKeys.named_input(dial, "Light"), ""])
	_check(design.links.has(LogicKeys.input(chip, 1)), "Ports: unlinking a named input moved a processor's inputs")
	design.set_setting(chip, &"name", "Autopilot Unit Long")
	_check(design.get_setting(chip, &"name") == "Autopilot Unit L", "Ports: a 2x2 processor's name: %s" % design.get_setting(chip, &"name"))
	_check(ControlLook.two_rows("Autopilot Unit L", 8) == "Autopilot\nUnit L" or ControlLook.two_rows("Autopilot Unit L", 8) == "Autopilo\nt Unit L",
		"Ports: a long name in two rows: %s" % ControlLook.two_rows("Autopilot Unit L", 8))
	_check(ControlLook.two_rows("Pump Left", 8) == "Pump\nLeft", "Ports: two rows split between words: %s" % ControlLook.two_rows("Pump Left", 8))
	_check(LogicPorts.color_of(255000000) == Color(1, 0, 0) and LogicPorts.color_of(-5) == Color.BLACK and LogicPorts.number_of(Color.WHITE) == 255255255 and
		LogicPorts.number_of(LogicPorts.color_of(128064032)) == 128064032 and LogicPorts.color_of(999) == Color(0, 0, 1), "Ports: colours as numbers")
	# A vehicle: a slider moved by what it is given, only when that changes.
	var vehicle := Vehicle.new()
	vehicle.settings = design.extras().settings
	vehicle.links = {key.call(panel): key.call(flip), key.call(flip): second}
	var controls: Array[Dictionary] = [{"key": key.call(panel), "kind": &"slider", "at": panel, "turn": 0, "body_id": 0},
		{"key": key.call(flip), "kind": &"switch", "at": flip, "turn": 0, "body_id": 0},
		{"key": key.call(push), "kind": &"button", "at": push, "turn": 0, "body_id": 0},
		{"key": key.call(turn), "kind": &"button", "at": turn, "turn": 0, "body_id": 0}]
	vehicle._infos = [{"id": 0}]
	vehicle._nodes = [MeshInstance3D.new()]
	vehicle.knobs[key.call(push)] = 1.0   # saved while it was held
	vehicle._make_controls(controls)
	_check(vehicle.value_of(key.call(push)) == 0.0 and vehicle.knob_range(key.call(push)) == Vector2(0, 1), "Ports: a button saved while held wasn't up")
	vehicle.set_knob(key.call(push), 1.0)
	_check(vehicle.tip_of(key.call(push)) == "Button: Pressed", "Ports: a button's tip: %s" % vehicle.tip_of(key.call(push)))
	vehicle.links[key.call(push)] = key.call(flip)   # its Press input: held while the switch is on
	vehicle.set_knob(key.call(push), 0.0)            # the player lets go
	_check(vehicle.value_of(key.call(push)) == 0.0, "Ports: a push button stayed down when let go")
	_check(vehicle.press_button(key.call(turn), true) == 1.0 and vehicle.press_button(key.call(turn), true) == 0.0 and vehicle.is_push_button(key.call(push)) and
		not vehicle.is_push_button(key.call(turn)), "Ports: a toggle button didn't turn over on each press")
	vehicle.set_knob(key.call(panel), 30.0)
	vehicle._follow_sets()
	_check(is_equal_approx(vehicle.value_of(key.call(panel)), 30.0), "Ports: a slider was moved by what it was given at first")
	vehicle.set_knob(key.call(flip), 1.0)
	vehicle._follow_sets()
	_check(is_equal_approx(vehicle.value_of(key.call(panel)), 100.0) and is_equal_approx(vehicle.value_of(second), 0.0), "Ports: a slider didn't follow its Set input: %s" % vehicle.knobs)
	_check(vehicle.value_of(key.call(push)) == 1.0, "Ports: a push button wasn't held down by its Press input")
	_check(vehicle.tip_of(key.call(panel)) == "Slider 1 100, Pitch 0", "Ports: a slider panel's tip: %s" % vehicle.tip_of(key.call(panel)))
	vehicle.turn_knob(second, 1.0, 0.0)
	_check(is_equal_approx(vehicle.value_of(second), 5.0), "Ports: a slider's step: %s" % vehicle.value_of(second))
	vehicle.set_knob(second, 0.2)
	vehicle._follow_sets()
	_check(is_equal_approx(vehicle.value_of(key.call(flip)), 0.0), "Ports: a switch didn't follow its Set input: %s" % vehicle.knobs)
	vehicle._follow_sets()
	_check(vehicle.value_of(key.call(push)) == 0.0, "Ports: a push button stayed down after its Press input went off")
	vehicle._nodes[0].free()
	vehicle.free()


## Names, links to and from processors, and processors running in a vehicle.
func _test_logic() -> void:
	var design := VehicleDesign.new()
	var knob := Vector3i(0, 1, 0)
	var chip := Vector3i(2, 1, 0)
	var servo := Vector3i(4, 1, 0)
	var key := VehicleDesign.key_of
	design.edit(func(build: UnpBuild) -> void:
		build.place(knob, PartCatalog.number_of(&"knob"), 0, 0, 0, 0)
		build.place(chip, PartCatalog.number_of(&"processor"), 0, 0, 0, 0)
		build.place(servo, PartCatalog.number_of(&"servo"), 0, 0, 0, 0))
	_check(design.name_of(knob) == "Knob" and design.name_of(chip) == "Processor", "Logic: default names")
	design.set_setting(knob, &"name", "  Thr\"ott/le ")
	_check(design.name_of(knob) == "Throttle", "Logic: a name isn't cleaned: %s" % design.name_of(knob))
	design.set_setting(servo, &"name", "Nope")
	_check(not design.settings.get(key.call(servo), {}).has(&"name"), "Logic: a servo got a name")
	_check(design.apply_extra(["link", LogicKeys.input(chip, 1), key.call(knob)]), "Logic: a knob can't be linked to a processor")
	_check(not design.apply_extra(["link", LogicKeys.input(chip, 3), key.call(knob)]), "Logic: a processor's inputs can have gaps")
	_check(design.apply_extra(["link", LogicKeys.input(chip, 2), key.call(servo)]), "Logic: a servo's angle can't go to a processor")
	_check(design.input_names(chip) == PackedStringArray(["Throttle", "Servo angle"]), "Logic: input names %s" % design.input_names(chip))
	_check(design.outputs_of(chip) == PackedStringArray(["Output"]), "Logic: a new processor's outputs: %s" % design.outputs_of(chip))
	# As many outputs as inputs: a small processor whose code names 17 has none (a mistake), whatever is kept.
	var was_code: Variant = design.get_setting(chip, &"code")
	var seventeen := ""
	for i in 17:
		seventeen += "output(\"O%d\", %d)\n" % [i + 1, i]
	design.set_setting(chip, &"code", seventeen)
	_check(design.outputs_of(chip).is_empty() and design.outputs_of(chip, true).size() == 17, "Logic: a 1x1 processor with 17 outputs has %d" % design.outputs_of(chip).size())
	design.set_setting(chip, &"code", was_code)
	_check(design.apply_extra(["link", key.call(servo), LogicKeys.output(chip, "Output")]), "Logic: a processor can't drive a servo")
	_check(design.apply_extra(["link", key.call(knob), key.call(servo)]) and design.apply_extra(["link", key.call(knob), ""]), "Logic: a knob's Set input took no link")
	_check(not design.apply_extra(["link", key.call(chip), key.call(knob)]), "Logic: a processor took a link without an input number")
	design.link(LogicKeys.cell(LogicKeys.input(chip, 1)), null)   # not this way: the plain key isn't an input
	design.apply_extra(["link", LogicKeys.input(chip, 1), ""])
	_check(design.processor_inputs(chip) == PackedStringArray([key.call(servo)]), "Logic: the inputs after an unlinked one didn't move up: %s" % design.processor_inputs(chip))
	design.set_setting(chip, &"code", "output(\"Other\", 1)")
	design.prune_extras()
	_check(not design.links.has(key.call(servo)) and design.links.has(LogicKeys.input(chip, 1)), "Logic: a link from an output the code no longer has stayed: %s" % design.links)
	# Copy and cut: a cut keeps the links to the rest, a copy doesn't; turning keeps which input.
	design.links = {}
	design.apply_extra(["link", LogicKeys.input(chip, 1), key.call(knob)])
	design.apply_extra(["link", key.call(servo), LogicKeys.output(chip, "Other")])
	var selection := BuildSelection.new()
	selection.low = Vector3i(0, 0, 0)
	selection.high = Vector3i(3, 3, 3)
	selection.copy(design)
	_check(selection.clip_links.size() == 1 and selection.links_out.is_empty(), "Logic: copying kept links to the rest: %s" % [selection.links_out])
	selection.copy(design, true)
	_check(LogicKeys.output_name(selection.links_out.get(key.call(servo), "")) == "Other", "Logic: cutting lost a link to the rest: %s" % [selection.links_out])
	selection.turn_clipboard(1, false)
	_check(selection.clip_links.keys().size() == 1 and LogicKeys.slot(selection.clip_links.keys()[0]) == 1, "Logic: turning lost which input: %s" % [selection.clip_links])
	# Running: each processor after those it takes from, whatever order the links are in.
	var second := Vector3i(6, 1, 0)
	var vehicle := Vehicle.new()
	vehicle.links = {LogicKeys.input(second, 1): LogicKeys.output(chip, "Twice"), LogicKeys.input(chip, 1): key.call(knob)}
	vehicle.settings = {key.call(chip): {&"code": "output(\"Twice\", input(\"Throttle\") * 2)"}, key.call(knob): {&"name": "Throttle"}}
	vehicle.knobs = {key.call(knob): 10.0}
	vehicle._controls = [{"key": key.call(knob), "kind": &"knob"}]
	vehicle._kinds = {key.call(knob): &"knob", key.call(chip): &"processor", key.call(second): &"processor"}
	vehicle._make_processors()
	vehicle._run_processors(0.02)
	_check(is_equal_approx(vehicle.value_of(LogicKeys.output(second, "Output")), 36.0), "Logic: processors gave %s, not 36" % vehicle.value_of(LogicKeys.output(second, "Output")))
	_check(vehicle.tip_of(key.call(knob)) == "Throttle: 10" and vehicle.tip_of(key.call(chip)) == "Processor: Twice 20", "Logic: the tips: %s, %s" % [vehicle.tip_of(key.call(knob)), vehicle.tip_of(key.call(chip))])
	# Which part is looked at: a ray hitting the top of the knob from above.
	vehicle.parts = Vehicle.pack(design.build.to_bytes())
	vehicle._now = [Transform3D()]
	var top := (Vector3(knob) + Vector3(0.5, 1.0, 0.5)) * UnpBuild.get_grid()
	_check(vehicle.part_at(0, top, Vector3.DOWN) == key.call(knob), "Logic: the part looked at was %s, not the knob" % vehicle.part_at(0, top, Vector3.DOWN))
	vehicle.free()
	# Voice: a sample comes back about as it was.
	for sample: float in [0.0, 0.01, -0.2, 0.5, -0.9]:
		_check(absf(Voice.decode(Voice.encode(sample)) - sample) < maxf(0.002, absf(sample) * 0.04), "Voice: %s came back as %s" % [sample, Voice.decode(Voice.encode(sample))])
	# Saved programs.
	var was := ProcessorLibrary.root
	ProcessorLibrary.root = "user://test_processors"
	var file := ProcessorLibrary.save("Steering", "output(\"Left\", input(1))", [["Wheel", "Turned by a knob"]])
	var back := ProcessorLibrary.read(file)
	var raw := Storage.read_json(ProcessorLibrary.root.path_join(file + ".json"))
	_check(not file.is_empty() and back.get("code", "") == "output(\"Left\", input(1))" and ProcessorLibrary.find("steering") == file and
		back.get("size") == &"processor" and back.get("inputs") == [["Wheel", "Turned by a knob"]] and back.get("outputs") == PackedStringArray(["Left"]) and
		not raw.has("size") and not raw.has("layout"), "Logic: a saved processor didn't come back: %s from %s" % [back, raw])
	_check(ProcessorLibrary.save("Steering", "1", []).is_empty() == false and ProcessorLibrary.list().size() == 1, "Logic: saving under the same name made another")
	Storage.write_json(ProcessorLibrary.root.path_join("old.json"), {"format": 1, "name": "Old", "code": "output(\"A\", 1)", "saved": 1.0})
	var old := ProcessorLibrary.read("old")
	_check(old.get("size") == &"processor" and old.get("inputs") == [] and ProcessorLibrary.list().size() == 2, "Logic: a processor saved before 0.1.62 reads as %s" % old)
	var many := []
	for i in 20:
		many.append(["In %d" % (i + 1), ""])
	Storage.write_json(ProcessorLibrary.root.path_join("old.json"), {"format": 2, "name": "Old", "code": "output(\"A\", 1)", "size": "processor", "inputs": many, "saved": 1.0})
	old = ProcessorLibrary.read("old")
	_check(old.get("size") == &"processor_1x2", "Logic: a program of 20 inputs saved from a 1x1 goes in %s, not the smallest it fits (1x2)" % old.get("size"))
	_check(LogicKeys.smallest_for(0) == &"processor" and LogicKeys.smallest_for(7) == &"processor" and LogicKeys.smallest_for(16) == &"processor" and
		LogicKeys.smallest_for(17) == &"processor_1x2" and LogicKeys.smallest_for(25) == &"processor_2x2" and LogicKeys.smallest_for(60) == &"processor_2x2",
		"Logic: the smallest processors for 0, 7, 16, 17, 25 and 60 inputs are wrong")
	ProcessorLibrary.delete("old")
	ProcessorLibrary.delete(file)
	for preset in ProcessorLibrary.presets():
		var program := UnpProgram.new()
		var names := PackedStringArray()
		for entry: Array in preset.inputs:
			names.append(entry[0])
		_check(program.compile(preset.code, names) and not preset.outputs.is_empty() and preset.size == LogicKeys.smallest_for(names.size()),
			"Logic: the preset %s: %s" % [preset.name, program.get_error()])
	for example: Array in ProcessorPage.EXAMPLES + [["The code of a new processor", LogicKeys.DEFAULT_CODE]]:
		var program := UnpProgram.new()
		_check(program.compile(example[1], PackedStringArray(["Steering"])), "Logic: the example \"%s\": %s" % [example[0], program.get_error()])
	DirAccess.remove_absolute(ProcessorLibrary.root)
	ProcessorLibrary.root = was


## Whether two programs give the same outputs over 60 runs with the same inputs: "" if they do.
func _runs_alike(a: String, b: String, names: PackedStringArray) -> String:
	var one := UnpProgram.new()
	var two := UnpProgram.new()
	if not one.compile(a, names):
		return "the code doesn't compile: " + one.get_error()
	if not two.compile(b, names):
		return "the tiles' code doesn't compile (line %d: %s)" % [two.get_error_line(), two.get_error()]
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for frame in 60:
		var inputs := PackedFloat64Array()
		for i in names.size():
			inputs.append([0.0, 1.0, rng.randf_range(-100, 100), 0.5, 60.0][rng.randi() % 5])
		one.run(inputs, 0.02)
		two.run(inputs, 0.02)
		var values := {}
		for i in two.get_outputs().size():
			values[two.get_outputs()[i]] = two.get_output_values()[i]
		for i in one.get_outputs().size():
			var name := one.get_outputs()[i]
			if not values.has(name) or absf(one.get_output_values()[i] - float(values[name])) > 1e-9:
				return "run %d, %s is %s, not %s" % [frame, name, values.get(name), one.get_output_values()[i]]
	return ""


## Code as tiles (LogicGraph) and back: it runs the same, and reads the same the second time.
func _test_tiles() -> void:
	var programs := []
	for preset in ProcessorLibrary.presets():
		var names := PackedStringArray()
		for entry: Array in preset.inputs:
			names.append(entry[0])
		programs.append([preset.name, preset.code, names])
	for example: Array in ProcessorPage.EXAMPLES:
		programs.append([example[0], example[1], PackedStringArray(["Steering"])])
	programs.append(["new", LogicKeys.DEFAULT_CODE, PackedStringArray(["A", "B"])])
	programs.append(["swap", "keep a = 1\nkeep b = 2\nlet t = a\na = b\nb = t\noutput(\"A\", a)\noutput(\"B\", b)\n", PackedStringArray()])
	programs.append(["nested", "let x = input(1)\nif x > 10 {\n\tif x > 50 {\n\t\toutput(\"Big\", 2)\n\t} else {\n\t\toutput(\"Big\", 1)\n\t}\n\toutput(\"Any\", 1)\n} elif x < -10 {\n\toutput(\"Any\", -1)\n}\n", PackedStringArray(["X"])])
	programs.append(["shared", "let s = input(1) + input(2)\noutput(\"A\", s * 2)\noutput(\"B\", s - 1)\noutput(\"C\", -(2 ^ 2) + (1 - (2 - 3)) / -4 % 3)\noutput(\"D\", not (1 < 2) and (3 >= 2 or false))\n", PackedStringArray(["P", "Q"])])
	programs.append(["counter", "keep n = 0\nif input(1) > 0.5 {\n\tn += 1\n}\noutput(\"Count\", n)\n", PackedStringArray(["Go"])])
	programs.append(["many", "output(\"M\", max(input(1), 3, -2, min(5, input(2))))\noutput(\"T\", time() + dt() * pi)\n", PackedStringArray(["P", "Q"])])
	programs.append(["again", "let a = input(1)\na = a * 2\na += 1\noutput(\"A\", a)\n", PackedStringArray(["P"])])
	for entry: Array in programs:
		var graph := LogicGraph.new()
		if not graph.from_code(entry[1], entry[2]):
			_failures.append("Tiles: \"%s\" can't be shown: %s" % [entry[0], graph.problem])
			continue
		var code := graph.to_code()
		var differs := _runs_alike(entry[1], code, entry[2])
		_check(differs.is_empty(), "Tiles: \"%s\" as tiles: %s\n%s" % [entry[0], differs, code])
		var again := LogicGraph.new()
		again.from_code(code, entry[2])
		_check(again.to_code() == code, "Tiles: \"%s\" reads differently the second time:\n%s\n%s" % [entry[0], code, again.to_code()])
	# What a person writes comes back as it was.
	for code: String in ["keep n = 0\nif input(1) > 0.5 {\n\tn += 1\n}\noutput(\"Count\", n)\n",
			"keep on = 0\nlet value = input(1)\nif value > 50 {\n\ton = 1\n} else if value < 20 {\n\ton = 0\n}\noutput(\"Switch\", on)\n",
			"# A note\nlet speed = input(\"P\") * 2\n# Before\noutput(\"Out\", speed)\n"]:
		var graph := LogicGraph.new()
		graph.from_code(code, PackedStringArray(["P"]))
		var back := graph.to_code()
		_check(back.replace("let value = input(1)\nkeep on = 0", "keep on = 0\nlet value = input(1)") == code, "Tiles: written back differently:\n%s\n%s" % [code, back])
	_test_loop_tiles()
	# Made from tiles: two inputs added, the sum to an output; a loop is refused; a memory may take its own value.
	var graph := LogicGraph.new()
	graph.from_code("", PackedStringArray(["Left", "Right"]))
	var left := 0
	var right := 0
	for tile: Dictionary in graph.tiles.values():
		if tile.kind == "input":
			if tile.name == "Left":
				left = tile.id
			else:
				right = tile.id
	var add := graph.add_tile("op", "+")
	var out := graph.add_tile("output")
	graph.tiles[out].name = "Sum"
	_check(left != 0 and right != 0 and graph.link(left, add, 0).is_empty() and graph.link(right, add, 1).is_empty() and graph.link(add, out, 0).is_empty(),
		"Tiles: inputs couldn't be linked")
	_check(graph.to_code().contains("output(\"Sum\", input(\"Left\") + input(\"Right\"))"), "Tiles: the sum is written as\n%s" % graph.to_code())
	var twice := graph.add_tile("op", "*")
	graph.link(add, twice, 0)
	_check(not graph.link(twice, add, 1).is_empty(), "Tiles: a loop was linked")
	var memory := graph.add_tile("memory")
	graph.tiles[memory].name = "total"
	var more := graph.add_tile("op", "+")
	graph.link(memory, more, 0)
	graph.set_arg(more, 1, "1")
	_check(graph.link(more, memory, 1).is_empty() and graph.to_code().contains("total += 1"), "Tiles: a counting memory is\n%s" % graph.to_code())
	graph.set_command(add, "max")
	var code := graph.to_code()
	_check(code.contains("max(input(\"Left\"), input(\"Right\"))") and UnpProgram.new().compile(code, graph.input_names), "Tiles: a changed command is\n%s" % code)
	graph.remove(add)
	_check(UnpProgram.new().compile(graph.to_code(), graph.input_names), "Tiles: deleting a tile left code that doesn't compile")
	# Where they are stays, also after the code is read again.
	graph = LogicGraph.new()
	graph.from_code(ProcessorPage.EXAMPLES[1][1], PackedStringArray(["Steering"]))
	graph.lay_out()
	var moved_id: int = graph.tiles.keys()[2]
	graph.tiles[moved_id].at = LogicGraph.at_of(Vector2i(18, 50))
	var kept := graph.layout()
	var read := LogicGraph.new()
	read.from_code(graph.to_code(), PackedStringArray(["Steering"]))
	read.place(kept)
	_check(read.layout() == kept, "Tiles: where they were wasn't kept: %s, not %s" % [read.layout(), kept])
	_check(LogicKeys.clean_layout({"a": [1, 2], "b": "x", 3: [1, 1], "c": [9999, -4]}) == {"a": [1, 2], "c": [LogicGraph.MOST.x, 0]}, "Tiles: a layout is cleaned wrong")
	for command: Dictionary in LogicWords.all():
		_check(not String(command.title).is_empty() and not String(command.about).is_empty(), "Tiles: the command %s has no title or words" % command.id)
	_check(LogicWords.search("add")[0].id == "+" and LogicWords.search("limit")[0].id == "clamp" and LogicWords.search("+")[0].id == "+",
		"Tiles: typing finds %s" % [LogicWords.search("add").map(func(c: Dictionary) -> String: return c.id)])


## Loops, breaks, and lets and keeps inside blocks as tiles and back; random programs too.
func _test_loop_tiles() -> void:
	var names := PackedStringArray(["A", "B"])
	# Written back as they were.
	for code: String in ["let i = 0\nwhile i < 3 {\n\ti += 1\n}\noutput(\"A\", i)\n",
			"let i = 0\nwhile true {\n\ti += 1\n\tif i > 5 {\n\t\tbreak\n\t}\n}\noutput(\"I\", i)\n",
			"let n = 0\nlet a = 0\nwhile a < 3 {\n\tlet b = 0\n\twhile b < a {\n\t\tn += a * b\n\t\tb += 1\n\t}\n\ta += 1\n}\noutput(\"N\", n)\n",
			"output(\"O\", 1)\nlet i = 0\nwhile i < input(1) and i < 4 {\n\toutput(\"O\", i * 10)\n\ti += 1\n}\noutput(\"P\", i)\n",
			"let i = 0\noutput(\"Before\", i)\nwhile i < 3 {\n\ti += 1\n}\noutput(\"After\", i)\n",
			"keep total = 0\ntotal += input(1) * 7\nwhile total > 360 {\n\ttotal -= 360\n}\noutput(\"Angle\", total)\n",
			"keep x = 0\nif input(1) > 0.5 {\n\tx = input(2) * 2\n}\noutput(\"X\", x)\n"]:
		var graph := LogicGraph.new()
		_check(graph.from_code(code, names), "Loops: can't be shown as tiles (%s):\n%s" % [graph.problem, code])
		_check(graph.to_code() == code, "Loops: written back differently:\n%s\n%s" % [code, graph.to_code()])
	# Run the same, and read the same the second time.
	var cases: Array[String] = ["let i = 0\nwhile true {\n\tif i > 5 {\n\t\tbreak\n\t}\n\ti += 1\n}\noutput(\"I\", i)\n",
		"let a = 1\nlet b = 2\nlet i = 0\nwhile i < 3 {\n\tlet t = a\n\ta = b\n\tb = t + a\n\ti += 1\n}\noutput(\"A\", a)\noutput(\"B\", b)\n",
		"let i = 0\nif input(1) > 0.5 {\n\twhile i < 4 {\n\t\ti += 2\n\t}\n}\noutput(\"I\", i)\n",
		"if input(1) > 0.5 {\n\tlet x = input(2) * 2\n}\noutput(\"X\", x)\n",
		"let i = 0\nwhile i < 3 {\n\tlet last = i * 5\n\ti += 1\n}\noutput(\"L\", last)\n",
		"if input(1) > 0.5 {\n\tkeep start = input(2)\n\tstart += 1\n}\noutput(\"S\", start)\n",
		"let i = 0\nlet s = 0\nwhile i < 10 {\n\tif i % 2 == 0 {\n\t\ts += i\n\t} else if i > 6 {\n\t\tbreak\n\t}\n\ti += 1\n}\noutput(\"S\", s)\noutput(\"I\", i)\n",
		"let i = 0\nwhile i < 2 {\n\toutput(\"O\", i)\n\ti += 1\n}\noutput(\"O\", 99)\n"]
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	for n in 250:
		cases.append(_random_program(rng))
	var shown := 0
	for code in cases:
		var graph := LogicGraph.new()
		if not graph.from_code(code, names):
			_check(graph.problem.contains("keep inside a while"), "Loops: can't be shown as tiles (%s):\n%s" % [graph.problem, code])
			continue
		shown += 1
		var back := graph.to_code()
		var differs := _runs_alike(code, back, names)
		_check(differs.is_empty(), "Loops: runs differently as tiles (%s):\n%s\n%s" % [differs, code, back])
		var again := LogicGraph.new()
		again.from_code(back, names)
		_check(again.to_code() == back, "Loops: reads differently the second time:\n%s\n%s" % [back, again.to_code()])
		again.lay_out()
		var fits := again._frames_fit()
		for tile: Dictionary in again.tiles.values():
			fits = fits and (again._scope_of_frame(tile) if tile.kind == "loop" else again.scope_at(LogicGraph.slot_of(tile.at))) == tile.in
		_check(fits, "Loops: laid out outside their frames:\n%s" % back)
	_check(shown > 200, "Loops: only %d of %d programs could be shown as tiles" % [shown, cases.size()])
	var refused := LogicGraph.new()
	_check(not refused.from_code("let i = 0\nwhile i < 3 {\n\tkeep k = 1\n\ti += 1\n}\n", names) and refused.problem.contains("keep inside a while"),
		"Loops: a keep inside a loop was shown as tiles")
	# Made on the board: a loop round a counter, moving tiles in and out of its frame, its size.
	var graph := LogicGraph.new()
	graph.from_code("", names)
	graph.lay_out()
	var loop := graph.add_tile("loop", "", LogicGraph.at_of(Vector2i(12, 4)))   # (its frame: slots 12 to 23 across, 4 to 6 down)
	var counter := graph.add_tile("memory", "", LogicGraph.at_of(Vector2i(12, 5)))
	graph.tiles[counter].name = "i"
	_check(graph.tiles[counter].in == loop and graph.scope_at(Vector2i(12, 4)) == 0 and graph.scope_at(Vector2i(14, 4)) == 0, "Loops: a tile in a frame isn't in its loop")
	var step := graph.add_tile("op", "+", LogicGraph.at_of(Vector2i(15, 5)))   # right next to the counter
	var check := graph.add_tile("op", "<", LogicGraph.at_of(Vector2i(19, 5)))
	var out := graph.add_tile("output", "", LogicGraph.at_of(Vector2i(28, 4)))
	graph.tiles[out].name = "Count"
	graph.set_arg(step, 1, "1")
	graph.set_arg(check, 1, "5")
	_check(graph.link(counter, step, 0).is_empty() and graph.link(step, counter, 1).is_empty() and graph.link(counter, check, 0).is_empty() \
		and graph.link(check, loop, 0).is_empty() and graph.link(counter, out, 0).is_empty(), "Loops: a counting loop couldn't be linked")
	var code := graph.to_code()
	_check(code.contains("while i < 5 {") and code.contains("i += 1") and code.contains("output(\"Count\", i)"), "Loops: a counting loop is written as\n%s" % code)
	var program := UnpProgram.new()
	_check(program.compile(code, names), "Loops: a counting loop doesn't compile:\n%s" % code)
	program.run(PackedFloat64Array([0, 0]), 0.02)
	_check(program.get_output_values().size() == 1 and program.get_output_values()[0] == 5.0, "Loops: a counting loop gives %s" % program.get_output_values())
	_check(not graph.link(step, out, 0).is_empty(), "Loops: a value inside a loop was linked outside it")
	_check(graph.move_tiles({out: LogicGraph.at_of(Vector2i(16, 6))}).is_empty() and graph.tiles[out].in == loop, "Loops: an output couldn't be moved into a loop")
	_check(graph.move_tiles({out: LogicGraph.at_of(Vector2i(28, 4))}).is_empty() and graph.tiles[out].in == 0, "Loops: an output couldn't be moved out of a loop")
	_check(not graph.move_tiles({out: LogicGraph.at_of(Vector2i(13, 5))}).is_empty() and Vector2i(graph.tiles[out].at) == LogicGraph.at_of(Vector2i(28, 4)), "Loops: a tile was put over another")
	_check(not graph.move_tiles({out: LogicGraph.at_of(Vector2i(22, 5))}).is_empty(), "Loops: a tile was put half in a frame")
	_check(not graph.move_tiles({step: LogicGraph.at_of(Vector2i(40, 40))}).is_empty() and graph.tiles[step].in == loop, "Loops: a tile taken out of its loop left a link from inside")
	_check(not graph.can_resize(loop, Vector2i(2, 2)) and not graph.can_resize(loop, Vector2i(9, 3)) and graph.can_resize(loop, Vector2i(10, 2)) and graph.can_resize(loop, Vector2i(14, 5)),
		"Loops: a frame's size is checked wrong")
	_check(graph.free_rect(0, Vector2i(12, 4), LogicGraph.LOOP_SIZE) != Vector2i(12, 4) and graph.free_rect(0, Vector2i(12, 4), LogicGraph.LOOP_SIZE).x >= 0,
		"Loops: room for a new loop is found wrong")
	graph.remove(loop)
	_check(graph.tiles[counter].in == 0 and UnpProgram.new().compile(graph.to_code(), names), "Loops: deleting a loop left\n%s" % graph.to_code())
	_check(LogicKeys.clean_layout({"loop/1": [10, 20, 3, 4], "x": [1, 2, 3]}) == {"loop/1": [10, 20, 3, 4]}, "Loops: a loop's place is cleaned wrong")


## A random program that compiles: lets, sets, outputs, ifs, while loops that end (counters), breaks,
## keeps (not in loops).
func _random_program(rng: RandomNumberGenerator) -> String:
	var made: Array[String] = []
	var counters := {}
	var lines := _random_block(rng, made, counters, 0, false, 6)
	return "\n".join(lines) + "\n"


func _random_block(rng: RandomNumberGenerator, made: Array[String], counters: Dictionary, depth: int, in_loop: bool, most: int) -> Array[String]:
	var out: Array[String] = []
	var t := "\t".repeat(depth)
	for i in rng.randi_range(1, most):
		var pick := rng.randi() % 10
		var settable := made.filter(func(name: String) -> bool: return not counters.has(name))
		if pick <= 1 or made.is_empty():
			out.append("%slet v%d = %s" % [t, made.size(), _random_expression(rng, made, 2)])
			made.append("v%d" % made.size())
		elif pick == 2 and not settable.is_empty():
			out.append("%s%s %s %s" % [t, settable[rng.randi() % settable.size()], ["=", "+=", "-=", "*="][rng.randi() % 4], _random_expression(rng, made, 2)])
		elif pick <= 4 and depth < 3:
			out.append("%sif %s {" % [t, _random_condition(rng, made)])
			out.append_array(_random_block(rng, made, counters, depth + 1, in_loop, 3))
			if rng.randf() < 0.4:
				out.append("%s} else {" % t)
				out.append_array(_random_block(rng, made, counters, depth + 1, in_loop, 2))
			out.append("%s}" % t)
		elif pick == 5 and depth < 3:
			var counter := "i%d" % made.size()
			made.append(counter)
			counters[counter] = true
			out.append("%slet %s = 0" % [t, counter])
			out.append("%swhile %s < %d%s {" % [t, counter, rng.randi_range(0, 4), "" if rng.randf() < 0.6 else " and " + _random_condition(rng, made)])
			out.append_array(_random_block(rng, made, counters, depth + 1, true, 3))
			out.append("%s\t%s += 1" % [t, counter])
			out.append("%s}" % t)
		elif pick == 6 and in_loop:
			out.append("%sif %s {" % [t, _random_condition(rng, made)])
			out.append("%s\tbreak" % t)
			out.append("%s}" % t)
		elif pick == 7 and not in_loop:
			out.append("%skeep k%d = %s" % [t, made.size(), _random_expression(rng, made, 1)])
			made.append("k%d" % made.size())
		else:
			out.append("%soutput(\"O%d\", %s)" % [t, rng.randi() % 3, _random_expression(rng, made, 2)])
	return out


func _random_condition(rng: RandomNumberGenerator, made: Array[String]) -> String:
	var condition := "%s %s %s" % [_random_expression(rng, made, 1), ["<", ">", "==", "!=", "<=", ">="][rng.randi() % 6], _random_expression(rng, made, 1)]
	return "not (%s)" % condition if rng.randf() < 0.15 else condition


func _random_expression(rng: RandomNumberGenerator, made: Array[String], depth: int) -> String:
	match rng.randi() % (6 if depth > 0 else 3):
		0:
			return ["0", "1", "2", "0.5", "-1"][rng.randi() % 5]
		1:
			return "input(%d)" % rng.randi_range(1, 2) if rng.randf() < 0.5 else "input(\"B\")"
		2:
			return made[rng.randi() % made.size()] if not made.is_empty() else "1"
		3, 4:
			return "(%s %s %s)" % [_random_expression(rng, made, depth - 1), ["+", "-", "*", "/", "%"][rng.randi() % 5], _random_expression(rng, made, depth - 1)]
	return ["min(%s, %s)", "max(%s, %s)", "choose(%s, %s, 1)"][rng.randi() % 3] % [_random_expression(rng, made, depth - 1), _random_expression(rng, made, depth - 1)]


## Every command, as a tile with numbers in its nodes, gives what the same command written as code
## gives; and that code, as tiles and back, gives it too.
func _test_commands() -> void:
	var values := ["0.7", "2.5", "4"]
	for command: Dictionary in LogicWords.all():
		var id: String = command.id
		if id in ["output", "memory", "number", "input", "loop"]:
			continue
		var count := int(command.least)
		var args := PackedStringArray(values.slice(0, count)) if id != "input_at" else PackedStringArray(["1"])
		var expression := ""
		if LogicWords.OPERATORS.has(id) and count == 2:
			expression = "%s %s %s" % [args[0], id, args[1]]
		elif id == "neg":
			expression = "-" + args[0]
		elif id == "not":
			expression = "not " + args[0]
		elif id == "same":
			expression = args[0]
		elif id == "input_at":
			expression = "input(%s)" % args[0]
		else:
			expression = "%s(%s)" % [id, ", ".join(args)]
		var written := "output(\"O\", %s)\n" % expression
		var graph := LogicGraph.new()
		graph.from_code("", PackedStringArray(["X"]))
		var tile := graph.add_tile("op", id)
		for i in count:
			graph.set_arg(tile, i, args[i])
		var out := graph.add_tile("output")
		graph.tiles[out].name = "O"
		_check(graph.link(tile, out, 0).is_empty(), "Commands: %s can't be linked to an output" % id)
		var from_tiles := graph.to_code()
		var differs := _runs_alike(written, from_tiles, PackedStringArray(["X"]))
		_check(differs.is_empty(), "Commands: the tile %s (%s) as code: %s\n%s" % [command.title, id, differs, from_tiles])
		var read := LogicGraph.new()
		if not read.from_code(written, PackedStringArray(["X"])):
			_failures.append("Commands: %s can't be shown as tiles: %s" % [written, read.problem])
			continue
		differs = _runs_alike(written, read.to_code(), PackedStringArray(["X"]))
		_check(differs.is_empty(), "Commands: %s as tiles and back: %s\n%s" % [written.strip_edges(), differs, read.to_code()])
	# A number tile: its value in the code, and given on to what it is linked to.
	var graph := LogicGraph.new()
	graph.from_code("", PackedStringArray())
	var number := graph.add_tile("number")
	graph.tiles[number].value = "5.6"
	var twice := graph.add_tile("op", "*")
	graph.link(number, twice, 0)
	graph.set_arg(twice, 1, "2")
	var out := graph.add_tile("output")
	graph.tiles[out].name = "O"
	graph.link(twice, out, 0)
	_check(_runs_alike("output(\"O\", 11.2)\n", graph.to_code(), PackedStringArray()).is_empty(), "Commands: a number tile of 5.6, doubled, is\n%s" % graph.to_code())


## The Logic tab of a processor's page: a tile made with the hotbar and linked, written into the code;
## undo; switching tabs keeps both the same; closing hands back where the tiles are.
func _test_logic_board(editor: VehicleEditor) -> void:
	var design := editor.design
	design.reset()
	var chip := Vector3i(0, 1, 0)
	design.edit(func(build: UnpBuild) -> void: build.place(chip, PartCatalog.number_of(&"processor"), 0, 0, 0, 0xFFFFFF))
	design.set_setting(chip, &"code", "output(\"Out\", 1)\n")
	var hotbar: Variant = Settings.get_value("editor", "logic_hotbar")
	Settings.set_value("editor", "logic_hotbar", Settings.default_value("editor", "logic_hotbar"), false)
	var page := ProcessorPage.new()
	page.setup(design, chip, false)
	editor.ui.add_child(page)
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _key(KEY_E, false, true)
	_check(page._tab == 0, "Logic: Ctrl+E on the Overview went to %d" % page._tab)
	page._show_tab(1)
	await _key(KEY_E, false, true)
	_check(page._tab == 2, "Logic: Ctrl+E didn't switch to the code")
	await _key(KEY_E, false, true)
	_check(page._tab == 1, "Logic: Ctrl+E didn't switch back")
	var board := page._board
	_check(board.graph.tiles.size() == 1 and not board.has_problem(), "Logic: the tiles of output(\"Out\", 1) are %s" % board.graph.tiles)
	# Slot 1 (Add) makes a tile; its value goes to the output.
	board._selected = {}
	await _key(KEY_1)
	var add := 0
	var out := 0
	for tile: Dictionary in board.graph.tiles.values():
		if tile.op == "+":
			add = tile.id
		if tile.kind == "output":
			out = tile.id
	_check(add != 0, "Logic: key 1 didn't make an Add tile")
	board.graph.tiles[add].args = ["2", "3"]
	board._change(func() -> String: return board.graph.link(add, out, 0))
	_check(page._code.text.contains("output(\"Out\", 2 + 3)"), "Logic: the code became\n%s" % page._code.text)
	# Another command for the chosen tile with a key; undo gives the code back.
	for tile: Dictionary in board.graph.tiles.values():
		if tile.op == "+":
			board._selected = {tile.id: true}
	await _key(KEY_3)
	_check(page._code.text.contains("2 * 3"), "Logic: key 3 on a chosen tile gave\n%s" % page._code.text)
	await _key(KEY_Z, false, true)
	_check(page._code.text.contains("2 + 3"), "Logic: Ctrl+Z gave\n%s" % page._code.text)
	# Typing a command: the first that fits is chosen.
	board._start_blank(Vector2i(40, 40))
	board._field.text = "limi"
	board._show_choices()
	_check(not board._found.is_empty() and board._found[0].id == "clamp", "Logic: typing limi offers %s" % [board._found.map(func(c: Dictionary) -> String: return c.id)])
	# Dragged from the list onto the last slot of the hotbar, it is kept there.
	board._choices.item_clicked.emit(0, Vector2.ZERO, MOUSE_BUTTON_LEFT)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.global_position = board._slots[9].get_global_rect().get_center()
	board._input(release)
	_check(board._hotbar()[9] == "clamp", "Logic: a command dragged to the hotbar left it %s" % [board._hotbar()])
	board._finish_editing(true)
	_check(board.graph.tiles.values().any(func(t: Dictionary) -> bool: return t.op == "clamp"), "Logic: the typed command made no tile")
	# With the mouse: a double click on the grid starts a new tile; typed "number", it is a Number,
	# set to 5.6 in the panel on the left.
	page._show_tab(2)
	page._code.text = "output(\"Out\", 1)\n"
	page._show_tab(1)
	await get_tree().process_frame
	var empty := board._to_screen(Vector2(LogicGraph.at_of(Vector2i(9, 5))) + Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * 0.5)
	_board_click(board, empty, true)
	_check(not board._blank.is_empty() and board._editing.get("kind", "") == "command", "Logic: a double click on the grid didn't start a new tile")
	board._field.text = "number"
	board._show_choices()
	board._finish_editing(true)
	var number := 0
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "number":
			number = tile.id
	_check(number != 0 and board._selected.has(number) and LogicGraph.slot_of(board.graph.tiles[number].at) == Vector2i(9, 5),
		"Logic: the new Number isn't chosen in its slot: %s" % [board.graph.tiles.get(number)])
	var fields := board._panel.find_children("*", "LineEdit", true, false)
	if not fields.is_empty():
		(fields[0] as LineEdit).text = "5.6"
		(fields[0] as LineEdit).text_submitted.emit("5.6")
	_check(page._code.text.contains("5.6"), "Logic: the panel didn't set the number:\n%s" % page._code.text)
	# Dragged two slots to the right, it lands there; dropped on the output, they swap places.
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "number":
			number = tile.id
	var output := 0
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "output":
			output = tile.id
	var start: Vector2 = board._tile_rect(board.graph.tiles[number]).get_center()
	_board_drag(board, start, start + Vector2(LogicGraph.STEP.x * 2, 0) * LogicBoard.CELL * board._zoom)
	_check(LogicGraph.slot_of(board.graph.tiles[number].at) == Vector2i(11, 5), "Logic: a tile dragged two slots is in %s" % LogicGraph.slot_of(board.graph.tiles[number].at))
	# The move is a step to undo and redo.
	await _key(KEY_Z, false, true)
	_check(LogicGraph.slot_of(board.graph.tiles[number].at) == Vector2i(9, 5), "Logic: Ctrl+Z after a move left the tile in %s" % LogicGraph.slot_of(board.graph.tiles[number].at))
	await _key(KEY_Z, true, true)
	_check(LogicGraph.slot_of(board.graph.tiles[number].at) == Vector2i(11, 5), "Logic: Ctrl+Shift+Z after a move left the tile in %s" % LogicGraph.slot_of(board.graph.tiles[number].at))
	# Not over another tile, but right next to it: a tile is dropped one step from the number, then three.
	var probe := board.graph.add_tile("number", "", LogicGraph.at_of(Vector2i(30, 30)))
	_check(not board.graph.move_tiles({probe: LogicGraph.at_of(Vector2i(12, 5))}).is_empty() and board.graph.move_tiles({probe: LogicGraph.at_of(Vector2i(14, 5))}).is_empty(),
		"Logic: tiles can be over each other, or can't stand side by side")
	board.graph.remove(probe)
	board._change(func() -> void: pass)
	# A box dragged round the number on the empty board chooses it, without Shift; a click away, nothing.
	var box_from := board._tile_rect(board.graph.tiles[number]).position - Vector2(10, 10)
	_board_drag(board, box_from, board._tile_rect(board.graph.tiles[number]).end + Vector2(10, 10))
	_check(board._selected.keys() == [number], "Logic: a box round a tile chose %s" % [board._selected.keys()])
	_board_click(board, box_from)
	_check(board._selected.is_empty(), "Logic: a click on the empty board left %s chosen" % [board._selected.keys()])
	# Copied and pasted: another number like it, chosen, in the code too; cut: gone, and pasted back.
	board._select({number: true})
	var count := board.graph.tiles.size()
	await _key(KEY_C, false, true)
	board._mouse = board._to_screen(Vector2(LogicGraph.at_of(Vector2i(17, 2))) + Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * 0.5)
	await _key(KEY_V, false, true)
	var pasted: int = board._selected.keys()[0] if board._selected.size() == 1 else 0
	_check(board.graph.tiles.size() == count + 1 and pasted != number and pasted != 0 and board.graph.tiles[pasted].kind == "number" and board.graph.tiles[pasted].value == "5.6",
		"Logic: Ctrl+C and Ctrl+V gave %s" % [board.graph.tiles.values().map(func(t: Dictionary) -> String: return "%s %s" % [t.kind, t.at])])
	await _key(KEY_X, false, true)
	_check(board.graph.tiles.size() == count and not board.graph.tiles.has(pasted), "Logic: Ctrl+X left the tile")
	await _key(KEY_Z, false, true)
	_check(board.graph.tiles.size() == count + 1, "Logic: Ctrl+Z after Ctrl+X didn't bring the tile back")
	await _key(KEY_Z, false, true)
	_check(board.graph.tiles.size() == count, "Logic: Ctrl+Z after Ctrl+V left the pasted tile")
	# A link dragged the other way: from the output's empty node to the number.
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "number":
			number = tile.id
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "output":
			output = tile.id
	board._hover = output
	board._open = output
	var was_linked: int = board.graph.tiles[output].links[0] if not (board.graph.tiles[output].links as Array).is_empty() else 0
	board._change(func() -> void: board.graph.unlink(output, 0))
	board._open = output
	var ring := board._row_rect(board.graph.tiles[output], 0).position + Vector2(5, board._row_rect(board.graph.tiles[output], 0).size.y * 0.5)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = ring
	press.pressed = true
	board._mouse = ring
	board._press(press)
	_check(board._drag.get("kind", "") == "wire_in", "Logic: a drag from an empty node didn't start a link (%s)" % [board._drag])
	board._mouse = board._tile_rect(board.graph.tiles[number]).get_center()
	board._release()
	_check(page._code.text.contains("output(\"Out\", value_number)"), "Logic: a link from a node to a tile gave %s" % page._code.text.c_escape())
	for tile: Dictionary in board.graph.tiles.values():   # (the tiles are made again from the code after each change)
		if tile.kind == "output":
			output = tile.id
		if tile.kind == "number":
			number = tile.id
	# Shift + drag from the number's right side carries its link; let go on the empty board, it is dropped.
	var carry := InputEventMouseButton.new()
	carry.button_index = MOUSE_BUTTON_LEFT
	carry.pressed = true
	carry.shift_pressed = true
	board._open = 0
	board._mouse = board._out_at(board.graph.tiles[number])
	board._press(carry)
	_check(board._drag.get("kind", "") == "carry", "Logic: Shift + drag from a tile's right side didn't take its links (%s)" % [board._drag])
	board._mouse = board._to_screen(Vector2(LogicGraph.at_of(Vector2i(17, 6))))
	board._release()
	_check(not page._code.text.contains("value_number)"), "Logic: carried links let go on the board stayed:%s" % page._code.text.c_escape())
	await _key(KEY_Z, false, true)
	_check(page._code.text.contains("output(\"Out\", value_number)"), "Logic: Ctrl+Z didn't bring the carried link back: %s" % page._code.text.c_escape())
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "output":
			output = tile.id
		if tile.kind == "number":
			number = tile.id
	if was_linked == 0:
		board._change(func() -> void: board.graph.unlink(output, 0))
	var output_at: Vector2i = board.graph.tiles[output].at
	var number_at: Vector2i = board.graph.tiles[number].at
	_board_drag(board, board._tile_rect(board.graph.tiles[number]).get_center(), board._tile_rect(board.graph.tiles[output]).get_center())
	_check(board.graph.tiles[number].at == output_at and board.graph.tiles[output].at == number_at, "Logic: dropped on another tile, they didn't swap")
	# Ctrl + click on the number's right side holds its link: a click on the output links it, and it
	# stays held until another tool (or Esc, or a click on the board) lets go.
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "output":
			output = tile.id
		if tile.kind == "number":
			number = tile.id
	board._change(func() -> void: board.graph.unlink(output, 0))
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "output":
			output = tile.id
		if tile.kind == "number":
			number = tile.id
	var hold := InputEventMouseButton.new()
	hold.button_index = MOUSE_BUTTON_LEFT
	hold.pressed = true
	hold.ctrl_pressed = true
	hold.position = board._out_at(board.graph.tiles[number])
	board._open = 0
	board._board_input(hold)
	hold.pressed = false
	board._board_input(hold)
	_check(board._drag.get("held", false) and board._drag.get("kind", "") == "wire", "Logic: Ctrl + click on a tile's right side didn't hold its link (%s)" % [board._drag])
	board._open = output   # its value's row (a folded tile takes it on its first free node)
	_board_click(board, board._row_rect(board.graph.tiles[output], 0).get_center())
	_check(page._code.text.contains("output(\"Out\", value_number)"), "Logic: a click with a held link didn't link: %s" % page._code.text.c_escape())
	_check(board._drag.get("held", false) and board.graph.tiles.has(board._drag.get("from", 0)) and board.graph.tiles[board._drag.from].kind == "number",
		"Logic: the link wasn't still held from the number after a click (%s)" % [board._drag])
	board.set_tool("select")
	_check(board._drag.is_empty(), "Logic: a held link stayed after the tool changed")
	if was_linked == 0:
		for tile: Dictionary in board.graph.tiles.values():
			if tile.kind == "output":
				output = tile.id
		board._change(func() -> void: board.graph.unlink(output, 0))
	# A loop: made with the Loop command, a tile dragged into its frame goes into the loop, the frame
	# moves with what it holds, its corner makes it larger, deleted it leaves the tile in the program.
	board._blank = {"at": LogicGraph.at_of(Vector2i(30, 2))}
	board._choose("loop")
	var loop := 0
	for tile: Dictionary in board.graph.tiles.values():
		if tile.kind == "loop":
			loop = tile.id
	_check(loop != 0 and page._code.text.contains("while 0 {"), "Logic: the Loop command gave\n%s" % page._code.text)
	if loop != 0:
		var frame: Vector2i = LogicGraph.slot_of(board.graph.tiles[loop].at)
		var inside := board._to_screen(Vector2(LogicGraph.at_of(frame + Vector2i(4, 1))) + Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * 0.5)
		_board_drag(board, board._tile_rect(board.graph.tiles[number]).get_center(), inside)
		for tile: Dictionary in board.graph.tiles.values():
			if tile.kind == "number":
				number = tile.id
			if tile.kind == "loop":
				loop = tile.id
		_check(board.graph.tiles[number].in == loop and page._code.text.contains("while 0 {\n\tlet value_number = 5.6\n}"), "Logic: a tile dragged into a loop gave\n%s" % page._code.text)
		var heading := board._tile_rect(board.graph.tiles[loop]).get_center()
		_board_drag(board, heading, heading + Vector2(0, LogicGraph.STEP.y * 2) * LogicBoard.CELL * board._zoom)
		_check(LogicGraph.slot_of(board.graph.tiles[loop].at) == frame + Vector2i(0, 2) and LogicGraph.slot_of(board.graph.tiles[number].at) == frame + Vector2i(4, 3),
			"Logic: a moved loop is in %s, what it holds in %s" % [LogicGraph.slot_of(board.graph.tiles[loop].at), LogicGraph.slot_of(board.graph.tiles[number].at)])
		var size: Vector2i = board.graph.tiles[loop].size
		var corner := board._corner_at(board.graph.tiles[loop])
		_board_drag(board, corner, corner + Vector2(LogicGraph.STEP.x * 2, 0) * LogicBoard.CELL * board._zoom)
		_check(board.graph.tiles[loop].size == size + Vector2i(2, 0), "Logic: a frame dragged by its corner is %s, not %s" % [board.graph.tiles[loop].size, size + Vector2i(2, 0)])
		board._delete([loop])
		_check(not page._code.text.contains("while") and page._code.text.contains("let value_number = 5.6") and UnpProgram.new().compile(page._code.text, PackedStringArray()),
			"Logic: deleting a loop gave\n%s" % page._code.text)
	# The right button puts New Tile away.
	board.set_tool("new")
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	right.position = empty
	board._board_input(right)
	right.pressed = false
	board._board_input(right)
	_check(board._tool == "select", "Logic: the right button left the tool %s" % board._tool)
	# Code written in the Code tab shows as tiles, and a mistake as a message.
	page._show_tab(2)
	page._code.text = "let a = input(1) * 2\noutput(\"Twice\", a)\n"
	page._show_tab(1)
	_check(board.graph.tiles.values().any(func(t: Dictionary) -> bool: return t.kind == "output" and t.name == "Twice"), "Logic: the code's new output isn't a tile")
	page._show_tab(2)
	page._code.text = "output(\"A\", \n"
	page._show_tab(1)
	_check(board.has_problem() and board.graph.tiles.is_empty(), "Logic: code with a mistake was shown as tiles")
	page._code.text = "output(\"A\", 1)\n"
	page._show_tab(1)
	# The board reaches a few slots past the furthest tile, and the view stops at its edge.
	var edge := board.board_slots()
	_check(edge == LogicBoard.SMALLEST, "Logic: one tile's board is %s slots, not %s" % [edge, LogicBoard.SMALLEST])
	var far: Dictionary = board.graph.tiles.values()[0]
	var was_at: Vector2i = far.at
	far.at = LogicGraph.at_of(Vector2i(30, 12))
	_check(board.board_slots() == Vector2i(30, 12) + LogicGraph.TILE + LogicBoard.MARGIN, "Logic: a tile at slot (30, 12) makes the board %s" % board.board_slots())
	board._offset = Vector2(-1e6, -1e6)
	board._keep_in_view()
	var corner := board._to_screen(Vector2(board.board_slots() * LogicGraph.STEP))
	var stop := (board._canvas.size - Vector2.ONE * LogicBoard.VIEW_PAD).min(Vector2(board.board_slots() * LogicGraph.STEP) * LogicBoard.CELL * board._zoom + Vector2.ONE * LogicBoard.VIEW_PAD)
	_check(corner.x >= stop.x - 1.0 and corner.y >= stop.y - 1.0,
		"Logic: the view went past the board's edge: its corner is at %s (view %s, zoom %s, offset %s)" % [corner, board._canvas.size, board._zoom, board._offset])
	far.at = was_at
	var result := page.result()
	_check(result.has("layout") and (result.layout as Dictionary).has("out:A"), "Logic: closing gave the layout %s" % result.get("layout"))
	# Only to look at: nothing changes.
	page.queue_free()
	var looking := ProcessorPage.new()
	looking.setup(design, chip, true)
	editor.ui.add_child(looking)
	looking._show_tab(1)
	looking._board._use_slot(0)
	_check(looking._board.graph.tiles.size() == 1 and looking._code.text == "output(\"Out\", 1)\n", "Logic: a locked processor's tiles changed")
	looking.queue_free()
	Settings.set_value("editor", "logic_hotbar", hotbar, false)
	design.reset()
	await get_tree().process_frame


func _board_click(board: LogicBoard, at: Vector2, double := false) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = at
	click.pressed = true
	click.double_click = double
	board._board_input(click)
	click.pressed = false
	click.double_click = false
	board._board_input(click)


func _board_drag(board: LogicBoard, from: Vector2, to: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = from
	press.pressed = true
	board._board_input(press)
	for i in 5:
		var motion := InputEventMouseMotion.new()
		motion.position = from.lerp(to, (i + 1) / 5.0)
		motion.relative = (to - from) / 5.0
		board._board_input(motion)
	press.pressed = false
	press.position = to
	board._board_input(press)


## A processor's own inputs, made larger, and placed from the Processors tab.
func _test_processor_tools(editor: VehicleEditor) -> void:
	var design := editor.design
	design.reset()
	var chip := Vector3i(0, 1, 0)
	var knob := Vector3i(3, 1, 0)
	var other := Vector3i(4, 1, 0)
	var block := Vector3i(1, 1, 0)
	var key := VehicleDesign.key_of
	design.edit(func(build: UnpBuild) -> void:
		build.place(chip, PartCatalog.number_of(&"processor"), 0, 0, 0, 0x223344)
		build.place(block, PartCatalog.number_of(&"block"), 0, 0, 0, 0xFFFFFF)
		build.place(knob, PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF)
		build.place(other, PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF))
	design.set_setting(knob, &"name", "Speed")
	design.set_setting(other, &"name", "Turn")
	design.apply_extra(["link", LogicKeys.input(chip, 1), key.call(knob)])
	design.apply_extra(["link", LogicKeys.input(chip, 2), key.call(other)])
	# Its own inputs: moved, one added, linked with a gap; unlinking moves nothing up.
	editor.set_inputs(chip, [["Turn", "Left and right"], ["Speed", ""], ["Brake", ""]], [2, 1, 0])
	_check(design.input_names(chip) == PackedStringArray(["Turn", "Speed", "Brake"]) and design.processor_inputs(chip) == PackedStringArray([key.call(other), key.call(knob), ""]),
		"Processors: own inputs are %s from %s" % [design.input_names(chip), design.processor_inputs(chip)])
	_check(not design.apply_extra(["link", LogicKeys.input(chip, 4), key.call(knob)]) and design.apply_extra(["link", LogicKeys.input(chip, 1), ""]) and
		design.processor_inputs(chip) == PackedStringArray(["", key.call(knob), ""]) and design.linked_inputs(chip) == 1, "Processors: own inputs took a link past them or moved up")
	editor.set_inputs(chip, [], [])
	_check(design.input_names(chip) == PackedStringArray(["Speed"]) and not design.has_own_inputs(chip), "Processors: back to linked names: %s" % design.input_names(chip))
	# Made larger: the block in the way goes, the name, code and links stay.
	design.set_setting(chip, &"code", "output(\"Out\", input(1))")
	_check(editor.resize_processor(chip, &"processor_2x2") and design.id_at(chip) == &"processor_2x2" and design.build.get_part(block).at == chip and
		design.get_setting(chip, &"code") == "output(\"Out\", input(1))" and design.processor_inputs(chip) == PackedStringArray([key.call(knob)]) and
		design.build.get_part(chip).paint[0] == 0x223344, "Processors: made larger, it is %s" % design.build.get_part(chip))
	_check(not editor.resize_processor(chip, &"processor_2x2") or design.id_at(chip) == &"processor_2x2", "Processors: resizing to its own size broke it")
	# Placed from the Processors tab: a preset's name, code and inputs.
	var preset: Dictionary = ProcessorLibrary.presets()[0]
	editor.choose_program(preset)
	_check(editor.part == preset.size and not editor._program.is_empty(), "Processors: choosing a preset chose %s" % editor.part)
	editor._place_parts([{"at": Vector3i(0, 1, 4), "shape": PartCatalog.number_of(preset.size), "turn": 0, "body": 0}])
	_check(design.name_of(Vector3i(0, 1, 4)) == preset.name.substr(0, VehicleDesign.most_name(preset.size)) and design.get_setting(Vector3i(0, 1, 4), &"code") == preset.code and design.own_inputs(Vector3i(0, 1, 4)) == preset.inputs,
		"Processors: a placed preset is %s" % design.settings.get(key.call(Vector3i(0, 1, 4))))
	editor.choose_part(&"block")
	_check(editor._program.is_empty(), "Processors: choosing a part kept the preset")
	# The page: renaming an input renames it in the code; closing after changing code makes inputs its own.
	design.reset()
	design.edit(func(build: UnpBuild) -> void:
		build.place(chip, PartCatalog.number_of(&"processor"), 0, 0, 0, 0xFFFFFF)
		build.place(knob, PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF))
	design.set_setting(knob, &"name", "Speed")
	design.apply_extra(["link", LogicKeys.input(chip, 1), key.call(knob)])
	design.set_setting(chip, &"code", "output(\"Out\", input(\"Speed\"))")
	var page := ProcessorPage.new()
	page.setup(design, chip, false)
	page._code.text += "# changed\n"
	var result := page.result()
	_check(result.inputs == [["Speed", ""]] and result.slots == [1], "Processors: a changed program didn't keep its inputs: %s" % result)
	page._make_own()
	page._rename_input(0, "Throttle")
	_check(page._code.text.contains("input(\"Throttle\")") and page._inputs[0][0] == "Throttle", "Processors: renaming an input left the code: %s" % page._code.text)
	page.free()
	await _test_processor_page(editor, chip, knob)
	design.reset()


## The processor page on the screen: names typed and then moved or saved, its size changed on the
## Overview (with what that deletes), and a saved program loaded into a smaller processor.
func _test_processor_page(editor: VehicleEditor, chip: Vector3i, knob: Vector3i) -> void:
	var design := editor.design
	var block := chip + UnpBuild.get_shape_size(PartCatalog.number_of(&"processor_1x2"), 0) - Vector3i.ONE   # where a 1x2 grows to
	design.edit(func(build: UnpBuild) -> void: build.place(block, PartCatalog.number_of(&"block"), 0, 0, 0, 0xFFFFFF))
	editor.set_inputs(chip, [["A", ""], ["B", ""], ["C", ""]], [1, 0, 0])
	design.set_setting(chip, &"code", "output(\"Out\", input(\"A\") + input(\"B\"))")
	# Clear Links: links between the selection and the rest go, links within it stay.
	_check(design.links.get(LogicKeys.input(chip, 1)) == VehicleDesign.key_of(knob), "Processors: the knob isn't linked to input 1: %s" % design.links)
	editor.selection.low = chip.min(knob)
	editor.selection.high = chip.max(knob) + Vector3i.ONE
	_check(editor._unlink_outside() == 0 and design.links.has(LogicKeys.input(chip, 1)), "Processors: Clear Links took a link within the selection")
	editor.selection.choose(design.build.get_part(chip))
	_check(editor._unlink_outside() == 1 and not design.links.has(LogicKeys.input(chip, 1)), "Processors: Clear Links left the link from outside: %s" % design.links)
	editor.selection.clear()
	editor.open_processor(chip)
	await get_tree().process_frame
	var page: ProcessorPage = null
	for child in editor.ui.find_children("*", "ProcessorPage", true, false):
		page = child
	if page == null:
		_check(false, "Processors: the page didn't open")
		return
	# A name typed (not yet entered) in the first row, then the row moved down: the typed name goes
	# with its own input, not the one that took its place.
	var first: LineEdit = page._input_rows.get_child(0).get_child(1)
	first.grab_focus()
	first.text = "Throttle"
	page._move_input(0, 1)
	await get_tree().process_frame
	_check(page._names() == PackedStringArray(["B", "Throttle", "C"]) and page._code.text.contains("input(\"Throttle\")"),
		"Processors: a name typed then moved became %s" % page._names())
	# Typed, then saved straight away: what is saved has the new name.
	var second: LineEdit = page._input_rows.get_child(2).get_child(1)
	second.grab_focus()
	second.text = "Brake"
	page._take_fields()
	_check(page._inputs_now()[2][0] == "Brake", "Processors: a name still being typed wasn't taken before saving: %s" % [page._inputs_now()])
	# Larger: the block where it grows is counted first; smaller: inputs past its room go.
	_check(editor.processor_resize_cost(chip, &"processor_1x2") == 1, "Processors: growing to 1x2 would delete %d parts, not 1" % editor.processor_resize_cost(chip, &"processor_1x2"))
	page._resize_to(&"processor_1x2")
	_check(design.id_at(chip) == &"processor_1x2" and page._size_buttons[1].button_pressed and page._name.max_length == 8, "Processors: the Overview didn't make it 1x2")
	var many := []
	for i in 20:
		many.append(["In %d" % (i + 1), ""])
	page._inputs = many.duplicate(true)
	page._slots.assign(range(20).map(func(_i: int) -> int: return 0))
	page._resize_to(&"processor")
	_check(design.id_at(chip) == &"processor" and page._inputs.size() == 16 and page._slots.size() == 16, "Processors: made smaller, it kept %d inputs" % page._inputs.size())
	# Loaded: a program of 20 inputs makes a 1x1 a 1x2; one of 1 input keeps a 1x2 as it is.
	page._load_asked({"name": "Wide", "code": "output(\"A\", 1)", "inputs": many, "size": LogicKeys.smallest_for(20)})
	_check(design.id_at(chip) == &"processor_1x2" and page._inputs.size() == 20, "Processors: loading 20 inputs left it %s with %d" % [design.id_at(chip), page._inputs.size()])
	page._load_asked({"name": "Small", "code": "output(\"A\", 1)", "inputs": [["X", ""]], "size": &"processor"})
	_check(design.id_at(chip) == &"processor_1x2" and page._inputs.size() == 1, "Processors: loading a small program shrank it to %s" % design.id_at(chip))
	page._close()
	await get_tree().process_frame
	editor._set_tuned(null)   # (closing the page shows the processor's settings)
	editor.ui.part_panel.close()


func _test_editor_tools(editor: VehicleEditor) -> void:
	var build := editor.design.build
	var up := {"part": Vector3i.ZERO, "free": Vector3i.UP, "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.1, 0.2, 0.1)}
	editor.place_on(up)
	_check(build.get_count() == 2 and not editor.ui._new.disabled, "Vehicle editor: a block wasn't placed")
	await _key(KEY_Z, false, true)
	_check(build.get_count() == 1, "Vehicle editor: Ctrl+Z didn't undo")
	await _key(KEY_Y, false, true)
	_check(build.get_count() == 2, "Vehicle editor: Ctrl+Y didn't redo")
	# Ctrl + a tool's key is not that tool: Ctrl+C copies and Ctrl+X cuts, they don't choose Paint or Delete.
	editor.set_tool(VehicleEditor.Tool.SELECT)
	editor.selection.choose_all(editor.design)
	await _key(KEY_C, false, true)
	_check(editor.tool == VehicleEditor.Tool.SELECT and editor.selection.clipboard.size() == 2, "Vehicle editor: Ctrl+C chose tool %d and copied %d parts" % [editor.tool, editor.selection.clipboard.size()])
	# Ctrl+V: the copy is shown in the selection box, moved and turned there, placed by a click away
	# from it; Esc gives back the selection as it was.
	var chosen := [editor.selection.low, editor.selection.high]
	await _key(KEY_V, false, true)
	_check(editor._pasting and editor.selection.high - editor.selection.low == editor.selection.clip_size, "Vehicle editor: Ctrl+V didn't show the copy in the selection box")
	editor._float_paste(Vector3i(0, 4, 0))
	var size_before := editor.selection.clip_size
	editor.turn_part(1, false)
	_check(editor.selection.high - editor.selection.low == editor.selection.clip_size and editor.selection.clip_size == Vector3i(size_before.z, size_before.y, size_before.x),
		"Vehicle editor: a turned paste's box is %s to %s" % [editor.selection.low, editor.selection.high])
	await _key(KEY_ESCAPE)
	_check(not editor._pasting and [editor.selection.low, editor.selection.high] == chosen and build.get_count() == 2, "Vehicle editor: Esc while pasting left a paste or another selection")
	editor.turn_part(1, true)   # (not pasting: this turns the part to place, not the clipboard)
	editor.selection.turn_clipboard(1, true)
	await _key(KEY_V, false, true)
	editor._float_paste(Vector3i(0, 4, 0))
	editor._end_paste(true)
	_check(build.get_count() == 4 and not editor._pasting and editor.selection.low == Vector3i(0, 4, 0), "Vehicle editor: placing a paste gave %d parts, the selection at %s" % [build.get_count(), editor.selection.low])
	editor.undo()
	_check(build.get_count() == 2, "Vehicle editor: undoing a paste left %d parts" % build.get_count())
	# Pasted over parts: they are deleted first and shown so; the paste takes their place.
	var plan: Dictionary = editor._paste_plan(Vector3i.ZERO)
	_check((plan.gone as Array).size() == 2 and (plan.copies[0] as Array).size() == 2, "Vehicle editor: pasting over the parts would delete %s" % [plan.gone])
	editor._pasting = true
	editor._paste({"free": Vector3i.UP, "side": Vector3i.DOWN, "part": Vector3i.UP})   # (its low corner where the parts were)
	_check(build.get_count() == 2, "Vehicle editor: pasting over two parts left %d" % build.get_count())
	editor.undo()
	_check(build.get_count() == 2 and build.get_part(Vector3i.ZERO).get("body", -1) == 0, "Vehicle editor: undoing a paste over parts didn't bring them back")
	await _key(KEY_ESCAPE)
	await _key(KEY_X, false, true)
	_check(editor.tool == VehicleEditor.Tool.SELECT and build.get_count() == 0, "Vehicle editor: Ctrl+X chose tool %d and left %d parts" % [editor.tool, build.get_count()])
	editor.undo()
	editor.set_tool(VehicleEditor.Tool.PLACE)
	# A tool's key chooses it and puts it away again.
	for entry: Array in [[KEY_X, VehicleEditor.Tool.DELETE], [KEY_X, VehicleEditor.Tool.PLACE], [KEY_C, VehicleEditor.Tool.PAINT],
			[KEY_C, VehicleEditor.Tool.PLACE], [KEY_V, VehicleEditor.Tool.SELECT], [KEY_V, VehicleEditor.Tool.PLACE], [KEY_C, VehicleEditor.Tool.PAINT], [KEY_H, VehicleEditor.Tool.PAINT]]:
		await _key(entry[0])
		_check(editor.tool == entry[1], "Vehicle editor: key %s leaves tool %d" % [OS.get_keycode_string(entry[0]), editor.tool])
	# The colors and the mirror stay open as parts are chosen and placed, until their own key closes them.
	var its_tools := editor.ui.tools
	for choose: Callable in [func() -> void: editor.choose_part(&"wedge"), func() -> void: editor.choose_slot(0), func() -> void: editor.set_tool(VehicleEditor.Tool.DELETE), func() -> void: editor.choose_part(&"block")]:
		choose.call()
		await get_tree().process_frame
		_check(editor.mirror_menu and editor.paint_menu and its_tools._mirror_menu.is_visible_in_tree() and its_tools._pages[VehicleEditor.Tool.PAINT].is_visible_in_tree(), "Vehicle editor: the colors or the mirror closed with tool %d" % editor.tool)
	await get_tree().process_frame
	for menu: Control in [its_tools._menu, its_tools._mirror_menu]:
		var box := menu.get_global_rect()
		_check(box.position.y >= 90.0 and box.end.y <= editor.ui.size.y and not its_tools._menu.get_global_rect().intersects(its_tools._mirror_menu.get_global_rect()), "Vehicle editor: two menus open cover %s of %s" % [box, editor.ui.size])
	(its_tools._scopes["plane"] as Button).pressed.emit()
	_check(editor.tool == VehicleEditor.Tool.PAINT, "Vehicle editor: choosing a way to paint left tool %d" % editor.tool)
	its_tools.scope = "face"
	editor.choose_part(&"block")
	await _key(KEY_C)
	_check(not editor.paint_menu and editor.mirror_menu and editor.tool == VehicleEditor.Tool.PLACE, "Vehicle editor: C didn't close just the colors")
	await _key(KEY_H)
	_check(not editor.mirror_menu, "Vehicle editor: H didn't close the mirror menu")
	# Deleting a box of them, and everything: an empty editor still takes a part.
	editor.design.edit(func(b: UnpBuild) -> void:
		for x in 5:
			for z in 5:
				b.place(Vector3i(x, 2, z), 0, 0, 0, 0, 0xFFFFFF))
	editor.delete_parts(editor.parts_between(build.get_part(Vector3i(1, 2, 1)), build.get_part(Vector3i(3, 2, 2))))
	_check(build.get_count() == 27 - 6, "Vehicle editor: a box of 6 left %d of 27" % build.get_count())
	editor.delete_parts(editor.parts_between(build.get_part(Vector3i.ZERO), build.get_part(Vector3i(4, 2, 4))))
	_check(build.get_count() == 0, "Vehicle editor: %d parts left after deleting all" % build.get_count())
	editor.place_on({"part": Vector3i(3, -1, 2), "free": Vector3i(3, 0, 2), "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.7, 0.0, 0.5), "floor": true})
	_check(build.get_count() == 1 and not build.get_part(Vector3i(3, 0, 2)).is_empty(), "Vehicle editor: nothing could be put in an empty editor")
	# Dragging: a line of blocks, a line of wedges up their slope, pyramids with inverse ones between.
	editor.design.reset()
	var start := {"at": Vector3i.UP, "shape": PartCatalog.number_of(&"block"), "turn": 0, "body": 0}
	var line := EditorDrag.parts(start, Vector3i.UP, Vector3(0.1, 0.2, 0.1), [Vector3(0.9, 1.0, 0.1), Vector3(0, -1, 0)], editor._to_screen, Vector2(500, 0), Vector2.ZERO, false)
	_check(line.size() == 5 and line[-1].at == Vector3i(4, 1, 0), "Vehicle editor: a dragged line is %s" % [line.map(func(p: Dictionary) -> Vector3i: return p.at)])
	var wedge := start.duplicate()
	wedge.shape = PartCatalog.number_of(&"wedge_1x2")
	var screen := func(at: Vector3) -> Vector2: return Vector2(at.z, -at.y) * 100.0
	# Seen from the side (z right, y up), two steps up the slope from the middle of the first wedge.
	var slope := EditorDrag.parts(wedge, Vector3i.UP, Vector3.ZERO, [Vector3.ZERO, Vector3.DOWN], screen, Vector2(100, -70), Vector2(20, -30), false)
	_check(slope.size() == 3 and slope[1].at - slope[0].at == Vector3i(0, 1, 2), "Vehicle editor: wedges dragged up their slope are %s" % [slope.map(func(p: Dictionary) -> Vector3i: return p.at)])
	var pyramid := start.duplicate()
	pyramid.shape = PartCatalog.number_of(&"pyramid")
	var flat := func(at: Vector3) -> Vector2: return Vector2(at.x - at.y, at.z) * 100.0
	var tips := EditorDrag.parts(pyramid, Vector3i.UP, Vector3.ZERO, [Vector3.ZERO, Vector3.DOWN], flat, Vector2(100, 10), Vector2(-20, 10), false)
	var inverse := tips.filter(func(p: Dictionary) -> bool: return p.shape == PartCatalog.number_of(&"inverse_pyramid"))
	_check(tips.size() == 7 and inverse.size() == 3 and inverse[0].at == Vector3i(0, 0, 0), "Vehicle editor: a line of pyramids is %s" % [tips.map(func(p: Dictionary) -> Array: return [p.at, p.shape])])
	# Over a part, a drag goes to the cell under the mouse whatever the view: corner to corner of a box
	# top, wedges up and along their slope, pyramids along the diagonal nearest the way.
	var area := EditorDrag.parts(start, Vector3i.UP, Vector3.ZERO, [Vector3.ZERO, Vector3.DOWN], editor._to_screen, Vector2(500, 0), Vector2.ZERO, false, Vector3i(3, 1, 2))
	_check(area.size() == 12 and area[-1].at == Vector3i(3, 1, 2), "Drag to a part: corner to corner is %s" % [area.map(func(p: Dictionary) -> Vector3i: return p.at)])
	var up_and_along := EditorDrag.parts(wedge, Vector3i.UP, Vector3.ZERO, [Vector3.ZERO, Vector3.DOWN], screen, Vector2(100, -70), Vector2(20, -30), false, Vector3i(2, 3, 5))
	_check(up_and_along.size() == 9 and up_and_along.any(func(p: Dictionary) -> bool: return p.at == Vector3i(2, 3, 4)),
		"Drag to a part: wedges are %s" % [up_and_along.map(func(p: Dictionary) -> Vector3i: return p.at)])
	var diagonal := EditorDrag.parts(pyramid, Vector3i.UP, Vector3.ZERO, [Vector3.ZERO, Vector3.DOWN], flat, Vector2(-500, 0), Vector2(-20, 10), false, Vector3i(3, -2, 0))
	_check(diagonal.filter(func(p: Dictionary) -> bool: return p.shape == pyramid.shape).size() == 4, "Drag to a part: pyramids are %s" % [diagonal.map(func(p: Dictionary) -> Array: return [p.at, p.shape])])
	_check(EditorDrag.parts(start, Vector3i.UP, Vector3.ZERO, [Vector3.ZERO, Vector3.DOWN], editor._to_screen, Vector2(500, 0), Vector2.ZERO, false, start.at).size() == 1,
		"Drag to a part: back on the first cell isn't one part")
	# Mirror: placing, painting and deleting happen on both sides.
	editor.design.reset()
	editor.ui.tools.mirror_at = Vector3i.ONE
	editor.ui.tools.set_mirror([true, false, false])
	var side := {"part": Vector3i.ZERO, "free": Vector3i.RIGHT, "side": Vector3i.RIGHT, "moving": false, "paint": 0, "point": Vector3(0.2, 0.1, 0.1)}
	editor.choose_part(&"block")
	editor.place_on(side)
	_check(build.get_count() == 3 and not build.get_part(Vector3i(-1, 0, 0)).is_empty() and build.get_low().x == -1 and build.get_high().x == 1, "Vehicle editor: the mirror image is missing: %s to %s" % [build.get_low(), build.get_high()])
	editor.ui.tools.scope = "face"
	editor.ui.tools.set_color(0x123456)
	editor.paint_at({"part": Vector3i(1, 0, 0), "paint": 1, "normal": Vector3.RIGHT})
	_check(Array(build.get_part(Vector3i(-1, 0, 0)).paint).has(0x123456) and not Array(build.get_part(Vector3i.ZERO).paint).has(0x123456), "Vehicle editor: painting the mirror image failed")
	editor.ui.tools.set_color(0x654321)
	editor.place_on({"part": Vector3i(1, 0, 0), "free": Vector3i(1, 1, 0), "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.3, 0.2, 0.1)})
	_check(build.get_part(Vector3i(1, 1, 0)).paint[0] == 0x654321, "Vehicle editor: a new part isn't in the paint chosen")
	editor.design.undo()
	editor.ui.tools.scope = "all"
	editor.paint_at({"part": Vector3i.ZERO, "paint": 0})
	_check(build.get_part(Vector3i.ZERO).paint[0] == 0x654321, "Vehicle editor: painting everything failed")
	var one := build.get_part(Vector3i(1, 0, 0))
	editor.delete_parts(editor.parts_between(one, one))
	_check(build.get_count() == 1, "Vehicle editor: deleting the mirror image failed")
	editor.ui.tools.set_mirror([false, false, false])
	# What is built on a servo belongs to it, and servos stand on what they are put on.
	editor.choose_part(&"servo")
	editor.place_on(side)
	editor.choose_part(&"block")
	editor.place_on({"part": Vector3i.RIGHT, "free": Vector3i(2, 0, 0), "side": Vector3i.RIGHT, "moving": true, "paint": 0, "point": Vector3(0.4, 0.1, 0.1)})
	_check(int(build.get_part(Vector3i(2, 0, 0)).body) == int(build.get_part(Vector3i.RIGHT).head) and build.get_bodies().size() == 2 and (build.get_bodies()[1].axis as Vector3).is_equal_approx(Vector3.RIGHT),
		"Vehicle editor: a door on a servo isn't one: %s" % [build.get_bodies()])
	# The hotbar and the inventory.
	var bar: Array = Settings.get_value("editor", "hotbar")
	VehicleEditor.put_in_slot(2, &"hinge_bent")
	await _key(KEY_3)
	_check(editor.part == &"hinge_bent", "Vehicle editor: 3 chose '%s'" % editor.part)
	Settings.set_value("editor", "hotbar", bar)
	await _key(KEY_TAB)
	_check(editor.ui.inventory.visible and editor.ui.inventory.count() == PartCatalog.search_families("").size(), "Vehicle editor: Tab didn't open the parts")
	editor.ui.inventory.search.text = "hinge"
	editor.ui.inventory.search.text_changed.emit("hinge")
	_check(editor.ui.inventory.count() == 2, "Vehicle editor: searching for a hinge shows %d parts" % editor.ui.inventory.count())   # hinges, heavy duty hinges
	editor.ui.inventory.search.text_submitted.emit("hinge")
	_check(not editor.ui.inventory.visible and editor.part == &"hinge", "Vehicle editor: Enter didn't take the part found")
	editor.ui.inventory.search.text = ""
	# A click on the view closes it: the left button does nothing else, the right one turns the view.
	var parts_now := editor.design.build.get_count()
	for button: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		editor.show_inventory(true)
		var press := InputEventMouseButton.new()
		press.button_index = button
		press.pressed = true
		press.position = Vector2(4, get_viewport().get_visible_rect().size.y * 0.5)
		editor._unhandled_input(press)
		_check(not editor.ui.inventory.visible, "Vehicle editor: a click outside the parts (%d) didn't close them" % button)
		_check(editor.view.gesture == ("look" if button == MOUSE_BUTTON_RIGHT else ""), "Vehicle editor: a click outside the parts (%d) turned the view: '%s'" % [button, editor.view.gesture])
		editor.view.end(get_viewport())
	_check(editor.design.build.get_count() == parts_now, "Vehicle editor: a click outside the parts placed one")
	editor.design.reset()
	editor.choose_part(&"block")


## A ray at a cell from all round: the first hit on a face of the part beginning there that isn't
## on a side of its box (a slope), or {}.
static func _slope_hit(build: UnpBuild, cell: Vector3i) -> Dictionary:
	var middle := (Vector3(cell) + Vector3.ONE * 0.5) * VehicleDesign.GRID
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			for z in [-1, 0, 1]:
				var way := Vector3(x, y, z)
				if way == Vector3.ZERO:
					continue
				var hit := build.cast(middle - way.normalized() * 2.0, way)
				var normal: Vector3 = hit.get("normal", Vector3.ZERO)
				if not hit.is_empty() and hit.part == cell and absf(normal.x) < 0.99 and absf(normal.y) < 0.99 and absf(normal.z) < 0.99:
					return hit
	return {}


## A truck in the editor: what its drivetrain adds up to, the panel of each of its machines, their
## settings and ports, and what is said when something is missing.
func _test_drive_parts(editor: VehicleEditor) -> void:
	var design := editor.design
	design.reset()
	design.edit(func(b: UnpBuild) -> void: TestTruck.build_in(b))
	var says := func() -> String: return " | ".join(DriveText.lines(design.build.get_drive(design.settings)))
	var whole: String = says.call()
	_check(whole.contains("6 cylinders") and whole.contains("2 driven, 2 steered") and whole.contains("3 forward gears") and not whole.contains("•"), "Drivetrain: the test truck is “%s”" % whole)
	for at: Vector3i in [TestTruck.ENGINE, TestTruck.GEARBOX, TestTruck.BACK, TestTruck.SEAT, Vector3i(7, 0, 0), Vector3i(3, 2, 17)]:
		var id := PartCatalog.id_of(int(design.build.get_part(at).shape))
		editor.ui.part_panel.show_part(design, design.build.get_part(at).at)
		await get_tree().process_frame
		_check(editor.ui.part_panel.visible and editor.ui.part_panel._drive_note != null and editor.ui.part_panel._drive_note.text.contains("6 cylinders"), "Drivetrain: the panel of the %s doesn't say what it is part of" % id)
		_check(LogicPorts.has_ports(id) == LogicPorts.MACHINES.has(id), "Drivetrain: the ports of the %s" % id)
		if LogicPorts.MACHINES.has(id):
			for port in LogicPorts.of(id, func(_setting: StringName, otherwise: Variant) -> Variant: return otherwise):
				_check(not str(port.name).is_empty() and not str(port.get("tip", "x")).is_empty(), "Drivetrain: a port of the %s has no name or explanation" % id)
	# Settings change what it does, and are said at once.
	var fast := float(design.build.get_drive(design.settings).top_speed)
	design.set_setting(TestTruck.GEARBOX, &"high", 0.5)
	_check(is_equal_approx(float(design.build.get_drive(design.settings).top_speed), fast * 2.0), "Drivetrain: a gearbox of half the ratio isn't twice as fast")
	design.set_setting(Vector3i(7, 0, 0), &"steering", 1.0)
	design.set_setting(Vector3i(-1, 0, 0), &"steering", 1.0)
	_check(int(design.build.get_drive(design.settings).steered) == 0, "Drivetrain: wheels whose steering is off still steer")
	# Saved and read again it is the same.
	var again := UnpBuild.new()
	_check(again.take_bytes(design.build.to_bytes()) and again.get_drive(design.settings).hash() == design.build.get_drive(design.settings).hash(), "Drivetrain: read again it is another one")
	# Without something, that is said.
	for lost: Array in [[TestTruck.SEAT, &"no_seat"], [Vector3i(3, 2, 15), &"no_wheels"]]:
		design.edit(func(b: UnpBuild) -> void: b.remove(lost[0]))
		_check(says.call().contains(DriveText.PROBLEMS[lost[1]]), "Drivetrain: without its part at %s it is “%s”" % [lost[0], says.call()])
		editor.undo()
	await _test_all_wheel_parts(editor)
	design.edit(func(b: UnpBuild) -> void: TestTruck.build_in(b))
	# Wheels and axles keep their middle as they are stretched.
	var wheel := design.build.get_part(Vector3i(7, 0, 0))
	var box := UnpBuild.get_dragged_box(int(wheel.shape), int(wheel.turn), wheel.at, wheel.size, 3, 1)
	_check(Vector3(box[0]) + Vector3(box[1]) * 0.5 == Vector3(wheel.at) + Vector3(wheel.size) * 0.5 and box[1] != wheel.size, "Drivetrain: a stretched wheel went from %s %s to %s" % [wheel.at, wheel.size, box])
	editor.ui.part_panel.close()
	design.reset()


## Crankshafts put end to end are one engine: its panel, its own page, its manifolds, and what goes with it.
func _test_engines(editor: VehicleEditor) -> void:
	var design := editor.design
	var build := design.build
	var small := PartCatalog.number_of(&"crankshaft_small")
	var point_at := func(from: Vector3, way: Vector3) -> Dictionary: return build.cast(from * VehicleDesign.GRID, way)
	design.reset()
	design.edit(func(b: UnpBuild) -> void:
		b.remove(Vector3i.ZERO)
		b.place(Vector3i.ZERO, small, 0, 0, 0, 0xFFFFFF))
	editor.set_tool(VehicleEditor.Tool.PLACE)
	editor.choose_part(&"crankshaft_small")
	_check(build.get_couplings().size() == 2 and editor.stage._turns != null, "Engine: a crankshaft has %d couplings" % build.get_couplings().size())
	for i in 2:
		editor.place_on(point_at.call(Vector3(0.5, 0.5, 20.0), Vector3.FORWARD))
	_check(design.engine_at(Vector3i.ZERO).size() == 3 and build.get_couplings().size() == 2, "Engine: three crankshafts put end to end are an engine of %d" % design.engine_at(Vector3i.ZERO).size())
	# The panel is of the whole engine, whichever part of it is clicked.
	editor.set_tool(VehicleEditor.Tool.TUNE)
	editor._set_tuned(Vector3i(0, 0, 2))
	var panel := editor.ui.part_panel
	_check(panel.visible and panel._title.text == "Crankshaft Without Cylinders" and panel._engine_rows != null, "Engine: the panel of bare crankshafts is called “%s”" % panel._title.text)
	editor.change_setting(editor._tuned, &"power", 60.0)
	_check(design.engine_at(Vector3i.ZERO).all(func(one: Dictionary) -> bool: return design.get_setting(one.key, &"power") == 60.0), "Engine: its power was set for a part of it only")
	editor.change_setting(editor._tuned, &"power", 100.0)
	# Its page: nothing changes on the vehicle before Apply.
	editor.open_engine(Vector3i(0, 0, 1))
	var page := editor._dialog as EnginePage
	if not _check(page != null and page._sections.size() == 3 and not page.is_changed() and page._apply.disabled, "Engine: its page didn't open"):
		return
	page.choose_arrangement(3)
	page.choose_head(3)
	page.choose_cooling(true)
	_check(page._title.text == "V6, 60°" and not page._apply.disabled and not page._warning.visible and int(design.engine_at(Vector3i.ZERO)[0].setup) == 0, "Engine: a V of six is called “%s”" % page._title.text)
	page.ask_close()
	_check(is_instance_valid(page._dialog), "Engine: its page closes with changes without asking")
	_answer(page._dialog, "Apply")
	await get_tree().process_frame
	await get_tree().process_frame
	var figures := build.get_engine_figures(design.engine_at(Vector3i.ZERO), design.settings)
	_check(int(figures.cylinders) == 6 and int(figures.liquid) == 6 and not is_instance_valid(page) and panel._title.text == "V6, 60°", "Engine: applied it has %d cylinders, and the panel says “%s”" % [int(figures.cylinders), panel._title.text])
	# Manifolds go along a whole bank; one more section has the cylinders of the engine.
	editor.set_tool(VehicleEditor.Tool.PLACE)
	for id: StringName in [&"manifold_air", &"manifold_fuel", &"manifold_coolant", &"manifold_exhaust"]:
		editor.choose_part(id)
		for x: float in [-0.7, 1.7]:
			editor.place_on(point_at.call(Vector3(x, 20.0, 0.5), Vector3.DOWN))
	figures = build.get_engine_figures(design.engine_at(Vector3i.ZERO), design.settings)
	_check(Array(figures.served) == [6, 6, 6, 6] and build.get_count() == 3 + 24, "Engine: manifolds on both banks serve %s" % [figures.served])
	editor.choose_part(&"crankshaft_small")
	editor.place_on(point_at.call(Vector3(0.5, 0.5, 20.0), Vector3.FORWARD))
	_check(int(build.get_engine_figures(design.engine_at(Vector3i.ZERO), design.settings).cylinders) == 8, "Engine: one more section has other cylinders")
	# Another arrangement: what it costs is said, and it comes back with Undo.
	var count := build.get_count()
	editor.open_engine(Vector3i.ZERO)
	page = editor._dialog as EnginePage
	page.choose_arrangement(1)
	_check(page._cost.size() == 24 and page._warning.visible and page._warning.text.contains("24 manifolds"), "Engine: the warning is “%s”" % page._warning.text)
	page.set_alone(true)
	page.choose_arrangement(3)
	page.choose_arrangement(1)
	page.set_alone(false)
	_check(page.apply() and build.get_count() == count - 24 and not page.is_changed(), "Engine: made an inline one it has %d parts of %d" % [build.get_count(), count])
	page.ask_close()
	await get_tree().process_frame
	editor.undo()
	_check(build.get_count() == count, "Engine: undone it has %d parts of %d" % [build.get_count(), count])
	# The manifolds of a deleted section go with it.
	editor.delete_parts(editor._with_manifolds([build.get_keyed(Vector3i.ZERO)] as Array[Dictionary]))
	_check(build.get_count() == count - 9, "Engine: a section deleted took %d parts" % (count - build.get_count()))
	# Every arrangement says what it is, and is read back as it was made.
	for entry: Array in EngineText.ARRANGEMENTS:
		var places := EngineText.bits_of(entry[1])
		for ports in EnginePage.Ports.size():
			var layout := {"places": places, "edge": places & 0b010101010101 == 0 and places != 0, "intakes": EnginePage.intakes_for(places, ports as EnginePage.Ports)}
			var back := UnpBuild.read_setup(small, 0, UnpBuild.make_setup(small, 0, layout))
			_check(int(back.places) == places and int(back.intakes) == int(layout.intakes) and int(back.cylinders) == (entry[1] as Array).size(), "Engine: %s comes back as %s" % [entry[0], back])
	# A radial's own number of cylinders.
	design.reset()
	design.edit(func(b: UnpBuild) -> void:
		b.remove(Vector3i.ZERO)
		b.place(Vector3i.ZERO, PartCatalog.number_of(&"radial_small"), 0, 0, 0, 0xFFFFFF))
	var key: Vector3i = build.get_parts_in(build.get_low(), build.get_high())[0].key
	editor.open_engine(key)
	page = editor._dialog as EnginePage
	page.choose_count(9)
	_check(page._title.text == "Radial 9" and page.apply() and int(build.get_engine_figures(design.engine_at(key), design.settings).cylinders) == 9, "Engine: a radial of nine is “%s”" % page._title.text)
	page.ask_close()
	await get_tree().process_frame
	editor.ui.part_panel.close()
	editor.set_tool(VehicleEditor.Tool.PLACE)
	editor.choose_part(&"block")
	design.reset()


## A gearbox's kinds and its own gears, a transfer case, suspension arms, and the room their wheels need.
func _test_all_wheel_parts(editor: VehicleEditor) -> void:
	var design := editor.design
	var panel := editor.ui.part_panel
	design.reset()
	design.edit(func(b: UnpBuild) -> void: TestTruck.build_all_in(b))
	var now := func() -> Dictionary: return design.build.get_drive(design.settings)
	var info: Dictionary = now.call()
	_check((info.problems as Array).is_empty() and int(info.driven) == 4 and int(info.steered) == 2 and (info.arms as Array).size() == 2 and (info.transfers as Array).size() == 1 and int(info.gears) == 5,
		"Drivetrain: the all-wheel truck is “%s”" % " | ".join(DriveText.lines(info)))
	for at: Vector3i in [TestTruck.ALL_TRANSFER, TestTruck.ALL_ARM, Vector3i(3, 2, 2)]:
		var id := design.id_at(at)
		panel.show_part(design, design.build.get_part(at).at)
		_check(panel._drive_note != null and panel._drive_note.text.contains("4 driven"), "Drivetrain: the panel of the %s doesn't say what it is part of" % id)
		_check(LogicPorts.has_ports(id) == LogicPorts.MACHINES.has(id), "Drivetrain: the ports of the %s" % id)
	# The gearbox shows as many gears as it has, and none if it has no steps.
	panel.show_part(design, TestTruck.ALL_GEARBOX)
	_check(panel._shown_gears == 5, "Gearbox: its panel shows %d gears" % panel._shown_gears)
	var most := panel._values[&"gears"][0] as SpinBox
	_check(int(most.value) == 5 and int(most.max_value) == 5, "Gearbox: with room for five gears its panel says %d of %d" % [int(most.value), int(most.max_value)])
	design.set_setting(TestTruck.ALL_GEARBOX, &"gears", 3.0)
	_check(panel.needs_again(design, TestTruck.ALL_GEARBOX) and int(now.call().gears) == 3, "Gearbox: set to three gears it has %d" % int(now.call().gears))
	var fast := float(now.call().top_speed)
	design.set_setting(TestTruck.ALL_GEARBOX, &"gear_3", 2.0)
	_check(absf(float(now.call().top_speed) / fast - 0.5) < 0.02, "Gearbox: a highest gear of its own ratio changed the top speed from %.1f to %.1f" % [fast, float(now.call().top_speed)])
	design.set_setting(TestTruck.ALL_GEARBOX, &"gear_kind", 2.0)
	panel.show_part(design, TestTruck.ALL_GEARBOX)
	_check(bool(now.call().stepless) and panel._shown_gears == 0, "Gearbox: made continuously variable it still has gears")
	design.set_setting(TestTruck.ALL_GEARBOX, &"gear_kind", 0.0)
	# Wheels that aren't powered.
	for at: Vector3i in [Vector3i(7, 0, 0), Vector3i(-1, 0, 0)]:
		design.set_setting(at, &"powered", false)
	_check(int(now.call().driven) == 2, "Drivetrain: with the front wheels' power off, %d are driven" % int(now.call().driven))
	# What each tool says about itself has room between the bar at the top and the bottom.
	for entry: Array in EditorToolPanel.BUTTONS:
		editor.ui.tools.show_tool(entry[0], entry[0] == EditorToolPanel.MIRROR)
		for i in 3:
			await get_tree().process_frame
		var box := (editor.ui.tools._mirror_menu if entry[0] == EditorToolPanel.MIRROR else editor.ui.tools._menu).get_global_rect()
		_check(entry[0] == VehicleEditor.Tool.DELETE or (box.position.y >= 90.0 and box.end.y <= editor.ui.size.y), "Editor: the menu of the %s tool covers %s of %s" % [entry[2], box, editor.ui.size])
	# The room of a wheel: a tuned one shows it, with what is in its way.
	editor.set_tool(VehicleEditor.Tool.TUNE)
	editor._set_tuned(Vector3i(7, 0, 0))
	var room := editor.stage._room.get_child_count()
	design.edit(func(b: UnpBuild) -> void: b.place(Vector3i(8, 5, 2), 0, 0, 0, 0, 0xFFFFFF))
	await get_tree().process_frame
	var marked := func() -> int: return editor.stage._room_parts.filter(func(lines: MeshInstance3D) -> bool: return lines.visible).size()
	_check(room == 10 and marked.call() >= 1 and panel._drive_note.text.contains("marked red"), "Wheel room: %d places shown, %d parts marked, the panel says “%s”" % [room, marked.call(), panel._drive_note.text])
	editor.set_tool(VehicleEditor.Tool.PLACE)
	_check(editor.stage._room.get_child_count() == 0 and marked.call() == 0, "Wheel room: still shown with the tool put away")
	# A suspension arm is put on any side with its spring up.
	editor.choose_part(&"wishbone")
	for side: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
		var basis := UnpBuild.get_turn_basis(editor._turn_for(side))
		_check((basis * Vector3.RIGHT).is_equal_approx(Vector3(side)) and basis.y.is_equal_approx(Vector3.UP), "Suspension arm: put on the side %s it is turned %s" % [side, basis])
	editor.choose_part(&"block")
	design.reset()


## A smaller building area holds a vehicle no larger than itself; the tune tool goes through what has no options;
## an input takes the last link it was given.
func _test_area_and_tuning(editor: VehicleEditor) -> void:
	var design := editor.design
	var build := design.build
	design.reset()
	editor.set_area(Vector3i(40, 30, 60))
	_check(design.area == Vector3i(40, 30, 60) and editor.stage._area_cells == design.area and design.area_low() == Vector3i(-20, 0, -60) and design.area_high() == Vector3i(20, 30, 0), "Building area: it is %s" % design.area)
	editor.choose_part(&"block")
	var aim := func(at: Vector3i) -> Dictionary: return {"part": Vector3i.ZERO, "turn": 0, "free": at, "front": at, "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(at) * VehicleDesign.GRID, "normal": Vector3.UP}
	editor.place_on(aim.call(Vector3i(39, 0, 0)))
	editor.place_on(aim.call(Vector3i(40, 0, 0)))
	editor.place_on(aim.call(Vector3i(-1, 0, 0)))
	editor.place_on(aim.call(Vector3i(0, 29, 0)))
	editor.place_on(aim.call(Vector3i(0, 30, 0)))
	_check(build.get_count() == 3 and design.is_in_area(), "Building area: %d parts, not 3, went into an area of 40 by 30" % build.get_count())
	editor.ui.tools.mirror_at = Vector3i(39, 1, 1)
	editor.ui.tools.set_mirror([false, false, true])
	editor.place_on(aim.call(Vector3i(0, 0, 30)))   # each side alone would fit, both together don't
	_check(build.get_count() == 3, "Building area: mirror images made the vehicle longer than the area")
	editor.ui.tools.set_mirror([false, false, false])
	var place := design.place_in_area(true)
	_check(place + build.get_low() == Vector3i(-20, 0, -1) or place + build.get_low() == Vector3i(-20, 1, -1), "Building area: the vehicle stands at %s" % [place + build.get_low()])
	editor.set_area(Vector3i(25, 25, 25))
	_check(not design.is_in_area() and (design.place_in_area(true) + build.get_low()).y == 0, "Building area: a vehicle too large for it stands at %s" % [design.place_in_area(true) + build.get_low()])
	editor.place_on(aim.call(Vector3i(5, 1, 0)))
	_check(build.get_count() == 4, "Building area: a vehicle too large for it can't be worked on")
	editor.set_area(Vector3i.ONE * VehicleDesign.AREA)
	var other := EditorStations.new()   # each editor keeps its own
	other._stations = [{"place": [1.0, 2.0, 3.0], "body": -1, "node": null}, {"place": [1.0, 2.0, 3.0, 0.5], "body": -1, "node": null}]
	_check(other.size_of(0) == Vector3i.ONE * VehicleDesign.AREA, "Building area: an editor of an older world is %s large" % other.size_of(0))
	other.set_size(1, Vector3i(60, 1, 9999))
	_check(other.size_of(1) == Vector3i(60, VehicleDesign.LEAST_AREA, VehicleDesign.AREA) and other.serialize()[1].size() == 7 and other.sizes().size() == 6, "Building area: set to %s" % other.size_of(1))
	other.free()
	# Through blocks to the servo behind them.
	design.reset()
	design.edit(func(b: UnpBuild) -> void:
		b.place(Vector3i(1, 0, 0), 0, 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(2, 0, 0), PartCatalog.number_of(&"servo"), 0, 0, 0, 0xFFFFFF))
	var from := Vector3(-1.0, 0.1, 0.1)
	_check(build.cast(from, Vector3.RIGHT).part == Vector3i.ZERO and build.cast(from, Vector3.RIGHT, VehicleEditor._tunable_shapes()).get("part") == Vector3i(2, 0, 0), "Tune tool: it doesn't go through blocks")
	for id: StringName in PartCatalog.PARTS:
		_check(VehicleEditor._tunable_shapes().has(PartCatalog.number_of(id)) == (VehicleDesign.PART_SETTINGS.has(id) or id in LogicKeys.NAMED or VehicleEditor.is_manifold(id)), "Tune tool: whether it takes the %s" % id)
	# The new link in place of the old, dragged from an output and from the input.
	design.edit(func(b: UnpBuild) -> void:
		b.place(Vector3i(3, 0, 0), PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(4, 0, 0), PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(5, 0, 0), PartCatalog.number_of(&"processor"), 0, 0, 0, 0xFFFFFF))
	editor.set_tool(VehicleEditor.Tool.LOGIC)
	var logic := editor.ui.logic_view
	editor.view.show_all()
	for i in 3:
		await get_tree().process_frame
	for onto: String in ["2,0,0", "5,0,0/in/1"]:
		design.apply_extra(["link", onto, "3,0,0"])
		logic._from = "4,0,0"
		logic.hovered = {"kind": "in", "key": onto}
		_check(logic._takes_place_of() == onto, "Logic: the link that would be replaced isn't known")
		logic._from = ""
		_drag_link(logic, "4,0,0", onto)
		_check(design.links.get(onto, "") == "4,0,0" and design.links.values().count("3,0,0") == 0, "Logic: a new link onto %s left %s" % [onto, design.links])
		_drag_link(logic, "4,0,0", onto)
		_check(not design.links.has(onto), "Logic: the same link dragged again wasn't taken away")
	# Ctrl held as a dragged link is let go of: it is held, on a ring or beside one.
	_drag_link(logic, "4,0,0", "2,0,0", true)
	_check(design.links.get("2,0,0", "") == "4,0,0" and logic.is_holding(), "Logic: let go with Ctrl the link isn't linked and held")
	logic.cancel()
	logic.step(Vector2.ZERO)
	logic._from = "3,0,0"
	logic.release(Vector2(-500, -500), true)
	_check(logic.is_holding() and logic._from == "3,0,0", "Logic: a link let go beside everything with Ctrl isn't held")
	logic.cancel()
	# A plate opens before the mouse is on it, as one panel with its name.
	logic._pinned = ""
	logic._open.clear()
	logic.step(Vector2(-500, -500))
	var plate: Rect2 = logic._shown["3,0,0"].plate
	var beside := Vector2(plate.get_center().x, plate.position.y - 30.0)
	logic.step(beside)
	var near: String = logic._focus
	_check(not near.is_empty() and not logic._covers(near, beside), "Logic: no plate opens as the mouse comes near")
	if not near.is_empty():
		var opened: Dictionary = logic._shown[near]
		_check((opened.panel as Rect2).encloses(opened.list) and is_equal_approx(opened.panel.position.y + opened.plate.size.y, opened.list.position.y), "Logic: a plate's name and list aren't one panel")
	design.links = {}
	editor.set_tool(VehicleEditor.Tool.PLACE)
	design.reset()


## Drags a link in the logic view from an output's ring to an input's, their lists open.
func _drag_link(logic: EditorLogicView, output: String, input: String, ctrl := false) -> void:
	logic.step(Vector2.ZERO)
	var ring_at := func(key: String, way: String) -> Vector2:
		var plate := LogicKeys.part(key)
		logic._pinned = plate
		logic._focus = ""
		logic._open.clear()
		logic._open[plate] = 1.0
		logic.step(Vector2.ZERO)
		for ring: Dictionary in logic._shown[plate][way]:
			if ring.key == key:
				return ring.at
		return Vector2.ZERO
	logic.press(ring_at.call(output, "outs"))
	_check(logic._from == output, "Logic: the ring of %s wasn't taken" % output)
	logic.release(ring_at.call(input, "ins"), ctrl)


## Building on both sides at once: every part that moves or takes links is placed with its image, linked on
## both sides, painted, tuned and deleted; and what is there already on one side only.
func _test_mirror(editor: VehicleEditor) -> void:
	var design := editor.design
	var build := design.build
	var all_parts := func() -> Array: return build.get_parts_in(build.get_low(), build.get_high()) if build.get_count() > 0 else []
	var tools := editor.ui.tools
	tools.mirror_at = Vector3i.ONE
	tools.set_mirror([true, false, false])
	var plain := func(_setting: StringName, otherwise: Variant) -> Variant: return otherwise
	for id: StringName in PartCatalog.PARTS:
		if not (LogicPorts.has_ports(id) or VehicleDesign.PART_SETTINGS.has(id) or UnpBuild.is_joint(PartCatalog.number_of(id))):
			continue
		design.reset()
		design.edit(func(b: UnpBuild) -> void:
			for x in range(-14, 15):
				if x != 0:
					b.place(Vector3i(x, 0, 0), 0, 0, 0, 0, 0xFFFFFF)
			b.place(Vector3i(0, 0, -9), PartCatalog.number_of(&"processor_2x2"), 0, 0, 0, 0xFFFFFF)
			b.place(Vector3i(0, 1, 0), PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF))
		var before := build.get_count()
		editor.choose_part(id)
		var x := 8 if UnpBuild.get_shape_size(PartCatalog.number_of(id), 0).x <= 12 else 13   # clear of its image
		editor.place_on({"part": Vector3i(x, 0, 0), "turn": 0, "free": Vector3i(x, 1, 0), "front": Vector3i(x, 1, 0), "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.2 * x + 0.1, 0.2, 0.1), "normal": Vector3.UP})
		var made: Array = all_parts.call().filter(func(p: Dictionary) -> bool: return PartCatalog.id_of(p.shape) == id and p.at.y > 0 and p.at.x != 0)
		if not _check(build.get_count() == before + 2 and made.size() == 2, "Mirror: placing the %s made %d parts" % [id, build.get_count() - before]):
			continue
		var right: Dictionary = made[0] if made[0].at.x > 0 else made[1]
		var left: Dictionary = made[1] if made[0].at.x > 0 else made[0]
		_check(left.at == Vector3i(1 - right.at.x - right.size.x, right.at.y, right.at.z) and left.key != right.key, "Mirror: the %s at %s has its image at %s" % [id, right.at, left.at])
		_check(design.id_at(right.key) == id and design.id_at(left.key) == id, "Mirror: the %s is known as %s and %s" % [id, design.id_at(right.key), design.id_at(left.key)])
		# Only the one tuned changes.
		var entries: Array = VehicleDesign.PART_SETTINGS.get(id, [])
		if not entries.is_empty():
			var entry: Array = entries[0]
			var to: Variant = not entry[2] if entry.size() == 3 else entry[3] if entry[2] != entry[3] else entry[4]
			editor.change_setting(right.key, entry[0], to)
			_check(design.get_setting(right.key, entry[0]) == to and design.get_setting(left.key, entry[0]) == entry[2], "Mirror: tuning one %s changed the other" % id)
		# Both sides are linked, and stay so on their way into the world.
		if LogicPorts.has_ports(id) and not LogicKeys.is_processor(id):
			var linked := 0
			design.settings = {}
			for one: Dictionary in [right, left]:
				for port: Dictionary in LogicPorts.of(id, plain):
					if port.way == "in" and design.apply_extra(["link", LogicKeys.key_of(one.key) + port.key, "0,1,0"]):
						linked += 1
			var inputs := LogicPorts.of(id, plain).filter(func(port: Dictionary) -> bool: return port.way == "in").size()
			_check(linked == inputs * 2 and (design.extras().links as Dictionary).size() == linked, "Mirror: of the %d inputs of two %s %d could be linked, %d are left" % [inputs * 2, id, linked, design.links.size()])
			if UnpBuild.is_joint(right.shape):
				var keys: Array = range(1, 3).map(func(i: int) -> Vector3i: return build.bake().get_body(i).joint_key)
				_check(keys.has(right.key) and keys.has(left.key), "Mirror: in the world two %s go by %s" % [id, keys])
		if UnpBuild.is_joint(right.shape):   # each turns as the other does in a mirror
			var bodies: Array = build.get_bodies().filter(func(body: Dictionary) -> bool: return body.kind != &"main")
			var a: Vector3 = bodies[0].axis
			var b: Vector3 = bodies[1].axis
			var image := Vector3(-b.x, b.y, b.z) if bodies[0].kind == &"carriage" else Vector3(b.x, -b.y, -b.z)
			_check(bodies.size() == 2 and a.is_equal_approx(image) and int(right.body) == 0 and int(left.body) == 0, "Mirror: two %s turn round %s and %s" % [id, a, b])
			# What is put on one goes on both, each on its own.
			editor.choose_part(&"block")
			var top: Vector3i = right.at + Vector3i(right.size.x / 2, right.size.y, right.size.z / 2)
			editor.place_on({"part": right.at, "turn": right.turn, "free": top, "front": top, "side": Vector3i.UP, "moving": true, "paint": 0, "point": (Vector3(top) + Vector3(0.5, 0, 0.5)) * VehicleDesign.GRID, "normal": Vector3.UP})
			_check(int(build.get_part(top).get("body", -1)) == int(right.head) and int(build.get_part(Vector3i(-top.x, top.y, top.z)).get("body", -1)) == int(left.head), "Mirror: blocks on two %s aren't each on its own" % id)
			editor.undo()
		var now := build.get_part(left.at, left.turn)
		editor.delete_parts(editor.parts_between(now, now))
		_check(build.get_count() == before, "Mirror: deleting the image of the %s left %d parts" % [id, build.get_count() - before])
	# A block on one side, a large servo on the other: painted, deleted and in each other's way.
	design.reset()
	var servo := PartCatalog.number_of(&"servo_3x3")
	design.edit(func(b: UnpBuild) -> void:
		b.place(Vector3i(6, 0, 1), 0, 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(-7, 0, 0), servo, 0, 0, 0, 0xFFFFFF))
	tools.scope = "face"
	tools.set_color(0x112233)
	editor.paint_at({"part": Vector3i(6, 0, 1), "turn": 0, "paint": 3, "normal": Vector3.UP, "moving": false})
	_check(Array(build.get_part(Vector3i(6, 0, 1)).paint).count(0x112233) == 1 and Array(build.get_part(Vector3i(-7, 0, 0)).paint).count(0x112233) == 1, "Mirror: the top of a block and of a servo weren't painted at once: %s, %s" % [build.get_part(Vector3i(6, 0, 1)).paint, build.get_part(Vector3i(-7, 0, 0)).paint])
	var small := build.get_part(Vector3i(6, 0, 1))
	_check(editor.parts_between(small, small, true).size() == 1, "Mirror: the material tool takes a larger part on the other side")
	editor.choose_part(&"servo_3x3")
	var count := build.get_count()
	var aim := {"part": Vector3i.ZERO, "turn": 0, "free": Vector3i(3, 0, 0), "front": Vector3i(3, 0, 0), "side": Vector3i.RIGHT, "moving": false, "paint": 0, "point": Vector3(0.6, 0.1, 0.1), "normal": Vector3.RIGHT}
	design.edit(func(b: UnpBuild) -> void: b.place(Vector3i(-3, 1, 1), 0, 0, 0, 0, 0xFFFFFF))
	editor.place_on(aim)
	_check(build.get_count() == count + 1, "Mirror: a servo went in with its other side blocked")
	editor.undo()
	editor.place_on(aim)
	_check(build.get_count() == count + 2, "Mirror: a servo with room on both sides didn't go in: %d parts of %d" % [build.get_count(), count + 2])
	editor.undo()
	editor.delete_parts(editor.parts_between(small, small))
	_check(build.get_count() == count - 2, "Mirror: deleting a block left the servo on the other side")
	# Pasted, each copy has its options and links.
	tools.set_mirror([false, false, false])
	design.reset()
	design.edit(func(b: UnpBuild) -> void:
		b.place(Vector3i(6, 0, 0), PartCatalog.number_of(&"processor"), 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(7, 0, 0), PartCatalog.number_of(&"knob"), 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(8, 0, 0), PartCatalog.number_of(&"servo"), 0, 0, 0, 0xFFFFFF))
	design.set_setting(Vector3i(6, 0, 0), &"code", "output(\"Turn\", input(1))")
	design.set_setting(Vector3i(7, 0, 0), &"max", 45.0)
	design.apply_extra(["link", "6,0,0/in/1", "7,0,0"])
	design.apply_extra(["link", "8,0,0", "6,0,0/out/Turn"])
	editor.selection.low = Vector3i(6, 0, 0)
	editor.selection.high = Vector3i(9, 1, 1)
	_check(editor.selection.copy(design), "Mirror: nothing was copied")
	tools.set_mirror([true, false, false])
	editor._paste_into(Vector3i(6, 3, 0))
	_check(design.links.size() == 6 and design.extras().links.size() == 6, "Mirror: a paste and its image have %d links in all, not 6: %s" % [design.links.size(), design.links])
	_check(design.get_setting(Vector3i(-7, 3, 0), &"max") == 45.0 and design.links.get("-8,3,0", "") == "-6,3,0/out/Turn", "Mirror: the image of a paste has other options or links: %s" % design.links)
	# A mistake in a processor's code doesn't cost it its links.
	design.set_setting(Vector3i(6, 0, 0), &"code", "output(\"Turn\", input(1)")
	_check(design.extras().links.size() == 6, "Logic: a mistake in a processor's code took its links")
	tools.set_mirror([false, false, false])
	# Older vehicles kept the seat's links by the corner of its box; and parts there no longer are.
	design.reset()
	design.edit(func(b: UnpBuild) -> void: TestTruck.build_in(b))
	var corner := LogicKeys.key_of(TestTruck.SEAT) + "/out/Speed"
	var seat: Vector3i = build.get_part(TestTruck.SEAT).key
	var own := VehicleDesign.own_keys(build, {}, {"1,1,1": corner})
	_check(seat != TestTruck.SEAT and own[1]["1,1,1"] == LogicKeys.output(seat, "Speed"), "Logic: a link kept by the corner of the seat became %s" % own[1])
	design.reset()


func _test_shared_and_stretched(editor: VehicleEditor) -> void:
	var build := editor.design.build
	var wedge := PartCatalog.number_of(&"wedge")
	var cell := Vector3i(0, 1, 0)
	var starting_here := func() -> Array:
		return build.get_parts_in(cell, cell).filter(func(p: Dictionary) -> bool: return p.at == cell)
	# Two wedges in one cell: aimed at the slope of one, the place tool puts the other in the room it leaves.
	editor.design.reset()
	editor.design.edit(func(b: UnpBuild) -> void: b.place(cell, wedge, 0, 0, 0, 0xFFFFFF))
	var slope := _slope_hit(build, cell)
	_check(not slope.is_empty() and int(slope.turn) == 0, "Shared cells: no ray found the slope of a wedge")
	editor.choose_part(&"wedge")
	editor.place_on(slope)
	var pair: Array = starting_here.call()
	_check(pair.size() == 2 and build.get_count() == 3, "Shared cells: a wedge on the slope of another went to %s" % [build.get_parts_in(build.get_low(), build.get_high()).map(func(p: Dictionary) -> Array: return [p.at, p.turn])])
	if pair.size() == 2:
		var other: Dictionary = pair[0] if int(pair[0].turn) != 0 else pair[1]
		var hit := _slope_hit(build, cell)
		_check(hit.is_empty(), "Shared cells: the slopes of two wedges that make a block can still be hit")
		# Each is its own part: deleted, copied and pasted, painted apart.
		editor.delete_parts(editor.parts_between(other, other))
		_check(starting_here.call().size() == 1 and not build.get_part(cell, 0).is_empty(), "Shared cells: deleting one wedge of two took %d" % (2 - starting_here.call().size()))
		editor.undo()
		editor.selection.low = cell
		editor.selection.high = cell + Vector3i.ONE
		_check(editor.selection.copy(editor.design) and editor.selection.clipboard.size() == 2, "Shared cells: copying the cell took %d parts" % editor.selection.clipboard.size())
		editor._paste({"free": Vector3i(3, 1, 0), "side": Vector3i.UP, "part": Vector3i(3, 0, 0)})
		var pasted := build.get_parts_in(Vector3i(3, 1, 0), Vector3i(3, 1, 0))
		_check(pasted.size() == 2 and pasted.all(func(p: Dictionary) -> bool: return p.at == Vector3i(3, 1, 0)), "Shared cells: pasting the two gave %d parts" % pasted.size())
		editor.ui.tools.set_color(0x224466)
		editor.ui.tools.scope = "face"
		editor.paint_at({"part": cell, "turn": other.turn, "paint": 0})
		_check(build.get_part(cell, int(other.turn)).paint[0] == 0x224466 and build.get_part(cell, 0).paint[0] != 0x224466, "Shared cells: painting one wedge painted the other")
	# The stretch tool: a wedge chosen, the rest see-through; its sides dragged out and in.
	editor.design.reset()
	editor.design.edit(func(b: UnpBuild) -> void: b.place(cell, wedge, 0, 0, 0, 0xFFFFFF))
	await _key(KEY_Z)
	_check(editor.tool == VehicleEditor.Tool.STRETCH, "Stretch tool: its key (Z) chose tool %d" % editor.tool)
	await _key(KEY_Z, false, true)
	await _key(KEY_Z, true, true)
	_check(editor.tool == VehicleEditor.Tool.STRETCH, "Stretch tool: Ctrl+Z or Ctrl+Shift+Z changed the tool to %d" % editor.tool)
	editor._choose_stretched(build.get_part(cell, 0))
	_check(editor.stage._seeing_through, "Stretch tool: the rest of the vehicle isn't see-through")
	var side_hit := build.cast((Vector3(cell) + Vector3(3, 0.5, 0.5)) * VehicleDesign.GRID, Vector3.LEFT)
	var side := editor._stretch_side(side_hit)
	editor._stretch_to(cell, Vector3i(1, 1, 3))
	var stretched := build.get_part(cell, 0)
	_check(stretched.size == Vector3i(1, 1, 3) and bool(stretched.stretched), "Stretch tool: the wedge is %s" % [stretched.get("size")])
	editor.undo()
	_check(not bool(build.get_part(cell, 0).stretched), "Stretch tool: undo didn't make it as it was")
	editor.redo()
	_check(build.get_part(cell, 0).size == Vector3i(1, 1, 3), "Stretch tool: redo didn't stretch it again")
	# Ctrl + click takes it stretched: placed so, turned however it is turned.
	editor._aim = {"part": cell, "turn": 0, "free": cell + Vector3i.UP, "side": Vector3i.UP, "point": (Vector3(cell) + Vector3(0.5, 1, 0.5)) * VehicleDesign.GRID, "moving": false}
	editor.pick_part()
	_check(editor._stretch == Vector3i(1, 1, 3), "Ctrl + click: took the stretch %s" % editor._stretch)
	var taken := editor.target_for({"part": cell, "turn": 0, "free": Vector3i(4, 1, 0), "side": Vector3i.UP, "point": Vector3(4.5, 1, 0.5) * VehicleDesign.GRID, "moving": false})
	_check(VehicleDesign.box_of(taken) == Vector3i(1, 1, 3), "Ctrl + click: would place a box of %s" % VehicleDesign.box_of(taken))
	editor.turn_part(1, false)
	taken = editor.target_for({"part": cell, "turn": 0, "free": Vector3i(4, 1, 0), "side": Vector3i.UP, "point": Vector3(4.5, 1, 0.5) * VehicleDesign.GRID, "moving": false})
	_check(VehicleDesign.box_of(taken) == Vector3i(3, 1, 1), "Ctrl + click: turned, would place a box of %s" % VehicleDesign.box_of(taken))
	editor._place_parts([taken])
	var placed := build.get_part(taken.at, int(taken.turn))
	_check(not placed.is_empty() and placed.size == Vector3i(3, 1, 1), "Ctrl + click: placed %s" % [placed.get("size")])
	editor.undo()
	editor.choose_part(&"wedge")
	_check(editor._stretch == Vector3i.ZERO, "Choosing the part again kept the stretch")
	editor.set_tool(VehicleEditor.Tool.STRETCH)
	editor._choose_stretched(build.get_part(cell, 0))
	# It stops at other parts, and goes the low way too (where it begins moves).
	editor.design.edit(func(b: UnpBuild) -> void: b.place(Vector3i(0, 1, 4), 0, 0, 0, 0, 0xFFFFFF))
	editor._check_stretched()
	_check(not editor._stretch_problem(cell, Vector3i(1, 1, 5)).is_empty(), "Stretch tool: a wedge could be stretched into a block")
	editor._stretch_to(cell, Vector3i(1, 1, 5))
	_check(build.get_part(cell, 0).size == Vector3i(1, 1, 3), "Stretch tool: stretched into a block anyway")
	editor._stretch_to(Vector3i(0, 1, -2), Vector3i(1, 1, 5))
	_check(build.get_part(Vector3i(0, 1, -2), 0).size == Vector3i(1, 1, 5), "Stretch tool: the low side didn't move")
	_check(side == 1, "Stretch tool: a ray at the +x side of the wedge found side %d to drag" % side)
	# What it is made of comes along: saved and read, copied and turned, spawned.
	var copy := UnpBuild.new()
	_check(copy.take_bytes(build.to_bytes()) and copy.get_part(Vector3i(0, 1, -2), 0).size == Vector3i(1, 1, 5), "Stretch tool: a saved stretched wedge came back otherwise")
	editor.selection.low = Vector3i(0, 1, -2)
	editor.selection.high = Vector3i(1, 2, 3)
	editor.selection.copy(editor.design)
	editor.selection.turn_clipboard(1, false)
	_check(editor.selection.clipboard.size() == 1 and editor.selection.clipboard[0].size == Vector3i(5, 1, 1) and editor.selection.clip_size == Vector3i(5, 1, 1),
		"Stretch tool: a stretched wedge turned in the clipboard is %s" % [editor.selection.clipboard.map(func(p: Dictionary) -> Vector3i: return p.size)])
	var plan: Dictionary = editor._paste_plan(Vector3i(3, 1, 0))
	_check((plan.copies[0] as Array).size() == 1 and (plan.gone as Array).is_empty(), "Stretch tool: pasting the turned wedge: %s" % [plan])
	var baked := build.bake()
	_check(int(baked.get_body(0).solids) >= 2, "Stretch tool: a vehicle with a stretched wedge has %d collision shapes" % int(baked.get_body(0).solids))
	# What can't be stretched isn't chosen.
	_check(not bool(UnpBuild.get_shape_info(PartCatalog.number_of(&"servo")).stretchy) and not bool(UnpBuild.get_shape_info(PartCatalog.number_of(&"processor")).stretchy)
		and bool(UnpBuild.get_shape_info(PartCatalog.number_of(&"pipe_small")).stretchy), "Stretch tool: what can be stretched is wrong")
	# With the mirror on, its image is stretched too.
	editor.design.reset()
	editor.ui.tools.mirror_at = Vector3i.ONE
	editor.ui.tools.set_mirror([true, false, false])
	editor.design.edit(func(b: UnpBuild) -> void:
		b.place(Vector3i(2, 0, 0), 0, 0, 0, 0, 0xFFFFFF)
		b.place(Vector3i(-2, 0, 0), 0, 0, 0, 0, 0xFFFFFF))
	editor._choose_stretched(build.get_part(Vector3i(2, 0, 0)))
	editor._stretch_to(Vector3i(2, 0, 0), Vector3i(3, 1, 1))
	_check(build.get_part(Vector3i(2, 0, 0)).size == Vector3i(3, 1, 1) and build.get_part(Vector3i(-4, 0, 0)).size == Vector3i(3, 1, 1),
		"Stretch tool: the mirror image wasn't stretched: %s" % [build.get_parts_in(build.get_low(), build.get_high()).map(func(p: Dictionary) -> Array: return [p.at, p.size])])
	editor.ui.tools.set_mirror([false, false, false])
	await _key(KEY_ESCAPE)
	_check(editor._stretching.is_empty() and not editor.stage._seeing_through, "Stretch tool: Esc didn't let the part go")
	# The arrow keys go through the sizes of the part in its hotbar slot, round from the end.
	VehicleEditor.put_in_slot(1, &"wedge")
	editor.ui.show_settings()
	editor.choose_slot(1)
	await _key(KEY_RIGHT)
	_check(editor.part == &"wedge_1x2" and editor.ui.slot_part(1) == &"wedge_1x2", "Sizes: Right gave %s in slot %s" % [editor.part, editor.ui.slot_part(1)])
	await _key(KEY_LEFT)
	await _key(KEY_LEFT)
	_check(editor.part == &"wedge_1x8", "Sizes: Left from the first didn't go round to the last: %s" % editor.part)
	editor.choose_part(&"block")
	# The volume tool: a hollow box of blocks is one closed space, made solid and then a room again.
	editor.design.reset()
	editor.design.edit(func(b: UnpBuild) -> void:
		for x in range(-2, 3):
			for y in range(0, 5):
				for z in range(-2, 3):
					if absi(x) == 2 or y == 0 or y == 4 or absi(z) == 2:
						b.place(Vector3i(x, y, z), 0, 0, 0, 0, 0xFFFFFF))
	await _key(KEY_Y)
	_check(editor.tool == VehicleEditor.Tool.VOLUMES, "Volume tool: its key (Y) chose tool %d" % editor.tool)
	_check(editor.stage._seeing_through and editor.stage._volumes.get_child_count() == 2, "Volume tool: the box isn't see-through with its space shown")
	var edges: MeshInstance3D = editor.stage._volumes.get_child(1)   # a cube's twelve, in black
	_check(edges.mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_LINES and edges.mesh.surface_get_array_len(0) == 24, "Volume tool: the edges of the space aren't drawn")
	var spaces := build.get_volumes()
	_check(spaces.size() == 1 and int(spaces[0].cells) == 27, "Volume tool: the box has %s" % [spaces])
	var ray := editor._ray(editor._to_screen(Vector3(0.1, 0.5, 0.1)))
	_check(build.get_volume_along(ray[0], ray[1]) == 0, "Volume tool: a ray from the camera through the box didn't find its space")
	editor._volume_under = 0
	editor._on_press(InputEventKey.new())
	_check(editor.ui.part_panel.visible and editor._volume_chosen == Vector3i(spaces[0].first), "Volume tool: clicking the space didn't show it on the left")
	_check(editor.design.volume_kinds() == PackedInt32Array([0]), "Volume tool: a space isn't a room until it is made another kind")
	editor.set_volume_kind_of(Vector3i(spaces[0].first), 1)
	_check(editor.design.volume_kinds() == PackedInt32Array([1]), "Volume tool: the space is %s, not solid" % [editor.design.volume_kinds()])
	editor._show_volumes()
	_check(editor.ui.part_panel.visible, "Volume tool: the space's panel closed when it was made solid")
	var fills := VehicleDesign.fills_of(editor.design.extras().settings)
	_check(fills.size() == 1, "Volume tool: the kind wasn't kept in the settings: %s" % [editor.design.settings])
	var room_bake := build.bake()
	var solid_bake := build.bake(fills)
	_check(int(solid_bake.get_body(0).solids) < int(room_bake.get_body(0).solids) and solid_bake.get_filled() == 1,
		"Volume tool: filling the space left %d collision boxes (as a room %d)" % [int(solid_bake.get_body(0).solids), int(room_bake.get_body(0).solids)])
	editor.design.edit(func(b: UnpBuild) -> void: b.remove(Vector3i(2, 2, 0), 0))
	editor.design.prune_extras()
	_check(editor.design.settings.is_empty(), "Volume tool: the mark of a space that was opened stayed: %s" % [editor.design.settings])
	editor.set_tool(VehicleEditor.Tool.PLACE)
	_check(editor.stage._volumes.get_child_count() == 0, "Volume tool: its spaces stayed shown after it was put away")
	editor.set_tool(VehicleEditor.Tool.PLACE)
	editor.selection.clear()
	editor.selection.clipboard.clear()
	editor.design.reset()
	# The material tool: a row of blocks, the last made of steel, is heavier at that end.
	editor.design.edit(func(b: UnpBuild) -> void:
		for x in 4:
			b.place(Vector3i(x, 0, 0), 0, 0, 0, 0, 0xFFFFFF))
	await _key(KEY_PERIOD)
	_check(editor.tool == VehicleEditor.Tool.MATERIAL, "Material tool: its key (Period) chose tool %d" % editor.tool)
	var light: Dictionary = editor.design.build.get_mass()
	_check(is_equal_approx(float(light.mass), 4 * PartCatalog.BLOCK_MASS), "Material tool: four light alloy blocks weigh %s" % light.mass)
	editor.ui.tools.set_made_of(3)
	editor.set_materials([editor.design.build.get_part(Vector3i(3, 0, 0))], editor.ui.tools.made_of)
	_check(int(editor.design.build.get_part(Vector3i(3, 0, 0)).material) == 3, "Material tool: the block isn't steel")
	var heavy: Dictionary = editor.design.build.get_mass()
	_check(float(heavy.mass) > float(light.mass) * 5 and (heavy.centre as Vector3).x > (light.centre as Vector3).x + 0.2,
		"Material tool: with a steel block the mass is %s at %s" % [heavy.mass, heavy.centre])
	_check(is_equal_approx(float(editor.design.build.bake().get_body(0).mass), float(heavy.mass)), "Material tool: the world weighs the vehicle otherwise")
	editor._show_materials()
	_check(editor.stage._materials.get_child_count() == 3, "Material tool: the steel block and the middle of the weight aren't shown (%d)" % editor.stage._materials.get_child_count())
	editor.selection.low = Vector3i(3, 0, 0)   # copied and pasted, it is still steel
	editor.selection.high = Vector3i(4, 1, 1)
	editor.selection.copy(editor.design)
	_check(int(editor.selection.clipboard[0].get("material", 0)) == 3, "Material tool: the clipboard lost the material")
	editor.design.undo()
	_check(int(editor.design.build.get_part(Vector3i(3, 0, 0)).material) == 0, "Material tool: undo left the block steel")
	editor.choose_part(&"block")
	editor.place_on({"part": Vector3i(0, 0, 0), "free": Vector3i(0, 1, 0), "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.1, 0.2, 0.1)})
	_check(int(editor.design.build.get_part(Vector3i(0, 1, 0)).get("material", -1)) == 3, "Material tool: a new part isn't of the chosen material")
	editor.ui.tools.set_made_of(0)
	editor.set_tool(VehicleEditor.Tool.PLACE)
	_check(editor.stage._materials.get_child_count() == 0, "Material tool: its colors stayed after it was put away")
	editor.selection.clear()
	editor.selection.clipboard.clear()
	editor.design.reset()
	editor.choose_part(&"block")


func _test_editor_files(editor: VehicleEditor) -> void:
	var up := {"part": Vector3i.ZERO, "free": Vector3i.UP, "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.1, 0.2, 0.1)}
	# Saving one without a name opens the Save As screen: a name that is taken isn't saved as new.
	editor.place_on(up)
	editor.save()
	await get_tree().process_frame
	var saving := editor._dialog as VehiclePicker
	_check(saving != null and saving.saving and saving.count() == 1, "Vehicle editor: saving a new vehicle didn't show the saved ones")
	saving._new_name.text = "Test Car"
	saving._show_naming()
	_check(saving._save_new.disabled, "Vehicle editor: Save as New took a name that is in use")
	saving._new_name.text = "Tower"
	saving._show_naming()
	saving._new_name.text_submitted.emit("Tower")
	await get_tree().process_frame
	_check(not editor._is_busy() and not editor.design.unsaved and VehicleLibrary.list().size() == 2 and editor.design.name == "Tower", "Vehicle editor: saving with a name failed")
	# Save As, Overwrite on another: asked first, then saved over it under its name.
	editor.save_as()
	await get_tree().process_frame
	saving = editor._dialog as VehiclePicker
	saving._search.text = "car"
	saving.refresh()
	_check(saving.count() == 1, "Vehicle editor: searching for car found %d" % saving.count())
	var tower_file := editor.design.file
	for button: UiButton in saving.find_children("*", "UiButton", true, false):
		if button.text == "Overwrite":
			button.activated.emit()
	_answer(saving._dialog, "Overwrite")
	await get_tree().process_frame
	_check(editor.design.name == "Test Car" and editor.design.file == VehicleLibrary.find("Test Car") and VehicleLibrary.read_meta(VehicleLibrary.path_of(editor.design.file)).parts == 2,
		"Vehicle editor: overwriting another saved vehicle gave %s" % editor.design.name)
	_check(VehicleLibrary.list_backups(editor.design.file).size() >= 1, "Vehicle editor: what was overwritten wasn't kept as a backup")
	# Back to Tower: with its name and no file it is saved over the one of that name, without asking.
	VehicleLibrary.load_into(editor.design, tower_file)
	editor.design.file = ""
	editor.save()
	_check(not editor._is_busy() and editor.design.file == tower_file and VehicleLibrary.list().size() == 2, "Vehicle editor: Save didn't go to the vehicle of the same name")
	# Its file changes only when it is saved, and keeps how it was before.
	editor.place_on({"part": Vector3i.UP, "free": Vector3i(0, 2, 0), "side": Vector3i.UP, "moving": false, "paint": 0, "point": Vector3(0.1, 0.4, 0.1)})
	await get_tree().process_frame
	_check(editor.design.unsaved and VehicleLibrary.read_meta(VehicleLibrary.path_of(editor.design.file)).parts == 2, "Vehicle editor: it saved itself")
	editor.save()
	_check(not editor.design.unsaved and VehicleLibrary.read_meta(VehicleLibrary.path_of(editor.design.file)).parts == 3
		and VehicleLibrary.list_backups(editor.design.file).size() == 1, "Vehicle editor: saving didn't keep a backup")
	editor.ask_load()
	await get_tree().process_frame
	var picker := editor._dialog as VehiclePicker
	_check(picker.count() == 2, "Vehicle editor: %d vehicles listed, not 2" % picker.count())
	picker.show_backups(editor.design.file)
	_check(picker.count() == 1, "Vehicle editor: %d backups listed, not 1" % picker.count())
	picker._leave_backups()
	picker.choose(VehicleLibrary.find("Test Car"))
	await get_tree().process_frame
	_check(editor.design.name == "Test Car" and editor.design.build.get_count() == 2, "Vehicle editor: loading brought something else")
	editor.ask_new()
	_check(editor.design.is_new(), "Vehicle editor: 'New vehicle' isn't new")
	# One that was never saved isn't dropped without asking.
	editor.place_on(up)
	editor.ask_new()
	await get_tree().process_frame
	_check(editor._is_busy() and editor.design.build.get_count() == 2, "Vehicle editor: 'New vehicle' didn't ask")
	await _key(KEY_ESCAPE)
	_check(not editor._is_busy() and editor.is_open(), "Vehicle editor: Esc in a question didn't just close the question")


## Presses the button of a question that says `text`.
func _answer(dialog: Node, text: String) -> void:
	for button in dialog.find_children("*", "Button", true, false):
		if (button as Button).text == text:
			(button as Button).pressed.emit()
			return
	_check(false, "No button '%s' in the question" % text)


func _clear_vehicles() -> void:
	VehicleLibrary.forget_current()
	Storage.delete_folder(VehicleLibrary.root, true)


func _clear_test_saves() -> void:
	for root: String in [SaveSystem.root, MapLibrary.root]:
		if DirAccess.dir_exists_absolute(root):
			for leftover in DirAccess.get_directories_at(root):
				Storage.delete_folder(root.path_join(leftover))
			DirAccess.remove_absolute(root)


func _open_page(path: String) -> Control:
	var previous := get_tree().current_scene
	var page: Control = load(path).instantiate()
	get_tree().root.add_child(page)
	get_tree().current_scene = page
	if previous and previous != page:
		previous.queue_free()
	for i in 3:
		await get_tree().process_frame
	return page


func _wait_for_map(page: Control) -> void:
	for i in 900:
		if not page.is_generating():
			return
		await get_tree().process_frame
	_failures.append("%s: the map never finished generating" % page.name)


## Returns the slot it saved (for the Load page test).
func _test_new_world_page() -> String:
	var page: Control = await _open_page("res://scenes/menus/new_world_page.tscn")
	var config: Dictionary = page.config
	_check(config.kind == "war" and config.era == "ww2" and config.progress == "fixed" and config.difficulty == "normal",
		"New World: doesn't open on War, Second World War, Fixed, Normal")
	_check(is_equal_approx(config.size_km, 400.0) and page._size_option.selected == WorldConfig.SIZE_ORDER.find("small"),
		"New World: War doesn't start Small, but at %.0f km" % config.size_km)
	_check(not str(config.name).is_empty() and not page.is_advanced_shown(), "New World: no random name, or Advanced is open at first")
	_check(is_equal_approx(config.cycle_minutes, 16.0) and config.days_per_month == WorldConfig.DEFAULT_DAYS_PER_MONTH and config.storms,
		"New World: day length, month or storms aren't the defaults")
	_check(page._reveal_warning.is_visible_in_tree() and not page._advanced.is_ancestor_of(page._reveal_warning), "New World: the warning about the map can't be seen before Advanced is open")

	# Each kind of world is a preset: it sets everything, and all of it can be changed after.
	for kind: String in WorldConfig.KIND_ORDER:
		page.set_cycle_minutes(90.0)
		page.set_sea(0.8)
		page.set_neutral_nations(3)
		page.set_ship_boost(10.0)
		_check(not WorldConfig.is_preset(config) and not page._preset_button.disabled, "New World: changed values still count as the preset")
		page.select_kind(kind)
		_check(WorldConfig.is_preset(config) and page._preset_button.disabled, "New World: choosing %s didn't set its values" % kind)
		var wanted := WorldConfig.preset(kind)
		_check(float(wanted.size_km) >= WorldConfig.min_size_km(kind) and page._sea_readout.text == "%d%%" % roundi(wanted.water_fraction * 100.0)
			and page._neutral_readout.text == "Automatic", "New World: %s shows other values than its preset" % kind)
	page.set_main_nations(2)
	_check(config.main_nations == 2, "New World: two main nations not taken")
	page.select_kind("world_war")
	page.set_main_nations(2)
	_check(WorldConfig.map_settings(config).great_powers == 4 and not page._main_slider.editable, "New World: World War without all four main nations")
	# Travel: a quarter of the world in 10 to 15 minutes for an average ship, whatever its size.
	for km: float in [200.0, 400.0, 800.0, 1600.0, 4000.0, 40000.0]:
		var quarter := km * 0.25 / (WorldConfig.SHIP_KMH + WorldConfig.fitting_ship_boost(km)) * 60.0
		_check(quarter >= 10.0 and quarter <= 15.5, "Travel: an average ship takes %.1f min for a quarter of %.0f km" % [quarter, km])
		_check(WorldConfig.fitting_aircraft_boost(km) + WorldConfig.AIRCRAFT_KMH >= 1.4 * km, "Travel: aircraft are no faster than ships on %.0f km" % km)
	_check(is_equal_approx(WorldConfig.ship_boost(config), 745.0), "Travel: ships get %.0f km/h on 800 km" % WorldConfig.ship_boost(config))
	page.set_ship_boost(300.0)
	page.set_size_km(1000.0)
	_check(is_equal_approx(WorldConfig.ship_boost(config), 300.0), "Travel: a speed set by hand changed with the size")
	page.set_ship_boost(948.0)
	page.select_size("standard")
	_check(is_equal_approx(WorldConfig.ship_boost(config), 745.0), "Travel: the fitting speed doesn't follow the size again")

	# Sizes follow the kind of world: World War needs Standard, Peace takes Small.
	page.select_kind("world_war")
	page.select_size("small")
	_check(is_equal_approx(config.size_km, 800.0) and page._size_option.is_item_disabled(0), "New World: World War allowed a Small world")
	page.select_kind("peace")
	page.select_size("small")
	_check(is_equal_approx(config.size_km, 400.0), "New World: Peace didn't take a Small world")
	page.select_kind("world_war")
	_check(is_equal_approx(config.size_km, 800.0), "New World: World War kept a world that is too small for it")
	page.select_kind("war")
	page.select_size("large")
	_check(is_equal_approx(config.size_km, 1600.0) and not page._size_warning.visible, "New World: Large isn't 1,600 km, or warns")
	page.select_era("cold_war")
	page.select_progress("fast")
	page.select_difficulty("hard")
	_check(config.era == "cold_war" and config.progress == "fast" and config.difficulty == "hard", "New World: era, progress or difficulty not taken")

	# Advanced: every value on its own (no link between them).
	page.set_cycle_minutes(1440.0)
	_check(config.days_per_month == WorldConfig.DEFAULT_DAYS_PER_MONTH and is_equal_approx(config.size_km, 1600.0),
		"New World: day length changed the month or the size")
	_check(page._summary.text.contains("180 days (180 d of play)"), "New World: wrong year in '%s'" % page._summary.text)
	page.set_days_per_month(20)
	page.set_size_km(700.0)
	_check(config.days_per_month == 20 and is_equal_approx(config.size_km, 700.0) and is_equal_approx(config.cycle_minutes, 1440.0),
		"New World: values aren't independent")
	_check(page._size_option.selected == WorldConfig.SIZE_ORDER.size(), "New World: 700 km doesn't show as Custom")
	page.set_size_km(40000.0)
	_check(is_equal_approx(config.size_km, 40000.0) and page._size_warning.visible, "New World: no Earth-sized world with a warning")
	page.set_size_km(100.0)
	_check(is_equal_approx(config.size_km, WorldConfig.min_size_km("war")), "New World: a war world smaller than %.0f km" % WorldConfig.min_size_km("war"))
	page.select_size("standard")
	page.set_cycle_minutes(16.0)
	page.set_days_per_month(WorldConfig.DEFAULT_DAYS_PER_MONTH)
	page.select_kind("peace")
	page.select_era("cold_war")

	page.type_seed(str(int(config.seed)))
	_check(page._seed_apply.disabled, "New World: Apply world seed enabled for the current seed")
	page.type_seed("12a34")
	_check(not page._seed_apply.disabled, "New World: Apply world seed not enabled for a new seed")
	page.apply_seed()
	_check(int(config.seed) == 1234 and page._seed_apply.disabled, "New World: seed not applied (%d)" % int(config.seed))

	page.set_advanced_shown(true)
	_check(page.is_advanced_shown() and page._map_view.loading, "New World: Advanced didn't open at once, dark while the map loads")
	await get_tree().process_frame
	_check(page.is_generating(), "New World: opening Advanced didn't start generating the map")
	await _wait_for_map(page)
	var map: UnpWorldMap = page.draft.map
	_check(map != null and map.get_seed() == 1234 and is_equal_approx(map.get_size_km(), float(config.size_km)),
		"New World: map didn't generate for the applied seed")
	_check(not page._map_view.loading and not page._politics_check.button_pressed, "New World: the map is still dark, or the overlay is on at first")
	var politics: Dictionary = map.get_politics()
	_check(int(politics.kind) == 2 and (politics.nations as Array).size() >= 4 and int(politics.player) > 0,
		"New World: the map has no nations for Peace: %s" % politics)
	page.set_politics_shown(true)
	_check(page._map_view.politics_shown and page.draft.politics_shown, "New World: Political Overlay didn't switch on")
	page.select_kind("war")
	page.set_main_nations(3)
	page.set_neutral_nations(2)
	await get_tree().create_timer(0.6).timeout   # debounced
	await _wait_for_map(page)
	_check((page.draft.map.get_politics().nations as Array).size() == 5 and page._map_status.text.contains("Main nations: 3  ·  Neutral nations: 2"),
		"New World: not 3 main and 2 neutral nations, but: %s" % page._map_status.text)
	_check(int(page.draft.map.get_politics().kind) == 0 and (page.draft.map.get_politics().problems as PackedStringArray).is_empty(),
		"New World: the map wasn't made again for War, or has problems: %s" % page.draft.map.get_politics().problems)
	page.select_kind("peace")
	page.select_era("cold_war")
	page.new_seed()
	_check(int(config.seed) != 1234 and page.is_generating(), "New World: new seed didn't regenerate the open map")

	# Leaving and coming back keeps everything.
	page.set_cycle_minutes(30.0)
	page.type_name("First world")
	var kept_seed := int(config.seed)
	page = await _open_page("res://scenes/menus/new_world_page.tscn")
	config = page.config
	_check(int(config.seed) == kept_seed and is_equal_approx(config.cycle_minutes, 30.0) and config.kind == "peace"
		and page._name_edit.text == "First world" and page._kind_option.selected == WorldConfig.KIND_ORDER.find("peace"),
		"New World: settings were lost by leaving the page")

	(page.get_node("%Create") as Control).grab_focus()
	var slot: String = page.save_new_world()
	_check(not slot.is_empty(), "New World: saving the new world failed")
	var data := SaveSystem.load_world(slot)
	var saved_map := MapFile.load_from(SaveSystem.slot_dir(slot))
	_check(not data.is_empty() and data.config.kind == "peace" and data.config.era == "cold_war" and data.config.storms,
		"New World: saved config is missing or wrong")
	_check(WorldConfig.sanitize({"preset": "creative"}).kind == "sandbox" and not WorldConfig.sanitize({"preset": "creative"}).storms
		and WorldConfig.sanitize({"preset": "warfare"}).kind == "war", "World config: old game modes don't become kinds of world")
	_check(saved_map != null and saved_map.pack() == page.draft.map.pack(), "New World: saved map is missing or differs")
	if saved_map:
		var spawn := Vector2(float(data.config.spawn_km[0]), float(data.config.spawn_km[1]))
		_check(saved_map.is_land(spawn), "New World: start point %s isn't on land" % spawn)

	# A second world never silently overwrites the first.
	var create: UiButton = page.get_node("%Create")
	page.type_name("first WORLD ")
	_check(create.requires_confirmation, "New World: Create doesn't warn about replacing a save")
	page.type_name("Second world")
	_check(not create.requires_confirmation, "New World: Create warns although the name is free")
	var second: String = page.save_new_world()
	_check(second != slot and SaveSystem.list_slots().size() == 2, "New World: second world didn't get its own save")
	var replacement: String = page.save_new_world()   # same name: confirmed replacement
	_check(SaveSystem.list_slots().size() == 2 and SaveSystem.find_slot("Second world") == replacement,
		"New World: replacing a world left %d saves" % SaveSystem.list_slots().size())
	SaveSystem.delete_slot(replacement)
	page.draft.start_next_world()
	_check(is_equal_approx(page.config.cycle_minutes, 30.0) and int(page.config.seed) != kept_seed,
		"New World: the next world should keep the settings but get a new seed")
	return slot


func _test_map_editor() -> void:
	var page: Control = await _open_page("res://scenes/menus/map_editor_page.tscn")
	var draft: WorldDraft = page.draft
	await _wait_for_map(page)
	_check(draft.map_is_current(), "Editor: didn't open with the world's map")

	# Biome shares always add up to 100%.
	page.set_biome_share(60.0, "arctic")
	var config: Dictionary = page.config
	var total: float = page._biomes.arctic.value + page._biomes.grass.value + page._biomes.desert.value + page._biomes.rainforest.value
	_check(is_equal_approx(config.arctic_fraction, 0.6) and absf(total - 100.0) < 1.5, "Editor: biome shares add up to %.1f%%" % total)
	await _wait_for_map(page)
	_check(absf(draft.map.get_stats().arctic_fraction - 0.6) < 0.05, "Editor: map has %.2f arctic, not 0.6" % draft.map.get_stats().arctic_fraction)

	# Paint from scratch.
	page.start_blank()
	await _wait_for_map(page)
	_check(draft.map.get_stats().land_fraction == 0.0, "Editor: start from scratch isn't empty ocean")
	var saves := SaveSystem.list_slots().size()
	var setup: Control = await _open_page("res://scenes/menus/new_world_page.tscn")
	_check(setup.save_new_world().is_empty() and SaveSystem.list_slots().size() == saves, "New World: an all-ocean world was created")
	page = await _open_page("res://scenes/menus/map_editor_page.tscn")
	page.select_tab(1)
	page.select_tool(UnpWorldMap.BRUSH_LAND)
	page.set_brush_size(30.0)
	var here := draft.map.direction_at(Vector2.ZERO)
	page.paint_line(here.rotated(Vector3.UP, -0.8), here.rotated(Vector3.UP, 0.8))
	_check(draft.has_unsaved_painting() and draft.map.is_land(Vector2.ZERO), "Editor: painting land did nothing")
	page.select_tool(UnpWorldMap.BRUSH_DESERT)
	page.paint_line(here, here)
	_check(draft.map.get_biome_name(Vector2.ZERO).containsn("desert"), "Editor: painted desert is '%s'" % draft.map.get_biome_name(Vector2.ZERO))
	page.undo()
	page._finish_steps()
	_check(not draft.map.get_biome_name(Vector2.ZERO).containsn("desert"), "Editor: undo didn't remove the desert")
	page.redo()
	page._finish_steps()
	_check(draft.map.get_biome_name(Vector2.ZERO).containsn("desert"), "Editor: redo didn't bring the desert back")
	_check(page._generate.requires_confirmation, "Editor: Generate would discard painting without asking")

	# Nations: made for the painted land, then a part of it painted over to another nation and back.
	page.select_tab(2)
	_check(page._view.politics_shown and page._view.brush_radius > 0.0, "Nations: the tab doesn't show the nations, or no brush")
	page.generate_nations()
	page._finish_steps()
	var nations: Array = draft.map.get_politics().nations
	_check(nations.size() >= 4 and draft.map.get_nation_at(Vector2.ZERO) > 0, "Nations: none were made for the painted land")
	var before := draft.map.get_nation_at(Vector2.ZERO)
	var other := int(nations[0].id) if int(nations[0].id) != before else int(nations[1].id)
	page.select_nation(other)
	page._nation_size.value = 4.0
	page.paint_line(here, here)
	_check(draft.map.get_nation_at(Vector2.ZERO) == other, "Nations: painting didn't give the land to %d" % other)
	page.undo()
	page._finish_steps()
	_check(draft.map.get_nation_at(Vector2.ZERO) == before, "Nations: undo didn't give the land back")
	page.select_nation(0)
	page.paint_line(here, here)
	_check(draft.map.get_nation_at(Vector2.ZERO) == 0, "Nations: Nobody didn't clear the land")
	page.undo()
	page._finish_steps()
	_check(page._nation_info.text.contains("capitals") and page._nation_list.get_child(0).get_child_count() == nations.size() + 1,
		"Nations: the list or the towns aren't shown")
	page._politics_check.button_pressed = false
	page.select_tab(1)
	_check(not page._view.politics_shown and not draft.politics_shown, "Nations: the overlay stayed on after switching it off")

	# Rivers, lakes and volcanoes: what is drawn is kept, and turns up in the details on the map.
	page.select_tool(UnpWorldMap.BRUSH_LAKE)
	page.set_brush_size(4.0)
	page.paint_line(here, here)
	# Volcanoes only go on mountains: none on the flat land, one on mountains painted there.
	var peak := here.rotated(Vector3.RIGHT, 0.3)
	page.select_tool(UnpWorldMap.BRUSH_VOLCANO)
	page.paint_line(peak, peak)
	var flat := UnpWorldSurface.new()
	flat.create(draft.map.copy())
	_check(flat.get_volcanoes().is_empty(), "Editor: a volcano was painted on flat land")
	page.select_tool(UnpWorldMap.BRUSH_LAND)   # the land painted above may end just there
	page.set_brush_size(16.0)
	page.paint_line(peak, peak)
	page.select_tool(UnpWorldMap.BRUSH_MOUNTAINS)
	page.set_brush_size(12.0)
	for k in 4:
		page.paint_line(peak, peak)
	var top := draft.map.position_of(peak)
	# Mountains are ridges: the very middle may be a valley in them, so anywhere close by will do.
	var mountain := false
	for i in 9:
		var near := top + (Vector2.ZERO if i == 0 else Vector2.from_angle(i * TAU / 8.0) * 30.0)   # km
		mountain = mountain or draft.map.is_mountain(near)
	_check(mountain, "Editor: painting mountains made no mountain (land %s, %s)" % [draft.map.is_land(top), draft.map.get_biome_name(top)])
	page.select_tool(UnpWorldMap.BRUSH_VOLCANO)
	page.set_brush_size(4.0)
	page.paint_line(peak, peak)
	_check(draft.map.has_fresh_features(), "Editor: a drawn lake left no trace")
	var surface := UnpWorldSurface.new()
	surface.create(draft.map.copy())
	_check(surface.get_volcanoes().size() > 0 and surface.get_lakes().size() > 0, "Editor: the drawn lake or volcano isn't in the world")
	_check(not surface.make_map_details().is_empty(), "Editor: no details to show on the map")
	# A volcano stroke places one volcano, however far it is dragged over the mountains.
	var volcanoes := surface.get_volcanoes().size()
	page.select_tool(UnpWorldMap.BRUSH_VOLCANO)
	page.set_brush_size(12.0)
	page.paint_line(peak.rotated(Vector3.UP, -0.15), peak.rotated(Vector3.UP, 0.15))
	surface = UnpWorldSurface.new()
	surface.create(draft.map.copy())
	_check(surface.get_volcanoes().size() <= volcanoes + 1, "Editor: one volcano stroke made %d volcanoes" % (surface.get_volcanoes().size() - volcanoes))
	# Land painted over a lake takes its place.
	var lakes := surface.get_lakes().size()
	page.select_tool(UnpWorldMap.BRUSH_LAND)
	page.set_brush_size(8.0)
	page.paint_line(here, here)
	surface = UnpWorldSurface.new()
	surface.create(draft.map.copy())
	_check(surface.get_lakes().size() < lakes, "Editor: land painted over a lake left it (%d lakes, before %d)" % [surface.get_lakes().size(), lakes])
	while not MapDetails.is_ready(draft.map):
		MapDetails.update(draft.map)
		await get_tree().process_frame
	_check(MapDetails.mesh() != null, "Editor: the map shows no rivers, lakes or volcanoes")

	# Globe and flat map show the same places.
	var view: MapView = page._view
	var there := draft.map.direction_at(Vector2(60, 20))
	for flat_map in [1, 0]:
		page.show_flat(flat_map)
		view._zoom = 8.0   # close enough that it needn't stop at a pole
		view.look_at_place(there)
		var middle: Variant = view.to_place(view.size * 0.5)
		_check(middle is Vector3 and middle.distance_to(there) < 0.02, "Editor: the middle of the view is %s, not %s" % [middle, there])

	# Library: save, change, load back exactly, rename, delete.
	page._name_edit.text = "My map"
	page.save_map()
	var saved := draft.map.pack()
	var id := MapLibrary.find("my map")
	_check(not id.is_empty() and not draft.has_unsaved_painting(), "Editor: saving the map failed")
	page.use_seed(77)
	await _wait_for_map(page)
	_check(not draft.map.is_painted() and draft.map.get_seed() == 77, "Editor: a new seed didn't replace the painted map")
	page.load_map(id)
	_check(draft.map.is_painted() and draft.map.pack() == saved, "Editor: loaded map differs from the saved one")
	_check(page.rename_map("Renamed map", id).is_empty() and MapLibrary.find("Renamed map") == id and draft.map_name == "Renamed map",
		"Editor: renaming a map failed")
	_check(not page.rename_map("", id).is_empty(), "Editor: empty map name accepted")
	page.delete_map(id)
	_check(MapLibrary.list_maps().is_empty() and draft.has_unsaved_painting(), "Editor: deleting a map failed")

	# The New World page uses the painted map, also at another size. It shows the map until you
	# leave the page for something other than the map editor.
	draft.map_shown = false
	page = await _open_page("res://scenes/menus/new_world_page.tscn")
	_check(not page.is_advanced_shown(), "New World: Advanced isn't closed at first")
	page.set_advanced_shown(true)
	page = await _open_page("res://scenes/menus/map_editor_page.tscn")
	page = await _open_page("res://scenes/menus/new_world_page.tscn")
	_check(page.is_advanced_shown(), "New World: Advanced closed itself after a visit to the map editor")
	_check(draft.has_painted_map() and page._seed_new.requires_confirmation, "New World: painted map isn't protected")
	page.set_size_km(800.0)
	page._update_map()
	_check(draft.map.is_painted() and is_equal_approx(draft.map.get_size_km(), 800.0), "New World: painted map didn't take the new size")


## What is told about the nations of a world, and the pages on which one is chosen.
func _test_nations() -> void:
	var config := WorldConfig.create("peace")
	config.seed = 77
	var map := UnpWorldMap.new()
	map.generate(WorldConfig.map_settings(config))
	var book := NationBook.make(map)
	_check(str(book) == str(NationBook.make(map)), "Nations: told differently the second time")
	_check(book.size() == (map.get_politics().nations as Array).size() and book.size() > 5, "Nations: %d told of" % book.size())
	var titles := {}
	for entry in book:
		titles[entry.title] = true
		_check(str(entry.text).length() > 200 and not str(entry.text).contains("%") and str(entry.short).length() < 40 and entry.flag.colors.size() == 3,
			"Nations: something is missing about %s: %s" % [entry.name, entry])
	_check(titles.size() == book.size(), "Nations: two have the same name")

	var page := NationPage.new(book, true)
	add_child(page)
	var result := [0, false]
	page.chosen.connect(func(nation: int) -> void: result[0] = nation)
	page.left.connect(func() -> void: result[1] = true)
	await get_tree().process_frame
	_check(page.size.is_equal_approx(get_viewport().get_visible_rect().size) and page._scroll.size.y > 400.0, "Nation page: only %s large" % page.size)
	_check(page.card_ids().size() == 5 and page.card_ids().has(NationPage.NEUTRAL), "Nation page: %s on the first page" % [page.card_ids()])
	page.select(NationPage.NEUTRAL)
	page.press_continue()
	_check(page.leaf() == NationPage.Leaf.NEUTRAL and page._continue.disabled and not page.card_ids().is_empty(), "Nation page: Neutral Nation doesn't lead to the neutral nations")
	page.go_back()
	_check(page.leaf() == NationPage.Leaf.MAIN and not result[1], "Nation page: Back from the neutral nations didn't lead to the main ones")
	page.press_continue()
	var neutral: int = page.card_ids()[0]
	page.select(neutral)
	page.press_continue()
	_check(page.leaf() == NationPage.Leaf.START and page._continue.text == "Join World" and result[0] == 0, "Nation page: no page to choose where to start")
	page.press_continue()
	_check(result[0] == neutral, "Nation page: chose %d, not %d" % [result[0], neutral])
	page.go_back()
	page.go_back()
	page.go_back()
	_check(not result[1], "Nation page: left the world without asking")
	page.press_back()
	_check(result[1], "Nation page: Back twice on the first page didn't leave")
	page.queue_free()
	var short := NationPage.new(book, false)   # someone who has been there before
	add_child(short)
	short.select(int(book[0].id))
	_check(short._continue.text == "Join World", "Nation page: asks where to start in a world one has been in")
	short.queue_free()
	await get_tree().process_frame


## The whole way in: a new world is left again, then entered for a nation, saved and opened again.
func _test_first_entry() -> void:
	var stand_in := Node.new()   # Game replaces the current scene, which must not be this test
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	var draft: WorldDraft = Game.world_draft
	draft.discard_map()
	draft.config = WorldConfig.create("war")
	draft.config.name = "First entry"
	draft.map = UnpWorldMap.new()
	draft.map.generate(WorldConfig.map_settings(draft.config))
	draft.config.spawn_km = WorldConfig.start_to_array(WorldConfig.default_start(draft.map))
	var seed := int(draft.config.seed)

	var slot := SaveSystem.create_world(WorldConfig.sanitize(draft.config), draft.map)
	Game.play_new(slot)
	await _until_page()
	if Game._page == null:
		_failures.append("First entry: no nation page")
		return
	Game._page.press_back()
	Game._page.press_back()
	await _until_settled()
	_check(SaveSystem.find_slot("First entry").is_empty() and int(draft.config.seed) == seed and get_tree().current_scene.scene_file_path == Game.SCENE_NEW_WORLD,
		"First entry: going back didn't return to the New World page as it was, without the world")

	slot = SaveSystem.create_world(WorldConfig.sanitize(draft.config), draft.map)
	Game.play_new(slot)
	await _until_page()
	var page: NationPage = Game._page
	var mine: int = page.card_ids()[1]
	page.select(mine)
	page.press_continue()
	for i in 400:   # it goes on loading behind the page
		if Game._loading.is_complete():
			break
		await get_tree().create_timer(0.05).timeout
	_check(Game._loading.is_complete() and Game.state == Game.State.LOADING and Game.is_transitioning(), "First entry: the world didn't load behind the page, or runs already")
	page.press_continue()
	await _until_settled()
	var world := get_tree().current_scene
	_check(Game.state == Game.State.IN_GAME and world.nation == mine and world.editor_stations.count() == 1, "First entry: not in the world, for nation %d" % mine)
	_check(int(SaveSystem.load_world(slot).state.get("player", {}).get("nation", 0)) == mine, "First entry: the nation wasn't saved")
	_check(int(draft.config.seed) != seed, "First entry: the next world would be the same one")
	Game.goto_main_menu()
	await _until_settled()
	Game.play_slot(slot)
	await _until_settled()
	world = get_tree().current_scene
	_check(Game._page == null and world.nation == mine, "First entry: asked again, or the nation was lost")
	Game.goto_main_menu()
	await _until_settled()
	SaveSystem.delete_slot(slot)


func _until_page() -> void:
	for i in 600:
		if Game._page:
			return
		await get_tree().create_timer(0.05).timeout


func _until_settled() -> void:
	await get_tree().process_frame
	for i in 1200:
		if not Game.is_transitioning():
			return
		await get_tree().create_timer(0.05).timeout
	_failures.append("The game didn't finish loading in a minute")


## Only what nobody can ever need is cleared up.
func _test_tidying() -> void:
	var config := {"name": "Tidy"}
	var guest := WorldShare.create("Server", "someone", "Someone")
	for key: String in WorldShare.LOCAL:
		guest[key] = false
	var kept := {"own world": {}, "persistent server": {"persistent": true}, "present world": {"ball": true}, "unsure copy": {"unsure": true}, "admin's copy": {"admin": true}}
	for what: String in kept:
		var slot := SaveSystem.create_slot(what)
		SaveSystem.save_world(slot, config, {}, guest.merged(kept[what], true) if not kept[what].is_empty() else {})
		SaveSystem.drop_spare(slot)
		_check(not SaveSystem.read_meta(slot).is_empty(), "Tidying: deleted the %s" % what)
		SaveSystem.delete_slot(slot)
	var turned := SaveSystem.create_slot("Turned")
	SaveSystem.save_world(turned, config, {}, guest)
	SaveSystem.write_turn(turned, config, {}, guest)
	SaveSystem.drop_spare(turned)
	_check(not SaveSystem.read_meta(turned).is_empty(), "Tidying: deleted a copy that holds an earlier turn")
	SaveSystem.delete_slot(turned)
	var spare := SaveSystem.create_slot("Spare")
	SaveSystem.save_world(spare, config, {}, guest)
	SaveSystem.tidy()
	_check(not SaveSystem.read_meta(spare).is_empty(), "Tidying: deleted a copy that was just in use")
	SaveSystem.drop_spare(spare)
	_check(not DirAccess.dir_exists_absolute(SaveSystem.slot_dir(spare)), "Tidying: a spare copy stayed")


func _test_load_page(slot: String) -> void:
	# A world from an incompatible version: listed, but can only be deleted.
	var old := SaveSystem.create_slot("Old world")
	Storage.write_json(SaveSystem.slot_dir(old).path_join("meta.json"), {"format": 2, "name": "Old world", "last_played": 9e9})
	_check(SaveSystem.latest_slot() == slot, "Load: Continue would pick an unplayable world")

	var world := SaveSystem.load_world(slot)
	for i in 2:
		_check(SaveSystem.write_autosave(slot, world.config, world.state, "Test", 10) == OK, "Load: writing an autosave failed")
	var page: Control = await _open_page("res://scenes/menus/load_game_page.tscn")
	_check(page.autosave_count() == 2, "Load: %d autosaves listed, expected 2" % page.autosave_count())
	_check(page.row_count() == 2, "Load: expected 2 saved worlds, found %d" % page.row_count())
	_check(page._rows[0].play.disabled and not page._rows[1].play.disabled, "Load: wrong worlds can be played")
	_check(page._rows[0].host.disabled and not page._rows[1].host.disabled, "Load: wrong worlds can be hosted")
	_check(not page.rename("old world", slot).is_empty(), "Load: renaming to a taken name was accepted")

	# Rename the way a player does: the field opens with the name selected, type, Enter.
	var title: Label = page._rows[1].title
	var field := UiRename.start(title, page.rename.bind(slot))
	field.text = "Renamed world"
	await _key(KEY_ENTER)
	_check(title.text == "Renamed world" and title.visible and SaveSystem.find_slot("Renamed world") == slot,
		"Load: renaming the world failed")
	_check(SaveSystem.load_world(slot).config.name == "Renamed world", "Load: the world itself kept its old name")
	field = UiRename.start(title, page.rename.bind(slot))
	field.text = "Nope"
	await _key(KEY_ESCAPE)
	_check(title.text == "Renamed world" and page.is_inside_tree(), "Load: Esc didn't just cancel the rename")

	page.delete(old)
	page.delete(slot)
	await get_tree().process_frame
	_check(page.row_count() == 0 and not DirAccess.dir_exists_absolute(SaveSystem.slot_dir(slot)),
		"Load: deleting the world didn't remove it")
	_check((page.get_node("%Empty") as Control).visible, "Load: empty message not shown with no saves")
	page.queue_free()


## Exported games leave out scenes/tests, so nothing there may be a class the game could come to need.
func _test_export() -> void:
	for file in DirAccess.get_files_at("res://scenes/tests"):
		if file.ends_with(".gd"):
			_check(not FileAccess.get_file_as_string("res://scenes/tests/" + file).contains("\nclass_name ") and not FileAccess.get_file_as_string("res://scenes/tests/" + file).begins_with("class_name "),
				"%s is left out of exported games, but the game may use its class" % file)
