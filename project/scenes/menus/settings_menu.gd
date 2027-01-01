extends UiPage
## Settings. Changes are staged as a draft: nothing takes effect until Apply.
##   Close  → leaves; asks "Discard changes?" first only if something is staged.
##   Apply  → greyed out until a setting differs from the saved value; applies + saves all.
##   Reset  → (confirm) loads the recommended defaults into the page; Apply keeps them.
## Hovering or Tab-focusing a row shows its description in the side panel.
##
## Add a setting: default in Settings.DEFAULTS, handling in Settings._apply(), then one
## _add_toggle / _add_slider / _add_choice line in the matching _build_*() below.

const CONTROL_WIDTH := 420.0
const TOGGLE_WIDTH := 149.0

const TAB_INFO := {
	"General": "General options and diagnostics.",
	"Audio": "Volume levels.",
	"Graphics": "Display mode and rendering quality.",
	"Controls": "All key and mouse bindings. Expand a group and click a box to change it. Each control supports up to three bindings.",
	"Gameplay": "Camera and how the controls feel.",
	"Accessibility": "Colors, interface size and tooltips.",
}

const QUALITY_INFO := {
	"low": "Fastest. No glow, ambient occlusion, reflections, fog effects or bounce light. No footprints, sand and snow grain, light on the sea floor, underwater light rays or Milky Way. A third of the rain, no blowing dust or sea spray. Coarse clouds. For older or integrated GPUs.",
	"medium": "Ambient occlusion, glow, footprints, light rays underwater and on the sea floor (up to 80 m). Half the rain and dust. A balance for mid-range hardware.",
	"high": "Adds screen-space reflections, bounce light (SSIL), volumetric fog, finer clouds, finer footprints and more particles.",
	"ultra": "Everything on: Global illumination (SDFGI), the finest clouds, every particle, light on the sea floor up to 160 m and the best filtering. Recommended for modern GPUs.",
}

const PALETTE_INFO := {
	"storm": ["Storm (recommended)", "Cool slate blues with amber highlights: The house style."],
	"ember": ["Ember", "Warm browns and oranges, easier on the eyes at night."],
	"high_contrast": ["High contrast", "Black, white, yellow and cyan for maximum legibility."],
}

const SHADOW_INFO := {
	"off": "No shadows at all.",
	"low": "Coarse shadows close to you: 60 m, plants up to 30 m, stones up to 60 m.",
	"high": "Sharp, soft-edged shadows up to 160 m, plants up to 70 m, stones up to 140 m.",
	"ultra": "The sharpest shadows, up to 280 m: plants up to 160 m, stones up to 280 m.",
}

@onready var _tabs: TabContainer = %Tabs
@onready var _close: UiButton = %Close
@onready var _apply: UiButton = %Apply
@onready var _reset: UiButton = %Reset
@onready var _info_title: Label = %InfoTitle
@onready var _info_body: Label = %InfoBody

var _draft := {}      # "section/key" -> staged value
var _displays := {}   # "section/key" -> Callable(value) that shows a value in its control
var _rows: Array[Dictionary] = []   # { row, control, frame, info: Callable -> [title, body] }
var _hovered_row: Control
var _notice := ""


func _ready() -> void:
	super()
	_close.activated.connect(_leave)
	_apply.activated.connect(_apply_draft)
	_reset.activated.connect(_load_defaults)
	_build_general(_add_tab("General"))
	_build_audio(_add_tab("Audio"))
	_build_graphics(_add_tab("Graphics"))
	_build_controls(_add_tab("Controls"))
	_build_gameplay(_add_tab("Gameplay"))
	_build_accessibility(_add_tab("Accessibility"))
	_tabs.current_tab = 0
	_tabs.tab_changed.connect(func(_i: int) -> void:
		_hovered_row = null
		_refresh_info())
	_refresh_footer()
	_refresh_info()


## Esc behaves exactly like the Close button (including its unsaved-changes confirmation).
func go_back() -> void:
	_close.trigger()


func _leave() -> void:
	super.go_back()


func is_dirty() -> bool:
	return not _draft.is_empty()


# ------------------------------------------------------------------ tabs

func _build_general(page: VBoxContainer) -> void:
	var bench := UiButton.new()
	bench.text = "Run"
	bench.requires_confirmation = true
	bench.alignment = HORIZONTAL_ALIGNMENT_LEFT
	bench.activated.connect(Game.open_benchmark)
	# It replaces the current scene, so not while a world is open behind this page.
	bench.disabled = overlay
	var score := int(Settings.get_value("benchmark", "score"))
	_add_row(page, "Performance benchmark", bench, _fixed_info("Performance Benchmark",
		"Measures how well this computer runs Unproven, in two parts of about 10 seconds each: physics and graphics. "
		+ "Multiplayer uses the score to choose which computer hosts a world. 1000 is the reference computer; 2000 is twice as fast.\n\n"
		+ ("Last score: %d (physics %d, graphics %d)." % [score, int(Settings.get_value("benchmark", "physics")), int(Settings.get_value("benchmark", "graphics"))]
			if score > 0 else "Not run yet.") + "\n\n"
		+ ("Only available from the main menu." if overlay else "Press twice to start; Esc cancels.")))
	var key := InputActions.text
	var views := Label.new()
	views.text = "%s  ·  %s  ·  %s" % [key.call(&"toggle_performance"), key.call(&"toggle_performance_graphs"), key.call(&"toggle_collider_view")]
	_add_row(page, "Debug views", views, _fixed_info("Debug Views",
		"%s shows the frame rate and the state of the game in the top-left corner, anywhere. %s adds graphs and where the time of each frame goes. %s shows only what physics works with, in a world. The keys can be changed under Controls."
		% [key.call(&"toggle_performance"), key.call(&"toggle_performance_graphs"), key.call(&"toggle_collider_view")]))
	_add_toggle(page, "Controls overlay", "interface", "show_controls_hint",
		"Lists the controls in the top-left corner while you play. F4 toggles it in a world.")
	var minutes: Array = []
	minutes.assign(Settings.AUTOSAVE_CHOICES)
	_add_choice(page, "Autosave", "gameplay", "autosave_minutes", minutes,
		minutes.map(func(m: int) -> String: return "Off" if m == 0 else "Every %d minutes" % m),
		"How often the game saves automatically while you play. Autosaves never replace your main save and are listed on the Load World page.")
	_add_slider(page, "Autosaves to keep", "gameplay", "autosave_keep",
		"How many autosaves each world keeps. The oldest is deleted when there are more.", 1.0, float(Settings.MAX_AUTOSAVES), 1.0,
		func(v: float) -> String: return "%d" % roundi(v))
	_add_toggle(page, "Pause in background", "gameplay", "pause_on_focus_loss",
		"Pauses the game when you switch to another window. Never while other players are in your world.")


func _build_audio(page: VBoxContainer) -> void:
	var info := {   # bus: [title, what it is]
		"Master": ["Master", "Overall volume of everything."],
		"Music": ["Music", "Background music. There are no tracks yet."],
		"Environment": ["Environment", "Wind, rain, thunder, the sea, rivers and animals."],
		"Vehicles": ["Vehicles", "Hinges, servos, pistons, controls and impacts."],
		"SFX": ["Effects", "Footsteps, swimming, climbing and landing."],
		"UI": ["Interface", "Clicks in menus, notices and the camera."],
		"Voice": ["Voice", "Other players talking."],
	}
	for bus: String in info:
		_add_slider(page, info[bus][0], "audio", bus, info[bus][1], 0.0, 1.0, 0.05,
			func(v: float) -> String: return "%d%%" % roundi(v * 100.0))
	_add_toggle(page, "Voice chat", "multiplayer", "voice_chat",
		"Hear players within 50 m in a shared world, and talk to them while you hold the talk key (T; Controls, Chat). The microphone is used only while the key is held.")


func _build_graphics(page: VBoxContainer) -> void:
	_add_toggle(page, "Fullscreen", "display", "fullscreen", "Fill the whole screen instead of a window.")
	_add_toggle(page, "V-Sync", "display", "vsync",
		"Locks the frame rate to the monitor's refresh rate. Prevents tearing; can add a little input delay.")
	var fps_values: Array = []
	fps_values.assign(Settings.MAX_FPS_CHOICES)
	_add_choice(page, "Frame rate limit", "display", "max_fps", fps_values,
		fps_values.map(func(v: int) -> String: return "Unlimited" if v == 0 else "%d FPS" % v),
		"Limits the number of frames drawn per second. Lower limits reduce power use and heat.")
	_add_slider(page, "View distance", "graphics", "view_distance",
		"How far the ground and the sea are drawn in detail. The planet is as large as the Earth: Standing on a beach, the horizon is only 5 km away; from a plane at 10 km it is 360 km. Beyond this distance you see a simple picture of the planet. High up it grows by itself.",
		10.0, 500.0, 10.0, func(v: float) -> String: return "%d km" % roundi(v))
	_add_slider(page, "Ground detail", "graphics", "ground_detail",
		"How fine the triangles of the ground and the sea are close to you, and how quickly they get coarser with distance. Lower is faster. It only changes how the ground looks, never where you can walk.",
		0.0, Settings.GROUND_DETAILS.size() - 1.0, 1.0, func(v: float) -> String: return ["Lowest", "Low", "Normal", "High", "Highest"][roundi(v)])
	_add_slider(page, "Object distance", "graphics", "object_distance",
		"How far you see small things: Grass, stones, shrubs and the footprints you leave. Zooming in shows them further away.",
		100.0, 2000.0, 50.0, func(v: float) -> String: return "%d m" % roundi(v))
	_add_slider(page, "Tree distance", "graphics", "tree_distance",
		"How far you see single trees. Beyond it, woods are only a darker green on the ground. Up close they are full models, further away flat pictures of them, so a long distance costs less than it seems.",
		0.5, 6.0, 0.5, func(v: float) -> String: return "%.1f km" % v)
	var heights: Array = []
	heights.assign(Settings.PHOTO_HEIGHTS)
	_add_choice(page, "Photo resolution", "graphics", "photo_height", heights,
		heights.map(func(h: int) -> String: return "Same as the screen" if h == 0 else {1080: "Full HD (1080)", 1440: "QHD (1440)", 2160: "4K (2160)", 4320: "8K (4320)"}[h]),
		"Height in pixels of the pictures you take in photo mode; they keep the shape of your screen. Larger ones are drawn again for the picture, so the game pauses briefly while it is taken. 8K needs a lot of graphics memory.")
	var tiers: Array = []
	tiers.assign(Settings.QUALITY_TIERS)
	_add_choice(page, "Graphics quality", "graphics", "quality", tiers,
		tiers.map(func(t: String) -> String: return t.capitalize() + (" (recommended)" if t == "ultra" else "")),
		"Overall rendering quality: Lighting, reflections, clouds and effects.", QUALITY_INFO)
	var levels: Array = []
	levels.assign(Settings.SHADOW_LEVELS)
	_add_choice(page, "Shadows", "graphics", "shadows", levels, ["Off", "Low", "High (recommended)", "Ultra"],
		"How sharp shadows are and how far they reach. Turning them off is the quickest way to a higher frame rate.", SHADOW_INFO)
	_add_toggle(page, "Particle effects", "graphics", "effects",
		"Blowing sand and snow, sea spray, the puffs of your steps and volcanic smoke. Turning them off saves the most where there is a lot of it; rain and snowfall stay. Volcanoes then show only a thin, cheap plume.")
	_add_choice(page, "Falling leaves", "graphics", "falling_leaves", [0, 1, 2], ["Off", "Few", "Many (recommended)"],
		"Leaves falling from nearby trees, more of them in autumn, and snow blowing off trees in arctic winters. Needs particle effects; off on the lowest graphics quality.")


func _build_controls(page: VBoxContainer) -> void:
	var bindings_of := func(action: StringName) -> Array: return _value("controls", action)
	for group: String in InputActions.GROUPS:
		var info: Dictionary = InputActions.GROUPS[group]
		var section := UiCollapsible.create(info.title)
		page.add_child(section)
		if info.has("note"):
			var note := Label.new()
			note.theme_type_variation = &"Caption"
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note.text = info.note
			section.body.add_child(note)
		for action: StringName in info.actions:
			var boxes := UiKeyBindings.new(action, bindings_of)
			var label := InputActions.label_of(action)
			_add_row(section.body, label, boxes, _fixed_info(label,
				"Click an empty box to add a key, a combination such as Ctrl+Shift+Z, or a mouse button. Click a filled box twice to replace it.\n\nFn combinations work if your keyboard turns them into a key the game can see; most don't report Fn itself."))
			boxes.changed.connect(func(bindings: Array) -> void: _stage("controls", action, bindings))
			_displays[_key("controls", action)] = boxes.show_bindings
			boxes.show_bindings(_value("controls", action))
			if InputActions.GROUPS[group].actions.keys().any(func(a: StringName) -> bool: return a in InputActions.CAN_TOGGLE):
				_add_switch(boxes, action)


## Beside the boxes of a control that is held down: press once for on, again for off. (An empty
## place beside the others, so the boxes stay in line.)
func _add_switch(boxes: UiKeyBindings, action: StringName) -> void:
	if not action in InputActions.CAN_TOGGLE:
		var empty := Control.new()
		empty.custom_minimum_size = Vector2(TOGGLE_WIDTH, 0)
		boxes.add_beside(empty)
		return
	var check := CheckButton.new()
	check.custom_minimum_size = Vector2(TOGGLE_WIDTH, 0)
	check.text = "Toggle"
	check.tooltip_text = "On: press once to start and again to stop. Off: hold it down."
	check.set_pressed_no_signal(bool(_value("toggles", action)))
	check.toggled.connect(func(on: bool) -> void: _stage("toggles", action, on))
	_displays[_key("toggles", action)] = func(value: Variant) -> void: check.set_pressed_no_signal(bool(value))
	boxes.add_beside(check)


func _build_gameplay(page: VBoxContainer) -> void:
	_add_slider(page, "Mouse sensitivity", "gameplay", "mouse_sensitivity",
		"How far the camera turns as you move the mouse.", 0.25, 2.5, 0.05,
		func(v: float) -> String: return "%.2f×" % v)
	_add_toggle(page, "Invert vertical look", "gameplay", "invert_y", "Moving the mouse up turns the view down.")
	var degrees := func(v: float) -> String: return "%d°" % roundi(v)
	_add_slider(page, "First-person field of view", "gameplay", "fov",
		"How wide the camera sees in first person, on foot and in a seat. Wider shows more but makes things look smaller.", 60.0, 100.0, 1.0, degrees)
	_add_slider(page, "Third-person field of view", "gameplay", "fov_third",
		"How wide the camera sees in third person on foot.", 60.0, 100.0, 1.0, degrees)
	_add_slider(page, "Vehicle field of view", "gameplay", "fov_vehicle",
		"How wide the camera sees in third person while seated in a vehicle.", 60.0, 100.0, 1.0, degrees)


func _build_accessibility(page: VBoxContainer) -> void:
	var palette_items := {}
	for key: String in PALETTE_INFO:
		palette_items[key] = PALETTE_INFO[key][1]
	_add_choice(page, "Color scheme", "interface", "palette", PALETTE_INFO.keys(),
		PALETTE_INFO.values().map(func(v: Array) -> String: return v[0]),
		"Colors used by every menu and HUD.", palette_items)
	var scales: Array = []
	scales.assign(Settings.UI_SCALES)
	_add_choice(page, "Interface scale", "interface", "ui_scale", scales,
		scales.map(func(s: float) -> String: return "%d%%" % roundi(s * 100.0)),
		"Scales all menus and text.")
	_add_choice(page, "Color vision", "interface", "color_vision", ColorVision.CHOICES.keys(), ColorVision.CHOICES.values(),
		"Which colors stand for right and left, clockwise and counter-clockwise, up and down, and for good and bad: on the vehicle editor's arrows, the axes of the mirror and the select box, and in the menus.")
	_add_choice(page, "Tooltips", "interface", "tips", ["all", "names", "off"], ["Names and Hints", "Names Only", "Off"],
		"What is shown under the crosshair and the mouse.", {
			"all": "The name and state of what you look at (a switch, knob, light, processor, servo), the key that uses it and what it does, and small tips under the mouse in menus and the vehicle editor.",
			"names": "Only the name and state of what you look at, such as \"Lights: on\". No keys, and no tips in menus.",
			"off": "Nothing under the crosshair or the mouse."})
	_add_toggle(page, "Crosshair", "interface", "hud_crosshair", "The cross in the middle of the screen while you walk around.")
	_add_toggle(page, "Chat Messages", "interface", "hud_chat",
		"New chat messages in the corner while the chat is closed. Off: they show only when you open the chat.")
	_add_choice(page, "Vehicle editor background", "editor", "background", ["light", "dark", "world"], ["Light", "Dark", "World"],
		"What is behind the vehicle you are building: a plain color, or the workbench and the land around it. Also in the editor itself, behind the gear.")


# ------------------------------------------------------------------ draft / footer

func _key(section: String, key: String) -> String:
	return section + "/" + key


func _value(section: String, key: String) -> Variant:
	var k := _key(section, key)
	return _draft[k] if _draft.has(k) else Settings.get_value(section, key)


func _stage(section: String, key: String, value: Variant) -> void:
	var k := _key(section, key)
	if _same(value, Settings.get_value(section, key)):
		_draft.erase(k)
	else:
		_draft[k] = value
	_notice = ""
	_refresh_footer()
	_refresh_info()


static func _same(a: Variant, b: Variant) -> bool:
	var numeric := (a is int or a is float) and (b is int or b is float)
	if numeric:
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


func _refresh_footer() -> void:
	_apply.disabled = not is_dirty()
	_close.requires_confirmation = is_dirty()
	if not is_dirty():
		_close.cancel_confirmation()


func _apply_draft() -> void:
	for k: String in _draft:
		var parts := k.split("/")
		Settings.set_value(parts[0], parts[1], _draft[k], false)
	Settings.save()
	_draft.clear()
	_notice = "Settings applied."
	_refresh_footer()
	_refresh_info()


func _load_defaults() -> void:
	for k: String in _displays:
		var parts := k.split("/")
		var value: Variant = Settings.default_value(parts[0], parts[1])
		(_displays[k] as Callable).call(value)
		_stage(parts[0], parts[1], value)
	_notice = "Recommended defaults loaded. Select Apply to keep them." if is_dirty() else "The recommended defaults are already in use."
	_refresh_info()


# ------------------------------------------------------------------ description panel

func _fixed_info(title: String, body: String) -> Callable:
	return func() -> Array: return [title, body]


func _active_row() -> Dictionary:
	var focus := get_viewport().gui_get_focus_owner()
	for entry in _rows:
		if entry.row == _hovered_row:
			return entry
	for entry in _rows:
		if focus and (focus == entry.control or (entry.control as Node).is_ancestor_of(focus)):
			return entry
	return {}


func _refresh_info() -> void:
	if not is_node_ready():
		return
	var active := _active_row()
	for entry in _rows:
		var on: bool = entry == active
		(entry.row as PanelContainer).theme_type_variation = &"SettingRowActive" if on else &"SettingRow"
		if entry.frame:
			(entry.frame as PanelContainer).theme_type_variation = &"FieldFrameActive" if on else &"FieldFrame"
	var info: Array
	if not active.is_empty():
		info = (active.info as Callable).call()
	else:
		var tab_name := str(_tabs.get_tab_title(_tabs.current_tab))
		info = [tab_name, TAB_INFO.get(tab_name, "")]
	_info_title.text = info[0]
	_info_body.text = info[1] if _notice.is_empty() or not active.is_empty() else "%s\n\n%s" % [info[1], _notice]


func _show_item_info(title: String, body: String) -> void:
	_info_title.text = title
	_info_body.text = body


# ------------------------------------------------------------------ row helpers

func _add_tab(title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_tabs.add_child(scroll)
	var page := VBoxContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override(&"separation", 10)
	scroll.add_child(page)
	return page


## One row: name on the left, framed control on the right. `frame` (optional) is the
## FieldFrame wrapping a non-button control so it highlights with the row.
func _add_row(page: VBoxContainer, title: String, control: Control, info: Callable,
		frame: PanelContainer = null) -> void:
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	row.mouse_filter = Control.MOUSE_FILTER_PASS   # let the wheel reach the ScrollContainer
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 24)
	row.add_child(box)
	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	box.add_child(label)
	var shown: Control = frame if frame else control
	shown.custom_minimum_size = Vector2(CONTROL_WIDTH, shown.custom_minimum_size.y)
	box.add_child(shown)
	page.add_child(row)
	_rows.append({"row": row, "control": control, "frame": frame, "info": info})

	var on_enter := func() -> void:
		_hovered_row = row
		_refresh_info()
	var on_exit := func() -> void:
		_leave_row.call_deferred(row)
	row.mouse_entered.connect(on_enter)
	row.mouse_exited.connect(on_exit)
	var hover_sources: Array[Control] = [control]
	if shown != control:
		hover_sources.append(shown)
	for node in hover_sources:
		node.mouse_entered.connect(on_enter)
		node.mouse_exited.connect(on_exit)
	control.focus_entered.connect(_refresh_info)
	control.focus_exited.connect(_refresh_info.call_deferred)


func _leave_row(row: Control) -> void:
	if _hovered_row == row and not row.get_global_rect().has_point(row.get_global_mouse_position()):
		_hovered_row = null
		_refresh_info()


func _add_toggle(page: VBoxContainer, title: String, section: String, key: String, description: String) -> void:
	var check := CheckButton.new()
	var display := func(value: Variant) -> void:
		check.set_pressed_no_signal(bool(value))
		check.text = "On" if bool(value) else "Off"
	display.call(_value(section, key))
	check.toggled.connect(func(on: bool) -> void:
		check.text = "On" if on else "Off"
		_stage(section, key, on))
	_displays[_key(section, key)] = display
	_add_row(page, title, check, _fixed_info(title, description))


func _add_slider(page: VBoxContainer, title: String, section: String, key: String, description: String,
		min_value: float, max_value: float, step: float, format: Callable) -> void:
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
	readout.custom_minimum_size = Vector2(76, 0)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(readout)
	var display := func(value: Variant) -> void:
		slider.set_value_no_signal(float(value))
		readout.text = format.call(float(value))
	display.call(_value(section, key))
	slider.value_changed.connect(func(v: float) -> void:
		readout.text = format.call(v)
		_stage(section, key, v))
	_displays[_key(section, key)] = display
	_add_row(page, title, slider, _fixed_info(title, description), frame)


## `item_info` (optional): value -> description, shown for the selected item, and for the
## highlighted item while the list is open.
func _add_choice(page: VBoxContainer, title: String, section: String, key: String,
		values: Array, labels: Array, description: String, item_info := {}) -> void:
	var option := OptionButton.new()
	for i in values.size():
		option.add_item(str(labels[i]), i)
	var display := func(value: Variant) -> void:
		var index := -1
		for i in values.size():
			if _same(values[i], value):
				index = i
		option.select(maxi(0, index))
	display.call(_value(section, key))
	option.item_selected.connect(func(index: int) -> void: _stage(section, key, values[index]))
	_displays[_key(section, key)] = display

	var info := func() -> Array:
		var body := description
		var current: Variant = values[maxi(0, option.selected)]
		if item_info.has(current):
			body += "\n\n%s: %s" % [labels[option.selected], item_info[current]]
		return [title, body]
	if not item_info.is_empty():
		var popup := option.get_popup()
		popup.id_focused.connect(func(id: int) -> void:
			var value: Variant = values[id]
			_show_item_info(str(labels[id]), str(item_info.get(value, description))))
		popup.popup_hide.connect(_refresh_info.call_deferred)
	_add_row(page, title, option, info)
