extends UiPage
## New World: set up a world's start conditions, then Create World.
##
##   World     name, seed, kind of world, era, progress, size, difficulty
##   Advanced  (folded) the map, with its nations, and the map editor; exact size, day length,
##             days per month, storms, start location
##
## Everything lives in Game.world_draft, which outlasts this page: settings stay as they are
## when you leave and come back, or open the map editor. Hovering or focusing anything describes
## it in the side panel.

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
const LATER := "This is stored with the world but does not change anything yet: it takes effect in a later update."

@onready var _content: VBoxContainer = %Content
@onready var _info_title: Label = %InfoTitle
@onready var _info_body: Label = %InfoBody
@onready var _create: UiButton = %Create

## The world being set up.
var draft: WorldDraft
var config: Dictionary:
	get: return draft.config

var _name_edit: LineEdit
var _name_new: UiButton
var _kind_option: OptionButton
var _era_option: OptionButton
var _progress_option: OptionButton
var _size_option: OptionButton
var _difficulty_option: OptionButton
var _advanced_toggle: Button
var _advanced: VBoxContainer
var _day_slider: HSlider
var _day_readout: Label
var _month_slider: HSlider
var _month_readout: Label
var _size_slider: HSlider
var _size_readout: Label
var _size_warning: Label
var _storms_check: CheckBox
var _summary: Label
var _map_view: MapView
var _map_overlay: Button
var _map_status: Label
var _politics_check: CheckBox
var _editor_button: UiButton
var _seed_edit: LineEdit
var _seed_apply: UiButton
var _seed_new: UiButton
var _spawn_option: OptionButton

var _generator: MapGenerator
var _regenerate_timer: Timer
var _creating := false

var _parent: Container   # where rows go while building
var _last_readout: Label  # of the slider built last
var _showing := false     # while _show_parameters() puts values into the controls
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
		_map_view.loading = true
		_map_overlay.modulate.a = 0.0)
	_generator.map_changed.connect(_show_map)
	add_child(_generator)
	_regenerate_timer = Timer.new()
	_regenerate_timer.one_shot = true
	_regenerate_timer.wait_time = REGENERATE_DELAY
	_regenerate_timer.timeout.connect(_update_map)
	add_child(_regenerate_timer)

	_parent = _content
	_add_section("World")
	_build_name()
	_build_seed()
	_kind_option = _build_choice("Kind of world", WorldConfig.KIND_ORDER, func(id: String) -> String: return WorldConfig.KINDS[id].label,
		select_kind, func(id: String) -> Array:
			return [WorldConfig.KINDS[id].label, _kind_info(id)])
	_era_option = _build_choice("Era", WorldConfig.ERA_ORDER, func(id: String) -> String: return WorldConfig.ERAS[id],
		select_era, func(id: String) -> Array:
			return [WorldConfig.ERAS[id], "Where technology starts: in the %s.\n\n%s" % [WorldConfig.ERAS[id], LATER]])
	_progress_option = _build_choice("Progress", WorldConfig.PROGRESS_ORDER, func(id: String) -> String: return WorldConfig.PROGRESS[id],
		select_progress, func(id: String) -> Array:
			return [WorldConfig.PROGRESS[id], _progress_info(id)])
	_size_option = _build_choice("Size", WorldConfig.SIZE_ORDER, _size_label, select_size, func(id: String) -> Array:
		return [_size_label(id), _size_info()])
	_size_option.add_item("Custom", WorldConfig.SIZE_ORDER.size())   # an exact size, set in Advanced
	_difficulty_option = _build_choice("Difficulty", WorldConfig.DIFFICULTY_ORDER, func(id: String) -> String: return WorldConfig.DIFFICULTIES[id],
		select_difficulty, func(id: String) -> Array:
			return [WorldConfig.DIFFICULTIES[id], _difficulty_info(id)])
	_build_advanced()

	_show_parameters()
	_refresh_map_controls()
	_refresh_create()
	_refresh_info()
	set_advanced_shown(draft.map_shown)   # still open after a visit to the map editor


# ------------------------------------------------------------------ public (also used by tests)

func is_advanced_shown() -> bool:
	return _advanced.visible


func set_advanced_shown(shown: bool) -> void:
	_advanced_toggle.button_pressed = shown


## True while a map is generating in the background.
func is_generating() -> bool:
	return _generator.is_running()


func select_kind(kind: String) -> void:
	if not WorldConfig.KINDS.has(kind):
		return
	config.kind = kind
	var smallest := WorldConfig.min_size_km(kind)
	if float(config.size_km) < smallest:   # too small for this war: the smallest that fits
		config.size_km = WorldConfig.SIZES["standard"] if smallest > WorldConfig.SIZES["small"] else smallest
		_show_parameters()
		_set_notice("%s needs a world of at least %s, so the size is now %s." % [
			WorldConfig.KINDS[kind].label, WorldConfig.format_km(smallest), WorldConfig.format_km(config.size_km)])
	else:
		_show_parameters()
	if draft.has_painted_map() and draft.map_is_current() and not _map_view.loading:
		_show_map()   # its nations stay as painted: say so


func select_era(era: String) -> void:
	if WorldConfig.ERAS.has(era):
		config.era = era
		_show_parameters()


func select_progress(progress: String) -> void:
	if WorldConfig.PROGRESS.has(progress):
		config.progress = progress
		_show_parameters()


func select_difficulty(difficulty: String) -> void:
	if WorldConfig.DIFFICULTIES.has(difficulty):
		config.difficulty = difficulty
		_show_parameters()


func select_size(size: String) -> void:
	if WorldConfig.SIZES.has(size) and WorldConfig.SIZES[size] >= WorldConfig.min_size_km(str(config.kind)):
		config.size_km = WorldConfig.SIZES[size]
	_show_parameters()


func set_cycle_minutes(minutes: float) -> void:
	config.cycle_minutes = WorldConfig.snap_cycle_minutes(minutes)
	_show_parameters()


func set_days_per_month(days: int) -> void:
	config.days_per_month = clampi(days, WorldConfig.MIN_DAYS_PER_MONTH, WorldConfig.MAX_DAYS_PER_MONTH)
	_show_parameters()


func set_size_km(km: float) -> void:
	config.size_km = maxf(WorldConfig.snap_size_km(km), WorldConfig.min_size_km(str(config.kind)))
	_show_parameters()


func set_storms(on: bool) -> void:
	config.storms = on
	_show_parameters()


func set_politics_shown(shown: bool) -> void:
	_politics_check.button_pressed = shown


func type_name(text: String) -> void:
	_name_edit.text = text
	_on_name_changed(text)


func new_name() -> void:
	type_name(WorldConfig.random_name())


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
		config.name = WorldConfig.random_name()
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


# ------------------------------------------------------------------ world

func _build_name() -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 12)
	_name_edit = LineEdit.new()
	_name_edit.text = str(config.name)
	_name_edit.max_length = 48
	_name_edit.placeholder_text = "World name"
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text_changed.connect(_on_name_changed)
	box.add_child(_name_edit)
	_name_new = UiButton.new()
	_name_new.theme_type_variation = &"SmallButton"
	_name_new.icon = UiIcons.get_icon("refresh", UI.palette.text, 40)
	_name_new.tooltip_text = "Random name"
	_name_new.custom_minimum_size = Vector2(64, 0)
	_name_new.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_new.activated.connect(new_name)
	box.add_child(_name_new)
	_add_row("World name", box, [_name_edit, _name_new], func() -> Array:
		var body := "Shown on the Load page. You can have as many worlds as you like; each has its own save. A new world gets a random name; type another or use the arrow for a new one."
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


## A row with a drop-down list. `label_of(id)` names each choice, `info(id)` describes it.
func _build_choice(title: String, ids: Array[String], label_of: Callable, on_select: Callable, info: Callable) -> OptionButton:
	var option := OptionButton.new()
	for i in ids.size():
		option.add_item(label_of.call(ids[i]), i)
	option.item_selected.connect(func(index: int) -> void:
		if index < ids.size():
			on_select.call(ids[index]))
	var popup := option.get_popup()
	popup.id_focused.connect(func(id: int) -> void:
		if id < ids.size():
			var text: Array = info.call(ids[id])
			_info_title.text = text[0]
			_info_body.text = text[1])
	popup.popup_hide.connect(_refresh_info.call_deferred)
	_add_row(title, option, [option], func() -> Array:
		var at := option.selected
		return info.call(ids[at]) if at >= 0 and at < ids.size() else [title, _size_info()])
	return option


func _kind_info(id: String) -> String:
	var body := "%s\n\n" % WorldConfig.KINDS[id].summary
	if WorldConfig.KINDS[id].war:
		body += "The map is made for it: two continents grow together where the front runs, and the four great powers get the same share of land. Worlds of this kind are at least %s around.\n\n" % WorldConfig.format_km(WorldConfig.min_size_km(id))
	else:
		body += "The four great powers share the world without a front.\n\n"
	return body + "For now the kind decides the nations: who is at war, where the front is and which nation is yours (Advanced shows them on the map). Missions, the economy and the fighting itself arrive in later updates."


func _progress_info(id: String) -> String:
	if id == "fixed":
		return "Technology stays in the era it starts in.\n\n" + LATER
	return "Technology moves on from the era it starts in: %s.\n\n%s" % [WorldConfig.PROGRESS[id].to_lower(), LATER]


func _difficulty_info(id: String) -> String:
	var which: String = {
		"easy": "the best placed great power: much land and coast, and short fronts",
		"normal": "one of the great powers, at random",
		"hard": "the worst placed great power, possibly cut off from its allies or facing long fronts",
	}[id]
	return "Decides which nation is yours: %s. In a war it is always one of the sides at war.\n\nOther effects of the difficulty arrive in later updates." % which


func _size_label(id: String) -> String:
	return "%s (%s)" % [WorldConfig.SIZE_LABELS[id], WorldConfig.format_km(WorldConfig.SIZES[id])]


func _size_info() -> String:
	return ("How far it is around the world. Worlds are round: keep going in one direction and you come back to where you started.\n\n"
		+ "Small is %s, Standard %s and Large %s. Advanced sets any size from %s to %s, the size of the Earth.\n\n"
		+ "War needs at least %s, World War %s: room for the sides to meet on land.") % [
		WorldConfig.format_km(WorldConfig.SIZES["small"]), WorldConfig.format_km(WorldConfig.SIZES["standard"]),
		WorldConfig.format_km(WorldConfig.SIZES["large"]), WorldConfig.format_km(WorldConfig.MIN_SIZE_KM),
		WorldConfig.format_km(WorldConfig.MAX_SIZE_KM), WorldConfig.format_km(WorldConfig.min_size_km("war")),
		WorldConfig.format_km(WorldConfig.min_size_km("world_war"))]


# ------------------------------------------------------------------ advanced

func _build_advanced() -> void:
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 12)
	_content.add_child(gap)
	_advanced_toggle = Button.new()
	_advanced_toggle.toggle_mode = true
	_advanced_toggle.text = "Advanced"
	_advanced_toggle.flat = true
	_advanced_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_advanced_toggle.theme_type_variation = &"Heading"
	_advanced_toggle.add_theme_font_size_override(&"font_size", UI.palette.font(26))
	_advanced_toggle.icon = UiIcons.get_icon("chevron_right", UI.palette.text, 22)
	_advanced_toggle.toggled.connect(_on_advanced_toggled)
	_content.add_child(_advanced_toggle)
	_advanced = VBoxContainer.new()
	_advanced.visible = false
	_advanced.add_theme_constant_override(&"separation", 10)
	_content.add_child(_advanced)
	_parent = _advanced
	_build_map_panel()
	_size_slider = _build_slider("Exact size", 0.0, SLIDER_STEPS, func(v: float) -> void:
		set_size_km(WorldConfig.MIN_SIZE_KM * pow(WorldConfig.MAX_SIZE_KM / WorldConfig.MIN_SIZE_KM, v / SLIDER_STEPS)), func() -> Array:
		return ["Exact size", _size_info() + "\n\nBigger worlds have more continents: 2–3 on the smallest, 3–5 at 1,000 km and about 15 on the largest, some of them grown together. Painted maps are stretched to fit."])
	_size_readout = _last_readout
	_size_warning = Label.new()
	_size_warning.theme_type_variation = &"Body"
	_size_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_size_warning.add_theme_color_override(&"font_color", UI.palette.danger)
	_advanced.add_child(_size_warning)
	_day_slider = _build_slider("Day length", 0.0, SLIDER_STEPS, func(v: float) -> void:
		set_cycle_minutes(WorldConfig.MIN_CYCLE_MINUTES * pow(WorldConfig.MAX_CYCLE_MINUTES / WorldConfig.MIN_CYCLE_MINUTES, v / SLIDER_STEPS)), func() -> Array:
		var cycle: float = config.cycle_minutes
		return ["Day length", "One full day/night cycle takes %s: %s of day and %s of night. It can last from 1 minute to 24 hours." % [
			WorldConfig.format_duration(cycle), WorldConfig.format_duration(cycle * 0.5), WorldConfig.format_duration(cycle * 0.5)]])
	_day_readout = _last_readout
	_month_slider = _build_slider("Days per month", WorldConfig.MIN_DAYS_PER_MONTH, WorldConfig.MAX_DAYS_PER_MONTH, func(v: float) -> void:
		set_days_per_month(roundi(v)), func() -> Array:
		return ["Days per month", ("How long the seasons are: each season lasts three months, and the moon goes round once a month. %d days make a year of seasons, %s of play.\n\n"
			+ "Day length, months and the size of the world are set independently. The year that technology has reached is separate and will follow Era and Progress.") % [
			WorldConfig.days_per_year(config), WorldConfig.format_duration(float(config.cycle_minutes) * WorldConfig.days_per_year(config))]])
	_month_readout = _last_readout
	_storms_check = CheckBox.new()
	_storms_check.text = "Storms"
	_storms_check.toggled.connect(set_storms)
	_add_row("Weather", _storms_check, [_storms_check], func() -> Array:
		return ["Weather", "With Storms on, storms come now and then: dark skies, strong wind, heavy rain or snow and rough seas. Without them the weather stays fair to cloudy."])
	_build_spawn()
	_summary = Label.new()
	_summary.theme_type_variation = &"Caption"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_advanced.add_child(_summary)
	_parent = _content


func _build_slider(title: String, min_value: float, max_value: float, on_change: Callable, info: Callable) -> HSlider:
	var parts := _slider_box(min_value, max_value, 1.0)
	var slider: HSlider = parts[0]
	slider.value_changed.connect(func(v: float) -> void:
		if not _showing:   # moved by the player, not by _show_parameters()
			on_change.call(v))
	_last_readout = parts[1]
	_add_row(title, parts[2], [slider], info)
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


func _size_to_slider(km: float) -> float:
	return log(clampf(km, WorldConfig.MIN_SIZE_KM, WorldConfig.MAX_SIZE_KM) / WorldConfig.MIN_SIZE_KM) \
		/ log(WorldConfig.MAX_SIZE_KM / WorldConfig.MIN_SIZE_KM) * SLIDER_STEPS


## Puts every value from `config` into its control.
func _show_parameters() -> void:
	_showing = true
	var kind := str(config.kind)
	_kind_option.select(WorldConfig.KIND_ORDER.find(kind))
	_era_option.select(WorldConfig.ERA_ORDER.find(str(config.era)))
	_progress_option.select(WorldConfig.PROGRESS_ORDER.find(str(config.progress)))
	_difficulty_option.select(WorldConfig.DIFFICULTY_ORDER.find(str(config.difficulty)))
	var smallest := WorldConfig.min_size_km(kind)
	for i in WorldConfig.SIZE_ORDER.size():
		var too_small: bool = WorldConfig.SIZES[WorldConfig.SIZE_ORDER[i]] < smallest
		_size_option.set_item_disabled(i, too_small)
		_size_option.set_item_tooltip(i, "Too small for %s." % WorldConfig.KINDS[kind].label if too_small else "")
	var choice := WorldConfig.size_choice(float(config.size_km))
	var custom := WorldConfig.SIZE_ORDER.size()
	_size_option.set_item_text(custom, "Custom (%s)" % WorldConfig.format_km(config.size_km))
	_size_option.set_item_disabled(custom, true)   # chosen with Exact size in Advanced
	_size_option.select(custom if choice.is_empty() else WorldConfig.SIZE_ORDER.find(choice))
	_storms_check.set_pressed_no_signal(bool(config.storms))
	_day_slider.set_value_no_signal(WorldConfig.cycle_fraction(config.cycle_minutes) * SLIDER_STEPS)
	_month_slider.set_value_no_signal(config.days_per_month)
	_size_slider.min_value = floorf(_size_to_slider(smallest))
	_size_slider.set_value_no_signal(_size_to_slider(config.size_km))
	_showing = false
	_parameters_changed()


func _parameters_changed() -> void:
	var cycle: float = config.cycle_minutes
	var days: int = config.days_per_month
	var year := WorldConfig.days_per_year(config)
	_day_readout.text = WorldConfig.format_duration(cycle)
	_month_readout.text = "%d days" % days
	_size_readout.text = WorldConfig.format_km(config.size_km)
	_size_warning.visible = config.size_km > WorldConfig.LARGE_WORLD_KM
	_size_warning.text = "Larger than Large (%s): the larger a world, the longer its map takes to generate and load, the less detail its coastlines have, and the longer its continents take to cross." % WorldConfig.format_km(WorldConfig.LARGE_WORLD_KM)
	if config.size_km > WorldConfig.LARGE_WORLD_KM * 4.0:
		_size_warning.text += " At %s, crossing a continent on foot takes many hours." % WorldConfig.format_km(config.size_km)
	_summary.text = "Full day/night cycle: %s  ·  Month: %d days (%s of play)  ·  Year of seasons (12 months): %d days (%s of play)  ·  World: %s" % [
		WorldConfig.format_duration(cycle), days, WorldConfig.format_duration(cycle * days),
		year, WorldConfig.format_duration(cycle * year), WorldConfig.format_size(config.size_km)]
	if is_advanced_shown():
		_regenerate_timer.start()   # debounced: sliders fire on every step
	_set_notice("")


func _build_map_panel() -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"SettingRow"
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	panel.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 16)
	column.add_child(header)
	_politics_check = CheckBox.new()
	_politics_check.text = "Political Overlay"
	_politics_check.toggled.connect(func(on: bool) -> void:
		draft.politics_shown = on
		_map_view.politics_shown = on)
	header.add_child(_politics_check)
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

	_map_view = MapView.new()
	_map_view.spinning = true
	_map_view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_map_view.custom_minimum_size = Vector2.ONE * 420.0
	column.add_child(_map_view)
	column.resized.connect(func() -> void:   # full size where there is room for it
		_map_view.custom_minimum_size = Vector2.ONE * clampf(column.size.x, 200.0, MAP_SIZE))
	_map_overlay = Button.new()
	_map_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_overlay.text = "Edit Map /\nSet Start Location"
	_map_overlay.clip_text = true   # never wider than the map
	_map_overlay.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.8))
	_map_overlay.add_theme_constant_override(&"outline_size", 10)   # readable on snow too
	_map_overlay.modulate.a = 0.0
	_map_overlay.pressed.connect(open_map_editor)
	var reveal := func() -> void: _map_overlay.modulate.a = 1.0 if _map_view.has_map() and not _map_view.loading else 0.0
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
	column.add_child(_map_status)
	_editor_button = UiButton.new()
	_editor_button.text = "Open Map Editor"
	_editor_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_editor_button.custom_minimum_size = Vector2(320, 0)
	_editor_button.activated.connect(open_map_editor)
	column.add_child(_editor_button)

	_add_row_panel(panel, [_politics_check, _map_overlay, _editor_button], func() -> Array:
		return ["World map", "The whole world: Ice at both poles, grassland and hills in between, and deserts on either side of the equator, mostly in the south.\n\n"
			+ "Political Overlay (off by default) shows the nations: the four great powers in their colors, neutral nations in grey, with their towns, roads, rail lines and, in a war, the front in red.\n\n"
			+ "The marker shows where you start, unless the start is random.\n\n"
			+ "The map editor changes how the map is generated (climate, continents, islands), paints your own map and its nations, sets a start point, and saves or loads maps."])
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


## Advanced opens at once; its map is dark, with a turning square, until it is ready.
func _on_advanced_toggled(shown: bool) -> void:
	draft.map_shown = shown
	_advanced.visible = shown
	_advanced_toggle.icon = UiIcons.get_icon("chevron_down" if shown else "chevron_right", UI.palette.text, 22)
	if shown:
		_politics_check.set_pressed_no_signal(draft.politics_shown)
		_map_view.politics_shown = draft.politics_shown
		if draft.map_is_current():
			_show_map()
		else:
			_map_view.loading = true
		_update_map.call_deferred()   # after the page has drawn itself open


## Generates the map if it's on show and out of date.
func _update_map() -> void:
	if is_advanced_shown():
		_generator.update()


func _show_map() -> void:
	var map := draft.map
	_map_view.loading = false
	_map_view.show_map(map)
	var stats := map.get_stats()
	var source := "Seed %d" % map.get_seed()
	if map.is_painted():
		source = "Painted map" if draft.map_name.is_empty() else "Painted map: %s" % draft.map_name
	var lines := ["%s  ·  %s  ·  Continents: %d  ·  Islands: %d  ·  Land: %d%%" % [
		source, WorldConfig.format_size(map.get_size_km()), stats.continents, stats.islands, roundi(stats.land_fraction * 100.0)]]
	var politics := map.get_politics()
	var player := int(politics.player)
	for nation: Dictionary in politics.nations:
		if int(nation.id) == player:
			lines.append("Your nation: %s" % nation.name)
	if not (politics.problems as PackedStringArray).is_empty():
		lines.append("Nations: %s" % " ".join(politics.problems))
	var made_for := WorldConfig.KIND_ORDER[clampi(int(politics.kind), 0, WorldConfig.KIND_ORDER.size() - 1)]
	if (politics.nations as Array).is_empty():
		lines.append("This map has no nations (it was saved before they were added). To add them, select Generate Nations in the map editor.")
	elif map.is_painted() and made_for != str(config.kind):
		lines.append("The nations of this painted map were made for %s. To make them for %s, select Generate Nations in the map editor." % [
			WorldConfig.KINDS[made_for].label, WorldConfig.KINDS[str(config.kind)].label])
	_map_status.text = "\n".join(lines)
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
	if _parent.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0, 12)
		_parent.add_child(gap)
	_parent.add_child(label)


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
	_parent.add_child(row)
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
		"Choose the kind of world and its size, then select Create World. The name and seed are filled in at random; change them if you like.\n\nAdvanced holds the map with its nations, the map editor, day length, the seasons, the weather and where you start.\n\nHover over any setting for details."]
	_info_title.text = info[0]
	_info_body.text = info[1] if _notice.is_empty() else "%s\n\n%s" % [info[1], _notice]
