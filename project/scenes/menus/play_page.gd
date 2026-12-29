class_name PlayPage
extends UiPage
## Where a world starts (main menu → New World, or New World on the Load page): three cards.
##   Quick Start  a world in one click (not available yet: shown, but disabled)
##   New World    sets up a world of one's own (New World page)
##   Join         a world that friends or others host (Join page)
## Each card has room for a picture above its name; the pictures come later.

const CARD_SIZE := Vector2(420, 460)
const PICTURE_HEIGHT := 240.0

var _cards: Array[Button] = []


func _ready() -> void:
	super()
	var column: VBoxContainer = %Column
	var title := Label.new()
	title.theme_type_variation = &"Heading"
	title.text = "New World"
	column.add_child(title)
	var lead := Label.new()
	lead.theme_type_variation = &"Tagline"
	lead.text = "Start a world of your own, or join one that others host."
	column.add_child(lead)
	var middle := CenterContainer.new()
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(middle)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 36)
	middle.add_child(row)
	var quick := _add_card(row, "Quick Start", "A world in a single click, with recommended settings.", Callable())
	quick.disabled = true
	quick.tooltip_text = "Not available yet: Quick Start arrives in a later update."
	(quick.get_meta(&"note") as Label).text = "Coming in a later update"
	_add_card(row, "New World", "Choose the kind of world, its era, size and difficulty, and shape its map.", Game.open_new_world)
	_add_card(row, "Join", "Play in a world hosted by a friend, or on a public or dedicated server.", Game.open_join)
	var back := UiButton.new()
	back.text = "Back"
	back.alignment = HORIZONTAL_ALIGNMENT_LEFT
	back.custom_minimum_size = Vector2(280, 0)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.activated.connect(go_back)
	column.add_child(back)


## The cards, left to right (tests).
func cards() -> Array[Button]:
	return _cards


func _add_card(parent: Control, title: String, about: String, action: Callable) -> Button:
	var card := Button.new()
	card.name = title.replace(" ", "")
	card.custom_minimum_size = CARD_SIZE
	card.focus_mode = Control.FOCUS_ALL
	if action.is_valid():
		card.pressed.connect(action)
	parent.add_child(card)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	card.add_child(margin)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override(&"separation", 12)
	margin.add_child(box)
	var picture := Panel.new()   # its picture comes in a later update
	picture.custom_minimum_size = Vector2(0, PICTURE_HEIGHT)
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = UI.palette.background.darkened(0.25)
	style.set_corner_radius_all(4)
	picture.add_theme_stylebox_override(&"panel", style)
	box.add_child(picture)
	var name_label := Label.new()
	name_label.theme_type_variation = &"Heading"
	name_label.add_theme_font_size_override(&"font_size", UI.palette.font(30))
	name_label.text = title
	box.add_child(name_label)
	var text := Label.new()
	text.theme_type_variation = &"Body"
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.text = about
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(text)
	var note := Label.new()
	note.theme_type_variation = &"Caption"
	box.add_child(note)
	card.set_meta(&"note", note)
	for node: Control in [name_label, text, note]:
		node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cards.append(card)
	return card
