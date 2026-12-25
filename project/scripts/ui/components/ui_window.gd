class_name UiWindow
extends PanelContainer
## A small window over the game that can be moved by its title bar: a title, a close button, and
## sections of rows (toggles, choices, sliders, buttons) under headings. Nothing behind it is
## blocked; Esc or the close button closes it.
##
##   var window := UiWindow.open(hud, "Chat Settings")
##   var general := window.add_section("General")
##   window.add_toggle(general, "Always Show Chat", on, func(v: bool) -> void: ...)
##
## A row says what it does under its name (`detail`). Open windows keep the mouse free
## (UiWindow.any_open()); the caller gives the player back the mouse once `closed` comes.

signal closed

const WIDTH := 420.0               # pixels
const MARGIN := 12.0               # pixels kept from the edges of the screen

static var _open: Array[UiWindow] = []

var _title := Label.new()
var _rows := VBoxContainer.new()
var _bar := PanelContainer.new()
var _dragging := false
var _grabbed_at := Vector2.ZERO


## A window titled `title` over `parent`, in the middle of the screen. One of a title is open once:
## that one comes to the front instead.
static func open(parent: Node, title: String) -> UiWindow:
	for window in _open:
		if is_instance_valid(window) and window._title.text == title:
			window.move_to_front()
			return window
	var window := UiWindow.new()
	window._build(title)
	parent.add_child(window)
	window._centre.call_deferred()
	return window


static func any_open() -> bool:
	return _open.any(func(window: UiWindow) -> bool: return is_instance_valid(window) and window.is_inside_tree())


func _build(title: String) -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	top_level = true
	custom_minimum_size = Vector2(WIDTH, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.08, 0.94)
	style.set_corner_radius_all(10)
	style.set_border_width_all(1)
	style.border_color = Color(1, 1, 1, 0.12)
	style.content_margin_bottom = 12
	add_theme_stylebox_override(&"panel", style)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	add_child(column)
	# The title bar: dragged to move the window.
	var bar_style := StyleBoxFlat.new()
	bar_style.bg_color = Color(1, 1, 1, 0.06)
	bar_style.corner_radius_top_left = 10
	bar_style.corner_radius_top_right = 10
	bar_style.content_margin_left = 14
	bar_style.content_margin_right = 6
	bar_style.content_margin_top = 4
	bar_style.content_margin_bottom = 4
	_bar.add_theme_stylebox_override(&"panel", bar_style)
	_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_bar.mouse_default_cursor_shape = Control.CURSOR_MOVE
	_bar.gui_input.connect(_on_bar_input)
	column.add_child(_bar)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.add_child(top)
	_title.text = title
	_title.theme_type_variation = &"Heading"
	_title.add_theme_font_size_override(&"font_size", 18)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(_title)
	var close_button := Button.new()
	close_button.text = "✕"
	close_button.flat = true
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.tooltip_text = "Close (Esc)"
	close_button.pressed.connect(close)
	top.add_child(close_button)
	var margin := MarginContainer.new()
	for side: StringName in [&"margin_left", &"margin_right"]:
		margin.add_theme_constant_override(side, 14)
	column.add_child(margin)
	_rows.add_theme_constant_override(&"separation", 10)
	margin.add_child(_rows)


func _enter_tree() -> void:
	if not _open.has(self):
		_open.append(self)


func _exit_tree() -> void:
	_open.erase(self)


func close() -> void:
	if is_queued_for_deletion():
		return
	_open.erase(self)
	queue_free()
	closed.emit()


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.keycode == KEY_ESCAPE and _open.back() == self:
		get_viewport().set_input_as_handled()
		close()


func _centre() -> void:
	reset_size()
	global_position = ((get_viewport_rect().size - size) * 0.5).round()


func _on_bar_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button and button.button_index == MOUSE_BUTTON_LEFT:
		_dragging = button.pressed
		_grabbed_at = global_position - button.global_position
		move_to_front()
	elif event is InputEventMouseMotion and _dragging:
		var screen := get_viewport_rect().size
		var wanted := (event as InputEventMouseMotion).global_position + _grabbed_at
		global_position = wanted.clamp(Vector2(MARGIN, MARGIN), (screen - size - Vector2(MARGIN, MARGIN)).max(Vector2(MARGIN, MARGIN))).round()


# ------------------------------------------------------------------ what is in it

## A heading and the rows under it; rows are added to what this returns.
func add_section(title: String) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override(&"separation", 6)
	var heading := Label.new()
	heading.text = title
	heading.theme_type_variation = &"Caption"
	heading.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.55))
	section.add_child(heading)
	_rows.add_child(section)
	return section


## A row: the name and under it what it does, `control` on the right.
func _add_row(section: VBoxContainer, title: String, detail: String, control: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override(&"separation", 0)
	var name_label := Label.new()
	name_label.text = title
	name_label.theme_type_variation = &"Body"
	words.add_child(name_label)
	if not detail.is_empty():
		var detail_label := Label.new()
		detail_label.text = detail
		detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail_label.custom_minimum_size = Vector2(WIDTH - 170.0, 0)
		detail_label.add_theme_font_size_override(&"font_size", 13)
		detail_label.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.6))
		words.add_child(detail_label)
	row.add_child(words)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	control.focus_mode = Control.FOCUS_NONE
	row.add_child(control)
	section.add_child(row)


## A switch, `changed` called with the new value.
func add_toggle(section: VBoxContainer, title: String, on: bool, changed: Callable, detail := "") -> CheckButton:
	var check := CheckButton.new()
	check.button_pressed = on
	check.toggled.connect(func(now: bool) -> void: changed.call(now))
	_add_row(section, title, detail, check)
	return check


## One of `labels`, `changed` called with the index chosen.
func add_choice(section: VBoxContainer, title: String, labels: PackedStringArray, index: int, changed: Callable, detail := "") -> OptionButton:
	var option := OptionButton.new()
	for label in labels:
		option.add_item(label)
	option.select(clampi(index, 0, labels.size() - 1))
	option.item_selected.connect(func(chosen: int) -> void: changed.call(chosen))
	_add_row(section, title, detail, option)
	return option


## A value from `low` to `high` in steps of `step`, shown by `format`; `changed` gets it.
func add_slider(section: VBoxContainer, title: String, value: float, low: float, high: float, step: float, format: Callable, changed: Callable, detail := "") -> HSlider:
	var box := HBoxContainer.new()
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(110, 0)
	slider.focus_mode = Control.FOCUS_NONE
	var readout := Label.new()
	readout.custom_minimum_size = Vector2(44, 0)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	readout.text = format.call(value)
	slider.value_changed.connect(func(now: float) -> void:
		readout.text = format.call(now)
		changed.call(now))
	box.add_child(slider)
	box.add_child(readout)
	_add_row(section, title, detail, box)
	return slider


## A button that runs `pressed`.
func add_button(section: VBoxContainer, title: String, text: String, pressed: Callable, detail := "") -> Button:
	var button := Button.new()
	button.text = text
	button.theme_type_variation = &"SmallButton"
	button.pressed.connect(func() -> void: pressed.call())
	_add_row(section, title, detail, button)
	return button
