class_name EditorLogicView
extends Control
## The logic tool's picture over the vehicle (VehicleEditor). Every part that takes or gives a value
## has a name plate where it is, with a ring on the left for its inputs and a mark on the right for its
## outputs (grey for what it doesn't have). Each kind of value (LogicPorts) has its colour and shape:
## an input is a ring (round, square, half full, a triangle), an output the smaller shape alone. Links
## are curves in the colour of what they carry; a linked input is filled with it, and a link between
## kinds that don't go together has a small sign at its input.
##
## Moving the mouse near a plate (or dragging a link there) unfolds it: it grows into one panel, its name
## at the top and the list of its inputs and outputs under it, the same for every part, and comes to the
## front, where it stays while the mouse is on it; a processor's has as many inputs as are linked, one free at the
## end for the next link, and the outputs its code names. A click on the name keeps it open until a
## click somewhere else. Links go to the rings of the list while it is open; on a closed plate, to its
## first input (a processor's next free one).
##
## Drag from an output to an input, or from an empty input to an output, to link them (or, if they
## are linked, to take that link away); drag a linked
## input away to move or drop its link; Shift + drag an output to move all its links to another output
## (or drop them). Ctrl + click a ring to hold its link (hold()), to link it to one ring after another; Ctrl held when
## a dragged link is let go of holds it too. Everything is drawn flat on the screen, smaller further away;
## the plate under the mouse comes to the front.

const RING := 13.0                 # pixels up close: the outer radius of a ring ...
const HOLE := 6.0                  # ... and of its empty middle
const LINK := 11.0                 # the width of a link up close
const HEIGHT := 34.0               # of a plate
const ROW := 30.0                  # of a line in an open list
const COLUMN := 150.0              # width of a column of an open list
const PAD := 10.0
const NEAR := 44.0                 # a plate opens when the mouse comes this near ...
const NEARER := 12.0               # ... and gives way to another that is nearer by this
const OPENING := 7.0               # how fast a list opens (whole ways a second)
const OFF := Color(0.42, 0.45, 0.5)
const SIGN := Color(1.0, 0.93, 0.8)   # of a link between kinds that don't go together
const BACK := Color(0.07, 0.09, 0.12, 0.9)

var design: VehicleDesign
var to_screen: Callable            # metres in the vehicle's frame -> [pixels, seen, scale]
var hovered := {}                  # the ring under the mouse: {kind ("in", "out"), key, plate, type (LogicPorts.Kind), …}, or {}

var _parts: Array[Dictionary] = [] # {cell, id, key, at (metres)}
var _shown := {}                   # plate key -> its layout this frame (_lay_out())
var _order: Array[String] = []     # plate keys, drawn in this order (the last on top)
var _open := {}                    # plate key -> 0 (closed) .. 1 (open)
var _pinned := ""                  # the plate kept open by a click on its name
var _focus := ""                   # the plate under the mouse
var _from := ""                    # the output a link is being dragged from
var _to := ""                      # ... or the input a link is being dragged from, to an output
var _carried: Array[String] = []   # the inputs whose links are being moved to another output (from _from)
var _held := false                 # _from or _to stays after the button comes up (hold())
var _pressed := ""                 # the ring the button last went down on while it is held
var _mouse := Vector2.ZERO
var _ticks := 0
var _plate_style := StyleBoxFlat.new()
var _tip_style := StyleBoxFlat.new()


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_plate_style.bg_color = BACK
	_plate_style.anti_aliasing = true
	_tip_style.bg_color = Color(0.05, 0.06, 0.08, 0.92)
	_tip_style.set_corner_radius_all(8)


## Finds the parts with rings again (the vehicle changed).
func refresh() -> void:
	_parts.clear()
	if design == null or design.build.get_count() == 0:
		return
	for part: Dictionary in design.build.get_parts_in(design.build.get_low(), design.build.get_high()):
		var cell: Vector3i = part.key
		var id := PartCatalog.id_of(part.shape)
		if LogicPorts.has_ports(id):
			var size := Vector3(VehicleDesign.box_of(part))
			_parts.append({"cell": cell, "id": id, "key": VehicleDesign.key_of(cell), "at": (Vector3(part.at) + size * 0.5) * VehicleDesign.GRID})


func count() -> int:
	return _parts.size()


# ------------------------------------------------------------------ where everything is

## Every frame while it is shown.
func step(mouse: Vector2) -> void:
	var now := Time.get_ticks_msec()
	var delta := clampf((now - _ticks) / 1000.0, 0.0, 0.1) if _ticks > 0 else 0.0
	_ticks = now
	_mouse = mouse
	_shown.clear()
	if design == null:
		return
	var font := get_theme_default_font()
	var linked_out := {}
	for input: String in design.links:
		linked_out[design.links[input]] = true
	for part in _parts:
		var seen: Array = to_screen.call(part.at)
		if seen[1]:
			_shown[part.key] = _lay_out(part, seen[0], float(seen[2]), font, linked_out)
	_order.assign(_shown.keys())
	_order.sort_custom(func(a: String, b: String) -> bool: return float(_shown[a].scale) < float(_shown[b].scale))   # the far ones first
	# The plate under the mouse comes to the front, and stays there while the mouse is on it.
	if not _shown.has(_focus) or not _covers(_focus, mouse):
		_focus = _find_focus(mouse)
	if not _pinned.is_empty() and design.id_at(LogicKeys.cell(_pinned)).is_empty():
		_pinned = ""
	for key in [_pinned, _focus]:
		if _shown.has(key):
			_order.erase(key)
			_order.append(key)
	for key: String in _shown:
		var wanted := 1.0 if key == _pinned or key == _focus else 0.0
		_open[key] = move_toward(float(_open.get(key, 0.0)), wanted, delta * OPENING)
		_place_rings(_shown[key], float(_open[key]))
	hovered = _ring_at(mouse)
	queue_redraw()


## The plate the mouse means: the topmost it is on, else the nearest of those it is near.
func _find_focus(mouse: Vector2) -> String:
	for i in range(_order.size() - 1, -1, -1):
		if _covers(_order[i], mouse):
			return _order[i]
	var best := ""
	var nearest := NEAR
	for key in _order:
		var box := _box_of(_shown[key])
		var away := mouse.distance_to(mouse.clamp(box.position, box.end)) - (NEARER if key == _focus else 0.0)
		if away < nearest:
			nearest = away
			best = key
	return best


## What a plate takes up now: its name's pill, growing into the whole panel as it opens.
static func _box_of(shown: Dictionary) -> Rect2:
	var open := smoothstep(0.0, 1.0, float(shown.open))
	var plate: Rect2 = shown.plate
	var panel: Rect2 = shown.panel
	return Rect2(plate.position.lerp(panel.position, open), plate.size.lerp(panel.size, open))


## A plate's size and its rings (where they are: _place_rings()).
func _lay_out(part: Dictionary, centre: Vector2, s: float, font: Font, linked_out: Dictionary) -> Dictionary:
	var id: StringName = part.id
	var title := design.name_of(part.cell).trim_suffix(" 1x1")
	var size := maxi(10, roundi(16 * s))
	var width := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + (RING * 2 + PAD) * 2 * s
	var plate := Rect2(centre - Vector2(width, HEIGHT * s) * 0.5, Vector2(width, HEIGHT * s))
	var ins: Array[Dictionary] = []
	var outs: Array[Dictionary] = []
	var number := LogicPorts.Kind.NUMBER
	if LogicKeys.is_processor(id):
		var names := design.input_names(part.cell)
		var own := design.own_inputs(part.cell)
		for i in names.size():
			var tip := "Input %d, from %s: input(\"%s\") or input(%d) in its code." % [i + 1, names[i], names[i], i + 1]
			if not own.is_empty():
				tip = "Input %d, %s%s: input(\"%s\") or input(%d) in its code. Its inputs are set on its page." % [
					i + 1, names[i], (" (%s)" % own[i][1]) if not str(own[i][1]).is_empty() else "", names[i], i + 1]
			ins.append(_ring_of("in", LogicKeys.input(part.cell, i + 1), names[i], number, tip, linked_out))
		if own.is_empty() and names.size() < LogicKeys.input_room(id):   # (one pin each: a larger processor has room for more)
			ins.append(_ring_of("in", LogicKeys.input(part.cell, names.size() + 1), "New input", number,
				"Drag an output here to give the processor another input.", linked_out))
		for name in design.outputs_of(part.cell):
			outs.append(_ring_of("out", LogicKeys.output(part.cell, name), name, number,
				"As its code sets it with output(\"%s\", …)." % name, linked_out))
	else:
		for port in LogicPorts.of(id, design.setting_of(part.cell)):
			(ins if port.way == "in" else outs).append(_ring_of(port.way, part.key + port.key, port.name, port.kind, port.tip, linked_out))
	var rows := maxi(maxi(ins.size(), outs.size()), 1)
	var row := minf(ROW * s, maxf(16.0, (self.size.y * 0.68 - PAD * s) / rows))   # (closer together in a long list, to stay on the screen)
	# Open, one panel: the name where it was, the list under it; moved up where there is no room below.
	var across := maxf(COLUMN * 2 * s, plate.size.x)
	var panel := Rect2(Vector2(centre.x - across * 0.5, plate.position.y), Vector2(across, plate.size.y + rows * row + PAD * s))
	panel.position.y = maxf(8.0, minf(panel.position.y, self.size.y - 120.0 - panel.size.y))   # (above the hotbar)
	if plate.end.y > self.size.y - 120.0:   # (its name is down there itself: the mouse must stay on it)
		panel.position.y = maxf(8.0, plate.end.y - panel.size.y)
	var list := Rect2(panel.position + Vector2(0.0, plate.size.y), panel.size - Vector2(0.0, plate.size.y))
	return {"key": part.key, "id": id, "cell": part.cell, "title": title, "font_size": size, "scale": s, "plate": plate, "panel": panel, "list": list, "row": row,
		"ins": ins, "outs": outs, "processor": LogicKeys.is_processor(id), "open": float(_open.get(part.key, 0.0)),
		"in_at": plate.position + Vector2(RING * s + 3, plate.size.y * 0.5), "out_at": plate.end - Vector2(RING * s + 3, plate.size.y * 0.5)}


## A ring of a plate's list: {kind ("in", "out"), key, name, type (LogicPorts.Kind), linked, tip, and for a
## linked input: from (the type it is given), unusual}.
func _ring_of(way: String, key: String, name: String, type: LogicPorts.Kind, tip: String, linked_out: Dictionary) -> Dictionary:
	var ring := {"kind": way, "key": key, "name": name, "type": type, "tip": "%s %s: %s" % [LogicPorts.KIND_NAMES[type], "input" if way == "in" else "output", tip]}
	if way == "out":
		ring.linked = linked_out.has(key)
		return ring
	ring.linked = design.links.has(key)
	if ring.linked:
		ring.from = design.kind_of(design.links[key], "out")
		ring.unusual = LogicPorts.unusual(ring.from, type)
		if ring.unusual:
			ring.tip += "\nIt is given %s, which it doesn't expect: it takes %s." % [LogicPorts.KIND_TEXTS[ring.from], LogicPorts.KIND_TEXTS[type]]
	return ring


## Where each ring is with the list `open` (0..1): on the plate's ring when closed, on its line when open.
func _place_rings(shown: Dictionary, open: float) -> void:
	var s: float = shown.scale
	var list: Rect2 = shown.list
	var height: float = shown.row
	for i in (shown.ins as Array).size():
		var row := list.position + Vector2(RING * s + 6 * s, PAD * 0.5 * s + height * (i + 0.5))
		shown.ins[i].at = (shown.in_at as Vector2).lerp(row, open)
	for i in (shown.outs as Array).size():
		var row := Vector2(list.end.x - RING * s - 6 * s, list.position.y + PAD * 0.5 * s + height * (i + 0.5))
		shown.outs[i].at = (shown.out_at as Vector2).lerp(row, open)
	shown.open = open


func _covers(key: String, point: Vector2) -> bool:
	var shown: Dictionary = _shown[key]
	return _box_of(shown).grow(RING * float(shown.scale) * 0.5).has_point(point)


## The ring under a point, the plates on top first: {kind, key, plate, name, tip, …} or {}.
func _ring_at(point: Vector2) -> Dictionary:
	for i in range(_order.size() - 1, -1, -1):
		var shown: Dictionary = _shown[_order[i]]
		var reach := maxf(RING * float(shown.scale) + 4.0, 12.0)
		if float(shown.open) > 0.5:   # the nearest (rows of a long list are close together)
			var best := {}
			var nearest := minf(reach, float(shown.row) * 0.5 + 6.0)
			for ring: Dictionary in (shown.ins as Array) + (shown.outs as Array):
				if (ring.at as Vector2).distance_to(point) < nearest:
					nearest = (ring.at as Vector2).distance_to(point)
					best = ring
			if not best.is_empty():
				return best.merged({"plate": shown.key})
		else:   # the plate's own rings: its first output, and its first input (a processor's next free one)
			var ins: Array = shown.ins
			var outs: Array = shown.outs
			if not ins.is_empty() and (shown.in_at as Vector2).distance_to(point) < reach:
				return (ins[ins.size() - 1 if shown.processor else 0] as Dictionary).merged({"plate": shown.key, "folded": true})
			if not outs.is_empty() and (shown.out_at as Vector2).distance_to(point) < reach:
				return (outs[0] as Dictionary).merged({"plate": shown.key, "folded": true})
		if _covers(shown.key, point):
			return {}   # on top of whatever is under it
	return {}


## Where the end of a link is drawn: the ring it goes to, open or closed.
func _end_at(key: String, kind: String) -> Variant:
	var shown: Variant = _shown.get(LogicKeys.part(key))
	if shown == null:
		return null
	for ring: Dictionary in shown.ins if kind == "in" else shown.outs:
		if ring.key == key:
			return ring.at
	return shown.in_at if kind == "in" else shown.out_at


# ------------------------------------------------------------------ the mouse

## The mouse went down: true if it was on a plate (then the editor leaves it to this). On a linked
## input it takes the link along, to move or drop it.
func press(point: Vector2, shift := false) -> bool:
	if _held:
		return _held_click(point)
	var ring := _ring_at(point)
	if ring.is_empty():
		if _focus.is_empty() or not _covers(_focus, point):
			_pinned = ""   # a click away closes the open list
			return false
		_pinned = "" if _pinned == _focus else _focus   # a click on the name keeps it open
		return true
	if ring.kind == "out":
		_from = ring.key
		if shift and not design.locked:   # all its links, to be put on another output
			for input: String in design.links:
				if design.links[input] == ring.key:
					_carried.append(input)
			_carried.sort_custom(func(a: String, b: String) -> bool: return LogicKeys.slot(a) < LogicKeys.slot(b))
	elif design.links.has(ring.key) and not design.locked:
		_from = design.links[ring.key]
		design.apply_extra(["link", ring.key, ""])
	elif not design.locked:
		_to = ring.key
	return true


## The input whose link gives way if what is dragged is let go of now ("" if none does): an input takes one
## link, the last one it was given.
func _takes_place_of() -> String:
	if not _to.is_empty():
		return _to if hovered.get("kind", "") == "out" else ""
	return hovered.key if hovered.get("kind", "") == "in" and _carried.is_empty() and design.links.get(hovered.key, "") != _from else ""


func is_dragging() -> bool:
	return not _from.is_empty() or not _to.is_empty()


## The mouse came up: links what was dragged to the input under it, if any. A held link stays held;
## let go on another ring than it went down on, it links there as a click would. With `ctrl` a dragged
## link is held from now on, wherever it is let go.
func release(point: Vector2, ctrl := false) -> void:
	var ring := _ring_at(point)
	if _held:
		if not ring.is_empty() and ring.key != _pressed:
			_held_click(point)
		return
	if ctrl and is_dragging() and _carried.is_empty() and not design.locked:
		_held = true
		if not ring.is_empty():
			_held_click(point)
		return
	if not _to.is_empty():   # from an input: to the output let go on
		if not ring.is_empty() and ring.kind == "out" and not design.locked:
			design.apply_extra(["link", _to, ring.key])
	elif not _carried.is_empty():   # an output's links: on the output let go on, or dropped
		var onto: String = ring.key if not ring.is_empty() and ring.kind == "out" else ""
		if onto != _from and not design.locked:
			if onto.is_empty():
				var last_first := _carried.duplicate()
				last_first.reverse()   # (the others move up as one goes)
				for input: String in last_first:
					design.apply_extra(["link", input, ""])
			else:
				for input: String in _carried:
					design.apply_extra(["link", input, onto])
	elif not _from.is_empty():
		if not ring.is_empty() and ring.kind == "in" and not design.locked:
			design.apply_extra(["link", ring.key, "" if design.links.get(ring.key, "") == _from else _from])   # the same link again takes it away
	cancel()
	queue_redraw()


## Ctrl + click: holds the link of the ring under the mouse, which stays after the button comes up.
## Held from an output, each input clicked is linked to it (clicked again, unlinked); held from an
## input, each output clicked is linked to it, in place of the last. Another ring of the same kind is
## held instead; a click away, Esc or another tool lets go. While held, a Ctrl + click is a click.
## False if there is no ring there.
func hold(point: Vector2) -> bool:
	if _held:
		return _held_click(point)
	var ring := _ring_at(point)
	if ring.is_empty():
		return false
	if design.locked:
		return true
	cancel()
	if ring.kind == "out":
		_from = ring.key
	else:
		_to = ring.key
	_held = true
	_pressed = ring.key
	queue_redraw()
	return true


func _held_click(point: Vector2) -> bool:
	var ring := _ring_at(point)
	if ring.is_empty() or design.locked:
		cancel()
		queue_redraw()
		return not ring.is_empty() or (not _focus.is_empty() and _covers(_focus, point))
	_pressed = ring.key
	if not _from.is_empty():
		if ring.kind == "out":
			_from = ring.key
		elif design.links.get(ring.key, "") == _from:
			design.apply_extra(["link", ring.key, ""])
		else:
			design.apply_extra(["link", ring.key, _from])
	elif ring.kind == "in":
		_to = ring.key
	else:
		design.apply_extra(["link", _to, ring.key])
	queue_redraw()
	return true


func is_holding() -> bool:
	return _held


func cancel() -> void:
	_from = ""
	_to = ""
	_carried.clear()
	_held = false
	_pressed = ""


# ------------------------------------------------------------------ drawing

func _draw() -> void:
	if design == null:
		return
	var font := get_theme_default_font()
	for input: String in design.links:   # the links under the plates (those being moved: from the mouse)
		if _carried.has(input):
			continue
		var a: Variant = _end_at(design.links[input], "out")
		var b: Variant = _end_at(input, "in")
		if a != null and b != null:   # one that the link being dragged would take the place of: faint
			var kept := not is_dragging() or input != _takes_place_of()
			_curve(a, b, LINK * minf(_scale_of(input), _scale_of(design.links[input])), Color(_color(design.kind_of(design.links[input], "out")), 1.0 if kept else 0.2))
	if not _from.is_empty():
		var a: Variant = _end_at(_from, "out")
		if a != null:
			for input: String in _carried:   # (the links being moved: from the mouse)
				var b: Variant = _end_at(input, "in")
				if b != null:
					_curve(_mouse, b, LINK * _scale_of(input), Color(_color(design.kind_of(_from, "out")), 0.75))
			if _carried.is_empty():
				_curve(a, _mouse, LINK * _scale_of(_from), Color(_color(design.kind_of(_from, "out")), 0.75))
	if not _to.is_empty():
		var b: Variant = _end_at(_to, "in")
		if b != null:
			_curve(_mouse, b, LINK * _scale_of(_to), Color(1, 1, 1, 0.6))
	for key in _order:
		_draw_plate(_shown[key], font)
	_draw_tip(font)


## The name, shortened in the middle with "…" to fit `width` pixels, so that names alike but for
## their ends ("Thruster 1", "Thruster 2") stay apart (the whole of it is in the ring's tip).
static func _fitted(name: String, font: Font, size: int, width: float) -> String:
	if font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
		return name
	var keep := name.length() - 1
	while keep > 2:
		var head := name.substr(0, (keep + 1) / 2).strip_edges()
		var tail := name.substr(name.length() - keep / 2).strip_edges()
		var short := head + "…" + tail
		if font.get_string_size(short, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			return short
		keep -= 1
	return name.substr(0, 1) + "…"


func _scale_of(key: String) -> float:
	return float(_shown[LogicKeys.part(key)].scale) if _shown.has(LogicKeys.part(key)) else 0.7


func _draw_plate(shown: Dictionary, font: Font) -> void:
	var s: float = shown.scale
	var open: float = shown.open
	var plate: Rect2 = shown.plate
	var lit: bool = shown.key == _focus or shown.key == _pinned
	var ins: Array = shown.ins
	var outs: Array = shown.outs
	var box := _box_of(shown)
	_plate_style.set_corner_radius_all(roundi(lerpf(plate.size.y * 0.5, 12 * s, smoothstep(0.0, 0.5, open))))
	_plate_style.set_border_width_all(2 if lit else 1)
	_plate_style.border_color = Color(1, 1, 1, 0.55 if lit else 0.16)
	_plate_style.bg_color = Color(BACK, lerpf(BACK.a, 0.96, open))   # (more solid open: others may lie under it)
	draw_style_box(_plate_style, box)
	var title_width := plate.size.x - (RING * 2 + PAD) * 2 * s
	draw_string(font, Vector2(box.get_center().x - title_width * 0.5, box.position.y + plate.size.y * 0.5 + shown.font_size * 0.36), shown.title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, shown.font_size, Color(0.94, 0.95, 0.97))
	if open > 0.01:
		var list: Rect2 = shown.list
		if open > 0.6:
			var line := list.position.y   # under the name
			draw_line(Vector2(box.position.x + 12 * s, line), Vector2(box.end.x - 12 * s, line), Color(1, 1, 1, 0.14 * (open - 0.6) / 0.4), 1.0)
			var size := mini(maxi(9, roundi(13 * s)), int(float(shown.row) * 0.62))
			var color := Color(0.9, 0.92, 0.95, (open - 0.6) / 0.4)
			var room := list.size.x * 0.5 - (RING * 2 + 12) * s   # each name within its half of the list
			for ring: Dictionary in ins:
				draw_string(font, (ring.at as Vector2) + Vector2((RING + 6) * s, size * 0.35), _fitted(ring.name, font, size, room), HORIZONTAL_ALIGNMENT_LEFT,
					-1, size, color if ring.linked else Color(color, color.a * 0.55))
			for ring: Dictionary in outs:
				var name := _fitted(ring.name, font, size, room)
				var width := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
				draw_string(font, (ring.at as Vector2) - Vector2((RING + 6) * s + width, -size * 0.35), name, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
			var first_row := list.position.y + PAD * 0.5 * s + float(shown.row) * 0.5 + size * 0.35
			if outs.is_empty():
				var text := "No outputs in its code" if shown.processor else "No outputs"
				var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
				draw_string(font, Vector2(list.end.x - 12 * s - width, first_row), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(color, color.a * 0.55))
			if ins.is_empty():
				draw_string(font, Vector2(list.position.x + 12 * s, first_row), "No inputs", HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(color, color.a * 0.55))
	# The plate's own rings, which fade as its list opens and the list's take over.
	var fade := 1.0 - open
	_mark(shown.in_at, s, ins[ins.size() - 1 if shown.processor else 0] if not ins.is_empty() else {}, "in", ins.any(func(ring: Dictionary) -> bool: return ring.linked),
		_is_lit(shown.key, "in", true), fade)
	_mark(shown.out_at, s, outs[0] if not outs.is_empty() else {}, "out", outs.any(func(ring: Dictionary) -> bool: return ring.linked),
		_is_lit(shown.key, "out", true), fade)
	if open > 0.01:
		for ring: Dictionary in ins:
			_mark(ring.at, s, ring, "in", ring.linked, _is_lit(shown.key, "in", false) and hovered.key == ring.key, open)
		for ring: Dictionary in outs:
			_mark(ring.at, s, ring, "out", ring.linked, _is_lit(shown.key, "out", false) and hovered.key == ring.key, open)


func _is_lit(plate: String, kind: String, folded: bool) -> bool:
	return hovered.get("plate", "") == plate and hovered.get("kind", "") == kind and bool(hovered.get("folded", false)) == folded


static func _color(type: LogicPorts.Kind) -> Color:
	return LogicPorts.KIND_COLORS[type]


## An input's ring or an output's mark, in the shape and colour of its kind; grey and round where a
## plate has none (`ring` empty). A linked input is filled with the colour of what it is given.
func _mark(at: Vector2, s: float, ring: Dictionary, way: String, linked: bool, lit: bool, alpha: float) -> void:
	if alpha <= 0.01:
		return
	var outer := RING * s
	var hole := HOLE * s
	var type: LogicPorts.Kind = ring.get("type", LogicPorts.Kind.NUMBER)
	var color := Color(_color(type) if not ring.is_empty() else OFF, alpha)
	if lit:
		draw_circle(at, outer + 4.0 * s, Color(1, 1, 1, 0.3 * alpha))
	draw_circle(at, outer, Color(BACK, alpha))
	if way == "out" and not ring.is_empty():   # the shape alone, smaller; a light edge round it when linked
		if linked:
			draw_shape(self, at, outer * 0.72, type, Color(1, 1, 1, 0.85 * alpha))
		draw_shape(self, at, outer * (0.62 if linked else 0.66), type, color)
		return
	var band := outer - hole
	match type if not ring.is_empty() else LogicPorts.Kind.NUMBER:
		LogicPorts.Kind.SWITCH:
			var half := (outer + hole) * 0.5 * 0.86
			draw_rect(Rect2(at - Vector2(half, half), Vector2(half, half) * 2.0), color, false, band * 0.9, true)
		LogicPorts.Kind.FRACTION:   # a thin ring, its lower half full
			draw_arc(at, outer - band * 0.2, 0.0, TAU, 32, color, band * 0.4, true)
			draw_arc(at, (outer + hole) * 0.5, 0.0, PI, 16, color, band, true)
		LogicPorts.Kind.COLOUR:
			var points := _triangle(at, (outer + hole) * 0.5 * 1.05)
			points.append(points[0])
			draw_polyline(points, color, band * 0.85, true)
		_:
			draw_arc(at, (outer + hole) * 0.5, 0.0, TAU, 32, color, band, true)
	if linked and ring.has("from"):
		draw_shape(self, at, hole + 0.5, type, Color(_color(ring.from), alpha))
	if ring.get("unusual", false):   # a small sign at its upper right
		var sign := at + Vector2(outer * 0.8, -outer * 0.8)
		draw_circle(sign, outer * 0.42, Color(0.08, 0.06, 0.04, alpha))
		draw_circle(sign, outer * 0.34, Color(SIGN, alpha))
		draw_line(sign - Vector2(0, outer * 0.2), sign + Vector2(0, outer * 0.04), Color(0.1, 0.07, 0.03, alpha), maxf(1.5, outer * 0.09), true)
		draw_circle(sign + Vector2(0, outer * 0.16), maxf(0.9, outer * 0.05), Color(0.1, 0.07, 0.03, alpha))


## A solid shape of a kind on `canvas`: a circle, a square, a half circle (its lower half, with a thin
## edge round the rest), a triangle. Also the part panel's.
static func draw_shape(canvas: CanvasItem, at: Vector2, radius: float, type: LogicPorts.Kind, color: Color) -> void:
	match type:
		LogicPorts.Kind.SWITCH:
			var half := radius * 0.86
			canvas.draw_rect(Rect2(at - Vector2(half, half), Vector2(half, half) * 2.0), color)
		LogicPorts.Kind.FRACTION:
			canvas.draw_arc(at, radius * 0.9, 0.0, TAU, 24, color, radius * 0.2, true)
			var half := PackedVector2Array()
			for i in 13:
				half.append(at + Vector2.from_angle(PI * i / 12.0) * radius)
			canvas.draw_colored_polygon(half, color)
		LogicPorts.Kind.COLOUR:
			canvas.draw_colored_polygon(_triangle(at, radius * 1.1), color)
		_:
			canvas.draw_circle(at, radius, color)


static func _triangle(at: Vector2, radius: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 3:
		points.append(at + Vector2.from_angle(-PI * 0.5 + TAU * i / 3.0) * radius)
	return points


## The name and use of the ring under the mouse; on a processor's closed plate, the list of its rings.
func _draw_tip(font: Font) -> void:
	if hovered.is_empty() or is_dragging():
		return
	var lines := PackedStringArray()
	var shown: Dictionary = _shown.get(hovered.plate, {})
	if hovered.get("folded", false) and not shown.is_empty():
		lines.append("Inputs" if hovered.kind == "in" else "Outputs")
		for ring: Dictionary in (shown.ins if hovered.kind == "in" else shown.outs):
			lines.append(ring.name)
	else:
		lines.append(hovered.name)
		lines.append_array(str(hovered.tip).split("\n"))
	var size := 14
	var height := size + 6.0
	var width := 0.0
	for line in lines:
		width = maxf(width, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	var box := Rect2(_mouse + Vector2(14, 20), Vector2(width + 20, lines.size() * height + 12))
	box.position = box.position.clamp(Vector2.ZERO, (get_rect().size - box.size).max(Vector2.ZERO))
	draw_style_box(_tip_style, box)
	for i in lines.size():
		draw_string(font, box.position + Vector2(10, 6 + size + i * height), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, size,
			Color(0.93, 0.94, 0.96) if i == 0 else Color(0.75, 0.78, 0.82))


func _curve(a: Vector2, b: Vector2, width: float, color: Color) -> void:
	var pull := maxf(absf(b.x - a.x) * 0.5, 40.0)
	var curve := Curve2D.new()
	curve.add_point(a, Vector2.ZERO, Vector2(pull, 0))
	curve.add_point(b, Vector2(-pull, 0), Vector2.ZERO)
	var points := curve.tessellate(4, 3.0)
	draw_polyline(points, Color(0.02, 0.04, 0.1, color.a * 0.5), width + 3.0, true)   # an edge, readable on any background
	draw_polyline(points, color, width, true)
	draw_circle(a, width * 0.5, color)
	draw_circle(b, width * 0.5, color)
