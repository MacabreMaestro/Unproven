class_name LogicGraph
extends RefCounted
## A processor's program as tiles: the model behind the Logic tab (LogicBoard). The code is what is
## kept and what runs; this is the same program seen as values flowing through tiles, made from the
## code (from_code()) and written back to it (to_code()) after every change on the board, so the two
## tabs can never disagree.
##
## A tile holds one command (LogicWords) and gives one value; its nodes take values from other tiles
## (links) or hold a number of their own (args; empty is 0). Kinds of tile:
##   input   one of the processor's inputs, by name or number (input("Name"), input(1))
##   output  sets an output: nodes Value and When (empty: always)
##   memory  keep: gives what it held at the start of the run; nodes Start, New Value, When
##   number  a number of its own (let x = 5)
##   op      an operator or function (op is its id: "+", "clamp", "choose" ...)
## A tile whose value has a name in the code (let name = ...) keeps it in `var`.
##
## From code: the statements run in order, so every name stands for the tile that gave it its value
## last; an if becomes a Choose tile where a value depends on it, and When where an output or a
## memory is set only sometimes. Loops (while) have no tiles yet: then `problem` says so and the
## program is only shown in the Code tab.
##
## To code: a value used once is written where it is used; one used in several places, or named, gets
## its own let (a name made up from the command if it had none: `auto`, given up again when no longer
## needed). Memories are written as keep at the top and set after everything that reads them.
##
## Tiles are {id, kind, op, name, number, var, auto, args, links, at (cell of its top left corner),
## notes (comment lines), order (of the statement it came from)}. links[i] is the id of a tile, 0 for
## none.

const WIDTH := 8                   # cells: a tile, folded
const HEIGHT := 2
const GAP := Vector2i(3, 1)        # cells between tiles laid out by themselves
const MOST := Vector2i(400, 400)   # cells of the board
const STEP := Vector2i(WIDTH + GAP.x, HEIGHT + GAP.y)   # cells from one slot to the next: each tile has one
const SLOTS := Vector2i(MOST.x / STEP.x, MOST.y / STEP.y)

var tiles := {}                    # id -> tile
var header: Array = []             # comment lines before the first statement
var footer: Array = []             # and after the last
var problem := ""                  # why the code can't be shown as tiles, "" if it can
var input_names := PackedStringArray()

var _next_id := 1
var _order := 0
var _owner := 0                    # the tile the last statement read was about (its comments go there)
var _defined := {}                 # every name the code makes, anywhere
var _carried := {}                 # while writing: tile id -> the memory whose name its value is set under
var _before := {}                  # while writing: memory id -> the name of a copy of what it held, for sets
var _snapshots := false            # while writing a set: memories are taken from their copies (_before)


# ------------------------------------------------------------------ tiles

func add_tile(kind: String, op := "", at := Vector2i.ZERO) -> int:
	var command := LogicWords.of(op if kind == "op" else kind)
	var count: int = (command.nodes as Array).size() if not command.is_empty() else 0
	if kind == "op" and int(command.get("least", count)) < count:   # min, max: as many as they need, one more shown
		count = int(command.least)
	var tile := {"id": _next_id, "kind": kind, "op": op, "name": "", "number": 0, "var": "", "auto": false, "value": "",
		"args": [], "links": [], "at": at, "notes": [], "order": 1000000 + _next_id}
	for i in count:
		tile.args.append("")
		tile.links.append(0)
	tiles[_next_id] = tile
	_next_id += 1
	return tile.id


func command_of(tile: Dictionary) -> Dictionary:
	return LogicWords.of(tile.op if tile.kind == "op" else tile.kind)


## The names of a tile's nodes as shown: for min and max, one more than are used (up to eight).
func node_names(tile: Dictionary) -> Array:
	var names: Array = command_of(tile).get("nodes", [])
	var shown: int = (tile.links as Array).size()
	if tile.kind == "op" and shown < names.size() and int(command_of(tile).least) < names.size():
		shown += 1
	return names.slice(0, shown)


func _grow(tile: Dictionary, count: int) -> void:
	while (tile.links as Array).size() < count:
		tile.args.append("")
		tile.links.append(0)


## The tiles that take tile `id`'s value: [[tile id, node], ...].
func users_of(id: int) -> Array:
	var out := []
	for other: Dictionary in tiles.values():
		for i in (other.links as Array).size():
			if other.links[i] == id:
				out.append([other.id, i])
	return out


func remove(id: int) -> void:
	tiles.erase(id)
	for other: Dictionary in tiles.values():
		for i in (other.links as Array).size():
			if other.links[i] == id:
				other.links[i] = 0


## Links node `node` of tile `to` to tile `from`; "" if it could be, else why not.
func link(from: int, to: int, node: int) -> String:
	if not tiles.has(from) or not tiles.has(to) or from == to:
		return "That can't be linked."
	var into: Dictionary = tiles[to]
	if tiles[from].kind == "output":
		return "An output gives nothing to link from."
	if node >= (into.links as Array).size():
		if node >= node_names(into).size():
			return "That tile has no such node."
		_grow(into, node + 1)
	if not _carries(into, node) and _depends(from, to):
		return "That would make a loop. To use a value in the next run, keep it in a Memory tile."
	into.links[node] = from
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


## Whether a link into this node carries a value on to the next run (a memory's New Value and When),
## so it may come from what the memory gives.
static func _carries(tile: Dictionary, node: int) -> bool:
	return tile.kind == "memory" and node > 0


## Whether tile `id` takes, perhaps through others, what tile `on` gives (in this run).
func _depends(id: int, on: int) -> bool:
	var seen := {}
	var open: Array[int] = [id]
	while not open.is_empty():
		var at: int = open.pop_back()
		if at == on:
			return true
		if seen.has(at) or not tiles.has(at):
			continue
		seen[at] = true
		var tile: Dictionary = tiles[at]
		for i in (tile.links as Array).size():
			if tile.links[i] != 0 and not _carries(tile, i):
				open.append(tile.links[i])
	return false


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
	_defined = {}
	var reader := LogicCode.new()
	if not reader.read(source):
		problem = "The code can't be read."
		return false
	_find_names(reader.statements)
	for name in names:
		_input(name, 0)
	var env := {}
	var outs := {}
	var owners := []   # [first line, last line, tile] of each statement at the top
	for statement: Dictionary in reader.statements:
		_owner = 0
		if not _statement(statement, env, outs, 0):
			return false
		owners.append([statement.line, statement.end, _owner])
	_finish(env, outs)
	_place_comments(reader.comments, owners)
	return true


func _find_names(list: Array) -> void:
	for statement: Dictionary in list:
		if statement.t in ["let", "keep"]:
			_defined[statement.name] = true
		for branch: Array in statement.get("branches", []):
			_find_names(branch[1])
		if statement.get("otherwise") != null:
			_find_names(statement.otherwise)


func _input(name: String, number: int) -> int:
	for tile: Dictionary in tiles.values():
		if tile.kind == "input" and tile.name == name and tile.number == number:
			return tile.id
	var id := add_tile("input")
	tiles[id].name = name
	tiles[id].number = number
	tiles[id].order = -1000 + id
	return id


## Puts a value (a tile {tile} or a number {lit}) into a node.
func _put(id: int, node: int, value: Dictionary) -> void:
	_grow(tiles[id], node + 1)
	if value.has("tile"):
		tiles[id].links[node] = value.tile
	else:
		tiles[id].args[node] = value.lit


func _op(op: String, values: Array) -> Dictionary:
	var id := add_tile("op", op)
	tiles[id].order = _order
	for i in values.size():
		_put(id, i, values[i])
	return {"tile": id}


func _statement(statement: Dictionary, env: Dictionary, outs: Dictionary, depth: int) -> bool:
	_order += 1
	match statement.t:
		"let":
			var value: Variant = _expression(statement.e, env)
			if value == null:
				return false
			var id := _named(value, statement.name)
			env[statement.name] = {"tile": id}
			_owner = id
		"keep":
			if depth > 0:
				problem = "A keep inside an if can't be shown as tiles yet: move it to the top of the code."
				return false
			var id := add_tile("memory")
			tiles[id].name = statement.name
			tiles[id].order = _order
			var start: Variant = _expression(statement.e, env)
			if start == null:
				return false
			_put(id, 0, start)
			env[statement.name] = {"tile": id}
			_owner = id
		"set":
			var value: Variant = _expression(statement.e, env)
			if value == null or not env.has(statement.name):
				problem = "\"%s\" is used before it is made." % statement.name if problem.is_empty() else problem
				return false
			if statement.op != "=":
				value = _op(String(statement.op).left(1), [env[statement.name], value])
			env[statement.name] = value
			var memory := _memory(statement.name)
			_owner = memory if memory != 0 else int(value.get("tile", 0))
		"output":
			var value: Variant = _expression(statement.e, env)
			if value == null:
				return false
			outs[statement.name] = {"value": value, "set": true}
			_owner = _output(statement.name)
		"if":
			var owner_before := _owner
			if not _branch(statement, 0, env, outs, depth):
				return false
			if owner_before != 0:
				_owner = owner_before
		"while", "break":
			problem = "This program has a while loop, which tiles can't show yet. It runs as it is: edit it in the Code tab."
			return false
	return true


## The tile a let gives a name to: the value's own tile if it has no name yet, else a new one.
func _named(value: Dictionary, name: String) -> int:
	if value.has("tile"):
		var tile: Dictionary = tiles[value.tile]
		if tile.var.is_empty() and tile.kind in ["input", "op", "number"]:
			tile.var = name
			return tile.id
		var same := _op("same", [value])
		tiles[same.tile].var = name
		return same.tile
	var id := add_tile("number")
	tiles[id].value = value.lit
	tiles[id].var = name
	tiles[id].order = _order
	return id


func _memory(name: String) -> int:
	for tile: Dictionary in tiles.values():
		if tile.kind == "memory" and tile.name == name:
			return tile.id
	return 0


func _output(name: String) -> int:
	for tile: Dictionary in tiles.values():
		if tile.kind == "output" and tile.name == name:
			return tile.id
	var id := add_tile("output")
	tiles[id].name = name
	tiles[id].order = _order
	return id


## if / else if / else from branch `i` on: each value the branches give differently becomes a choice.
func _branch(statement: Dictionary, i: int, env: Dictionary, outs: Dictionary, depth: int) -> bool:
	var branch: Array = statement.branches[i]
	var condition: Variant = _expression(branch[0], env)
	if condition == null:
		return false
	var env_a := env.duplicate()
	var outs_a := outs.duplicate(true)
	for one: Dictionary in branch[1]:
		if not _statement(one, env_a, outs_a, depth + 1):
			return false
	var env_b := env.duplicate()
	var outs_b := outs.duplicate(true)
	if i + 1 < (statement.branches as Array).size():
		if not _branch(statement, i + 1, env_b, outs_b, depth + 1):
			return false
	elif statement.otherwise != null:
		for one: Dictionary in statement.otherwise:
			if not _statement(one, env_b, outs_b, depth + 1):
				return false
	for name: String in env:
		if env_a[name] != env_b[name]:
			env[name] = _choose(condition, env_a[name], env_b[name])
	var unset := {"value": {"lit": "0"}, "set": false}
	for name: String in _union(outs_a.keys(), outs_b.keys()):
		var a: Dictionary = outs_a.get(name, unset)
		var b: Dictionary = outs_b.get(name, unset)
		var value: Dictionary = b.value if a.set is bool and a.set == false else a.value if b.set is bool and b.set == false else \
			a.value if a.value == b.value else _choose(condition, a.value, b.value)
		outs[name] = {"value": value, "set": _either(condition, a.set, b.set)}
	return true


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
				problem = "\"%s\" is made inside an if and used after it, which tiles can't show yet." % e.name if _defined.has(e.name) else "\"%s\" isn't known." % e.name
				return null
			return env[e.name]
		"input":
			return {"tile": _input(e.get("name", ""), int(e.get("number", 0)))}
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
		var out := _output(name)
		_put(out, 0, outs[name].value)
		if outs[name].set is Dictionary:
			_put(out, 1, outs[name].set)
	for tile: Dictionary in tiles.values().duplicate():
		if tile.kind != "memory" or env.get(tile.name, {}) == {"tile": tile.id}:
			continue
		_put(tile.id, 1, env[tile.name])
		# Set only sometimes: New Value and When instead of a choice with itself.
		var choice: Dictionary = tiles.get(tile.links[1], {})
		if choice.get("op", "") == "choose" and choice.var.is_empty() and users_of(choice.id).size() == 1:
			if choice.links[2] == tile.id or choice.links[1] == tile.id:
				var then_side := 1 if choice.links[2] == tile.id else 2
				tile.links[1] = choice.links[then_side]
				tile.args[1] = choice.args[then_side]
				var condition := {"tile": choice.links[0]} if choice.links[0] != 0 else {"lit": choice.args[0] if choice.args[0] != "" else "0"}
				_put(tile.id, 2, condition if then_side == 1 else _op("not", [condition]))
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
	var users := {}
	for id: int in tiles:
		users[id] = 0
	for tile: Dictionary in tiles.values():
		for from: int in tile.links:
			if from != 0 and users.has(from):
				users[from] += 1
	# Which tiles have a let of their own.
	var taken := {}
	for tile: Dictionary in tiles.values():
		if not tile.var.is_empty() and not tile.auto:
			taken[tile.var] = true
		if tile.kind == "memory":
			taken[tile.name] = true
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
		elif needs and tile.auto and not taken.has(tile.var):
			taken[tile.var] = true
		elif needs and (tile.var.is_empty() or tile.auto):
			tile.var = ""
			needing.append(tile)
	for tile: Dictionary in needing:
		tile.var = _free_name(String(LogicWords.of(tile.op if tile.kind == "op" else "number").get("noun", "value")), taken)
		tile.auto = true
		taken[tile.var] = true
	# The statements and what each needs before it.
	var units := []   # {kind ("let", "keep", "out", "set"), tile, reads (tile ids it takes by name), order}
	for tile: Dictionary in tiles.values():
		match tile.kind:
			"memory":
				units.append({"kind": "keep", "tile": tile.id, "order": tile.order})
				if tile.links[1] != 0 or tile.args[1] != "":
					units.append({"kind": "set", "tile": tile.id, "order": 10000000 + tile.order})
			"output":
				units.append({"kind": "out", "tile": tile.id, "order": tile.order})
			_:
				if not tile.var.is_empty():
					units.append({"kind": "let", "tile": tile.id, "order": tile.order})
	_carried = {}
	_before = {}
	for unit: Dictionary in units:
		unit.reads = _reads(unit)
	# A memory set from another memory that is set too (a = b, b = a): the sets take a copy of what
	# it held, made before any of them, so the order they come in doesn't matter.
	var set_ids := {}
	for unit: Dictionary in units:
		if unit.kind == "set":
			set_ids[unit.tile] = true
	for unit: Dictionary in units.duplicate():
		if unit.kind != "set":
			continue
		for read: int in unit.reads.duplicate():
			if read != unit.tile and set_ids.has(read) and tiles[read].kind == "memory":
				if not _before.has(read):
					_before[read] = _free_name(tiles[read].name + "_before", taken)
					taken[_before[read]] = true
					units.append({"kind": "copy", "tile": read, "order": tiles[read].order, "reads": [read]})
				unit.reads.erase(read)
				unit.reads.append(-read)   # its copy
	var ordered := _schedule(units)
	_carry_memories(ordered)
	var list := []
	for unit: Dictionary in ordered:
		var statement := _statement_of(unit)
		if not statement.is_empty():
			list.append(statement)
	list = _merge_ifs(list)
	var out := ""
	for line: String in header:
		out += "#" + line + "\n"
	out += LogicCode.code_of(list)
	for line: String in footer:
		out += "#" + line + "\n"
	return out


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
		"set":
			_reads_of_node(tile, 1, out)
			_reads_of_node(tile, 2, out)
		"out":
			_reads_of_node(tile, 0, out)
			_reads_of_node(tile, 1, out)
		"let":
			for i in (tile.links as Array).size():
				_reads_of_node(tile, i, out)
	return out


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


## In an order that works: what a statement takes comes before it, a memory is set after all that
## reads it; otherwise as the code had them (`order`).
func _schedule(units: Array) -> Array:
	var before := {}   # unit index -> indices that must come first
	var defines := {}  # tile id -> unit index of its let or keep
	for i in units.size():
		before[i] = []
		if units[i].kind in ["let", "keep"]:
			defines[units[i].tile] = i
		elif units[i].kind == "copy":
			defines[-units[i].tile] = i
	for i in units.size():
		for read: int in units[i].reads:
			if defines.has(read) and defines[read] != i:
				before[i].append(defines[read])
	for j in units.size():
		if units[j].kind != "set":
			continue
		before[j].append(defines[units[j].tile])
		for i in units.size():
			if i != j and units[j].tile in units[i].reads and units[i].kind != "keep":
				before[j].append(i)
			if i != j and units[i].kind == "copy" and units[i].tile == units[j].tile:
				before[j].append(i)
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
		if best < 0:   # can't be: links are checked against loops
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


func _statement_of(unit: Dictionary) -> Dictionary:
	var tile: Dictionary = tiles[unit.tile]
	var out := {}
	match unit.kind:
		"let":
			out = {"t": "let", "name": tile.var, "e": _definition(tile)}
		"keep":
			out = {"t": "keep", "name": tile.name, "e": _node_expression(tile, 0)}
		"set":
			_snapshots = true
			out = _assignment(tile, tile.links[1], _node_expression(tile, 1))
			if tile.links[2] != 0 or tile.args[2] != "":
				out = {"t": "if", "branches": [[_node_expression(tile, 2), [out]]], "otherwise": null}
			_snapshots = false
		"copy":
			out = {"t": "let", "name": _before[tile.id], "e": {"t": "var", "name": tile.name}}
		"carry":
			out = _assignment(tiles[unit.memory], tile.id, _definition(tile))   # its own working out, by what it takes
		"out":
			out = _output_of(tile)
		"none":
			return {}
	if unit.kind in ["let", "keep", "out"] and not (tile.notes as Array).is_empty():
		out.notes = tile.notes
	return out


## A memory set to a value: as an if / else if where the value is a choice that, in the end, leaves the
## memory as it was (if on { n += 1 }); else as one line.
func _assignment(memory: Dictionary, value_id: int, e: Dictionary) -> Dictionary:
	var value: Dictionary = tiles.get(value_id, {})
	if value.get("op", "") == "choose" and (value.var.is_empty() or _carried.has(value_id)):
		var branches := []
		var at := value
		while true:
			if at.links[1] == memory.id:   # leaves it as it was in the middle: not as an if
				break
			branches.append([_node_expression(at, 0), [_set_of(memory.name, _node_expression(at, 1), at.links[1])]])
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
		if not value.is_empty() and value.links[0] != 0 and tiles.get(value.links[0], {}).get("kind", "") == "memory":
			return {"t": "set", "name": name, "op": e.op + "=", "e": e.b}
	return {"t": "set", "name": name, "op": "=", "e": e}


## An output's statement: if / else if / else where its value is a choice used nowhere else.
func _output_of(tile: Dictionary) -> Dictionary:
	var when: bool = tile.links[1] != 0 or tile.args[1] != ""
	var value: Dictionary = tiles.get(tile.links[0], {})
	if not when and value.get("op", "") == "choose" and value.var.is_empty():
		var branches := []
		while value.get("op", "") == "choose" and value.var.is_empty():
			branches.append([_node_expression(value, 0), [{"t": "output", "name": tile.name, "e": _node_expression(value, 1)}]])
			var rest: Dictionary = tiles.get(value.links[2], {})
			if rest.get("op", "") != "choose" or not rest.var.is_empty():
				return {"t": "if", "branches": branches, "otherwise": [{"t": "output", "name": tile.name, "e": _node_expression(value, 2)}]}
			value = rest
	var out := {"t": "output", "name": tile.name, "e": _node_expression(tile, 0)}
	if when:
		return {"t": "if", "branches": [[_node_expression(tile, 1), [out]]], "otherwise": null}
	return out


## if blocks one after another with the same condition (and nothing else) become one.
static func _merge_ifs(list: Array) -> Array:
	var out := []
	for one: Dictionary in list:
		if not out.is_empty() and one.t == "if" and out[-1].t == "if" and one.otherwise == null and out[-1].otherwise == null \
				and (one.branches as Array).size() == 1 and (out[-1].branches as Array).size() == 1 and not one.has("notes") \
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
## tile that takes it.
func _signature_with(id: int, users_map: Dictionary, memo: Dictionary, depth: int) -> String:
	if memo.has(id):
		return memo[id]
	var tile: Dictionary = tiles.get(id, {})
	if tile.is_empty():
		return ""
	var out := ""
	match tile.kind:
		"input":
			out = "in:%s#%d" % [tile.name, tile.number]
		"output":
			out = "out:" + tile.name
		"memory":
			out = "mem:" + tile.name
		_:
			if not tile.var.is_empty():   # (a made-up name stays while the tile is used the same way)
				out = "var:" + tile.var
			else:
				var users: Array = users_map.get(id, [])
				if users.is_empty() or depth > 40:
					out = "free:%s:%d" % [tile.op, id]
				else:
					out = "%s@%s/%d" % [tile.op if tile.kind == "op" else tile.kind, _signature_with(users[0][0], users_map, memo, depth + 1), users[0][1]]
	memo[id] = out
	return out


## Where each tile is: signature -> [x, y].
func layout() -> Dictionary:
	var out := {}
	var users_map := _users_map()
	var memo := {}
	for id: int in tiles:
		out[_signature_with(id, users_map, memo, 0)] = [tiles[id].at.x, tiles[id].at.y]
	return out


## Puts tiles where `kept` says (from layout()), each in its slot; the others where they fit (lay_out()).
func place(kept: Dictionary) -> void:
	var placed := {}
	var taken := {}
	var users_map := _users_map()
	var memo := {}
	for id: int in tiles:
		var at: Variant = kept.get(_signature_with(id, users_map, memo, 0))
		if at is Array and (at as Array).size() == 2:
			var slot := slot_of(Vector2i(int(at[0]), int(at[1])))
			if taken.has(slot):
				continue   # two in one slot (an old layout): the second is laid out anew
			tiles[id].at = at_of(slot)
			taken[slot] = true
			placed[id] = true
	lay_out(placed)


## The slot a cell is in (the nearest one), within the board.
static func slot_of(at: Vector2i) -> Vector2i:
	var slot := Vector2i(roundi(float(at.x) / STEP.x), roundi(float(at.y) / STEP.y))
	return slot.clamp(Vector2i.ZERO, SLOTS - Vector2i.ONE)


## The cell at the top left of a slot.
static func at_of(slot: Vector2i) -> Vector2i:
	return slot * STEP


## The free slot nearest to `slot` ({slot: true} are taken).
static func free_slot(slot: Vector2i, taken: Dictionary) -> Vector2i:
	if not taken.has(slot):
		return slot
	for reach in range(1, maxi(SLOTS.x, SLOTS.y)):
		var best := Vector2i(-1, -1)
		for dy in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				if maxi(absi(dx), absi(dy)) != reach:
					continue
				var at := slot + Vector2i(dx, dy)
				if at.x < 0 or at.y < 0 or at.x >= SLOTS.x or at.y >= SLOTS.y or taken.has(at):
					continue
				if best.x < 0 or Vector2(at - slot).length_squared() < Vector2(best - slot).length_squared():
					best = at
		if best.x >= 0:
			return best
	return slot


## The slots tiles stand in: slot -> tile id.
func slots_taken(ignore := {}) -> Dictionary:
	var out := {}
	for tile: Dictionary in tiles.values():
		if not ignore.has(tile.id):
			out[slot_of(tile.at)] = tile.id
	return out


## Lays out the tiles not in `placed` (id -> true): inputs and memories on the left, outputs on the
## right, each other tile a column further right than what it takes, as near the height of that as
## there is room. Every tile in a slot of its own.
func lay_out(placed := {}) -> void:
	var column := {}
	var ids := tiles.keys()
	var key := func(id: int) -> int: return int(tiles[id].order) + (1000000000 if tiles[id].kind == "output" else 0)   # outputs after what they take
	ids.sort_custom(func(a: int, b: int) -> bool: return key.call(a) < key.call(b) or (key.call(a) == key.call(b) and a < b))
	var deepest := 0
	for id: int in ids:
		deepest = maxi(deepest, _column(id, column, 0))
	var taken := {}
	for id: int in placed:
		taken[slot_of(tiles[id].at)] = true
	var next_row := {}   # column -> the next free row from the top
	for id: int in ids:
		if placed.has(id):
			continue
		var tile: Dictionary = tiles[id]
		var col: int = mini(deepest + 1 if tile.kind == "output" else column[id], SLOTS.x - 1)
		var wanted := 0
		var sources := 0
		for from: int in tile.links:
			if from != 0 and tiles.has(from) and not (tile.kind == "memory"):
				wanted += slot_of(tiles[from].at).y
				sources += 1
		var row: int = wanted / sources if sources > 0 else int(next_row.get(col, 0))
		var slot := Vector2i(col, clampi(row, 0, SLOTS.y - 1))
		while taken.has(slot) and slot.y < SLOTS.y - 1:
			slot.y += 1
		slot = free_slot(slot, taken)
		tile.at = at_of(slot)
		taken[slot] = true
		next_row[col] = maxi(int(next_row.get(col, 0)), slot.y + 1)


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
