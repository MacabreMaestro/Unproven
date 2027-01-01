class_name PhotoMode
extends Node
## A camera for looking around and taking pictures: flies through everything but the ground, under
## water too. All other interface is hidden. It moves along with the character (falling, later riding) while the
## keys change where it is relative to them; "photo_detach" lets go, and it flies on its own.
## Opening it pauses the world; "photo_freeze" lets it run on and stops it again.
##
## Its panel ("photo_panel") sets the time of day, filter, field of view and more. Those only change
## what you see while photo mode is on, and are remembered until the game is closed.
##
## Panel shown: the mouse is free, hold "photo_look" to look around. Hidden: the mouse looks. The
## mouse wheel zooms (the field of view) unless it is over the panel.

signal toggled(on: bool)

const HELD: Array[StringName] = [&"fly_forward", &"fly_fast", &"fly_faster", &"photo_look"]
const SPEED := 12.0              # m/s; the two speed controls multiply it
const FAST := 6.0
const FASTER := 80.0
const FASTEST := 800.0
const SLOW := 0.15                # the slow control: on its own, and over the others
const OVER_GROUND := 0.3          # metres: the closest it comes to the ground
const HIGHEST := 35.0e6           # far enough to see the whole planet
const CALM_SPEED_UP_TO := 2000.0  # above this altitude it flies faster the higher it is
const RENDER_FRAMES := 24        # frames a larger picture is drawn for: light and shadows settle
const ZOOM_STEP := 1.1            # the field of view, narrower or wider for each step of the wheel
## Filters: name -> shader parameters (photo_filter.gdshader). Anything left out is neutral.
const FILTERS := {
	"None": {},
	"Vivid": {"saturation": 1.35, "contrast": 1.1},
	"Warm": {"tint": Vector3(1.08, 1.0, 0.88), "saturation": 1.08},
	"Cold": {"tint": Vector3(0.9, 0.99, 1.1), "saturation": 0.9},
	"Film": {"saturation": 0.82, "contrast": 1.06, "lift": 0.04, "tint": Vector3(1.04, 1.0, 0.94), "vignette": 0.45, "grain": 0.05},
	"Black and White": {"saturation": 0.0, "contrast": 1.18, "vignette": 0.3},
}
const _NEUTRAL := {"saturation": 1.0, "contrast": 1.0, "tint": Vector3.ONE, "lift": 0.0, "vignette": 0.0, "grain": 0.0}

static var _remembered := {}     # get_options() when photo mode was last left

@export var player: Player
@export var weather: Weather
@export var weather_effects: WeatherEffects
@export var lighting: LightingRig
@export var view: WorldView
@export var hud: Hud
@export var physics_world: UnpPhysicsWorld
@export var tracks: Tracks
@export var water_motion: WaterMotion

var active := false
var camera: Camera3D
## Time of day to show instead of the world's (0..1), or -1.
var time_override := -1.0
## True while the world stands still.
var frozen := false
## False: the camera moves along with the character.
var detached := false

var _yaw := 0.0      # as the player's: relative to the way up where the camera is
var _pitch := 0.0
var _layer: CanvasLayer
var _panel: PanelContainer
var _hint: PanelContainer
var _hint_label: Label
var _filter: ColorRect
var _controls := {}    # name -> the panel's control
var _followed := Vector3.ZERO   # where the character was last frame
var _saving := -1               # WorkerThreadPool task writing a picture, or -1
var _save_error := OK           # written by that task
var _picture: Image              # the one being saved, and where
var _picture_path := ""
var _taking := false
var _looking := false           # "photo_look" is held: the mouse is hidden and turns the camera
var _mouse_before := Vector2.ZERO   # where it was, to put it back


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
	set_options(_remembered)
	Game.state_changed.connect(func(_old: int, _new: int) -> void: _update_interface())
	Net.changed.connect(func() -> void:
		if frozen and Net.has_company():
			set_frozen(false))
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
	_followed = player.global_position
	_yaw = player.level_look().x
	_pitch = player.level_look().y
	player.active = false
	hud.visible = false
	camera.make_current()
	_apply_options()
	set_frozen(true)
	_update_interface()
	toggled.emit(true)


func leave() -> void:
	if not active:
		return
	active = false
	InputActions.let_go(HELD)
	_stop_looking()
	_remembered = get_options()
	_stop_effects()
	player.active = true
	player.camera.make_current()
	hud.visible = true
	_update_interface()
	player.update_mouse_mode()
	toggled.emit(false)


## The scene's origin moved (WorldView.origin_shifted).
func shift(move: Transform3D) -> void:
	camera.global_transform = move * camera.global_transform
	_followed = player.global_position   # the player has moved already


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME or Game.is_transitioning():
		return
	if active:
		InputActions.feed(event, HELD)
	if InputActions.triggered(event, &"photo_mode"):
		toggle()
	elif not active:
		return
	elif InputActions.triggered(event, &"photo_freeze"):
		set_frozen(not frozen)
		if not Net.has_company():   # a shared world goes on: nothing to say
			_say("Paused" if frozen else "Unpaused")
	elif InputActions.triggered(event, &"photo_look") and _panel.visible:
		if not _looking:   # as a switch, the second press ends it (_process)
			_start_looking()
	elif InputActions.triggered(event, &"photo_panel"):
		_stop_looking()
		_panel.visible = not _panel.visible
		_update_interface()
	elif InputActions.triggered(event, &"photo_capture"):
		take_picture()
	elif InputActions.triggered(event, &"photo_detach"):
		(_controls.follow as CheckButton).button_pressed = detached
	elif InputActions.triggered(event, &"photo_teleport"):
		bring_character()
	elif InputActions.triggered(event, &"photo_reset"):
		reset_view()
	elif event is InputEventMouseButton and event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		var fov := _controls.fov as HSlider   # it sets the camera's
		fov.value = clampf(fov.value * (1.0 / ZOOM_STEP if event.button_index == MOUSE_BUTTON_WHEEL_UP else ZOOM_STEP), fov.min_value, fov.max_value)
	elif event is InputEventMouseMotion and (not _panel.visible or _looking):
		var turn := player.mouse_turn(event, camera.fov)
		_yaw = wrapf(_yaw + turn.x, -PI, PI)
		_pitch = clampf(_pitch + turn.y, deg_to_rad(-89.9), deg_to_rad(89.9))
	else:
		return
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if _saving >= 0 and WorkerThreadPool.is_task_completed(_saving):
		_finish_saving()
	if not active:
		return
	if _looking and not InputActions.held(&"photo_look"):
		_stop_looking()
	if not detached:
		fly(player.global_basis.inverse() * (player.global_position - _followed))
	_followed = player.global_position
	_turn()
	if Game.state != Game.State.IN_GAME:
		return
	if Input.is_action_pressed(&"fly_back"):
		InputActions.let_go([&"fly_forward"])
	var flat := Vector2(Input.get_axis(&"fly_left", &"fly_right"), Input.get_action_strength(&"fly_back") - float(InputActions.held(&"fly_forward"))).limit_length()
	var direction := Basis.from_euler(Vector3(_pitch, _yaw, 0.0)) * Vector3(flat.x, 0.0, flat.y) + Vector3.UP * Input.get_axis(&"fly_down", &"fly_up")
	if direction != Vector3.ZERO:
		fly(direction.limit_length(1.0) * speed() * delta)
		_turn()


## The mouse disappears and can move on forever; afterwards it is back where it was.
func _start_looking() -> void:
	_looking = true
	_mouse_before = get_viewport().get_mouse_position()
	_update_interface()


func _stop_looking() -> void:
	if not _looking:
		return
	_looking = false
	InputActions.let_go([&"photo_look"])
	_update_interface()
	if active and _panel.visible and DisplayServer.get_name() != "headless":
		get_viewport().warp_mouse(_mouse_before)


func _turn() -> void:
	camera.global_basis = physics_world.get_upright(camera.global_position) * Basis.from_euler(Vector3(_pitch, _yaw, 0.0))


func speed() -> float:
	var fast := InputActions.held(&"fly_fast")
	var faster := InputActions.held(&"fly_faster")
	var times := FASTEST if fast and faster else (FASTER if faster else (FAST if fast else 1.0))
	if Input.is_action_pressed(&"fly_slow"):   # wins: a speed key bound to either Shift is held too
		times = SLOW
	return SPEED * maxf(1.0, physics_world.get_altitude(camera.global_position) / CALM_SPEED_UP_TO) * times


## Moves the camera: x, z over the ground, y up, whichever way up is there. It goes through
## everything but the ground, which it glides along, and all the way around the world.
func fly(movement: Vector3) -> void:
	var at := physics_world.move_over_ground(camera.global_position, movement)
	var world := physics_world.to_world(at)
	if world[1] > HIGHEST:
		at = physics_world.from_world(world[0], HIGHEST, world[2])
	if physics_world.get_height_above_ground(at) < OVER_GROUND:
		at = physics_world.put_on_ground(at, OVER_GROUND)
	camera.global_position = at


## Puts the character where the camera is (on the ground, if the camera is below it).
func bring_character() -> void:
	var at := camera.global_position
	var feet := at - physics_world.get_upright(at).y * Player.EYE_HEIGHT
	if physics_world.get_height_above_ground(feet) < 0.05:
		feet = physics_world.put_on_ground(feet, 0.05)
	player.spawn(feet, _yaw, _pitch)
	_followed = player.global_position
	_say("Character teleported")


## The camera back where it was when photo mode opened: at the character's view, looking where
## they look, with the field of view the game uses.
func reset_view() -> void:
	camera.global_transform = player.camera.global_transform
	_yaw = player.level_look().x
	_pitch = player.level_look().y
	_followed = player.global_position
	(_controls.fov as HSlider).value = player.normal_fov()
	_turn()
	_say("View reset")


## Saves what the camera sees, without the panel, in the pictures folder. Reading the picture back
## takes a moment; compressing it takes seconds, so that happens on another thread.
func take_picture() -> void:
	if _taking or _saving >= 0:
		return
	_taking = true
	Sounds.interface("ui_shutter")
	var height := int(Settings.get_value("graphics", "photo_height"))
	var screen := get_viewport().get_visible_rect().size
	var image: Image
	if height <= 0:
		_layer.visible = false
		await RenderingServer.frame_post_draw
		image = get_viewport().get_texture().get_image()
		_update_interface()
	else:
		_say("Rendering picture…")
		image = await _render(Vector2i(roundi(height * screen.x / screen.y / 2.0) * 2, height))
	_taking = false
	if image == null:
		_say("The picture could not be taken")
		return
	_say("Saving picture…")
	_picture = image
	_picture_path = Pictures.next_path()
	_saving = WorkerThreadPool.add_task(_write.bind(image, _picture_path), false, "Save picture")


## Draws the view again at another size, in a viewport of its own.
func _render(size: Vector2i) -> Image:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.world_3d = get_viewport().world_3d
	viewport.msaa_3d = get_viewport().msaa_3d
	viewport.screen_space_aa = get_viewport().screen_space_aa
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var eye := Camera3D.new()
	eye.near = camera.near
	eye.far = camera.far
	eye.fov = camera.fov
	viewport.add_child(eye)
	var filter := _filter.duplicate() as ColorRect
	viewport.add_child(filter)
	add_child(viewport)
	filter.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	eye.make_current()
	for i in RENDER_FRAMES:
		eye.global_transform = camera.global_transform
		await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	return image


func _write(image: Image, path: String) -> void:
	_save_error = Pictures.save(image, path)


func _finish_saving() -> void:
	WorkerThreadPool.wait_for_task_completion(_saving)
	_saving = -1
	if _save_error != OK:
		_say("The picture could not be saved (%s)" % error_string(_save_error))
	else:
		_say("Picture saved and copied to the clipboard" if Pictures.copy(_picture, _picture_path) else "Picture saved")
	_picture = null


func is_saving() -> bool:
	return _taking or _saving >= 0


## Leaving the world waits for a picture that is still being written.
func _exit_tree() -> void:
	CharacterRig.held = false   # shared by all bodies: not left on for the next world
	if _saving >= 0:
		WorkerThreadPool.wait_for_task_completion(_saving)
		_saving = -1


func _say(text: String) -> void:
	var label: Label = _controls.message
	label.text = text
	(_controls.message_box as Control).visible = true
	(_controls.message_timer as Timer).start(3.0)


## Its controls are on screen (not hidden with the panel key, not while a picture is taken).
func interface_shown() -> bool:
	return active and _layer.visible and _panel.visible


func _update_interface() -> void:
	var playing := Game.state == Game.State.IN_GAME
	if not playing:
		_looking = false
	_layer.visible = active and playing
	_hint.visible = _panel.visible
	if active and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if playing and (_looking or not _panel.visible) else Input.MOUSE_MODE_VISIBLE


# ------------------------------------------------------------------ what the panel changes

func set_filter(filter_name: String) -> void:
	var material := _filter.material as ShaderMaterial
	for parameter: String in _NEUTRAL:
		material.set_shader_parameter(parameter, FILTERS[filter_name].get(parameter, _NEUTRAL[parameter]))
	_filter.visible = active and filter_name != "None"


## Stops everything that moves, the weather, the sea and the clock where they are.
func set_frozen(on: bool) -> void:
	on = on and not Net.has_company()   # a shared world goes on
	frozen = on
	physics_world.simulating = not on
	weather.set_physics_process(not on)
	weather_effects.set_frozen(on)
	tracks.set_held(on)
	water_motion.set_held(on)
	CharacterRig.held = on


func _show_character(on: bool) -> void:
	player.in_picture = on if active else null


## Everything in the panel.
func get_options() -> Dictionary:
	return {
		"follow_time": (_controls.follow_time as CheckButton).button_pressed,
		"time": (_controls.time as HSlider).value,
		"filter": (_controls.filter as OptionButton).get_item_text((_controls.filter as OptionButton).selected),
		"exposure": (_controls.exposure as HSlider).value,
		"fov": (_controls.fov as HSlider).value,
		"hide": (_controls.hide as CheckButton).button_pressed,
		"follow": not detached,
		"panel": _panel.visible,
	}


## Shows options in the panel (missing ones get their default). They apply while photo mode is on.
func set_options(options: Dictionary) -> void:
	(_controls.time as HSlider).set_value_no_signal(float(options.get("time", lighting.time_of_day * 24.0)))
	(_controls.time as HSlider).value_changed.emit((_controls.time as HSlider).value)
	(_controls.follow_time as CheckButton).set_pressed_no_signal(bool(options.get("follow_time", true)))
	(_controls.filter as OptionButton).select(maxi(0, FILTERS.keys().find(options.get("filter", ""))))
	(_controls.exposure as HSlider).value = float(options.get("exposure", 0.0))
	(_controls.fov as HSlider).value = float(options.get("fov", player.normal_fov()))
	(_controls.hide as CheckButton).set_pressed_no_signal(bool(options.get("hide", false)))
	(_controls.follow as CheckButton).set_pressed_no_signal(bool(options.get("follow", true)))
	_panel.visible = bool(options.get("panel", true))
	if active:
		_apply_options()
	else:
		_stop_effects()


## Makes what the panel shows happen.
func _apply_options() -> void:
	time_override = -1.0 if (_controls.follow_time as CheckButton).button_pressed else (_controls.time as HSlider).value / 24.0
	if time_override < 0.0:
		(_controls.time as HSlider).set_value_no_signal(lighting.time_of_day * 24.0)
		(_controls.time_text as Callable).call()
	set_filter(FILTERS.keys()[(_controls.filter as OptionButton).selected])
	lighting.set_exposure(pow(2.0, (_controls.exposure as HSlider).value))
	camera.fov = (_controls.fov as HSlider).value
	_show_character(not (_controls.hide as CheckButton).button_pressed)
	detached = not (_controls.follow as CheckButton).button_pressed


## Back to how the world really is. The panel keeps its settings.
func _stop_effects() -> void:
	time_override = -1.0
	set_filter("None")
	lighting.set_exposure(1.0)
	set_frozen(false)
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
	title.text = "Photo Mode"
	title.theme_type_variation = &"Heading"
	title.add_theme_font_size_override(&"font_size", 30)
	column.add_child(title)

	var follow := _add_switch(column, "follow_time", "Use world time", func(on: bool) -> void:
		time_override = -1.0 if on else (_controls.time as HSlider).value / 24.0)
	_add_slider(column, "time", "Time of day", 0.0, 24.0, 0.05,
		func(v: float) -> String: return "%02d:%02d" % [int(v) % 24, int(fmod(v, 1.0) * 60.0)],
		func(v: float) -> void:
			time_override = v / 24.0 if active else -1.0
			follow.set_pressed_no_signal(false))
	_add_choice(column, "filter", "Filter", FILTERS.keys(), func(index: int) -> void: set_filter(FILTERS.keys()[index]))
	_add_slider(column, "exposure", "Brightness", -2.0, 2.0, 0.1,
		func(v: float) -> String: return "%+.1f" % v,
		func(v: float) -> void: lighting.set_exposure(pow(2.0, v)))
	_add_slider(column, "fov", "Field of view", 10.0, 110.0, 1.0,
		func(v: float) -> String: return "%d°" % roundi(v),
		func(v: float) -> void: camera.fov = v)
	_add_switch(column, "hide", "Hide character", func(on: bool) -> void: _show_character(not on))
	_add_switch(column, "follow", "Follow character", func(on: bool) -> void: detached = not on)
	_add_button(column, "Teleport to Current Location", bring_character)
	_add_button(column, "Reset View", reset_view)
	_add_button(column, "Take Picture", func() -> void: take_picture())
	_add_button(column, "Open Pictures Folder", func() -> void:
		DirAccess.make_dir_recursive_absolute(Pictures.FOLDER)
		OS.shell_open(ProjectSettings.globalize_path(Pictures.FOLDER)))

	var message := Label.new()
	message.theme_type_variation = &"Body"
	var message_box := PanelContainer.new()   # on its own, so it shows with the panel hidden too
	message_box.theme_type_variation = &"TextBlock"
	message_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	message_box.visible = false
	message_box.add_child(message)
	message_box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 28)
	message_box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	message_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_layer.add_child(message_box)
	_controls.message_box = message_box
	_controls.message = message
	var timer := Timer.new()
	timer.one_shot = true
	timer.timeout.connect(func() -> void: message_box.visible = false)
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
	var keys: Array = [&"fly_forward", &"fly_left", &"fly_back", &"fly_right", &"fly_down", &"fly_up", &"fly_fast", &"fly_faster", &"fly_slow",
		&"photo_look", &"photo_freeze", &"photo_panel", &"photo_capture", &"photo_detach", &"photo_teleport", &"photo_reset", &"photo_mode"].map(
		func(a: StringName) -> String: return InputActions.text(a))
	_hint_label.text = ("%s %s %s %s: Fly  ·  %s / %s: Down / Up  ·  %s, %s or both: Fly faster  ·  %s: Fly slower\n"
		+ "%s (hold): Look around  ·  %s: Pause or resume world  ·  %s: Toggle panel  ·  %s: Take picture\n"
		+ "%s: Follow character or fly free  ·  %s: Teleport to current location  ·  %s: Reset view  ·  %s: Exit photo mode") % keys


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
	_controls[id + "_text"] = func() -> void: value.text = format.call(slider.value)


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
