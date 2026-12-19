class_name PartCatalog
extends RefCounted
## Everything vehicles can be built from, as the inventory lists it. The geometry is in C++
## (src/core/building/parts.cpp) under the same id.
##
## Add a part: its shape there, one line here. A description is one or two short sentences with the
## words somebody would look for it by, and no words that belong to other parts: search() goes by them.

const ALL := "All"
## Tabs of the inventory, in this order.
const SECTIONS: Array[String] = [ALL, "Blocks", "Mechanical", "Electrical", "Pipes"]

## id -> [name, section, description]
const PARTS := {
	&"block": ["Block", "Blocks", "A solid cube, 0.2 m wide. The basis of every hull."],
	&"block_1x2": ["Long Block 1x2", "Blocks", "A solid block two cubes long."],
	&"block_1x4": ["Long Block 1x4", "Blocks", "A solid beam four cubes long."],
	&"plate_2x2": ["Plate 2x2", "Blocks", "A flat square for floors and walls, one cube thick."],
	&"plate_4x4": ["Plate 4x4", "Blocks", "A large flat square for floors, walls and decks, one cube thick."],
	&"block_2x2x2": ["Large Block 2x2x2", "Blocks", "A solid cube two wide. Fills up space quickly."],
	&"block_4x4x4": ["Huge Block 4x4x4", "Blocks", "A solid cube four wide. Fills up space quickly."],
	&"wedge": ["Wedge 1x1", "Blocks", "A steep slope of 45 degrees. Smooths edges and noses."],
	&"wedge_1x2": ["Wedge 1x2", "Blocks", "A slope two cubes long. Good for ramps and noses."],
	&"wedge_1x4": ["Wedge 1x4", "Blocks", "A gentle slope four cubes long. Good for ramps and wings."],
	&"wedge_2x1": ["Wide Wedge 2x1", "Blocks", "A steep slope two cubes wide."],
	&"wedge_4x1": ["Wide Wedge 4x1", "Blocks", "A steep slope four cubes wide."],
	&"corner": ["Corner", "Blocks", "Joins two slopes around the outside of a corner."],
	&"inner_corner": ["Inner Corner", "Blocks", "Joins two slopes on the inside of a corner."],
	&"pyramid": ["Pyramid", "Blocks", "A pointed tip with four slopes."],
	&"inverted_pyramid": ["Inverted Pyramid", "Blocks", "A block with a pyramid cut out of its top: a funnel or socket."],
	&"pivot": ["Pivot", "Mechanical", "A hinge. Whatever is built on its round side swings on its own: doors, hatches, flaps. Use it to open and close."],
	&"rotor": ["Rotor", "Mechanical", "Spins what is built on its round side, for show: it doesn't collide. Use it to start and stop. Propellers, fans, radars."],
	&"pipe_small": ["Small Pipe", "Pipes", "A thin round tube, 0.1 m across. Rails, handles, exhausts."],
	&"pipe_small_1x4": ["Long Small Pipe 1x4", "Pipes", "A thin round tube four cubes long. Rails, masts, antennas."],
	&"pipe_small_bend": ["Small Pipe Bend", "Pipes", "Turns a thin round tube by 90 degrees. An elbow."],
	&"pipe_large": ["Large Pipe", "Pipes", "A thick round tube, 0.2 m across. Axles, barrels, chimneys."],
	&"pipe_large_1x4": ["Long Large Pipe 1x4", "Pipes", "A thick round tube four cubes long. Axles, barrels, columns."],
	&"pipe_large_bend": ["Large Pipe Bend", "Pipes", "Turns a thick round tube by 90 degrees. An elbow."],
}

static var _numbers := {}   # id -> its number in C++


## The part's number for UnpBuild, -1 if there is no such part.
static func number_of(id: StringName) -> int:
	if _numbers.is_empty():
		var shapes := UnpBuild.get_shapes()
		for i in shapes.size():
			_numbers[StringName(shapes[i])] = i
	return _numbers.get(id, -1)


static func title_of(id: StringName) -> String:
	return PARTS[id][0] if PARTS.has(id) else ""


static func description_of(id: StringName) -> String:
	return PARTS[id][2] if PARTS.has(id) else ""


## "0.2 × 0.2 × 0.4 m"
static func size_text(id: StringName) -> String:
	var size := Vector3(UnpBuild.get_shape_size(number_of(id), 0)) * UnpBuild.get_grid()
	return "%.1f × %.1f × %.1f m" % [size.x, size.y, size.z]


## The parts of a section that fit all words of `query`, the best first: those with it in the name
## before those with it in the description. Words fit from their beginning: "pip" finds pipes.
static func search(query: String, section := ALL) -> Array[StringName]:
	var words := _words(query)
	var found: Array = []   # [worth, place in the list, id]
	var place := 0
	for id: StringName in PARTS:
		place += 1
		if section != ALL and PARTS[id][1] != section:
			continue
		var worth := _worth(" ".join(words), words, id)
		if worth > 0:
			found.append([-worth, place, id])
	found.sort()
	var out: Array[StringName] = []
	for entry: Array in found:
		out.append(entry[2])
	return out


static func _worth(query: String, words: PackedStringArray, id: StringName) -> int:
	if words.is_empty():
		return 1
	var title_words := _words(PARTS[id][0])
	var text_words := _words(PARTS[id][2])
	var title := " ".join(title_words)
	var out := 0
	for word in words:
		var best := 0
		for i in title_words.size():
			if title_words[i] == word:
				best = maxi(best, 40 if i == 0 else 30)
			elif title_words[i].begins_with(word):
				best = maxi(best, 25 if i == 0 else 20)
		for other in text_words:
			if other == word:
				best = maxi(best, 6)
			elif other.begins_with(word):
				best = maxi(best, 4)
		if best == 0:
			return 0
		out += best
	if title == query:
		out += 1000
	elif title.begins_with(query):
		out += 200
	return out


static func _words(text: String) -> PackedStringArray:
	var clean := ""
	for letter in text.to_lower():
		clean += letter if letter.is_valid_identifier() or letter.is_valid_int() or letter == "." else " "
	var out: PackedStringArray = []
	for word in clean.split(" ", false):
		if not word.trim_suffix(".").is_empty():
			out.append(word.trim_suffix("."))
	return out
