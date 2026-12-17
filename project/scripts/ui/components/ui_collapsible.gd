class_name UiCollapsible
extends VBoxContainer
## A titled section that folds away: add its contents to `body`.

signal toggled(open: bool)

var header: Button
var body: VBoxContainer


static func create(title: String, open := false) -> UiCollapsible:
	var section := UiCollapsible.new()
	section.header.text = title
	section.set_open(open)
	return section


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 8)
	header = Button.new()
	header.toggle_mode = true
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.theme_type_variation = &"SmallButton"
	header.mouse_filter = Control.MOUSE_FILTER_PASS   # let the wheel reach a ScrollContainer
	header.toggled.connect(_show_open)
	add_child(header)
	body = VBoxContainer.new()
	body.add_theme_constant_override(&"separation", 8)
	body.visible = false
	add_child(body)


func is_open() -> bool:
	return header.button_pressed


func set_open(open: bool) -> void:
	header.set_pressed_no_signal(open)
	_show_open(open)


func _show_open(open: bool) -> void:
	body.visible = open
	header.icon = UiIcons.get_icon("chevron_down" if open else "chevron_right", UI.palette.text, 22)
	toggled.emit(open)
