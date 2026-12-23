class_name KeyHints
extends PanelContainer
## The keys of what can be done right now, small and see-through in the bottom-left corner: the
## world, the vehicle editor, its tools. One line per thing, the keys first. Below them a small
## line says which key hides them (Settings "interface": `setting`).

const KEYS_COLOR := Color(1.0, 0.86, 0.55)
const TEXT_COLOR := Color(1, 1, 1, 0.92)

var setting := "show_controls_hint"

var _grid := GridContainer.new()
var _footer := Label.new()


func _init(of_setting := "show_controls_hint") -> void:
	setting = of_setting
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.05, 0.42)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	style.content_margin_top = 8
	add_theme_stylebox_override(&"panel", style)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 6)
	add_child(column)
	_grid.columns = 2
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid.add_theme_constant_override(&"h_separation", 12)
	_grid.add_theme_constant_override(&"v_separation", 1)
	column.add_child(_grid)
	_footer.add_theme_font_size_override(&"font_size", 12)
	_footer.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.55))
	column.add_child(_footer)
	set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_left = 20
	offset_bottom = -20
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "interface" and key == setting or section == "controls":
			_show_setting())
	_show_setting()


## `lines`: [[keys, what], …]. Keys as InputActions.text() gives them.
func set_hints(lines: Array) -> void:
	for old in _grid.get_children():
		_grid.remove_child(old)
		old.queue_free()
	for line: Array in lines:
		for i in 2:
			var label := Label.new()
			label.text = str(line[i])
			label.add_theme_font_size_override(&"font_size", 15)
			label.add_theme_color_override(&"font_color", KEYS_COLOR if i == 0 else TEXT_COLOR)
			label.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.6))
			label.add_theme_constant_override(&"shadow_offset_y", 1)
			if i == 0:
				label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			_grid.add_child(label)
	reset_size()


func _show_setting() -> void:
	visible = bool(Settings.get_value("interface", setting))
	_footer.text = "%s to hide or show" % InputActions.text(&"toggle_controls_hint")


## F4: shows or hides them.
func toggle() -> void:
	Settings.set_value("interface", setting, not bool(Settings.get_value("interface", setting)))
