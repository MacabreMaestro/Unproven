class_name LogicWords
extends RefCounted
## What each tile of the Logic tab (LogicGraph, LogicBoard) says in words, and how its code is
## written: the commands a tile can hold. Operators and the tiles of their own are listed here; the
## functions of the language come from UnpProgram.get_functions(), so a function added in C++ is a
## command at once (in plain words when it is also in FUNCTIONS here).
##
## A command: {id, title, nodes (names of what goes in), least (nodes that must be there; more up to
## the number of nodes), kind (LogicPorts.Kind of what comes out), kinds (of each node), noun (the
## name its value is given in the code when it needs one), find (more words it is found by), about}.

const N := LogicPorts.Kind.NUMBER
const S := LogicPorts.Kind.SWITCH
const C := LogicPorts.Kind.COLOUR

## Operators: id (as in the code) -> [title, nodes, noun, find, about, kind, node kinds].
const OPERATORS := {
	"+": ["Add", ["A", "B"], "sum", "plus sum total +", "A and B added.", N],
	"-": ["Subtract", ["A", "B"], "difference", "minus less take away difference -", "A less B.", N],
	"*": ["Multiply", ["A", "B"], "product", "times product scale *", "A times B.", N],
	"/": ["Divide", ["A", "B"], "quotient", "divided by over ratio /", "A divided by B (by 0 gives 0).", N],
	"%": ["Remainder", ["A", "B"], "remainder", "modulo mod wrap %", "What is left of A after taking B away as often as it goes.", N],
	"^": ["Power", ["A", "B"], "power", "to the power exponent squared ^", "A to the power of B.", N],
	"neg": ["Negative", ["A"], "negative", "minus negate opposite", "A with its sign turned over.", N],
	"==": ["Equal", ["A", "B"], "same", "equals is same ==", "1 if A and B are the same, else 0.", S],
	"!=": ["Not Equal", ["A", "B"], "different", "differs different !=", "1 if A and B are not the same, else 0.", S],
	"<": ["Less Than", ["A", "B"], "below", "smaller below under <", "1 if A is less than B, else 0.", S],
	"<=": ["At Most", ["A", "B"], "at_most", "less or equal no more than <=", "1 if A is B or less, else 0.", S],
	">": ["Greater Than", ["A", "B"], "above", "more bigger over larger >", "1 if A is more than B, else 0.", S],
	">=": ["At Least", ["A", "B"], "at_least", "more or equal no less than >=", "1 if A is B or more, else 0.", S],
	"and": ["And", ["A", "B"], "both", "both all &&", "1 if A and B are both on (not 0), else 0.", S, [S, S]],
	"or": ["Or", ["A", "B"], "either", "either any ||", "1 if A or B or both are on (not 0), else 0.", S, [S, S]],
	"not": ["Not", ["A"], "off", "invert opposite !", "1 if A is off (0), else 0.", S, [S]],
}

## Functions in words: name -> [title, nodes, noun, find, kind, node kinds]. Those not here are
## shown by their name.
const FUNCTIONS := {
	"abs": ["Size", ["Value"], "size", "absolute abs magnitude positive", N],
	"min": ["Smallest", ["A", "B", "C", "D", "E", "F", "G", "H"], "smallest", "min minimum lowest least", N],
	"max": ["Largest", ["A", "B", "C", "D", "E", "F", "G", "H"], "largest", "max maximum highest most", N],
	"clamp": ["Limit", ["Value", "Lowest", "Highest"], "limited", "clamp keep between range", N],
	"lerp": ["Blend", ["From", "To", "Share"], "blend", "lerp mix between interpolate", N],
	"sin": ["Sine", ["Degrees"], "sine", "sin wave", N],
	"cos": ["Cosine", ["Degrees"], "cosine", "cos wave", N],
	"tan": ["Tangent", ["Degrees"], "tangent", "tan", N],
	"asin": ["Arcsine", ["Value"], "angle", "asin inverse sine", N],
	"acos": ["Arccosine", ["Value"], "angle", "acos inverse cosine", N],
	"atan": ["Arctangent", ["Value"], "angle", "atan inverse tangent", N],
	"atan2": ["Angle Of", ["Y", "X"], "angle", "atan2 direction heading bearing", N],
	"sqrt": ["Square Root", ["Value"], "root", "sqrt", N],
	"pow": ["Power Of", ["Value", "Power"], "power", "pow exponent", N],
	"exp": ["Exponential", ["Value"], "grown", "exp e", N],
	"log": ["Logarithm", ["Value"], "logarithm", "log ln natural", N],
	"floor": ["Round Down", ["Value"], "rounded", "floor whole", N],
	"ceil": ["Round Up", ["Value"], "rounded", "ceil ceiling whole", N],
	"round": ["Round", ["Value"], "rounded", "nearest whole", N],
	"sign": ["Sign", ["Value"], "sign", "direction plus minus", N],
	"deg": ["To Degrees", ["Radians"], "degrees", "deg radians to degrees", N],
	"rad": ["To Radians", ["Degrees"], "radians", "rad degrees to radians", N],
	"time": ["Time", [], "seconds", "clock seconds since spawned", N],
	"dt": ["Frame Time", [], "frame_time", "dt delta step seconds per frame", N],
	"inputs": ["Input Count", [], "input_count", "how many inputs number of inputs", N],
	"rgb": ["Colour", ["Red", "Green", "Blue"], "colour", "rgb color light", C],
	"red": ["Red Of", ["Colour"], "red", "red part of a colour", N, [C]],
	"green": ["Green Of", ["Colour"], "green", "green part of a colour", N, [C]],
	"blue": ["Blue Of", ["Colour"], "blue", "blue part of a colour", N, [C]],
	"choose": ["Choose", ["If", "Then", "Else"], "choice", "if then else pick select switch condition", N, [S, N, N]],
}

## Tiles of their own: id -> [title, nodes, find, about].
const SPECIAL := {
	"output": ["Output", ["Value", "When"], "output send give result", "Sets an output of the processor, the ring others link to. With When, only while When is on; otherwise it keeps what it was set to last."],
	"memory": ["Memory", ["Start", "New Value", "When", "Start When"], "memory keep remember store state", "A value kept from one run to the next. It gives what it held at the start of this run (Start at the first, or the first time Start When is on); New Value is what it holds next, only while When is on if When is linked. Inside a loop it is kept from one round to the next: Start each time the loop begins, and tiles after the loop take what it held at the end."],
	"loop": ["Loop", ["While", "Stop"], "loop while repeat again until break for each", "Does the tiles in its frame again and again in one run: a round while While is on (checked before each round), until Stop is on (checked after a round). A Memory in the frame carries a value from one round to the next."],
	"number": ["Number", [], "number constant value fixed", "A number of its own, to use in several places."],
	"input": ["Input", [], "input in", "One of the inputs of the processor: what is linked to it."],
	"input_at": ["Input Number", ["Number"], "input by number", "The input of that number, from 1; 0 if there is none."],
	"same": ["Value", ["Value"], "same copy name", "The same value, under a name of its own."],
}

static var _all: Array[Dictionary] = []
static var _by_id := {}


## Every command, in the order they are offered.
static func all() -> Array[Dictionary]:
	if _all.is_empty():
		for id: String in ["output", "memory", "number", "loop"]:
			_add({"id": id, "title": SPECIAL[id][0], "nodes": SPECIAL[id][1], "least": 0, "kind": N, "kinds": [], "noun": "value",
				"find": SPECIAL[id][2], "about": SPECIAL[id][3]})
		for id: String in OPERATORS:
			var entry: Array = OPERATORS[id]
			_add({"id": id, "title": entry[0], "nodes": entry[1], "least": entry[1].size(), "kind": entry[5], "kinds": entry[6] if entry.size() > 6 else [],
				"noun": entry[2], "find": entry[3], "about": entry[4]})
		for function: Dictionary in UnpProgram.get_functions():
			var name: String = function.name
			var words: Array = FUNCTIONS.get(name, [name.capitalize(), _nodes_of(function.usage), name, "", N])
			var most := int(function.most)
			_add({"id": name, "title": words[0], "nodes": (words[1] as Array).slice(0, most), "least": int(function.least), "kind": words[4],
				"kinds": words[5] if words.size() > 5 else [], "noun": words[2], "find": "%s %s" % [name, words[3]], "about": function.does})
		for id: String in ["input_at", "same"]:
			_add({"id": id, "title": SPECIAL[id][0], "nodes": SPECIAL[id][1], "least": SPECIAL[id][1].size(), "kind": N, "kinds": [], "noun": "value",
				"find": SPECIAL[id][2], "about": SPECIAL[id][3]})
		_add({"id": "input", "title": "Input", "nodes": [], "least": 0, "kind": N, "kinds": [], "noun": "value", "find": SPECIAL.input[2], "about": SPECIAL.input[3]})
	return _all


static func _add(command: Dictionary) -> void:
	_all.append(command)
	_by_id[command.id] = command


## The names of what a function takes, from its usage: "clamp(x, low, high)" -> ["X", "Low", "High"].
static func _nodes_of(usage: String) -> Array:
	var inside := usage.get_slice("(", 1).get_slice(")", 0)
	var out := []
	for one in inside.split(",", false):
		var name := one.strip_edges()
		if name != "...":
			out.append(name.capitalize())
	return out


## The command of an id, {} if there is none.
static func of(id: String) -> Dictionary:
	all()
	return _by_id.get(id, {})


## The kind of what goes into node `i` of a command.
static func node_kind(command: Dictionary, i: int) -> int:
	var kinds: Array = command.get("kinds", [])
	if command.get("id", "") in ["output", "memory", "loop"]:
		return S if (command.nodes as Array)[i] in ["When", "Start When", "While", "Stop"] else N
	return int(kinds[i]) if i < kinds.size() else N


## Commands that fit what was typed, the best first: the title, an id or a word it is found by begins
## with it. `typed` may also be a code word or symbol ("+", "clamp", "if").
static func search(typed: String, most := 12) -> Array[Dictionary]:
	var wanted := typed.strip_edges().to_lower()
	var found: Array[Array] = []
	for command in all():
		if command.id == "input":   # inputs come by themselves
			continue
		var title: String = String(command.title).to_lower()
		var score := -1
		if wanted.is_empty():
			score = 0
		elif title == wanted or command.id == wanted:
			score = 100
		elif title.begins_with(wanted):
			score = 80
		elif String(command.id).begins_with(wanted):
			score = 70
		else:
			for word in (title + " " + String(command.find)).split(" ", false):
				if word.begins_with(wanted):
					score = maxi(score, 50)
			if score < 0 and wanted.length() > 2 and (title + " " + String(command.find) + " " + String(command.about).to_lower()).contains(wanted):
				score = 10
		if score >= 0:
			found.append([score, command])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var out: Array[Dictionary] = []
	for one: Array in found.slice(0, most):
		out.append(one[1])
	return out


## Whether `text` is a number a node can hold as it is: digits, a point, a sign, or pi, true, false.
static func is_number(text: String) -> bool:
	var t := text.strip_edges()
	if t in ["pi", "true", "false"]:
		return true
	if t.begins_with("-"):
		t = t.substr(1)
	if t.is_empty() or t.count(".") > 1:
		return false
	var mantissa := t
	var e := t.to_lower().find("e")
	if e > 0:
		mantissa = t.substr(0, e)
		var power := t.substr(e + 1)
		if power.begins_with("+") or power.begins_with("-"):
			power = power.substr(1)
		if power.is_empty() or not power.is_valid_int():
			return false
	return mantissa.replace(".", "").is_valid_int() and mantissa != "."
