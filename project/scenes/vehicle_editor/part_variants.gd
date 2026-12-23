class_name PartVariants
extends PanelContainer
## The sizes of one part in a row, shown beside a slot while the mouse is on it (the inventory and
## the hotbar). They are slots like any other: hovering describes one, clicking chooses it, and
## one can be dragged into the hotbar. It goes away once the mouse has left it and the slot.

signal chosen(id: StringName)
signal hovered(id: StringName)

const SIDE := 80.0

var _icons: PartIcons
var _row := HBoxContainer.new()
var _anchor := Rect2()             # the slot it belongs to, on the screen
var _grace := 0.0


func _init(icons: PartIcons) -> void:
	_icons = icons
	theme_type_variation = &"TextBlock"
	visible = false
	top_level = true
	z_index = 10
	_row.add_theme_constant_override(&"separation", 6)
	add_child(_row)
	set_process(false)


## The sizes of `id`'s family by the slot `from` (above it, or below), unless it has only one.
func show_for(id: StringName, from: Control, above: bool) -> void:
	var variants := PartCatalog.variants_of(id)
	if variants.size() < 2:
		visible = false
		set_process(false)
		return
	_anchor = from.get_global_rect()
	for old in _row.get_children():
		_row.remove_child(old)
		old.queue_free()
	for variant in variants:
		var slot := PartSlot.new(_icons, SIDE)
		slot.set_part(variant)
		slot.tooltip_text = ""
		slot.hovered.connect(func(which: StringName) -> void: hovered.emit(which))
		slot.pressed.connect(func() -> void:
			hide_now()
			chosen.emit(variant))
		_row.add_child(slot)
	reset_size()
	var wanted := Vector2(_anchor.get_center().x - size.x * 0.5, _anchor.position.y - size.y - 6 if above else _anchor.end.y + 6)
	var screen := get_viewport_rect().size
	global_position = wanted.clamp(Vector2(8, 8), screen - size - Vector2(8, 8))
	visible = true
	_grace = 0.15
	set_process(true)


## The slot it is shown for is this one.
func is_for(from: Control) -> bool:
	return visible and _anchor.is_equal_approx(from.get_global_rect())


func hide_now() -> void:
	visible = false
	set_process(false)


func _process(delta: float) -> void:
	var mouse := get_global_mouse_position()
	# Between the slot and the row there is a gap: the box over both counts.
	var over := get_global_rect().merge(_anchor).grow(4.0)
	if over.has_point(mouse) or get_viewport().gui_is_dragging():
		_grace = 0.15
		return
	_grace -= delta
	if _grace <= 0.0:
		hide_now()
