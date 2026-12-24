class_name GameSettings
extends CanvasLayer
## The settings of this world, as opposed to those of the player's game (SettingsMenu): opened with
## "game_settings" (N) while playing. The world runs on behind it, so changes to the weather can be
## watched. Everything here is saved with the world.
##
## Each part of the weather follows the world (the box "Default") or what is set here, which then
## forms around the player (Weather.choose). Multiplayer: everyone sets their own weather, only the
## host the time.

## Sliders of the environment tab: key of Weather.KEYS -> title.
const SLIDERS := {"cloud": "Cloud cover", "rain": "Rain intensity", "fog": "Fog intensity", "wind": "Wind strength", "heading": "Wind direction"}
const COMPASS: Array[String] = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

## The player wants the multiplayer page.
signal multiplayer_requested

@export var weather: Weather
var player: Player
## Returns the lines of the about tab as [title, text] pairs. Set by the world.
var world_facts := Callable()
## Time of day 0..1 (0 = midnight): read and set it. Set by the world.
var get_time := Callable()
var set_time := Callable()
## Whether the sun stands still, and setting that.
var is_time_held := Callable()
var hold_time := Callable()

var _root: Control
var _sliders := {}      # key -> HSlider
var _defaults := {}     # key -> CheckBox
var _names := {}        # key -> Label with the value
var _now: Label
var _time: HSlider
var _host_note: Label
var _time_name: Label
var _time_dragged := false
var _time_hold: CheckBox
var _facts: GridContainer
var _since := 0.0
var _server_options := {}   # WorldShare key -> CheckBox
var _server_note: Label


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

func _show_weather() -> void:
	var allowed := Net.is_authority()
	_time.editable = allowed
	_time_hold.disabled = not allowed
	_host_note.visible = not allowed
	var readings := weather.readings()
	for key: String in _sliders:
		var by_hand := weather.choices.has(key)
		var slider: HSlider = _sliders[key]
		slider.set_value_no_signal(float(weather.choices.get(key, readings[key])))
		slider.editable = by_hand
		slider.modulate.a = 1.0 if by_hand else 0.4
		(_defaults[key] as CheckBox).set_pressed_no_signal(not by_hand)
		(_names[key] as Label).text = value_text(key, slider.value)


static func value_text(key: String, value: float) -> String:
	if key == "heading":
		return "%s  %d°" % [compass_name(value), roundi(value * 360.0) % 360]
	return "%d %%" % roundi(value * 100.0)


## Name of a direction: a share of the compass, 0 north, 0.25 east.
static func compass_name(share: float) -> String:
	return COMPASS[posmod(roundi(share * 8.0), 8)]


func _refresh() -> void:
	_since = 0.0
	var here := weather.here
	var speed := here.wind.length()
	var blowing := "Calm" if speed < 0.5 else "Wind %d km/h from %s" % [roundi(speed * 3.6), compass_name(weather.readings().heading)]
	_now.text = "%s  ·  %s" % [Weather.describe(here), blowing]
	_show_weather()
	if get_time.is_valid() and not _time_dragged:
		_time.set_value_no_signal(float(get_time.call()) * 24.0)
	if is_time_held.is_valid():
		_time_hold.set_pressed_no_signal(is_time_held.call())
	_time_name.text = _clock_text(_time.value)
	_show_server_options()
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


# ------------------------------------------------------------------ construction

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TitleBlock"
	panel.custom_minimum_size = Vector2(700, 0)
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
	_build_about(_add_tab(tabs, "About"))
	var multiplayer_button := UiButton.new()
	multiplayer_button.text = "Multiplayer"
	multiplayer_button.tooltip_text = "Host this world or another, or join a server."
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
	page.custom_minimum_size = Vector2(660, 380)
	tabs.add_child(page)
	return page


func _build_weather(page: VBoxContainer) -> void:
	var reset := UiButton.new()
	reset.text = "Reset to Defaults"
	reset.tooltip_text = "Restores the world's own weather and time of day."
	reset.activated.connect(reset_environment)
	page.add_child(reset)
	_now = Label.new()
	_now.theme_type_variation = &"Body"
	page.add_child(_now)
	for key: String in SLIDERS:
		var slider := HSlider.new()
		slider.max_value = 1.0
		slider.step = 0.01
		slider.value_changed.connect(func(value: float) -> void: weather.choose({key: value}))
		var default := CheckBox.new()
		default.text = "Default"
		default.tooltip_text = "Use the world's own weather. Clear to set a value manually."
		default.toggled.connect(func(on: bool) -> void: weather.choose({key: null if on else slider.value}))
		_sliders[key] = slider
		_defaults[key] = default
		_names[key] = _add_row(page, SLIDERS[key], slider, default)
	var note := Label.new()
	note.theme_type_variation = &"Caption"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.text = "By default, the weather follows the local climate and the sliders show current conditions. Manual settings take effect within seconds over an area a few kilometres wide that moves with you; elsewhere the world keeps its own weather."
	page.add_child(note)
	_time = HSlider.new()
	_time.max_value = 24.0
	_time.step = 0.25
	_time.drag_started.connect(func() -> void: _time_dragged = true)
	_time.drag_ended.connect(func(_changed: bool) -> void:
		_time_dragged = false
		_apply_time())
	_time.value_changed.connect(func(value: float) -> void:
		_time_name.text = _clock_text(value)
		_apply_time())
	_time_hold = CheckBox.new()
	_time_hold.text = "Override"
	_time_hold.tooltip_text = "Holds the time of day at the set value. Everything else continues."
	_time_hold.toggled.connect(func(on: bool) -> void:
		if hold_time.is_valid():
			hold_time.call(on))
	_time_name = _add_row(page, "Time of day", _time, _time_hold)
	_host_note = Label.new()
	_host_note.theme_type_variation = &"Caption"
	_host_note.text = "Only the host can change the time."
	_host_note.visible = false
	page.add_child(_host_note)


## A title, a slider, its value and a box to tick. Returns the value's label.
func _add_row(page: VBoxContainer, title: String, slider: HSlider, box: CheckBox) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	page.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(170, 0)
	row.add_child(label)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var value := Label.new()
	value.custom_minimum_size = Vector2(90, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value)
	box.custom_minimum_size = Vector2(120, 0)
	row.add_child(box)
	return value


func _apply_time() -> void:
	if set_time.is_valid():
		set_time.call(fposmod(_time.value / 24.0, 1.0))


## The weather follows the world again, and the time runs on (if it is this player's to change).
func reset_environment() -> void:
	var changes := {}
	for key: String in SLIDERS:
		changes[key] = null
	weather.choose(changes)
	if Net.is_authority() and hold_time.is_valid():
		hold_time.call(false)
	_refresh()


## What is shown while playing. (The rules of the world, such as damage, will go here as they come.)
func _build_general(page: VBoxContainer) -> void:
	var waypoints := CheckBox.new()
	waypoints.text = "Show waypoints"
	waypoints.tooltip_text = "Show the waypoints placed on the map in the world, with their distances. They always show on the map."
	waypoints.button_pressed = bool(Settings.get_value("interface", "show_waypoints"))
	waypoints.toggled.connect(func(on: bool) -> void: Settings.set_value("interface", "show_waypoints", on))
	page.add_child(waypoints)
	var vehicles := CheckBox.new()
	vehicles.text = "Show vehicles on the map"
	vehicles.tooltip_text = "Mark every vehicle on the map, and each of its moving bodies where they are apart from it."
	vehicles.button_pressed = bool(Settings.get_value("interface", "show_vehicles_on_map"))
	vehicles.toggled.connect(func(on: bool) -> void: Settings.set_value("interface", "show_vehicles_on_map", on))
	page.add_child(vehicles)
	var heading := Label.new()
	heading.text = "Server"
	heading.theme_type_variation = &"Body"
	heading.add_theme_color_override(&"font_color", UI.palette.highlight)
	page.add_child(heading)
	for option: Array in [["global_chat", "Global chat", "Everyone in this world can write in the Global tab of the chat. Local chat always works."],
			["overhead", "Names and chat over players", "Show the names of other players over their heads, and what they say in Local chat. Off: only the name of the player you look at shows, under the crosshair."]]:
		var box := CheckBox.new()
		box.text = option[1]
		box.tooltip_text = option[2]
		box.toggled.connect(func(on: bool) -> void: Net.set_server_option(option[0], on))
		page.add_child(box)
		_server_options[option[0]] = box
	_server_note = Label.new()
	_server_note.theme_type_variation = &"Caption"
	_server_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_server_note)


func _show_server_options() -> void:
	var share: Dictionary = Net.world.share if Net.world else {}
	for key: String in _server_options:
		var box: CheckBox = _server_options[key]
		box.set_pressed_no_signal(bool(share.get(key, true)))
		box.disabled = not Net.can_manage() or share.is_empty()
	_server_note.text = "These apply when the world is open to others; admins of the server can change them." if share.is_empty() or not Net.is_online() \
		else "" if Net.can_manage() else "Only admins of the server can change these."


func _build_about(page: VBoxContainer) -> void:
	_facts = GridContainer.new()
	_facts.columns = 2
	_facts.add_theme_constant_override(&"h_separation", 28)
	_facts.add_theme_constant_override(&"v_separation", 10)
	page.add_child(_facts)
