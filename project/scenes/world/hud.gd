class_name Hud
extends Control
## In-game HUD, built from the UI template (palette + theme variations), all mouse-transparent:
## crosshair, block hotbar, controls hint, toasts. The weather is for looking at, or in GameSettings.

var _build: BuildTool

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
	_build_hotbar()
	_build_hint()
	_build_toast()
	UI.palette_changed.connect(func(_p: UiPalette) -> void: _refresh_hotbar())
	Settings.changed.connect(func(section: String, key: String, value: Variant) -> void:
		if section == "interface" and key == "show_controls_hint":
			_hint.visible = bool(value)
		elif section == "controls":
			_refresh_hint())


func bind(build: BuildTool) -> void:
	_build = build
	_build.selection_changed.connect(func(_i: int) -> void:
		_refresh_hotbar()
		_flash_block_info())
	_build.build_mode_changed.connect(func(on: bool) -> void:
		_crosshair.modulate.a = 1.0 if on else 0.4
		show_toast("Build mode enabled" if on else "Build mode disabled"))
	_build.notice.connect(func(text: String) -> void: show_toast(text, 1.2))
	_refresh_hotbar()


func show_toast(text: String, seconds := 2.5) -> void:
	_toast.text = text
	if _toast_tween and _toast_tween.is_valid():
		_toast_tween.kill()
	_toast.modulate.a = 1.0
	_toast_tween = create_tween()
	_toast_tween.tween_interval(seconds)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.6)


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
		"%s: Move  ·  %s: Jump  ·  %s: Sprint  ·  %s: Crouch  ·  %s: Zoom  ·  %s: Camera view" % [" ".join(move), key.call(&"jump"), key.call(&"sprint"), key.call(&"crouch"), InputActions.text(&"zoom", true), key.call(&"camera_view")],
		"%s: Place  ·  %s: Remove (hold to repeat)" % [key.call(&"build_place"), key.call(&"build_remove")],
		"%s: Undo  ·  %s: Redo  ·  %s: Rotate  ·  %s: Build mode" % [key.call(&"undo"), key.call(&"redo"), key.call(&"build_rotate"), key.call(&"build_toggle_mode")],
		"%s - %s: Select block  ·  %s: Pick targeted block" % [key.call(&"hotbar_1"), key.call(&"hotbar_4"), key.call(&"build_pick")],
		"%s: Photo mode  ·  %s: Game settings  ·  %s: Save  ·  Esc: Pause" % [key.call(&"photo_mode"), key.call(&"game_settings"), key.call(&"quick_save")],
		"%s: Performance  ·  %s: Graphs  ·  %s: Collider view  ·  %s: Toggle this overlay" % [key.call(&"toggle_performance"),
			key.call(&"toggle_performance_graphs"), key.call(&"toggle_collider_view"), key.call(&"toggle_controls_hint")],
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
