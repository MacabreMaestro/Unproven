class_name Hud
extends Control
## In-game HUD, built from the UI template (palette + theme variations), all mouse-transparent:
## crosshair, block hotbar, storm status (phase, countdown, wind), controls hint, toasts.

var _storm: Storm
var _build: BuildTool
var _blocks: BlockStore

var _phase_label: Label
var _phase_bar: ProgressBar
var _wind_label: Label
var _survived_label: Label
var _slots: Array[PanelContainer] = []
var _block_info: Label
var _hint: PanelContainer
var _hint_label: Label
var _toast: Label
var _toast_tween: Tween
var _crosshair: Control


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_crosshair()
	_build_storm_panel()
	_build_hotbar()
	_build_hint()
	_build_toast()
	UI.palette_changed.connect(func(_p: UiPalette) -> void: _refresh_hotbar())
	Settings.changed.connect(func(section: String, key: String, value: Variant) -> void:
		if section == "interface" and key == "show_controls_hint":
			_hint.visible = bool(value)
		elif section == "controls":
			_refresh_hint())


func bind(storm: Storm, build: BuildTool, blocks: BlockStore) -> void:
	_storm = storm
	_build = build
	_blocks = blocks
	_build.selection_changed.connect(func(_i: int) -> void:
		_refresh_hotbar()
		_flash_block_info())
	_build.build_mode_changed.connect(func(on: bool) -> void:
		_crosshair.modulate.a = 1.0 if on else 0.4
		show_toast("Build mode on" if on else "Build mode off"))
	_build.notice.connect(func(text: String) -> void: show_toast(text, 1.2))
	_storm.phase_changed.connect(func(phase: Storm.Phase) -> void:
		if phase == Storm.Phase.WARNING:
			show_toast("A storm is coming. Brace your build!")
		elif phase == Storm.Phase.STORM:
			show_toast("The storm has arrived."))
	_storm.storm_survived.connect(func(count: int) -> void:
		show_toast("Storm weathered (%d)" % count))
	_refresh_hotbar()


func show_toast(text: String, seconds := 2.5) -> void:
	_toast.text = text
	if _toast_tween and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast.modulate.a = 1.0
	_toast_tween = create_tween()
	_toast_tween.tween_interval(seconds)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.6)


func _process(_delta: float) -> void:
	if _storm == null:
		return
	_phase_label.text = _storm.phase_name()
	_phase_label.add_theme_color_override(&"font_color",
		UI.palette.danger if _storm.phase == Storm.Phase.STORM else
		(UI.palette.highlight if _storm.phase == Storm.Phase.WARNING else UI.palette.text))
	_phase_bar.visible = _storm.enabled
	_phase_bar.value = 100.0 * clampf(_storm.time_left / maxf(_storm.phase_duration(), 0.001), 0.0, 1.0)
	if _storm.enabled:
		_wind_label.text = "Wind %d km/h  ·  Next change in %s" % [roundi(_storm.wind_velocity.length() * 3.6), _format_time(_storm.time_left)]
	else:
		_wind_label.text = "Creative world: Build freely"
	_survived_label.text = "Storms weathered: %d   ·   Blocks: %d" % [_storm.storms_survived, _blocks.count() if _blocks else 0]


static func _format_time(seconds: float) -> String:
	var s := maxi(0, ceili(seconds))
	return "%d:%02d" % [s / 60, s % 60]


# ------------------------------------------------------------------ construction

## Pins `control` to one anchor point of the screen. `rect.position` is the offset from that
## point, `rect.size` the initial size (0 = shrink to content); grow says which way it expands.
static func _anchor(control: Control, point: Vector2, rect: Rect2,
		grow_h: Control.GrowDirection, grow_v: Control.GrowDirection) -> void:
	control.anchor_left = point.x
	control.anchor_right = point.x
	control.anchor_top = point.y
	control.anchor_bottom = point.y
	control.offset_left = rect.position.x
	control.offset_top = rect.position.y
	control.offset_right = rect.position.x + rect.size.x
	control.offset_bottom = rect.position.y + rect.size.y
	control.grow_horizontal = grow_h
	control.grow_vertical = grow_v

func _build_crosshair() -> void:
	_crosshair = Control.new()
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_crosshair)
	for r: Rect2 in [Rect2(-12, -1.5, 8, 3), Rect2(4, -1.5, 8, 3), Rect2(-1.5, -12, 3, 8), Rect2(-1.5, 4, 3, 8), Rect2(-1.5, -1.5, 3, 3)]:
		var bar := ColorRect.new()
		bar.position = r.position
		bar.size = r.size
		bar.color = Color(1, 1, 1, 0.85)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_crosshair.add_child(bar)


func _build_storm_panel() -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TextBlock"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(440, 0)
	_anchor(panel, Vector2(1, 0), Rect2(-468, 28, 440, 0), Control.GROW_DIRECTION_BEGIN, Control.GROW_DIRECTION_END)
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 6)
	panel.add_child(column)
	_phase_label = Label.new()
	_phase_label.theme_type_variation = &"Heading"
	_phase_label.add_theme_font_size_override(&"font_size", 30)
	column.add_child(_phase_label)
	_phase_bar = ProgressBar.new()
	_phase_bar.show_percentage = false
	_phase_bar.custom_minimum_size = Vector2(0, 8)
	column.add_child(_phase_bar)
	_wind_label = Label.new()
	_wind_label.theme_type_variation = &"Body"
	column.add_child(_wind_label)
	_survived_label = Label.new()
	_survived_label.theme_type_variation = &"Caption"
	column.add_child(_survived_label)


func _build_hotbar() -> void:
	var bar := HBoxContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_anchor(bar, Vector2(0.5, 1), Rect2(0, -36, 0, 0), Control.GROW_DIRECTION_BOTH, Control.GROW_DIRECTION_BEGIN)
	bar.add_theme_constant_override(&"separation", 10)
	add_child(bar)
	for i in BlockCatalog.count():
		var type := BlockCatalog.get_type(i)
		var slot := PanelContainer.new()
		slot.theme_type_variation = &"FieldFrame"
		slot.custom_minimum_size = Vector2(170, 0)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 10)
		slot.add_child(row)
		var swatch := ColorRect.new()
		swatch.color = type.color
		swatch.custom_minimum_size = Vector2(22, 22)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(swatch)
		var label := Label.new()
		label.text = "%d  %s" % [i + 1, type.name]
		row.add_child(label)
		bar.add_child(slot)
		_slots.append(slot)

	_block_info = Label.new()
	_block_info.theme_type_variation = &"Body"
	_anchor(_block_info, Vector2(0.5, 1), Rect2(0, -100, 0, 0), Control.GROW_DIRECTION_BOTH, Control.GROW_DIRECTION_BEGIN)
	_block_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_block_info.modulate.a = 0.0
	add_child(_block_info)


func _build_hint() -> void:
	_hint = PanelContainer.new()
	_hint.theme_type_variation = &"TextBlock"
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_anchor(_hint, Vector2(0, 0), Rect2(28, 28, 0, 0), Control.GROW_DIRECTION_END, Control.GROW_DIRECTION_END)
	_hint_label = Label.new()
	_hint_label.theme_type_variation = &"Caption"
	_hint.add_child(_hint_label)
	_refresh_hint()
	_hint.visible = bool(Settings.get_value("interface", "show_controls_hint"))
	add_child(_hint)


## The controls as they are bound right now.
func _refresh_hint() -> void:
	var key := InputActions.text
	var move: Array = [&"move_forward", &"move_left", &"move_back", &"move_right"].map(
		func(a: StringName) -> String: return InputActions.text(a))
	_hint_label.text = "\n".join([
		"%s: Move  ·  %s: Jump  ·  %s: Sprint  ·  %s: Zoom" % [" ".join(move), key.call(&"jump"), key.call(&"sprint"), InputActions.text(&"zoom", true)],
		"%s: Place  ·  %s: Remove  (hold to repeat)" % [key.call(&"build_place"), key.call(&"build_remove")],
		"%s: Undo  ·  %s: Redo  ·  %s: Rotate  ·  %s: Build mode" % [key.call(&"undo"), key.call(&"redo"), key.call(&"build_rotate"), key.call(&"build_toggle_mode")],
		"%s - %s: Choose block  ·  %s: Pick the block you look at" % [key.call(&"hotbar_1"), key.call(&"hotbar_4"), key.call(&"build_pick")],
		"%s: Photo mode  ·  %s: Save  ·  Esc / %s: Pause" % [key.call(&"photo_mode"), key.call(&"quick_save"), key.call(&"pause")],
		"%s: Show or hide this help" % key.call(&"toggle_controls_hint"),
	])


func _build_toast() -> void:
	_toast = Label.new()
	_toast.theme_type_variation = &"Heading"
	_toast.add_theme_font_size_override(&"font_size", 34)
	_toast.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_toast.add_theme_constant_override(&"shadow_offset_x", 2)
	_toast.add_theme_constant_override(&"shadow_offset_y", 3)
	_anchor(_toast, Vector2(0.5, 0), Rect2(0, 140, 0, 0), Control.GROW_DIRECTION_BOTH, Control.GROW_DIRECTION_END)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.modulate.a = 0.0
	add_child(_toast)


func _refresh_hotbar() -> void:
	if _build == null:
		return
	for i in _slots.size():
		_slots[i].theme_type_variation = &"FieldFrameActive" if i == _build.selected else &"FieldFrame"


func _flash_block_info() -> void:
	var type := BlockCatalog.get_type(_build.selected)
	_block_info.text = "%s: %s" % [type.name, type.description]
	_block_info.modulate.a = 1.0
	var tween := create_tween()
	tween.tween_interval(2.0)
	tween.tween_property(_block_info, "modulate:a", 0.0, 0.6)
