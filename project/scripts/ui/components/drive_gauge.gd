class_name DriveGauge
extends PanelContainer
## The speed of the vehicle the character sits in, large, at the bottom of the screen; for its driver
## also the gear, the engine's revolutions and whether the handbrake is on. Looks like a DetailTip.

const FROM_BOTTOM := 28.0      # pixels
const WIDTH := 190.0

var _speed := Label.new()
var _more := Label.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	custom_minimum_size.x = WIDTH
	set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_top = -FROM_BOTTOM
	offset_bottom = -FROM_BOTTOM
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.06, 0.6)
	style.set_corner_radius_all(9)
	style.anti_aliasing = true
	style.set_content_margin_all(8)
	add_theme_stylebox_override(&"panel", style)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 0)
	add_child(column)
	for label: Label in [_speed, _more]:
		label.add_theme_color_override(&"font_color", Color.WHITE)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		column.add_child(label)
	_speed.add_theme_font_size_override(&"font_size", 30)
	_more.add_theme_font_size_override(&"font_size", 15)


## Nothing for a seat on something without wheels.
func show_drive(machines: VehicleDrive, drives: bool) -> void:
	visible = not (machines.info.wheels as Array).is_empty()
	if not visible:
		return
	_speed.text = "%d km/h" % roundi(absf(machines.speed()) * 3.6)
	var more := PackedStringArray()
	if drives and int(machines.info.gears) > 0:
		more.append(machines.gear_name())
	if drives and machines.is_low():
		more.append("Low Range")
	if drives and machines.engine_count() > 0:
		more.append("%d rpm" % (roundi(machines.rpm(0) / 10.0) * 10))
	if drives and machines.is_handbrake_on():
		more.append("Handbrake")
	_more.text = "  ·  ".join(more)
	_more.visible = not more.is_empty()
