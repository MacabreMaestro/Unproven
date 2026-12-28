class_name LogicKeys
extends RefCounted
## How logic links name the ends they join, for the editor, files, other players and the vehicles
## in the world alike. VehicleDesign.links maps an input to the output it takes:
##
##   "x,y,z"            the first input or output of the part that begins in that cell
##   "x,y,z/in/N"       input N (from 1) of a processor: it has as many as are linked, one after another
##   "x,y,z/in/Name"    another input of a part, by the name LogicPorts gives it ("Light", "Slider 2")
##   "x,y,z/out/Name"   the output of a processor of that name, as its code names it (output("Name", …)),
##                      or another output of a part, by the name LogicPorts gives it ("Slider 2")
##
## A new processor's inputs are named after what is linked to them: a knob or a dial by its name (set
## with the tune tool), a servo as "Servo angle", a hinge as "Hinge angle", an output of another
## processor by that output's name. The same name twice becomes "Name 2", "Name 3". Linking to its
## last ring adds one; unlinking one moves those after it up.
##
## Once its code is changed, or its inputs are set on its page, or it is loaded from the saved ones,
## a processor has inputs of its own (setting &"inputs": [[name, description], …]): that many, named
## so, whatever is linked to them; one that isn't linked stays where it is and gives 0.

const MOST_INPUTS := 64
const MOST_NAME := 32                # characters of a name
const MOST_CODE := 20000             # characters of a program (as the C++ takes)
const MOST_ABOUT := 160              # characters of the description of a processor's input
## The sizes of processor.
const PROCESSORS: Array[StringName] = [&"processor", &"processor_1x2", &"processor_2x2"]
## Parts the player names with the tune tool; the others are called what they are.
const NAMED: Array[StringName] = [&"knob", &"dial", &"processor", &"processor_1x2", &"processor_2x2", &"switch", &"button", &"light", &"indicator", &"bulb"]
## Parts lit by a colour (their Colour and On inputs): a light and a bulb also light what is round
## them; an indicator only glows.
const LAMPS: Array[StringName] = [&"light", &"indicator", &"bulb"]
## The program of a new processor.
const DEFAULT_CODE := "# Runs every frame. input(1) is the first input linked to this processor;\n# input(\"Name\") takes an input by the name of what is linked to it.\noutput(\"Output\", input(1) * 1.8)\n"


static func is_processor(id: StringName) -> bool:
	return id in PROCESSORS


## How many inputs a processor of this size has room for: a pin for each, four along each side of
## each block (PartVisuals.PINS_EACH).
static func input_room(id: StringName) -> int:
	return {&"processor": 16, &"processor_1x2": 24, &"processor_2x2": 32}.get(id, MOST_INPUTS)


## The smallest processor with room for `inputs` inputs: a saved program goes in the smallest that
## fits it (its name is shortened to what that size shows).
static func smallest_for(inputs: int) -> StringName:
	for id in PROCESSORS:
		if inputs <= input_room(id):
			return id
	return PROCESSORS[PROCESSORS.size() - 1]


## "x,y,z" of the part, whatever the key is.
static func part(key: String) -> String:
	var slash := key.find("/")
	return key if slash < 0 else key.substr(0, slash)


static func suffix(key: String) -> String:
	var slash := key.find("/")
	return "" if slash < 0 else key.substr(slash)


static func cell(key: String) -> Vector3i:
	var numbers := part(key).split(",")
	return Vector3i(int(numbers[0]), int(numbers[1]), int(numbers[2])) if numbers.size() == 3 else Vector3i.ZERO


static func key_of(at: Vector3i) -> String:
	return "%d,%d,%d" % [at.x, at.y, at.z]


## The same end of a part that moved by `by` cells (pasting).
static func moved(key: String, by: Vector3i) -> String:
	return key_of(cell(key) + by) + suffix(key)


static func input(at: Vector3i, slot: int) -> String:
	return "%s/in/%d" % [key_of(at), slot]


static func output(at: Vector3i, name: String) -> String:
	return "%s/out/%s" % [key_of(at), name]


## The number of a processor's input (from 1), 0 for any other key.
static func slot(key: String) -> int:
	var tail := suffix(key)
	return tail.substr(4).to_int() if tail.begins_with("/in/") and tail.substr(4).is_valid_int() else 0


## The name of a part's other input ("Light"), "" for any other key.
static func input_name(key: String) -> String:
	var tail := suffix(key)
	return tail.substr(4) if tail.begins_with("/in/") and not tail.substr(4).is_valid_int() else ""


static func named_input(at: Vector3i, name: String) -> String:
	return "%s/in/%s" % [key_of(at), name]


## The name of a processor's output, "" for any other key.
static func output_name(key: String) -> String:
	var tail := suffix(key)
	return tail.substr(5) if tail.begins_with("/out/") else ""


## Whether a key has one of the three forms (not whether there is such a part).
static func is_valid(key: String) -> bool:
	var numbers := part(key).split(",")
	if numbers.size() != 3 or not (numbers[0].is_valid_int() and numbers[1].is_valid_int() and numbers[2].is_valid_int()):
		return false
	var tail := suffix(key)
	if tail.is_empty():
		return true
	if tail.begins_with("/in/"):
		var number := tail.substr(4)
		if not number.is_valid_int():   # a named input
			return not number.is_empty() and number.length() <= MOST_NAME and not number.contains("/")
		return number.to_int() >= 1 and number.to_int() <= MOST_INPUTS
	if tail.begins_with("/out/"):
		var name := tail.substr(5)
		return not name.is_empty() and name.length() <= MOST_NAME
	return false


## A name as the player may give it: one line, at most MOST_NAME characters, no quotes or slashes
## (it is used in code, as input("Name")).
static func clean_name(text: String) -> String:
	var out := ""
	for character in text.strip_edges():
		if character.unicode_at(0) >= 32 and not character in ["\"", "\\", "/"]:
			out += character
	return out.substr(0, MOST_NAME).strip_edges()


## A processor's own inputs ([[name, description], …]) as they may be kept: names cleaned and made
## unique, at most MOST_INPUTS; [] for none (named after what is linked). null if it isn't such a list.
## Where the tiles of a processor's Logic tab are (LogicGraph.layout()): signature -> [x, y] (or
## [x, y, width, height] for a loop); null if it isn't one.
static func clean_layout(value: Variant) -> Variant:
	if not value is Dictionary or (value as Dictionary).size() > 4000:
		return null
	var out := {}
	for key: Variant in value:
		var at: Variant = value[key]
		if not key is String or (key as String).length() > 300 or not at is Array or not (at as Array).size() in [2, 4]:
			continue
		if not (at as Array).all(func(n: Variant) -> bool: return n is int or n is float):
			continue
		out[key] = [clampi(int(at[0]), 0, LogicGraph.MOST.x), clampi(int(at[1]), 0, LogicGraph.MOST.y)]
		if (at as Array).size() == 4:   # a loop's frame: its size in slots too
			out[key] += [clampi(int(at[2]), LogicGraph.LEAST_LOOP.x, LogicGraph.SLOTS.x), clampi(int(at[3]), LogicGraph.LEAST_LOOP.y, LogicGraph.SLOTS.y)]
	return out


static func clean_inputs(value: Variant) -> Variant:
	if not value is Array or (value as Array).size() > MOST_INPUTS:
		return null
	var names := PackedStringArray()
	var abouts := PackedStringArray()
	for entry: Variant in value:
		if not entry is Array or (entry as Array).size() != 2 or not entry[0] is String or not entry[1] is String:
			return null
		var name := clean_name(entry[0])
		names.append(name if not name.is_empty() else "Input %d" % (names.size() + 1))
		abouts.append(clean_about(entry[1]))
	names = unique(names)
	var out := []
	for i in names.size():
		out.append([names[i], abouts[i]])
	return out


static func clean_about(text: String) -> String:
	var out := ""
	for character in text.strip_edges():
		if character.unicode_at(0) >= 32:
			out += character
	return out.substr(0, MOST_ABOUT).strip_edges()


## The names of inputs as they are linked: the same name twice becomes "Name 2", "Name 3".
static func unique(names: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var seen := {}
	for name in names:
		var count: int = seen.get(name, 0) + 1
		seen[name] = count
		out.append(name if count == 1 else "%s %d" % [name, count])
	return out
