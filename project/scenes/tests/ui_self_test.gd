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


func _run() -> void:
	# The menu is added as the current scene so UI's Tab navigation scopes to it.
	var menu := MainMenuScene.instantiate()
	get_tree().root.add_child.call_deferred(menu)
	await get_tree().process_frame
	get_tree().current_scene = menu
	for i in 3:
		await get_tree().process_frame

	_check(get_viewport().gui_get_focus_owner() == null, "a control has focus on open (%s)" % _focused_name())

	# Tab order: disabled buttons are skipped; reading order top-left → bottom-right; wraps.
	var expected := ["Settings", "About", "Quit", "Settings"]
	for name: String in expected:
		await _key(KEY_TAB)
		_check(_focused_name() == name, "Tab: expected %s, got %s" % [name, _focused_name()])
	await _key(KEY_TAB, true)
	_check(_focused_name() == "Quit", "Shift+Tab from Settings: expected Quit (wrap), got %s" % _focused_name())
	await _key(KEY_TAB, true)
	_check(_focused_name() == "About", "Shift+Tab: expected About, got %s" % _focused_name())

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
	_check(probe.get_theme_constant(&"outline_size") > 0, "armed text has no outline")
	_check(activations[0] == 0, "confirm button fired on the first press")
	await _key(KEY_ENTER)
	_check(activations[0] == 1, "second press didn't confirm (activations %d)" % activations[0])
	_check(not probe.is_armed() and probe.text == "Delete", "button didn't reset after confirming")

	probe.pressed.emit()
	await get_tree().create_timer(0.8).timeout
	_check(not probe.is_armed() and probe.text == "Delete", "armed button didn't revert after its timeout")
	_check(activations[0] == 1, "timeout fired the action")

	# Palette swap reaches the theme.
	UI.set_palette(UiPalette.ember())
	_check(get_tree().root.theme == UI.theme, "root theme not replaced on palette change")
	UI.set_palette(UiPalette.storm())
