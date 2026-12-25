extends UiPage
## New World: set up a world's start conditions, then Create world.
##
##   Main parameters  name, game mode (+ Apply), day length (+ Link), days per month, world
##                    size. Linked (default): day length drives the other two.
##   World            map preview (collapsed: spoilers), seed, start location.
##
## Everything lives in Game.world_draft, which outlasts this page: settings stay as they are
## when you leave and come back, or open the map editor. Only Apply (the game mode's own
## values) overwrites them. Hovering or focusing anything describes it in the side panel.

const CONTROL_WIDTH := 480.0
const MAP_SIZE := 840.0
const SLIDER_STEPS := 1000.0
const REGENERATE_DELAY := 0.4

const SPAWN_LABELS := ["Default (temperate climate)", "Random", "Set in map editor"]
const SPAWN_INFO := [
	"Begin in a temperate region on the nearest flat stretch of land, away from ice and desert.",
	"Begin at a random place on land, chosen when the world is created.",
	"Begin at the location set in the map editor. Available once a location has been set.",
]

@onready var _content: VBoxContainer = %Content
@onready var _info_title: Label = %InfoTitle
@onready var _info_body: Label = %InfoBody
@onready var _create: UiButton = %Create

## The world being set up.
var draft: WorldDraft
var config: Dictionary:
	get: return draft.config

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
var _size_warning: Label
var _linked_rows: Array[Control] = []
var _summary: Label
var _map_toggle: Button
var _map_area: VBoxContainer
var _map_view: MapView
var _map_overlay: Button
var _map_status: Label
var _seed_edit: LineEdit
var _seed_apply: UiButton
var _seed_new: UiButton
var _spawn_option: OptionButton

var _generator: MapGenerator
var _regenerate_timer: Timer
var _creating := false

var _rows: Array[Dictionary] = []   # { row, controls: Array[Control], info: Callable }
var _hovered_row: Control
var _notice := ""


func _ready() -> void:
	super()
	draft = Game.world_draft
	(%Back as UiButton).activated.connect(go_back)
	_create.activated.connect(create_world)
	_create.confirm_text = "Confirm overwrite"

	_generator = MapGenerator.new(draft)
	_generator.started.connect(func() -> void:
		_map_status.text = "Generating map…"
		_map_overlay.modulate.a = 0.0)
	_generator.map_changed.connect(_show_map)
	add_child(_generator)
	_regenerate_timer = Timer.new()
	_regenerate_timer.one_shot = true
	_regenerate_timer.wait_time = REGENERATE_DELAY
	_regenerate_timer.timeout.connect(_update_map)
	add_child(_regenerate_timer)

	_add_section("Main Parameters")
	_build_name()
	_build_preset()
	_build_day_length()
	_month_slider = _build_linked_slider("Days per month", WorldConfig.MIN_DAYS_PER_MONTH, WorldConfig.MAX_DAYS_PER_MONTH, 1.0,
		_on_month_changed, func() -> Array:
			return ["Days per month", "How many days make a month. A year is always 12 months, so %d days make a year.\n\n%s" % [
				WorldConfig.days_per_year(config), _link_note()]])
	_size_slider = _build_linked_slider("World size", 0.0, SLIDER_STEPS, 1.0, _on_size_changed, func() -> Array:
		return ["World size", "How far it is around the world. Worlds are round: Keep going in one direction and you come back to where you started. Sizes go from 200 km to 40,000 km, the size of the Earth.\n\nBigger worlds have more continents: 2–3 on the smallest, 3–5 at 1,000 km and about 15 on the largest, some of them grown together. Painted maps are stretched to fit.\n\n" + _link_note()])
	_size_warning = Label.new()
	_size_warning.theme_type_variation = &"Body"
	_size_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_size_warning.add_theme_color_override(&"font_color", UI.palette.danger)
	_content.add_child(_size_warning)
	_summary = Label.new()
	_summary.theme_type_variation = &"Caption"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(_summary)

	_add_section("World")
	_build_map_panel()
	_build_seed()
	_build_spawn()

	_show_parameters()
	_refresh_map_controls()
	_refresh_create()
	_refresh_info()
	set_map_shown(draft.map_shown)   # still open after a visit to the map editor


# ------------------------------------------------------------------ public (also used by tests)

func is_map_shown() -> bool:
	return _map_area.visible


func set_map_shown(shown: bool) -> void:
	_map_toggle.button_pressed = shown


## True while a map is generating in the background.
func is_generating() -> bool:
	return _generator.is_running()


func set_cycle_minutes(minutes: float) -> void:
	_set_cycle(minutes)
	_day_slider.set_value_no_signal(WorldConfig.cycle_fraction(config.cycle_minutes) * SLIDER_STEPS)


func set_linked(on: bool) -> void:
	_link_check.button_pressed = on


func set_days_per_month(days: int) -> void:
	_month_slider.value = days


func set_size_km(km: float) -> void:
	_on_size_changed(_size_to_slider(km))
	_size_slider.set_value_no_signal(_size_to_slider(config.size_km))


func select_preset(preset_id: String) -> void:
	_preset_option.select(WorldConfig.PRESET_ORDER.find(preset_id))
	_on_preset_selected(_preset_option.selected)


func apply_preset() -> void:
	config.merge(WorldConfig.preset_parameters(str(config.preset)), true)
	_show_parameters()
	_set_notice("%s settings applied." % WorldConfig.PRESETS[config.preset].label)


func type_name(text: String) -> void:
	_name_edit.text = text
	_on_name_changed(text)


func type_seed(text: String) -> void:
	_seed_edit.text = text
	_on_seed_text_changed(text)


func apply_seed() -> void:
	var value := WorldConfig.parse_seed(_seed_edit.text)
	if value >= 0 and (value != int(config.seed) or draft.has_painted_map()):
		_use_seed(value)


func new_seed() -> void:
	_use_seed(WorldConfig.random_seed())


## Generates the map if needed, saves the world to its own slot and starts playing it.
func create_world() -> void:
	if _creating:
		return
	_creating = true
	var slot := save_new_world()
	if slot.is_empty():
		_creating = false
		return
	draft.start_next_world()
	draft.map_shown = false
	Game.play_slot(slot)


## Saves the world being set up (replacing a world with the same name; the Create button asks
## first). Returns the slot, or "" on failure, explained in the side panel.
func save_new_world() -> String:
	if Storage.clean_name(str(config.name)).is_empty():
		config.name = SaveSystem.unused_name()
	_generator.finish()
	if draft.map.get_stats().land_fraction <= 0.0:
		_set_notice("This map contains no land. Open the map editor and add some before creating the world.")
		return ""
	var spawn := draft.start_point(randi())
	config.spawn_km = WorldConfig.start_to_array(spawn)
	var slot := SaveSystem.create_world(WorldConfig.sanitize(config), draft.map)
	if slot.is_empty():
		_set_notice("The world could not be saved. Please check the available disk space.")
	return slot


# ------------------------------------------------------------------ main parameters

func _build_name() -> void:
	_name_edit = LineEdit.new()
	_name_edit.text = str(config.name)
	_name_edit.max_length = 48
	_name_edit.placeholder_text = "World name"
	_name_edit.text_changed.connect(_on_name_changed)
	_add_row("World name", _name_edit, [_name_edit], func() -> Array:
		var body := "Shown on the Load page. You can have as many worlds as you like; each has its own save."
		if _create.requires_confirmation:
			body += "\n\nA saved world already has this name. Creating this one will replace it, so pick another name to keep both."
		return ["World name", body])


func _on_name_changed(text: String) -> void:
	config.name = Storage.clean_name(text)
	_refresh_create()
	_refresh_info()


## Creating a world whose name is taken replaces that save: make the button ask first.
func _refresh_create() -> void:
	_create.requires_confirmation = not SaveSystem.find_slot(str(config.name)).is_empty()
	if not _create.requires_confirmation:
		_create.cancel_confirmation()
	_create.tooltip_text = "Replaces the saved world with the same name." if _create.requires_confirmation \
		else "Saves this world to its own slot and starts the game."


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
	_apply_preset.tooltip_text = "Load this mode's day length, month length and world size."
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
		body += "\n\nApply loads the mode's recommended day length, month length and world size. It lights up once yours differ."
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
	_day_slider.value_changed.connect(func(v: float) -> void:
		_set_cycle(WorldConfig.MIN_CYCLE_MINUTES * pow(WorldConfig.MAX_CYCLE_MINUTES / WorldConfig.MIN_CYCLE_MINUTES, v / SLIDER_STEPS)))
	_add_row("Day length", box, [_link_check, _day_slider], func() -> Array:
		var cycle: float = config.cycle_minutes
		return ["Day length", ("One full day/night cycle takes %s: %s of day and %s of night. It can last from 1 minute to 24 hours.\n\n"
			+ "Day and night are equally long.\n\n"
			+ "Link (on by default) makes day length set days per month and world size too.") % [
			WorldConfig.format_duration(cycle), WorldConfig.format_duration(cycle * 0.5), WorldConfig.format_duration(cycle * 0.5)]])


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
		return "Linked to day length: 1-minute days give 5-day months and a 200 km world, 24-hour days give 30-day months and a 1,000 km world. Untick Link beside Day length to set this freely, and for larger worlds."
	return "Set freely (Link is off)."


func _on_preset_selected(index: int) -> void:
	config.preset = WorldConfig.PRESET_ORDER[clampi(index, 0, WorldConfig.PRESET_ORDER.size() - 1)]
	_refresh_apply_preset()
	_set_notice("")


func _set_cycle(minutes: float) -> void:
	config.cycle_minutes = WorldConfig.snap_cycle_minutes(minutes)
	if config.linked:
		config.days_per_month = WorldConfig.linked_days_per_month(config.cycle_minutes)
		config.size_km = WorldConfig.linked_size_km(config.cycle_minutes)
		_month_slider.set_value_no_signal(config.days_per_month)
		_size_slider.set_value_no_signal(_size_to_slider(config.size_km))
	_parameters_changed()


func _on_month_changed(value: float) -> void:
	if config.linked:
		return
	config.days_per_month = roundi(value)
	_parameters_changed()


func _on_size_changed(slider_value: float) -> void:
	if config.linked:
		return
	config.size_km = WorldConfig.snap_size_km(
		WorldConfig.MIN_SIZE_KM * pow(WorldConfig.MAX_SIZE_KM / WorldConfig.MIN_SIZE_KM, slider_value / SLIDER_STEPS))
	_parameters_changed()


func _on_link_toggled(on: bool) -> void:
	config.linked = on
	_set_cycle(config.cycle_minutes)   # re-derives month and size when linked


func _size_to_slider(km: float) -> float:
	return log(clampf(km, WorldConfig.MIN_SIZE_KM, WorldConfig.MAX_SIZE_KM) / WorldConfig.MIN_SIZE_KM) \
		/ log(WorldConfig.MAX_SIZE_KM / WorldConfig.MIN_SIZE_KM) * SLIDER_STEPS


## Puts every main-parameter value from `config` into its control.
func _show_parameters() -> void:
	_link_check.set_pressed_no_signal(config.linked)
	_day_slider.set_value_no_signal(WorldConfig.cycle_fraction(config.cycle_minutes) * SLIDER_STEPS)
	_month_slider.set_value_no_signal(config.days_per_month)
	_size_slider.set_value_no_signal(_size_to_slider(config.size_km))
	_parameters_changed()


func _parameters_changed() -> void:
	var cycle: float = config.cycle_minutes
	var days: int = config.days_per_month
	var year := WorldConfig.days_per_year(config)
	_day_readout.text = WorldConfig.format_duration(cycle)
	_month_readout.text = "%d days" % days
	var preset_km := WorldConfig.smallest_preset_size_km()
	_size_warning.visible = config.size_km > preset_km
	_size_warning.text = "Larger than the presets' %s: the larger a world, the longer its map takes to generate and load, the less detail its coastlines have, and the longer its continents take to cross." % WorldConfig.format_km(preset_km)
	if config.size_km > preset_km * 4.0:
		_size_warning.text += " At %s, crossing a continent on foot takes many hours." % WorldConfig.format_km(config.size_km)
	_size_readout.text = WorldConfig.format_km(config.size_km)
	for row in _linked_rows:
		row.modulate.a = 0.55 if config.linked else 1.0
	_month_slider.editable = not config.linked
	_size_slider.editable = not config.linked
	_summary.text = "Full day/night cycle: %s  ·  Month: %d days (%s of play)  ·  Year (12 months): %d days (%s of play)  ·  World: %s" % [
		WorldConfig.format_duration(cycle), days, WorldConfig.format_duration(cycle * days),
		year, WorldConfig.format_duration(cycle * year), WorldConfig.format_size(config.size_km)]
	_refresh_apply_preset()
	if is_map_shown():
		_regenerate_timer.start()   # debounced: sliders fire on every step
	_set_notice("")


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
	_map_toggle.text = "Show World Map"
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
	warning_icon.texture = UiIcons.get_icon("warning", UI.palette.danger, 22)
	warning_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	warning_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(warning_icon)
	var warning := Label.new()
	warning.theme_type_variation = &"Caption"
	warning.add_theme_color_override(&"font_color", UI.palette.danger)
	warning.text = "Reveals the entire world"
	warning.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(warning)

	_map_area = VBoxContainer.new()
	_map_area.visible = false
	_map_area.add_theme_constant_override(&"separation", 8)
	column.add_child(_map_area)
	_map_view = MapView.new()
	_map_view.spinning = true
	_map_view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_map_view.custom_minimum_size = Vector2.ONE * 420.0
	_map_area.add_child(_map_view)
	_map_area.resized.connect(func() -> void:   # full size where there is room for it
		_map_view.custom_minimum_size = Vector2.ONE * clampf(_map_area.size.x, 200.0, MAP_SIZE))
	_map_overlay = Button.new()
	_map_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_overlay.text = "Edit Map /\nSet Start Location"
	_map_overlay.clip_text = true   # never wider than the map
	_map_overlay.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.8))
	_map_overlay.add_theme_constant_override(&"outline_size", 10)   # readable on snow too
	_map_overlay.modulate.a = 0.0
	_map_overlay.pressed.connect(open_map_editor)
	var reveal := func() -> void: _map_overlay.modulate.a = 1.0 if _map_view.has_map() else 0.0
	var conceal := func() -> void: _map_overlay.modulate.a = 1.0 if _map_overlay.has_focus() else 0.0
	_map_overlay.mouse_entered.connect(reveal)
	_map_overlay.focus_entered.connect(reveal)
	_map_overlay.mouse_exited.connect(conceal)
	_map_overlay.focus_exited.connect(func() -> void: _map_overlay.modulate.a = 0.0)
	_map_view.add_child(_map_overlay)
	_map_status = Label.new()
	_map_status.theme_type_variation = &"Caption"
	_map_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_map_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_area.add_child(_map_status)

	_add_row_panel(panel, [_map_toggle, _map_overlay], func() -> Array:
		return ["World map", "The whole world: Ice at both poles, grassland and hills in between, and deserts on either side of the equator, mostly in the south. If you leave it closed, the map is made when you select Create World.\n\n"
			+ "The marker shows where you start, unless the start is random.\n\n"
			+ "Click the map to open the map editor. There you can change how it is generated, paint your own, set a start point, and save or load maps."])
	# Once it is in the tree, so it has the page's theme.
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
		_map_overlay.add_theme_stylebox_override(state, _see_through(_map_overlay.get_theme_stylebox(state)))


## The button style with half the background, so the map stays visible under it.
func _see_through(style: StyleBox) -> StyleBox:
	var flat := style.duplicate() as StyleBoxFlat
	if flat == null:
		return style
	flat.bg_color.a *= 0.5
	return flat


func _build_seed() -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 12)
	_seed_edit = LineEdit.new()
	_seed_edit.text = str(config.seed)
	_seed_edit.max_length = WorldConfig.MAX_SEED_DIGITS
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.custom_minimum_size = Vector2(210, 0)
	_seed_edit.text_changed.connect(_on_seed_text_changed)
	_seed_edit.text_submitted.connect(func(_t: String) -> void: _seed_apply.trigger())
	box.add_child(_seed_edit)
	_seed_apply = UiButton.new()
	_seed_apply.text = "Apply World Seed"
	_seed_apply.confirm_text = "Discard painting?"
	_seed_apply.activated.connect(apply_seed)
	box.add_child(_seed_apply)
	_seed_new = UiButton.new()
	_seed_new.theme_type_variation = &"SmallButton"
	_seed_new.icon = UiIcons.get_icon("refresh", UI.palette.text, 40)
	_seed_new.confirm_text = "Discard?"
	_seed_new.tooltip_text = "Random seed"
	_seed_new.custom_minimum_size = Vector2(64, 0)
	_seed_new.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seed_new.activated.connect(new_seed)
	box.add_child(_seed_new)
	_add_row("World seed", box, [_seed_edit, _seed_apply, _seed_new], func() -> Array:
		var body := "The number the whole map is generated from. The same seed and settings always make exactly the same world.\n\nCurrent seed: %d. Type another (digits only) and select Apply World Seed, or use the arrow for a random one." % int(config.seed)
		if draft.has_painted_map():
			body += "\n\nYou painted this map, so a new seed would replace your work. The buttons ask first."
		return ["World seed", body])


func _build_spawn() -> void:
	_spawn_option = OptionButton.new()
	for i in SPAWN_LABELS.size():
		_spawn_option.add_item(SPAWN_LABELS[i], i)
	_spawn_option.set_item_tooltip(2, "Set a start location in the map editor first.")
	_spawn_option.item_selected.connect(func(index: int) -> void:
		config.spawn_mode = WorldConfig.SPAWN_MODES[index]
		_refresh_map_controls()
		_set_notice(""))
	var popup := _spawn_option.get_popup()
	popup.id_focused.connect(func(id: int) -> void:
		_info_title.text = SPAWN_LABELS[id]
		_info_body.text = SPAWN_INFO[id])
	popup.popup_hide.connect(_refresh_info.call_deferred)
	_add_row("Start location", _spawn_option, [_spawn_option], func() -> Array:
		var i := maxi(0, _spawn_option.selected)
		return ["Start location", "Where on the map you begin.\n\n%s" % SPAWN_INFO[i]])


func open_map_editor() -> void:
	Game.open_map_editor()


## Leaving the page closes the map again; only the map editor comes back to it open.
func go_back() -> void:
	draft.map_shown = false
	super()


func _on_seed_text_changed(text: String) -> void:
	var digits := WorldConfig.digits_only(text)
	if digits != text:
		var caret := _seed_edit.caret_column - (text.length() - digits.length())
		_seed_edit.text = digits
		_seed_edit.caret_column = maxi(0, caret)
	_refresh_map_controls()


func _use_seed(value: int) -> void:
	config.seed = value
	config.blank = false
	if draft.has_painted_map():
		draft.discard_map()
	_seed_edit.text = str(value)
	_update_map()
	_refresh_map_controls()
	_set_notice("Seed %d applied." % value)


func _on_map_toggled(shown: bool) -> void:
	draft.map_shown = shown
	_map_area.visible = shown
	_map_toggle.text = "Hide World Map" if shown else "Show World Map"
	_map_toggle.icon = UiIcons.get_icon("chevron_down" if shown else "chevron_right", UI.palette.text, 22)
	if shown and draft.map_is_current():
		_show_map()
	_update_map()


## Generates the map if it's on show and out of date.
func _update_map() -> void:
	if is_map_shown():
		_generator.update()


func _show_map() -> void:
	var map := draft.map
	_map_view.show_map(map)
	var stats := map.get_stats()
	var source := "Seed %d" % map.get_seed()
	if map.is_painted():
		source = "Painted map" if draft.map_name.is_empty() else "Painted map: %s" % draft.map_name
	_map_status.text = "%s  ·  %s  ·  Continents: %d  ·  Islands: %d  ·  Land: %d%%" % [
		source, WorldConfig.format_size(map.get_size_km()), stats.continents, stats.islands, roundi(stats.land_fraction * 100.0)]
	_refresh_map_controls()


## Seed buttons, start options and the start marker, all of which depend on the map.
func _refresh_map_controls() -> void:
	var value := WorldConfig.parse_seed(_seed_edit.text)
	_seed_apply.disabled = value < 0 or (value == int(config.seed) and not draft.has_painted_map())
	_seed_apply.requires_confirmation = draft.has_painted_map()
	_seed_new.requires_confirmation = draft.has_painted_map()
	_spawn_option.set_item_disabled(2, draft.custom_spawn == null)
	_spawn_option.select(WorldConfig.SPAWN_MODES.find(str(config.spawn_mode)))
	var has_start: bool = draft.map != null and draft.map.is_generated() and config.spawn_mode != "random"
	_map_view.marker = draft.map.direction_at(draft.start_point(0)) if has_start else null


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


func _set_notice(text: String) -> void:
	_notice = text
	_refresh_info()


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
		"Pick a game mode and how long days are (which also sets the month length and the size of the world), then select Create World.\n\nHover over any setting for details."]
	_info_title.text = info[0]
	_info_body.text = info[1] if _notice.is_empty() else "%s\n\n%s" % [info[1], _notice]
