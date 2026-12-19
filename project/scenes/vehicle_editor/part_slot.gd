class_name PartSlot
extends Button
## A part's picture in a frame: in the inventory, where it can be dragged from, and in the hotbar,
## where it can also be dropped.

signal hovered(id: StringName)
signal dropped(id: StringName, from: PartSlot)

var id := &""
var takes_drops := false

var _icons: PartIcons
var _number := Label.new()


func _init(icons: PartIcons, side: float, number := "") -> void:
	_icons = icons
	theme_type_variation = &"SmallButton"
	focus_mode = Control.FOCUS_NONE
	custom_minimum_size = Vector2.ONE * side
	expand_icon = true
	icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
		add_theme_stylebox_override(state, StyleBoxEmpty.new())
	_number.text = number
	_number.theme_type_variation = &"Caption"
	_number.position = Vector2(7, 1)
	_number.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_number)
	mouse_entered.connect(func() -> void: hovered.emit(id))
	set_chosen(false)


func set_part(new_id: StringName) -> void:
	id = new_id
	icon = _icons.get_icon(id)
	tooltip_text = PartCatalog.title_of(id) if takes_drops else ""


func set_chosen(on: bool) -> void:
	var palette := UI.palette
	for state: StringName in [&"normal", &"hover", &"pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = palette.surface_hover if on or state != &"normal" else palette.surface
		box.border_color = palette.highlight if on else Color(palette.border, 0.6)
		box.set_border_width_all(3 if on else 1)
		box.set_corner_radius_all(5)
		box.set_content_margin_all(6)
		add_theme_stylebox_override(state, box)


func _get_drag_data(_at: Vector2) -> Variant:
	if id.is_empty():
		return null
	var picture := TextureRect.new()
	picture.texture = icon
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.size = Vector2.ONE * 76
	picture.position = -picture.size * 0.5
	var holder := Control.new()
	holder.add_child(picture)
	set_drag_preview(holder)
	return {"part": id, "from": self}


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return takes_drops and data is Dictionary and data.has("part")


func _drop_data(_at: Vector2, data: Variant) -> void:
	dropped.emit(data.part, data.from)
