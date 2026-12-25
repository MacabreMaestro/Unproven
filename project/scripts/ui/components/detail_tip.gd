class_name DetailTip
extends PanelContainer
## A small label for what the player looks at or points at: a short line, then if there are any a
## hint (the key that uses it) and a longer explanation. What is given is shown (Settings
## "interface", "tips" is up to the caller). Shown just below the crosshair or the mouse, or above it
## where there is no room below. Rounded, slightly see-through, white text.

const GAP := 24.0                  # pixels from the point
const WIDEST := 360.0              # pixels of a line of the explanation, broken between words

var _title := Label.new()
var _hint := Label.new()
var _detail := Label.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_level = true
	visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.06, 0.6)
	style.set_corner_radius_all(9)
	style.anti_aliasing = true
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 4
	style.content_margin_bottom = 5
	add_theme_stylebox_override(&"panel", style)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 2)
	add_child(column)
	for label: Label in [_title, _hint, _detail]:
		label.add_theme_color_override(&"font_color", Color.WHITE)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(label)
	_title.add_theme_font_size_override(&"font_size", 17)
	_hint.add_theme_font_size_override(&"font_size", 15)
	_hint.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.9))
	_detail.add_theme_font_size_override(&"font_size", 14)
	_detail.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.8))


## The explanation in lines of at most WIDEST pixels. Broken here, not by the label: a label that
## breaks its own lines asks its container for a height before it knows its width, and the tip
## would be as tall as the screen.
func _broken(text: String) -> String:
	if text.is_empty():
		return ""
	var font := _detail.get_theme_font(&"font")
	var font_size := _detail.get_theme_font_size(&"font_size")
	var lines := PackedStringArray()
	var line := ""
	for word in text.split(" ", false):
		var longer := word if line.is_empty() else line + " " + word
		if not line.is_empty() and font.get_string_size(longer, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > WIDEST:
			lines.append(line)
			line = word
		else:
			line = longer
	lines.append(line)
	return "\n".join(lines)


## `at`: the point on the screen (the crosshair: the middle of the screen). "" hides it.
func show_tip(title: String, detail := "", at := Vector2(-1, -1)) -> void:
	show_lines(title, "", detail, at)


## The title, then the hint and the explanation where they aren't "".
func show_lines(title: String, hint: String, detail: String, at := Vector2(-1, -1)) -> void:
	if title.is_empty():
		visible = false
		return
	var lines := _broken(detail)
	if _title.text != title or _hint.text != hint or _detail.text != lines:
		_title.text = title
		_hint.text = hint
		_hint.visible = not hint.is_empty()
		_detail.text = lines
		_detail.visible = not detail.is_empty()
		reset_size()
	var screen := get_viewport_rect().size
	var point := screen * 0.5 if at.x < 0.0 else at
	var below := point.y + GAP + size.y < screen.y - 8.0
	var wanted := Vector2(point.x - size.x * 0.5, point.y + GAP if below else point.y - GAP - size.y)
	global_position = wanted.clamp(Vector2(8, 8), (screen - size - Vector2(8, 8)).max(Vector2(8, 8))).round()
	visible = true


func hide_tip() -> void:
	visible = false
