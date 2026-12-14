class_name UiTextBlock
extends PanelContainer
## A styled block of text: optional heading + wrapped body, accent rule on the left.
## Use for About text, tooltips-with-room, placeholder pages, help panels.

@export var heading := ""
@export_multiline var body := ""

var _heading_label: Label
var _body_label: Label


func _ready() -> void:
	theme_type_variation = &"TextBlock"
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	add_child(column)

	_heading_label = Label.new()
	_heading_label.theme_type_variation = &"Heading"
	_heading_label.add_theme_font_size_override(&"font_size", UI.palette.font(30))
	column.add_child(_heading_label)

	_body_label = Label.new()
	_body_label.theme_type_variation = &"Body"
	_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_body_label)
	_refresh()


func set_text(new_heading: String, new_body: String) -> void:
	heading = new_heading
	body = new_body
	if is_node_ready():
		_refresh()


func _refresh() -> void:
	_heading_label.text = heading
	_heading_label.visible = not heading.is_empty()
	_body_label.text = body
	_body_label.visible = not body.is_empty()
