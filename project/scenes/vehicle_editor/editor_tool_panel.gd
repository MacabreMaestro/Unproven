class_name EditorToolPanel
extends HBoxContainer
## The tools on the right of the vehicle editor: a bar of buttons, and beside it the menu of the
## tool in use. The editor reads the variables here and is told through the signals; nothing here
## changes the vehicle.
##
## Two menus stay open beside others until they are closed: the mirror's, whatever tool is used, and the
## colors', while parts are placed or deleted. Tools without a menu: placing (none chosen) and Delete. The
## mirror's planes stay on while its menu is closed.

signal tool_chosen(tool: int)      # VehicleEditor.Tool, or MIRROR
signal changed                     # the mirror, the paint
signal painting_wanted             # a way to paint was chosen while parts are placed
signal centre_wanted
signal clipboard_wanted(action: StringName)   # &"copy", &"cut", &"paste", &"delete", &"clear", &"all", &"unlink", &"material"
signal plane_moving(axis: int)     # the mirror plane that is dragged with its arrow, -1: none

const BAR := 18.0                  # pixels: a scroll bar, where one is needed
const TOP := 96.0                  # pixels: the bar at the top of the editor
const MIRROR := 100                # as a tool: only the menu
## [tool, icon, name, action, what it is for]
const BUTTONS: Array = [
	[1, "delete", "Delete", &"editor_delete", "Click or drag over parts to delete them."],
	[2, "paint", "Paint", &"editor_paint", "Paint faces, planes or the whole vehicle."],
	[6, "select", "Select", &"editor_select", "Select, copy, cut and paste parts."],
	[8, "stretch", "Stretch", &"editor_stretch", "Stretch a part's flat sides, a block at a time."],
	[MIRROR, "mirror", "Mirror", &"editor_mirror", "Build both sides at once."],
	[4, "tune", "Tune", &"editor_tune", "Part options: names, speed, strength, ranges, processor code."],
	[3, "logic", "Logic", &"editor_logic", "Link controls, lights, processors, servos and hinges."],
	[10, "material", "Material", &"editor_material", "What parts are made of: how heavy they are, and where the weight is."],
	[5, "bodies", "Bodies", &"editor_bodies", "Physics bodies: see, merge, primary or secondary."],
	[9, "volumes", "Volume", &"editor_volumes", "Closed spaces: see them, and make them rooms, solid or hidden."],
	[7, "move", "Move", &"editor_move_tool", "Where the vehicle spawns, beyond the workbench."],
]
const SWATCHES: Array[int] = [0xFFFFFF, 0xC4C8CE, 0x7C828C, 0x3A3F48, 0x15181D, 0x7A2E22, 0xC23B2E, 0xE67E30, 0xF0C23C, 0x8FBF4A,
	0x3F7D44, 0x2B5C57, 0x55A5C8, 0x2F5FA8, 0x27365F, 0x6B4C9A, 0xC77BA6, 0x8A6242, 0xC9A877, 0x5A6440]
const OWN_COLORS := 20             # two rows
const SCOPES: Array = [["face", "Face"], ["plane", "Plane"], ["outside", "Outer Faces"], ["same", "Same Color"], ["all", "Everything"]]

var color := 0xFFFFFF              # what is painted, and what new parts are
var made_of := 0                   # what parts are made of with the Material tool, and what new ones are (PartCatalog.MATERIALS)
var selection_made_of := 1         # what Set Material makes the selected parts of (PartCatalog.MATERIALS)
var scope := "face"
var mirror: Array[bool] = [false, false, false]
var mirror_at := Vector3i.ZERO     # in half cells: odd = through the middle of a cell
var moving_plane := -1

var _buttons := {}                 # tool -> Button
var _arranging := false
var _menus := BoxContainer.new()   # the two menus, over each other if there is room, else side by side
var _menu := PanelContainer.new()
var _mirror_menu := PanelContainer.new()
var _title := Label.new()
var _current := Panel.new()        # the paint, beside the title of the paint menu
var _pages := {}                   # tool -> Control
var _swatches: Array[Button] = []
var _own: Array[Button] = []
var _own_chosen := -1
var _picker := ColorPicker.new()
var _custom := Button.new()
var _paint_hint := Label.new()
var _scopes := {}                  # scope -> Button
var _axes: Array[CheckBox] = []
var _centred: Array[Button] = []
var _movers: Array[Button] = []
var _where := Label.new()
var _paste: Button
var _materials := {}               # material -> Button
var _mass := Label.new()
var _volume_count := Label.new()
var _volume_under := Label.new()


func _init() -> void:
	add_theme_constant_override(&"separation", 12)
	alignment = BoxContainer.ALIGNMENT_END
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_menus.vertical = true
	_menus.alignment = BoxContainer.ALIGNMENT_CENTER
	_menus.add_theme_constant_override(&"separation", 12)
	_menus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_menus)
	var mirror_column := _begin_menu(_mirror_menu)
	var column := _begin_menu(_menu)
	_title.theme_type_variation = &"Heading"
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override(&"separation", 10)
	column.add_child(heading)
	heading.add_child(_title)
	_current.custom_minimum_size = Vector2(34, 20)
	_current.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_current.tooltip_text = "The current color"
	heading.add_child(_current)
	var mirror_title := Label.new()
	mirror_title.theme_type_variation = &"Heading"
	mirror_title.text = "Mirror"
	mirror_column.add_child(mirror_title)
	for entry: Array in BUTTONS:
		var page := VBoxContainer.new()
		page.add_theme_constant_override(&"separation", 8)
		page.visible = entry[0] == MIRROR
		(mirror_column if entry[0] == MIRROR else column).add_child(page)
		_pages[entry[0]] = page
	_build_paint(_pages[2])
	_build_hint(_pages[3], "Drag from an output (right) to an input (left) to link them. Drag a linked input away to drop its link, or Shift + drag an output to move all of its links.\n\nHold Ctrl and click an output, then one input after another, to link it to them all.\n\nAn input takes one link; an output can feed any number. Click a part's name to keep it open.\n\nRound marks are any number, square ones on or off, half full ones a fraction from 0 to 1, triangles a color. A small sign marks a link between kinds that don't go together.")
	_build_hint(_pages[4], "Click a part to see its options on the left.")
	_build_hint(_pages[5], "Each body has its own color. Click one to see it on the left, set it primary or secondary, or merge it into another.")
	_build_select(_pages[6])
	_build_move(_pages[7])
	_build_hint(_pages[8], "Click a part to work on it, then drag one of its flat sides to stretch it out or in, a block at a time. It stops at other parts.\n\nBlocks, wedges, corners and pyramids stretch every way, straight pipes and shafts along their length. A gearbox grows longer or thicker, a wheel all round, an axle at both ends, a suspension arm outward. Other parts keep their size.\n\nClick empty space or press Esc to let the part go.")
	_build_volumes(_pages[9])
	_build_materials(_pages[10])
	_build_mirror(_pages[MIRROR])
	var bar := VBoxContainer.new()
	bar.add_theme_constant_override(&"separation", 8)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(bar)
	for entry: Array in BUTTONS:
		var button := _round_button(entry[1], "%s (%s)\n%s" % [entry[2], InputActions.text(entry[3]), entry[4]])
		button.toggle_mode = true
		button.pressed.connect(func() -> void: tool_chosen.emit(entry[0]))
		bar.add_child(button)
		_buttons[entry[0]] = button
	set_color(int(Settings.get_value("editor", "paint")))


static func _begin_menu(menu: PanelContainer) -> VBoxContainer:
	menu.theme_type_variation = &"TextBlock"
	menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	menu.visible = false
	var scroll := ScrollContainer.new()   # only when it is higher than there is room (_arrange())
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	menu.add_child(scroll)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(320, 0)
	column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # as wide with a scroll bar as without
	column.add_theme_constant_override(&"separation", 10)
	scroll.add_child(column)
	return column


func _ready() -> void:
	for menu: Control in [_menu, _mirror_menu]:
		_menus.add_child(menu)
		menu.get_child(0).get_child(0).minimum_size_changed.connect(_arrange_soon)
	_menus.move_child(_mirror_menu, 0)
	get_viewport().size_changed.connect(_arrange_soon)


## Once for all that changes in a frame.
func _arrange_soon() -> void:
	if not _arranging:
		_arranging = true
		_arrange.call_deferred()


## The two menus over each other while both fit between the bar at the top and the bottom, else side by side.
func _arrange() -> void:
	_arranging = false
	var room := get_viewport_rect().size.y - 2.0 * TOP
	var both := 12.0
	for menu: PanelContainer in [_menu, _mirror_menu]:
		var scroll: ScrollContainer = menu.get_child(0)
		var wanted := (scroll.get_child(0) as Control).get_combined_minimum_size()
		var border := menu.get_theme_stylebox(&"panel").get_minimum_size().y
		var high := minf(wanted.y, room - border)
		scroll.custom_minimum_size = Vector2(wanted.x + (BAR if high < wanted.y else 0.0), high)
		both += high + border
	_menus.vertical = not (_menu.visible and _mirror_menu.visible) or both <= room


## Shows the tool in use (VehicleEditor.Tool) and its menu; `mirror_menu`, `paint_menu`: these are open too
## (the colors only where the tool has no menu of its own).
func show_tool(tool: int, mirror_menu: bool, paint_menu := false) -> void:
	var shown := 2 if paint_menu and tool in [0, 1] else tool
	for kind: int in _buttons:
		(_buttons[kind] as Button).set_pressed_no_signal(kind == tool or kind == shown or (kind == MIRROR and (mirror_menu or has_mirror())))
	for kind: int in _pages:
		(_pages[kind] as Control).visible = kind == shown or kind == MIRROR
	_paint_hint.text = "Ctrl + click takes the color of a face." if tool == 2 else "New parts get this color. Choose one of these ways to paint again."
	_mirror_menu.visible = mirror_menu
	_menu.visible = _pages.has(shown) and shown != 1   # Delete has no menu
	for entry: Array in BUTTONS:
		if entry[0] == shown:
			_title.text = entry[2]
	_current.visible = shown == 2
	if not mirror_menu and moving_plane >= 0:
		_move_plane(-1)
	_arrange()


func has_mirror() -> bool:
	return mirror.has(true)


func set_color(to: int) -> void:
	color = to & 0xFFFFFF
	_picker.color = Color.hex((color << 8) | 0xFF)
	_mark_color()


func _mark_color() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color.hex((color << 8) | 0xFF)
	box.set_corner_radius_all(6)
	box.set_border_width_all(1)
	box.border_color = Color(UI.palette.border, 0.9)
	box.anti_aliasing = true
	_current.add_theme_stylebox_override(&"panel", box)
	for i in _swatches.size():
		_swatches[i].set_pressed_no_signal(SWATCHES[i] == color)
	var own := _own_colors()
	for i in _own.size():
		_own[i].set_pressed_no_signal(i == _own_chosen and (own[i] == color or own[i] < 0))


## The paint is kept for the next time (and new parts are painted with it).
func keep_color() -> void:
	if int(Settings.get_value("editor", "paint")) != color:
		Settings.set_value("editor", "paint", color)


func say_where(shift: Vector3i) -> void:
	var metres := Vector3(shift) * VehicleDesign.GRID
	_where.text = "Side  %+.1f m\nHeight  %+.1f m\nDistance  %+.1f m" % [metres.x, metres.y, -metres.z]


func set_mirror(to: Array[bool]) -> void:
	mirror = to.duplicate()
	for axis in 3:
		_axes[axis].set_pressed_no_signal(mirror[axis])
	_show_mirror()


## Pasting can be done now (something is copied).
func set_can_paste(on: bool) -> void:
	_paste.disabled = not on


# ------------------------------------------------------------------ paint

static func _own_colors() -> Array:
	var out: Array = (Settings.get_value("editor", "colors") as Array).duplicate()
	out.resize(OWN_COLORS)
	for i in out.size():
		out[i] = int(out[i]) if out[i] != null else -1
	return out


func _build_paint(page: VBoxContainer) -> void:
	var grid := GridContainer.new()
	grid.columns = 10
	grid.add_theme_constant_override(&"h_separation", 4)
	grid.add_theme_constant_override(&"v_separation", 4)
	page.add_child(grid)
	for value in SWATCHES:
		var swatch := _swatch(value)
		swatch.pressed.connect(func() -> void:
			_own_chosen = -1
			set_color(value)
			keep_color()
			changed.emit())
		grid.add_child(swatch)
		_swatches.append(swatch)
	var own_title := Label.new()
	own_title.theme_type_variation = &"Caption"
	own_title.text = "Your colors: Save Color keeps the current color in the selected slot, or in the first empty one."
	own_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(own_title)
	var own_row := GridContainer.new()
	own_row.columns = 10
	own_row.add_theme_constant_override(&"h_separation", 4)
	page.add_child(own_row)
	for i in OWN_COLORS:
		var slot := _swatch(-1)
		slot.pressed.connect(func() -> void: _use_own(i))
		own_row.add_child(slot)
		_own.append(slot)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	page.add_child(row)
	_custom.text = "Custom"
	_custom.theme_type_variation = &"SmallButton"
	_custom.toggle_mode = true
	_custom.focus_mode = Control.FOCUS_NONE
	_custom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom.tooltip_text = "Mix a color of your own."
	_custom.toggled.connect(func(on: bool) -> void: _picker.visible = on)
	row.add_child(_custom)
	var keep := Button.new()
	keep.text = "Save Color"
	keep.theme_type_variation = &"SmallButton"
	keep.focus_mode = Control.FOCUS_NONE
	keep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	keep.tooltip_text = "Saves the current color in the selected slot of your colors, or in the first empty one."
	keep.pressed.connect(_keep_own)
	row.add_child(keep)
	_picker.picker_shape = ColorPicker.SHAPE_HSV_WHEEL
	_picker.color_mode = ColorPicker.MODE_RGB
	_picker.edit_alpha = false
	_picker.edit_intensity = false
	_picker.can_add_swatches = false
	_picker.presets_visible = false
	_picker.sampler_visible = false
	_picker.color_modes_visible = false
	_picker.sliders_visible = true
	_picker.hex_visible = true
	_picker.visible = false
	_picker.custom_minimum_size.x = 300
	_picker.color_changed.connect(func(c: Color) -> void:
		color = c.to_rgba32() >> 8
		_mark_color()
		changed.emit())
	_picker.mouse_exited.connect(keep_color)
	page.add_child(_picker)
	var scopes := GridContainer.new()
	scopes.columns = 2
	scopes.add_theme_constant_override(&"h_separation", 6)
	scopes.add_theme_constant_override(&"v_separation", 6)
	page.add_child(scopes)
	var group := ButtonGroup.new()
	for entry: Array in SCOPES:
		var choice := Button.new()
		choice.text = entry[1]
		choice.theme_type_variation = &"SmallButton"
		choice.toggle_mode = true
		choice.button_group = group
		choice.focus_mode = Control.FOCUS_NONE
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.button_pressed = entry[0] == scope
		choice.tooltip_text = {"face": "One face of one part.", "plane": "Faces of joined parts that lie in one flat plane.",
			"outside": "Every face on the outside of the vehicle.", "same": "Every face in the color of the one clicked.",
			"all": "Every face of every part."}[entry[0]]
		choice.pressed.connect(func() -> void:
			scope = entry[0]
			painting_wanted.emit())
		scopes.add_child(choice)
		_scopes[entry[0]] = choice
	_paint_hint.theme_type_variation = &"Caption"
	_paint_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_paint_hint)
	_show_own()


func _swatch(value: int) -> Button:
	var swatch := Button.new()
	swatch.toggle_mode = true
	swatch.focus_mode = Control.FOCUS_NONE
	swatch.custom_minimum_size = Vector2(28, 28)
	_paint_swatch(swatch, value)
	return swatch


func _paint_swatch(swatch: Button, value: int) -> void:
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color.hex((value << 8) | 0xFF) if value >= 0 else Color(UI.palette.surface, 0.4)
		box.set_corner_radius_all(4)
		box.set_border_width_all(1 if state == &"normal" else 3)
		box.border_color = Color(UI.palette.border, 0.6) if state == &"normal" else UI.palette.highlight if state.contains("pressed") else UI.palette.accent
		if value < 0 and state == &"normal":
			box.border_color = Color(UI.palette.border, 0.9)
		swatch.add_theme_stylebox_override(state, box)
	swatch.tooltip_text = "#%06X" % value if value >= 0 else "Empty"


func _show_own() -> void:
	var own := _own_colors()
	for i in _own.size():
		_paint_swatch(_own[i], own[i])
	_mark_color()


## Selects a slot: one with a color makes it the paint; an empty one is where Save Color goes.
## Neither changes what is kept in the slots.
func _use_own(i: int) -> void:
	var own := _own_colors()
	_own_chosen = i
	if own[i] >= 0:
		set_color(own[i])
		keep_color()
		changed.emit()
	_show_own()


func _keep_own() -> void:
	var own := _own_colors()
	var place := _own_chosen if _own_chosen >= 0 else own.find(-1)
	if place < 0:   # all full and none selected: the last one gives way
		place = OWN_COLORS - 1
	own[place] = color
	_own_chosen = place
	Settings.set_value("editor", "colors", own)
	keep_color()
	_show_own()


# ------------------------------------------------------------------ the others

func _build_hint(page: VBoxContainer, text: String) -> void:
	var hint := Label.new()
	hint.theme_type_variation = &"Body"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.text = text
	page.add_child(hint)


func _build_materials(page: VBoxContainer) -> void:
	var group := ButtonGroup.new()
	for i in PartCatalog.MATERIALS.size():
		var entry: Array = PartCatalog.MATERIALS[i]
		var choice := Button.new()
		choice.text = "%s   %s kg/m³" % [entry[0], PartCatalog.grouped(roundi(UnpBuild.get_material_density(i)))]
		choice.theme_type_variation = &"SmallButton"
		choice.toggle_mode = true
		choice.button_group = group
		choice.focus_mode = Control.FOCUS_NONE
		choice.alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.icon = _material_dot(entry[2])
		choice.button_pressed = i == made_of
		choice.tooltip_text = entry[1]
		choice.pressed.connect(func() -> void:
			made_of = i
			changed.emit())
		page.add_child(choice)
		_materials[i] = choice
	_build_hint(page, "Click a part, or drag over parts, to make them of the chosen material; new parts are made of it too. Ctrl + click takes the material of a part.\n\nParts of every material but light alloy show in its color, and a mark shows where the middle of the vehicle's weight is. Painting doesn't change.")
	_mass.theme_type_variation = &"Caption"
	_mass.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(_mass)


## The Material tool's choice, as when one is clicked (`to`: PartCatalog.MATERIALS).
func set_made_of(to: int) -> void:
	made_of = clampi(to, 0, PartCatalog.MATERIALS.size() - 1)
	(_materials[made_of] as Button).set_pressed_no_signal(true)


## The vehicle's mass on the Material tool's page: `counts`, parts of each material.
func show_mass(mass: float, counts: Array) -> void:
	var lines := ["Mass: %s" % PartCatalog.mass_text(mass)]
	for i in counts.size():
		if int(counts[i]) > 0:
			lines.append("%s: %d %s" % [PartCatalog.MATERIALS[i][0], int(counts[i]), "part" if int(counts[i]) == 1 else "parts"])
	_mass.text = "\n".join(lines)


static func _material_dot(color: Color) -> Texture2D:
	var image := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _build_volumes(page: VBoxContainer) -> void:
	_build_hint(page, "Every space closed off on all sides has a color of its own; the vehicle turns see-through. Click a space to see it on the left and choose what it becomes.\n\nAir goes around parts as they look, so thin walls, slopes and wedges laid over a hole all close a space, and a gap narrower than a quarter of a cube is closed too. The turning heads of servos and hinges close nothing, and neither do pipes; controls close their whole block. Doors close what they cover as built.\n\nThis changes the vehicle in the world only. In the editor everything stays as built.")
	for label: Label in [_volume_count, _volume_under]:
		label.theme_type_variation = &"Caption"
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		page.add_child(label)


## What the volume tool found: how many spaces (UnpBuild.get_volumes()), and the one under the mouse.
func show_volumes(count: int, too_large: bool) -> void:
	if too_large:
		_volume_count.text = "This vehicle is too large to look for closed spaces."
	else:
		_volume_count.text = "No closed spaces." if count == 0 else "1 closed space." if count == 1 else "%d closed spaces." % count


## `space`: get_volumes() of the one under the mouse, {} if none; `kind` its VehicleDesign.VOLUME_KINDS.
func show_volume_under(space: Dictionary, kind: int) -> void:
	if space.is_empty():
		_volume_under.text = ""
		return
	var parts := int(space.parts)
	_volume_under.text = "Under the mouse: %s, %.2f m³%s" % [VehicleDesign.VOLUME_KINDS[kind][1], float(space.space),
		"" if parts == 0 else ", 1 part inside" if parts == 1 else ", %d parts inside" % parts]


func _build_select(page: VBoxContainer) -> void:
	_build_hint(page, "Drag over parts to select them. Ctrl + click selects one part; Shift + click adds a part or leaves it out. Drag the handles to change the box, the arrows to move it.")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 6)
	grid.add_theme_constant_override(&"v_separation", 6)
	page.add_child(grid)
	for entry: Array in [[&"copy", "Copy", &"editor_copy"], [&"cut", "Cut", &"editor_cut"], [&"paste", "Paste", &"editor_paste"],
			[&"delete", "Delete", &"editor_clear_selection"], [&"unlink", "Clear Links", &""], [&"all", "Whole Vehicle", &""],
			[&"clear", "Reset Grid", &""]]:
		var button := Button.new()
		button.text = entry[1]
		button.theme_type_variation = &"SmallButton"
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if entry[2] != &"":
			button.tooltip_text = InputActions.text(entry[2])
		else:
			button.tooltip_text = {&"all": "Select every part.", &"clear": "Clear the selection box.",
				&"unlink": "Remove every logic link between the selection and the rest of the vehicle. Links inside the selection stay."}[entry[0]]
		button.pressed.connect(func() -> void: clipboard_wanted.emit(entry[0]))
		grid.add_child(button)
		if entry[0] == &"paste":
			_paste = button
	_paste.disabled = true
	# Many parts at once of another material: once, those of light alloy (what parts are made of
	# unless chosen); twice quickly, every one.
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	page.add_child(row)
	var choice := OptionButton.new()
	choice.theme_type_variation = &"SmallButton"
	choice.focus_mode = Control.FOCUS_NONE
	choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice.tooltip_text = "The material Set Material uses."
	for i in PartCatalog.MATERIALS.size():
		choice.add_icon_item(_material_dot(PartCatalog.MATERIALS[i][2]), PartCatalog.MATERIALS[i][0], i)
	choice.select(selection_made_of)
	choice.item_selected.connect(func(index: int) -> void: selection_made_of = choice.get_item_id(index))
	row.add_child(choice)
	var set_material := Button.new()
	set_material.text = "Set Material"
	set_material.theme_type_variation = &"SmallButton"
	set_material.focus_mode = Control.FOCUS_NONE
	set_material.tooltip_text = "Makes the light alloy parts in the selection of the chosen material. Double-click to change every part in the selection."
	set_material.pressed.connect(func() -> void: clipboard_wanted.emit(&"material"))
	row.add_child(set_material)
	var keys := Label.new()
	keys.theme_type_variation = &"Caption"
	keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys.text = "A paste shows in the selection box: drag it over the vehicle or along its arrows, %s / %s / %s turn it, %s / %s / %s mirror it; click outside it to place it, Esc stops. Parts in the way are shown in red and replaced." % [InputActions.text(&"editor_rotate_x"),
		InputActions.text(&"editor_rotate_y"), InputActions.text(&"editor_rotate_z"), InputActions.text(&"editor_flip_x"),
		InputActions.text(&"editor_flip_y"), InputActions.text(&"editor_flip_z")]
	page.add_child(keys)


func _build_move(page: VBoxContainer) -> void:
	_build_hint(page, "Drag an arrow to set where the vehicle spawns.")
	_where.theme_type_variation = &"Body"
	page.add_child(_where)
	var back := Button.new()
	back.theme_type_variation = &"SmallButton"
	back.focus_mode = Control.FOCUS_NONE
	back.text = "Recenter"
	back.pressed.connect(func() -> void: centre_wanted.emit())
	page.add_child(back)


func _build_mirror(page: VBoxContainer) -> void:
	for axis in 3:
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 4)
		page.add_child(row)
		var check := CheckBox.new()
		check.text = ["Left and Right", "Up and Down", "Front and Back"][axis]
		check.focus_mode = Control.FOCUS_NONE
		check.add_theme_font_size_override(&"font_size", 18)
		check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		check.toggled.connect(func(on: bool) -> void:
			mirror[axis] = on
			if not on and moving_plane == axis:
				_move_plane(-1)
			_show_mirror()
			changed.emit())
		row.add_child(check)
		_axes.append(check)
		var centred := _small("Center", "On: the plane goes through the middle of a block. Off: between two blocks.")
		centred.toggle_mode = true
		centred.button_pressed = true
		centred.toggled.connect(func(on: bool) -> void:
			if (posmod(mirror_at[axis], 2) == 1) != on:
				mirror_at[axis] += 1
			changed.emit())
		row.add_child(centred)
		_centred.append(centred)
		for step: int in [-1, 1]:
			var nudge := _small("−" if step < 0 else "+", "Moves this plane by one block")
			nudge.pressed.connect(func() -> void:
				mirror_at[axis] += step * 2
				changed.emit())
			row.add_child(nudge)
		var mover := _small("Move", "Drag the arrow on the plane to move it")
		mover.toggle_mode = true
		mover.toggled.connect(func(on: bool) -> void: _move_plane(axis if on else -1))
		row.add_child(mover)
		_movers.append(mover)
	_build_hint(page, "The planes stay on when this menu is closed.")
	_show_mirror()


func _move_plane(axis: int) -> void:
	moving_plane = axis
	for i in _movers.size():
		_movers[i].set_pressed_no_signal(i == axis)
	plane_moving.emit(axis)


## Puts the buttons right after the planes changed.
func _show_mirror() -> void:
	for axis in 3:
		_centred[axis].set_pressed_no_signal(posmod(mirror_at[axis], 2) == 1)
		_centred[axis].disabled = not mirror[axis]
		_movers[axis].disabled = not mirror[axis]


## The editor moved the planes (a new vehicle, an arrow).
func show_mirror() -> void:
	for axis in 3:
		_axes[axis].set_pressed_no_signal(mirror[axis])
	_show_mirror()


func _small(text: String, tip: String) -> Button:
	var button := Button.new()
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.text = text
	button.tooltip_text = tip
	return button


func _round_button(icon: String, tip: String) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2.ONE * 54
	button.icon = UiIcons.get_icon(icon, UI.palette.text, 28)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.tooltip_text = tip
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
		var box := StyleBoxFlat.new()
		box.bg_color = UI.palette.surface if state == &"normal" else UI.palette.surface_hover
		box.border_color = UI.palette.highlight if state.contains("pressed") else UI.palette.border if state == &"normal" else UI.palette.accent
		box.set_border_width_all(2)
		box.set_corner_radius_all(8)
		button.add_theme_stylebox_override(state, box)
	return button
