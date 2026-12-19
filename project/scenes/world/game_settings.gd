class_name GameSettings
extends CanvasLayer
## The settings of this world, as opposed to those of the player's game (SettingsMenu): opened with
## "game_settings" (N) while playing. The world runs on behind it, so changes to the weather can be
## watched. Everything here is saved with the world.
##
## Multiplayer: whoever hosts the world decides; for the others the panel only shows.

## Sliders of the weather tab: key in Weather.choices -> [title, names from low to high].
const SLIDERS := {
	"storms": ["Storm frequency", ["None", "Rare", "Occasional", "Frequent", "Everywhere"]],
	"intensity": ["Storm intensity", ["Gentle", "Light", "Moderate", "Heavy", "Violent"]],
	"clouds": ["Cloud cover", ["Clear", "Scattered", "Broken", "Cloudy", "Overcast"]],
	"wind": ["Wind strength", ["Still", "Breeze", "Fresh", "Strong", "Gale"]],
}
const COMPASS: Array[String] = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]

## The player wants the multiplayer page.
signal multiplayer_requested

@export var weather: Weather
var player: Player
## Returns the lines of the general tab as [title, text] pairs. Set by the world.
var world_facts := Callable()
## Time of day 0..1 (0 = midnight): read and set it. Set by the world.
var get_time := Callable()
var set_time := Callable()

var _root: Control
var _automatic: CheckBox
var _sliders := {}      # key -> HSlider
var _names := {}        # key -> Label with the value
var _now: Label
var _time: HSlider
var _host_note: Label
var _time_name: Label
var _time_held := false
var _facts: GridContainer
var _since := 0.0


func _ready() -> void:
	layer = 20
	visible = false
	_build()
	weather.settings_changed.connect(_show_weather)
	Net.changed.connect(_show_weather)
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_mouse())


func is_open() -> bool:
	return visible


func open() -> void:
	if visible:
		return
	visible = true
	player.active = false
	_show_weather()
	_refresh()
	UI.push_focus_scope(_root)
	_update_mouse()


func close() -> void:
	if not visible:
		return
	visible = false
	UI.pop_focus_scope(_root)
	UI.clear_focus()
	player.active = true
	player.update_mouse_mode()


func _update_mouse() -> void:
	if visible and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	if InputActions.triggered(event, &"game_settings"):
		if visible:
			close()
		elif player.active:
			open()
	elif visible and event.is_action_pressed(&"ui_cancel"):
		close()
	else:
		return
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_since += delta
	if visible and _since > 0.25:
		_refresh()


# ------------------------------------------------------------------ content

func _choose() -> void:
	var choices := {}
	for key: String in _sliders:
		choices[key] = (_sliders[key] as HSlider).value
	weather.choose(_automatic.button_pressed, choices)   # shows the new settings as well


func _show_weather() -> void:
	_automatic.set_pressed_no_signal(weather.automatic)
	var allowed := Net.is_authority()
	_automatic.disabled = not allowed
	_time.editable = allowed
	_host_note.visible = not allowed
	# Natural: the sliders show what the weather around the player is like right now, so setting
	# it by hand starts from there.
	var shown := weather.natural_choices() if weather.automatic else weather.choices
	for key: String in _sliders:
		var slider: HSlider = _sliders[key]
		slider.set_value_no_signal(float(shown[key]))
		slider.editable = allowed and not weather.automatic
		slider.modulate.a = 1.0 if slider.editable else 0.4
		var steps: Array = SLIDERS[key][1]
		(_names[key] as Label).text = steps[roundi(slider.value * (steps.size() - 1))]
		(_names[key] as Label).modulate.a = slider.modulate.a


func _refresh() -> void:
	_since = 0.0
	var here := weather.here
	var speed := here.wind.length()
	var blowing := "Calm" if speed < 0.5 else "Wind %d km/h from the %s" % [roundi(speed * 3.6), _compass(-here.wind)]
	_now.text = "%s  ·  %s  ·  Clouds %d%%" % [Weather.describe(here), blowing, roundi(here.cloud * 100.0)]
	if weather.automatic:
		_show_weather()
	if get_time.is_valid() and not _time_held:
		_time.set_value_no_signal(float(get_time.call()) * 24.0)
	_time_name.text = _clock_text(_time.value)
	var facts: Array = world_facts.call() if world_facts.is_valid() else []
	while _facts.get_child_count() < facts.size() * 2:
		var label := Label.new()
		label.theme_type_variation = &"Caption" if _facts.get_child_count() % 2 == 0 else &"Body"
		_facts.add_child(label)
	for i in facts.size():
		(_facts.get_child(i * 2) as Label).text = facts[i][0]
		(_facts.get_child(i * 2 + 1) as Label).text = facts[i][1]


static func _clock_text(hours: float) -> String:
	var minutes := roundi(hours * 60.0) % 1440
	return "%02d:%02d" % [minutes / 60, minutes % 60]


## Name of a direction at the player's place. `toward`: x, z along the map.
func _compass(toward: Vector2) -> String:
	var north := weather.north()
	return COMPASS[posmod(roundi(north.angle_to(toward) / (TAU / 8.0)), 8)]


# ------------------------------------------------------------------ construction

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TitleBlock"
	panel.custom_minimum_size = Vector2(620, 0)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 40)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_root.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 14)
	panel.add_child(column)
	var title := Label.new()
	title.text = "Game Settings"
	title.theme_type_variation = &"Heading"
	column.add_child(title)
	var tabs := TabContainer.new()
	column.add_child(tabs)
	_build_weather(_add_tab(tabs, "Environment"))
	_build_general(_add_tab(tabs, "General"))
	var multiplayer_button := UiButton.new()
	multiplayer_button.text = "Multiplayer"
	multiplayer_button.tooltip_text = "Host this world or another one, or join a friend."
	multiplayer_button.activated.connect(func() -> void:
		close()
		multiplayer_requested.emit())
	column.add_child(multiplayer_button)
	var button := UiButton.new()
	button.text = "Close"
	button.activated.connect(close)
	column.add_child(button)


func _add_tab(tabs: TabContainer, title: String) -> VBoxContainer:
	var page := VBoxContainer.new()
	page.name = title
	page.add_theme_constant_override(&"separation", 14)
	page.custom_minimum_size = Vector2(580, 380)
	tabs.add_child(page)
	return page


func _build_weather(page: VBoxContainer) -> void:
	_now = Label.new()
	_now.theme_type_variation = &"Body"
	page.add_child(_now)
	_host_note = Label.new()
	_host_note.theme_type_variation = &"Caption"
	_host_note.text = "Only the host can change these."
	_host_note.visible = false
	page.add_child(_host_note)
	_automatic = CheckBox.new()
	_automatic.text = "Natural weather"
	_automatic.toggled.connect(func(_on: bool) -> void: _choose())
	page.add_child(_automatic)
	for key: String in SLIDERS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 16)
		page.add_child(row)
		var label := Label.new()
		label.text = SLIDERS[key][0]
		label.custom_minimum_size = Vector2(180, 0)
		row.add_child(label)
		var slider := HSlider.new()
		slider.max_value = 1.0
		slider.step = 0.05
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.value_changed.connect(func(_v: float) -> void: _choose())
		row.add_child(slider)
		var value := Label.new()
		value.custom_minimum_size = Vector2(120, 0)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(value)
		_sliders[key] = slider
		_names[key] = value
	var note := Label.new()
	note.theme_type_variation = &"Caption"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.text = "Natural weather varies by region: long calm spells, passing showers and periods of heavy storms. The sliders show the weather around you; clear the box to set it yourself. Changes develop over about a minute."
	page.add_child(note)
	# The time of day. Setting an earlier time moves on to that time tomorrow, so the world's
	# clock only ever runs forward.
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	page.add_child(row)
	var label := Label.new()
	label.text = "Time of day"
	label.custom_minimum_size = Vector2(180, 0)
	row.add_child(label)
	_time = HSlider.new()
	_time.max_value = 24.0
	_time.step = 0.25
	_time.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_time.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_time.drag_started.connect(func() -> void: _time_held = true)
	_time.drag_ended.connect(func(changed: bool) -> void:
		_time_held = false
		if changed:
			_apply_time())
	_time.value_changed.connect(func(value: float) -> void:
		_time_name.text = _clock_text(value)
		if not _time_held:
			_apply_time())
	row.add_child(_time)
	_time_name = Label.new()
	_time_name.custom_minimum_size = Vector2(120, 0)
	_time_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_time_name)


func _apply_time() -> void:
	if set_time.is_valid():
		set_time.call(fposmod(_time.value / 24.0, 1.0))


func _build_general(page: VBoxContainer) -> void:
	_facts = GridContainer.new()
	_facts.columns = 2
	_facts.add_theme_constant_override(&"h_separation", 28)
	_facts.add_theme_constant_override(&"v_separation", 10)
	page.add_child(_facts)
