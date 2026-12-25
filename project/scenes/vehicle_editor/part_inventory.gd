class_name PartInventory
extends PanelContainer
## All parts there are: tabs by kind, a search, a grid to choose from or drag into the hotbar, and
## on the right what the part under the mouse is. The grid has one of each part; the mouse on it
## shows its other sizes (PartVariants), which are chosen and dragged the same way.
##
## The last tab, Processors: the blank processors, then the presets and the processors saved
## (ProcessorLibrary). Choosing one of those places processors with its program.

signal chosen(id: StringName)
signal program_chosen(data: Dictionary)

const PROCESSORS := "Processors"
const MOST_SAVED := 150            # saved processors shown at a time: a search finds the others

const SLOT_SIDE := 104.0

var search := LineEdit.new()

var _icons: PartIcons
var _tabs := TabBar.new()
var _grid := HFlowContainer.new()
var _nothing := Label.new()
var _picture := TextureRect.new()
var _title := Label.new()
var _text := Label.new()
var _facts := Label.new()
var _variants: PartVariants
var _extra := VBoxContainer.new()   # the Processors tab's presets and saved ones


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
		if _section() == PROCESSORS:
			return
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
	_tabs.clip_tabs = false
	for section in PartCatalog.SECTIONS:
		_tabs.add_tab(section)
	_tabs.add_tab(PROCESSORS)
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
	_extra.add_theme_constant_override(&"separation", 8)
	column.add_child(_extra)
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
	# What it is, in room of its own: a long description scrolls rather than making the window taller.
	var about_scroll := ScrollContainer.new()
	about_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	about_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(about_scroll)
	var about := VBoxContainer.new()
	about.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	about.add_theme_constant_override(&"separation", 10)
	about_scroll.add_child(about)
	_title.theme_type_variation = &"Heading"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.add_child(_title)
	_text.theme_type_variation = &"Body"
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.add_child(_text)
	_facts.theme_type_variation = &"Caption"
	_facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	about.add_child(_facts)
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "Click to select; point at a part for its other sizes. Drag one to a slot below to add it to the hotbar. A click outside closes this."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(hint)
	refresh()
	describe(&"block")


func _section() -> String:
	return PartCatalog.SECTIONS[_tabs.current_tab] if _tabs.current_tab < PartCatalog.SECTIONS.size() else PROCESSORS


func refresh() -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	for child in _extra.get_children():
		_extra.remove_child(child)
		child.queue_free()
	_variants.hide_now()
	if _section() == PROCESSORS:
		_show_processors()
		return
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


## The Processors tab: the blank processor (its sizes on the mouse), a slim line, the presets, a slim
## line, the saved ones; all that fit the search.
func _show_processors() -> void:
	var words := search.text.strip_edges().to_lower().split(" ", false)
	var fits := func(one: Dictionary) -> bool:
		var text := ("%s %s %s" % [one.name, " ".join(one.inputs.map(func(entry: Array) -> String: return entry[0])), " ".join(one.outputs)]).to_lower()
		return Array(words).all(func(word: String) -> bool: return text.contains(word))
	if PartCatalog.search_families(search.text, "Controls").has(&"processor") or words.is_empty():
		var slot := PartSlot.new(_icons, SLOT_SIDE)
		slot.set_part(&"processor")
		slot.hovered.connect(func(which: StringName) -> void:
			describe(which)
			if not _variants.is_for(slot):
				_variants.show_for(which, slot, false))
		slot.pressed.connect(func() -> void: chosen.emit(&"processor"))
		_grid.add_child(slot)
	var presets := ProcessorLibrary.presets().filter(fits)
	var saved := ProcessorLibrary.list().filter(fits)
	_add_programs("Presets", presets)
	_add_programs("Saved", saved.slice(0, MOST_SAVED) if not saved.is_empty() else [])
	if saved.size() > MOST_SAVED:
		_extra.add_child(_caption("%d of %d shown: search to find the others." % [MOST_SAVED, saved.size()]))
	elif ProcessorLibrary.list().is_empty() and words.is_empty():
		_extra.add_child(_caption("Processors you save on a processor's page show here."))
	_nothing.visible = _grid.get_child_count() == 0 and presets.is_empty() and saved.is_empty()
	_nothing.text = "No processors match this search."


func _add_programs(heading: String, programs: Array) -> void:
	if programs.is_empty():
		return
	var line := HSeparator.new()   # slim, and not in the way
	line.modulate.a = 0.45
	_extra.add_child(line)
	_extra.add_child(_caption(heading))
	var grid := HFlowContainer.new()
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 8)
	_extra.add_child(grid)
	for one: Dictionary in programs:
		grid.add_child(_program_slot(one))


func _caption(text: String) -> Label:
	var label := Label.new()
	label.theme_type_variation = &"Caption"
	label.text = text
	return label


func _program_slot(one: Dictionary) -> Button:
	var button := Button.new()
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(SLOT_SIDE, SLOT_SIDE + 22)
	button.tooltip_text = ProcessorLibraryPage.describe(one)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 6)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(column)
	var picture := ProcessorPicture.new(Vector2.ONE * (SLOT_SIDE - 30))
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	picture.show_program(one.code, one.inputs)
	column.add_child(picture)
	var title := Label.new()
	title.theme_type_variation = &"Caption"
	title.text = one.name
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = SLOT_SIDE - 12
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(title)
	button.mouse_entered.connect(func() -> void: _describe_program(one))
	button.pressed.connect(func() -> void: program_chosen.emit(one))
	return button


func _describe_program(one: Dictionary) -> void:
	var size: StringName = one.size if not StringName(one.size).is_empty() else &"processor"
	_picture.texture = _icons.get_icon(size)
	_title.text = one.name
	var lines := PackedStringArray()
	for entry: Array in one.inputs:
		lines.append("%s%s" % [entry[0], (": " + entry[1]) if not str(entry[1]).is_empty() else ""])
	_text.text = "Inputs:\n%s\nOutputs: %s" % ["\n".join(lines) if not lines.is_empty() else "named after what is linked",
		", ".join(one.outputs) if not (one.outputs as PackedStringArray).is_empty() else "none"]
	_facts.text = "Fits a Processor %s, the smallest with room for its inputs. Click to place processors with this program." % ProcessorLibrary.size_text(size)


func count() -> int:
	return _grid.get_child_count()


func describe(id: StringName) -> void:
	if id.is_empty():
		return
	_picture.texture = _icons.get_icon(id)
	_title.text = PartCatalog.title_of(id)
	_text.text = PartCatalog.description_of(id)
	_facts.text = PartCatalog.size_text(id)
