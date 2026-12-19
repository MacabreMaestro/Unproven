class_name EditorToolPanel
extends PanelContainer
## What can be set for the tool in use, beside the bar of tools: colours, where the vehicle stands,
## the mirror. The editor reads the variables here.

signal changed
signal centre_wanted

const SCOPES: Array = [["face", "One face"], ["part", "Whole part"], ["outside", "All outer faces"], ["same", "Everything in that color"], ["all", "Everything"]]
const SWATCHES: Array[int] = [0xFFFFFF, 0xC4C8CE, 0x7C828C, 0x3A3F48, 0x15181D, 0x7A2E22, 0xC23B2E, 0xE67E30, 0xF0C23C, 0x8FBF4A,
	0x3F7D44, 0x2B5C57, 0x55A5C8, 0x2F5FA8, 0x27365F, 0x6B4C9A, 0xC77BA6, 0x8A6242, 0xC9A877, 0x5A6440]

var color := 0xC23B2E
var scope := "face"
var mirror: Array[bool] = [false, false, false]
var mirror_at := Vector3i.ZERO     # in half cells

var _title := Label.new()
var _paint := VBoxContainer.new()
var _mirror := VBoxContainer.new()
var _move := VBoxContainer.new()
var _picker := ColorPickerButton.new()
var _swatches: Array[Button] = []
var _scopes: Array[Button] = []
var _axes: Array[CheckBox] = []
var _where := Label.new()


func _init() -> void:
	theme_type_variation = &"TextBlock"
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(290, 0)
	column.add_theme_constant_override(&"separation", 10)
	add_child(column)
	_title.text = ""
	column.add_child(_title)
	for page: VBoxContainer in [_paint, _mirror, _move]:
		page.add_theme_constant_override(&"separation", 8)
		column.add_child(page)
	_build_paint()
	_build_mirror()
	_build_move()


func show_for(painting: bool, moving: bool) -> void:
	_paint.visible = painting
	_move.visible = moving
	_mirror.visible = not painting and not moving and has_mirror()
	visible = painting or moving or has_mirror()
	_title.text = "Color" if painting else "Move the vehicle" if moving else "Mirror"


func has_mirror() -> bool:
	return mirror.has(true)


func set_color(to: int) -> void:
	color = to
	_picker.color = Color.hex((to << 8) | 0xFF)
	for i in _swatches.size():
		_swatches[i].button_pressed = SWATCHES[i] == to


func say_where(shift: Vector3i) -> void:
	var metres := Vector3(shift) * VehicleDesign.GRID
	_where.text = "Sideways %+.1f m\nUp %+.1f m\nAway from the workbench %+.1f m" % [metres.x, metres.y, -metres.z]


func _build_paint() -> void:
	var grid := GridContainer.new()
	grid.columns = 5
	_paint.add_child(grid)
	for value in SWATCHES:
		var swatch := Button.new()
		swatch.toggle_mode = true
		swatch.focus_mode = Control.FOCUS_NONE
		swatch.custom_minimum_size = Vector2(52, 36)
		for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed"]:
			var box := StyleBoxFlat.new()
			box.bg_color = Color.hex((value << 8) | 0xFF)
			box.set_corner_radius_all(4)
			box.set_border_width_all(0 if state == &"normal" else 3)
			box.border_color = UI.palette.highlight if state.contains("pressed") else UI.palette.accent
			swatch.add_theme_stylebox_override(state, box)
		swatch.pressed.connect(set_color.bind(value))
		grid.add_child(swatch)
		_swatches.append(swatch)
	_picker.text = "Other color"
	_picker.focus_mode = Control.FOCUS_NONE
	_picker.edit_alpha = false
	_picker.custom_minimum_size.y = 40
	_picker.color_changed.connect(func(c: Color) -> void:
		color = c.to_rgba32() >> 8
		for i in _swatches.size():
			_swatches[i].button_pressed = SWATCHES[i] == color)
	_paint.add_child(_picker)
	var group := ButtonGroup.new()
	for entry: Array in SCOPES:
		var choice := CheckBox.new()
		choice.text = entry[1]
		choice.button_group = group
		choice.focus_mode = Control.FOCUS_NONE
		choice.button_pressed = entry[0] == scope
		choice.add_theme_font_size_override(&"font_size", 18)
		choice.pressed.connect(func() -> void: scope = entry[0])
		_paint.add_child(choice)
		_scopes.append(choice)
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "Ctrl + click takes the color of a face."
	_paint.add_child(hint)
	set_color(color)


func _build_mirror() -> void:
	for axis in 3:
		var row := HBoxContainer.new()
		_mirror.add_child(row)
		var check := CheckBox.new()
		check.text = ["Left and right", "Up and down", "Front and back"][axis]
		check.focus_mode = Control.FOCUS_NONE
		check.add_theme_font_size_override(&"font_size", 18)
		check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		check.toggled.connect(func(on: bool) -> void:
			mirror[axis] = on
			changed.emit())
		row.add_child(check)
		_axes.append(check)
		for step: int in [-1, 1]:
			var nudge := Button.new()
			nudge.theme_type_variation = &"SmallButton"
			nudge.focus_mode = Control.FOCUS_NONE
			nudge.text = "−" if step < 0 else "+"
			nudge.tooltip_text = "Move this mirror by half a block"
			nudge.pressed.connect(func() -> void:
				mirror_at[axis] += step
				changed.emit())
			row.add_child(nudge)


func set_mirror(to: Array[bool]) -> void:
	mirror = to.duplicate()
	for axis in 3:
		_axes[axis].set_pressed_no_signal(mirror[axis])


func _build_move() -> void:
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.text = "Drag an arrow. This is where the vehicle appears in the world."
	_move.add_child(hint)
	_where.theme_type_variation = &"Body"
	_move.add_child(_where)
	var back := Button.new()
	back.theme_type_variation = &"SmallButton"
	back.focus_mode = Control.FOCUS_NONE
	back.text = "Back to the middle"
	back.pressed.connect(func() -> void: centre_wanted.emit())
	_move.add_child(back)
