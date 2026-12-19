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


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _focused_name() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.name) if owner else "<none>"


func _key(keycode: Key, shift := false) -> void:
	for pressed in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = keycode
		ev.physical_keycode = keycode
		ev.shift_pressed = shift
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
	_check(enabled.has("NewGame") and enabled.has("Settings"), "main menu: New Game / Settings not enabled")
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

	await _test_settings_page(menu)
	await _test_controls()
	var slot: String = await _test_new_world_page()
	await _test_map_editor()
	await _test_load_page(slot)
	_test_tidying()
	await _test_vehicles()
	await _test_multiplayer_page()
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


func _test_settings_page(menu: Node) -> void:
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
	var before := bool(Settings.get_value("interface", "show_debug_overlay"))
	await _click(toggle)
	_check(not apply.disabled, "Settings: Apply still greyed out after a change")
	_check(close.requires_confirmation, "Settings: Close doesn't warn about unsaved changes")
	_check(bool(Settings.get_value("interface", "show_debug_overlay")) == before, "Settings: change took effect before Apply")
	_check(toggle.text == ("On" if not before else "Off"), "Settings: toggle text didn't follow its state")
	await _click(toggle)
	_check(apply.disabled, "Settings: undoing the change didn't grey Apply out again")
	await _click(toggle)
	await _click(apply)
	_check(bool(Settings.get_value("interface", "show_debug_overlay")) != before, "Settings: Apply didn't apply the change")
	_check(apply.disabled and not close.requires_confirmation, "Settings: footer didn't reset after Apply")

	reset.trigger()
	reset.trigger()   # confirm
	_check(not apply.disabled, "Settings: Reset didn't stage the defaults")
	_check(bool(Settings.get_value("interface", "show_debug_overlay")) != before, "Settings: Reset applied without Apply")
	_check((page.get_node("%InfoBody") as Label).text.contains("defaults"), "Settings: Reset didn't explain itself in the info panel")
	await _click(apply)
	_check(bool(Settings.get_value("interface", "show_debug_overlay")) == bool(Settings.DEFAULTS.interface.show_debug_overlay),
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
	await _key(KEY_J)
	_check(redo.boxes[2].text == "J" and not redo.is_busy(), "Controls: empty box didn't take a key (%s)" % redo.boxes[2].text)
	# A filled box asks first; Esc cancels without leaving the page.
	await _click(redo.boxes[2])
	_check(redo.is_busy() and redo.boxes[2].text.begins_with("Replace"), "Controls: filled box doesn't ask before replacing")
	await _key(KEY_ESCAPE)
	_check(not redo.is_busy() and redo.boxes[2].text == "J" and page.is_inside_tree(), "Controls: Esc didn't cancel")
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
	var press := InputActions.to_event("key:%d" % KEY_SHIFT)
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


## Building a vehicle: the grid by itself, then the editor with its keys, questions and files.
func _test_vehicles() -> void:
	VehicleLibrary.root = "user://test_vehicles"
	_clear_vehicles()
	var design := VehicleDesign.new()
	_check(design.is_new() and design.bounds().size.is_equal_approx(Vector3.ONE * VehicleDesign.GRID), "Vehicles: a new one isn't one block")
	_check(not design.remove(Vector3i.ZERO) and not design.place(Vector3i.ZERO), "Vehicles: the last block went, or two are in one place")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 400:
		var cell: Vector3i = design.blocks.keys()[rng.randi() % design.blocks.size()]
		cell[rng.randi() % 3] += 1 if rng.randf() < 0.5 else -1
		design.place(cell)
	# What a ray meets, against looking at every block.
	var wrong := 0
	for i in 300:
		var from := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized() * 6.0
		var way := (Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.5 - from).normalized()
		var nearest := INF
		for cell: Vector3i in design.blocks:
			var met: Variant = AABB((Vector3(cell) - Vector3.ONE * 0.5) * VehicleDesign.GRID, Vector3.ONE * VehicleDesign.GRID).intersects_ray(from, way)
			if met != null:
				nearest = minf(nearest, from.distance_to(met))
		var found := design.find_along(from, way)
		var at := INF
		if not found.is_empty():
			at = from.distance_to(AABB((Vector3(found.cell) - Vector3.ONE * 0.5) * VehicleDesign.GRID, Vector3.ONE * VehicleDesign.GRID).intersects_ray(from, way))
			if design.blocks.has(found.cell + found.face):
				wrong += 1
		if (at == INF) != (nearest == INF) or (at != INF and absf(at - nearest) > 0.001):
			wrong += 1
	_check(wrong == 0, "Vehicles: %d of 300 rays met the wrong block" % wrong)
	var before := design.blocks.duplicate()
	var steps := 0
	while design.can_undo():
		design.undo()
		steps += 1
	_check(design.blocks.size() == 1 and steps == before.size() - 1, "Vehicles: undo left %d blocks" % design.blocks.size())
	while design.can_redo():
		design.redo()
	_check(design.blocks == before, "Vehicles: redo gave something else")
	design.name = "Test Car"
	_check(VehicleLibrary.save(design) == OK and not design.unsaved, "Vehicles: saving failed")
	var loaded := VehicleDesign.new()
	_check(VehicleLibrary.load_into(loaded, VehicleLibrary.find("test car")) and loaded.blocks == before and loaded.name == "Test Car", "Vehicles: another one came back")
	_check(not loaded.take_data({"format": 1, "parts": {"engine": [0, 0, 0]}}) and loaded.blocks == before, "Vehicles: something unreadable was taken")

	var editor := VehicleEditor.new()
	add_child(editor)
	var player := Player.new()
	var hud := Control.new()
	add_child(hud)
	var state := Game.state
	Game.set_state(Game.State.IN_GAME)
	editor.open(player, hud)
	await get_tree().process_frame
	_check(editor.is_open() and not player.active and not hud.visible and get_tree().root.disable_3d, "Vehicle editor: opening it didn't take over")
	_check(editor.design.is_new() and editor._new.disabled, "Vehicle editor: 'New vehicle' isn't greyed out at first")
	var top := {"cell": Vector3i.ZERO, "face": Vector3i.UP}
	editor.place_on(top)
	_check(editor.design.blocks.size() == 2 and editor.drawn_count() == 2 and not editor._new.disabled, "Vehicle editor: a block wasn't placed")
	# Tapping the delete key deletes what is under the mouse; holding it without a click doesn't.
	for held: float in [0.0, 1.0]:
		editor._aim = {"cell": Vector3i.UP, "face": Vector3i.UP}
		_delete_key(true)
		Input.flush_buffered_events()
		editor._aim = {"cell": Vector3i.UP, "face": Vector3i.UP}
		editor._delete_held = held
		_delete_key(false)
		Input.flush_buffered_events()
		_check(editor.design.blocks.size() == (1 if held == 0.0 else 2) and not editor._deleting, "Vehicle editor: delete key held for %.0f s left %d blocks" % [held, editor.design.blocks.size()])
		if held == 0.0:
			editor.design.undo()
	# A solid cube: the block inside isn't drawn until one beside it goes.
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				editor.design.place(Vector3i(x, y, z))
	_check(editor.drawn_count() == 26, "Vehicle editor: %d of 27 blocks drawn, not 26" % editor.drawn_count())
	editor.design.remove(Vector3i.UP)
	_check(editor.drawn_count() == 26, "Vehicle editor: %d blocks drawn after opening the cube, not 26" % editor.drawn_count())
	# Saving asks for a name once; a name that is taken isn't accepted.
	editor.save()
	await get_tree().process_frame
	var ask := editor._dialog as UiDialog
	ask.field.text_submitted.emit("Test Car")
	_check(editor._is_busy() and editor.design.unsaved, "Vehicle editor: took a name that is in use")
	ask.field.text = "Cube"
	ask.field.text_submitted.emit("Cube")
	await get_tree().process_frame
	_check(not editor._is_busy() and not editor.design.unsaved and VehicleLibrary.list().size() == 2, "Vehicle editor: saving with a name failed")
	# New asks while something isn't saved. Loading brings the other one.
	editor.place_on({"cell": Vector3i(1, 1, 1), "face": Vector3i.RIGHT})
	editor.ask_new()
	await get_tree().process_frame
	_check(editor._is_busy() and editor.design.blocks.size() == 27, "Vehicle editor: 'New vehicle' didn't ask")
	await _key(KEY_ESCAPE)
	_check(not editor._is_busy() and editor.is_open(), "Vehicle editor: Esc in a question didn't just close the question")
	editor.save()
	editor.ask_load()
	await get_tree().process_frame
	var picker := editor._dialog as VehiclePicker
	_check(picker.row_count() == 2, "Vehicle editor: %d vehicles listed, not 2" % picker.row_count())
	picker.choose(VehicleLibrary.find("Test Car"))
	await get_tree().process_frame
	_check(editor.design.blocks == before and editor.design.name == "Test Car", "Vehicle editor: loading brought something else")
	editor.ask_new()
	_check(editor.design.is_new() and editor.drawn_count() == 1, "Vehicle editor: 'New vehicle' isn't new")
	# What is on the workbench is still there next time, also after a restart.
	editor.place_on(top)
	await _key(KEY_ESCAPE)
	_check(not editor.is_open() and player.active and hud.visible and not get_tree().root.disable_3d, "Vehicle editor: Esc didn't give everything back")
	VehicleLibrary._current = null
	_check(VehicleLibrary.current().blocks.size() == 2 and VehicleLibrary.current().unsaved, "Vehicle editor: the workbench forgot its vehicle")
	Game.set_state(state)
	editor.queue_free()
	hud.queue_free()
	player.free()
	_clear_vehicles()


func _delete_key(pressed: bool) -> void:
	var event := InputActions.to_event("key:%d" % KEY_X) as InputEventKey
	event.pressed = pressed
	Input.parse_input_event(event)


func _clear_vehicles() -> void:
	VehicleLibrary.forget_current()
	if DirAccess.dir_exists_absolute(VehicleLibrary.root):
		for folder in DirAccess.get_directories_at(VehicleLibrary.root):
			Storage.delete_folder(VehicleLibrary.root.path_join(folder), true)
		DirAccess.remove_absolute(VehicleLibrary.root)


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
	_check(config.preset == "default" and is_equal_approx(config.cycle_minutes, 16.0), "New World: doesn't open on Default / 16 min")
	_check(is_equal_approx(config.size_km, 400.0), "New World: default size is %.0f km, not 400" % config.size_km)
	for id in WorldConfig.PRESET_ORDER:
		_check(is_equal_approx(WorldConfig.preset_parameters(id).size_km, 400.0), "Preset %s isn't 400 km" % id)
	_check(config.linked and not page._month_slider.editable, "New World: month/size aren't locked while linked")
	_check(page._apply_preset.disabled, "New World: Apply preset enabled while matching the preset")

	page.set_cycle_minutes(1440.0)
	_check(config.days_per_month == 30 and is_equal_approx(config.size_km, 1000.0),
		"New World: 24 h day gave %d days, %.0f km (expected 30, 1000)" % [config.days_per_month, config.size_km])
	_check(page._summary.text.contains("360 days (360 d of play)"), "New World: wrong year in '%s'" % page._summary.text)
	page.set_cycle_minutes(1.0)
	_check(config.days_per_month == 5 and is_equal_approx(config.size_km, 200.0),
		"New World: 1 min day gave %d days, %.0f km (expected 5, 200)" % [config.days_per_month, config.size_km])
	_check(page._summary.text.contains("60 days (1 h of play)"), "New World: wrong year in '%s'" % page._summary.text)
	_check(not page._apply_preset.disabled, "New World: Apply preset still greyed out after a change")
	page.apply_preset()
	_check(is_equal_approx(config.cycle_minutes, 16.0) and page._apply_preset.disabled, "New World: Apply preset didn't restore the preset")

	page.set_linked(false)
	_check(page._month_slider.editable, "New World: unlinking didn't unlock days per month")
	page.set_days_per_month(20)
	page.set_size_km(700.0)
	_check(config.days_per_month == 20 and is_equal_approx(config.size_km, 700.0) and is_equal_approx(config.cycle_minutes, 16.0),
		"New World: unlinked values aren't independent")
	_check(not page._size_warning.visible, "New World: warns about a 700 km world")
	page.set_size_km(40000.0)
	_check(is_equal_approx(config.size_km, 40000.0) and page._size_warning.visible, "New World: no Earth-sized world with a warning")
	page.set_linked(true)
	_check(config.size_km <= WorldConfig.MAX_LINKED_SIZE_KM and not page._size_warning.visible, "New World: linking kept a huge world")
	_check(config.days_per_month == WorldConfig.linked_days_per_month(16.0), "New World: relinking didn't re-derive the month")
	page.select_preset("creative")
	_check(config.preset == "creative" and page._apply_preset.disabled, "New World: picking Creative failed")

	page.type_seed(str(int(config.seed)))
	_check(page._seed_apply.disabled, "New World: Apply world seed enabled for the current seed")
	page.type_seed("12a34")
	_check(not page._seed_apply.disabled, "New World: Apply world seed not enabled for a new seed")
	page.apply_seed()
	_check(int(config.seed) == 1234 and page._seed_apply.disabled, "New World: seed not applied (%d)" % int(config.seed))

	page.set_map_shown(true)
	_check(page.is_generating(), "New World: opening the map didn't start generating it")
	await _wait_for_map(page)
	var map: UnpWorldMap = page.draft.map
	_check(map != null and map.get_seed() == 1234 and is_equal_approx(map.get_size_km(), float(config.size_km)),
		"New World: map didn't generate for the applied seed")
	page.new_seed()
	_check(int(config.seed) != 1234 and page.is_generating(), "New World: new seed didn't regenerate the open map")

	# Leaving and coming back keeps everything.
	page.set_cycle_minutes(30.0)
	page.type_name("First world")
	var kept_seed := int(config.seed)
	page = await _open_page("res://scenes/menus/new_world_page.tscn")
	config = page.config
	_check(int(config.seed) == kept_seed and is_equal_approx(config.cycle_minutes, 30.0) and config.preset == "creative"
		and page._name_edit.text == "First world" and page._preset_option.selected == WorldConfig.PRESET_ORDER.find("creative"),
		"New World: settings were lost by leaving the page")

	(page.get_node("%Create") as Control).grab_focus()
	var slot: String = page.save_new_world()
	_check(not slot.is_empty(), "New World: saving the new world failed")
	var data := SaveSystem.load_world(slot)
	var saved_map := MapFile.load_from(SaveSystem.slot_dir(slot))
	_check(not data.is_empty() and data.config.preset == "creative", "New World: saved config is missing or wrong")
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
	var total: float = page._biomes.arctic.value + page._biomes.grass.value + page._biomes.desert.value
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

	# Rivers, lakes and volcanoes: what is drawn is kept, and turns up in the details on the map.
	page.select_tool(UnpWorldMap.BRUSH_LAKE)
	page.set_brush_size(4.0)
	page.paint_line(here, here)
	page.select_tool(UnpWorldMap.BRUSH_VOLCANO)
	page.paint_line(here.rotated(Vector3.RIGHT, 0.3), here.rotated(Vector3.RIGHT, 0.3))
	_check(draft.map.has_fresh_features(), "Editor: a drawn lake left no trace")
	var surface := UnpWorldSurface.new()
	surface.create(draft.map.copy())
	_check(surface.get_volcanoes().size() > 0 and surface.get_lakes().size() > 0, "Editor: the drawn lake or volcano isn't in the world")
	_check(not surface.make_map_details().is_empty(), "Editor: no details to show on the map")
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

	# Start point: land only.
	page.select_tool(page.SPAWN_TOOL)
	page._on_map_pressed(-here)
	_check(draft.custom_spawn == null, "Editor: start point allowed in the ocean")
	page._on_map_pressed(here)
	_check(draft.custom_spawn is Vector3 and config.spawn_mode == "custom", "Editor: start point wasn't set")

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
	_check(not page.is_map_shown(), "New World: the map isn't closed at first")
	page.set_map_shown(true)
	page = await _open_page("res://scenes/menus/map_editor_page.tscn")
	page = await _open_page("res://scenes/menus/new_world_page.tscn")
	_check(page.is_map_shown(), "New World: the map closed itself after a visit to the map editor")
	_check(draft.has_painted_map() and page._seed_new.requires_confirmation, "New World: painted map isn't protected")
	page.set_linked(false)
	page.set_size_km(800.0)
	page._update_map()
	_check(draft.map.is_painted() and is_equal_approx(draft.map.get_size_km(), 800.0), "New World: painted map didn't take the new size")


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
