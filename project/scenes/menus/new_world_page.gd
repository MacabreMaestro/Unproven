extends UiPage
## New World: set up a world's start conditions, then Create World.
##
##   World     name, seed, kind of world, era, progress, size, difficulty
##   Advanced  (folded) the map, with its nations (a click opens the map editor); exact size, sea,
##             numbers of nations, day length, days per month, travel speeds
##
## The kind of world is a preset: choosing it sets all the other values (WorldConfig.preset), which
## can then be changed. Which nation to play for is chosen after Create World (NationPage).
##
## Everything lives in Game.world_draft, which outlasts this page: settings stay as they are
## when you leave and come back, or open the map editor. Hovering or focusing anything describes
## it in the side panel.

const CONTROL_WIDTH := 480.0
const MAP_SIZE := 840.0
const SLIDER_STEPS := 1000.0
const REGENERATE_DELAY := 0.4
const MIN_SEA := 0.4
const MAX_SEA := 0.95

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
var _reveal_warning: Label
var _sea_slider: HSlider
var _sea_readout: Label
var _main_slider: HSlider
var _main_readout: Label
var _neutral_slider: HSlider
var _neutral_readout: Label
var _ship_slider: HSlider
var _ship_readout: Label
var _aircraft_slider: HSlider
var _aircraft_readout: Label
var _preset_button: UiButton
var _summary: Label
var _map_view: MapView
var _map_overlay: Button
var _map_status: Label
var _politics_check: CheckBox
var _seed_edit: LineEdit
var _seed_apply: UiButton
var _seed_new: UiButton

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
	_kind_option.allow_reselect = true   # choosing it again sets its values again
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


## Sets everything the way this kind of world is meant to be. A painted map keeps its size, if it
## is large enough, and its sea.
func select_kind(kind: String) -> void:
	if not WorldConfig.KINDS.has(kind):
		return
	var wanted := WorldConfig.preset(kind)
	if draft.has_painted_map():
		wanted.erase("water_fraction")
		wanted.size_km = maxf(float(config.size_km), WorldConfig.min_size_km(kind))
	config.kind = kind
	config.merge(wanted, true)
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


## Share of the world that is sea, 0..1.
func set_sea(share: float) -> void:
	config.water_fraction = clampf(share, MIN_SEA, MAX_SEA)
	_show_parameters()


func set_main_nations(count: int) -> void:
	if str(config.kind) != "world_war":
		config.main_nations = clampi(count, WorldConfig.MIN_MAIN_NATIONS, WorldConfig.MAX_MAIN_NATIONS)
	_show_parameters()


func set_neutral_nations(count: int) -> void:
	config.neutral_nations = clampi(count, WorldConfig.AUTO, WorldConfig.MAX_NEUTRAL_NATIONS)
	_show_parameters()


## km/h added to ships that travel. Close to what fits the world's size it goes on following that.
func set_ship_boost(kmh: float) -> void:
	config.ship_boost = _boost(kmh, WorldConfig.fitting_ship_boost(config.size_km), WorldConfig.most_ship_boost(config.size_km))
	_show_parameters()


func set_aircraft_boost(kmh: float) -> void:
	config.aircraft_boost = _boost(kmh, WorldConfig.fitting_aircraft_boost(config.size_km), WorldConfig.most_aircraft_boost(config.size_km))
	_show_parameters()


func _boost(kmh: float, fitting: float, most: float) -> float:
	return float(WorldConfig.AUTO) if absf(kmh - fitting) < most * 0.012 else clampf(snappedf(kmh, 5.0), 0.0, most)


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
	_create.disabled = true
	_create.text = "Creating World…"
	_generator.update()
	while _generator.is_running():
		await get_tree().process_frame
	var slot := save_new_world()
	if slot.is_empty():
		_creating = false
		_create.disabled = false
		_create.text = "Create World"
		return
	Game.play_new(slot)


## Saves the world being set up (replacing a world with the same name; the Create button asks
## first). Returns the slot, or "" on failure, explained in the side panel.
func save_new_world() -> String:
	if Storage.clean_name(str(config.name)).is_empty():
		config.name = WorldConfig.random_name()
	_generator.finish()
	if draft.map.get_stats().land_fraction <= 0.0:
		_set_notice("This map contains no land. Open the map editor and add some before creating the world.")
		return ""
	config.spawn_km = WorldConfig.start_to_array(WorldConfig.default_start(draft.map))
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
		else "Saves this world to its own slot. Next, choose your nation."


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
		body += "The map is made for it: two continents grow together where the front runs, and the main nations get the same share of land. Worlds of this kind are at least %s around.\n\n" % WorldConfig.format_km(WorldConfig.min_size_km(id))
	else:
		body += "The main nations share the world without a front.\n\n"
	var sets := WorldConfig.preset(id)
	body += "Choosing it sets every other value, which you can then change: %s, %s around, %d%% sea, %s for a day, technology %s.\n\n" % [
		WorldConfig.ERAS[sets.era], WorldConfig.format_km(sets.size_km), roundi(sets.water_fraction * 100.0),
		WorldConfig.format_duration(sets.cycle_minutes), WorldConfig.PROGRESS[sets.progress].to_lower()]
	return body + "For now the kind decides the nations, who is at war and where the front is. Missions, the economy and the fighting itself arrive in later updates."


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
	return "Decides which nation is suggested to you once the world is created: %s. In a war it is always one at war. You can choose any other.\n\nOther effects of the difficulty arrive in later updates." % which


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


func _painted_nations_note() -> String:
	return "\n\nThis map is painted, so its nations stay as they are until you select Generate Nations in the map editor." if draft.has_painted_map() else ""


func _travel_info(what: String, own: float, added: float, fitting: float, automatic: bool) -> String:
	var around := float(config.size_km) / (own + added) * 60.0
	return ("How much faster than its own speed every %s travels over long distances: %s added to whatever speed it was built for. It is added, not multiplied, so a small difference between two of them stays small.\n\n"
		+ "An average one of the Second World War makes %s by itself. With this it crosses a quarter of this world in %s and goes all the way around in %s.\n\n%s\n\n%s") % [what,
		WorldConfig.format_speed(added), WorldConfig.format_speed(own), WorldConfig.format_duration(roundf(around * 0.25)), WorldConfig.format_duration(roundf(around)),
		"It follows the size of the world." if automatic else "Set by hand. The value that fits a world of this size is %s." % WorldConfig.format_speed(fitting),
		LATER]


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
	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 24)
	_content.add_child(header)
	header.add_child(_advanced_toggle)
	# Beside the title, to be read before the map is on show.
	var warning := HBoxContainer.new()
	warning.add_theme_constant_override(&"separation", 8)
	header.add_child(warning)
	var warning_icon := TextureRect.new()
	warning_icon.texture = UiIcons.get_icon("warning", UI.palette.danger, 22)
	warning_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	warning.add_child(warning_icon)
	_reveal_warning = Label.new()
	_reveal_warning.theme_type_variation = &"Body"
	_reveal_warning.add_theme_color_override(&"font_color", UI.palette.danger)
	_reveal_warning.text = "Reveals the entire world map"
	_reveal_warning.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	warning.add_child(_reveal_warning)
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
	_sea_slider = _build_slider("Sea", MIN_SEA * 100.0, MAX_SEA * 100.0, func(v: float) -> void: set_sea(v / 100.0), func() -> Array:
		return ["Sea", "How much of the world is sea. Less sea brings the nations closer together, with more land borders; more sea leaves room for fleets. War and World War start at 55%, Peace and Sandbox at 70%.\n\nThe map editor sets the climate, continents and islands. A painted map keeps the sea it has."])
	_sea_readout = _last_readout
	_main_slider = _build_slider("Main nations", WorldConfig.MIN_MAIN_NATIONS, WorldConfig.MAX_MAIN_NATIONS, func(v: float) -> void:
		set_main_nations(roundi(v)), func() -> Array:
		return ["Main nations", "How many of the four main nations (Hallstrand, Meridian, Vostrel and Aokai) are in this world. Which ones is decided by the seed. Each gets the same share of land; the rest goes to neutral nations.\n\nWar needs two. World War always has all four, two on each side." + _painted_nations_note()])
	_main_readout = _last_readout
	_neutral_slider = _build_slider("Neutral nations", WorldConfig.AUTO, WorldConfig.MAX_NEUTRAL_NATIONS, func(v: float) -> void:
		set_neutral_nations(roundi(v)), func() -> Array:
		return ["Neutral nations", "How many smaller nations there are besides the main ones. Automatic makes as many as fit the land that the main nations leave, so larger worlds have more.\n\nWith fewer, land is left that belongs to nobody. With more than there is room for, you get as many as fit; the text below the map says how many." + _painted_nations_note()])
	_neutral_readout = _last_readout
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
	_ship_slider = _build_slider("Travel speed: ships", 0.0, SLIDER_STEPS, func(v: float) -> void:
		set_ship_boost(v / SLIDER_STEPS * WorldConfig.most_ship_boost(config.size_km)), func() -> Array:
		return ["Travel speed: ships", _travel_info("ship", WorldConfig.SHIP_KMH, WorldConfig.ship_boost(config), WorldConfig.fitting_ship_boost(config.size_km), float(config.ship_boost) < 0.0)])
	_ship_readout = _last_readout
	_aircraft_slider = _build_slider("Travel speed: aircraft", 0.0, SLIDER_STEPS, func(v: float) -> void:
		set_aircraft_boost(v / SLIDER_STEPS * WorldConfig.most_aircraft_boost(config.size_km)), func() -> Array:
		return ["Travel speed: aircraft", _travel_info("aircraft", WorldConfig.AIRCRAFT_KMH, WorldConfig.aircraft_boost(config), WorldConfig.fitting_aircraft_boost(config.size_km), float(config.aircraft_boost) < 0.0)])
	_aircraft_readout = _last_readout
	_preset_button = UiButton.new()
	_preset_button.text = "Reset to Preset"
	_preset_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_preset_button.custom_minimum_size = Vector2(320, 0)
	_preset_button.activated.connect(func() -> void: select_kind(str(config.kind)))
	_advanced.add_child(_preset_button)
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
	_sea_slider.set_value_no_signal(float(config.water_fraction) * 100.0)
	_main_slider.set_value_no_signal(WorldConfig.map_settings(config).great_powers)
	_main_slider.editable = kind != "world_war"
	_neutral_slider.set_value_no_signal(config.neutral_nations)
	_ship_slider.set_value_no_signal(WorldConfig.ship_boost(config) / WorldConfig.most_ship_boost(config.size_km) * SLIDER_STEPS)
	_aircraft_slider.set_value_no_signal(WorldConfig.aircraft_boost(config) / WorldConfig.most_aircraft_boost(config.size_km) * SLIDER_STEPS)
	_preset_button.disabled = WorldConfig.is_preset(config)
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
	_sea_readout.text = "%d%%" % roundi(float(config.water_fraction) * 100.0)
	_main_readout.text = str(int(_main_slider.value))
	_neutral_readout.text = "Automatic" if int(config.neutral_nations) < 0 else "None" if int(config.neutral_nations) == 0 else str(int(config.neutral_nations))
	_ship_readout.text = "+%s km/h" % WorldConfig.group_digits(roundi(WorldConfig.ship_boost(config)))
	_aircraft_readout.text = "+%s km/h" % WorldConfig.group_digits(roundi(WorldConfig.aircraft_boost(config)))
	_size_warning.visible = config.size_km > WorldConfig.LARGE_WORLD_KM
	_size_warning.text = "Exploration: not balanced for war. Larger than Large (%s): the larger a world, the longer its map takes to generate and load, the less detail its coastlines have, and the longer its continents take to cross." % WorldConfig.format_km(WorldConfig.LARGE_WORLD_KM)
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

	_politics_check = CheckBox.new()
	_politics_check.text = "Political Overlay"
	_politics_check.toggled.connect(func(on: bool) -> void:
		draft.politics_shown = on
		_map_view.politics_shown = on)
	_politics_check.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	column.add_child(_politics_check)

	_map_view = MapView.new()
	_map_view.spinning = true
	_map_view.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_map_view.custom_minimum_size = Vector2.ONE * 420.0
	column.add_child(_map_view)
	column.resized.connect(func() -> void:   # full size where there is room for it
		_map_view.custom_minimum_size = Vector2.ONE * clampf(column.size.x, 200.0, MAP_SIZE))
	_map_overlay = Button.new()
	_map_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_overlay.text = "Edit Map"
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

	_add_row_panel(panel, [_politics_check, _map_overlay], func() -> Array:
		return ["World map", "The whole world: Ice at both poles, grassland and hills in between, and deserts on either side of the equator, mostly in the south.\n\n"
			+ "Political Overlay (off by default) shows the nations: the main nations in their colors, neutral nations in grey, with their towns, roads, rail lines and, in a war, the front in red.\n\n"
			+ "Click the map to open the map editor. It changes how the map is generated (climate, continents, islands), paints your own map and its nations, and saves or loads maps."])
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
	var main := 0
	var suggested := ""
	for nation: Dictionary in politics.nations:
		main += 1 if int(nation.great) >= 0 else 0
		if int(nation.id) == player:
			suggested = nation.name
	if not (politics.nations as Array).is_empty():
		lines.append("Main nations: %d  ·  Neutral nations: %d%s" % [main, politics.nations.size() - main, "  ·  Suggested to you: %s" % suggested if not suggested.is_empty() else ""])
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


## The seed buttons, which depend on the map.
func _refresh_map_controls() -> void:
	var value := WorldConfig.parse_seed(_seed_edit.text)
	_seed_apply.disabled = value < 0 or (value == int(config.seed) and not draft.has_painted_map())
	_seed_apply.requires_confirmation = draft.has_painted_map()
	_seed_new.requires_confirmation = draft.has_painted_map()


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
		"Choose the kind of world, then select Create World. The kind sets everything else; change what you like. The name and seed are filled in at random.\n\nAdvanced holds the map with its nations and the map editor, the sea, the numbers of nations, day length, the seasons and travel speeds. Opening it shows the entire world.\n\nYou choose your nation after creating the world.\n\nHover over any setting for details."]
	_info_title.text = info[0]
	_info_body.text = info[1] if _notice.is_empty() else "%s\n\n%s" % [info[1], _notice]
