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
	SaveSystem.use_trash = false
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
	var slot: String = await _test_new_world_page()
	await _test_load_page(slot)
	_clear_test_saves()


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


func _clear_test_saves() -> void:
	if not DirAccess.dir_exists_absolute(SaveSystem.root):
		return
	for leftover in DirAccess.get_directories_at(SaveSystem.root):
		SaveSystem.delete_slot(leftover)
	DirAccess.remove_absolute(SaveSystem.root)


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


## Returns the slot it saved (for the Load page test).
func _test_new_world_page() -> String:
	var page: Control = await _open_page("res://scenes/menus/new_world_page.tscn")
	var config: Dictionary = page.config
	_check(config.preset == "default" and is_equal_approx(config.day_minutes, 8.0), "New World: doesn't open on Default / 8 min")
	_check(config.linked and not page.is_month_editable(), "New World: month/size aren't locked while linked")
	_check(not page.is_apply_preset_enabled(), "New World: Apply preset enabled while matching the preset")

	page.set_day_minutes(1440.0)
	_check(config.days_per_month == 30 and is_equal_approx(config.size_km, 40000.0),
		"New World: 24 h day gave %d days, %.0f km (expected 30, 40000)" % [config.days_per_month, config.size_km])
	page.set_day_minutes(1.0)
	_check(config.days_per_month == 5 and is_equal_approx(config.size_km, 400.0),
		"New World: 1 min day gave %d days, %.0f km (expected 5, 400)" % [config.days_per_month, config.size_km])
	_check(page.is_apply_preset_enabled(), "New World: Apply preset still greyed out after a change")
	page.apply_preset()
	_check(is_equal_approx(config.day_minutes, 8.0) and not page.is_apply_preset_enabled(), "New World: Apply preset didn't restore the preset")

	page.set_linked(false)
	_check(page.is_month_editable(), "New World: unlinking didn't unlock days per month")
	page.set_days_per_month(20)
	page.set_size_km(5000.0)
	_check(config.days_per_month == 20 and is_equal_approx(config.size_km, 5000.0) and is_equal_approx(config.day_minutes, 8.0),
		"New World: unlinked values aren't independent")
	page.set_linked(true)
	_check(config.days_per_month == WorldConfig.linked_days_per_month(8.0), "New World: relinking didn't re-derive the month")
	page.select_preset("creative")
	_check(config.preset == "creative" and not page.is_apply_preset_enabled(), "New World: picking Creative failed")

	var seed_before := int(config.seed)
	page.type_seed(str(seed_before))
	_check(not page.is_seed_apply_enabled(), "New World: Apply world seed enabled for the current seed")
	page.type_seed("12a34")
	_check(page.is_seed_apply_enabled(), "New World: Apply world seed not enabled for a new seed")
	page.apply_seed()
	_check(int(config.seed) == 1234 and not page.is_seed_apply_enabled(), "New World: seed not applied (%d)" % int(config.seed))

	page.set_map_shown(true)
	_check(page.is_generating(), "New World: opening the map didn't start generating it")
	var waited := 0
	while page.is_generating() and waited < 600:
		await get_tree().process_frame
		waited += 1
	var map: SWWorldMap = page.current_map()
	_check(map != null and map.get_seed() == 1234 and is_equal_approx(map.get_size_km(), float(config.size_km)),
		"New World: map didn't generate for the applied seed")
	page.new_seed()
	_check(int(config.seed) != 1234 and page.is_generating(), "New World: new seed didn't regenerate the open map")

	(page.get_node("%Create") as Control).grab_focus()   # name field keeps its default
	var slot: String = page.save_new_world()
	_check(not slot.is_empty(), "New World: saving the new world failed")
	var data := SaveSystem.load_world(slot)
	var saved_map := SaveSystem.load_map(slot)
	_check(not data.is_empty() and data.config.preset == "creative", "New World: saved config is missing or wrong")
	_check(saved_map != null and saved_map.get_seed() == int(config.seed), "New World: saved map is missing or wrong")
	if saved_map:
		var spawn := Vector2(float(data.config.spawn_km[0]), float(data.config.spawn_km[1]))
		_check(saved_map.is_land(spawn), "New World: start point %s isn't on land" % spawn)
	return slot


func _test_load_page(slot: String) -> void:
	var page: Control = await _open_page("res://scenes/menus/load_game_page.tscn")
	_check(page.row_count() == 1, "Load: expected 1 saved world, found %d" % page.row_count())
	page.delete(slot)
	await get_tree().process_frame
	_check(page.row_count() == 0 and not DirAccess.dir_exists_absolute(SaveSystem.slot_dir(slot)),
		"Load: deleting the world didn't remove it")
	_check((page.get_node("%Empty") as Control).visible, "Load: empty message not shown with no saves")
	page.queue_free()
