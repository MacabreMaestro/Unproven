class_name PartInventory
extends PanelContainer
## All parts there are: tabs by kind, a search, a grid to choose from or drag into the hotbar, and
## on the right what the part under the mouse is. The grid has one of each part; the mouse on it
## shows its other sizes (PartVariants), which are chosen and dragged the same way.

signal chosen(id: StringName)

const SLOT_SIDE := 104.0

var search := LineEdit.new()
var shown_part := &""             # under the mouse, or the last one that was

var _icons: PartIcons
var _tabs := TabBar.new()
var _grid := HFlowContainer.new()
var _nothing := Label.new()
var _picture := TextureRect.new()
var _title := Label.new()
var _text := Label.new()
var _facts := Label.new()
var _variants: PartVariants


func _init(icons: PartIcons) -> void:
	_icons = icons
	theme_type_variation = &"TextBlock"
	custom_minimum_size = Vector2(1120, 600)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 24)
	add_child(row)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override(&"separation", 12)
	row.add_child(left)
	search.placeholder_text = "Search parts"
	search.clear_button_enabled = true
	search.text_changed.connect(func(_t: String) -> void: refresh())
	search.text_submitted.connect(func(_t: String) -> void:
		var found := PartCatalog.search(search.text, _section())
		if not found.is_empty():
			chosen.emit(found[0]))
	_variants = PartVariants.new(icons)
	_variants.hovered.connect(describe)
	_variants.chosen.connect(func(id: StringName) -> void: chosen.emit(id))
	add_child(_variants)
	visibility_changed.connect(func() -> void:
		if not visible:
			_variants.hide_now())
	left.add_child(search)
	_tabs.focus_mode = Control.FOCUS_NONE
	for section in PartCatalog.SECTIONS:
		_tabs.add_tab(section)
	_tabs.tab_changed.connect(func(_i: int) -> void: refresh())
	left.add_child(_tabs)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override(&"h_separation", 8)
	_grid.add_theme_constant_override(&"v_separation", 8)
	column.add_child(_grid)
	_nothing.theme_type_variation = &"Body"
	column.add_child(_nothing)

	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(330, 0)
	right.add_theme_constant_override(&"separation", 10)
	row.add_child(right)
	_picture.custom_minimum_size = Vector2(330, 280)
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	right.add_child(_picture)
	_title.theme_type_variation = &"Heading"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_title)
	_text.theme_type_variation = &"Body"
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_text)
	_facts.theme_type_variation = &"Caption"
	right.add_child(_facts)
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "Click to select. Hold the mouse on a part for its other sizes.\nDrag to a slot below to add it to the hotbar."
	hint.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
	right.add_child(hint)
	refresh()
	describe(&"block")


func _section() -> String:
	return PartCatalog.SECTIONS[_tabs.current_tab]


func refresh() -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_variants.hide_now()
	var found := PartCatalog.search_families(search.text, _section())
	for id in found:
		var slot := PartSlot.new(_icons, SLOT_SIDE)
		slot.set_part(id)
		slot.hovered.connect(func(which: StringName) -> void:
			describe(which)
			if not _variants.is_for(slot):
				_variants.show_for(which, slot, false))
		slot.pressed.connect(func() -> void: chosen.emit(id))
		_grid.add_child(slot)
	_nothing.visible = found.is_empty()
	_nothing.text = "No parts match this search." if not search.text.strip_edges().is_empty() else "No parts in this category."


func count() -> int:
	return _grid.get_child_count()


func describe(id: StringName) -> void:
	if id.is_empty():
		return
	shown_part = id
	_picture.texture = _icons.get_icon(id)
	_title.text = PartCatalog.title_of(id)
	_text.text = PartCatalog.description_of(id)
	_facts.text = PartCatalog.size_text(id)
