class_name Hud
extends Control
## In-game HUD, built from the UI template (palette + theme variations), all mouse-transparent:
## crosshair, what can be used (a DetailTip under the crosshair), the keys (KeyHints, bottom left),
## toasts. The weather is for looking at, or in GameSettings.

var _hint := KeyHints.new("show_controls_hint")
var _toast: Label
var _toast_tween: Tween
var _usable := DetailTip.new()
var _part_tip := DetailTip.new()   # the part of a vehicle looked at (Vehicles), under the other
var _crosshair: Control
## Text chat, bottom left above the keys; the names over other players.
var chat := Chat.new()
var name_tags := NameTags.new()


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(name_tags)
	_build_crosshair()
	add_child(_hint)
	_refresh_hint()
	_build_toast()
	add_child(_usable)
	add_child(_part_tip)
	add_child(chat)
	_place_chat()
	_hint.resized.connect(_place_chat)
	_hint.visibility_changed.connect(_place_chat)
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "controls":
			_refresh_hint())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_usable.hide_tip()
			_part_tip.hide_tip())


## Names what the character can use right now ("" = nothing), with more about it under that.
func show_usable(text: String, detail := "") -> void:
	if text.is_empty() or not is_visible_in_tree():
		_usable.hide_tip()
	else:
		_usable.show_tip("%s: %s" % [InputActions.text(&"use"), text], detail)
	_crosshair.modulate.a = 0.45 if text.is_empty() else 1.0


## The name and value of the part of a vehicle looked at ("" = none), under what can be used.
func show_part_tip(text: String) -> void:
	if text.is_empty() or not is_visible_in_tree():
		_part_tip.hide_tip()
		return
	var centre := get_viewport_rect().size * 0.5
	_part_tip.show_tip(text, "", centre + Vector2(0.0, _usable.size.y + 8.0 if _usable.visible else 0.0))


## Above the keys, where they show.
func _place_chat() -> void:
	chat.set_bottom(20.0 + (_hint.size.y + 12.0 if _hint.visible else 0.0))


## F4: the keys in the corner.
func toggle_hint() -> void:
	_hint.toggle()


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


## The controls as they are bound right now.
func _refresh_hint() -> void:
	var key := InputActions.text
	var move: Array = [&"move_forward", &"move_left", &"move_back", &"move_right"].map(
		func(a: StringName) -> String: return InputActions.text(a))
	_hint.set_hints([
		[" ".join(move), "Move"],
		["%s / %s / %s" % [key.call(&"jump"), key.call(&"sprint"), key.call(&"crouch")], "Jump, sprint, crouch"],
		["%s / %s" % [InputActions.text(&"zoom", true), key.call(&"camera_view")], "Zoom, camera view"],
		[key.call(&"use"), "Use (editor, doors, controls)"],
		["%s / %s" % [key.call(&"return_vehicle"), key.call(&"clear_vehicle")], "Vehicle you look at: back to the editor, clear"],
		["%s / %s / %s" % [key.call(&"world_map"), key.call(&"photo_mode"), key.call(&"game_settings")], "Map, photo mode, game settings"],
		["%s / %s" % [key.call(&"chat_open"), key.call(&"voice_talk")], "Chat, talk (hold)"],
		["%s / Esc" % key.call(&"quick_save"), "Save, pause"],
		["%s / %s / %s" % [key.call(&"toggle_performance"), key.call(&"toggle_performance_graphs"), key.call(&"toggle_collider_view")], "Performance, graphs, collider view"],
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
