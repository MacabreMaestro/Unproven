class_name LogicGraph
extends RefCounted
## A processor's program as tiles: the model behind the Logic tab (LogicBoard). The code is what is
## kept and what runs; this is the same program seen as values flowing through tiles, made from the
## code (from_code()) and written back to it (to_code()) after every change on the board, so the two
## tabs can never disagree. Every program that compiles can be shown, but for one with a keep inside
## a while loop (then `problem` says so and the program is only shown in the Code tab).
##
## A tile holds one command (LogicWords) and gives one value; its nodes take values from other tiles
## (links) or hold a number of their own (args; empty is 0). Kinds of tile:
##   input   one of the processor's inputs, by name or number (input("Name"), input(1))
##   output  sets an output: nodes Value and When (empty: always)
##   memory  keep: gives what it held at the start of the run; nodes Start, New Value, When and
##           Start When (empty: Start at the first run; else the first time Start When is on)
##   number  a number of its own (let x = 5)
##   op      an operator or function (op is its id: "+", "clamp", "choose" ...)
##   loop    a while loop: a frame on the board; the tiles inside it are what the loop does each
##           round. Nodes While (checked before each round; empty: always) and Stop (break: checked
##           after each round; empty: never). A memory inside it is a value kept from one round to
##           the next: Start before the loop, New Value for the next round; tiles after the loop take
##           what it held when the loop ended.
## A tile whose value has a name in the code (let name = ...) keeps it in `var`. Each tile is in a
## part of the program (`in`): 0 for the program itself, else the loop whose frame it is in. A tile
## takes values from its own part and the parts around it, and from a loop in those once the loop is
## over (its memories); nothing else.
##
## From code: the statements run in order, so every name stands for the tile that gave it its value
## last; an if becomes a Choose tile where a value depends on it, and When where an output or a
## memory is set only sometimes. A while loop becomes a loop with a memory for each variable it
## changes; a loop inside an if has the if's condition in its While; a break is the Stop of its
## loop, and what comes after a break in the loop takes place only where it didn't stop. A variable
## made inside an if or a loop and used after it is kept from one run to the next (the code keeps
## every variable), so it is a memory starting at 0; a keep inside an if is a memory with Start When.
##
## To code: a value used once is written where it is used; one used in several places, or named, gets
## its own let (a name made up from the command if it had none: `auto`, given up again when no longer
## needed). Memories are written as keep at the top and set after everything that reads them; those
## of a loop as a let before it, and set at the end of its round. Outputs of the same name are set in
## the order the code had them.
##
## Tiles are {id, kind, op, name, number, var, auto, args, links, at (cell of its top left corner),
## in, size (a loop's, in slots, with its heading), notes (comment lines), order (of the statement it
## came from)}. links[i] is the id of a tile, 0 for none.
##
## The board is in slots of STEP cells, a little more than a tile is high: a tile's top left corner is
## always on one, so tiles go anywhere in those steps and can stand right next to each other with a
## small gap. A tile takes up TILE slots (a loop's heading too; its frame is `size` slots), and no two
## tiles take up the same slot.

const WIDTH := 8                   # cells: a tile, folded
const HEIGHT := 2
const STEP := Vector2i(3, 3)       # cells from one slot to the next
const TILE := Vector2i(3, 1)       # slots a tile takes up, the gap round it included
const GAP := Vector2i(TILE.x * STEP.x - WIDTH, TILE.y * STEP.y - HEIGHT)   # cells between tiles side by side
const LAID := Vector2i(TILE.x + 1, TILE.y)   # slots from one tile laid out by itself to the next (room for links)
const MOST := Vector2i(400, 400)   # cells of the board
const SLOTS := Vector2i(MOST.x / STEP.x, MOST.y / STEP.y)
const LOOP_SIZE := Vector2i(3 * LAID.x, 3 * TILE.y)   # slots of a new loop, its heading in the top left
const LEAST_LOOP := Vector2i(TILE.x, 2 * TILE.y)      # the smallest frame: its heading and a row

var tiles := {}                    # id -> tile
var header: Array = []             # comment lines before the first statement
var footer: Array = []             # and after the last
var problem := ""                  # why the code can't be shown as tiles, "" if it can
var input_names := PackedStringArray()

var _next_id := 1
var _order := 0
var _owner := 0                    # the tile the last statement read was about (its comments go there)
var _escaping := {}                # names made by a let inside an if or a loop and used outside it
var _kept_inside := {}             # names made by a keep inside an if
var _scope := 0                    # while reading: the part of the program tiles are made in
var _open_outs := {}               # while reading: "part/name" -> the output tile being set there
var _set_orders := {}              # while reading: name -> the order of the statement that set it last
var _inputs_read := {}             # while reading: input tile -> the order of the statement that read it first
var _carried := {}                 # while writing: tile id -> the memory whose name its value is set under
var _before := {}                  # while writing: memory id -> the name of a copy of what it held, for sets
var _snapshots := false            # while writing a set: memories are taken from their copies (_before)
var _reused := {}                  # while writing: a loop's memory that goes on under the name of what it starts from
var _inline := 0                   # while writing a loop's While: the loop whose named tiles are written out
var _taken := {}                   # while writing: the names in use


# ------------------------------------------------------------------ tiles

## A new tile. `scope`: the part of the program it is in; -1 for the one at `at` on the board.
func add_tile(kind: String, op := "", at := Vector2i.ZERO, scope := -1) -> int:
	var command := LogicWords.of(op if kind == "op" else kind)
	var count: int = (command.nodes as Array).size() if not command.is_empty() else 0
	if kind == "op" and int(command.get("least", count)) < count:   # min, max: as many as they need, one more shown
		count = int(command.least)
	var tile := {"id": _next_id, "kind": kind, "op": op, "name": "", "number": 0, "var": "", "auto": false, "value": "",
		"args": [], "links": [], "at": at, "in": scope if scope >= 0 else scope_at(slot_of(at)),
		"size": LOOP_SIZE if kind == "loop" else TILE, "notes": [], "order": 1000000 + _next_id}
	for i in count:
		tile.args.append("")
		tile.links.append(0)
	tiles[_next_id] = tile
	_next_id += 1
	return tile.id


func command_of(tile: Dictionary) -> Dictionary:
	return LogicWords.of(tile.op if tile.kind == "op" else tile.kind)


## The names of a tile's nodes as shown: for min and max, one more than are used (up to eight); a
## loop's memory has no Start When (it starts each time the loop begins).
func node_names(tile: Dictionary) -> Array:
	var names: Array = command_of(tile).get("nodes", [])
	if tile.kind == "memory" and tile.in != 0:
		return names.slice(0, 3)
	var shown: int = (tile.links as Array).size()
	if tile.kind == "op" and shown < names.size() and int(command_of(tile).least) < names.size():
		shown += 1
	return names.slice(0, shown) if tile.kind == "op" else names


func _grow(tile: Dictionary, count: int) -> void:
	while (tile.links as Array).size() < count:
		tile.args.append("")
		tile.links.append(0)


## Whether a node is linked or holds a number.
static func _has(tile: Dictionary, node: int) -> bool:
	return node < (tile.links as Array).size() and (tile.links[node] != 0 or not String(tile.args[node]).is_empty())


## The tiles that take tile `id`'s value: [[tile id, node], ...].
func users_of(id: int) -> Array:
	var out := []
	for other: Dictionary in tiles.values():
		for i in (other.links as Array).size():
			if other.links[i] == id:
				out.append([other.id, i])
	return out


## Deletes a tile. What was in a loop deleted is then in the part the loop was in.
func remove(id: int) -> void:
	if not tiles.has(id):
		return
	var was: int = tiles[id].in
	tiles.erase(id)
	for other: Dictionary in tiles.values():
		if other.in == id:
			other.in = was
		for i in (other.links as Array).size():
			if other.links[i] == id:
				other.links[i] = 0


## Links node `node` of tile `to` to tile `from`; "" if it could be, else why not.
func link(from: int, to: int, node: int) -> String:
	if not tiles.has(from) or not tiles.has(to) or from == to:
		return "That can't be linked."
	var into: Dictionary = tiles[to]
	if node >= (into.links as Array).size():
		if node >= node_names(into).size():
			return "That tile has no such node."
		_grow(into, node + 1)
	var said := _link_problem(tiles[from], into, node)
	if not said.is_empty():
		return said
	into.links[node] = from
	return ""


## Why `source` can't give node `node` of `into` its value, "" if it can.
func _link_problem(source: Dictionary, into: Dictionary, node: int) -> String:
	if source.kind == "output":
		return "An output gives nothing to link from."
	if source.kind == "loop":
		return "A loop gives nothing to link from: link the tiles inside it."
	var scope := eval_scope(into, node)
	if not _sees(source, scope):
		return "That value is worked out inside a loop: take it out of the loop with a memory of the loop."
	var needs := _needs(source.id)
	for frame: int in needs.frames:
		if _within(scope, frame):
			return "That would make a loop: a value used inside a loop can't take what the loop ends with."
		if into.kind == "loop" and node == 0 and frame != into.id and _within(frame, into.id):
			return "While is checked before each round, so it can't take what a loop inside ends with."
	if not _carries(into, node) and needs.tiles.has(into.id):
		return "That would make a loop. To use a value in the next run, keep it in a Memory tile."
	return ""


func unlink(to: int, node: int) -> void:
	if tiles.has(to) and node < (tiles[to].links as Array).size():
		tiles[to].links[node] = 0
		_trim(tiles[to])


## min and max drop empty nodes at their end, down to the two they need.
func _trim(tile: Dictionary) -> void:
	if tile.kind != "op":
		return
	var least := int(command_of(tile).get("least", 0))
	while (tile.links as Array).size() > least and tile.links[-1] == 0 and String(tile.args[-1]).is_empty():
		tile.links.pop_back()
		tile.args.pop_back()


## Whether a link into this node carries a value on to the next run or round (a memory's New Value
## and When), so it may come from what the memory gives.
static func _carries(tile: Dictionary, node: int) -> bool:
	return tile.kind == "memory" and (node == 1 or node == 2)


## What tile `id`'s value needs, in this run (or round): {tiles: {id: true}, frames: {loop id: true}
## (the loops whose end it takes)}.
func _needs(id: int) -> Dictionary:
	var seen := {}
	var frames := {}
	var open: Array[int] = [id]
	while not open.is_empty():
		var at: int = open.pop_back()
		if seen.has(at) or not tiles.has(at):
			continue
		seen[at] = true
		var tile: Dictionary = tiles[at]
		for i in (tile.links as Array).size():
			var from: int = tile.links[i]
			if from == 0 or not tiles.has(from) or _carries(tile, i):
				continue
			open.append(from)
			var source: Dictionary = tiles[from]
			if _ended(source, eval_scope(tile, i)) and not frames.has(source.in):
				frames[source.in] = true   # what the loop ends with: all it does
				for inner: Dictionary in tiles.values():
					if inner.id == source.in or _within(inner.in, source.in):
						open.append(inner.id)
	return {"tiles": seen, "frames": frames}


## Whether tile `id` takes, perhaps through others, what tile `on` gives (in this run).
func _depends(id: int, on: int) -> bool:
	return _needs(id).tiles.has(on)


## Why a link can't be, after tiles were moved in or out of loops, or "".
func check_links() -> String:
	for tile: Dictionary in tiles.values():
		for i in (tile.links as Array).size():
			if tile.links[i] != 0 and tiles.has(tile.links[i]):
				var said := _link_problem(tiles[tile.links[i]], tile, i)
				if not said.is_empty():
					return said
	return ""


## Puts a number (or pi, true, false) in a node; "" empties it.
func set_arg(id: int, node: int, text: String) -> void:
	if tiles.has(id):
		_grow(tiles[id], node + 1)
		tiles[id].args[node] = text.strip_edges()
		_trim(tiles[id])


## Changes what a tile does, keeping what is linked to it where the new command has a node for it.
func set_command(id: int, op: String) -> void:
	var tile: Dictionary = tiles.get(id, {})
	if tile.is_empty() or tile.kind != "op" or LogicWords.of(op).is_empty():
		return
	var names: Array = LogicWords.of(op).nodes
	var keep := mini(maxi(int(LogicWords.of(op).least), (tile.links as Array).size()), names.size())
	tile.op = op
	tile.links = (tile.links as Array).slice(0, keep)
	tile.args = (tile.args as Array).slice(0, keep)
	_grow(tile, int(LogicWords.of(op).least))
	if tile.auto:
		tile.var = ""


# ------------------------------------------------------------------ parts of the program

## The loop a part is in (0 for the program itself).
func parent_of(scope: int) -> int:
	return int(tiles[scope].in) if tiles.has(scope) else 0


## Whether part `scope` is `frame` or inside it (every part is inside the program, 0).
func _within(scope: int, frame: int) -> bool:
	if frame == 0:
		return true
	var at := scope
	for i in 100:
		if at == 0:
			return false
		if at == frame:
			return true
		at = parent_of(at)
	return false


## The part of the program a node's value is taken in: a loop's nodes inside it, the Start of a loop's
## memory before the loop.
func eval_scope(tile: Dictionary, node: int) -> int:
	if tile.kind == "loop":
		return tile.id
	if tile.kind == "memory" and node == 0 and tile.in != 0:
		return parent_of(tile.in)
	return tile.in


## Whether a tile's value can be taken in part `scope`: from it or a part around it; a loop's memory
## also once the loop is over.
func _sees(source: Dictionary, scope: int) -> bool:
	if _within(scope, source.in):
		return true
	return source.kind == "memory" and source.in != 0 and _within(scope, parent_of(source.in))


## Whether `source` taken in part `scope` is what a loop ended with.
func _ended(source: Dictionary, scope: int) -> bool:
	return source.kind == "memory" and source.in != 0 and not _within(scope, source.in)


## A loop's memories, in order.
func _memories_of(frame: int) -> Array:
	var out := []
	for tile: Dictionary in tiles.values():
		if tile.in == frame and tile.kind == "memory":
			out.append(tile.id)
	out.sort_custom(func(a: int, b: int) -> bool: return int(tiles[a].order) < int(tiles[b].order) or (tiles[a].order == tiles[b].order and a < b))
	return out


## Every tile inside a loop's frame, those of loops inside it too.
func members(frame: int) -> Array:
	var out := []
	for tile: Dictionary in tiles.values():
		if tile.id != frame and _within(tile.in, frame):
			out.append(tile.id)
	return out


## The slots of a loop on the board, its heading in the top left one.
func frame_rect(frame: Dictionary) -> Rect2i:
	return Rect2i(slot_of(frame.at), frame.size)


## The part of the program a slot is in: the innermost loop whose frame it is in, 0 for none.
func scope_at(slot: Vector2i) -> int:
	var best := 0
	var area := 1 << 30
	for tile: Dictionary in tiles.values():
		if tile.kind == "loop":
			var rect := frame_rect(tile)
			if rect.has_point(slot) and not heading_rect(tile).has_point(slot) and rect.get_area() < area:
				best = tile.id
				area = rect.get_area()
	return best


## The slots of a loop's heading (a tile's slots: tile_rect()).
static func heading_rect(frame: Dictionary) -> Rect2i:
	return Rect2i(slot_of(frame.at), TILE)


## The slots a tile takes up on the board (a loop's heading, not its frame).
static func tile_rect(tile: Dictionary) -> Rect2i:
	return Rect2i(slot_of(tile.at), TILE)


## Whether a tile with its top left in `slot` fits there: all the slots it would take up on the board,
## not `taken` (slot -> anything) and in part `scope` of the program.
func fits_at(slot: Vector2i, taken: Dictionary, scope: int) -> bool:
	if slot.x < 0 or slot.y < 0 or slot.x + TILE.x > SLOTS.x or slot.y + TILE.y > SLOTS.y:
		return false
	for y in TILE.y:
		for x in TILE.x:
			var one := slot + Vector2i(x, y)
			if taken.has(one) or scope_at(one) != scope:
				return false
	return true


## Marks the slots a tile with its top left in `slot` takes up in `taken`, as `id`.
static func take_slots(slot: Vector2i, taken: Dictionary, id: Variant = true) -> void:
	for y in TILE.y:
		for x in TILE.x:
			taken[slot + Vector2i(x, y)] = id


## The part of the program a loop's frame is in.
func _scope_of_frame(frame: Dictionary) -> int:
	var rect := frame_rect(frame)
	var best := 0
	var area := 1 << 30
	for tile: Dictionary in tiles.values():
		if tile.kind == "loop" and tile.id != frame.id:
			var outer := frame_rect(tile)
			if outer.encloses(rect) and not rect.intersects(heading_rect(tile)) and outer.get_area() < area:
				best = tile.id
				area = outer.get_area()
	return best


## Whether the frames on the board are each inside another or apart, every tile wholly inside a frame
## or outside it, and no two tiles take up the same slot.
func _frames_fit() -> bool:
	var frames := tiles.values().filter(func(tile: Dictionary) -> bool: return tile.kind == "loop")
	for a: Dictionary in frames:
		var one := frame_rect(a)
		if one.position.x < 0 or one.position.y < 0 or one.end.x > SLOTS.x or one.end.y > SLOTS.y:
			return false
		for b: Dictionary in frames:
			var two := frame_rect(b)
			if a.id == b.id or not one.intersects(two):
				continue
			if not (one.encloses(two) and not two.intersects(heading_rect(a))) and not (two.encloses(one) and not one.intersects(heading_rect(b))):
				return false
	var seen := {}
	for tile: Dictionary in tiles.values():
		var rect := tile_rect(tile)
		if rect.end.x > SLOTS.x or rect.end.y > SLOTS.y:
			return false
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				if seen.has(Vector2i(x, y)):
					return false
				seen[Vector2i(x, y)] = true
		if tile.kind != "loop":
			for frame: Dictionary in frames:
				if frame_rect(frame).intersects(rect) and not frame_rect(frame).encloses(rect):
					return false
	return true


## The part of the program each tile is in, from where it is on the board.
func scopes() -> Dictionary:
	var out := {}
	for tile: Dictionary in tiles.values():
		out[tile.id] = _scope_of_frame(tile) if tile.kind == "loop" else scope_at(slot_of(tile.at))
	return out


## Moves tiles (id -> cell) and puts each in the part of the program its place is in. "" if that can
## be, else why not (then nothing has moved). `keep_others`: the tiles not moved stay in their parts
## (a loop's frame isn't dropped over them).
func move_tiles(to: Dictionary, keep_others := false) -> String:
	var was := {}
	var parts := {}
	for tile: Dictionary in tiles.values():
		was[tile.id] = tile.at
		parts[tile.id] = tile.in
	for id: int in to:
		if tiles.has(id):
			tiles[id].at = to[id]
	var said := ""
	if not _frames_fit():
		said = "There is no room for that there: a loop's frame can't overlap another or a tile."
	else:
		var now := scopes()
		for id: int in now:
			if keep_others and not to.has(id) and now[id] != tiles[id].in:
				said = "A loop's frame can't be put down over other tiles: make room first."
			tiles[id].in = now[id]
		if said.is_empty():
			said = check_links()
	if not said.is_empty():
		for id: int in was:
			tiles[id].at = was[id]
			tiles[id].in = parts[id]
	return said


## Whether a loop's frame can be this size: all it holds still inside, nothing else taken in.
func can_resize(frame: int, size: Vector2i) -> bool:
	var tile: Dictionary = tiles.get(frame, {})
	if tile.is_empty() or size.x < LEAST_LOOP.x or size.y < LEAST_LOOP.y:
		return false
	var was: Vector2i = tile.size
	tile.size = size
	var fits := _frames_fit()
	if fits:
		var inside := {}
		for id: int in members(frame):
			inside[id] = true
		var rect := frame_rect(tile)
		for other: Dictionary in tiles.values():
			var holds := rect.encloses(tile_rect(other)) if other.kind != "loop" else rect.encloses(frame_rect(other))
			if other.id != frame and inside.has(other.id) != holds:
				fits = false
				break
	tile.size = was
	return fits


## The top left slot of the free place nearest `slot` that `size` slots fit in, all in part `scope`;
## (-1, -1) if there is none.
func free_rect(scope: int, slot: Vector2i, size: Vector2i) -> Vector2i:
	var taken := {}
	for one: Vector2i in slots_taken():
		taken[one] = true
	for reach in maxi(SLOTS.x, SLOTS.y):
		var best := Vector2i(-1, -1)
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				if maxi(absi(dx), absi(dy)) != reach:
					continue
				var at := slot + Vector2i(dx, dy)
				if at.x < 0 or at.y < 0 or at.x + size.x > SLOTS.x or at.y + size.y > SLOTS.y:
					continue
				var fits := true
				for y in size.y:
					for x in size.x:
						var one := at + Vector2i(x, y)
						if taken.has(one) or scope_at(one) != scope:
							fits = false
				if fits and (best.x < 0 or Vector2(at - slot).length_squared() < Vector2(best - slot).length_squared()):
					best = at
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)


# ------------------------------------------------------------------ from code

## Makes the tiles of code that compiles. False, with `problem` saying why, if it can't be shown.
func from_code(source: String, names: PackedStringArray) -> bool:
	tiles = {}
	header = []
	footer = []
	problem = ""
	input_names = names
	_next_id = 1
	_order = 0
	_scope = 0
	_open_outs = {}
	_set_orders = {}
	_inputs_read = {}
	var reader := LogicCode.new()
	if not reader.read(source):
		problem = "The code can't be read."
		return false
	_escaping = {}
	_kept_inside = {}
	_scan_names(reader.statements)
	for name in names:
		_input(name, 0)
	var env := {}
	var outs := {}
	var first := -1000
	for name: String in _escaping.keys() + _kept_inside.keys():   # kept from one run to the next, as a variable is
		var id := add_tile("memory", "", Vector2i.ZERO, 0)
		tiles[id].name = name
		tiles[id].order = first
		first += 1
		if _escaping.has(name):
			_put(id, 0, {"lit": "0"})
		env[name] = {"tile": id}
	var ctx := {"stop": false, "reach": [], "loop": false}
	var owners := []   # [first line, last line, tile] of each statement at the top
	for statement: Dictionary in reader.statements:
		_owner = 0
		if not _statement(statement, env, outs, ctx):
			return false
		owners.append([statement.line, statement.end, _owner])
	_finish(env, outs)
	_place_comments(reader.comments, owners)
	return true


## Finds the names made by a let inside an if or a loop and used outside it (_escaping), and those
## made by a keep inside an if (_kept_inside), in the order they are made.
func _scan_names(list: Array) -> void:
	var made := {}   # name -> the blocks it was made in
	var used := []   # [name, blocks]
	_scan(list, [], made, used, [0])
	for one: Array in used:
		var at: Array = made.get(one[0], [])
		if not at.is_empty() and (one[1] as Array).slice(0, at.size()) != at:
			_escaping[one[0]] = true
	var ordered := {}
	for name: String in made:
		if _escaping.has(name):
			ordered[name] = true
	_escaping = ordered


func _scan(list: Array, path: Array, made: Dictionary, used: Array, blocks: Array) -> void:
	for statement: Dictionary in list:
		match statement.t:
			"let":
				made[statement.name] = path.duplicate()
				_scan_expression(statement.e, path, used)
			"keep":
				if not path.is_empty():
					_kept_inside[statement.name] = true
				_scan_expression(statement.e, path, used)
			"set":
				used.append([statement.name, path])
				_scan_expression(statement.e, path, used)
			"output":
				_scan_expression(statement.e, path, used)
			"if":
				for branch: Array in statement.branches:
					_scan_expression(branch[0], path, used)
					blocks[0] += 1
					_scan(branch[1], path + [blocks[0]], made, used, blocks)
				if statement.otherwise != null:
					blocks[0] += 1
					_scan(statement.otherwise, path + [blocks[0]], made, used, blocks)
			"while":
				_scan_expression(statement.cond, path, used)
				blocks[0] += 1
				_scan(statement.body, path + [blocks[0]], made, used, blocks)


func _scan_expression(e: Dictionary, path: Array, used: Array) -> void:
	if e.t == "var":
		used.append([e.name, path])
	for key: String in ["a", "b"]:
		if e.has(key) and e[key] is Dictionary:
			_scan_expression(e[key], path, used)
	for one: Dictionary in e.get("args", []):
		_scan_expression(one, path, used)


## The names a list of statements sets (with the lets of escaping names), in order.
func _changed_names(list: Array, out: Array) -> void:
	for statement: Dictionary in list:
		match statement.t:
			"set":
				if not statement.name in out:
					out.append(statement.name)
			"let":
				if _escaping.has(statement.name) and not statement.name in out:
					out.append(statement.name)
			"if":
				for branch: Array in statement.branches:
					_changed_names(branch[1], out)
				if statement.otherwise != null:
					_changed_names(statement.otherwise, out)
			"while":
				_changed_names(statement.body, out)


## The tile of an input without a name of its own (made if there is none).
func _input(name: String, number: int) -> int:
	for tile: Dictionary in tiles.values():
		if tile.kind == "input" and tile.name == name and tile.number == number and tile.var.is_empty():
			return tile.id
	var id := add_tile("input", "", Vector2i.ZERO, 0)
	tiles[id].name = name
	tiles[id].number = number
	tiles[id].order = -2000 + id
	return id


## Puts a value (a tile {tile} or a number {lit}) into a node.
func _put(id: int, node: int, value: Dictionary) -> void:
	_grow(tiles[id], node + 1)
	if value.has("tile"):
		tiles[id].links[node] = value.tile
	else:
		tiles[id].args[node] = value.lit


func _op(op: String, values: Array) -> Dictionary:
	var id := add_tile("op", op, Vector2i.ZERO, _scope)
	tiles[id].order = _order
	for i in values.size():
		_put(id, i, values[i])
	return {"tile": id}


## A statement read into tiles. `ctx`: {stop (whether the loop being read has stopped by now: false,
## true or a value that says), reach (the ifs it is in, inside its loop or the program: [[condition,
## true in its first branch]]), loop (whether it is inside a loop)}.
func _statement(statement: Dictionary, env: Dictionary, outs: Dictionary, ctx: Dictionary) -> bool:
	_order += 2
	if ctx.stop is bool and ctx.stop:
		return true   # after a break: never done
	if ctx.stop is Dictionary:
		return _guarded(statement, env, outs, ctx)
	match statement.t:
		"let":
			if _escaping.has(statement.name):
				return _assign(statement.name, "=", statement.e, env)
			var mark := _next_id
			var value: Variant = _expression(statement.e, env)
			if value == null:
				return false
			var id := _named(value, statement.name, mark)
			env[statement.name] = {"tile": id}
			_owner = id
		"keep":
			if ctx.loop:
				problem = "A keep inside a while loop can't be shown as tiles: move it before the loop, or edit the program in the Code tab."
				return false
			var start: Variant = _expression(statement.e, env)
			if start == null:
				return false
			var id := _memory(statement.name) if _kept_inside.has(statement.name) else add_tile("memory", "", Vector2i.ZERO, 0)
			tiles[id].name = statement.name
			tiles[id].order = _order
			_put(id, 0, start)
			if not (ctx.reach as Array).is_empty():   # inside an if: it starts the first time it gets there
				_put(id, 3, _reach_value(ctx.reach))
			env[statement.name] = {"tile": id}
			_owner = id
		"set":
			return _assign(statement.name, statement.op, statement.e, env)
		"output":
			var value: Variant = _expression(statement.e, env)
			if value == null:
				return false
			outs[statement.name] = {"value": value, "set": true}
			_owner = _open_output(_scope, statement.name)
			tiles[_owner].order = _order   # set where it was set last
		"if":
			var owner_before := _owner
			if not _branch(statement, 0, env, outs, ctx):
				return false
			if owner_before != 0:
				_owner = owner_before
		"while":
			return _loop(statement, env, outs, ctx)
		"break":
			ctx.stop = true
	return true


func _assign(name: String, op: String, e: Dictionary, env: Dictionary) -> bool:
	var value: Variant = _expression(e, env)
	if value == null or not env.has(name):
		problem = "\"%s\" is used before it is made." % name if problem.is_empty() else problem
		return false
	if op != "=":
		value = _op(op.left(1), [env[name], value])
	env[name] = value
	_set_orders[name] = _order
	var memory := _memory(name)
	_owner = memory if memory != 0 else int(value.get("tile", 0))
	return true


## A statement after a break that may have happened: it takes place only where the loop didn't stop.
func _guarded(statement: Dictionary, env: Dictionary, outs: Dictionary, ctx: Dictionary) -> bool:
	var stop: Dictionary = ctx.stop
	var env_a := env.duplicate()
	var outs_a := outs.duplicate(true)
	var env_b := env.duplicate()
	var outs_b := outs.duplicate(true)
	var ctx_b := {"stop": false, "reach": ctx.reach + [[stop, false]], "loop": ctx.loop}
	var mark := _next_id
	if not _statement(statement, env_b, outs_b, ctx_b):
		return false
	_merge(stop, env, env_a, env_b, outs, outs_a, outs_b, Vector2i(_next_id, mark))
	for name: String in env_b:   # made by it: what follows takes it only where it took place too
		if not env.has(name):
			env[name] = env_b[name]
	ctx.stop = _either(stop, true, ctx_b.stop)
	return true


## The tile a let gives a name to: the value's own tile if it has no name yet and was made for this
## let (from tile `mark` on: not the value a variable was set to), else a new one.
func _named(value: Dictionary, name: String, mark: int) -> int:
	if value.has("tile"):
		var tile: Dictionary = tiles[value.tile]
		if tile.kind == "input" and tile.var.is_empty() and int(_inputs_read.get(tile.id, _order)) != _order:   # read before: one of its own
			var own := add_tile("input", "", Vector2i.ZERO, 0)
			tiles[own].name = tile.name
			tiles[own].number = tile.number
			tiles[own].var = name
			tiles[own].order = _order
			return own
		if tile.var.is_empty() and (tile.kind == "input" or (tile.kind in ["op", "number"] and tile.id >= mark)):
			tile.var = name
			if tile.kind == "input":   # (its let is written where it was)
				tile.order = _order
			return tile.id
		var same := _op("same", [value])
		tiles[same.tile].var = name
		return same.tile
	var id := add_tile("number", "", Vector2i.ZERO, _scope)
	tiles[id].value = value.lit
	tiles[id].var = name
	tiles[id].order = _order
	return id


func _memory(name: String) -> int:
	for tile: Dictionary in tiles.values():
		if tile.kind == "memory" and tile.name == name and tile.in == 0:
			return tile.id
	return 0


## The output tile being set in a part of the program (made when it is first set).
func _open_output(scope: int, name: String, order := -1) -> int:
	var key := "%d/%s" % [scope, name]
	if _open_outs.has(key) and tiles.has(_open_outs[key]):
		return _open_outs[key]
	var id := add_tile("output", "", Vector2i.ZERO, scope)
	tiles[id].name = name
	tiles[id].order = order if order >= 0 else _order
	_open_outs[key] = id
	return id


## What an output is set to in a part of the program ({value, set}), into its tile, which is then done
## with; only where the ifs of `reach` go the way they say.
func _close_output(scope: int, name: String, entry: Dictionary, reach: Array, order := -1) -> void:
	var key := "%d/%s" % [scope, name]
	var when: Variant = entry.set
	if when is bool and when == false:
		if _open_outs.has(key) and tiles.has(_open_outs[key]) and not _has(tiles[_open_outs[key]], 0):
			remove(_open_outs[key])
		_open_outs.erase(key)
		return
	var id := _open_output(scope, name, order)
	_open_outs.erase(key)
	_put(id, 0, entry.value)
	if not reach.is_empty():
		var there := _reach_value(reach)
		when = there if when is bool else _op("and", [there, when])
	if when is Dictionary:
		_put(id, 1, when)


## Whether the ifs of `reach` go the way they say, as a value.
func _reach_value(reach: Array) -> Dictionary:
	var out := {}
	for one: Array in reach:
		var value: Dictionary = one[0] if one[1] else _op("not", [one[0]])
		out = value if out.is_empty() else _op("and", [out, value])
	return out


## if / else if / else from branch `i` on: each value the branches give differently becomes a choice.
func _branch(statement: Dictionary, i: int, env: Dictionary, outs: Dictionary, ctx: Dictionary) -> bool:
	var branch: Array = statement.branches[i]
	var condition: Variant = _expression(branch[0], env)
	if condition == null:
		return false
	var env_a := env.duplicate()
	var outs_a := outs.duplicate(true)
	var ctx_a := {"stop": false, "reach": ctx.reach + [[condition, true]], "loop": ctx.loop}
	var mark_a := _next_id
	for one: Dictionary in branch[1]:
		if not _statement(one, env_a, outs_a, ctx_a):
			return false
	var env_b := env.duplicate()
	var outs_b := outs.duplicate(true)
	var ctx_b := {"stop": false, "reach": ctx.reach + [[condition, false]], "loop": ctx.loop}
	var mark_b := _next_id
	if i + 1 < (statement.branches as Array).size():
		if not _branch(statement, i + 1, env_b, outs_b, ctx_b):
			return false
	elif statement.otherwise != null:
		for one: Dictionary in statement.otherwise:
			if not _statement(one, env_b, outs_b, ctx_b):
				return false
	_merge(condition, env, env_a, env_b, outs, outs_a, outs_b, Vector2i(mark_a, mark_b))
	ctx.stop = _either(condition, ctx_a.stop, ctx_b.stop)
	return true


## After two ways the program can go (`a` where `condition` is on): each value they leave
## differently becomes a choice. `marks`: the first tile made by each way.
func _merge(condition: Dictionary, env: Dictionary, env_a: Dictionary, env_b: Dictionary, outs: Dictionary, outs_a: Dictionary, outs_b: Dictionary, marks: Vector2i) -> void:
	for name: String in env:
		var a: Dictionary = env_a[name]
		var b: Dictionary = env_b[name]
		if a == b:
			env[name] = a
		elif _started_from(a, b, marks.x, marks.y):   # a loop that only runs that way: otherwise as it began
			env[name] = a
		elif _started_from(b, a, marks.y, _next_id):
			env[name] = b
		else:
			env[name] = _choose(condition, a, b)
			if _set_orders.has(name):   # where it was set last (for its let, or its set, in the code)
				tiles[env[name].tile].order = _set_orders[name]
	var unset := {"value": {"lit": "0"}, "set": false}
	var merged := {}
	for name: String in _union(outs_a.keys(), outs_b.keys()):
		var a: Dictionary = outs_a.get(name, unset)
		var b: Dictionary = outs_b.get(name, unset)
		var value: Dictionary = b.value if a.set is bool and a.set == false else a.value if b.set is bool and b.set == false else \
			a.value if a.value == b.value else _choose(condition, a.value, b.value)
		merged[name] = {"value": value, "set": _either(condition, a.set, b.set)}
	outs.clear()
	outs.merge(merged)


## Whether a value is a memory of a loop made from tile `low` on (before `high`) that started from `other`.
func _started_from(value: Dictionary, other: Dictionary, low: int, high: int) -> bool:
	if not value.has("tile") or int(value.tile) < low or int(value.tile) >= high:
		return false
	var tile: Dictionary = tiles.get(value.tile, {})
	if tile.is_empty() or tile.kind != "memory" or tile.in == 0:
		return false
	var start := {"tile": tile.links[0]} if tile.links[0] != 0 else {"lit": tile.args[0] if not String(tile.args[0]).is_empty() else "0"}
	return start == other


## A while loop: a frame with a memory for each variable it changes.
func _loop(statement: Dictionary, env: Dictionary, outs: Dictionary, ctx: Dictionary) -> bool:
	var parent := _scope
	var frame := add_tile("loop", "", Vector2i.ZERO, parent)
	tiles[frame].order = _order
	var changed := []
	_changed_names(statement.body, changed)
	var env_in := env.duplicate()
	var memories := {}
	for name: String in changed:
		if not env.has(name):
			continue
		var memory := add_tile("memory", "", Vector2i.ZERO, frame)
		tiles[memory].name = name
		tiles[memory].order = _order
		_put(memory, 0, env[name])
		env_in[name] = {"tile": memory}
		memories[name] = memory
	_scope = frame
	var inner := {"stop": false, "reach": [], "loop": true}
	var condition: Variant = _expression(statement.cond, env_in)
	if condition == null:
		return false
	if not (ctx.reach as Array).is_empty():   # inside an if: the loop runs only where it goes that way
		condition = _op("and", [_reach_value(ctx.reach), condition])
	if condition != {"lit": "true"}:
		_put(frame, 0, condition)
	var outs_in := {}
	for one: Dictionary in statement.body:
		if not _statement(one, env_in, outs_in, inner):
			return false
	if inner.stop is Dictionary:
		_put(frame, 1, inner.stop)
	elif inner.stop:
		_put(frame, 1, {"lit": "true"})
	for name: String in memories.keys():   # never changed after all (set to what it held): just its Start
		if env_in[name] == {"tile": memories[name]}:
			_replace_value(memories[name], env[name], [env_in, outs_in])
			remove(memories[name])
			memories.erase(name)
	for name: String in outs_in:   # (before the memories: a choice they would do without may be taken here too)
		_close_output(frame, name, outs_in[name], [])
	for name: String in memories:
		_set_memory(memories[name], env_in[name])
		if int(_set_orders.get(name, -1)) > int(tiles[frame].order):   # its set is written where it was
			tiles[memories[name]].set_at = _set_orders[name]
	for name: String in memories:   # (once all are linked: two may be set to one value)
		_simplify_memory(memories[name])
	_scope = parent
	# An output set in the loop (or a loop inside it): what it was set to before is set before the loop.
	var set_inside := outs_in.keys()
	for id: int in members(frame):
		if tiles[id].kind == "output" and not tiles[id].name in set_inside:
			set_inside.append(tiles[id].name)
	for name: String in set_inside:
		if outs.has(name):
			_close_output(parent, name, outs[name], ctx.reach, int(tiles[frame].order) - 1)
			outs.erase(name)
	for name: String in memories:
		env[name] = {"tile": memories[name]}
	_owner = frame
	return true


## Puts `value` wherever tile `id`'s value is taken: in nodes, and values kept in `kept` (dictionaries
## of values, or of {value, set}).
func _replace_value(id: int, value: Dictionary, kept: Array) -> void:
	for tile: Dictionary in tiles.values():
		for i in (tile.links as Array).size():
			if tile.links[i] == id:
				tile.links[i] = 0
				_put(tile.id, i, value)
	var old := {"tile": id}
	for one: Dictionary in kept:
		for key: Variant in one:
			if one[key] == old:
				one[key] = value
			elif one[key] is Dictionary:
				for part: String in ["value", "set"]:
					if (one[key] as Dictionary).get(part) is Dictionary and one[key][part] == old:
						one[key][part] = value


static func _union(a: Array, b: Array) -> Array:
	var out := a.duplicate()
	for one: Variant in b:
		if not one in out:
			out.append(one)
	return out


func _choose(condition: Dictionary, a: Dictionary, b: Dictionary) -> Dictionary:
	if a == b:
		return a
	return _op("choose", [condition, a, b])


## Whether something is set after an if: `a` where it is set by the branch taken, `b` by the other
## (true, false or a value that says).
func _either(condition: Dictionary, a: Variant, b: Variant) -> Variant:
	if typeof(a) == typeof(b) and a == b:
		return a
	if a is bool and b is bool:
		return condition if a else _op("not", [condition])
	if a is bool:
		return _op("or", [condition, b]) if a else _op("and", [_op("not", [condition]), b])
	if b is bool:
		return _op("or", [_op("not", [condition]), a]) if b else _op("and", [condition, a])
	return _choose(condition, a, b)


## The value of an expression: {tile: id} or {lit: text}; null if it can't be made.
func _expression(e: Dictionary, env: Dictionary) -> Variant:
	match e.t:
		"num", "word":
			return {"lit": e.text}
		"var":
			if not env.has(e.name):
				problem = "\"%s\" isn't known." % e.name
				return null
			return env[e.name]
		"input":
			var id := _input(e.get("name", ""), int(e.get("number", 0)))
			if not _inputs_read.has(id):
				_inputs_read[id] = _order
			return {"tile": id}
		"input_at":
			var at: Variant = _expression(e.a, env)
			return _op("input_at", [at]) if at != null else null
		"un":
			var a: Variant = _expression(e.a, env)
			if a == null:
				return null
			if e.op == "-" and a.has("lit") and LogicWords.is_number(a.lit) and not a.lit in ["pi", "true", "false"]:
				return {"lit": String(a.lit).substr(1) if String(a.lit).begins_with("-") else "-" + a.lit}
			return _op("neg" if e.op == "-" else "not", [a])
		"bin", "call":
			var values := []
			for one: Dictionary in ([e.a, e.b] if e.t == "bin" else e.args):
				var value: Variant = _expression(one, env)
				if value == null:
					return null
				values.append(value)
			return _op(e.op if e.t == "bin" else e.f, values)
	return null


func _finish(env: Dictionary, outs: Dictionary) -> void:
	for name: String in outs:
		_close_output(0, name, outs[name], [])
	for key: String in _open_outs:   # an output tile made where it was never set
		var id: int = _open_outs[key]
		if tiles.has(id) and not _has(tiles[id], 0):
			remove(id)
	_open_outs = {}
	var top := tiles.values().filter(func(tile: Dictionary) -> bool: return tile.kind == "memory" and tile.in == 0)
	for tile: Dictionary in top:
		_set_memory(tile.id, env.get(tile.name, {"tile": tile.id}))
		if _set_orders.has(tile.name):
			tile.set_at = _set_orders[tile.name]
	for tile: Dictionary in top:
		_simplify_memory(tile.id)


## A memory's New Value.
func _set_memory(id: int, value: Dictionary) -> void:
	if value != {"tile": id}:
		_put(id, 1, value)


## A memory set only sometimes: New Value and When instead of a choice with itself.
func _simplify_memory(id: int) -> void:
	var tile: Dictionary = tiles[id]
	if not _has(tile, 1):
		return
	var choice: Dictionary = tiles.get(tile.links[1], {})
	if choice.get("op", "") == "choose" and choice.var.is_empty() and users_of(choice.id).size() == 1:
		if choice.links[2] == tile.id or choice.links[1] == tile.id:
			var then_side := 1 if choice.links[2] == tile.id else 2
			tile.links[1] = choice.links[then_side]
			tile.args[1] = choice.args[then_side]
			var condition := {"tile": choice.links[0]} if choice.links[0] != 0 else {"lit": choice.args[0] if choice.args[0] != "" else "0"}
			var was := _scope
			_scope = choice.in
			_put(tile.id, 2, condition if then_side == 1 else _op("not", [condition]))
			_scope = was
			remove(choice.id)


## Comments before the first statement and after the last stay there; the others go with the tile
## of the statement they stand before (or on the line of).
func _place_comments(comments: Array[Dictionary], owners: Array) -> void:
	for comment in comments:
		var line: int = comment.line
		if owners.is_empty() or line < int(owners[0][0]):
			header.append(comment.text)
			continue
		var owner := 0
		for one: Array in owners:
			if line <= int(one[1]) and int(one[2]) != 0:
				owner = one[2]
				break
		if owner == 0 or not tiles.has(owner):
			footer.append(comment.text)
		else:
			tiles[owner].notes.append(comment.text)


# ------------------------------------------------------------------ to code

## The code of the tiles. Names the tiles that need one (auto) and drops names no longer needed.
func to_code() -> String:
	_name_tiles()
	_carried = {}
	_before = {}
	_reused = {}
	_inline = 0
	var list := _write_scope(0)
	var out := ""
	for line: String in header:
		out += "#" + line + "\n"
	out += LogicCode.code_of(list)
	for line: String in footer:
		out += "#" + line + "\n"
	return out


## Which tiles have a let of their own, and their names.
func _name_tiles() -> void:
	var users := {}
	for id: int in tiles:
		users[id] = 0
	for tile: Dictionary in tiles.values():
		for from: int in tile.links:
			if from != 0 and users.has(from):
				users[from] += 1
	_taken = {}
	for tile: Dictionary in tiles.values():
		if not tile.var.is_empty() and not tile.auto:
			_taken[tile.var] = true
		if tile.kind == "memory":
			_taken[tile.name] = true
	var needing := []
	for tile: Dictionary in tiles.values():
		var needs := false
		match tile.kind:
			"input":
				needs = not tile.var.is_empty() and not tile.auto
			"number":
				needs = (not tile.var.is_empty() and not tile.auto) or users[tile.id] == 0
			"op":
				needs = (not tile.var.is_empty() and not tile.auto) or users[tile.id] != 1
		if not needs and tile.auto:
			tile.var = ""
			tile.auto = false
		elif needs and tile.auto and not _taken.has(tile.var):
			_taken[tile.var] = true
		elif needs and (tile.var.is_empty() or tile.auto):
			tile.var = ""
			needing.append(tile)
	for tile: Dictionary in needing:
		tile.var = _free_name(String(LogicWords.of(tile.op if tile.kind == "op" else "number").get("noun", "value")), _taken)
		tile.auto = true
		_taken[tile.var] = true


## The statements of a part of the program: the program itself (0) or a loop's round.
func _write_scope(scope: int) -> Array:
	var units := _units(scope, false)
	var before := _constraints(units)
	_order_outputs(units, before)
	_reuse(units, before, scope)
	_split_starts(units, before)
	var ordered := _schedule(units, before)
	if ordered.size() < units.size():   # (sets that take each other some other way round: copies for all)
		units = _units(scope, true)
		before = _constraints(units)
		_order_outputs(units, before)
		_reuse(units, before, scope)
		_split_starts(units, before)
		ordered = _schedule(units, before)
		if ordered.size() < units.size():
			push_warning("LogicGraph: the statements can't be put in order.")
			ordered = units
	_carry_memories(ordered)
	var list := []
	for unit: Dictionary in ordered:
		var statement: Variant = _statement_of(unit)
		if statement is Array:
			list.append_array(statement)
		elif not (statement as Dictionary).is_empty():
			list.append(statement)
	return _merge_ifs(list)


## A loop's memory with a name of its own starts with a let of its own, just before the loop (or
## earlier, as such a let read again would be).
func _split_starts(units: Array, before: Dictionary) -> void:
	var defines := {}
	for i in units.size():
		match units[i].kind:
			"let", "keep":
				defines[units[i].tile] = i
			"copy":
				defines[-units[i].tile] = i
			"loop":
				for id: int in _memories_of(units[i].tile):
					defines[id] = i
	for i in units.size():
		if units[i].kind != "loop":
			continue
		for id: int in _memories_of(units[i].tile):
			if _reused.has(id):
				continue
			var reads := []
			_reads_of_node(tiles[id], 0, reads)
			var k := units.size()
			units.append({"kind": "start", "tile": id, "order": int(units[i].order) - 1, "reads": reads})
			before[k] = []
			for read: int in reads:
				if defines.has(read):
					before[k].append(defines[read])
			before[i].append(k)
			for j in units.size():
				if units[j].kind == "set" and units[j].tile in reads:
					before[j].append(k)


## The statements of a part, each with what it takes by name. A memory set from another that is set
## too, where that one is set from it in turn (a = b, b = a), and a memory Stop takes: a copy of what
## it held, made before the sets, so the order they come in doesn't matter (`all`: for every set).
func _units(scope: int, all: bool) -> Array:
	var units := []   # {kind ("let", "keep", "out", "set", "loop", "stop", "copy"), tile, reads (tile ids it takes by name), order}
	for tile: Dictionary in tiles.values():
		if tile.in != scope:
			continue
		match tile.kind:
			"memory":
				if scope == 0:
					units.append({"kind": "keep", "tile": tile.id, "order": tile.order})
				if _has(tile, 1):
					units.append({"kind": "set", "tile": tile.id, "order": int(tile.get("set_at", 10000000 + int(tile.order)))})
			"output":
				units.append({"kind": "out", "tile": tile.id, "order": tile.order})
			"loop":
				units.append({"kind": "loop", "tile": tile.id, "order": tile.order})
			_:
				if not tile.var.is_empty():
					units.append({"kind": "let", "tile": tile.id, "order": tile.order})
	if scope != 0 and _has(tiles[scope], 1):
		units.append({"kind": "stop", "tile": scope, "order": 1 << 50})
	for unit: Dictionary in units:
		unit.reads = _reads(unit)
	var set_ids := {}
	for unit: Dictionary in units:
		if unit.kind == "set":
			set_ids[unit.tile] = true
	var set_reads := {}   # memory -> the memories set here that its set takes
	for unit: Dictionary in units:
		if unit.kind == "set":
			set_reads[unit.tile] = (unit.reads as Array).filter(func(read: int) -> bool: return read != unit.tile and set_ids.has(read))
	for unit: Dictionary in units.duplicate():
		if not unit.kind in ["set", "stop"]:
			continue
		for read: int in unit.reads.duplicate():
			if (read != unit.tile or unit.kind == "stop") and set_ids.has(read) and tiles[read].kind == "memory" \
					and (all or unit.kind == "stop" or _reaches(set_reads, read, unit.tile)):
				if not _before.has(read):
					_before[read] = _free_name(tiles[read].name + "_before", _taken)
					_taken[_before[read]] = true
					units.append({"kind": "copy", "tile": read, "order": tiles[read].order, "reads": [read]})
				unit.reads.erase(read)
				unit.reads.append(-read)   # its copy
	return units


## Whether `to` can be reached from `from` in a graph (id -> [ids]).
static func _reaches(graph: Dictionary, from: int, to: int) -> bool:
	var seen := {}
	var open: Array[int] = [from]
	while not open.is_empty():
		var at: int = open.pop_back()
		if at == to:
			return true
		if seen.has(at):
			continue
		seen[at] = true
		for one: int in graph.get(at, []):
			open.append(one)
	return false


func _free_name(noun: String, taken: Dictionary) -> String:
	var functions := {}
	for function: Dictionary in UnpProgram.get_functions():
		functions[function.name] = true
	var name := noun
	var n := 2
	while taken.has(name) or name in LogicCode.WORDS or functions.has(name):
		name = "%s_%d" % [noun, n]
		n += 1
	return name


## The tiles a statement takes by name (with a let of their own, or memories).
func _reads(unit: Dictionary) -> Array:
	var tile: Dictionary = tiles[unit.tile]
	var out := []
	match unit.kind:
		"keep":
			_reads_of_node(tile, 0, out)
			_reads_of_node(tile, 3, out)
		"set":
			_reads_of_node(tile, 1, out)
			_reads_of_node(tile, 2, out)
		"out":
			_reads_of_node(tile, 0, out)
			_reads_of_node(tile, 1, out)
		"let":
			for i in (tile.links as Array).size():
				_reads_of_node(tile, i, out)
		"stop":
			_reads_of_node(tile, 1, out)
		"loop":
			out = _loop_reads(tile.id)
	return out


## What a loop takes by name from outside it: what all its tiles take (not counting the Start of
## memory `skip`).
func _loop_reads(frame: int, skip := 0) -> Array:
	var out := []
	for tile: Dictionary in tiles.values():
		if tile.id != frame and not _within(tile.in, frame):
			continue
		var count: int = (tile.links as Array).size() if not (tile.kind == "memory" and tile.in != 0) else mini(3, (tile.links as Array).size())
		for i in count:
			if tile.id != skip or i != 0:
				_reads_of_node(tile, i, out)
	return out.filter(func(id: int) -> bool: return not tiles.has(id) or (id != frame and not _within(tiles[id].in, frame)))


func _reads_of_node(tile: Dictionary, node: int, out: Array) -> void:
	if node >= (tile.links as Array).size() or tile.links[node] == 0 or not tiles.has(tile.links[node]):
		return
	var from: Dictionary = tiles[tile.links[node]]
	if not from.var.is_empty() or from.kind == "memory":
		if not from.id in out:
			out.append(from.id)
		return
	for i in (from.links as Array).size():
		_reads_of_node(from, i, out)


## What must come before what: unit index -> indices. What a statement takes comes before it, a
## memory is set after all that reads it, Stop comes last.
func _constraints(units: Array) -> Dictionary:
	var before := {}
	var defines := {}  # tile id -> unit index of its let, keep or loop
	for i in units.size():
		before[i] = []
		match units[i].kind:
			"let", "keep":
				defines[units[i].tile] = i
			"copy":
				defines[-units[i].tile] = i
			"loop":
				for id: int in _memories_of(units[i].tile):
					defines[id] = i
	for i in units.size():
		for read: int in units[i].reads:
			if defines.has(read) and defines[read] != i:
				before[i].append(defines[read])
	for j in units.size():
		if units[j].kind == "stop":
			for i in units.size():
				if i != j:
					before[j].append(i)
		if units[j].kind != "set":
			continue
		if defines.has(units[j].tile):
			before[j].append(defines[units[j].tile])
		for i in units.size():
			if i != j and units[j].tile in units[i].reads and not (units[i].kind == "keep" and units[i].tile == units[j].tile):
				before[j].append(i)
			if i != j and units[i].kind == "copy" and units[i].tile == units[j].tile:
				before[j].append(i)
	return before


## Whether unit `a` has to come after unit `b` (by what comes before what).
static func _requires(before: Dictionary, a: int, b: int) -> bool:
	var seen := {}
	var open: Array[int] = [a]
	while not open.is_empty():
		var at: int = open.pop_back()
		if at == b:
			return true
		if seen.has(at):
			continue
		seen[at] = true
		for one: int in before[at]:
			open.append(one)
	return false


## Outputs of the same name are set in the order the code had them (where what they take allows).
func _order_outputs(units: Array, before: Dictionary) -> void:
	var names := []
	for unit: Dictionary in units:
		var set := []
		if unit.kind == "out":
			set = [tiles[unit.tile].name]
		elif unit.kind == "loop":
			for id: int in members(unit.tile):
				if tiles[id].kind == "output" and not tiles[id].name in set:
					set.append(tiles[id].name)
		names.append(set)
	for i in units.size():
		for name: String in names[i]:
			for j in units.size():
				if i != j and name in names[j] and int(units[i].order) < int(units[j].order) and not i in before[j] and not _requires(before, i, j):
					before[j].append(i)


## A loop's memory named as a variable of this part (as made from code: the variable the loop
## changes) goes on under that name, set to its Start before the loop, where nothing takes what the
## variable held once the loop has begun; else it gets a name of its own. A memory of this part whose
## name is used so is set last, after the loops.
func _reuse(units: Array, before: Dictionary, scope: int) -> void:
	var holders := {}   # name -> the tile whose value the variable holds, so far
	var sets := {}      # memory id -> its set
	for tile: Dictionary in tiles.values():
		if tile.in == scope and tile.kind != "loop" and not _name_of(tile).is_empty():
			holders[_name_of(tile)] = tile.id
	for i in units.size():
		if units[i].kind == "set":
			sets[units[i].tile] = i
	var loops := range(units.size()).filter(func(i: int) -> bool: return units[i].kind == "loop")
	loops.sort_custom(func(a: int, b: int) -> bool: return int(units[a].order) < int(units[b].order))
	var roots := {}     # name -> the first tile that held it
	for i: int in loops:
		for id: int in _memories_of(units[i].tile):
			var memory: Dictionary = tiles[id]
			var held: int = holders.get(memory.name, 0)
			var root: int = roots.get(memory.name, held)
			var fits := held != 0 and held != id and tiles.has(held) and not held in _loop_reads(units[i].tile, id)
			var root_set := -1
			if fits and tiles[root].kind == "memory" and tiles[root].in == scope:   # held on: set to what the name ends up with
				fits = _has(tiles[root], 1) and not _has(tiles[root], 2) and sets.has(root)
				root_set = sets.get(root, -1)
			var edges := []
			if fits:
				for k in units.size():
					if k == i or not held in units[k].reads:
						continue
					if _requires(before, k, i):
						fits = false
						break
					edges.append(k)
			if fits:
				var count: int = (before[i] as Array).size()
				before[i].append_array(edges)
				# The variable set again after the loop: once all that takes the memory under its name is done.
				var readers := [i]
				if root_set >= 0:
					for k in units.size():
						if k != root_set and id in units[k].reads:
							readers.append(k)
				if root_set >= 0 and readers.any(func(k: int) -> bool: return _requires(before, k, root_set)):
					before[i] = (before[i] as Array).slice(0, count)
					fits = false
				elif root_set >= 0:
					before[root_set].append_array(readers)
			if fits:
				_reused[id] = held
				holders[memory.name] = id
				roots[memory.name] = root
			elif _name_taken(memory.name, id):
				memory.name = _free_name(memory.name, _taken)
				_taken[memory.name] = true


func _name_of(tile: Dictionary) -> String:
	return tile.name if tile.kind == "memory" else tile.var


func _name_taken(name: String, except: int) -> bool:
	for tile: Dictionary in tiles.values():
		if tile.id != except and _name_of(tile) == name:
			return true
	return false


## In an order that works (`before`), otherwise as the code had them (`order`).
func _schedule(units: Array, before: Dictionary) -> Array:
	var done := {}
	var out := []
	while out.size() < units.size():
		var best := -1
		for i in units.size():
			if done.has(i):
				continue
			if (before[i] as Array).all(func(k: int) -> bool: return done.has(k)):
				if best < 0 or int(units[i].order) < int(units[best].order):
					best = i
		if best < 0:   # can't be put in order (fewer are given back)
			break
		done[best] = true
		out.append(units[best])
	return out


## A memory whose new value is worked out by a let of its own after everything that reads it is
## set right there under its own name (now = now + ...), as one would write it.
func _carry_memories(ordered: Array) -> void:
	for j in ordered.size():
		var unit: Dictionary = ordered[j]
		if unit.kind != "set":
			continue
		var memory: Dictionary = tiles[unit.tile]
		var value: Dictionary = tiles.get(memory.links[1], {})
		if memory.links[2] != 0 or memory.args[2] != "" or value.is_empty() or value.kind != "op" or not value.auto:
			continue
		var at := -1
		for i in ordered.size():
			if ordered[i].kind == "let" and ordered[i].tile == value.id:
				at = i
		if at < 0:
			continue
		var fits := true
		for i in range(at + 1, ordered.size()):
			if i != j and memory.id in ordered[i].reads:
				fits = false
		if fits and not _before.has(memory.id):
			ordered[at].kind = "carry"
			ordered[at].memory = memory.id
			_carried[value.id] = memory.name
			unit.kind = "none"


func _statement_of(unit: Dictionary) -> Variant:
	var tile: Dictionary = tiles[unit.tile]
	var out := {}
	match unit.kind:
		"let":
			out = {"t": "let", "name": tile.var, "e": _definition(tile)}
		"keep":
			out = {"t": "keep", "name": tile.name, "e": _node_expression(tile, 0)}
			if _has(tile, 3):   # Start When: it starts the first time that is on
				out = {"t": "if", "branches": [[_node_expression(tile, 3), [out]]], "otherwise": null}
		"set":
			_snapshots = true
			out = _assignment(tile, tile.links[1], _node_expression(tile, 1))
			if out.t == "set" and out.op == "=" and out.e == {"t": "var", "name": tile.name}:
				_snapshots = false
				return {}   # to what it holds already (what a loop under its name ended with)
			if tile.links[2] != 0 or tile.args[2] != "":
				out = {"t": "if", "branches": [[_node_expression(tile, 2), [out]]], "otherwise": null}
			_snapshots = false
		"copy":
			out = {"t": "let", "name": _before[tile.id], "e": {"t": "var", "name": tile.name}}
		"carry":
			out = _assignment(tiles[unit.memory], tile.id, _definition(tile))   # its own working out, by what it takes
		"out":
			out = _output_of(tile)
		"loop":
			return _loop_statements(tile)
		"start":
			return {"t": "let", "name": tile.name, "e": _node_expression(tile, 0)}
		"stop":
			_snapshots = true
			var e := _node_expression(tile, 1)
			_snapshots = false
			if e.t == "num" and float(e.text) == 0.0 or e == {"t": "word", "text": "false"}:
				return {}
			if e.t == "num" or e == {"t": "word", "text": "true"} or e == {"t": "word", "text": "pi"}:
				return {"t": "break"}
			return {"t": "if", "branches": [[e, [{"t": "break"}]]], "otherwise": null}
		"none":
			return {}
	if unit.kind in ["let", "keep", "out"] and not (tile.notes as Array).is_empty():
		out.notes = tile.notes
	return out


## A loop: its memories that go on under the name of a variable set to their Start where that differs
## (those with a name of their own have a let of their own), then while and its round.
func _loop_statements(frame: Dictionary) -> Array:
	var out := []
	for id: int in _memories_of(frame.id):
		var memory: Dictionary = tiles[id]
		if _reused.has(id) and (memory.links[0] != _reused[id] or not _has(memory, 0)):
			var start := _set_of(memory.name, _node_expression(memory, 0), memory.links[0])
			if start.op != "=" or start.e != {"t": "var", "name": memory.name}:
				out.append(start)
	# By name: none takes what another sets (_reuse), so the order is free; this way it stays the same.
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name < b.name)
	var was := _inline
	_inline = frame.id
	var condition: Dictionary = _node_expression(frame, 0) if _has(frame, 0) else {"t": "word", "text": "true"}
	_inline = was
	out.append({"t": "while", "cond": condition, "body": _write_scope(frame.id)})
	if not (frame.notes as Array).is_empty():
		out[0].notes = frame.notes
	return out


## A memory set to a value: as an if / else if where the value is a choice that, in the end, leaves the
## memory as it was (if on { n += 1 }); else as one line.
func _assignment(memory: Dictionary, value_id: int, e: Dictionary) -> Dictionary:
	var value: Dictionary = tiles.get(value_id, {})
	if value.get("op", "") == "choose" and (value.var.is_empty() or _carried.has(value_id)):
		if value.links[1] == memory.id and value.links[2] != memory.id:   # as it was where on: if not on
			var condition := _node_expression(value, 0)
			var negated: Dictionary = condition.a if condition.t == "un" and condition.op == "not" else {"t": "un", "op": "not", "a": condition}
			return {"t": "if", "branches": [[negated, [_assignment(memory, value.links[2], _node_expression(value, 2))]]], "otherwise": null}
		var branches := []
		var at := value
		while true:
			if at.links[1] == memory.id:   # leaves it as it was in the middle: not as an if
				break
			branches.append([_node_expression(at, 0), [_assignment(memory, at.links[1], _node_expression(at, 1))]])
			if at.links[2] == memory.id:
				return {"t": "if", "branches": branches, "otherwise": null}
			var rest: Dictionary = tiles.get(at.links[2], {})
			if rest.get("op", "") != "choose" or not rest.var.is_empty():
				break
			at = rest
	return _set_of(memory.name, e, value_id)


## name = value, or name += b where the value is name + b (also -, *, /).
func _set_of(name: String, e: Dictionary, value_id: int) -> Dictionary:
	if e.t == "bin" and e.op in ["+", "-", "*", "/"] and e.a.t == "var" and e.a.name == name:
		var value: Dictionary = tiles.get(value_id, {})
		var first: Dictionary = tiles.get(value.links[0], {}) if not value.is_empty() and not (value.links as Array).is_empty() else {}
		if not first.is_empty() and (first.kind == "memory" or _name_of(first) == name):
			return {"t": "set", "name": name, "op": e.op + "=", "e": e.b}
	return {"t": "set", "name": name, "op": "=", "e": e}


## An output's statement: if / else if / else where its value is a choice used nowhere else.
func _output_of(tile: Dictionary) -> Dictionary:
	var when: bool = tile.links[1] != 0 or tile.args[1] != ""
	var value: Dictionary = tiles.get(tile.links[0], {})
	if not when and _two_ways(value):
		var branches := []
		while _two_ways(value):
			branches.append([_node_expression(value, 0), [{"t": "output", "name": tile.name, "e": _node_expression(value, 1)}]])
			var rest: Dictionary = tiles.get(value.links[2], {})
			if not _two_ways(rest):
				return {"t": "if", "branches": branches, "otherwise": [{"t": "output", "name": tile.name, "e": _node_expression(value, 2)}]}
			value = rest
	var out := {"t": "output", "name": tile.name, "e": _node_expression(tile, 0)}
	if when:
		return {"t": "if", "branches": [[_node_expression(tile, 1), [out]]], "otherwise": null}
	return out


## Whether a tile is a choice without a name of its own between two different values.
static func _two_ways(tile: Dictionary) -> bool:
	return tile.get("op", "") == "choose" and tile.var.is_empty() and \
		(tile.links[1] != tile.links[2] or tile.args[1] != tile.args[2])


## if blocks one after another with the same condition (and nothing else) become one, where the
## condition is a name (written out, it would be one tile taken by both, read again: named then).
static func _merge_ifs(list: Array) -> Array:
	var out := []
	for one: Dictionary in list:
		if not out.is_empty() and one.t == "if" and out[-1].t == "if" and one.otherwise == null and out[-1].otherwise == null \
				and (one.branches as Array).size() == 1 and (out[-1].branches as Array).size() == 1 and not one.has("notes") \
				and one.branches[0][0].t in ["var", "word", "num"] \
				and LogicCode.text_of(one.branches[0][0]) == LogicCode.text_of(out[-1].branches[0][0]):
			out[-1].branches[0][1].append_array(one.branches[0][1])
		else:
			out.append(one)
	return out


## The expression of a value as taken in a node.
func _node_expression(tile: Dictionary, node: int) -> Dictionary:
	if node < (tile.links as Array).size() and tile.links[node] != 0 and tiles.has(tile.links[node]):
		return _value_expression(tiles[tile.links[node]])
	var text: String = tile.args[node] if node < (tile.args as Array).size() else ""
	return _literal(text)


static func _literal(text: String) -> Dictionary:
	if text in ["pi", "true", "false"]:
		return {"t": "word", "text": text}
	return {"t": "num", "text": text if LogicWords.is_number(text) else "0"}


## A tile's value where it is taken: by its name if it has one, else written out.
func _value_expression(tile: Dictionary) -> Dictionary:
	if _inline != 0 and tile.kind != "memory" and not tile.var.is_empty() and _within(tile.in, _inline):
		return _definition(tile)   # in a loop's While: what is named in its round isn't there yet
	if _carried.has(tile.id):   # set under the memory's name: what takes it from there takes the memory
		return {"t": "var", "name": _carried[tile.id]}
	if tile.kind == "memory":
		return {"t": "var", "name": _before[tile.id] if _snapshots and _before.has(tile.id) else tile.name}
	if not tile.var.is_empty():
		return {"t": "var", "name": tile.var}
	return _definition(tile)


## What a tile works out, written out.
func _definition(tile: Dictionary) -> Dictionary:
	match tile.kind:
		"input":
			return {"t": "input", "number": tile.number} if tile.number > 0 else {"t": "input", "name": tile.name}
		"number":
			return _literal(tile.value)
		"memory":
			return {"t": "var", "name": tile.name}
	var op: String = tile.op
	var args := []
	var count := maxi((tile.links as Array).size(), int(command_of(tile).get("least", 0)))
	for i in count:
		args.append(_node_expression(tile, i))
	if LogicWords.OPERATORS.has(op):
		if op == "neg":
			return {"t": "un", "op": "-", "a": args[0]}
		if op == "not":
			return {"t": "un", "op": "not", "a": args[0]}
		return {"t": "bin", "op": op, "a": args[0], "b": args[1]}
	match op:
		"same":
			return args[0]
		"input_at":
			return {"t": "input_at", "a": args[0]}
	return {"t": "call", "f": op, "args": args}


# ------------------------------------------------------------------ where tiles are

## A name for a tile that stays the same when the code is read again: what it is and where its value
## goes. Positions are kept by it (layout()).
func signature(id: int) -> String:
	return _signature_with(id, _users_map(), {}, 0)


## Which tiles take each tile's value: id -> [[tile id, node], ...] (the first by id).
func _users_map() -> Dictionary:
	var out := {}
	var ids := tiles.keys()
	ids.sort()
	for id: int in ids:
		var tile: Dictionary = tiles[id]
		for i in (tile.links as Array).size():
			if tile.links[i] != 0:
				if not out.has(tile.links[i]):
					out[tile.links[i]] = []
				out[tile.links[i]].append([id, i])
	return out


## A tile with a name in the code by its name; another by what it is and the signature of the first
## tile that takes it. A loop by where it is among the loops of its part of the program.
func _signature_with(id: int, users_map: Dictionary, memo: Dictionary, depth: int) -> String:
	if memo.has(id):
		return memo[id]
	var tile: Dictionary = tiles.get(id, {})
	if tile.is_empty():
		return ""
	var out := ""
	match tile.kind:
		"input":
			out = "in:%s#%d" % [tile.name, tile.number] + _input_tag(tile)
		"output":
			out = "out:" + tile.name + _part_tag(tile) + _repeat_tag(tile)
		"memory":
			out = "mem:" + tile.name + _part_tag(tile)
		"loop":
			out = "loop" + _frame_tag(tile)
		_:
			if not tile.var.is_empty() and not tile.auto:   # (a made-up name comes and goes: by where its value goes)
				out = "var:" + tile.var
			else:
				var users: Array = users_map.get(id, [])
				if users.is_empty() or depth > 40:
					out = "free:%s:%d" % [tile.op, id]
				else:
					out = "%s@%s/%d" % [tile.op if tile.kind == "op" else tile.kind, _signature_with(users[0][0], users_map, memo, depth + 1), users[0][1]]
	memo[id] = out
	return out


## For an input with more than one tile: which this is ("" for the first with a name, or the one
## without a name where none has one).
func _input_tag(tile: Dictionary) -> String:
	var first := {}
	var others := 0
	for other: Dictionary in tiles.values():
		if other.kind == "input" and other.name == tile.name and other.number == tile.number:
			others += 1
			if not other.var.is_empty() and (first.is_empty() or int(other.order) < int(first.order)):
				first = other
	if others == 1 or tile == first:
		return ""
	if not tile.var.is_empty():
		return "=" + tile.var
	return "/2" if not first.is_empty() else ""


func _part_tag(tile: Dictionary) -> String:
	return "@loop" + _frame_tag(tiles[tile.in]) if tile.in != 0 and tiles.has(tile.in) else ""


## A loop by where it is: the loops around it, and its place among those of its part, by order.
func _frame_tag(frame: Dictionary) -> String:
	var siblings := []
	for other: Dictionary in tiles.values():
		if other.kind == "loop" and other.in == frame.in:
			siblings.append(other.id)
	siblings.sort_custom(func(a: int, b: int) -> bool: return int(tiles[a].order) < int(tiles[b].order) or (tiles[a].order == tiles[b].order and a < b))
	var parent := _frame_tag(tiles[frame.in]) if frame.in != 0 and tiles.has(frame.in) else ""
	return "%s/%d" % [parent, siblings.find(frame.id) + 1]


## For an output set in several places of one part: which of them it is ("" for the first).
func _repeat_tag(tile: Dictionary) -> String:
	var earlier := 0
	for other: Dictionary in tiles.values():
		if other.kind == "output" and other.name == tile.name and other.in == tile.in and \
				(int(other.order) < int(tile.order) or (other.order == tile.order and other.id < tile.id)):
			earlier += 1
	return "#%d" % (earlier + 1) if earlier > 0 else ""


## Where each tile is: signature -> [x, y] ([x, y, width, height in slots] for a loop).
func layout() -> Dictionary:
	var out := {}
	var users_map := _users_map()
	var memo := {}
	for id: int in tiles:
		var tile: Dictionary = tiles[id]
		var at: Vector2i = tile.at
		var size: Vector2i = tile.size
		out[_signature_with(id, users_map, memo, 0)] = [at.x, at.y, size.x, size.y] if tile.kind == "loop" else [at.x, at.y]
	return out


## Puts tiles where `kept` says (from layout()), each in its slot; the others where they fit (lay_out()).
## A loop that isn't in `kept` (or no longer fits there) lays all out anew.
func place(kept: Dictionary) -> void:
	var placed := {}
	var users_map := _users_map()
	var memo := {}
	var frames := tiles.values().filter(func(tile: Dictionary) -> bool: return tile.kind == "loop")
	frames.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return depth_of(a.id) < depth_of(b.id))
	for frame: Dictionary in frames:
		var at: Variant = kept.get(_signature_with(frame.id, users_map, memo, 0))
		if not at is Array or (at as Array).size() != 4:
			continue
		var was: Vector2i = frame.at
		var size: Vector2i = frame.size
		frame.at = at_of(slot_of(Vector2i(int(at[0]), int(at[1]))))
		frame.size = Vector2i(clampi(int(at[2]), LEAST_LOOP.x, SLOTS.x), clampi(int(at[3]), LEAST_LOOP.y, SLOTS.y))
		if _frame_fits(frame, placed):
			placed[frame.id] = true
		else:
			frame.at = was
			frame.size = size
	if placed.size() < frames.size():
		lay_out()
		return
	var taken := {}
	for frame: Dictionary in frames:
		take_slots(slot_of(frame.at), taken)
	for id: int in tiles:
		var tile: Dictionary = tiles[id]
		if tile.kind == "loop":
			continue
		var at: Variant = kept.get(_signature_with(id, users_map, memo, 0))
		if at is Array and (at as Array).size() == 2:
			var slot := slot_of(Vector2i(int(at[0]), int(at[1])))
			if not fits_at(slot, taken, tile.in):
				continue   # over another (an old layout), or out of its loop: laid out anew
			tile.at = at_of(slot)
			take_slots(slot, taken)
			placed[id] = true
	lay_out(placed)


## How many loops a loop is inside (0 for one in the program itself).
func depth_of(scope: int) -> int:
	var out := 0
	var at := parent_of(scope)
	while at != 0 and out < 100:
		out += 1
		at = parent_of(at)
	return out


## Whether a loop's frame where it is now fits with those `placed`: in its own part, apart from the rest.
func _frame_fits(frame: Dictionary, placed: Dictionary) -> bool:
	var rect := frame_rect(frame)
	if rect.position.x < 0 or rect.position.y < 0 or rect.end.x > SLOTS.x or rect.end.y > SLOTS.y:
		return false
	for id: int in placed:
		var other := frame_rect(tiles[id])
		if _within(frame.id, id):
			if not other.encloses(rect) or rect.intersects(heading_rect(tiles[id])):
				return false
		elif other.intersects(rect):
			return false
	return frame.in == 0 or placed.has(frame.in)


## The slot a cell is in (the nearest one), where a tile there stays on the board.
static func slot_of(at: Vector2i) -> Vector2i:
	var slot := Vector2i(roundi(float(at.x) / STEP.x), roundi(float(at.y) / STEP.y))
	return slot.clamp(Vector2i.ZERO, SLOTS - TILE)


## The cell at the top left of a slot.
static func at_of(slot: Vector2i) -> Vector2i:
	return slot * STEP


## The slot nearest to `slot` where a tile fits ({slot: true} are taken), whatever part of the
## program that is in.
static func free_slot(slot: Vector2i, taken: Dictionary) -> Vector2i:
	if _free_here(slot, taken):
		return slot
	for reach in range(1, maxi(SLOTS.x, SLOTS.y)):
		var best := Vector2i(-1, -1)
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				if maxi(absi(dx), absi(dy)) != reach:
					continue
				var at := slot + Vector2i(dx, dy)
				if not _free_here(at, taken):
					continue
				if best.x < 0 or Vector2(at - slot).length_squared() < Vector2(best - slot).length_squared():
					best = at
		if best.x >= 0:
			return best
	return slot


static func _free_here(slot: Vector2i, taken: Dictionary) -> bool:
	if slot.x < 0 or slot.y < 0 or slot.x + TILE.x > SLOTS.x or slot.y + TILE.y > SLOTS.y:
		return false
	for y in TILE.y:
		for x in TILE.x:
			if taken.has(slot + Vector2i(x, y)):
				return false
	return true


## The slot nearest to `slot` where a tile fits in part `scope` of the program; (-1, -1) if there is
## none near.
func free_slot_in(scope: int, slot: Vector2i, taken: Dictionary) -> Vector2i:
	var most := maxi(SLOTS.x, SLOTS.y) if scope == 0 else maxi(tiles[scope].size.x, tiles[scope].size.y) + 2 if tiles.has(scope) else 0
	var from := slot if scope == 0 or not tiles.has(scope) else slot.clamp(frame_rect(tiles[scope]).position, frame_rect(tiles[scope]).end - Vector2i.ONE)
	for reach in range(0, most + 1):
		var best := Vector2i(-1, -1)
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				if maxi(absi(dx), absi(dy)) != reach:
					continue
				var at := from + Vector2i(dx, dy)
				if not fits_at(at, taken, scope):
					continue
				if best.x < 0 or Vector2(at - from).length_squared() < Vector2(best - from).length_squared():
					best = at
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)


## The slots tiles take up (a loop's heading, not its frame): slot -> tile id.
func slots_taken(ignore := {}) -> Dictionary:
	var out := {}
	for tile: Dictionary in tiles.values():
		if not ignore.has(tile.id):
			take_slots(slot_of(tile.at), out, tile.id)
	return out


## Lays out the tiles not in `placed` (id -> true; with none, all of them, loops round what they
## hold): inputs and memories on the left, outputs on the right, each other tile a column further
## right than what it takes, as near the height of that as there is room. Every tile in a slot of its
## own, in the part of the program it is in.
func lay_out(placed := {}) -> void:
	if placed.is_empty():
		_lay_part(0, Vector2i.ZERO)
		return
	var column := {}
	var ids := tiles.keys()
	var key := func(id: int) -> int: return int(tiles[id].order) + (1000000000 if tiles[id].kind == "output" else 0)   # outputs after what they take
	ids.sort_custom(func(a: int, b: int) -> bool: return key.call(a) < key.call(b) or (key.call(a) == key.call(b) and a < b))
	var deepest := 0
	for id: int in ids:
		deepest = maxi(deepest, _column(id, column, 0))
	var taken := {}
	for id: int in placed:
		take_slots(slot_of(tiles[id].at), taken)
	var next_row := {}   # column -> the next free row from the top
	for id: int in ids:
		if placed.has(id):
			continue
		var tile: Dictionary = tiles[id]
		var col: int = mini(deepest + 1 if tile.kind == "output" else column[id], (SLOTS.x - TILE.x) / LAID.x)
		var wanted := 0
		var sources := 0
		for from: int in tile.links:
			if from != 0 and tiles.has(from) and not (tile.kind == "memory"):
				wanted += slot_of(tiles[from].at).y
				sources += 1
		var row: int = wanted / sources if sources > 0 else int(next_row.get(col, 0))
		var slot := Vector2i(col * LAID.x, clampi(row, 0, SLOTS.y - TILE.y))
		if tile.in == 0:
			while not _free_here(slot, taken) and slot.y < SLOTS.y - TILE.y:
				slot.y += TILE.y
		var free := free_slot_in(tile.in, slot, taken)
		while free.x < 0:
			if not _grow_frame(tile.in, taken):
				_lay_part(0, Vector2i.ZERO)   # no room left in its loop: all anew
				return
			free = free_slot_in(tile.in, slot, taken)
		tile.at = at_of(free)
		take_slots(free, taken)
		next_row[col] = maxi(int(next_row.get(col, 0)), free.y + TILE.y)


## Makes a loop's frame a row (or a column) larger where that is free; false if it can't be.
func _grow_frame(frame: int, taken: Dictionary) -> bool:
	if not tiles.has(frame):
		return false
	var tile: Dictionary = tiles[frame]
	for more: Vector2i in [Vector2i(0, TILE.y), Vector2i(LAID.x, 0)]:
		var rect := frame_rect(tile)
		var bigger := Rect2i(rect.position, rect.size + more)
		if bigger.end.x > SLOTS.x or bigger.end.y > SLOTS.y:
			continue
		var fits := true
		for y in range(bigger.position.y, bigger.end.y):
			for x in range(bigger.position.x, bigger.end.x):
				var at := Vector2i(x, y)
				if not rect.has_point(at) and (taken.has(at) or scope_at(at) != tile.in):
					fits = false
		if fits:
			tile.size += more
			return true
	return false


func _column(id: int, column: Dictionary, depth: int) -> int:
	if column.has(id):
		return column[id]
	var tile: Dictionary = tiles[id]
	var out := 0
	if tile.kind in ["op", "number", "output"] and depth < 60:
		for from: int in tile.links:
			if from != 0 and tiles.has(from):
				out = maxi(out, _column(from, column, depth + 1) + 1)
	column[id] = out
	return out


## Lays out a part of the program from slot `origin`, its loops as blocks of slots round what they
## hold. Returns the slots it takes.
func _lay_part(scope: int, origin: Vector2i) -> Vector2i:
	var items := []
	for tile: Dictionary in tiles.values():
		if tile.in == scope:
			items.append(tile.id)
	var key := func(id: int) -> int: return int(tiles[id].order) + (1000000000 if tiles[id].kind == "output" else 0)
	items.sort_custom(func(a: int, b: int) -> bool: return key.call(a) < key.call(b) or (key.call(a) == key.call(b) and a < b))
	var sizes := {}
	for id: int in items:
		sizes[id] = LAID
		if tiles[id].kind == "loop":
			tiles[id].at = Vector2i.ZERO
			var inner := _lay_part(id, Vector2i(0, TILE.y))
			sizes[id] = Vector2i(maxi(inner.x, LAID.x + TILE.x), maxi(inner.y, LEAST_LOOP.y))
			tiles[id].size = sizes[id]
	var column := {}
	var deepest := 0
	for id: int in items:
		if tiles[id].kind != "output":
			deepest = maxi(deepest, _part_column(id, scope, column, 0))
	var widths := {}
	for id: int in items:
		var col: int = deepest + 1 if tiles[id].kind == "output" else int(column[id])
		column[id] = col
		var size: Vector2i = sizes[id]
		widths[col] = maxi(int(widths.get(col, LAID.x)), size.x)
	var xs := {}
	var x := 0
	for col in range(0, deepest + 2):
		xs[col] = x
		x += int(widths.get(col, 0))
	var taken := {}
	var rows := {}
	var next_row := {}
	var used := Vector2i.ZERO
	for id: int in items:
		var col: int = column[id]
		var size: Vector2i = sizes[id]
		var wanted := 0
		var sources := 0
		for from: int in _part_sources(id, scope):
			if rows.has(from):
				wanted += int(rows[from])
				sources += 1
		var y: int = wanted / sources if sources > 0 else int(next_row.get(col, 0))
		var at := Vector2i(mini(int(xs[col]), maxi(SLOTS.x - size.x - origin.x, 0)), y)
		while not _room(taken, at, size):
			at.y += TILE.y
		for dy in size.y:
			for dx in size.x:
				taken[at + Vector2i(dx, dy)] = true
		rows[id] = at.y
		next_row[col] = maxi(int(next_row.get(col, 0)), at.y + size.y)
		used = used.max(at + size)
		var slot := (origin + at).clamp(Vector2i.ZERO, SLOTS - TILE)
		if tiles[id].kind == "loop":
			_shift(id, slot)
		else:
			tiles[id].at = at_of(slot)
	return used + Vector2i(0, origin.y)


static func _room(taken: Dictionary, at: Vector2i, size: Vector2i) -> bool:
	for dy in size.y:
		for dx in size.x:
			if taken.has(at + Vector2i(dx, dy)):
				return false
	return true


## Moves a loop laid out at slot (0, 0), and what it holds, to `slot`.
func _shift(frame: int, slot: Vector2i) -> void:
	var by := at_of(slot) - Vector2i(tiles[frame].at)
	tiles[frame].at += by
	for id: int in members(frame):
		tiles[id].at += by


## The tiles of part `scope` (or loops in it holding them) that tile `id` takes from.
func _part_sources(id: int, scope: int) -> Array:
	var out := []
	var from_tiles := [id] if tiles[id].kind != "loop" else [id] + members(id)
	for one: int in from_tiles:
		var tile: Dictionary = tiles[one]
		for i in (tile.links as Array).size():
			var item := _item_of(tile.links[i], scope)
			if item != 0 and item != id and not item in out:
				out.append(item)
	return out


## The tile of part `scope` that is tile `id` or holds it; 0 if it is outside the part.
func _item_of(id: int, scope: int) -> int:
	var at := id
	for i in 100:
		if not tiles.has(at):
			return 0
		if tiles[at].in == scope:
			return at
		at = tiles[at].in
		if at == 0:
			return 0
	return 0


func _part_column(id: int, scope: int, column: Dictionary, depth: int) -> int:
	if column.has(id):
		return column[id]
	column[id] = 0
	var tile: Dictionary = tiles[id]
	var out := 0
	if tile.kind in ["op", "number", "loop"] and depth < 60:
		for from: int in _part_sources(id, scope):
			if tiles[from].kind != "output":
				out = maxi(out, _part_column(from, scope, column, depth + 1) + 1)
	column[id] = out
	return out
