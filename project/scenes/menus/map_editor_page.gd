extends UiPage
## Map editor: changes the map of the world being set up (Game.world_draft), so "Return to Settings"
## and Esc simply return to the New World page with whatever is shown here.
##
##   Generate    seed, water, biome shares, continents, islands. The map follows every change,
##               until it has been painted: then Generate asks before replacing the painting.
##   Paint       land, ocean, terrain and biome brushes, smoothing, rivers, lakes and volcanoes,
##               start point, undo / redo. All work on the map happens on a worker, step by step
##               (_later), so drawing never stutters.
##   Nations     Political Overlay, Generate Nations (for the kind of world on the New World page),
##               a brush for each nation and for unclaimed land, and what the map holds in towns,
##               sites and routes. Those are worked out again after every stroke, undo and redo.
##   Saved maps  the map library: load, rename, delete. Save map (top) stores the current map
##               with all its settings.
##
## Its controls (painting, zoom, pan, brush size, undo / redo) are in InputActions.

const REGENERATE_DELAY := 0.25
const MIN_BRUSH := 1.0     # radius in degrees on the globe
const MAX_BRUSH := 32.0
const SPAWN_TOOL := -1
const PAINT_TAB := 1
const NATIONS_TAB := 2

## Tool id (UnpWorldMap brush or SPAWN_TOOL) -> [label, colour, hint]
const TOOLS := {
	UnpWorldMap.BRUSH_LAND: ["Land", Color("7ea052"), "Raises land out of the sea. Coasts come out smooth. Rivers, lakes and volcanoes under it are removed."],
	UnpWorldMap.BRUSH_OCEAN: ["Ocean", Color("1e4a7e"), "Sinks land below the sea. Small waters cut off from the ocean fill in again. Rivers, lakes and volcanoes under it are removed."],
	UnpWorldMap.BRUSH_PLAINS: ["Plains", Color("a9b977"), "Flattens hills and mountains."],
	UnpWorldMap.BRUSH_HILLS: ["Hills", Color("46703c"), "Rolling hills."],
	UnpWorldMap.BRUSH_MOUNTAINS: ["Mountains", Color("7a7266"), "Mountain ranges. Wide areas grow the tallest peaks; by the sea they form cliffs."],
	UnpWorldMap.BRUSH_SMOOTH: ["Smooth", Color("8fa3c4"), "Evens out coasts, terrain and biome borders."],
	UnpWorldMap.BRUSH_GRASSLAND: ["Grassland", Color("7ea052"), "Turns land into grassland. The land keeps its shape."],
	UnpWorldMap.BRUSH_DESERT: ["Desert", Color("d6a05c"), "Turns land into desert. Mountains in a desert stay low and never have snow."],
	UnpWorldMap.BRUSH_ARCTIC: ["Arctic", Color("d6dee0"), "Turns land into arctic."],
	UnpWorldMap.BRUSH_RAINFOREST: ["Rainforest", Color("2f6a2a"), "Turns land into rainforest: thick, tall trees with vines, ferns and palms on dark green ground."],
	UnpWorldMap.BRUSH_RIVER: ["River", Color("4a9be0"), "Draw where a river should run. It finds its own bed along the line, downhill to the sea."],
	UnpWorldMap.BRUSH_LAKE: ["Lake", Color("6fb6e8"), "Draw a lake. Its water fills what is drawn; only tall hills in it stay islands."],
	UnpWorldMap.BRUSH_VOLCANO: ["Volcano", Color("c0492e"), "Click a mountain for a volcano: one each click, on the highest mountain within the brush. The brush size sets the size of the volcano."],
	UnpWorldMap.BRUSH_BARE: ["Remove", Color("96927f"), "Removes rivers, lakes and volcanoes, and keeps new ones away."],
	SPAWN_TOOL: ["Set Start Location", Color("ffc754"), "Click on land to choose where this world begins."],
}
const TERRAIN_TOOLS := [UnpWorldMap.BRUSH_LAND, UnpWorldMap.BRUSH_OCEAN, UnpWorldMap.BRUSH_SMOOTH,
	UnpWorldMap.BRUSH_PLAINS, UnpWorldMap.BRUSH_HILLS, UnpWorldMap.BRUSH_MOUNTAINS]
const BIOME_TOOLS := [UnpWorldMap.BRUSH_GRASSLAND, UnpWorldMap.BRUSH_DESERT, UnpWorldMap.BRUSH_ARCTIC, UnpWorldMap.BRUSH_RAINFOREST]

const DETAIL_TOOLS := [UnpWorldMap.BRUSH_RIVER, UnpWorldMap.BRUSH_LAKE, UnpWorldMap.BRUSH_VOLCANO, UnpWorldMap.BRUSH_BARE]

const ISLAND_LEVELS := {"None": 0.0, "Few": 0.5, "Normal": 1.0, "Many": 2.0}

@onready var _view: MapView = %Map
@onready var _view_tabs: TabBar = %ViewTabs
@onready var _status: Label = %Status
@onready var _name_edit: LineEdit = %MapName
@onready var _save: UiButton = %Save
@onready var _tabs: TabContainer = %Tabs
@onready var _hint: Label = %Hint

var draft: WorldDraft
var config: Dictionary:
	get: return draft.config

var _generator: MapGenerator
var _timer: Timer

var _seed_edit: LineEdit
var _seed_apply: UiButton
var _seed_new: UiButton
var _generate: UiButton
var _blank: UiButton
var _water: HSlider
var _biomes := {}             # "arctic" | "grass" | "desert" | "rainforest" -> HSlider (percent of land)
var _readouts := {}           # HSlider -> Label
var _continents: OptionButton
var _islands: OptionButton

var _tool: int = UnpWorldMap.BRUSH_LAND
var _tool_buttons := {}       # tool id -> Button
var _size: HSlider            # brush radius in degrees
var _strength: HSlider
var _undo: UiButton
var _redo: UiButton
var _painting := false
var _steps: Array[Callable] = []   # work on the map, in order, for the worker
var _task := -1
var _revision := -1           # of the map when it was last taken in (_map_edited)
var _last_dab := Vector3.UP

var _nation := 0              # the nation the Nations tab paints: its number in the map's politics, 0 = nobody
var _nation_list: VBoxContainer
var _nation_size: HSlider     # brush radius in degrees on the Nations tab
var _nation_info: Label
var _politics_check: CheckBox
var _generate_nations: UiButton
var _nations_shown := []      # what the list was built from
var _library: VBoxContainer
var _load_buttons: Array[UiButton] = []
var _stats := ""


func _ready() -> void:
	super()
	draft = Game.world_draft
	_generator = MapGenerator.new(draft)
	_generator.started.connect(_refresh)
	_generator.map_changed.connect(func() -> void:
		_show_map()
		_show_settings())
	add_child(_generator)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = REGENERATE_DELAY
	_timer.timeout.connect(_generator.update)
	add_child(_timer)

	_build_generate(_add_tab("Generate"))
	_build_paint(_add_tab("Paint"))
	_build_nations(_add_tab("Nations"))
	_library = _add_tab("Saved Maps")
	_refresh_library()
	_tabs.tab_changed.connect(func(_i: int) -> void: _refresh_tool())

	_view.interactive = true
	_view.spinning = true
	_view.show_axis = true
	_view.flat = draft.map_flat
	_view_tabs.add_tab("Globe")
	_view_tabs.add_tab("Flat Map")
	_view_tabs.current_tab = 1 if draft.map_flat else 0
	_view_tabs.tab_changed.connect(show_flat)
	_view.pressed.connect(_on_map_pressed)
	_view.dragged.connect(_on_map_dragged)
	_view.released.connect(_end_stroke)
	_view.hovered.connect(_on_map_hovered)
	_view.details_shown.connect(_on_details_shown)
	_view.unhovered.connect(func() -> void: _status.text = _stats)
	_name_edit.text = draft.map_name
	_name_edit.text_changed.connect(func(_t: String) -> void: _refresh())
	_name_edit.text_submitted.connect(func(_t: String) -> void: _save.trigger())
	_save.confirm_text = "Confirm overwrite"
	_save.activated.connect(save_map)
	(%Done as UiButton).activated.connect(go_back)

	_show_settings()
	_refresh_tool()
	if draft.map_is_current():
		_show_map()
	else:
		_generator.update()


## Esc and "Return to Settings": back to the New World page.
func go_back() -> void:
	_end_stroke()
	_finish_steps()
	if draft.has_painted_map():
		WorldConfig.adopt_map(config, draft.map)   # drop Generate changes that weren't used
	Game.open_new_world()


func _process(_delta: float) -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		_steps_done()
	if not _steps.is_empty():
		_task = WorkerThreadPool.add_task(_do_steps.bind(draft.map, _steps, _view.politics_shown), true, "Paint map")
		_steps = []
	_view.busy = _is_working() or _painting


func _exit_tree() -> void:
	_finish_steps()


# ------------------------------------------------------------------ work on the map

func _later(step: Callable) -> void:
	_steps.append(step)
	_view.busy = true


## The map belongs to the worker until this is false.
func _is_working() -> bool:
	return _task >= 0 or not _steps.is_empty()


static func _do_steps(map: UnpWorldMap, steps: Array[Callable], politics: bool) -> void:
	for step in steps:
		step.call()
	map.refresh_stroke()
	map.update_picture()
	if politics:
		map.update_politics_picture()


func _steps_done() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if not _painting and _steps.is_empty() and draft.map.get_revision() != _revision:
		_map_edited()
	else:
		_view.show_map(draft.map)


## Waits for the map to be up to date.
func _finish_steps() -> void:
	while _is_working():
		if _task < 0:
			_task = WorkerThreadPool.add_task(_do_steps.bind(draft.map, _steps, _view.politics_shown), true, "Paint map")
			_steps = []
		_steps_done()
	_view.busy = _painting


## The rivers on show are the real ones now: no more dots where they were drawn.
func _on_details_shown() -> void:
	if not _is_working() and not _painting and draft.map and draft.map.has_fresh_features():
		_later(draft.map.settle_features)


func _unhandled_input(event: InputEvent) -> void:
	if InputActions.triggered(event, &"redo", true):
		redo()
	elif InputActions.triggered(event, &"undo", true):
		undo()
	elif InputActions.triggered(event, &"brush_smaller", true):
		(_nation_size if _tabs.current_tab == NATIONS_TAB else _size).value -= 1.0
	elif InputActions.triggered(event, &"brush_larger", true):
		(_nation_size if _tabs.current_tab == NATIONS_TAB else _size).value += 1.0
	else:
		super(event)
		return
	get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ public (also used by tests)

func is_generating() -> bool:
	return _generator.is_running() or not _timer.is_stopped()


func select_tab(index: int) -> void:
	_tabs.current_tab = index


## 1 = the map unrolled, 0 = the globe.
func show_flat(index: int) -> void:
	_view_tabs.current_tab = index
	draft.map_flat = index == 1
	_view.flat = draft.map_flat


func select_tool(tool: int) -> void:
	(_tool_buttons[tool] as Button).button_pressed = true


## Radius in degrees.
func set_brush_size(radius: float) -> void:
	_size.value = radius


## One whole stroke between two places (directions, see MapView).
func paint_line(from: Vector3, to: Vector3) -> void:
	_on_map_pressed(from)
	_on_map_dragged(to)
	_end_stroke()
	_finish_steps()


func undo() -> void:
	_step_back(draft.map.undo if draft.map else Callable())


func redo() -> void:
	_step_back(draft.map.redo if draft.map else Callable())


func _step_back(step: Callable) -> void:
	if not _painting and _can_edit():
		_later(step)
		_later(draft.map.derive_politics)   # towns and roads follow the land and the nations


## The nation the Nations tab paints (0: nobody).
func select_nation(nation: int) -> void:
	_nation = nation
	_list_nations(true)
	_refresh_tool()


## Makes the nations again from scratch, for the kind of world set on the New World page.
func generate_nations() -> void:
	if not _can_edit() or _painting:
		return
	var kind := int(WorldConfig.KINDS[str(config.kind)].map)
	var difficulty := maxi(0, WorldConfig.DIFFICULTY_ORDER.find(str(config.difficulty)))
	_later(draft.map.generate_politics.bind(kind, difficulty))
	_nation = 0


## Saves the map to the library under the name at the top.
func save_map() -> void:
	_end_stroke()
	_finish_steps()
	_timer.stop()
	_generator.finish()
	var map_name := Storage.clean_name(_name_edit.text)
	if MapLibrary.save(map_name, draft.map).is_empty():
		_hint.text = "The map could not be saved. Please check the available disk space."
		return
	draft.map_name = map_name
	draft.map_saved = true
	_name_edit.text = map_name
	_show_map()
	_refresh_library()
	_hint.text = "Map \"%s\" saved, including its settings." % map_name


func load_map(id: String) -> void:
	var map := MapLibrary.load_map(id)
	if map == null:
		_hint.text = "The map could not be read. The file may be damaged."
		return
	_end_stroke()
	_finish_steps()
	_timer.stop()
	_generator.finish()   # so a map still being made can't replace the loaded one
	var map_name := ""
	for meta in MapLibrary.list_maps():
		if meta.id == id:
			map_name = str(meta.get("name", ""))
	draft.use_map(map, map_name)
	_name_edit.text = map_name
	_view.reset_view()
	_show_settings()
	_show_map()
	_refresh_library()
	_hint.text = "Map \"%s\" loaded." % map_name


## Returns "" or why the name wasn't accepted.
func rename_map(new_name: String, id: String) -> String:
	var was_current := not draft.map_name.is_empty() and MapLibrary.find(draft.map_name) == id
	match MapLibrary.rename(id, new_name):
		OK:
			if was_current:
				draft.map_name = new_name
				_name_edit.text = new_name
			_refresh()
			return ""
		ERR_ALREADY_EXISTS: return "Another map already has this name."
		ERR_INVALID_PARAMETER: return "Enter a name."
	return "The map could not be renamed."


func delete_map(id: String) -> void:
	var was_current := not draft.map_name.is_empty() and MapLibrary.find(draft.map_name) == id
	if MapLibrary.delete(id) != OK:
		_hint.text = "The map could not be deleted."
	elif was_current:
		draft.map_name = ""      # the map stays open, but is no longer stored anywhere
		draft.map_saved = false
	_refresh_library()
	_refresh()


## Open ocean only, to paint a world from scratch.
func start_blank() -> void:
	config.blank = true
	_replace_map()
	_view.reset_view()


## Generates from the current settings, replacing a painted map.
func generate() -> void:
	config.blank = false
	_replace_map()


# ------------------------------------------------------------------ generate tab

func _build_generate(page: VBoxContainer) -> void:
	var seed_row := HBoxContainer.new()
	seed_row.add_theme_constant_override(&"separation", 10)
	_seed_edit = LineEdit.new()
	_seed_edit.max_length = WorldConfig.MAX_SEED_DIGITS
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.tooltip_text = "The same seed and settings always make exactly the same map."
	_seed_edit.text_changed.connect(_on_seed_text_changed)
	_seed_edit.text_submitted.connect(func(_t: String) -> void: _seed_apply.trigger())
	seed_row.add_child(_seed_edit)
	_seed_apply = _small_button("Apply Seed", func() -> void: use_seed(WorldConfig.parse_seed(_seed_edit.text)))
	_seed_apply.confirm_text = "Discard painting?"
	seed_row.add_child(_seed_apply)
	_seed_new = _small_button("", func() -> void: use_seed(WorldConfig.random_seed()))
	_seed_new.icon = UiIcons.get_icon("refresh", UI.palette.text, 32)
	_seed_new.confirm_text = "Discard?"
	_seed_new.tooltip_text = "Random seed"
	seed_row.add_child(_seed_new)
	_add_field(page, "Seed", seed_row)

	_water = _add_slider(page, "Water", 40.0, 95.0, "Share of the world that is ocean.")
	_water.value_changed.connect(func(v: float) -> void:
		config.water_fraction = v / 100.0
		_settings_changed())
	for biome: Array in [["arctic", "Arctic", "Share of the land that is arctic. The other biomes make room."],
			["grass", "Grassland", "Share of the land that is grassland and hills. The other biomes make room."],
			["desert", "Desert", "Share of the land that is desert. The other biomes make room."],
			["rainforest", "Rainforest", "Share of the land that is rainforest, in the hottest and wettest places, most of all near the sea. Only such land can be rainforest, so a world may have less than this. The other biomes make room."]]:
		var slider := _add_slider(page, biome[1], 0.0, 100.0, biome[2])
		slider.value_changed.connect(set_biome_share.bind(biome[0]))
		_biomes[biome[0]] = slider

	_continents = OptionButton.new()
	_continents.add_item("Automatic")
	for count in WorldConfig.MAX_CONTINENTS:
		_continents.add_item(str(count + 1))
	_continents.tooltip_text = "How many continents to place. Some may merge into one. Automatic picks by world size."
	_continents.item_selected.connect(func(i: int) -> void:
		config.continents = i
		_settings_changed())
	_add_field(page, "Continents", _continents)
	_islands = OptionButton.new()
	for label: String in ISLAND_LEVELS:
		_islands.add_item(label)
	_islands.item_selected.connect(func(i: int) -> void:
		config.islands = ISLAND_LEVELS.values()[i]
		_settings_changed())
	_add_field(page, "Islands", _islands)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 10)
	_generate = _small_button("Generate Map", generate)
	_generate.tooltip_text = "Replaces the painted map with one generated from these settings."
	_generate.confirm_text = "Discard painting?"
	_generate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(_generate)
	_blank = _small_button("Blank Map", start_blank)
	_blank.tooltip_text = "Starts with open ocean, ready for painting."
	_blank.confirm_text = "Discard painting?"
	_blank.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(_blank)
	page.add_child(buttons)


## The four biome shares always add up to 100%: the other three keep their proportion.
func set_biome_share(percent: float, biome: String) -> void:
	var shares := {"arctic": float(config.arctic_fraction), "desert": float(config.desert_fraction), "rainforest": float(config.rainforest_fraction)}
	shares["grass"] = maxf(0.0, 1.0 - shares.arctic - shares.desert - shares.rainforest)
	var wanted := clampf(percent / 100.0, 0.0, 1.0)
	var others: float = 1.0 - shares[biome]
	for other: String in shares:
		if other != biome:
			shares[other] = (1.0 - wanted) * (shares[other] / others if others > 0.0001 else 0.5)
	shares[biome] = wanted
	config.arctic_fraction = snappedf(shares.arctic, 0.0001)
	config.desert_fraction = minf(snappedf(shares.desert, 0.0001), 1.0 - config.arctic_fraction)
	config.rainforest_fraction = minf(snappedf(shares.rainforest, 0.0001), 1.0 - config.arctic_fraction - config.desert_fraction)
	_show_biomes()
	_settings_changed()


func _on_seed_text_changed(text: String) -> void:
	var digits := WorldConfig.digits_only(text)
	if digits != text:
		var caret := _seed_edit.caret_column - (text.length() - digits.length())
		_seed_edit.text = digits
		_seed_edit.caret_column = maxi(0, caret)
	_refresh()


func use_seed(value: int) -> void:
	if value < 0:
		return
	config.seed = value
	_seed_edit.text = str(value)
	generate()


## A Generate setting changed: an unpainted map follows, a painted one waits for Generate.
func _settings_changed() -> void:
	config.blank = false
	if not draft.has_painted_map():
		_timer.start()
	_refresh()


func _replace_map() -> void:
	_end_stroke()
	_finish_steps()
	_timer.stop()
	if draft.has_painted_map():
		draft.discard_map()
	_generator.update()
	_show_settings()


## Puts every setting from `config` into its control.
func _show_settings() -> void:
	if not _seed_edit.has_focus():
		_seed_edit.text = str(config.seed)
	_set_slider(_water, config.water_fraction * 100.0)
	_show_biomes()
	_continents.select(clampi(int(config.continents), 0, WorldConfig.MAX_CONTINENTS))
	var level := ISLAND_LEVELS.values().find(float(config.islands))
	_islands.select(level if level >= 0 else 2)
	_refresh_readout(_size)   # in km, so it depends on the world size
	if _nation_size:
		_refresh_readout(_nation_size)
	_refresh()


func _show_biomes() -> void:
	_set_slider(_biomes.arctic, config.arctic_fraction * 100.0)
	_set_slider(_biomes.desert, config.desert_fraction * 100.0)
	_set_slider(_biomes.rainforest, config.rainforest_fraction * 100.0)
	_set_slider(_biomes.grass, maxf(0.0, 1.0 - config.arctic_fraction - config.desert_fraction - config.rainforest_fraction) * 100.0)


# ------------------------------------------------------------------ paint tab

func _build_paint(page: VBoxContainer) -> void:
	var group := ButtonGroup.new()
	_add_tools(page, "Land and Terrain", TERRAIN_TOOLS, group)
	_add_tools(page, "Biomes", BIOME_TOOLS, group)
	_add_tools(page, "Rivers, Lakes and Volcanoes", DETAIL_TOOLS, group)
	_add_tools(page, "Start Location", [SPAWN_TOOL], group)

	_size = _add_slider(page, "Brush size", MIN_BRUSH, MAX_BRUSH, "Width of the brush on the ground. Keys: %s smaller, %s larger." % [InputActions.text(&"brush_smaller"), InputActions.text(&"brush_larger")])
	_size.value = 8.0
	_size.value_changed.connect(func(_v: float) -> void: _refresh_tool())
	_strength = _add_slider(page, "Strength", 10.0, 100.0, "How fully terrain and biome brushes apply.")
	_strength.value = 100.0

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 10)
	_undo = _small_button("Undo", undo)
	_undo.tooltip_text = InputActions.text(&"undo", true)
	_undo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(_undo)
	_redo = _small_button("Redo", redo)
	_redo.tooltip_text = InputActions.text(&"redo", true)
	_redo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(_redo)
	page.add_child(buttons)


func _add_tools(page: VBoxContainer, title: String, tools: Array, group: ButtonGroup) -> void:
	var label := Label.new()
	label.theme_type_variation = &"Body"
	label.text = title
	page.add_child(label)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 8)
	page.add_child(grid)
	for id: int in tools:
		var button := Button.new()
		button.theme_type_variation = &"SmallButton"
		button.toggle_mode = true
		button.button_group = group
		button.text = TOOLS[id][0]
		button.icon = UiIcons.get_icon("dot", TOOLS[id][1], 18)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.tooltip_text = TOOLS[id][2]
		button.button_pressed = id == _tool
		button.toggled.connect(func(on: bool) -> void:
			if on:
				_tool = id
				_refresh_tool())
		grid.add_child(button)
		_tool_buttons[id] = button


func _can_edit() -> bool:
	return draft.map != null and draft.map.is_generated() and not is_generating()


func _on_map_pressed(at: Vector3) -> void:
	if not _tabs.current_tab in [PAINT_TAB, NATIONS_TAB] or not _can_edit():
		return
	if _tabs.current_tab == NATIONS_TAB:
		_painting = true
		_later(draft.map.set_brush_nation.bind(_nation))
		_later(draft.map.begin_stroke.bind(UnpWorldMap.BRUSH_NATION))
		_last_dab = at
		_dab(at)
		return
	if _tool == SPAWN_TOOL:
		_finish_steps()
		_place_start(at)
		return
	_painting = true
	_later(draft.map.begin_stroke.bind(_tool))
	_last_dab = at
	_dab(at)


func _on_map_dragged(at: Vector3) -> void:
	if not _painting:
		return
	# Evenly spaced dabs along the shortest way, so fast strokes have no gaps.
	var way := _last_dab.angle_to(at)
	var axis := _last_dab.cross(at)
	if way < 0.0001 or axis.length_squared() < 1e-12:
		return
	axis = axis.normalized()
	var spacing := deg_to_rad(_brush_degrees()) * 0.2
	if _tool == UnpWorldMap.BRUSH_RIVER and _tabs.current_tab == PAINT_TAB:   # draws the line between two places itself
		_last_dab = at
		_dab(at)
		return
	while way >= spacing:
		_last_dab = _last_dab.rotated(axis, spacing)
		way -= spacing
		_dab(_last_dab)


func _dab(at: Vector3) -> void:
	var strength := 1.0 if _tabs.current_tab == NATIONS_TAB else _strength.value / 100.0
	_later(draft.map.paint.bind(at, deg_to_rad(_brush_degrees()), strength))


## The brush radius of the tab on show, in degrees.
func _brush_degrees() -> float:
	return _nation_size.value if _tabs.current_tab == NATIONS_TAB else _size.value


func _end_stroke() -> void:
	if not _painting:
		return
	_painting = false
	_later(draft.map.end_stroke)
	_later(draft.map.derive_politics)   # towns and roads follow the land and the nations


func _map_edited() -> void:
	draft.map_saved = false
	if draft.custom_spawn is Vector3 and not draft.map.is_land(draft.custom_spawn_km()):
		draft.custom_spawn = null
		if config.spawn_mode == "custom":
			config.spawn_mode = "center"
		_hint.text = "The start location is now under water and has been removed."
	if draft.has_painted_map():
		WorldConfig.adopt_map(config, draft.map)
	_show_map()
	_show_settings()


func _place_start(at: Vector3) -> void:
	var km := draft.map.position_of(at)
	if not draft.map.is_land(km):
		_hint.text = "The start location must be on land."
		return
	draft.set_custom_spawn(km)
	_refresh_marker()
	_hint.text = "Start location set to %s. The nearest flat ground is used." % WorldConfig.format_place(at)


func _refresh_tool() -> void:
	var painting := _tabs.current_tab == PAINT_TAB
	var nations := _tabs.current_tab == NATIONS_TAB
	# A river is a line: its brush only shows where it is.
	_view.brush_radius = deg_to_rad(_nation_size.value) if nations else 0.0 if not painting or _tool == SPAWN_TOOL \
		else 0.006 if _tool == UnpWorldMap.BRUSH_RIVER else deg_to_rad(_size.value)
	_view.politics_shown = nations or draft.politics_shown
	if painting:
		_hint.text = TOOLS[_tool][2]
	elif nations:
		_hint.text = "Paint land to give it to the nation selected above; Nobody leaves it unclaimed. Towns, roads and rail lines are worked out again after each stroke."
	elif _tabs.current_tab == 0:
		_hint.text = "The map updates as settings change. Use the Paint tab to edit it manually."
	else:
		_hint.text = "Saved maps include their settings and painting, and can be used for any new world."
	_refresh()


# ------------------------------------------------------------------ nations tab

func _build_nations(page: VBoxContainer) -> void:
	_politics_check = CheckBox.new()
	_politics_check.text = "Political Overlay on Every Tab"
	_politics_check.tooltip_text = "This tab always shows the nations, towns, roads and rail lines. This shows them on the other tabs and on the New World page too."
	_politics_check.button_pressed = draft.politics_shown
	_politics_check.toggled.connect(func(on: bool) -> void:
		draft.politics_shown = on
		_refresh_tool())
	page.add_child(_politics_check)
	_generate_nations = _small_button("Generate Nations", generate_nations)
	_generate_nations.requires_confirmation = true
	_generate_nations.confirm_text = "Replace the nations?"
	_generate_nations.tooltip_text = "Divides the land among the four great powers and neutral nations again, for the kind of world and difficulty set on the New World page."
	page.add_child(_generate_nations)
	var label := Label.new()
	label.theme_type_variation = &"Body"
	label.text = "Paint Land For"
	page.add_child(label)
	_nation_list = VBoxContainer.new()
	_nation_list.add_theme_constant_override(&"separation", 6)
	page.add_child(_nation_list)
	_nation_size = _add_slider(page, "Brush size", MIN_BRUSH, MAX_BRUSH, "Width of the brush on the ground. Keys: %s smaller, %s larger." % [InputActions.text(&"brush_smaller"), InputActions.text(&"brush_larger")])
	_nation_size.value = 6.0
	_nation_size.value_changed.connect(func(_v: float) -> void: _refresh_tool())
	var heading := Label.new()
	heading.theme_type_variation = &"Body"
	heading.text = "Towns and Infrastructure"
	page.add_child(heading)
	_nation_info = Label.new()
	_nation_info.theme_type_variation = &"Caption"
	_nation_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_nation_info)


## The map's nation with this number, {} for nobody.
func _nation_named(id: int) -> Dictionary:
	if draft.map == null or id <= 0:
		return {}
	for nation: Dictionary in draft.map.get_politics().nations:
		if int(nation.id) == id:
			return nation
	return {}


## One button for each nation the map has, and Nobody; what the map holds in towns and routes.
func _list_nations(force: bool) -> void:
	if _nation_list == null or draft.map == null or not draft.map.is_generated():
		return
	var politics := draft.map.get_politics()
	var now := [politics.nations.map(func(n: Dictionary) -> Array: return [n.name, n.color, roundi(float(n.area_km2))]), _nation]
	if now.hash() != _nations_shown.hash() or force:
		_nations_shown = now
		for child in _nation_list.get_children():
			_nation_list.remove_child(child)
			child.queue_free()
		var group := ButtonGroup.new()
		var entries: Array = [{"id": 0, "name": "Nobody", "color": Color(0.6, 0.61, 0.62), "great": -1, "area_km2": 0.0, "side": 0}]
		entries.append_array(politics.nations)
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override(&"h_separation", 8)
		grid.add_theme_constant_override(&"v_separation", 6)
		_nation_list.add_child(grid)
		for nation: Dictionary in entries:
			var button := Button.new()
			button.theme_type_variation = &"SmallButton"
			button.toggle_mode = true
			button.button_group = group
			button.text = str(nation.name)
			button.icon = UiIcons.get_icon("dot", nation.color, 18)
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.clip_text = true
			button.button_pressed = int(nation.id) == _nation
			var role := "Great power" if int(nation.great) >= 0 else ("Unclaimed land" if int(nation.id) == 0 else "Neutral nation")
			if int(nation.side) > 0:
				role += ", side %d" % int(nation.side)
			if int(nation.id) == int(politics.player):
				role += ", your nation"
			button.tooltip_text = "%s%s" % [role, "" if int(nation.id) == 0 else "  ·  %s km²" % WorldConfig.group_digits(roundi(float(nation.area_km2)))]
			var id := int(nation.id)
			button.toggled.connect(func(on: bool) -> void:
				if on:
					_nation = id
					_refresh_tool())
			grid.add_child(button)
	var towns := draft.map.get_settlements()
	var count := {"Capital": 0, "City": 0, "Town": 0, "Village": 0}
	for town: Dictionary in towns:
		count[town.kind] += 1
	var routes := {"Rail Line": 0, "Two-Lane Road": 0, "Dirt Road": 0}
	for route: Dictionary in draft.map.get_routes():
		routes[route.kind] += 1
	var text := "%d capitals, %d cities, %d towns and %d villages, each with its own size and seed. %d rail lines, %d two-lane roads and %d dirt roads. %d sites for docks, factories, airfields and the like, and %d areas set aside for buildings%s." % [
		count.Capital, count.City, count.Town, count.Village, routes["Rail Line"], routes["Two-Lane Road"], routes["Dirt Road"],
		int(politics.sites), int(politics.areas), ", battle lines and trenches" if int(politics.fronts) > 0 else ""]
	text += "\n\nThey follow from the land and its nations, so they change as you paint. Buildings arrive in a later update."
	if not (politics.problems as PackedStringArray).is_empty():
		text += "\n\nCheck: %s" % " ".join(politics.problems)
	_nation_info.text = text


# ------------------------------------------------------------------ saved maps tab

func _refresh_library() -> void:
	_load_buttons.clear()
	for child in _library.get_children():
		_library.remove_child(child)
		child.queue_free()
	var maps := MapLibrary.list_maps()
	if maps.is_empty():
		var empty := Label.new()
		empty.theme_type_variation = &"Body"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.text = "No saved maps. Enter a name above and select Save Map."
		_library.add_child(empty)
	for meta in maps:
		_library.add_child(_library_row(meta))


func _library_row(meta: Dictionary) -> Control:
	var id := str(meta.id)
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 16)
	row.add_child(box)
	var picture := TextureRect.new()
	picture.texture = MapFile.load_picture(MapLibrary.map_dir(id))
	picture.custom_minimum_size = Vector2(176, 88)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(picture)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(column)
	var title := Label.new()
	title.text = str(meta.get("name", ""))
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(title)
	var details := Label.new()
	details.theme_type_variation = &"Caption"
	details.text = "%s  ·  %s  ·  %s" % ["Painted" if meta.get("painted", false) else "Seed %d" % int(meta.get("seed", 0)),
		WorldConfig.format_km(float(meta.get("size_km", 0.0))), Storage.format_date(float(meta.get("modified", 0.0)))]
	details.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(details)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 8)
	column.add_child(buttons)
	var load_button := _small_button("Load", load_map.bind(id))
	load_button.requires_confirmation = draft.has_unsaved_painting()
	load_button.confirm_text = "Discard painting?"
	_load_buttons.append(load_button)
	buttons.add_child(load_button)
	buttons.add_child(_small_button("Rename", func() -> void: UiRename.start(title, rename_map.bind(id))))
	var delete_button := _small_button("Delete", delete_map.bind(id))
	delete_button.requires_confirmation = true
	delete_button.confirm_text = "Confirm deletion"
	buttons.add_child(delete_button)
	return row


# ------------------------------------------------------------------ shared

func _show_map() -> void:
	_revision = draft.map.get_revision()
	_view.show_map(draft.map)
	var stats := draft.map.get_stats()
	var arctic: float = stats.arctic_fraction
	var desert: float = stats.desert_fraction
	var rainforest: float = stats.rainforest_fraction
	_stats = "%s  ·  Continents: %d  ·  Islands: %d  ·  Water: %d%%" % [WorldConfig.format_size(draft.map.get_size_km()),
		stats.continents, stats.islands, roundi(100.0 - stats.land_fraction * 100.0)]
	if stats.land_fraction > 0.0:
		_stats += "  ·  Arctic: %d%%  ·  Grassland: %d%%  ·  Desert: %d%%  ·  Rainforest: %d%%" % [
			roundi(arctic * 100.0), roundi((1.0 - arctic - desert - rainforest) * 100.0), roundi(desert * 100.0), roundi(rainforest * 100.0)]
	_status.text = _stats
	_refresh_marker(stats.land_fraction > 0.0)
	_list_nations(false)
	_refresh()


func _refresh_marker(has_land := true) -> void:
	var has_start: bool = config.spawn_mode != "random" and draft.map != null and has_land
	_view.marker = draft.map.direction_at(draft.start_point(0)) if has_start else null


## Which buttons are available, and which must ask first.
func _refresh() -> void:
	if _redo == null:
		return   # still building
	if _is_working():
		return   # again once that is done
	var painted := draft.has_painted_map()
	var editable := _can_edit()
	var value := WorldConfig.parse_seed(_seed_edit.text)
	_seed_apply.disabled = value < 0 or (value == int(config.seed) and not painted and not config.blank)
	for button: UiButton in [_seed_apply, _seed_new, _generate, _blank]:
		button.requires_confirmation = painted
	_generate.disabled = not painted and not config.blank
	_undo.disabled = not editable or not draft.map.can_undo()
	_redo.disabled = not editable or not draft.map.can_redo()

	var map_name := Storage.clean_name(_name_edit.text)
	_save.disabled = map_name.is_empty()
	_save.requires_confirmation = not Storage.same_name(map_name, draft.map_name) and not MapLibrary.find(map_name).is_empty()
	if not _save.requires_confirmation:
		_save.cancel_confirmation()
	for button in _load_buttons:
		button.requires_confirmation = draft.has_unsaved_painting()
	if _generator.is_running():
		_status.text = "Generating map…"


func _on_map_hovered(at: Vector3) -> void:
	if draft.map == null or _generator.is_running() or _is_working():
		return
	var km := draft.map.position_of(at)
	var height := draft.map.get_elevation_m(km)
	_status.text = "%s  ·  %s  ·  %s m %s" % [WorldConfig.format_place(at), draft.map.get_biome_name(km),
		WorldConfig.group_digits(absi(roundi(height))), "high" if height > 0.0 else "deep"]
	if _view.politics_shown and height > 0.0:
		var owner := draft.map.get_nation_at(km)
		var nation := _nation_named(owner)
		_status.text += "  ·  %s" % (str(nation.name) if not nation.is_empty() else "Unclaimed")


func _add_tab(title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_tabs.add_child(scroll)
	var page := VBoxContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override(&"separation", 14)
	scroll.add_child(page)
	return page


func _add_field(page: VBoxContainer, title: String, control: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(160, 0)
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	page.add_child(row)


func _add_slider(page: VBoxContainer, title: String, low: float, high: float, tip: String) -> HSlider:
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"FieldFrame"
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 14)
	frame.add_child(box)
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.tooltip_text = tip
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(0, 34)
	box.add_child(slider)
	var readout := Label.new()
	readout.theme_type_variation = &"Body"
	readout.custom_minimum_size = Vector2(90, 0)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(readout)
	_readouts[slider] = readout
	slider.value_changed.connect(func(_v: float) -> void: _refresh_readout(slider))
	_refresh_readout(slider)
	_add_field(page, title, frame)
	return slider


func _set_slider(slider: HSlider, value: float) -> void:
	slider.set_value_no_signal(value)
	_refresh_readout(slider)


func _refresh_readout(slider: HSlider) -> void:
	var text := "%d%%" % roundi(slider.value)
	if slider == _size or slider == _nation_size:   # brush width on the map
		text = "%d km" % maxi(1, roundi(slider.value * 2.0 / 360.0 * float(config.size_km)))
	(_readouts[slider] as Label).text = text


func _small_button(text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.theme_type_variation = &"SmallButton"
	button.text = text
	button.activated.connect(action)
	return button
