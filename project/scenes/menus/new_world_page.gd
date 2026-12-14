extends UiPage
## New World: set up a world's start conditions, then Create world.
##
##   Main parameters  name, game mode (+ Apply preset), day length (+ link), days per month,
##                    world size. Linked (default): day length drives the other two.
##   World            map preview (collapsed: spoilers), seed, start location.
##
## The map is generated on a worker thread when the map panel is opened (and again when the
## seed or size changes while it's open). Create world reuses that map if it still matches,
## otherwise generates it first; then saves the world to a new slot and starts playing.
## Hovering or focusing anything shows its description in the side panel.

const CONTROL_WIDTH := 480.0
const MAP_SIZE := 420.0
const SLIDER_STEPS := 1000.0
const REGENERATE_DELAY := 0.4

const SPAWN_LABELS := ["Default: central start", "Random start", "Custom map spawn"]
const SPAWN_INFO := [
	"Start near the middle of the map, on the closest flat stretch of land.",
	"Start somewhere random on land, picked when the world is created.",
	"Start where you set it in the map editor. Set a spawn there first (map editor coming in a later update).",
]

@onready var _content: VBoxContainer = %Content
@onready var _info_title: Label = %InfoTitle
@onready var _info_body: Label = %InfoBody
@onready var _create: UiButton = %Create

## The world being set up (a WorldConfig dictionary).
var config := {}
## Set by the map editor (later): enables the "Custom map spawn" option.
var custom_spawn_km: Variant = null

var _name_edit: LineEdit
var _preset_option: OptionButton
var _apply_preset: UiButton
var _day_slider: HSlider
var _day_readout: Label
var _link_check: CheckBox
var _month_slider: HSlider
var _month_readout: Label
var _size_slider: HSlider
var _size_readout: Label
var _linked_rows: Array[Control] = []
var _summary: Label
var _map_toggle: Button
var _map_area: VBoxContainer
var _map_rect: TextureRect
var _map_overlay: Button
var _spawn_marker: Panel
var _map_status: Label
var _seed_edit: LineEdit
var _seed_apply: UiButton
var _seed_new: Button
var _spawn_option: OptionButton

var _map: SWWorldMap              # last finished map, null until one is generated
var _task_id := -1                # WorkerThreadPool task generating _task_map
var _task_map: SWWorldMap
var _regenerate_timer: Timer
var _creating := false

var _rows: Array[Dictionary] = []   # { row, controls: Array[Control], info: Callable }
var _hovered_row: Control
var _notice := ""


func _ready() -> void:
	super()
	config = WorldConfig.create("default")
	config.name = _default_name()
	(%Back as UiButton).activated.connect(go_back)
	_create.activated.connect(create_world)

	_regenerate_timer = Timer.new()
	_regenerate_timer.one_shot = true
	_regenerate_timer.wait_time = REGENERATE_DELAY
	_regenerate_timer.timeout.connect(_update_map)
	add_child(_regenerate_timer)

	_add_section("Main parameters")
	_build_name()
	_build_preset()
	_build_day_length()
	_month_slider = _build_linked_slider("Days per month", 5.0, 30.0, 1.0, _on_month_changed, func() -> Array:
		return ["Days per month", "How many days make a month. A year is 12 months.\n\n" + _link_note()])
	_size_slider = _build_linked_slider("World size", 0.0, SLIDER_STEPS, 1.0, _on_size_changed, func() -> Array:
		return ["World size", "Width and height of the square world. 40,000 km is about the circumference of the Earth.\n\nBigger worlds have more and larger continents: 2–3 on a 400 km world, 6–8 on a 40,000 km one.\n\n" + _link_note()])
	_summary = Label.new()
	_summary.theme_type_variation = &"Caption"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(_summary)

	_add_section("World")
	_build_map_panel()
	_build_seed()
	_build_spawn()

	_show_parameters()
	_refresh_info()


func _exit_tree() -> void:
	_finish_task()   # never leave a worker writing into a map nobody owns
	super()


func _process(_delta: float) -> void:
	if _task_id >= 0 and WorkerThreadPool.is_task_completed(_task_id):
		_finish_task()
		_show_map()
		_update_map()   # settings may have changed while it ran


# ------------------------------------------------------------------ public (also used by tests)

func is_map_shown() -> bool:
	return _map_area.visible


func set_map_shown(shown: bool) -> void:
	_map_toggle.button_pressed = shown


## True while a map is generating in the background.
func is_generating() -> bool:
	return _task_id >= 0


## The map shown in the panel (null until generated).
func current_map() -> SWWorldMap:
	return _map


func set_day_minutes(minutes: float) -> void:
	_on_day_changed(WorldConfig.day_fraction(minutes) * SLIDER_STEPS, minutes)


func set_linked(on: bool) -> void:
	_link_check.button_pressed = on


func set_days_per_month(days: int) -> void:
	_on_month_changed(float(days))


func set_size_km(km: float) -> void:
	_on_size_changed(_size_to_slider(km))


func select_preset(preset_id: String) -> void:
	_preset_option.select(WorldConfig.PRESET_ORDER.find(preset_id))
	_on_preset_selected(_preset_option.selected)


func is_apply_preset_enabled() -> bool:
	return not _apply_preset.disabled


func apply_preset() -> void:
	config.merge(WorldConfig.preset_parameters(str(config.preset)), true)
	_show_parameters()
	_notice = "%s settings applied." % WorldConfig.PRESETS[config.preset].label
	_parameters_changed()


func type_seed(text: String) -> void:
	_seed_edit.text = text
	_on_seed_text_changed(text)


func is_seed_apply_enabled() -> bool:
	return not _seed_apply.disabled


func apply_seed() -> void:
	var value := WorldConfig.parse_seed(_seed_edit.text)
	if value < 0 or value == int(config.seed):
		return
	config.seed = value
	_seed_changed()


func new_seed() -> void:
	config.seed = WorldConfig.random_seed()
	_seed_edit.text = str(config.seed)
	_seed_changed()


func is_month_editable() -> bool:
	return _month_slider.editable


## Generates (or reuses) the map, saves the world to a new slot and starts playing it.
func create_world() -> void:
	if _creating:
		return
	_creating = true
	var slot := save_new_world()
	if slot.is_empty():
		_creating = false
		return
	Game.play_slot(slot)


## Saves the world being set up to a new slot (generating its map if needed). Returns the
## slot, or "" on failure (explained in the side panel).
func save_new_world() -> String:
	config.name = _name_edit.text.strip_edges() if not _name_edit.text.strip_edges().is_empty() else _default_name()
	_finish_task()
	if not _map_matches():
		var map := SWWorldMap.new()
		map.generate(int(config.seed), float(config.size_km), float(config.water_fraction), WorldConfig.MAP_RESOLUTION)
		_map = map
	var spawn := _start_point(true)
	config.spawn_km = [spawn.x, spawn.y]

	var slot := SaveSystem.create_slot(str(config.name))
	var err := ERR_CANT_CREATE if slot.is_empty() else SaveSystem.save_map(slot, _map)
	if err == OK:
		err = SaveSystem.save_world(slot, WorldConfig.sanitize(config), {})
	if err != OK:
		push_error("Creating world '%s' failed: %s" % [config.name, error_string(err)])
		if not slot.is_empty():
			SaveSystem.delete_slot(slot)
		_notice = "Couldn't save the new world (%s)." % error_string(err)
		_refresh_info()
		return ""
	return slot


# ------------------------------------------------------------------ main parameters

func _build_name() -> void:
	_name_edit = LineEdit.new()
	_name_edit.text = str(config.name)
	_name_edit.max_length = 48
	_name_edit.placeholder_text = "World name"
	_name_edit.text_changed.connect(func(t: String) -> void: config.name = t.strip_edges())
	_add_row("World name", _name_edit, [_name_edit], _fixed_info("World name",
		"Shown on the Load page. You can have as many worlds as you like; each has its own save."))


func _build_preset() -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 12)
	_preset_option = OptionButton.new()
	_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in WorldConfig.PRESET_ORDER.size():
		_preset_option.add_item(WorldConfig.PRESETS[WorldConfig.PRESET_ORDER[i]].label, i)
	_preset_option.select(WorldConfig.PRESET_ORDER.find(str(config.preset)))
	_preset_option.item_selected.connect(_on_preset_selected)
	box.add_child(_preset_option)
	_apply_preset = UiButton.new()
	_apply_preset.text = "Apply"
	_apply_preset.custom_minimum_size = Vector2(130, 0)
	_apply_preset.tooltip_text = "Load this mode's day length, month and world size."
	_apply_preset.activated.connect(apply_preset)
	box.add_child(_apply_preset)

	var popup := _preset_option.get_popup()
	popup.id_focused.connect(func(id: int) -> void:
		var preset: Dictionary = WorldConfig.PRESETS[WorldConfig.PRESET_ORDER[id]]
		_info_title.text = preset.label
		_info_body.text = preset.summary)
	popup.popup_hide.connect(_refresh_info.call_deferred)
	_add_row("Game mode", box, [_preset_option, _apply_preset], func() -> Array:
		var preset: Dictionary = WorldConfig.PRESETS[config.preset]
		var body := "Sets how the world plays.\n\n%s: %s" % [preset.label, preset.summary]
		body += "\n\nApply loads the mode's recommended day length, month and world size (it lights up once yours differ)."
		body += "\n\nMissions, the economy and war arrive in later updates; your world keeps its mode for them."
		return ["Game mode", body])


func _build_day_length() -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 16)
	_link_check = CheckBox.new()
	_link_check.text = "Link"
	_link_check.tooltip_text = "Day length also sets days per month and world size."
	_link_check.toggled.connect(_on_link_toggled)
	box.add_child(_link_check)
	var slider_box := _slider_box(0.0, SLIDER_STEPS, 1.0)
	_day_slider = slider_box[0]
	_day_readout = slider_box[1]
	(slider_box[2] as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(slider_box[2])
	_day_slider.value_changed.connect(func(v: float) -> void: _on_day_changed(v))
	_add_row("Day length", box, [_link_check, _day_slider], func() -> Array:
		var day: float = config.day_minutes
		return ["Day length", ("Daytime lasts %s and night lasts as long, so one full day/night cycle takes %s (from 1 minute up to 24 hours of daylight).\n\n"
			+ "This is the length at the equator. Day and night change with latitude: toward the poles the difference grows sharply, up to six months of daylight and six of night at the poles themselves, but it is hardly felt until you get close to them.\n\n"
			+ "Link (on by default) makes day length set days per month and world size too.") % [
			WorldConfig.format_duration(day), WorldConfig.format_duration(2.0 * day)]])


## A slider row whose value is set by day length while linked.
func _build_linked_slider(title: String, min_value: float, max_value: float, step: float,
		on_change: Callable, info: Callable) -> HSlider:
	var parts := _slider_box(min_value, max_value, step)
	var slider: HSlider = parts[0]
	slider.value_changed.connect(func(v: float) -> void: on_change.call(v))
	var row := _add_row(title, parts[2], [slider], info)
	_linked_rows.append(row)
	if title == "Days per month":
		_month_readout = parts[1]
	else:
		_size_readout = parts[1]
	return slider


## [slider, readout, framed box]
func _slider_box(min_value: float, max_value: float, step: float) -> Array:
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"FieldFrame"
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 16)
	frame.add_child(box)
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(0, 36)
	box.add_child(slider)
	var readout := Label.new()
	readout.theme_type_variation = &"Body"
	readout.custom_minimum_size = Vector2(150, 0)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(readout)
	return [slider, readout, frame]


func _link_note() -> String:
	if config.linked:
		return "Linked to day length: 1-minute days give 5-day months and a 400 km world; 24-hour days give 30-day months and a 40,000 km world. Untick Link beside Day length to set this freely."
	return "Set freely (Link is off)."


func _on_preset_selected(index: int) -> void:
	config.preset = WorldConfig.PRESET_ORDER[clampi(index, 0, WorldConfig.PRESET_ORDER.size() - 1)]
	_notice = ""
	_refresh_apply_preset()
	_refresh_info()


func _on_day_changed(slider_value: float, exact_minutes := -1.0) -> void:
	var minutes := exact_minutes if exact_minutes > 0.0 \
		else exp(slider_value / SLIDER_STEPS * log(WorldConfig.MAX_DAY_MINUTES / WorldConfig.MIN_DAY_MINUTES))
	config.day_minutes = WorldConfig.snap_day_minutes(minutes)
	_notice = ""
	if exact_minutes > 0.0:
		_day_slider.set_value_no_signal(WorldConfig.day_fraction(config.day_minutes) * SLIDER_STEPS)
	if config.linked:
		config.days_per_month = WorldConfig.linked_days_per_month(config.day_minutes)
		config.size_km = WorldConfig.linked_size_km(config.day_minutes)
		_month_slider.set_value_no_signal(config.days_per_month)
		_size_slider.set_value_no_signal(_size_to_slider(config.size_km))
	_parameters_changed()


func _on_month_changed(value: float) -> void:
	if config.linked:
		return
	_notice = ""
	config.days_per_month = clampi(roundi(value), WorldConfig.MIN_DAYS_PER_MONTH, WorldConfig.MAX_DAYS_PER_MONTH)
	_month_slider.set_value_no_signal(config.days_per_month)
	_parameters_changed()


func _on_size_changed(slider_value: float) -> void:
	if config.linked:
		return
	_notice = ""
	config.size_km = WorldConfig.snap_size_km(
		WorldConfig.MIN_SIZE_KM * pow(WorldConfig.MAX_SIZE_KM / WorldConfig.MIN_SIZE_KM, slider_value / SLIDER_STEPS))
	_parameters_changed()


func _on_link_toggled(on: bool) -> void:
	config.linked = on
	if on:
		_on_day_changed(0.0, config.day_minutes)   # re-derive month + size
	else:
		_parameters_changed()


func _size_to_slider(km: float) -> float:
	return log(clampf(km, WorldConfig.MIN_SIZE_KM, WorldConfig.MAX_SIZE_KM) / WorldConfig.MIN_SIZE_KM) \
		/ log(WorldConfig.MAX_SIZE_KM / WorldConfig.MIN_SIZE_KM) * SLIDER_STEPS


## Puts every main-parameter value from `config` into its control.
func _show_parameters() -> void:
	_link_check.set_pressed_no_signal(config.linked)
	_day_slider.set_value_no_signal(WorldConfig.day_fraction(config.day_minutes) * SLIDER_STEPS)
	_month_slider.set_value_no_signal(config.days_per_month)
	_size_slider.set_value_no_signal(_size_to_slider(config.size_km))
	_parameters_changed()


func _parameters_changed() -> void:
	var day: float = config.day_minutes
	var days: int = config.days_per_month
	_day_readout.text = WorldConfig.format_duration(day)
	_month_readout.text = "%d days" % days
	_size_readout.text = WorldConfig.format_km(config.size_km)
	for row in _linked_rows:
		row.modulate.a = 0.55 if config.linked else 1.0
	_month_slider.editable = not config.linked
	_size_slider.editable = not config.linked
	var cycle := 2.0 * day
	_summary.text = "Full day/night cycle %s  ·  month %s  ·  year (12 months) %s  ·  world %s × %s" % [
		WorldConfig.format_duration(cycle), WorldConfig.format_duration(cycle * days),
		WorldConfig.format_duration(cycle * days * 12.0), WorldConfig.format_km(config.size_km),
		WorldConfig.format_km(config.size_km)]
	_refresh_apply_preset()
	if is_map_shown() and _map != null and not _map_matches():
		_regenerate_timer.start()   # debounced: sliders fire on every step
	_refresh_info()


func _refresh_apply_preset() -> void:
	_apply_preset.disabled = WorldConfig.matches_preset(config, str(config.preset))


# ------------------------------------------------------------------ world: map, seed, spawn

func _build_map_panel() -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"SettingRow"
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	panel.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 16)
	column.add_child(header)
	_map_toggle = Button.new()
	_map_toggle.toggle_mode = true
	_map_toggle.text = "Show world map"
	_map_toggle.flat = true
	_map_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_map_toggle.icon = UiIcons.get_icon("chevron_right", UI.palette.text, 22)
	_map_toggle.toggled.connect(_on_map_toggled)
	header.add_child(_map_toggle)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(spacer)
	var warning_icon := TextureRect.new()
	warning_icon.texture = UiIcons.get_icon("warning", UI.palette.highlight, 20)
	warning_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	warning_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(warning_icon)
	var warning := Label.new()
	warning.theme_type_variation = &"Caption"
	warning.text = "Spoilers: reveals the whole world"
	warning.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(warning)

	_map_area = VBoxContainer.new()
	_map_area.visible = false
	_map_area.add_theme_constant_override(&"separation", 8)
	column.add_child(_map_area)
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(MAP_SIZE, MAP_SIZE)
	holder.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_PASS
	_map_area.add_child(holder)
	_map_rect = TextureRect.new()
	_map_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_map_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(_map_rect)
	_spawn_marker = Panel.new()
	_spawn_marker.size = Vector2(14, 14)
	_spawn_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var marker_style := StyleBoxFlat.new()
	marker_style.bg_color = UI.palette.highlight
	marker_style.border_color = Color.BLACK
	marker_style.set_border_width_all(2)
	marker_style.set_corner_radius_all(7)
	_spawn_marker.add_theme_stylebox_override(&"panel", marker_style)
	_spawn_marker.visible = false
	holder.add_child(_spawn_marker)
	_map_overlay = Button.new()
	_map_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_overlay.text = "Edit map / set spawn location"
	_map_overlay.clip_text = true   # keep the button exactly the map's size
	_map_overlay.modulate.a = 0.0
	_map_overlay.pressed.connect(_on_map_editor_pressed)
	var reveal := func() -> void: _map_overlay.modulate.a = 1.0 if _map != null else 0.0
	var hide_overlay := func() -> void:
		if not _map_overlay.has_focus():
			_map_overlay.modulate.a = 0.0
	_map_overlay.mouse_entered.connect(reveal)
	_map_overlay.focus_entered.connect(reveal)
	_map_overlay.mouse_exited.connect(hide_overlay)
	_map_overlay.focus_exited.connect(func() -> void: _map_overlay.modulate.a = 0.0)
	holder.add_child(_map_overlay)
	_map_status = Label.new()
	_map_status.theme_type_variation = &"Caption"
	_map_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_map_area.add_child(_map_status)

	_add_row_panel(panel, [_map_toggle, _map_overlay], func() -> Array:
		var body := "A picture of the whole world: continents, islands and oceans, with mountains and polar ice. Opening it generates the map now (otherwise that happens when you press Create world)."
		body += "\n\nThe marker is where you start with the default central start."
		body += "\n\nEdit map / set spawn location (on the map) opens the map editor, coming in a later update."
		return ["World map", body])


func _build_seed() -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 12)
	_seed_edit = LineEdit.new()
	_seed_edit.text = str(config.seed)
	_seed_edit.max_length = WorldConfig.MAX_SEED_DIGITS
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.custom_minimum_size = Vector2(200, 0)
	_seed_edit.text_changed.connect(_on_seed_text_changed)
	_seed_edit.text_submitted.connect(func(_t: String) -> void: apply_seed())
	box.add_child(_seed_edit)
	_seed_apply = UiButton.new()
	_seed_apply.text = "Apply world seed"
	_seed_apply.disabled = true
	_seed_apply.activated.connect(apply_seed)
	box.add_child(_seed_apply)
	_seed_new = Button.new()
	_seed_new.icon = UiIcons.get_icon("refresh", UI.palette.text, 22)
	_seed_new.tooltip_text = "New random seed"
	_seed_new.custom_minimum_size = Vector2(52, 0)
	_seed_new.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seed_new.pressed.connect(new_seed)
	box.add_child(_seed_new)
	_add_row("World seed", box, [_seed_edit, _seed_apply, _seed_new], func() -> Array:
		return ["World seed", ("The number every continent, island and ocean is grown from: the same seed and size always make the same world.\n\n"
			+ "Current seed: %d. Type another (digits only) and press Apply world seed, or press the arrow for a new random one. With the map open you see the result straight away.") % int(config.seed)])


func _build_spawn() -> void:
	_spawn_option = OptionButton.new()
	for i in SPAWN_LABELS.size():
		_spawn_option.add_item(SPAWN_LABELS[i], i)
	_spawn_option.set_item_disabled(2, custom_spawn_km == null)
	_spawn_option.set_item_tooltip(2, "Set a spawn location in the map editor first.")
	_spawn_option.select(0)
	_spawn_option.item_selected.connect(func(index: int) -> void:
		config.spawn_mode = WorldConfig.SPAWN_MODES[index]
		_show_spawn_marker()
		_refresh_info())
	var popup := _spawn_option.get_popup()
	popup.id_focused.connect(func(id: int) -> void:
		_info_title.text = SPAWN_LABELS[id]
		_info_body.text = SPAWN_INFO[id])
	popup.popup_hide.connect(_refresh_info.call_deferred)
	_add_row("Start location", _spawn_option, [_spawn_option], func() -> Array:
		var i := maxi(0, _spawn_option.selected)
		return ["Start location", "Where on the map you begin.\n\n%s: %s" % [SPAWN_LABELS[i], SPAWN_INFO[i]]])


## Called by the map editor (later) when a custom spawn is set: enables and selects it.
func set_custom_spawn(position_km: Vector2) -> void:
	custom_spawn_km = position_km
	_spawn_option.set_item_disabled(2, false)
	_spawn_option.select(2)
	config.spawn_mode = "custom"
	_show_spawn_marker()


func _on_seed_text_changed(text: String) -> void:
	var digits := ""
	for c in text:
		if c >= "0" and c <= "9":
			digits += c
	if digits != text:
		var caret := _seed_edit.caret_column - (text.length() - digits.length())
		_seed_edit.text = digits
		_seed_edit.caret_column = maxi(0, caret)
	var value := WorldConfig.parse_seed(digits)
	if not _notice.is_empty():
		_notice = ""
		_refresh_info()
	_seed_apply.disabled = value < 0 or value == int(config.seed)


func _seed_changed() -> void:
	_seed_apply.disabled = true
	_notice = "Seed %d applied." % int(config.seed)
	_update_map()
	_refresh_info()


func _on_map_toggled(shown: bool) -> void:
	_map_area.visible = shown
	_map_toggle.text = "Hide world map" if shown else "Show world map"
	_map_toggle.icon = UiIcons.get_icon("chevron_down" if shown else "chevron_right", UI.palette.text, 22)
	_update_map()


func _on_map_editor_pressed() -> void:
	_notice = "The map editor (drawing your own map, choosing a spawn point) is coming in a later update."
	_refresh_info()


## Makes the shown map match the settings: starts a generation if it doesn't (one at a time).
func _update_map() -> void:
	if not is_map_shown() or _task_id >= 0 or _map_matches():
		return
	_task_map = SWWorldMap.new()
	_task_id = WorkerThreadPool.add_task(_task_map.generate.bind(int(config.seed), float(config.size_km),
		float(config.water_fraction), WorldConfig.MAP_RESOLUTION), false, "Generate world map")
	_map_status.text = "Generating map…"
	_map_overlay.modulate.a = 0.0


func _finish_task() -> void:
	if _task_id < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_task_id)
	_task_id = -1
	_map = _task_map
	_task_map = null


func _map_matches() -> bool:
	return _map != null and _map.is_generated() and _map.get_seed() == int(config.seed) \
		and is_equal_approx(_map.get_size_km(), float(config.size_km)) \
		and is_equal_approx(_map.get_water_fraction(), float(config.water_fraction))


func _show_map() -> void:
	if _map == null:
		return
	_map_rect.texture = ImageTexture.create_from_image(_map.to_image())
	var stats: Dictionary = _map.get_stats()
	_map_status.text = "Seed %d  ·  %s × %s  ·  %d continents, %d islands  ·  %d%% land" % [
		_map.get_seed(), WorldConfig.format_km(_map.get_size_km()), WorldConfig.format_km(_map.get_size_km()),
		int(stats.get("continents", 0)), int(stats.get("islands", 0)), roundi(float(stats.get("land_fraction", 0.0)) * 100.0)]
	_show_spawn_marker()


func _show_spawn_marker() -> void:
	if _map == null or config.spawn_mode == "random":
		_spawn_marker.visible = false
		return
	var pixel := _map.km_to_pixel(_start_point(false))
	_spawn_marker.position = pixel / float(_map.get_resolution()) * MAP_SIZE - _spawn_marker.size * 0.5
	_spawn_marker.visible = true


## Start point on _map for the chosen mode (km from the centre). `final`: pick the random one.
func _start_point(final: bool) -> Vector2:
	match str(config.spawn_mode):
		"custom":
			if custom_spawn_km is Vector2:
				return _map.find_spawn(custom_spawn_km)
		"random":
			if final:
				return _map.random_spawn(randi())
	return _map.find_spawn(Vector2.ZERO)


# ------------------------------------------------------------------ rows + description panel

func _add_section(title: String) -> void:
	var label := Label.new()
	label.theme_type_variation = &"Heading"
	label.add_theme_font_size_override(&"font_size", UI.palette.font(26))
	label.text = title
	if _content.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0, 12)
		_content.add_child(gap)
	_content.add_child(label)


func _fixed_info(title: String, body: String) -> Callable:
	return func() -> Array: return [title, body]


## Name on the left, control on the right.
func _add_row(title: String, control: Control, focusables: Array, info: Callable) -> PanelContainer:
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 24)
	row.add_child(box)
	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	box.add_child(label)
	control.custom_minimum_size = Vector2(CONTROL_WIDTH, control.custom_minimum_size.y)
	box.add_child(control)
	_add_row_panel(row, focusables, info)
	return row


func _add_row_panel(row: PanelContainer, focusables: Array, info: Callable) -> void:
	_content.add_child(row)
	_rows.append({"row": row, "controls": focusables, "info": info})
	var on_enter := func() -> void:
		_hovered_row = row
		_refresh_info()
	var on_exit := func() -> void: _leave_row.call_deferred(row)
	row.mouse_entered.connect(on_enter)
	row.mouse_exited.connect(on_exit)
	for node: Control in focusables:
		node.mouse_entered.connect(on_enter)
		node.mouse_exited.connect(on_exit)
		node.focus_entered.connect(_refresh_info)
		node.focus_exited.connect(_refresh_info.call_deferred)


func _leave_row(row: Control) -> void:
	if _hovered_row == row and not row.get_global_rect().has_point(row.get_global_mouse_position()):
		_hovered_row = null
		_refresh_info()


func _active_row() -> Dictionary:
	for entry in _rows:
		if entry.row == _hovered_row:
			return entry
	var focus := get_viewport().gui_get_focus_owner()
	for entry in _rows:
		if focus and (entry.row as Node).is_ancestor_of(focus):
			return entry
	return {}


func _refresh_info() -> void:
	if not is_node_ready() or _info_title == null:
		return
	var active := _active_row()
	for entry in _rows:
		(entry.row as PanelContainer).theme_type_variation = &"SettingRowActive" if entry == active else &"SettingRow"
	var info: Array = (active.info as Callable).call() if not active.is_empty() else ["New World",
		"Pick a game mode and how long days are (which also sets the month length and the size of the world), then press Create world.\n\nHover over or focus any setting to see what it does."]
	_info_title.text = info[0]
	_info_body.text = info[1] if _notice.is_empty() else "%s\n\n%s" % [info[1], _notice]


func _default_name() -> String:
	return "World %d" % (SaveSystem.list_slots().size() + 1)
