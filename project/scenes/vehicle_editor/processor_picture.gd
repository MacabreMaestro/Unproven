class_name ProcessorPicture
extends Control
## A saved processor's program as its tiles (LogicGraph, as the Logic tab lays them out), cropped to
## just the tiles: each in the colour of its kind with its title when there is room, loops as frames
## round what they repeat, and the links between them. For the save and load page and the Processors
## tab of the parts.

const PAD := 4.0                   # pixels round the tiles
const EMPTY := Color(0.55, 0.58, 0.64)

var _graph: LogicGraph = null      # null: the code couldn't be shown as tiles
var _low := Vector2.ZERO           # cells: the corners of all the tiles
var _high := Vector2.ONE


func _init(box := Vector2(84, 84)) -> void:
	custom_minimum_size = box
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## `inputs`: its own inputs ([[name, description], …]), [] while named after what is linked.
func show_program(code: String, inputs: Array) -> void:
	var names := PackedStringArray()
	for entry: Array in inputs:
		names.append(str(entry[0]))
	_graph = LogicGraph.new()
	if not _graph.from_code(code, names):
		_graph = null
	else:
		_graph.place({})
		_low = Vector2(INF, INF)
		_high = -_low
		for tile: Dictionary in _graph.tiles.values():
			var rect := Rect2(Vector2(tile.at), Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT))
			if tile.kind == "loop":
				rect = rect.merge(Rect2(Vector2(tile.at), Vector2(Vector2i(tile.size) * LogicGraph.STEP - LogicGraph.GAP)))
			_low = _low.min(rect.position)
			_high = _high.max(rect.end)
	queue_redraw()


func _draw() -> void:
	var font := get_theme_default_font()
	if _graph == null or _graph.tiles.is_empty():
		var text := "No tiles" if _graph != null else "Code only"
		draw_string(font, Vector2(0, size.y * 0.5 + 5), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 13, EMPTY)
		return
	var span := (_high - _low).max(Vector2.ONE)
	var scale := minf((size.x - PAD * 2.0) / span.x, (size.y - PAD * 2.0) / span.y)
	var origin := (size - span * scale) * 0.5 - _low * scale
	var to_px := func(cell: Vector2) -> Vector2: return origin + cell * scale
	var tile_size := Vector2(LogicGraph.WIDTH, LogicGraph.HEIGHT) * scale
	# Frames first, then the links, then the tiles over them.
	for tile: Dictionary in _graph.tiles.values():
		if tile.kind == "loop":
			var frame := Rect2(to_px.call(Vector2(tile.at)), Vector2(Vector2i(tile.size) * LogicGraph.STEP - LogicGraph.GAP) * scale)
			draw_rect(frame, Color(LogicBoard.KIND_TINTS.loop, 0.35))
			draw_rect(frame, Color(LogicBoard.KIND_TINTS.loop.lightened(0.4), 0.8), false, 1.0)
	for tile: Dictionary in _graph.tiles.values():
		for from: int in tile.links:
			if from != 0 and _graph.tiles.has(from):
				var a: Vector2 = to_px.call(Vector2(_graph.tiles[from].at)) + Vector2(tile_size.x, tile_size.y * 0.5)
				var b: Vector2 = to_px.call(Vector2(tile.at)) + Vector2(0, tile_size.y * 0.5)
				draw_line(a, b, Color(0.75, 0.8, 0.88, 0.6), maxf(1.0, scale * 0.12), true)
	var letters := int(tile_size.y * 0.5)
	for tile: Dictionary in _graph.tiles.values():
		var rect := Rect2(to_px.call(Vector2(tile.at)), tile_size)
		var tint: Color = LogicBoard.KIND_TINTS.get(tile.kind, LogicBoard.KIND_TINTS.op)
		draw_rect(rect, tint.lightened(0.15))
		draw_rect(rect, tint.lightened(0.5), false, 1.0)
		if letters >= 7:
			draw_string(font, rect.position + Vector2(3, rect.size.y * 0.5 + letters * 0.35), _title_of(tile), HORIZONTAL_ALIGNMENT_LEFT,
				rect.size.x - 5, letters, Color(0.92, 0.94, 0.97))


## What a tile is called, as on the Logic tab.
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
	return String(_graph.command_of(tile).get("title", tile.op))
