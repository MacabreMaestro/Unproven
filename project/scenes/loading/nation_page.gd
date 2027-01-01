class_name NationPage
extends UiPage
## Asks who to play for the first time a player enters a world, created or joined, while the world
## loads behind it (Game.load_with_loading_screen):
##
##   Main     the main nations of this world, and Neutral Nation
##   Neutral  the largest of the neutral nations
##   Start    where to begin. Only the vehicle editor for now; naval bases, airfields and trenches
##            come later. Left out for someone who has been in this world before.
##
## A click on a card selects it and tells more about it on the right. Continue goes on, Back and
## Esc go back; Back on the first page leaves the world, and asks first.

signal chosen(nation: int)
signal left

enum Leaf { MAIN, NEUTRAL, START }

const COLUMNS := 5
const CARD_WIDTH := 228.0
const CARD_HEIGHT := 372.0
const SMALL_CARD_HEIGHT := 318.0
const MOST_NEUTRAL := 10     # offered, the largest ones
const PANEL_WIDTH := 464.0
const NEUTRAL := -1          # the card that leads to the neutral nations

var _book: Array[Dictionary] = []
var _neutral: Array[Dictionary] = []
var _all_neutral := 0
var _with_start := true
var _leaf := Leaf.MAIN
var _selected := {}          # leaf -> id of the card
var _busy := false

var _title: Label
var _lead: Label
var _grid: GridContainer
var _cards := {}             # id -> Button
var _flag: NationFlag
var _about_title: Label
var _about_status: Label
var _about_facts: GridContainer
var _about_text: Label
var _scroll: ScrollContainer
var _back: UiButton
var _continue: UiButton
var _status: Label


## `book`: NationBook.make(). `with_start`: whether to ask where to begin.
func _init(book: Array[Dictionary], with_start: bool) -> void:
	overlay = true
	_with_start = with_start
	for entry in book:
		if int(entry.great) >= 0:
			_book.append(entry)
			if entry.suggested:
				_selected[Leaf.MAIN] = int(entry.id)
		else:
			_neutral.append(entry)
	# The usual order, whatever their numbers in this world are.
	_book.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.great < b.great)
	_all_neutral = _neutral.size()
	_neutral.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.land > b.land if a.land != b.land else a.id < b.id)
	_neutral = _neutral.slice(0, MOST_NEUTRAL)


func _ready() -> void:
	super()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)   # it is not in a scene file that says so
	mouse_filter = Control.MOUSE_FILTER_STOP
	var background := ColorRect.new()
	background.color = UI.palette.background
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var edges := {"left": 96, "top": 56, "right": 96, "bottom": 48}
	for side: String in edges:
		margin.add_theme_constant_override("margin_" + side, edges[side])
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 18)
	margin.add_child(column)
	_title = _label(column, &"Heading")
	_lead = _label(column, &"Body")
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", 32)
	column.add_child(body)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	body.add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = COLUMNS
	_grid.add_theme_constant_override(&"h_separation", 16)
	_grid.add_theme_constant_override(&"v_separation", 16)
	_scroll.add_child(_grid)
	_build_about(body)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override(&"separation", 24)
	column.add_child(bottom)
	_back = UiButton.new()
	_back.text = "Back"
	_back.confirm_text = "Leave this world?"
	_back.custom_minimum_size = Vector2(320, 0)
	_back.activated.connect(_step_back)
	bottom.add_child(_back)
	_status = _label(bottom, &"Body")
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_continue = UiButton.new()
	_continue.custom_minimum_size = Vector2(320, 0)
	_continue.activated.connect(_step_on)
	bottom.add_child(_continue)
	_open(Leaf.MAIN)


# ------------------------------------------------------------------ public (also used by tests)

func leaf() -> Leaf:
	return _leaf


## Ids of the cards on show, in order.
func card_ids() -> Array:
	return _cards.keys()


func select(id: int) -> void:
	if _cards.has(id) and not (_cards[id] as Button).disabled and not _busy:
		_selected[_leaf] = id
		_refresh()


func press_continue() -> void:
	_continue.trigger()


func press_back() -> void:
	_back.trigger()


## Esc.
func go_back() -> void:
	press_back()


## What it says about the world that loads behind it.
func set_progress(text: String) -> void:
	if not _busy:
		_status.text = text


## Nothing more can be chosen; `text` says what goes on.
func set_busy(text: String) -> void:
	_busy = true
	_status.text = text
	_back.disabled = true
	_continue.disabled = true
	for card: Button in _cards.values():
		card.disabled = true


# ------------------------------------------------------------------ leaves

func _step_on() -> void:
	if _busy or not _selected.has(_leaf):
		return
	if _leaf == Leaf.MAIN and _selected[_leaf] == NEUTRAL:
		_open(Leaf.NEUTRAL)
	elif _leaf != Leaf.START and _with_start:
		_open(Leaf.START)
	else:
		chosen.emit(_nation())


func _step_back() -> void:
	if _busy:
		return
	match _leaf:
		Leaf.MAIN: left.emit()
		Leaf.NEUTRAL: _open(Leaf.MAIN)
		Leaf.START: _open(Leaf.NEUTRAL if _selected[Leaf.MAIN] == NEUTRAL else Leaf.MAIN)


func _nation() -> int:
	return _selected[Leaf.NEUTRAL] if _selected[Leaf.MAIN] == NEUTRAL else _selected[Leaf.MAIN]


func _entry(id: int) -> Dictionary:
	for entry: Dictionary in _book + _neutral:
		if int(entry.id) == id:
			return entry
	return {}


func _open(to: Leaf) -> void:
	_leaf = to
	for card in _grid.get_children():
		_grid.remove_child(card)
		card.queue_free()
	_cards.clear()
	_scroll.scroll_vertical = 0
	_back.cancel_confirmation()
	_back.requires_confirmation = to == Leaf.MAIN
	match to:
		Leaf.MAIN:
			_title.text = "Choose Your Nation"
			_lead.text = "Select a nation to read about it. The world loads in the meantime."
			for entry in _book:
				_add_nation(entry, CARD_HEIGHT)
			var card := _add_card(NEUTRAL, "Neutral Nation", "One of the smaller nations of this world", "" if _all_neutral > 0 else "None in this world", CARD_HEIGHT)
			card.disabled = _all_neutral == 0
			card.modulate.a = 1.0 if _all_neutral > 0 else 0.5
		Leaf.NEUTRAL:
			_title.text = "Choose a Neutral Nation"
			_lead.text = "Smaller nations that belong to no side." if _all_neutral <= MOST_NEUTRAL \
				else "The %d largest of this world's %d neutral nations. They belong to no side." % [_neutral.size(), _all_neutral]
			for entry in _neutral:
				_add_nation(entry, SMALL_CARD_HEIGHT)
		Leaf.START:
			_title.text = "Choose Where to Start"
			_lead.text = "You play for the %s. Naval bases, airfields and trenches become places to start in later updates." % _entry(_nation()).title
			_add_card(0, "Vehicle Editor", "Next to a vehicle editor, ready to build", "", CARD_HEIGHT)
			_selected[Leaf.START] = 0
	_refresh()


func _refresh() -> void:
	var id: Variant = _selected.get(_leaf)
	for card: int in _cards:
		(_cards[card] as Button).set_pressed_no_signal(card == id)
	var last: bool = _leaf == Leaf.START or (not _with_start and id != NEUTRAL)
	_continue.text = "Join World" if last else "Continue"
	_continue.disabled = id == null or _busy
	_tell(id)


## The panel on the right.
func _tell(id: Variant) -> void:
	for child in _about_facts.get_children():
		_about_facts.remove_child(child)
		child.queue_free()
	_flag.visible = false
	_about_status.text = ""
	if id == null:
		_about_title.text = "No Nation Selected"
		_about_text.text = "Select a card to read more about it."
	elif _leaf == Leaf.START:
		_about_title.text = "Vehicle Editor"
		_about_text.text = "You begin on foot in front of a vehicle editor, on open ground in a mild climate. Build a vehicle in it, or load one that you have saved."
	elif id == NEUTRAL:
		_about_title.text = "Neutral Nation"
		_about_text.text = "Every world has its own neutral nations, with their own flags and histories, made from the land they live on.\n\nThey belong to neither side of a war and are smaller than the main nations, with fewer towns and less industry.\n\nSelect Continue to see the ones in this world."
	else:
		var entry := _entry(id)
		_flag.visible = true
		_flag.flag = entry.flag
		_about_title.text = entry.title
		_about_status.text = entry.status + ("  ·  Suggested for this difficulty" if entry.suggested else "")
		for fact: Array in entry.facts:
			var what := _label(_about_facts, &"Body")
			what.text = fact[0]
			var value := _label(_about_facts, &"Body")
			value.text = fact[1]
			value.add_theme_color_override(&"font_color", UI.palette.text)
			value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			value.custom_minimum_size.x = 200.0
			value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_about_text.text = entry.text


# ------------------------------------------------------------------ parts

func _label(parent: Control, variation: StringName) -> Label:
	var label := Label.new()
	label.theme_type_variation = variation
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _build_about(parent: Control) -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TextBlock"
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0)
	parent.add_child(panel)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 12)
	scroll.add_child(box)
	_flag = NationFlag.new()
	_flag.custom_minimum_size = Vector2(0, 170)
	box.add_child(_flag)
	_about_title = _label(box, &"Heading")
	_about_title.add_theme_font_size_override(&"font_size", UI.palette.font(30))
	_about_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about_title.custom_minimum_size.x = 200.0
	_about_status = _label(box, &"Body")
	_about_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about_status.custom_minimum_size.x = 200.0
	_about_status.add_theme_color_override(&"font_color", UI.palette.highlight)
	_about_facts = GridContainer.new()
	_about_facts.columns = 2
	_about_facts.add_theme_constant_override(&"h_separation", 20)
	_about_facts.add_theme_constant_override(&"v_separation", 2)
	box.add_child(_about_facts)
	_about_text = _label(box, &"Body")
	_about_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about_text.custom_minimum_size.x = 200.0


func _add_nation(entry: Dictionary, height: float) -> void:
	var note: String = "Suggested" if entry.suggested else "At war" if str(entry.status) != "Neutral" else "Neutral" if int(entry.great) >= 0 else ""
	if entry.suggested and str(entry.status) != "Neutral":
		note = "Suggested  ·  At war"
	var card := _add_card(int(entry.id), str(entry.name), str(entry.short), note, height)
	(card.get_meta(&"flag") as NationFlag).flag = entry.flag


## A tile with room for a flag, a name, a line about it and a note.
func _add_card(id: int, title: String, about: String, note: String, height: float) -> Button:
	var card := Button.new()
	card.custom_minimum_size = Vector2(CARD_WIDTH, height)
	card.toggle_mode = true
	card.focus_mode = Control.FOCUS_ALL
	card.pressed.connect(func() -> void: select(id))
	_grid.add_child(card)
	_cards[id] = card
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	card.add_child(margin)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override(&"separation", 8)
	margin.add_child(box)
	var flag := NationFlag.new()
	flag.custom_minimum_size = Vector2(0, (CARD_WIDTH - 32.0) / 1.5)
	box.add_child(flag)
	card.set_meta(&"flag", flag)
	var name_label := _label(box, &"Heading")
	name_label.add_theme_font_size_override(&"font_size", UI.palette.font(26))
	name_label.text = title
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var text := _label(box, &"Body")
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.text = about
	text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var foot := _label(box, &"Caption")
	foot.text = note
	return card
