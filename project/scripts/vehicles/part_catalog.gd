class_name PartCatalog
extends RefCounted
## Everything vehicles can be built from, as the inventory lists it. The geometry is in C++
## (src/core/building/parts.cpp) under the same id.
##
## Add a part: its shape there, one line here (and in FAMILIES if it is a size of another). A
## description is one or two short sentences with the words somebody would look for it by, and no
## words that belong to other parts: search() goes by them.

const ALL := "All"
## Tabs of the inventory, in this order.
const SECTIONS: Array[String] = [ALL, "Blocks", "Glass", "Mechanical", "Controls", "Pipes"]

## id -> [name, section, description]
const PARTS := {
	&"block": ["Block", "Blocks", "A solid cube, 0.2 m wide. The basis of every hull."],
	&"wedge": ["Wedge 1x1", "Blocks", "A slope of 45 degrees. Smooths edges and noses."],
	&"wedge_1x2": ["Wedge 1x2", "Blocks", "A slope two cubes long. Ramps and noses."],
	&"wedge_1x4": ["Wedge 1x4", "Blocks", "A gentle slope four cubes long. Ramps and wings."],
	&"wedge_1x8": ["Wedge 1x8", "Blocks", "A very gentle slope eight cubes long. Long ramps and hulls."],
	&"corner": ["Corner 1x1", "Blocks", "Joins two slopes around the outside of a corner."],
	&"corner_2x2": ["Corner 2x2", "Blocks", "Joins two slopes two cubes long around the outside of a corner."],
	&"corner_4x4": ["Corner 4x4", "Blocks", "Joins two slopes four cubes long around the outside of a corner."],
	&"corner_8x8": ["Corner 8x8", "Blocks", "Joins two slopes eight cubes long around the outside of a corner."],
	&"corner_1x2": ["Corner 1x2", "Blocks", "Joins a steep slope and one two cubes long around the outside of a corner."],
	&"corner_2x4": ["Corner 2x4", "Blocks", "Joins slopes two and four cubes long around the outside of a corner."],
	&"corner_4x8": ["Corner 4x8", "Blocks", "Joins slopes four and eight cubes long around the outside of a corner."],
	&"inner_corner": ["Inner Corner 1x1", "Blocks", "Joins two slopes on the inside of a corner."],
	&"inner_corner_2x2": ["Inner Corner 2x2", "Blocks", "Joins two slopes two cubes long on the inside of a corner."],
	&"inner_corner_4x4": ["Inner Corner 4x4", "Blocks", "Joins two slopes four cubes long on the inside of a corner."],
	&"inner_corner_8x8": ["Inner Corner 8x8", "Blocks", "Joins two slopes eight cubes long on the inside of a corner."],
	&"inner_corner_1x2": ["Inner Corner 1x2", "Blocks", "Joins a steep slope and one two cubes long on the inside of a corner."],
	&"inner_corner_2x4": ["Inner Corner 2x4", "Blocks", "Joins slopes two and four cubes long on the inside of a corner."],
	&"inner_corner_4x8": ["Inner Corner 4x8", "Blocks", "Joins slopes four and eight cubes long on the inside of a corner."],
	&"pyramid": ["Pyramid 1x1", "Blocks", "A tip where three slopes meet. Rounds off corners of a hull."],
	&"pyramid_1x2": ["Pyramid 1x2", "Blocks", "A tip where three slopes meet, two cubes long."],
	&"pyramid_1x4": ["Pyramid 1x4", "Blocks", "A tip where three slopes meet, four cubes long."],
	&"pyramid_1x8": ["Pyramid 1x8", "Blocks", "A tip where three slopes meet, eight cubes long."],
	&"pyramid_2x2": ["Pyramid 2x2", "Blocks", "A tip where three slopes meet, two cubes wide each way."],
	&"inverse_pyramid": ["Inverse Pyramid 1x1", "Blocks", "A block with a pyramid's tip cut off. Fills the gaps between pyramids on a slanted face."],
	&"inverse_pyramid_1x2": ["Inverse Pyramid 1x2", "Blocks", "A block two cubes long with a pyramid's tip cut off."],
	&"inverse_pyramid_1x4": ["Inverse Pyramid 1x4", "Blocks", "A block four cubes long with a pyramid's tip cut off."],
	&"inverse_pyramid_1x8": ["Inverse Pyramid 1x8", "Blocks", "A block eight cubes long with a pyramid's tip cut off."],
	&"inverse_pyramid_2x2": ["Inverse Pyramid 2x2", "Blocks", "A block two cubes wide each way with a pyramid's tip cut off."],
	&"panel": ["Panel", "Blocks", "A thin wall, half a cube thick. Stretch it along its face for walls, floors and partitions."],
	&"panel_triangle": ["Triangle Panel", "Blocks", "A thin wall in the shape of a right triangle, half a cube thick. Gable ends and sloped walls."],
	&"panel_mitre": ["Mitred Panel", "Blocks", "A thin wall cut at 45 degrees at one end. Two in one cube make the square corner of two walls."],
	&"panel_slope": ["Sloped Panel", "Blocks", "A thin wall at 45 degrees across a cube, flush with the slope of a wedge. Its ends meet straight panels."],
	&"panel_tip": ["Panel Corner", "Blocks", "A small triangle, a cube long, that fills the inside corner where two thin walls meet."],
	&"glass": ["Glass", "Glass", "A clear pane flush with the side of its cube. Stretch it for large windows; panes side by side join with no seam."],
	&"glass_triangle": ["Triangle Glass", "Glass", "A clear pane in the shape of a right triangle, flush with the side of its cube."],
	&"glass_slope": ["Sloped Glass 1x1", "Glass", "A clear pane in the place of a wedge's slope, flush with the wedges around it."],
	&"glass_slope_1x2": ["Sloped Glass 1x2", "Glass", "A clear pane in the place of the slope of a wedge two cubes long."],
	&"glass_slope_1x4": ["Sloped Glass 1x4", "Glass", "A clear pane in the place of the slope of a wedge four cubes long."],
	&"glass_slope_1x8": ["Sloped Glass 1x8", "Glass", "A clear pane in the place of the slope of a wedge eight cubes long."],
	&"glass_corner": ["Corner Glass", "Glass", "Clear panes in the place of the two slopes of a corner block."],
	&"glass_pyramid": ["Pyramid Glass", "Glass", "A clear pane in the place of the slope of a pyramid."],
	&"glass_frame_edge": ["Framed Glass, One Edge", "Glass", "Glass with a frame on one edge, a quarter of a cube wide. Paint the frame on its own."],
	&"glass_frame_sides": ["Framed Glass, Two Sides", "Glass", "Glass with a frame on two opposite edges: a bar between two windows."],
	&"glass_frame_corner": ["Framed Glass, Corner", "Glass", "Glass with a frame on two edges that meet: the corner of a framed window."],
	&"glass_frame_end": ["Framed Glass, Three Edges", "Glass", "Glass with a frame on three edges: the end of a framed window one cube wide."],
	&"glass_frame_all": ["Framed Glass, All Edges", "Glass", "Glass with a frame all round: a small framed window."],
	&"servo": ["Servo 1x1", "Mechanical", "Turns its round head to an angle, or spins it. What is built on the head moves with it."],
	&"servo_3x3": ["Servo 3x3", "Mechanical", "A large, strong servo with a head two cubes across. Turntables, wheels, turrets."],
	&"hinge": ["Hinge 1x1", "Mechanical", "Swings what is built on its top up to 90 degrees either way. Doors, hatches, flaps."],
	&"hinge_bent": ["Bent Hinge 1x1", "Mechanical", "A hinge folded at a right angle that opens up to 180 degrees one way. Lids and tailgates."],
	&"hinge_3x3": ["Hinge 3x3", "Mechanical", "A large, strong hinge: a strip of three that swings up to 90 degrees either way."],
	&"hinge_half": ["One-Way Hinge 1x1", "Mechanical", "A hinge that swings up to 90 degrees to one side only, closed flush on the other. Paint the cover."],
	&"hinge_bent_half": ["One-Way Bent Hinge 1x1", "Mechanical", "A hinge folded at a right angle that opens flat and no further, closed flush on its back."],
	&"dial": ["Dial", "Controls", "A round control with a pointer: turned by the player or by logic, it gives a value."],
	&"knob": ["Knob", "Controls", "A small knob turned with the vehicle controls. Gives a value between its lowest and highest."],
	&"switch": ["Switch", "Controls", "A toggle flipped with Use. Gives 0 or 1, or with three positions 0, 1 or 2."],
	&"button": ["Button", "Controls", "A push button pressed with Use. Gives 1 while it is held down, or as a toggle on until pressed again."],
	&"slider": ["Slider Panel", "Controls", "Up to three sliders moved with the vehicle controls. Each gives a value between its lowest and highest."],
	&"light": ["Light", "Controls", "A lamp sunk into a block, lit in any colour. Shines all round, or as a spotlight."],
	&"processor": ["Processor", "Controls", "A small computer: a program of your own works out what it gives from what it takes."],
	&"processor_1x2": ["Processor 1x2", "Controls", "A larger processor, one cube by two, with room for a longer name."],
	&"processor_2x2": ["Processor 2x2", "Controls", "A large processor, two cubes by two, with room for many pins."],
	&"pipe_small": ["Small Pipe", "Pipes", "A thin round tube, 0.1 m across. Rails, handles, masts."],
	&"pipe_small_bend": ["Small Pipe Bend", "Pipes", "Turns a thin round tube by 90 degrees. An elbow."],
	&"pipe_large": ["Large Pipe", "Pipes", "A thick round tube, 0.2 m across. Axles, barrels, chimneys."],
	&"pipe_large_bend": ["Large Pipe Bend", "Pipes", "Turns a thick round tube by 90 degrees. An elbow."],
	&"pipe_small_end": ["Small Pipe End", "Pipes", "A thin pipe junction: closes a pipe with a round knot."],
	&"pipe_small_tee": ["Small Pipe Tee", "Pipes", "A thin pipe junction: a straight run with one branch to the side."],
	&"pipe_small_corner": ["Small Pipe Corner", "Pipes", "A thin pipe junction: three ways at right angles to each other."],
	&"pipe_small_cross": ["Small Pipe Cross", "Pipes", "A thin pipe junction: four ways in one flat cross."],
	&"pipe_small_tee_corner": ["Small Pipe Tee Corner", "Pipes", "A thin pipe junction: a straight run with two branches at right angles to each other."],
	&"pipe_small_five": ["Small Pipe 5-Way", "Pipes", "A thin pipe junction: five ways: all but one side."],
	&"pipe_small_six": ["Small Pipe 6-Way", "Pipes", "A thin pipe junction: all six ways."],
	&"pipe_large_end": ["Large Pipe End", "Pipes", "A thick pipe junction: closes a pipe with a round knot."],
	&"pipe_large_tee": ["Large Pipe Tee", "Pipes", "A thick pipe junction: a straight run with one branch to the side."],
	&"pipe_large_corner": ["Large Pipe Corner", "Pipes", "A thick pipe junction: three ways at right angles to each other."],
	&"pipe_large_cross": ["Large Pipe Cross", "Pipes", "A thick pipe junction: four ways in one flat cross."],
	&"pipe_large_tee_corner": ["Large Pipe Tee Corner", "Pipes", "A thick pipe junction: a straight run with two branches at right angles to each other."],
	&"pipe_large_five": ["Large Pipe 5-Way", "Pipes", "A thick pipe junction: five ways: all but one side."],
	&"pipe_large_six": ["Large Pipe 6-Way", "Pipes", "A thick pipe junction: all six ways."],
}

## The other hand of a part that isn't its own mirror image: made by mirroring, not listed.
const HANDS := {&"corner_2x1": &"corner_1x2", &"corner_4x2": &"corner_2x4", &"corner_8x4": &"corner_4x8",
	&"inner_corner_2x1": &"inner_corner_1x2", &"inner_corner_4x2": &"inner_corner_2x4", &"inner_corner_8x4": &"inner_corner_4x8"}

## Parts that are sizes of one another, the one shown in the inventory first.
const FAMILIES := {
	&"wedge": [&"wedge", &"wedge_1x2", &"wedge_1x4", &"wedge_1x8"],
	&"corner": [&"corner", &"corner_2x2", &"corner_4x4", &"corner_8x8", &"corner_1x2", &"corner_2x4", &"corner_4x8"],
	&"inner_corner": [&"inner_corner", &"inner_corner_2x2", &"inner_corner_4x4", &"inner_corner_8x8", &"inner_corner_1x2",
		&"inner_corner_2x4", &"inner_corner_4x8"],
	&"pyramid": [&"pyramid", &"pyramid_1x2", &"pyramid_1x4", &"pyramid_1x8", &"pyramid_2x2"],
	&"inverse_pyramid": [&"inverse_pyramid", &"inverse_pyramid_1x2", &"inverse_pyramid_1x4", &"inverse_pyramid_1x8", &"inverse_pyramid_2x2"],
	&"servo": [&"servo", &"servo_3x3"],
	&"panel": [&"panel", &"panel_triangle", &"panel_mitre", &"panel_slope", &"panel_tip"],
	&"glass": [&"glass", &"glass_triangle", &"glass_slope", &"glass_slope_1x2", &"glass_slope_1x4", &"glass_slope_1x8", &"glass_corner", &"glass_pyramid"],
	&"glass_frame_edge": [&"glass_frame_edge", &"glass_frame_sides", &"glass_frame_corner", &"glass_frame_end", &"glass_frame_all"],
	&"processor": [&"processor", &"processor_1x2", &"processor_2x2"],
	&"hinge": [&"hinge", &"hinge_bent", &"hinge_3x3", &"hinge_half", &"hinge_bent_half"],
	&"pipe_small": [&"pipe_small", &"pipe_small_bend", &"pipe_small_end", &"pipe_small_tee", &"pipe_small_corner", &"pipe_small_cross",
		&"pipe_small_tee_corner", &"pipe_small_five", &"pipe_small_six"],
	&"pipe_large": [&"pipe_large", &"pipe_large_bend", &"pipe_large_end", &"pipe_large_tee", &"pipe_large_corner", &"pipe_large_cross",
		&"pipe_large_tee_corner", &"pipe_large_five", &"pipe_large_six"],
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
	id = HANDS.get(id, id)
	return PARTS[id][0] if PARTS.has(id) else ""


static func description_of(id: StringName) -> String:
	id = HANDS.get(id, id)
	return PARTS[id][2] if PARTS.has(id) else ""


## The id of a part's number, &"" if there is none.
static func id_of(number: int) -> StringName:
	var shapes := UnpBuild.get_shapes()
	return StringName(shapes[number]) if number >= 0 and number < shapes.size() else &""


## The family a part is of (the id of its first), or the part itself.
static func family_of(id: StringName) -> StringName:
	id = HANDS.get(id, id)
	for family: StringName in FAMILIES:
		if id in FAMILIES[family]:
			return family
	return id


## All sizes of the family a part is of: only itself if it has none.
static func variants_of(id: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	out.assign(FAMILIES.get(family_of(id), [id]))
	return out


## What the inventory shows: one of each family.
static func is_shown(id: StringName) -> bool:
	return PARTS.has(id) and family_of(id) == id


## "1x1 wedge", for the slot readouts.
static func short_title(id: StringName) -> String:
	var title := title_of(id)
	var words := title.split(" ")
	if words.size() > 1 and words[-1].contains("x"):
		return "%s %s" % [words[-1], " ".join(words.slice(0, -1)).to_lower()]
	return title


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
		if not out.has(entry[2]):
			out.append(entry[2])
	return out


## As search(), but each family once, as the inventory shows it.
static func search_families(query: String, section := ALL) -> Array[StringName]:
	var out: Array[StringName] = []
	for id in search(query, section):
		if not out.has(family_of(id)):
			out.append(family_of(id))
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
