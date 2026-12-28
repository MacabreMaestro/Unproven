class_name LogicBoard
extends Control
## The Logic tab of a processor's page (ProcessorPage): its program as tiles on a grid (LogicGraph).
## The code stays what is kept; every change here writes it again (`changed`) and reads it back, so
## the Code tab always says the same.
##
## The processor's inputs stand on the left, its outputs on the right. Each tile is a command in
## words (Add, Limit, Choose ...): folded, it shows one ring on the left for what goes in and its
## shape on the right for what comes out; with the mouse on it (or chosen) it unfolds into a list of
## its nodes, each a ring to link to or a number of its own. Links are drawn in the colour of the
## kind of value they carry (LogicPorts).
##
## Tools, on the right: New Tile (click the board, type a command: it fills in), Delete (click a tile
## or a link) and Select (click a tile or drag a box round tiles to choose them, Shift to add; drag
## tiles to move them; drag from a tile's right side to a node, or from an empty node to a tile, to
## link them; drag a linked node away to move or drop its link; Shift + drag a tile's right side to
## give all its links to another tile, or drop them; Ctrl + click a tile's right side or a node's ring
## to hold its link and click tiles in turn: _held_click()). Tiles go anywhere on the board in
## steps a little more than a tile is high (LogicGraph.STEP), never over each other. The hotbar holds
## ten commands: drag a tile or a command from the list onto a slot to keep it there, choose a tile
## and press 1 to 0 to give it that command, or press one while the command box of a new tile is
## empty. The right or middle mouse button moves the view, the wheel zooms; Delete removes what is
## chosen. Ctrl+Z and Ctrl+Y (or Ctrl+Shift+Z) undo and redo every change, moves included; Ctrl+C,
## Ctrl+X and Ctrl+V copy, cut and paste tiles (with the links between them, between processors too).
##
## A Loop tile heads a frame: the tiles in the frame are what the loop does each round (a while loop
## in the code). Dragging the heading moves the frame with all it holds; the corner at its bottom
## right makes it larger or smaller; tiles dragged into or out of the frame go into or out of the loop.

signal changed(code: String)       # the code of the tiles after a change (the layout may have changed too)
signal moved                       # only the layout changed

const CELL := 24.0                 # pixels of a grid cell at zoom 1
const ZOOMS := Vector2(0.35, 1.6)
const SLOTS := 10
const TOOLS := ["new", "delete", "select"]
const TOOL_NAMES := {"new": "New Tile", "delete": "Delete", "select": "Select"}
const TOOL_TIPS := {"new": "Click the board for a new tile, then type its command (N).", "delete": "Click a tile or a link to delete it (X).",
	"select": "Click a tile or drag a box to choose tiles, drag them to move them, drag between a tile's right side and a node to link them (S)."}
const KIND_TINTS := {"input": Color(0.13, 0.27, 0.3), "output": Color(0.33, 0.21, 0.1), "memory": Color(0.25, 0.17, 0.33),
	"number": Color(0.14, 0.17, 0.22), "op": Color(0.12, 0.15, 0.2), "blank": Color(0.1, 0.12, 0.16), "loop": Color(0.11, 0.25, 0.18)}
const OWN_TILES := ["output", "memory", "number", "loop"]   # commands that are tiles of their own, not one an op tile can have
const OFF := Color(0.42, 0.45, 0.5)
const MOST_UNDO := 100
## The board reaches this many slots past the tiles furthest right and down (at least SMALLEST),
## so it grows as tiles go further out; the view stops at its edge.
const MARGIN := Vector2i(3 * LogicGraph.LAID.x, 4 * LogicGraph.TILE.y)
const SMALLEST := Vector2i(6 * LogicGraph.LAID.x, 8 * LogicGraph.TILE.y)
const VIEW_PAD := 40.0             # pixels the view may go past the edge of the board

var graph := LogicGraph.new()
var locked := false
var input_kinds := {}              # input name -> LogicPorts.Kind of what is linked to it

var _code := ""
var _problem := ""                 # why there are no tiles ("" if there are)
var _zoom := 1.0
var _offset := Vector2(40, 40)     # pixels: where cell (0, 0) is drawn
var _tool := "select"
var _selected := {}                # tile id -> true
var _hover := 0                    # the tile under the mouse
var _open := 0                     # the tile shown unfolded
var _drag := {}                    # {kind ("move", "wire", "wire_in", "carry", "box", "resize": a loop's frame, "slot": from the typing list), ...}
                                   # a "wire" or "wire_in" with held: true (Ctrl + click) stays after the button comes up (_held_click())
var _pan_from: Variant = null      # where the right or middle button went down to move the view (a Vector2), or null
var _blank := {}                   # a new tile still without a command: {at}
var _editing := {}                 # {kind ("command", "name", "value"), tile, node}
var _auto_names := {}              # names made up for tiles while this page is open
## What Ctrl+C or Ctrl+X took, for any processor's board: {tiles: [{kind, op, name, value, var,
## args, links (an index in tiles, "input:<name>" or -1), at (cells from the first), size}]}.
static var clipboard := {}

var _undo: Array[Dictionary] = []  # {code, layout}
var _redo: Array[Dictionary] = []
var _mouse := Vector2.ZERO
var _note_in := 0.0

var _field := LineEdit.new()
var _choices := ItemList.new()
var _found: Array[Dictionary] = []
var _tool_buttons := {}
var _slots: Array[Button] = []
var _status := Label.new()
var _canvas := Control.new()
var _panel := VBoxContainer.new()   # the chosen tile's settings (_show_panel)


func _ready() -> void:
	clip_contents = true
	_build()


# ------------------------------------------------------------------ making it

func _build() -> void:
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override(&"separation", 8)
	add_child(row)
	# What the chosen tile is and holds, on the left.
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 250
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	row.add_child(scroll)
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.add_theme_constant_override(&"separation", 6)
	scroll.add_child(_panel)
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.clip_contents = true
	_canvas.focus_mode = Control.FOCUS_CLICK
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_board)
	_canvas.gui_input.connect(_board_input)
	_canvas.mouse_exited.connect(func() -> void:
		_hover = 0
		_canvas.queue_redraw())
	row.add_child(_canvas)
	# The tools, from the top.
	var tools := VBoxContainer.new()
	tools.add_theme_constant_override(&"separation", 6)
	tools.custom_minimum_size.x = 132
	row.add_child(tools)
	var group := ButtonGroup.new()
	for tool: String in TOOLS:
		var button := _button(tools, TOOL_NAMES[tool], set_tool.bind(tool), TOOL_TIPS[tool])
		button.toggle_mode = true
		button.button_group = group
		_tool_buttons[tool] = button
	tools.add_child(HSeparator.new())
	_button(tools, "Undo", undo, "Undo a change of the tiles (Ctrl+Z).")
	_button(tools, "Redo", redo, "Redo it (Ctrl+Y).")
	_button(tools, "Tidy Up", tidy_up, "Lay all tiles out again by themselves.")
	_button(tools, "Show All", show_all, "Move and zoom the view to show every tile (Home).")
	# The hotbar along the bottom of the board, and a line for what happened.
	var bottom := VBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.offset_right = -140
	_canvas.add_child(bottom)
	_status.theme_type_variation = &"Caption"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(_status)
	var bar := HBoxContainer.new()
	bar.alignment = BoxContainer.ALIGNMENT_CENTER
	bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_canvas.resized.connect(func() -> void: bar.custom_minimum_size.x = clampf(_canvas.size.x - 160.0, 300.0, 1240.0))
	bar.add_theme_constant_override(&"separation", 4)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(bar)
	for i in SLOTS:
		var slot := Button.new()
		slot.theme_type_variation = &"SmallButton"
		slot.focus_mode = Control.FOCUS_NONE
		slot.custom_minimum_size = Vector2(64, 40)
		slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot.clip_text = true
		slot.add_theme_font_size_override(&"font_size", 14)
		slot.pressed.connect(_use_slot.bind(i))
		slot.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
				_set_slot(i, ""))
		bar.add_child(slot)
		_slots.append(slot)
	_show_slots()
	# The box a command is typed in, and what fits it.
	_field.visible = false
	_field.text_changed.connect(func(_text: String) -> void: _show_choices())
	_field.text_submitted.connect(func(_text: String) -> void: _finish_editing(true))
	_field.gui_input.connect(_field_input)
	_field.focus_exited.connect(func() -> void:
		if not _editing.is_empty() and not _choices.get_global_rect().has_point(get_global_mouse_position()):
			_finish_editing(_editing.kind != "command"))
	_canvas.add_child(_field)
	_choices.visible = false
	_choices.focus_mode = Control.FOCUS_NONE
	_choices.custom_minimum_size = Vector2(300, 0)
	_choices.item_activated.connect(func(_i: int) -> void: _finish_editing(true))
	_choices.item_clicked.connect(func(i: int, _at: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT:
			_choices.select(i)
			_drag = {"kind": "slot", "command": _found[i].id if i < _found.size() else ""})
	_canvas.add_child(_choices)
	set_tool("select")
	_show_panel()


func _button(parent: Container, text: String, action: Callable, tip: String) -> Button:
	var button := Button.new()
	button.text = text
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tip
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func set_tool(tool: String) -> void:
	_tool = tool if not locked or tool == "select" else "select"
	(_tool_buttons[_tool] as Button).button_pressed = true
	for one: String in _tool_buttons:
		(_tool_buttons[one] as Button).disabled = locked and one != "select"
	_canvas.mouse_default_cursor_shape = Control.CURSOR_CROSS if _tool == "new" else Control.CURSOR_ARROW
	if _drag.get("held", false):   # a held link is let go
		_drag = {}
	_canvas.queue_redraw()


# ------------------------------------------------------------------ the program

## Shows code that compiles as tiles, where `layout` (LogicGraph.layout()) says. `problem`: why the
## code can't be shown (an error), then that is shown instead.
func show_code(code: String, names: PackedStringArray, layout: Dictionary, problem := "") -> void:
	_code = code
	_problem = problem
	_blank = {}
	_stop_editing()
	if _problem.is_empty():
		graph = LogicGraph.new()
		if graph.from_code(code, names):
			_mark_auto()
			graph.place(layout)
		else:
			_problem = graph.problem
	if not _problem.is_empty():
		graph = LogicGraph.new()
	_select({})
	_show_all_if_hidden.call_deferred()


## Shows every tile if some are out of the view (after the board has its size).
func _show_all_if_hidden() -> void:
	if _canvas.size.y < 120.0:   # not laid out yet
		if not _canvas.resized.is_connected(_show_all_if_hidden):
			_canvas.resized.connect(_show_all_if_hidden, CONNECT_ONE_SHOT)
		return
	var view := Rect2(Vector2.ZERO, _canvas.size - Vector2(0, 70))
	for tile: Dictionary in graph.tiles.values():
		if not view.encloses(_tile_rect(tile)):
			show_all()
			return


## Where the tiles are, to keep with the processor.
func layout() -> Dictionary:
	return graph.layout()


## The code of the tiles was changed somewhere else and is kept as it is now.
func has_problem() -> bool:
	return not _problem.is_empty()


func _mark_auto() -> void:
	for tile: Dictionary in graph.tiles.values():
		if _auto_names.has(tile.var):
			tile.auto = true


## Makes a change to the tiles, writes the code anew and reads it back.
func _change(change: Callable) -> void:
	if locked or not _problem.is_empty():
		return
	var before := {"code": _code, "layout": graph.layout()}
	var said: Variant = change.call()
	if said is String and not (said as String).is_empty():
		note(said)
		_canvas.queue_redraw()
		return
	var code := graph.to_code()
	var selected := _selected_signatures()   # (after the change, which may choose a new tile, and its naming)
	for tile: Dictionary in graph.tiles.values():
		if tile.auto:
			_auto_names[tile.var] = true
	if code == _code:   # only moved: that is a step too
		if graph.layout() != before.layout:
			_remember(before)
		_canvas.queue_redraw()
		moved.emit()
		return
	_undo.append(before)
	if _undo.size() > MOST_UNDO:
		_undo.pop_front()
	_redo.clear()
	_read_back(code, graph.layout(), selected)
	changed.emit(code)


## A step to undo: how the tiles were before a change that only moved them.
func _remember(before: Dictionary) -> void:
	_undo.append(before)
	if _undo.size() > MOST_UNDO:
		_undo.pop_front()
	_redo.clear()


func _read_back(code: String, kept: Dictionary, selected: Array) -> void:
	_code = code
	var names := graph.input_names
	var fresh := LogicGraph.new()
	if not fresh.from_code(code, names):   # can't be: it was written from tiles
		push_warning("The tiles' code couldn't be read back: %s" % fresh.problem)
		note("Something went wrong: %s" % fresh.problem)
		return
	graph = fresh
	_mark_auto()
	graph.place(kept)
	var chosen := {}
	for id: int in graph.tiles:
		if graph.signature(id) in selected:
			chosen[id] = true
	_select(chosen)


func _selected_signatures() -> Array:
	var out := []
	for id: int in _selected:
		if graph.tiles.has(id):
			out.append(graph.signature(id))
	return out


func undo() -> void:
	_step(_undo, _redo)


func redo() -> void:
	_step(_redo, _undo)


func _step(from: Array[Dictionary], to: Array[Dictionary]) -> void:
	if locked or from.is_empty() or not _problem.is_empty():
		return
	to.append({"code": _code, "layout": graph.layout()})
	var back: Dictionary = from.pop_back()
	_read_back(back.code, back.layout, [])
	changed.emit(back.code)


func tidy_up() -> void:
	if locked or not _problem.is_empty():
		return
	var before := {"code": _code, "layout": graph.layout()}
	graph.lay_out()
	if graph.layout() != before.layout:
		_remember(before)
	_canvas.queue_redraw()
	moved.emit()


func show_all() -> void:
	if graph.tiles.is_empty():
		return
	var low := Vector2(INF, INF)
	var high := -low
	for tile: Dictionary in graph.tiles.values():
		low = low.min(Vector2(tile.at))
		high = high.max(Vector2(tile.at) + Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT))
		if tile.kind == "loop":
			high = high.max(Vector2(tile.at) + Vector2(Vector2i(tile.size) * LogicGraph.STEP - LogicGraph.GAP))
	var room := _canvas.size - Vector2(40, 110)
	_zoom = clampf(minf(room.x / ((high.x - low.x) * CELL), room.y / ((high.y - low.y) * CELL)), ZOOMS.x, 1.0)
	_offset = Vector2(20, 20) - low * CELL * _zoom
	_keep_in_view()
	_canvas.queue_redraw()


## A line under the board for a few seconds.
func note(text: String) -> void:
	_status.text = text
	_note_in = 5.0


func _process(delta: float) -> void:
	if _note_in > 0.0:
		_note_in -= delta
		if _note_in <= 0.0:
			_status.text = ""


# ------------------------------------------------------------------ where things are

func _to_screen(cell: Vector2) -> Vector2:
	return _offset + cell * CELL * _zoom


func _to_cell(at: Vector2) -> Vector2:
	return (at - _offset) / (CELL * _zoom)


func _tile_rect(tile: Dictionary) -> Rect2:
	return Rect2(_to_screen(Vector2(tile.at)), Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * CELL * _zoom)


## A loop's frame on the screen: round the slots it holds, a little less wide for each loop it is in.
func _frame_rect(tile: Dictionary) -> Rect2:
	var cells := Vector2(Vector2i(tile.size) * LogicGraph.STEP - LogicGraph.GAP)
	var pad := Vector2(LogicGraph.GAP) * 0.5 * (0.85 - 0.2 * mini(graph.depth_of(tile.id), 3))
	return Rect2(_to_screen(Vector2(tile.at) - pad), (cells + pad * 2.0) * CELL * _zoom)


## The corner of a loop's frame that is dragged to change its size.
func _corner_at(tile: Dictionary) -> Vector2:
	return _frame_rect(tile).end - Vector2(9, 9) * maxf(_zoom, 0.6)


## The loop whose frame's corner is at a point (the nearest), 0 for none.
func _corner_under(at: Vector2) -> int:
	var best := 0
	var reach := 12.0 * maxf(_zoom, 0.6)
	for tile: Dictionary in graph.tiles.values():
		if tile.kind == "loop" and at.distance_to(_corner_at(tile)) < reach:
			best = tile.id
			reach = at.distance_to(_corner_at(tile))
	return best


## The unfolded list of a tile's nodes, under it.
func _list_rect(tile: Dictionary) -> Rect2:
	var rect := _tile_rect(tile)
	return Rect2(rect.position + Vector2(0, rect.size.y), Vector2(rect.size.x, graph.node_names(tile).size() * CELL * _zoom))


func _row_rect(tile: Dictionary, node: int) -> Rect2:
	var list := _list_rect(tile)
	return Rect2(list.position + Vector2(0, node * CELL * _zoom), Vector2(list.size.x, CELL * _zoom))


func _out_at(tile: Dictionary) -> Vector2:
	var rect := _tile_rect(tile)
	return Vector2(rect.end.x, rect.get_center().y)


## Where a link into node `node` ends: its row while unfolded, else the one ring on the left (on the
## right for a loop: what it takes is in its frame).
func _in_at(tile: Dictionary, node: int) -> Vector2:
	if tile.id == _open:
		var row := _row_rect(tile, node)
		return Vector2(row.position.x, row.get_center().y)
	return _ring_at(tile)


func _ring_at(tile: Dictionary) -> Vector2:
	var rect := _tile_rect(tile)
	return Vector2(rect.end.x if tile.kind == "loop" else rect.position.x, rect.get_center().y)


## The tile at a point on the screen (an unfolded one first), 0 for none.
func _tile_at(at: Vector2) -> int:
	if graph.tiles.has(_open):
		var open: Dictionary = graph.tiles[_open]
		if _tile_rect(open).grow(2).has_point(at) or _list_rect(open).has_point(at):
			return _open
	var ids := graph.tiles.keys()
	for i in range(ids.size() - 1, -1, -1):
		if _tile_rect(graph.tiles[ids[i]]).has_point(at):
			return ids[i]
	return 0


## The node of the unfolded tile at a point, -1 for none.
func _node_at(at: Vector2) -> int:
	if not graph.tiles.has(_open):
		return -1
	var tile: Dictionary = graph.tiles[_open]
	for i in graph.node_names(tile).size():
		if _row_rect(tile, i).has_point(at):
			return i
	return -1


func _kind_out(tile: Dictionary) -> int:
	if tile.kind == "input":
		return int(input_kinds.get(tile.name, LogicPorts.Kind.NUMBER))
	return int(graph.command_of(tile).get("kind", LogicPorts.Kind.NUMBER))


## The slot under a point on the screen.
func _slot_under(at: Vector2) -> Vector2i:
	var cell := _to_cell(at) - Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * 0.5   # the slot whose tile the point is nearest the middle of
	return LogicGraph.slot_of(Vector2i(cell.round())).clamp(Vector2i.ZERO, board_slots() - LogicGraph.TILE)


## How many slots the board has across and down now: MARGIN past the furthest tile (or frame, or the
## new tile being typed), at least SMALLEST, at most LogicGraph.SLOTS.
func board_slots() -> Vector2i:
	var far := Vector2i.ZERO
	for tile: Dictionary in graph.tiles.values():
		var size: Vector2i = tile.size if tile.kind == "loop" else LogicGraph.TILE
		far = far.max(LogicGraph.slot_of(tile.at) + size)
	if not _blank.is_empty():
		far = far.max(LogicGraph.slot_of(_blank.at) + LogicGraph.TILE)
	return (far + MARGIN).max(SMALLEST).min(LogicGraph.SLOTS)


## Keeps the board on the screen: the view goes VIEW_PAD past its edges at most.
func _keep_in_view() -> void:
	var board := Vector2(board_slots() * LogicGraph.STEP) * CELL * _zoom
	for axis in 2:
		var lowest := minf(VIEW_PAD, _canvas.size[axis] - VIEW_PAD - board[axis])
		_offset[axis] = clampf(_offset[axis], lowest, VIEW_PAD)


# ------------------------------------------------------------------ drawing

func _draw_board() -> void:
	_keep_in_view()   # (the board may have become smaller, or the view larger)
	var area := Rect2(Vector2.ZERO, _canvas.size)
	_canvas.draw_rect(area, Color(0.045, 0.055, 0.075))
	if not _problem.is_empty():
		_draw_text(Vector2(_canvas.size.x * 0.5, _canvas.size.y * 0.45), _problem + "\n\nThe Code tab has the program as it is.", 18, UI.palette.text_muted, true, _canvas.size.x - 80)
		return
	_draw_grid(area)
	_open = _shown_open()
	_draw_frames(area)
	# Links under the tiles, then the tiles, the unfolded one last.
	var carried: Array = _drag.get("carried", []) if _drag.get("kind", "") == "carry" else []
	for tile: Dictionary in graph.tiles.values():
		for i in (tile.links as Array).size():
			if tile.links[i] != 0 and graph.tiles.has(tile.links[i]) and not carried.has([tile.id, i]):
				var from: Dictionary = graph.tiles[tile.links[i]]
				_draw_link(_out_at(from), _in_at(tile, i), LogicPorts.KIND_COLORS[_kind_out(from)], tile.id == _open or from.id == _open)
	for tile: Dictionary in graph.tiles.values():
		if tile.id != _open and _tile_rect(tile).grow(40).intersects(area):
			_draw_tile(tile)
	if not _blank.is_empty():
		var rect := Rect2(_to_screen(Vector2(_blank.at)), Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * CELL * _zoom)
		_draw_box(rect, KIND_TINTS.blank, UI.palette.highlight)
	if graph.tiles.has(_open):
		_draw_tile(graph.tiles[_open])
		_draw_list(graph.tiles[_open])
	if _drag.get("kind", "") == "carry":
		for one: Array in _drag.carried:
			if graph.tiles.has(one[0]):
				_draw_link(_mouse, _in_at(graph.tiles[one[0]], one[1]), LogicPorts.KIND_COLORS[_kind_out(graph.tiles[_drag.from])], true)
	if _drag.get("kind", "") == "wire":
		var from: Dictionary = graph.tiles.get(_drag.from, {})
		if not from.is_empty():
			_draw_link(_out_at(from), _mouse, LogicPorts.KIND_COLORS[_kind_out(from)], true)
	if _drag.get("kind", "") == "wire_in":   # from a node, to the tile whose value it is to take
		var into: Dictionary = graph.tiles.get(_drag.into, {})
		var source := _tile_at(_mouse)
		var color := LogicPorts.KIND_COLORS[_kind_out(graph.tiles[source])] if source != 0 and source != _drag.into else Color(1, 1, 1, 0.7)
		if not into.is_empty():
			_draw_link(_mouse, _in_at(into, _drag.node), color, true)
	if _drag.get("kind", "") == "box":
		var box := Rect2(_drag.start, _mouse - _drag.start).abs()
		_canvas.draw_rect(box, Color(UI.palette.accent, 0.12))
		_canvas.draw_rect(box, Color(UI.palette.accent, 0.6), false, 1.5)
	if graph.tiles.size() <= graph.input_names.size() and _blank.is_empty():
		_draw_text(Vector2(_canvas.size.x * 0.5, 30), "Choose New Tile on the right and click the board to add a tile, then type what it should do.", 15, UI.palette.text_muted, true)


## The frames of loops, the outer ones first, each with its corner.
func _draw_frames(area: Rect2) -> void:
	var frames := graph.tiles.values().filter(func(tile: Dictionary) -> bool: return tile.kind == "loop")
	frames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return graph.depth_of(a.id) < graph.depth_of(b.id))
	for tile: Dictionary in frames:
		var rect := _frame_rect(tile)
		if not rect.intersects(area):
			continue
		var chosen := _selected.has(tile.id)
		var style := StyleBoxFlat.new()
		style.bg_color = Color(KIND_TINTS.loop, 0.22)
		style.border_color = Color(UI.palette.highlight, 0.8) if chosen else Color(0.35, 0.7, 0.5, 0.45)
		style.set_border_width_all(maxi(1, int(2 * _zoom)))
		style.set_corner_radius_all(int(10 * _zoom))
		style.anti_aliasing = true
		_canvas.draw_style_box(style, rect)
		if not locked:
			var corner := rect.end - Vector2(3, 3) * _zoom
			var reach := 12.0 * maxf(_zoom, 0.6)
			var near: bool = _corner_under(_mouse) == tile.id or (_drag.get("kind", "") == "resize" and _drag.frame == tile.id)
			_canvas.draw_colored_polygon(PackedVector2Array([corner, corner - Vector2(reach, 0), corner - Vector2(0, reach)]),
				Color(0.45, 0.85, 0.6, 0.9 if near else 0.5))


## Faint dots where a tile's corner can go (when they aren't too close), where a new tile would go,
## and the edge of the board.
func _draw_grid(area: Rect2) -> void:
	var step := Vector2(LogicGraph.STEP) * CELL * _zoom
	var slots := board_slots()
	if step.x > 26.0:
		var first := (_to_cell(Vector2.ZERO) / Vector2(LogicGraph.STEP)).floor().max(Vector2.ZERO)
		var last := (_to_cell(area.end) / Vector2(LogicGraph.STEP)).ceil().min(Vector2(slots))
		var dot := Color(1, 1, 1, 0.07)
		var radius := maxf(1.0, 1.6 * _zoom)
		for y in range(int(first.y), int(last.y) + 1):
			for x in range(int(first.x), int(last.x) + 1):
				_canvas.draw_circle(_to_screen(Vector2(LogicGraph.at_of(Vector2i(x, y)))), radius, dot)
	if _tool == "new" and _canvas.get_rect().has_point(_mouse):
		var rect := Rect2(_to_screen(Vector2(LogicGraph.at_of(_slot_under(_mouse)))), Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * CELL * _zoom)
		_canvas.draw_rect(rect, Color(UI.palette.highlight, 0.12))
	var edge := Rect2(_to_screen(Vector2.ZERO), Vector2(slots * LogicGraph.STEP) * CELL * _zoom)
	_canvas.draw_rect(edge, Color(1, 1, 1, 0.12), false, 2.0)


## The tile unfolded now: the one under the mouse, the one a link is dragged over, or the only one
## chosen.
func _shown_open() -> int:
	if not _editing.is_empty() and _editing.kind == "value":
		return _editing.tile
	if _drag.get("kind", "") in ["move", "box"] or _pan_from != null:
		return 0
	if _hover != 0 and graph.tiles.has(_hover):
		return _hover
	if _selected.size() == 1 and graph.tiles.has(_selected.keys()[0]) and _drag.is_empty():
		return _selected.keys()[0]
	return 0


func _draw_box(rect: Rect2, tint: Color, edge: Color) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.border_color = edge
	style.set_border_width_all(maxi(1, int(2 * _zoom)))
	style.set_corner_radius_all(int(7 * _zoom))
	style.anti_aliasing = true
	_canvas.draw_style_box(style, rect)


func _draw_tile(tile: Dictionary) -> void:
	var rect := _tile_rect(tile)
	var chosen := _selected.has(tile.id)
	var edge := UI.palette.highlight if chosen else Color(1, 1, 1, 0.22 if tile.id == _open else 0.1)
	_draw_box(rect, KIND_TINTS.get(tile.kind, KIND_TINTS.op), edge)
	var title := _title_of(tile)
	var under := _subtitle_of(tile)
	var size := 16.0 * _zoom
	if _zoom > 0.45:
		_draw_text(rect.position + Vector2(12 * _zoom, rect.size.y * (0.42 if not under.is_empty() else 0.62)), title, size, UI.palette.text, false, rect.size.x - 26 * _zoom)
		if not under.is_empty():
			_draw_text(rect.position + Vector2(12 * _zoom, rect.size.y * 0.82), under, size * 0.78, UI.palette.text_muted, false, rect.size.x - 26 * _zoom)
	# What comes out: its shape on the right; what goes in: one ring on the left while folded.
	if not tile.kind in ["output", "loop"]:
		_draw_shape(_out_at(tile), _kind_out(tile), 6.5 * _zoom, LogicPorts.KIND_COLORS[_kind_out(tile)], true)
	if not graph.node_names(tile).is_empty() and tile.id != _open:
		var linked: bool = (tile.links as Array).any(func(from: int) -> bool: return from != 0)
		_draw_shape(_ring_at(tile), LogicPorts.Kind.NUMBER, 8.0 * _zoom, UI.palette.text if linked else OFF, linked)
	if not (tile.notes as Array).is_empty() and _zoom > 0.45:
		_canvas.draw_circle(rect.position + Vector2(rect.size.x - 10 * _zoom, 9 * _zoom), 3.5 * _zoom, UI.palette.accent)


func _draw_list(tile: Dictionary) -> void:
	var names := graph.node_names(tile)
	if names.is_empty():
		return
	var list := _list_rect(tile)
	_draw_box(list.grow_individual(0, 2, 0, 4), Color(0.06, 0.08, 0.11, 0.96), Color(1, 1, 1, 0.12))
	var command := graph.command_of(tile)
	for i in names.size():
		var row := _row_rect(tile, i)
		var kind := LogicWords.node_kind(command, i)
		var from: int = tile.links[i] if i < (tile.links as Array).size() else 0
		var text: String = tile.args[i] if i < (tile.args as Array).size() else ""
		var hovered := row.has_point(_mouse)
		if hovered:
			_canvas.draw_rect(row, Color(1, 1, 1, 0.05))
		_draw_shape(Vector2(row.position.x, row.get_center().y), kind, 7.0 * _zoom, LogicPorts.KIND_COLORS[kind] if from != 0 else OFF, from != 0)
		var size := 14.0 * _zoom
		_draw_text(row.position + Vector2(14 * _zoom, row.size.y * 0.68), names[i], size, UI.palette.text, false, row.size.x * 0.45)
		var value := ""
		if from != 0 and graph.tiles.has(from):
			value = "← " + _title_of(graph.tiles[from])
		elif not text.is_empty():
			value = text
		else:
			value = _empty_text(tile, i)
		_draw_text(Vector2(row.end.x - 8 * _zoom, row.position.y + row.size.y * 0.68), value, size, UI.palette.highlight if not text.is_empty() and from == 0 else UI.palette.text_muted, false, row.size.x * 0.5, HORIZONTAL_ALIGNMENT_RIGHT)


func _empty_text(tile: Dictionary, node: int) -> String:
	var name: String = graph.node_names(tile)[node]
	if name in ["When", "While"]:
		return "always"
	if name == "Stop":
		return "never"
	if name == "Start When":
		return "first run"
	if tile.kind == "memory" and name == "New Value":
		return "unchanged"
	return "0"


func _title_of(tile: Dictionary) -> String:
	match tile.kind:
		"input":
			return tile.name if tile.number == 0 else "Input %d" % tile.number
		"output", "memory":
			return tile.name
		"number":
			return tile.value if not String(tile.value).is_empty() else "0"
		"loop":
			return "Loop"
	return String(graph.command_of(tile).get("title", tile.op))


## The second line of a tile: what it is, its name in the code, the numbers it holds.
func _subtitle_of(tile: Dictionary) -> String:
	match tile.kind:
		"input":
			var n: int = graph.input_names.find(tile.name) + 1 if tile.number == 0 else tile.number
			return ("Input %d" % n if n > 0 else "Input, not linked") if tile.number == 0 else (graph.input_names[n - 1] if n <= graph.input_names.size() else "Input")
		"output":
			return "Output" if tile.in == 0 else "Output, in a loop"
		"memory":
			return "Memory" if tile.in == 0 else "Memory of the loop"
		"number":
			return tile.var
		"loop":
			return "Repeats its frame" if graph.members(tile.id).is_empty() else "%d tiles in its frame" % graph.members(tile.id).size()
	var held := PackedStringArray()
	for i in (tile.args as Array).size():
		if tile.links[i] == 0 and not String(tile.args[i]).is_empty():
			held.append(tile.args[i])
	var out := ", ".join(held)
	if not tile.var.is_empty() and not tile.auto:
		out = tile.var + ("  " + out if not out.is_empty() else "")
	return out


func _draw_text(at: Vector2, text: String, size: float, color: Color, centred := false, width := -1.0, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var font := get_theme_default_font()
	var px := maxi(int(size), 6)
	if centred:
		var lines := text.split("\n")
		for i in lines.size():
			var w := font.get_string_size(lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
			if width > 0.0:
				w = minf(w, width)
			_canvas.draw_string(font, at + Vector2(-w * 0.5, i * px * 1.4), lines[i], HORIZONTAL_ALIGNMENT_LEFT, width, px, color)
		return
	if align == HORIZONTAL_ALIGNMENT_RIGHT:
		var w := minf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x, width)
		_canvas.draw_string(font, at - Vector2(w, 0), text, HORIZONTAL_ALIGNMENT_LEFT, w + 1.0, px, color, TextServer.JUSTIFICATION_NONE)
		return
	_canvas.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, width, px, color, TextServer.JUSTIFICATION_NONE)


## The shape of a kind of value (LogicPorts): round, square, a half-filled ring, a triangle.
func _draw_shape(at: Vector2, kind: int, radius: float, color: Color, filled: bool) -> void:
	match kind:
		LogicPorts.Kind.SWITCH:
			var rect := Rect2(at - Vector2.ONE * radius * 0.85, Vector2.ONE * radius * 1.7)
			_canvas.draw_rect(rect, Color(0.05, 0.06, 0.08))
			_canvas.draw_rect(rect if filled else rect.grow(-radius * 0.3), color, filled, -1.0 if filled else 2.0 * _zoom)
		LogicPorts.Kind.COLOUR:
			var points := PackedVector2Array([at + Vector2(0, -radius), at + Vector2(radius * 0.95, radius * 0.7), at + Vector2(-radius * 0.95, radius * 0.7)])
			_canvas.draw_colored_polygon(points, color if filled else Color(0.05, 0.06, 0.08))
			points.append(points[0])
			_canvas.draw_polyline(points, color, 2.0 * _zoom, true)
		_:
			_canvas.draw_circle(at, radius, Color(0.05, 0.06, 0.08))
			if filled:
				_canvas.draw_circle(at, radius * 0.8, color)
			else:
				_canvas.draw_arc(at, radius * 0.7, 0, TAU, 20, color, 2.0 * _zoom, true)
			if kind == LogicPorts.Kind.FRACTION and not filled:
				_canvas.draw_circle(at, radius * 0.35, color)


func _draw_link(from: Vector2, to: Vector2, color: Color, strong: bool) -> void:
	var points := _curve(from, to)
	_canvas.draw_polyline(points, Color(color, 0.95 if strong else 0.7), (3.5 if strong else 2.5) * maxf(_zoom, 0.5), true)


static func _curve(from: Vector2, to: Vector2) -> PackedVector2Array:
	var reach := maxf(absf(to.x - from.x) * 0.5, 40.0)
	if to.x < from.x:   # back to a memory: a short loop, not a swing across the board
		reach = clampf(absf(to.y - from.y) * 0.5 + 40.0, 40.0, 120.0)
	var points := PackedVector2Array()
	for i in 25:
		var t := i / 24.0
		var a := from.lerp(from + Vector2(reach, 0), t)
		var b := (from + Vector2(reach, 0)).lerp(to - Vector2(reach, 0), t)
		var c := (to - Vector2(reach, 0)).lerp(to, t)
		points.append(a.lerp(b, t).lerp(b.lerp(c, t), t))
	return points


## The link under a point: [tile id, node], or [] for none.
func _link_at(at: Vector2) -> Array:
	for tile: Dictionary in graph.tiles.values():
		for i in (tile.links as Array).size():
			if tile.links[i] != 0 and graph.tiles.has(tile.links[i]):
				var points := _curve(_out_at(graph.tiles[tile.links[i]]), _in_at(tile, i))
				for j in points.size() - 1:
					if Geometry2D.get_closest_point_to_segment(at, points[j], points[j + 1]).distance_to(at) < 6.0:
						return [tile.id, i]
	return []


# ------------------------------------------------------------------ the mouse

func _board_input(event: InputEvent) -> void:
	if not _problem.is_empty():
		return
	if event is InputEventMouseMotion:
		_mouse = event.position
		_moving(event as InputEventMouseMotion)
		return
	if not event is InputEventMouseButton:
		return
	var button := event as InputEventMouseButton
	_mouse = button.position
	if button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and button.pressed:
		var before := _to_cell(_mouse)
		_zoom = clampf(_zoom * (1.12 if button.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.12), ZOOMS.x, ZOOMS.y)
		_offset = _mouse - before * CELL * _zoom
		_keep_in_view()
		_canvas.queue_redraw()
		accept_event()
		return
	if button.button_index in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
		if button.pressed and _tool != "select":   # the right button puts New Tile and Delete away
			set_tool("select")
		_pan_from = _mouse if button.pressed else null   # (whatever the left button is doing goes on)
		_canvas.queue_redraw()
		return
	if button.button_index != MOUSE_BUTTON_LEFT:
		return
	if button.pressed:
		_canvas.grab_focus()
		_press(button)
	else:
		_release()
	_canvas.queue_redraw()


func _moving(motion: InputEventMouseMotion) -> void:
	if _pan_from != null:
		_offset += _mouse - (_pan_from as Vector2)
		_pan_from = _mouse
		_keep_in_view()
		_canvas.queue_redraw()
	match _drag.get("kind", ""):
		"move":   # slot by slot, the way the mouse went
			if not _drag.get("moving", false) and _mouse.distance_to(_drag.start) < 6.0:
				return   # a click, not a drag (yet)
			_drag.moving = true
			var by := _slot_under(_mouse) - _slot_under(_drag.start)
			var low := LogicGraph.SLOTS
			var high := Vector2i.ZERO
			var room: Vector2i = _drag.get("room", board_slots())   # the board as it was when the drag began
			_drag.room = room
			for id: int in _drag.from:   # all of them stay on the board, together
				if graph.tiles.has(id):
					var size: Vector2i = graph.tiles[id].size if graph.tiles[id].kind == "loop" else LogicGraph.TILE
					low = low.min(LogicGraph.slot_of(_drag.from[id]))
					high = high.max(LogicGraph.slot_of(_drag.from[id]) + size)
			by = by.clamp(-low, room - high)
			for id: int in _drag.from:
				if graph.tiles.has(id):
					graph.tiles[id].at = LogicGraph.at_of(LogicGraph.slot_of(_drag.from[id]) + by)
		"resize":
			var reach := _to_cell(_mouse) - Vector2(graph.tiles[_drag.frame].at) + Vector2(LogicGraph.GAP)   # the corner follows the mouse
			var size := Vector2i((reach / Vector2(LogicGraph.STEP)).round()).max(LogicGraph.LEAST_LOOP)
			if size != Vector2i(graph.tiles[_drag.frame].size) and graph.can_resize(_drag.frame, size):
				graph.tiles[_drag.frame].size = size
	var hover := _tile_at(_mouse) if _drag.get("kind", "") in ["", "wire", "wire_in", "carry"] else 0
	if hover != _hover or _drag.has("kind") or motion.relative != Vector2.ZERO:
		_hover = hover
		_canvas.queue_redraw()


func _press(button: InputEventMouseButton) -> void:
	if not _editing.is_empty():
		_finish_editing(_editing.kind != "command")
	if _drag.get("held", false):
		_held_click()
		return
	var id := _tile_or_mark_at(_mouse)
	var node := _node_at(_mouse) if id == _open else -1
	var corner := _corner_under(_mouse) if not locked and _tool == "select" else 0
	if corner != 0 and id == 0:   # a loop's frame made larger or smaller
		_drag = {"kind": "resize", "frame": corner, "size": graph.tiles[corner].size, "layout": graph.layout()}
		return
	if id == 0 and not locked and (_tool == "new" or button.double_click):
		_start_blank(_slot_under(_mouse))   # (a double click on the board is New Tile there)
		set_tool("select")
		return
	if _tool == "delete":
		if id != 0:
			_delete([id])
		else:
			var hit := _link_at(_mouse)
			if not hit.is_empty():
				_change(func() -> void: graph.unlink(hit[0], hit[1]))
		return
	if id == 0:   # the board: drag a box round the tiles to choose; with Shift, add them to those chosen
		if not button.shift_pressed:
			_select({})
		_drag = {"kind": "box", "start": _mouse}
		return
	var tile: Dictionary = graph.tiles[id]
	# From its right side: a link.
	if _on_mark(tile, _mouse) and not locked:
		_drag = {"kind": "wire", "from": id}
		if button.ctrl_pressed:   # with Ctrl: held, to link to one tile after another
			_drag = {"kind": "wire", "from": id, "held": true, "pressed": id}
		elif button.shift_pressed:   # with Shift: all its links, to be given to another tile (or dropped)
			var carried: Array = []
			for other: Dictionary in graph.tiles.values():
				for i in (other.links as Array).size():
					if other.links[i] == id:
						carried.append([other.id, i])
			if not carried.is_empty():
				_drag = {"kind": "carry", "from": id, "carried": carried}
		return
	# A node of the unfolded tile: drag its link away, drag from its ring to a tile to link it, or type its number.
	if node >= 0 and not locked:
		var row := _row_rect(tile, node)
		var on_ring := _mouse.x < row.position.x + 14 * _zoom
		if on_ring and button.ctrl_pressed:   # held, its link kept until another tile is clicked
			_drag = {"kind": "wire_in", "into": id, "node": node, "held": true, "pressed": id}
			return
		if on_ring and node < (tile.links as Array).size() and tile.links[node] != 0:
			var from: int = tile.links[node]
			graph.tiles[id].links[node] = 0
			_drag = {"kind": "wire", "from": from, "was": [id, node]}
			return
		if on_ring:
			_drag = {"kind": "wire_in", "into": id, "node": node}
			return
		if node >= (tile.links as Array).size() or tile.links[node] == 0:
			_start_editing("value", id, node)
			return
	if button.double_click and not locked and tile.kind != "loop":
		_start_editing("name" if tile.kind in ["output", "memory", "number", "input"] else "command", id)
		return
	if button.shift_pressed:
		var chosen := _selected.duplicate()
		if chosen.has(id):
			chosen.erase(id)
		else:
			chosen[id] = true
		_select(chosen)
	elif not _selected.has(id):
		_select({id: true})
	var from := {}
	for one: int in _selected:
		if graph.tiles.has(one):
			from[one] = graph.tiles[one].at
			if graph.tiles[one].kind == "loop":   # a loop: its frame with all it holds
				for inside: int in graph.members(one):
					from[inside] = graph.tiles[inside].at
	_drag = {"kind": "move", "start": _mouse, "from": from} if not locked else {}


func _release() -> void:
	var drag := _drag
	_drag = {}
	if drag.get("held", false):   # still held; dragged to another tile and let go there: linked as a click would
		_drag = drag
		var onto := _tile_at(_mouse)
		if onto != 0 and onto != drag.get("pressed", 0):
			_held_click()
		return
	match drag.get("kind", ""):
		"box":   # (a click on the board, without dragging, chose nothing)
			var box := Rect2(drag.start, _mouse - drag.start).abs()
			var chosen := _selected.duplicate()
			if box.size.length() > 4.0:
				for tile: Dictionary in graph.tiles.values():
					if box.intersects(_tile_rect(tile)):
						chosen[tile.id] = true
			_select(chosen)
		"move":
			var hotbar := _slot_at(_canvas.get_global_transform() * _mouse)   # (where the button was let go)
			if hotbar >= 0:   # onto the hotbar: its command is kept there, the tile goes back
				for id: int in drag.from:
					graph.tiles[id].at = drag.from[id]
				var tile: Dictionary = graph.tiles.get(drag.from.keys()[0], {})
				if not tile.is_empty() and tile.kind in ["op"] + OWN_TILES:
					_set_slot(hotbar, tile.op if tile.kind == "op" else tile.kind)
			elif drag.get("moving", false):
				_land(drag.from)
		"resize":
			if Vector2i(graph.tiles[drag.frame].size) != Vector2i(drag.size):
				_remember({"code": _code, "layout": drag.layout})
				moved.emit()
		"carry":   # an output's links: given to the tile let go on, or dropped
			var onto := _tile_at(_mouse)
			if onto == drag.from:
				return
			var carried: Array = drag.carried
			var from_id: int = drag.from
			_change(func() -> String:
				for one: Array in carried:
					if onto == 0:
						graph.tiles[one[0]].links[one[1]] = 0
					else:
						var said := graph.link(onto, one[0], one[1])
						if not said.is_empty():
							for back: Array in carried:   # all or none
								graph.tiles[back[0]].links[back[1]] = from_id
							return said
				return "")
		"wire_in":   # let go over a tile: the node takes its value
			var source := _tile_at(_mouse)
			if source != 0 and source != drag.into and graph.tiles.has(drag.into):
				var into: int = drag.into
				var node: int = drag.node
				_change(func() -> String: return graph.link(source, into, node))
		"wire":
			if _wire_onto(drag.from):
				return
			if drag.has("was"):   # dragged off: unlinked
				graph.tiles[drag.was[0]].links[drag.was[1]] = drag.from
				var was: Array = drag.was
				_change(func() -> void: graph.unlink(was[0], was[1]))


## Links the output of tile `from` to the tile under the mouse: the node under it while unfolded, else
## its first free node. False if no tile (but `from`) is there.
func _wire_onto(from: int) -> bool:
	var into := _tile_at(_mouse)
	var node := _node_at(_mouse) if into == _open else -1
	if into == 0 or into == from or not graph.tiles.has(from):
		return false
	var tile: Dictionary = graph.tiles[into]
	if node < 0:   # onto a folded tile: its first free node
		var names := graph.node_names(tile)
		for i in names.size():
			if i >= (tile.links as Array).size() or (tile.links[i] == 0 and String(tile.args[i]).is_empty()):
				node = i
				break
		if node < 0 and not names.is_empty():
			node = 0
	if node < 0:
		return false
	_change(func() -> String: return graph.link(from, into, node))
	return true


## A click while a link is held (Ctrl + click on an output or a node). Held from an output: a tile
## clicked takes it (and it stays held, for the next); another output mark holds that one instead.
## Held from a node: a tile clicked gives it its value, in place of what it had; another node's ring
## holds that one instead. A click on the board lets it go (as do Esc and another tool).
func _held_click() -> void:
	var id := _tile_or_mark_at(_mouse)
	_drag.pressed = id
	if id == 0 or locked:
		_drag = {}
		return
	var tile: Dictionary = graph.tiles[id]
	var node := _node_at(_mouse) if id == _open else -1
	var on_ring := node >= 0 and _mouse.x < _row_rect(tile, node).position.x + 14 * _zoom
	if _drag.kind == "wire":
		if _on_mark(tile, _mouse):
			_drag.from = id
		else:
			var from: int = _drag.from
			_keep_held(func() -> void: _wire_onto(from))
	elif on_ring:
		_drag.into = id
		_drag.node = node
	elif id != _drag.into and graph.tiles.has(_drag.into):
		var into: int = _drag.into
		var at: int = _drag.node
		_keep_held(func() -> void: _change(func() -> String: return graph.link(id, into, at)))


## Makes a change (`change`) while a link is held. The tiles are made anew from the code after it, with
## new ids: the held ones are found again where they are on the board.
func _keep_held(change: Callable) -> void:
	var drag := _drag.duplicate()
	var where := {}
	for key: String in ["from", "into", "pressed"]:
		if graph.tiles.has(drag.get(key, 0)):
			where[key] = [graph.tiles[drag[key]].at, graph.tiles[drag[key]].kind]
	change.call()
	for key: String in where:
		drag[key] = 0
		for tile: Dictionary in graph.tiles.values():
			if tile.at == where[key][0] and tile.kind == where[key][1]:
				drag[key] = tile.id
				break
	_drag = drag if graph.tiles.has(drag.get("from", drag.get("into", 0))) else {}


## The tile at a point, or the one whose output mark it is on (half of it is past the tile's edge).
func _tile_or_mark_at(at: Vector2) -> int:
	var id := _tile_at(at)
	if id == 0:
		for tile: Dictionary in graph.tiles.values():
			if _on_mark(tile, at):
				return tile.id
	return id


## On the output mark of `tile` (what it gives, on its right).
func _on_mark(tile: Dictionary, at: Vector2) -> bool:
	return not tile.kind in ["output", "loop"] and at.distance_to(_out_at(tile)) < 14.0 * maxf(_zoom, 0.6)


## Moved tiles land in the slots they were dropped on, in the loop whose frame that is (if any). One
## dropped on another tile swaps places with it; of several, each that can't have its slot takes the
## nearest free one. A loop's frame lands with all it holds, where there is room for it.
func _land(from: Dictionary) -> void:
	var targets := {}
	for id: int in from:
		targets[id] = graph.tiles[id].at
		graph.tiles[id].at = from[id]   # (back where it was, until the move is made)
	var block: bool = from.keys().any(func(id: int) -> bool: return graph.tiles[id].kind == "loop")
	var others := graph.slots_taken(from)
	if block:
		for id: int in targets:
			if not _under(LogicGraph.slot_of(targets[id]), others).is_empty():
				note("There is no room for the loop there.")
				_canvas.queue_redraw()
				return
	elif from.size() == 1:
		var id: int = from.keys()[0]
		var under := _under(LogicGraph.slot_of(targets[id]), others)
		if under.size() > 1:
			note("There is no room for the tile there.")
			_canvas.queue_redraw()
			return
		if under.size() == 1:   # dropped on one tile: the two swap places
			if graph.tiles[under[0]].kind == "loop":
				note("That is the heading of a loop: put the tile inside its frame.")
				_canvas.queue_redraw()
				return
			targets[under[0]] = from[id]
	else:
		var taken := {}
		for slot: Vector2i in others:
			taken[slot] = true
		for id: int in targets:
			var slot := LogicGraph.free_slot(LogicGraph.slot_of(targets[id]), taken)
			targets[id] = LogicGraph.at_of(slot)
			LogicGraph.take_slots(slot, taken)
	_change(func() -> String: return graph.move_tiles(targets, block))


## The tiles (ids) a tile with its top left in `slot` would be over (`taken`: slot -> id).
static func _under(slot: Vector2i, taken: Dictionary) -> Array:
	var out := []
	for y in LogicGraph.TILE.y:
		for x in LogicGraph.TILE.x:
			var id: Variant = taken.get(slot + Vector2i(x, y))
			if id != null and not out.has(id):
				out.append(id)
	return out


## Chooses these tiles (id -> true) and shows the one chosen in the panel.
func _select(chosen: Dictionary) -> void:
	_selected = chosen
	_show_panel()
	_canvas.queue_redraw()


func _delete(ids: Array) -> void:
	var gone := ids.filter(func(id: int) -> bool: return graph.tiles.has(id) and graph.tiles[id].kind != "input")
	if gone.is_empty():
		if not ids.is_empty():
			note("Inputs belong to the processor: they are added and deleted on the Overview.")
		return
	_change(func() -> void:
		for id: int in gone:
			graph.remove(id)
			_selected.erase(id))


## A command dragged from the typing list: the list keeps the mouse, so its release is caught here.
## Let go over a slot, it is kept there; over the list, it is chosen.
func _input(event: InputEvent) -> void:
	if VehicleEditor._lets_go_of_ctrl(event) and _drag.get("held", false):   # a link is held only while Ctrl is
		_drag = {}
		_canvas.queue_redraw()
		return
	if _drag.get("kind", "") != "slot" or not event is InputEventMouseButton:
		return
	var button := event as InputEventMouseButton
	if button.button_index != MOUSE_BUTTON_LEFT or button.pressed:
		return
	var command: String = _drag.command
	_drag = {}
	var slot := _slot_at(button.global_position)
	if slot >= 0 and not command.is_empty():
		_set_slot(slot, command)
		_field.grab_focus()
	elif _choices.visible and _choices.get_global_rect().has_point(button.global_position):
		_finish_editing(true)


# ------------------------------------------------------------------ keys

func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed or not _editing.is_empty():
		return
	var key := event as InputEventKey
	if key.ctrl_pressed:
		if key.keycode == KEY_Z and key.shift_pressed:
			redo()
		elif key.keycode == KEY_Z:
			undo()
		elif key.keycode == KEY_Y:
			redo()
		elif key.keycode == KEY_C:
			copy_tiles()
		elif key.keycode == KEY_X:
			if copy_tiles():
				_delete(_selected.keys())
		elif key.keycode == KEY_V:
			paste_tiles(_mouse if _canvas.get_rect().has_point(_mouse) else _canvas.size * 0.5)
		elif key.keycode == KEY_A:
			for id: int in graph.tiles:
				_selected[id] = true
			_canvas.queue_redraw()
		else:
			return
		get_viewport().set_input_as_handled()
		return
	match key.keycode:
		KEY_DELETE, KEY_BACKSPACE:
			_delete(_selected.keys())
		KEY_N:
			set_tool("new")
		KEY_X:
			set_tool("delete")
		KEY_S:
			set_tool("select")
		KEY_HOME:
			show_all()
		KEY_ESCAPE:
			if _drag.get("held", false):   # a held link is let go first
				_drag = {}
				_canvas.queue_redraw()
			elif _selected.is_empty():
				return
			else:
				_select({})
		_:
			var slot := _slot_of_key(key.keycode)
			if slot < 0:
				return
			_use_slot(slot)
	get_viewport().set_input_as_handled()


static func _slot_of_key(keycode: Key) -> int:
	if keycode >= KEY_1 and keycode <= KEY_9:
		return keycode - KEY_1
	if keycode == KEY_0:
		return 9
	if keycode >= KEY_KP_1 and keycode <= KEY_KP_9:
		return keycode - KEY_KP_1
	if keycode == KEY_KP_0:
		return 9
	return -1


# ------------------------------------------------------------------ the hotbar

func _hotbar() -> Array:
	var kept: Variant = Settings.get_value("editor", "logic_hotbar")
	var out := []
	for i in SLOTS:
		out.append(str(kept[i]) if kept is Array and i < (kept as Array).size() else "")
	return out


func _set_slot(i: int, command: String) -> void:
	var bar := _hotbar()
	bar[i] = command
	Settings.set_value("editor", "logic_hotbar", bar)
	_show_slots()
	if not command.is_empty():
		note("%s is on %d of the hotbar." % [LogicWords.of(command).get("title", command), (i + 1) % 10])


func _show_slots() -> void:
	var bar := _hotbar()
	for i in SLOTS:
		var command := LogicWords.of(bar[i])
		_slots[i].text = "%d  %s" % [(i + 1) % 10, command.get("title", "")]
		_slots[i].tooltip_text = ("%s: %s\nChoose a tile and press %d to give it this command. Right click to empty the slot." % [command.title, command.about, (i + 1) % 10]) \
			if not command.is_empty() else "An empty slot: drag a tile or a command from the list here to keep it."


func _slot_at(at: Vector2) -> int:
	for i in SLOTS:
		if _slots[i].get_global_rect().has_point(at):
			return i
	return -1


## A slot of the hotbar used: its command for the tile being typed or the tile chosen, or a new tile
## with it in the middle of the view.
func _use_slot(i: int) -> void:
	var command: String = _hotbar()[i]
	if command.is_empty() or locked or not _problem.is_empty():
		return
	if not _editing.is_empty() and _editing.kind == "command":
		_field.text = ""
		_choose(command)
		return
	var tiles := _selected.keys().filter(func(id: int) -> bool: return graph.tiles.has(id) and graph.tiles[id].kind == "op")
	if not tiles.is_empty() and command in OWN_TILES:
		note("%s is a tile of its own: use it with New Tile." % LogicWords.of(command).title)
		return
	if not tiles.is_empty():
		_change(func() -> void:
			for id: int in tiles:
				graph.set_command(id, command))
		return
	_blank = {"at": _free_spot(_slot_under(_canvas.size * 0.5))}
	_choose(command)


## The free place nearest to `slot` (cell of its top left), for a new tile: in the part of the
## program that slot is in if there is room there.
func _free_spot(slot: Vector2i) -> Vector2i:
	var taken := graph.slots_taken()
	var free := graph.free_slot_in(graph.scope_at(slot), slot, taken)
	if free.x < 0:
		free = graph.free_slot_in(0, slot, taken)
	return LogicGraph.at_of(free if free.x >= 0 else LogicGraph.free_slot(slot, taken))


# ------------------------------------------------------------------ copying and pasting

## Ctrl+C: the chosen tiles (a loop with all it holds) to the clipboard, with the links between them
## and those to inputs. False if nothing that can be copied is chosen.
func copy_tiles() -> bool:
	var ids: Array = []
	for id: int in _selected:
		if graph.tiles.has(id) and graph.tiles[id].kind != "input" and not ids.has(id):
			ids.append(id)
			if graph.tiles[id].kind == "loop":
				for inside: int in graph.members(id):
					if not ids.has(inside):
						ids.append(inside)
	if ids.is_empty():
		note("Choose tiles to copy first. Inputs belong to the processor and aren't copied.")
		return false
	ids.sort_custom(func(a: int, b: int) -> bool: return graph.depth_of(a) < graph.depth_of(b) if graph.tiles[a].kind == "loop" and graph.tiles[b].kind == "loop" else a < b)
	var low := Vector2i(LogicGraph.MOST)
	for id: int in ids:
		low = low.min(Vector2i(graph.tiles[id].at))
	var list: Array = []
	for id: int in ids:
		var tile: Dictionary = graph.tiles[id]
		var links: Array = []
		for from: int in tile.links:
			if ids.has(from):
				links.append(ids.find(from))
			elif from != 0 and graph.tiles.has(from) and graph.tiles[from].kind == "input":
				links.append("input:" + str(graph.tiles[from].name))
			else:
				links.append(-1)
		list.append({"kind": tile.kind, "op": tile.op, "name": tile.name, "value": tile.value, "var": tile.var, "auto": tile.auto,
			"args": (tile.args as Array).duplicate(), "links": links, "at": Vector2i(tile.at) - low, "size": tile.size})
	clipboard = {"tiles": list}
	note("Copied %d tile%s." % [list.size(), "" if list.size() == 1 else "s"])
	return true


## Ctrl+V: the clipboard's tiles with their top left at the free place nearest `point` (pixels on the
## board), chosen; names that are taken get a number. One step to undo.
func paste_tiles(point: Vector2) -> void:
	var list: Array = clipboard.get("tiles", [])
	if list.is_empty() or locked or not _problem.is_empty():
		if list.is_empty():
			note("Nothing is copied yet: choose tiles and press Ctrl+C.")
		return
	var base := _slot_under(point)
	var taken := graph.slots_taken()
	var start := _paste_slot(list, base, taken)
	if start.x < 0:
		note("There is no room for the tiles near there.")
		return
	_change(func() -> String:
		var made: Array[int] = []
		var inputs := {}
		for tile: Dictionary in graph.tiles.values():
			if tile.kind == "input":
				inputs[tile.name] = tile.id
		for one: Dictionary in list:
			var id := graph.add_tile(one.kind, one.op, LogicGraph.at_of(start) + Vector2i(one.at))
			var tile: Dictionary = graph.tiles[id]
			tile.args = (one.args as Array).duplicate()
			tile.links = []
			for i in tile.args.size():
				tile.links.append(0)
			tile.size = one.size
			match str(one.kind):
				"output":
					tile.name = _free_output(one.name)
				"memory":
					tile.name = _free_var(one.name)
				"number":
					tile.value = one.value
			if not str(one.var).is_empty() and not bool(one.auto):
				tile.var = _free_var(one.var)
			made.append(id)
		for i in list.size():   # the links, once every tile is there
			var links: Array = list[i].links
			for node in links.size():
				var from: Variant = links[node]
				var source := made[from] if from is int and int(from) >= 0 else int(inputs.get(str(from).trim_prefix("input:"), 0)) if from is String else 0
				if source != 0:
					graph.tiles[made[i]].links[node] = source
		var said := graph.move_tiles({})   # each in the part of the program it landed in, its links allowed there
		if not said.is_empty():
			for id in made:
				graph.remove(id)
			return said
		_selected = {}
		for id in made:
			_selected[id] = true
		return "")


## The slot nearest `base` where all the copied tiles (and their loops' frames) fit; (-1, -1) if none.
func _paste_slot(list: Array, base: Vector2i, taken: Dictionary) -> Vector2i:
	var far := Vector2i.ZERO
	for one: Dictionary in list:
		var size: Vector2i = one.size if one.kind == "loop" else LogicGraph.TILE
		far = far.max(LogicGraph.slot_of(Vector2i(one.at)) + size)
	for reach in 40:
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				if maxi(absi(dx), absi(dy)) != reach:
					continue
				var at := base + Vector2i(dx, dy)
				if at.x < 0 or at.y < 0 or at.x + far.x > LogicGraph.SLOTS.x or at.y + far.y > LogicGraph.SLOTS.y:
					continue
				var fits := true
				var area := Rect2i(at, far)
				for slot: Vector2i in taken:   # nothing already there under the copied block
					if area.has_point(slot):
						fits = false
						break
				if fits:
					for tile: Dictionary in graph.tiles.values():   # nor half in a loop's frame
						if tile.kind == "loop" and graph.frame_rect(tile).intersects(area) and not graph.frame_rect(tile).encloses(area):
							fits = false
							break
				if fits:
					return at
	return Vector2i(-1, -1)


# ------------------------------------------------------------------ the panel of the chosen tile

## Shows the chosen tile on the left: what it does, its number or name, and each node, linked to
## another tile or holding a number of its own. With none (or several) chosen, how to begin.
func _show_panel() -> void:
	for old in _panel.get_children():
		_panel.remove_child(old)
		old.queue_free()
	var ids := _selected.keys().filter(func(id: int) -> bool: return graph.tiles.has(id))
	if ids.size() != 1:
		_panel_text("Heading", "Tiles" if ids.is_empty() else "%d tiles chosen" % ids.size())
		_panel_text("Caption", "Click a tile to set it up here. Double click the board (or use New Tile) for a new one, then type what it should do.\n\nDrag from the right side of a tile onto another, or from an empty node onto a tile, to link them; Shift and drag from the right side to move all its links. Hold Ctrl and click the right side of a tile, or a node, to hold its link, and click one tile after another while Ctrl is held; let go of Ctrl, click the board or press Esc to let go of it. Drag on the board to choose tiles in a box; hold the right mouse button to move around.\n\nCtrl+C, Ctrl+X and Ctrl+V copy, cut and paste tiles; Ctrl+Z undoes any change." if ids.is_empty()
			else "Delete removes them; drag one to move them all.")
		return
	var tile: Dictionary = graph.tiles[ids[0]]
	var id: int = tile.id
	var command := graph.command_of(tile)
	_panel_text("Heading", _title_of(tile))
	var about := String(command.get("about", ""))
	_panel_text("Caption", about.left(1).to_upper() + about.substr(1))
	match tile.kind:
		"number":
			_panel_field("Number", tile.value, "0", func(text: String) -> void: _rename(graph.tiles[id], text if not text.is_empty() else "0"))
			_panel_field("Name in the code", tile.var, "", func(text: String) -> void: _rename_var(id, text))
		"output":
			_panel_field("Name of the output", tile.name, "", func(text: String) -> void: _rename(graph.tiles[id], text))
		"memory":
			_panel_field("Name in the code", tile.name, "", func(text: String) -> void: _rename(graph.tiles[id], text))
		"input":
			_panel_text("Caption", _subtitle_of(tile))
			_panel_field("Name in the code (if it has one)", tile.var, "", func(text: String) -> void: _rename(graph.tiles[id], text))
		"loop":
			_panel_text("Caption", "The tiles in its frame are done each round. Drag the heading to move the frame with all it holds, and its bottom right corner to make it larger or smaller.")
		"op":
			if not locked:
				_panel_button("Change Command", func() -> void: _start_editing("command", id))
			_panel_field("Name in the code (if it has one)", tile.var if not tile.auto else "", tile.var if tile.auto else "", func(text: String) -> void: _rename_var(id, text))
	var names := graph.node_names(tile)
	for i in names.size():
		var from: int = tile.links[i] if i < (tile.links as Array).size() else 0
		if from != 0 and graph.tiles.has(from):
			var line := HBoxContainer.new()
			var label := Label.new()
			label.theme_type_variation = &"Caption"
			label.text = "%s:  %s" % [names[i], _title_of(graph.tiles[from])]
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			label.clip_text = true
			line.add_child(label)
			_panel.add_child(line)
			if not locked:
				_button(line, "Unlink", func() -> void: _change(func() -> void: graph.unlink(id, i)), "Take the link away; the node holds a number again.")
		else:
			var held: String = tile.args[i] if i < (tile.args as Array).size() else ""
			_panel_field(names[i], held, _empty_text(tile, i), func(text: String) -> void: _set_node(id, i, text))


func _panel_text(variation: StringName, text: String) -> void:
	if text.is_empty():
		return
	var label := Label.new()
	label.theme_type_variation = variation
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = text
	_panel.add_child(label)


func _panel_button(text: String, action: Callable) -> void:
	_button(_panel, text, action, "")


## A caption and a box: `apply` gets what was typed when Enter is pressed or the box is left.
func _panel_field(caption: String, text: String, placeholder: String, apply: Callable) -> void:
	_panel_text("Caption", caption)
	var field := LineEdit.new()
	field.text = text
	field.placeholder_text = placeholder
	field.editable = not locked
	field.select_all_on_focus = true
	var take := func() -> void:
		if is_instance_valid(field) and field.text.strip_edges() != text:
			apply.call(field.text.strip_edges())
	field.text_submitted.connect(func(_t: String) -> void: take.call())
	field.focus_exited.connect(take)
	_panel.add_child(field)


## A number (or pi, true, false) in a node; empty is 0.
func _set_node(id: int, node: int, text: String) -> void:
	if not text.is_empty() and not LogicWords.is_number(text):
		note("A node holds a number, like 2, -0.5 or pi.")
		_show_panel()
		return
	_change(func() -> void: graph.set_arg(id, node, text))


## The name a tile's value has in the code ("" for none: the code works it out where it is used).
func _rename_var(id: int, text: String) -> void:
	var tile: Dictionary = graph.tiles.get(id, {})
	if tile.is_empty() or text == tile.var:
		return
	var name := _free_var(text) if not text.is_empty() else ""
	if tile.kind == "number" and name.is_empty():
		name = _free_var("number")   # a number on its own needs a name to be in the code
	_change(func() -> void:
		graph.tiles[id].var = name
		graph.tiles[id].auto = false)


# ------------------------------------------------------------------ typing

## A new tile in the slot (or the free one nearest it), its command still to be typed.
func _start_blank(slot: Vector2i) -> void:
	_blank = {"at": _free_spot(slot)}
	_select({})
	_start_editing("command", 0)


## Opens the box over a tile: "command" (what it does), "name" (an output's, memory's or input's
## name in the code, a number's value), "value" (the number in a node).
func _start_editing(kind: String, id: int, node := -1) -> void:
	_editing = {"kind": kind, "tile": id, "node": node}
	var rect: Rect2
	if id == 0:
		rect = Rect2(_to_screen(Vector2(_blank.at)), Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * CELL * _zoom)
	elif kind == "value":
		rect = _row_rect(graph.tiles[id], node)
		rect = Rect2(rect.position + Vector2(rect.size.x * 0.45, 0), Vector2(rect.size.x * 0.55, rect.size.y))
	else:
		rect = _tile_rect(graph.tiles[id])
	_field.position = rect.position
	_field.size = Vector2(maxf(rect.size.x, 200), maxf(rect.size.y, 34))
	_field.text = ""
	var tile: Dictionary = graph.tiles.get(id, {})
	match kind:
		"command":
			_field.placeholder_text = "Type a command (or press 1 to 0)"
			if not tile.is_empty():
				_field.text = _title_of(tile)
		"name":
			_field.placeholder_text = "Its value" if tile.get("kind") == "number" else "Its name"
			_field.text = tile.value if tile.get("kind") == "number" else (tile.var if tile.get("kind") == "input" else tile.name)
		"value":
			_field.placeholder_text = "A number"
			_field.text = tile.args[node] if node < (tile.args as Array).size() else ""
	_field.visible = true
	_field.grab_focus()
	_field.select_all()
	_show_choices()
	_canvas.queue_redraw()


func _show_choices() -> void:
	_choices.clear()
	_found = []
	if _editing.is_empty() or _editing.kind != "command":
		_choices.visible = false
		return
	var typed := _field.text.strip_edges()
	var word := typed.get_slice(" ", 0)
	if LogicWords.is_number(typed) and _editing.tile == 0:
		_found.append(LogicWords.of("number"))
	for command in LogicWords.search(word if word.to_lower() in OWN_TILES else typed):
		if _editing.tile != 0 and command.id in OWN_TILES:
			continue
		_found.append(command)
	for command in _found:
		var shown: String = command.title
		if command.id != String(command.title).to_lower() and not command.id in OWN_TILES + ["same", "input_at"]:
			shown += "    " + command.id
		_choices.add_item(shown)
		_choices.set_item_tooltip(_choices.item_count - 1, command.about)
	_choices.visible = not _found.is_empty()
	if _choices.visible:
		_choices.select(0)
		_choices.position = _field.position + Vector2(0, _field.size.y + 2)
		_choices.size = Vector2(maxf(_field.size.x, 300), minf(_found.size(), 8) * 30 + 8)


func _field_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed:
		return
	var key := event as InputEventKey
	if key.keycode == KEY_ESCAPE:
		_finish_editing(false)
		accept_event()
	elif _editing.get("kind", "") == "command" and key.keycode in [KEY_DOWN, KEY_UP] and _choices.item_count > 0:
		var at := (_choices.get_selected_items()[0] if not _choices.get_selected_items().is_empty() else 0) + (1 if key.keycode == KEY_DOWN else -1)
		_choices.select(clampi(at, 0, _choices.item_count - 1))
		_choices.ensure_current_is_visible()
		accept_event()
	elif _editing.get("kind", "") == "command" and _field.text.is_empty() and _slot_of_key(key.keycode) >= 0:
		var command: String = _hotbar()[_slot_of_key(key.keycode)]
		if not command.is_empty():
			_choose(command)
		accept_event()


func _finish_editing(take: bool) -> void:
	if _editing.is_empty():
		return
	var editing := _editing
	var text := _field.text.strip_edges()
	if take and editing.kind == "command":
		var picked := _choices.get_selected_items()
		if picked.is_empty() or picked[0] >= _found.size():
			note("No command is called \"%s\"." % text if not text.is_empty() else "")
			_stop_editing()
			return
		_choose(_found[picked[0]].id)
		return
	_stop_editing()
	if not take:
		return
	var tile: Dictionary = graph.tiles.get(editing.tile, {})
	if tile.is_empty():
		return
	match editing.kind:
		"value":
			if not text.is_empty() and not LogicWords.is_number(text):
				note("A node holds a number, like 2, -0.5 or pi.")
				return
			_change(func() -> void: graph.set_arg(editing.tile, editing.node, text))
		"name":
			_rename(tile, text)


func _stop_editing() -> void:
	_editing = {}
	_field.visible = false
	_choices.visible = false
	if not _blank.is_empty() and _blank.get("keep", false) == false:
		_blank = {}
	_canvas.queue_redraw()


## The command chosen for the tile being typed (or a new one from the hotbar).
func _choose(command: String) -> void:
	var editing := _editing
	var typed := _field.text.strip_edges()
	var rest := typed.substr(typed.find(" ") + 1).strip_edges() if typed.contains(" ") else ""
	var at: Vector2i = _blank.get("at", Vector2i.ZERO)
	var existing: int = editing.get("tile", 0)
	_stop_editing()
	_blank = {}
	if existing != 0:
		if graph.tiles.has(existing) and graph.tiles[existing].kind == "op" and not command in OWN_TILES:
			_change(func() -> void: graph.set_command(existing, command))
		return
	_change(func() -> String:
		var id := 0
		match command:
			"output":
				id = graph.add_tile("output", "", at)
				graph.tiles[id].name = _free_output(rest if not rest.is_empty() else "Output")
			"memory":
				id = graph.add_tile("memory", "", at)
				graph.tiles[id].name = _free_var(rest if not rest.is_empty() else "memory")
			"number":
				id = graph.add_tile("number", "", at)
				graph.tiles[id].value = typed if LogicWords.is_number(typed) else (rest if LogicWords.is_number(rest) else "0")
				graph.tiles[id].var = _free_var("number")
			"loop":   # room for its frame; it does nothing until its While is linked
				var slot := graph.free_rect(graph.scope_at(LogicGraph.slot_of(at)), LogicGraph.slot_of(at), LogicGraph.LOOP_SIZE)
				if slot.x < 0:
					return "There is no room for a loop there."
				id = graph.add_tile("loop", "", LogicGraph.at_of(slot))
				graph.set_arg(id, 0, "0")
			_:
				id = graph.add_tile("op", command, at)
				if command == "same":
					graph.tiles[id].var = _free_var("value")
		_selected = {id: true}
		return "")


## A name for a new output that no other has.
func _free_output(wanted: String) -> String:
	var name := LogicKeys.clean_name(wanted)
	if name.is_empty():
		name = "Output"
	var taken := {}
	for tile: Dictionary in graph.tiles.values():
		if tile.kind == "output":
			taken[tile.name] = true
	var out := name
	var n := 2
	while taken.has(out):
		out = "%s %d" % [name, n]
		n += 1
	return out


## A name in the code (letters, digits, _) that nothing else has.
func _free_var(wanted: String) -> String:
	var name := ""
	for c in wanted.strip_edges().to_lower().replace(" ", "_"):
		if LogicCode._is_letter(c) or (LogicCode._is_digit(c) and not name.is_empty()):
			name += c
	if name.is_empty() or name in LogicCode.WORDS or not LogicWords.of(name).is_empty():
		name = "value_" + name if not name.is_empty() else "value"
	var taken := {}
	for tile: Dictionary in graph.tiles.values():
		taken[tile.var] = true
		if tile.kind == "memory":
			taken[tile.name] = true
	var out := name
	var n := 2
	while taken.has(out):
		out = "%s_%d" % [name, n]
		n += 1
	return out


func _rename(tile: Dictionary, text: String) -> void:
	var id: int = tile.id
	match tile.kind:
		"number":
			if not LogicWords.is_number(text):
				note("A number, like 2, -0.5 or pi.")
				return
			_change(func() -> void: graph.tiles[id].value = text)
		"output":
			if text.is_empty() or text == tile.name:
				return
			var name := _free_output(text)
			_change(func() -> void: graph.tiles[id].name = name)
		"memory":
			if text.is_empty() or text == tile.name:
				return
			var name := _free_var(text)
			_change(func() -> void: graph.tiles[id].name = name)
		"input":   # its name in the code: what it is called where it is used
			var name := _free_var(text) if not text.is_empty() else ""
			_change(func() -> void:
				graph.tiles[id].var = name
				graph.tiles[id].auto = false)
