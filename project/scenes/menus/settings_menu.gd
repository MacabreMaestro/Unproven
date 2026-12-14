extends UiPage
## Settings: one tab per category. Switching tabs is instant (no fade); leaving the page fades.
## Add a setting: add a row in the tab's _build_*() using the _add_* helpers below; the
## value lives in Settings.DEFAULTS and is applied by Settings._apply().

const QUALITY_LABELS := ["Low", "Medium", "High", "Ultra"]
const PALETTE_LABELS := {"storm": "Storm (default)", "ember": "Ember", "high_contrast": "High contrast"}

@onready var _tabs: TabContainer = %Tabs
@onready var _back: UiButton = %Back


func _ready() -> void:
	super()
	_back.activated.connect(go_back)
	_build_general(_add_tab("General"))
	_build_audio(_add_tab("Audio"))
	_build_graphics(_add_tab("Graphics"))
	_build_controls(_add_tab("Controls"))
	_build_gameplay(_add_tab("Gameplay"))
	_build_accessibility(_add_tab("Accessibility"))
	_tabs.current_tab = 0


func go_back() -> void:
	Settings.save()
	super()


# ------------------------------------------------------------------ tabs

func _build_general(page: VBoxContainer) -> void:
	_add_section(page, "Diagnostics")
	var bench := UiButton.new()
	bench.text = "Performance Benchmark"
	bench.requires_confirmation = true
	bench.tooltip_text = "Drops ~1000 physics cubes and shows FPS / physics timing. Esc returns."
	bench.custom_minimum_size = Vector2(460, 0)
	bench.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bench.alignment = HORIZONTAL_ALIGNMENT_LEFT
	bench.activated.connect(Game.open_benchmark)
	page.add_child(bench)
	_add_note(page, "Loads a stress scene: 1000 rigid cubes simulated by the C++ Jolt core.")
	_add_toggle(page, "Show FPS / debug overlay (F3)", "interface", "show_debug_overlay")


func _build_audio(page: VBoxContainer) -> void:
	_add_section(page, "Volume")
	for bus: String in ["Master", "Music", "SFX", "UI"]:
		_add_slider(page, bus, "audio", bus)


func _build_graphics(page: VBoxContainer) -> void:
	_add_section(page, "Display")
	_add_toggle(page, "Fullscreen", "display", "fullscreen")
	_add_toggle(page, "V-Sync", "display", "vsync")
	_add_section(page, "Quality")
	var keys: Array = []
	keys.assign(Settings.QUALITY_TIERS)
	_add_choice(page, "Graphics quality", "graphics", "quality", keys, QUALITY_LABELS)
	_add_note(page, "High: soft shadows, SSAO + SSIL, volumetric fog.  Ultra adds SDFGI global illumination.")


func _build_controls(page: VBoxContainer) -> void:
	_add_section(page, "Key bindings")
	_add_note(page, "Rebinding arrives with the player milestone. Current bindings:")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 48)
	grid.add_theme_constant_override(&"v_separation", 6)
	page.add_child(grid)
	for action: StringName in InputMap.get_actions():
		if str(action).begins_with("ui_"):
			continue
		var events := InputMap.action_get_events(action)
		if events.is_empty():
			continue
		var name_label := Label.new()
		name_label.text = str(action).capitalize()
		grid.add_child(name_label)
		var key_label := Label.new()
		key_label.theme_type_variation = &"Body"
		key_label.text = ", ".join(events.map(func(e: InputEvent) -> String:
			return e.as_text().trim_suffix(" (Physical)")))
		grid.add_child(key_label)


func _build_gameplay(page: VBoxContainer) -> void:
	_add_section(page, "Gameplay")
	_add_note(page, "Gameplay options (difficulty, storm intensity, autosave) arrive with the world milestone.")


func _build_accessibility(page: VBoxContainer) -> void:
	_add_section(page, "Interface")
	_add_choice(page, "Colour scheme", "interface", "palette",
		PALETTE_LABELS.keys(), PALETTE_LABELS.values())
	var scales: Array = []
	scales.assign(Settings.UI_SCALES)
	_add_choice(page, "Interface scale", "interface", "ui_scale", scales,
		scales.map(func(s: float) -> String: return "%d%%" % roundi(s * 100.0)))


# ------------------------------------------------------------------ row helpers

func _add_tab(title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tabs.add_child(scroll)
	var page := VBoxContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override(&"separation", 14)
	scroll.add_child(page)
	return page


func _add_section(page: VBoxContainer, title: String) -> void:
	var label := Label.new()
	label.text = title
	label.theme_type_variation = &"Heading"
	label.add_theme_font_size_override(&"font_size", UI.palette.font(30))
	label.add_theme_color_override(&"font_color", UI.palette.highlight)
	page.add_child(label)


func _add_note(page: VBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"Body"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(label)


func _row(page: VBoxContainer, label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 24)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(340, 0)
	row.add_child(label)
	page.add_child(row)
	return row


func _add_toggle(page: VBoxContainer, label_text: String, section: String, key: String) -> void:
	var check := CheckButton.new()
	check.text = label_text
	check.button_pressed = bool(Settings.get_value(section, key))
	check.toggled.connect(func(on: bool) -> void: Settings.set_value(section, key, on))
	check.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	page.add_child(check)


func _add_slider(page: VBoxContainer, label_text: String, section: String, key: String) -> void:
	var row := _row(page, label_text)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	slider.custom_minimum_size = Vector2(420, 32)
	slider.value = float(Settings.get_value(section, key))
	var readout := Label.new()
	readout.theme_type_variation = &"Body"
	readout.custom_minimum_size = Vector2(80, 0)
	readout.text = "%d%%" % roundi(slider.value * 100.0)
	slider.value_changed.connect(func(v: float) -> void:
		readout.text = "%d%%" % roundi(v * 100.0)
		Settings.set_value(section, key, v, false))
	slider.drag_ended.connect(func(_changed: bool) -> void: Settings.save())
	row.add_child(slider)
	row.add_child(readout)


func _add_choice(page: VBoxContainer, label_text: String, section: String, key: String,
		values: Array, labels: Array) -> void:
	var row := _row(page, label_text)
	var option := OptionButton.new()
	option.custom_minimum_size = Vector2(320, 0)
	for i in values.size():
		option.add_item(str(labels[i]), i)
	var current: Variant = Settings.get_value(section, key)
	option.selected = maxi(0, values.find(current))
	option.item_selected.connect(func(index: int) -> void:
		Settings.set_value(section, key, values[index]))
	row.add_child(option)
