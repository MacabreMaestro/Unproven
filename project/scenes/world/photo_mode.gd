class_name PhotoMode
extends Node
## A free camera for looking around and taking pictures: flies through everything, under water
## too, while the character stays where it is. All other interface is hidden. Its panel
## (InputActions "photo_panel") sets the time of day, weather, filter and more; those only change
## what you see and end with photo mode.
##
## Panel shown: the mouse is free, hold "photo_look" to look around. Hidden: the mouse looks.

signal toggled(on: bool)

const SPEED := 12.0              # m/s; the two speed controls multiply it
const FAST := 6.0
const FASTER := 40.0
const FASTEST := 400.0
const LOWEST := -500.0
const HIGHEST := 60000.0
const PICTURES := "user://pictures"
const CLOUDS := 0.35             # LightingRig.cloudiness when the weather is left as it is
## Weather: [label, storm look 0..1, fog 0..1, clouds 0..1]. The first leaves it as it is.
const WEATHER: Array[Array] = [["As it is", -1.0, 0.0, CLOUDS], ["Clear", 0.0, 0.0, 0.1], ["Cloudy", 0.0, 0.0, 0.75],
	["Fog", 0.15, 1.0, 0.8], ["Rain", 0.55, 0.0, 1.0], ["Storm", 1.0, 0.0, 1.0]]
## Filters: name -> shader parameters (photo_filter.gdshader). Anything left out is neutral.
const FILTERS := {
	"None": {},
	"Vivid": {"saturation": 1.35, "contrast": 1.1},
	"Warm": {"tint": Vector3(1.08, 1.0, 0.88), "saturation": 1.08},
	"Cold": {"tint": Vector3(0.9, 0.99, 1.1), "saturation": 0.9},
	"Film": {"saturation": 0.82, "contrast": 1.06, "lift": 0.04, "tint": Vector3(1.04, 1.0, 0.94), "vignette": 0.45, "grain": 0.05},
	"Black and white": {"saturation": 0.0, "contrast": 1.18, "vignette": 0.3},
}
const _NEUTRAL := {"saturation": 1.0, "contrast": 1.0, "tint": Vector3.ONE, "lift": 0.0, "vignette": 0.0, "grain": 0.0}

@export var player: Player
@export var storm: Storm
@export var weather: WeatherEffects
@export var lighting: LightingRig
@export var view: WorldView
@export var hud: Hud
@export var build_tool: BuildTool
@export var physics_world: UnpPhysicsWorld

var active := false
var camera: Camera3D
## Time of day to show instead of the world's (0..1), or -1.
var time_override := -1.0
## True while the world stands still.
var frozen := false
## Half the side of the world (m): the camera stays inside.
var world_half_size := 100000.0

var _yaw := 0.0
var _pitch := 0.0
var _layer: CanvasLayer
var _panel: PanelContainer
var _hint: PanelContainer
var _hint_label: Label
var _filter: ColorRect
var _controls := {}    # name -> the panel's control


func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "PhotoCamera"
	camera.near = player.camera.near
	camera.far = player.camera.far
	add_child(camera)
	var filter_layer := CanvasLayer.new()
	filter_layer.layer = 2
	add_child(filter_layer)
	_filter = ColorRect.new()
	_filter.set_anchors_preset(Control.PRESET_FULL_RECT)
	_filter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = preload("res://assets/shaders/photo_filter.gdshader")
	_filter.material = material
	_filter.visible = false
	filter_layer.add_child(_filter)
	_build_panel()
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_interface())
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "controls":
			_refresh_hint())


func toggle() -> void:
	if active:
		leave()
	else:
		enter()


func enter() -> void:
	if active:
		return
	active = true
	camera.global_transform = player.camera.global_transform
	_yaw = player.yaw
	_pitch = player.pitch
	player.active = false
	build_tool.active = false
	hud.visible = false
	_panel.visible = true
	_reset_controls()
	camera.make_current()
	_update_interface()
	toggled.emit(true)


func leave() -> void:
	if not active:
		return
	active = false
	_reset_controls()
	player.active = true
	player.camera.make_current()
	build_tool.active = true
	hud.visible = true
	_update_interface()
	player.update_mouse_mode()
	toggled.emit(false)


## The scene's origin moved (WorldView.origin_shifted).
func shift(offset: Vector3) -> void:
	camera.global_position += offset


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	if InputActions.triggered(event, &"photo_mode"):
		toggle()
	elif not active:
		return
	elif InputActions.triggered(event, &"photo_panel"):
		_panel.visible = not _panel.visible
		_update_interface()
	elif InputActions.triggered(event, &"photo_capture"):
		take_picture()
	elif event is InputEventMouseMotion and (not _panel.visible or Input.is_action_pressed(&"photo_look")):
		var turn := player.mouse_turn(event, camera.fov)
		_yaw = wrapf(_yaw + turn.x, -PI, PI)
		_pitch = clampf(_pitch + turn.y, deg_to_rad(-89.9), deg_to_rad(89.9))
	else:
		return
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not active:
		return
	camera.rotation = Vector3(_pitch, _yaw, 0.0)
	if Game.state != Game.State.IN_GAME:
		return
	var flat := Input.get_vector(&"fly_left", &"fly_right", &"fly_forward", &"fly_back")
	var direction := camera.global_basis * Vector3(flat.x, 0.0, flat.y) + Vector3.UP * Input.get_axis(&"fly_down", &"fly_up")
	fly(direction.limit_length(1.0) * speed() * delta)


func speed() -> float:
	var fast := Input.is_action_pressed(&"fly_fast")
	var faster := Input.is_action_pressed(&"fly_faster")
	return SPEED * (FASTEST if fast and faster else (FASTER if faster else (FAST if fast else 1.0)))


## Moves the camera. It goes through everything, but not out of the world.
func fly(movement: Vector3) -> void:
	var at := camera.global_position + movement
	var world := physics_world.to_world(at)
	at.x += clampf(world[0], -world_half_size, world_half_size) - world[0]
	at.z += clampf(world[2], -world_half_size, world_half_size) - world[2]
	at.y = clampf(at.y, LOWEST, HIGHEST)
	camera.global_position = at


## Saves what the camera sees, without the panel, in the pictures folder. Returns the file's path.
func take_picture() -> String:
	_layer.visible = false
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	_update_interface()
	DirAccess.make_dir_recursive_absolute(PICTURES)
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-")
	var path := PICTURES.path_join("%s.png" % stamp)
	var n := 2
	while FileAccess.file_exists(path):
		path = PICTURES.path_join("%s (%d).png" % [stamp, n])
		n += 1
	var err := image.save_png(path) if image else ERR_CANT_CREATE
	_say("Picture saved" if err == OK else "Couldn't save the picture (%s)" % error_string(err))
	return path if err == OK else ""


func _say(text: String) -> void:
	var label: Label = _controls.message
	label.text = text
	label.visible = true
	(_controls.message_timer as Timer).start(3.0)


func _update_interface() -> void:
	var playing := Game.state == Game.State.IN_GAME
	_layer.visible = active and playing
	_hint.visible = _panel.visible
	if active and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if playing and not _panel.visible else Input.MOUSE_MODE_VISIBLE


# ------------------------------------------------------------------ what the panel changes

func set_weather(index: int) -> void:
	var entry: Array = WEATHER[index]
	storm.look_override = entry[1]
	view.fog = entry[2]
	lighting.cloudiness = entry[3]


func set_filter(filter_name: String) -> void:
	var material := _filter.material as ShaderMaterial
	for parameter: String in _NEUTRAL:
		material.set_shader_parameter(parameter, FILTERS[filter_name].get(parameter, _NEUTRAL[parameter]))
	_filter.visible = active and filter_name != "None"


## Stops blocks, the storm, the rain and the clock where they are.
func set_frozen(on: bool) -> void:
	frozen = on
	physics_world.simulating = not on
	storm.set_physics_process(not on)
	weather.set_frozen(on)


func _show_character(on: bool) -> void:
	player.show_body(active and on, on)


func _reset_controls() -> void:
	(_controls.time as HSlider).value = lighting.time_of_day * 24.0
	(_controls.follow_time as CheckButton).button_pressed = true
	time_override = -1.0
	(_controls.weather as OptionButton).select(0)
	set_weather(0)
	(_controls.filter as OptionButton).select(0)
	set_filter("None")
	(_controls.exposure as HSlider).value = 0.0
	(_controls.fov as HSlider).value = float(Settings.get_value("gameplay", "fov"))
	(_controls.freeze as CheckButton).button_pressed = false
	(_controls.hide as CheckButton).button_pressed = false
	_show_character(true)


# ------------------------------------------------------------------ panel

func _build_panel() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 10
	_layer.visible = false
	add_child(_layer)
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"TextBlock"
	_panel.custom_minimum_size = Vector2(460, 0)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 28)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_layer.add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	_panel.add_child(column)
	var title := Label.new()
	title.text = "Photo mode"
	title.theme_type_variation = &"Heading"
	title.add_theme_font_size_override(&"font_size", 30)
	column.add_child(title)

	var follow := _add_switch(column, "follow_time", "Follow the world's time", func(on: bool) -> void:
		time_override = -1.0 if on else (_controls.time as HSlider).value / 24.0)
	_add_slider(column, "time", "Time of day", 0.0, 24.0, 0.05,
		func(v: float) -> String: return "%02d:%02d" % [int(v) % 24, int(fmod(v, 1.0) * 60.0)],
		func(v: float) -> void:
			time_override = v / 24.0
			follow.set_pressed_no_signal(false))
	_add_choice(column, "weather", "Weather", WEATHER.map(func(w: Array) -> String: return w[0]), set_weather)
	_add_choice(column, "filter", "Filter", FILTERS.keys(), func(index: int) -> void: set_filter(FILTERS.keys()[index]))
	_add_slider(column, "exposure", "Brightness", -2.0, 2.0, 0.1,
		func(v: float) -> String: return "%+.1f" % v,
		func(v: float) -> void: lighting.set_exposure(pow(2.0, v)))
	_add_slider(column, "fov", "Field of view", 10.0, 110.0, 1.0,
		func(v: float) -> String: return "%d°" % roundi(v),
		func(v: float) -> void: camera.fov = v)
	_add_switch(column, "freeze", "Freeze the world", set_frozen)
	_add_switch(column, "hide", "Hide the character", func(on: bool) -> void: _show_character(not on))
	_add_button(column, "Take a picture", func() -> void: take_picture())
	_add_button(column, "Open the pictures folder", func() -> void:
		DirAccess.make_dir_recursive_absolute(PICTURES)
		OS.shell_open(ProjectSettings.globalize_path(PICTURES)))

	var message := Label.new()
	message.theme_type_variation = &"Body"
	message.visible = false
	column.add_child(message)
	_controls.message = message
	var timer := Timer.new()
	timer.one_shot = true
	timer.timeout.connect(func() -> void: message.visible = false)
	add_child(timer)
	_controls.message_timer = timer

	_hint = PanelContainer.new()
	_hint.theme_type_variation = &"TextBlock"
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_label = Label.new()
	_hint_label.theme_type_variation = &"Caption"
	_hint.add_child(_hint_label)
	_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 28)
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_layer.add_child(_hint)
	_refresh_hint()


func _refresh_hint() -> void:
	var keys: Array = [&"fly_forward", &"fly_left", &"fly_back", &"fly_right", &"fly_down", &"fly_up", &"fly_fast", &"fly_faster",
		&"photo_look", &"photo_panel", &"photo_capture", &"photo_mode"].map(
		func(a: StringName) -> String: return InputActions.text(a))
	_hint_label.text = ("%s %s %s %s: Fly  ·  %s / %s: Down, up  ·  %s, %s or both: Faster\n"
		+ "%s (hold): Look around  ·  %s: Show or hide this  ·  %s: Picture  ·  %s: Leave photo mode") % keys


## Nothing in the panel takes the keyboard: the keys fly the camera.
func _row(column: VBoxContainer, title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	column.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(140, 0)
	row.add_child(label)
	return row


func _add_slider(column: VBoxContainer, id: String, title: String, low: float, high: float, step: float,
		format: Callable, changed: Callable) -> void:
	var row := _row(column, title)
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.focus_mode = Control.FOCUS_NONE
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var value := Label.new()
	value.custom_minimum_size = Vector2(64, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.text = format.call(slider.value)
	row.add_child(value)
	slider.value_changed.connect(func(v: float) -> void:
		value.text = format.call(v)
		changed.call(v))
	_controls[id] = slider


func _add_choice(column: VBoxContainer, id: String, title: String, items: Array, changed: Callable) -> void:
	var row := _row(column, title)
	var choice := OptionButton.new()
	for item: String in items:
		choice.add_item(item)
	choice.focus_mode = Control.FOCUS_NONE
	choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice.item_selected.connect(changed)
	row.add_child(choice)
	_controls[id] = choice


func _add_switch(column: VBoxContainer, id: String, title: String, changed: Callable) -> CheckButton:
	var button := CheckButton.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	button.toggled.connect(changed)
	column.add_child(button)
	_controls[id] = button
	return button


func _add_button(column: VBoxContainer, title: String, pressed: Callable) -> void:
	var button := Button.new()
	button.theme_type_variation = &"SmallButton"
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(pressed)
	column.add_child(button)
