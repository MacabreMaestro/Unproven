class_name VehicleDesign
extends RefCounted
## A vehicle as it is built: the parts (UnpBuild, C++), its name, where in the area of the editor it
## stands, and what is set for its parts (`settings`) and how they are linked (`links`). No drawing
## here, so the editor, files, other players and the vehicles in the world all use the same thing.
##
## The area: `area` cells each way (AREA at most; each vehicle editor has its own, EditorStations), its near edge FRONT metres behind the editor (the side away from
## its screen, EditorStations), its bottom level with it. Its frame has x to the right and -z away from the editor, 0 at the middle of the near edge.
##
## Settings and links are keyed by the cell a part begins in ("x,y,z"; links to and from processors
## have more, LogicKeys). They aren't undone with the parts; what belongs to parts that are gone is
## dropped when the vehicle is saved or spawned. Knobs, dials and processors also have a name
## (setting &"name"), and processors their program (setting &"code") and maybe inputs of their own
## (setting &"inputs", LogicKeys).

const GRID := 0.2          # metres
const AREA := 500          # cells: the largest
const LEAST_AREA := 25     # cells: the smallest
const FRONT := 1.0         # metres
const ABOVE := 1           # cells: how high it is put above the ground

signal changed(chunks: Array)        # these chunks have to be drawn again
signal replaced                      # everything may be different
signal stepped(bytes: PackedByteArray)   # what was changed here, for others who build along
signal extras_changed                # settings or links
signal extra_set(op: Array)          # a setting or link changed here (apply_extra()), for others who build along

var build := UnpBuild.new()
var name := ""                       # "" = never saved
var file := ""                       # where (VehicleLibrary)
var locked := false                  # somebody else's, only to look at
var area := Vector3i.ONE * AREA      # cells: of the vehicle editor it is in now
var unsaved := false                 # changed since it was last saved (or begun)
var shift := Vector3i.ZERO           # moved by the move tool
var fixed := Vector3i.ZERO           # where it stands if it isn't centred by itself
var settings := {}                   # "x,y,z" -> {setting: value}: speeds, ranges (PART_SETTINGS)
var links := {}                      # an input -> the output it takes (LogicKeys)
var _holding := false                # many settings at once: extras_changed after the last
var _outputs_seen := {}              # "room:code" -> the outputs it names (outputs_of())
## What can be set for a part: id -> [[setting, label, default, lowest, highest, step]], a bool for a switch.
## A choice has its names last: [setting, label, default, 0, last, 1, [names]] (a whole number).
const PART_SETTINGS := {
	&"crankshaft_small": ENGINE_SETTINGS, &"crankshaft_medium": ENGINE_SETTINGS, &"crankshaft_large": ENGINE_SETTINGS, &"crankshaft_huge": ENGINE_SETTINGS,
	&"radial_small": ENGINE_SETTINGS, &"radial_medium": ENGINE_SETTINGS, &"radial_large": ENGINE_SETTINGS,
	&"servo": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0], [&"spin", "Free spin", false]],
	&"servo_3x3": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0], [&"spin", "Free spin", false]],
	&"hinge": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_bent": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_3x3": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_half": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_bent_half": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_heavy": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_heavy_large": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"servo_heavy": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"servo_heavy_turned": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"servo_heavy_large": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"servo_heavy_large_turned": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"carriage": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"carriage_heavy": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"knob": [[&"min", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max", "Highest", 100.0, -100000.0, 100000.0, 0.01],
		[&"start", "Value at spawn", 0.0, -100000.0, 100000.0, 0.01], [&"step", "Step", 1.0, 0.01, 1000.0, 0.01],
		[&"sensitivity", "Sensitivity (per second held)", 50.0, 0.1, 10000.0, 0.1]],
	&"dial": [[&"min", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max", "Highest", 100.0, -100000.0, 100000.0, 0.01]],
	&"switch": [[&"style", "Style", 0.0, 0.0, 2.0, 1.0, ["Rocker", "Toggle", "Lever"]], [&"three", "Three positions", false],
		[&"start", "Position at spawn", 0.0, 0.0, 2.0, 1.0]],
	&"button": [[&"style", "Style", 0.0, 0.0, 2.0, 1.0, ["Round", "Square", "Mushroom"]], [&"toggle", "Toggle (stays on until pressed again)", false]],
	&"light": [[&"brightness", "Brightness", 50.0, 0.0, 100.0, 1.0], [&"reach", "Reach (meters)", 30.0, 1.0, 120.0, 0.5],
		[&"spot", "Spotlight", false], [&"angle", "Spotlight width (°)", 40.0, 5.0, 80.0, 1.0]],
	&"indicator": [[&"style", "Style", 0.0, 0.0, 2.0, 1.0, ["Round", "Square", "Triangle"]]],
	&"bulb": [[&"style", "Style", 0.0, 0.0, 1.0, 1.0, ["Bare", "Caged"]], [&"brightness", "Brightness", 50.0, 0.0, 100.0, 1.0],
		[&"reach", "Reach (meters)", 30.0, 1.0, 120.0, 0.5]],
	# Each slider has its own name (&"name", &"name_2", &"name_3": SLIDER_NAMES), lowest, highest and start.
	&"slider": [[&"count", "Sliders", 3.0, 1.0, 3.0, 1.0], [&"sensitivity", "Speed (held)", 50.0, 1.0, 100.0, 1.0],
		[&"min", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max", "Highest", 100.0, -100000.0, 100000.0, 0.01],
		[&"start", "Value at spawn", 0.0, -100000.0, 100000.0, 0.01],
		[&"min_2", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max_2", "Highest", 100.0, -100000.0, 100000.0, 0.01],
		[&"start_2", "Value at spawn", 0.0, -100000.0, 100000.0, 0.01],
		[&"min_3", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max_3", "Highest", 100.0, -100000.0, 100000.0, 0.01],
		[&"start_3", "Value at spawn", 0.0, -100000.0, 100000.0, 0.01]],
	# Of a drivetrain: read in C++ too (apply_settings(), drive_info.cpp), with the same ranges.
	&"wheel": [[&"diameter", "Diameter (% of its box)", 95.0, 70.0, 100.0, 1.0], [&"steering", "Steering", 0.0, 0.0, 3.0, 1.0, ["Automatic", "Off", "Normal", "Reversed"]],
		[&"steer_most", "Largest steering angle (°)", 30.0, 5.0, 45.0, 1.0], [&"powered", "Powered", true],
		[&"tire", "Tire", 0.0, 0.0, 5.0, 1.0, ["All-Terrain", "Road", "Mud", "Snow", "Sand", "Solid"]], [&"pressure", "Tire pressure", 50.0, 0.0, 100.0, 1.0],
		[&"brakes", "Brake strength", 100.0, 0.0, 100.0, 1.0]],
	&"gearbox_small": [[&"gear_kind", "Kind", 0.0, 0.0, 2.0, 1.0, ["Automatic", "Manual", "Variable"]], [&"gears", "Number of gears", 8.0, 1.0, 8.0, 1.0],
		[&"low", "Lowest gear (turns in for one out)", 5.0, 1.0, 12.0, 0.1], [&"high", "Highest gear (turns in for one out)", 1.0, 0.5, 3.0, 0.05],
		[&"gear_1", "Gear 1 (0: even steps)", 0.0, 0.0, 12.0, 0.05], [&"gear_2", "Gear 2 (0: even steps)", 0.0, 0.0, 12.0, 0.05], [&"gear_3", "Gear 3 (0: even steps)", 0.0, 0.0, 12.0, 0.05], [&"gear_4", "Gear 4 (0: even steps)", 0.0, 0.0, 12.0, 0.05],
		[&"gear_5", "Gear 5 (0: even steps)", 0.0, 0.0, 12.0, 0.05], [&"gear_6", "Gear 6 (0: even steps)", 0.0, 0.0, 12.0, 0.05], [&"gear_7", "Gear 7 (0: even steps)", 0.0, 0.0, 12.0, 0.05], [&"gear_8", "Gear 8 (0: even steps)", 0.0, 0.0, 12.0, 0.05]],
	&"transfer_case": [[&"low_range", "Low range (turns in for one out)", 2.0, 1.0, 5.0, 0.1], [&"range", "Low range at spawn", false], [&"lock", "Locked", false]],
	&"differential": [[&"ratio", "Gearing (turns in for one out)", 6.6, 1.0, 20.0, 0.1], [&"lock", "Locked", false]],
	&"leaf_axle": [[&"ratio", "Gearing (turns in for one out)", 6.6, 1.0, 20.0, 0.1], [&"lock", "Locked", false],
		[&"travel", "Spring travel (cm)", 16.0, 4.0, 30.0, 1.0], [&"height", "Ride height (cm)", 0.0, -8.0, 12.0, 1.0],
		[&"stiffness", "Spring stiffness", 50.0, 0.0, 100.0, 1.0], [&"damping", "Damping", 50.0, 0.0, 100.0, 1.0], [&"anti_roll", "Anti-roll", 50.0, 0.0, 100.0, 1.0]],
	&"wishbone": [[&"travel", "Spring travel (cm)", 16.0, 4.0, 30.0, 1.0], [&"height", "Ride height (cm)", 0.0, -8.0, 12.0, 1.0],
		[&"stiffness", "Spring stiffness", 50.0, 0.0, 100.0, 1.0], [&"damping", "Damping", 50.0, 0.0, 100.0, 1.0], [&"anti_roll", "Anti-roll", 50.0, 0.0, 100.0, 1.0]],
}
## Of a whole engine: every section has the same (set_engine()). Read in C++ too (apply_engine_settings()).
const ENGINE_SETTINGS := [[&"power", "Power (%)", 100.0, 20.0, 100.0, 1.0], [&"revs", "Rev Limit (%)", 100.0, 50.0, 100.0, 1.0],
	[&"idle", "Idle Speed (%)", 100.0, 70.0, 200.0, 1.0], [&"flywheel", "Flywheel", 50.0, 0.0, 100.0, 1.0]]
const SLIDER_NAMES: Array[StringName] = [&"name", &"name_2", &"name_3"]
## Characters of a processor's name, which its top shows: as many as fit across it at one size, in
## two rows on a 2x2.
const PROCESSOR_NAMES := {&"processor": 4, &"processor_1x2": 8, &"processor_2x2": 16}
## What a space closed off on every side becomes in the world (UnpBuild.get_volumes()). Kept as the
## setting VOLUME of one cell in it (its "first"); a space without one is a room. [id, name, what it is].
const VOLUME := &"volume"
const VOLUME_KINDS: Array = [
	[&"room", "Room", "Can be walked in. Everything inside is drawn and solid, and moves as built."],
	[&"solid", "Solid", "Filled: the inside and its walls are one solid body, still drawn. Doors in its walls still open; bodies inside become secondary."],
	[&"hidden", "Hidden", "Filled and not drawn inside: one solid body out to the outside of its walls. Servos and hinges in it or its walls are fixed, unless what they turn is outside it. Logic in it still works."],
]


func _init() -> void:
	_begin()


func _begin() -> void:
	build.clear()
	build.begin()
	build.place(Vector3i.ZERO, PartCatalog.number_of(&"block"), 0, 0, 0, 0xFFFFFF)
	build.end(1)
	build.forget_steps()
	settings = {}
	links = {}


## True for the single block every vehicle begins with.
func is_new() -> bool:
	return name.is_empty() and not unsaved and build.get_count() == 1 and shift == Vector3i.ZERO and settings.is_empty() and links.is_empty()


func reset() -> void:
	name = ""
	file = ""
	shift = Vector3i.ZERO
	_begin()
	unsaved = false
	replaced.emit()


## Runs `action` with the build; all it changes is one step to undo. False if nothing changed.
func edit(action: Callable) -> bool:
	if locked:
		return false
	build.begin()
	action.call(build)
	return _after(build.end(int(Settings.get_value("editor", "undo_steps"))), true)


func undo() -> bool:
	return not locked and _after(build.undo(), true)


func redo() -> bool:
	return not locked and _after(build.redo(), true)


## A change somebody else made.
func take_step(bytes: PackedByteArray) -> void:
	_after(build.take_step(bytes), false)


func _after(chunks: Array, own: bool) -> bool:
	if chunks.is_empty():
		return false
	unsaved = true
	changed.emit(chunks)
	if own:
		stepped.emit(build.get_step())
	return true


func move_by(cells: Vector3i) -> void:
	shift += cells
	unsaved = true


## The cells it spans, in metres.
func bounds() -> AABB:
	if build.get_count() == 0:
		return AABB(Vector3.ZERO, Vector3.ONE * GRID)
	var low := build.get_low()
	return AABB(Vector3(low) * GRID, Vector3(build.get_high() - low + Vector3i.ONE) * GRID)


## Where cell 0 of the build is in the area, in cells. `centred`: in the middle of the near edge
## and just above the ground, wherever its parts are.
func place_in_area(centred: bool) -> Vector3i:
	var low := build.get_low()
	var high := build.get_high()
	var at := (middle() if centred else fixed) + shift
	var least := area_low() - low
	return at.clamp(least, (area_high() - high - Vector3i.ONE).max(least))   # (one larger than the area stands on its floor)


## The cells of the area: from this one ...
func area_low() -> Vector3i:
	return Vector3i(-area.x / 2, 0, -area.z)


## ... to the one before this.
func area_high() -> Vector3i:
	return Vector3i(area.x - area.x / 2, area.y, 0)


## Whether the vehicle fits in the area.
func is_in_area() -> bool:
	return build.get_count() == 0 or not _exceeds(build.get_high() - build.get_low() + Vector3i.ONE, area)


## Whether parts can be added at these cells without the vehicle becoming larger than the area. One that is
## already (from a larger editor) can be worked on, but not grow that way.
func has_room_for(low: Vector3i, high: Vector3i) -> bool:
	if build.get_count() == 0:
		return not _exceeds(high - low + Vector3i.ONE, area)
	var now := build.get_high() - build.get_low() + Vector3i.ONE
	return not _exceeds(build.get_high().max(high) - build.get_low().min(low) + Vector3i.ONE, area.max(now))


static func _exceeds(size: Vector3i, most: Vector3i) -> bool:
	return size.x > most.x or size.y > most.y or size.z > most.z


## Where it stands if it is centred.
func middle() -> Vector3i:
	var low := build.get_low()
	var high := build.get_high()
	return Vector3i(-floori((low.x + high.x + 1) / 2.0), ABOVE - low.y, -high.z - 1)


## Keeps `shift` to what the area allows, so that dragging against its edge doesn't add up.
func settle(centred: bool) -> void:
	shift = place_in_area(centred) - (middle() if centred else fixed)


## Puts right what isn't as it should be (the whole build in bytes), without taking it for another vehicle.
func correct(bytes: PackedByteArray) -> bool:
	var chunks := build.get_chunks()
	if not build.take_bytes(bytes):
		return false
	for chunk: Vector3i in build.get_chunks():
		if not chunks.has(chunk):
			chunks.append(chunk)
	changed.emit(chunks)
	return true


## A part's box in cells: its `size` if it has one (UnpBuild.get_part() gives it; a stretched part's
## differs from its shape's), else its shape's in its turn.
static func box_of(part: Dictionary) -> Vector3i:
	var size: Vector3i = part.get("size", Vector3i.ZERO)
	return size if size != Vector3i.ZERO else UnpBuild.get_shape_size(int(part.shape), int(part.turn))


## A part's box ({shape, turn, size?}) as it is before it is turned: what stays the same when it is
## turned another way.
static func own_box_of(part: Dictionary) -> Vector3i:
	return Vector3i((UnpBuild.get_turn_basis(int(part.turn)).inverse() * Vector3(box_of(part))).round().abs())


## The box `own` (own_box_of()) turned by `turn`.
static func turned_box(own: Vector3i, turn: int) -> Vector3i:
	return Vector3i((UnpBuild.get_turn_basis(turn) * Vector3(own)).round().abs())


## What a part is known by: where its box begins and its turn (two can begin in one cell).
static func spot_of(part: Dictionary) -> Vector4i:
	var at: Vector3i = part.at
	return Vector4i(at.x, at.y, at.z, int(part.turn))


# ------------------------------------------------------------------ settings and links

## What a part's settings and links are kept by: the cell that is its own (UnpBuild.get_part()'s `key`; for
## nearly all parts the one their box begins in). `at`, below, is always this cell.
static func key_of(cell: Vector3i) -> String:
	return "%d,%d,%d" % [cell.x, cell.y, cell.z]


static func cell_of(key: String) -> Vector3i:
	return LogicKeys.cell(key)


## The id of the part whose settings and links go by a cell, &"" if none do.
func id_at(cell: Vector3i) -> StringName:
	var part := build.get_keyed(cell)
	return PartCatalog.id_of(part.shape) if not part.is_empty() else &""


## An end of a link (LogicKeys) or "x,y,z" as it is written now. Until 0.3.7 a part went by the cell its
## box begins in, where another part can begin too: then the one that has settings or links is meant.
static func own_key(its_build: UnpBuild, key: String) -> String:
	var at := LogicKeys.cell(key)
	var part := its_build.get_keyed(at)
	if part.is_empty():
		return key
	if not _has_extras(PartCatalog.id_of(part.shape)):
		for other: Dictionary in its_build.get_parts_in(at, at):
			if other.at == at and _has_extras(PartCatalog.id_of(other.shape)):
				part = other
				break
	return key_of(part.key) + LogicKeys.suffix(key) if part.key != at and _has_extras(PartCatalog.id_of(part.shape)) else key


static func _has_extras(id: StringName) -> bool:
	return PART_SETTINGS.has(id) or id in LogicKeys.NAMED or LogicPorts.has_ports(id)


## Settings and links of a build (own_key()): [settings, links].
static func own_keys(its_build: UnpBuild, its_settings: Dictionary, its_links: Dictionary) -> Array:
	var out_settings := {}
	var out_links := {}
	var moved := its_build.get_moved_keys()   # parts that go by another cell than in the file
	var own := func(key: String) -> String:
		var at := LogicKeys.cell(key)
		return key_of(moved[at]) + LogicKeys.suffix(key) if moved.has(at) else own_key(its_build, key)
	for key: String in its_settings:
		if its_settings[key].has(VOLUME):   # the mark of a space: of the cell itself
			out_settings.get_or_add(key, {})[VOLUME] = its_settings[key][VOLUME]
		for setting: Variant in its_settings[key]:
			if setting != VOLUME:
				out_settings.get_or_add(own.call(key), {})[setting] = its_settings[key][setting]
	for key: String in its_links:
		out_links[own.call(key)] = own.call(its_links[key])
	return [out_settings, out_links]


func get_setting(cell: Vector3i, setting: StringName) -> Variant:
	var of: Dictionary = settings.get(key_of(cell), {})
	if of.has(setting):
		return of[setting]
	var id := id_at(cell)
	if setting == &"name" and id in LogicKeys.NAMED:   # a processor's top is blank until it is named
		return "" if LogicKeys.is_processor(id) else PartCatalog.title_of(id)
	if id == &"slider" and setting in SLIDER_NAMES:
		return "Slider %d" % (SLIDER_NAMES.find(setting) + 1)
	if LogicKeys.is_processor(id):
		if setting == &"code":
			return LogicKeys.DEFAULT_CODE
		if setting == &"inputs":
			return []
		if setting == &"layout":
			return {}
	for entry: Array in PART_SETTINGS.get(id, []):
		if entry[0] == setting:
			return entry[2]
	return null


## What a setting of a part of kind `id` is until it is set (PART_SETTINGS), null if it has no such.
static func default_of(id: StringName, setting: StringName) -> Variant:
	for entry: Array in PART_SETTINGS.get(id, []):
		if entry[0] == setting:
			return entry[2]
	return null


func set_setting(cell: Vector3i, setting: StringName, value: Variant) -> void:
	if not locked:
		apply_extra(["set", key_of(cell), String(setting), value])


## The sections of the engine the part with this key is of ([] for any other part): UnpBuild.get_part()s.
func engine_at(cell: Vector3i) -> Array:
	var part := build.get_keyed(cell)
	return build.get_engine_at(part.at, int(part.turn)) if not part.is_empty() and LogicPorts.is_engine(PartCatalog.id_of(part.shape)) else []


## Which section's settings an engine goes by: the first that has any, as in C++ (apply_engine_settings()).
func engine_cell(cell: Vector3i) -> Vector3i:
	for section: Dictionary in engine_at(cell):
		for entry: Array in ENGINE_SETTINGS:
			if (settings.get(key_of(section.key), {}) as Dictionary).has(entry[0]):
				return section.key
	return cell


## A setting of a whole engine: all its sections get it, and the others as they are, so that it stays as it
## is whichever of them is taken away.
func set_engine(cell: Vector3i, setting: StringName, value: Variant) -> void:
	var from := engine_cell(cell)
	var now := {}
	for entry: Array in ENGINE_SETTINGS:
		now[entry[0]] = value if entry[0] == setting else get_setting(from, entry[0])
	_holding = true   # said once, not for every section
	for section: Dictionary in engine_at(cell):
		for one: StringName in now:
			if get_setting(section.key, one) != now[one] or (one == setting and not (settings.get(key_of(section.key), {}) as Dictionary).has(one)):
				set_setting(section.key, one, now[one])
	_holding = false
	extras_changed.emit()


## Links `to` (an input) to `from` (an output); `from` empty unlinks it.
func link(to: Vector3i, from: Variant) -> void:
	if not locked:
		apply_extra(["link", key_of(to), "" if from == null else key_of(from)])


## One change of the settings or links: ["set", "x,y,z", setting, value] or ["link", "x,y,z" of the
## input, "x,y,z" of the output or "" to unlink]. From here (then said with extra_set) or, `quiet`,
## from others: so all is checked, values are put within their range. False if it doesn't fit the
## parts as they are. Not stopped by `locked`: SharedBuild decides who may.
func apply_extra(op: Array, quiet := false) -> bool:
	if op.size() < 3 or not op[0] is String or not op[1] is String or not _is_key(op[1]):
		return false
	var key: String = op[1]
	if op[0] != "set" or op[2] != String(VOLUME):
		key = own_key(build, key)
	var id := id_at(cell_of(key))
	if op[0] == "set" and op.size() == 4 and op[2] == String(VOLUME):   # any cell: 0 takes the mark away
		if not (op[3] is int or op[3] is float) or int(op[3]) < 0 or int(op[3]) >= VOLUME_KINDS.size():
			return false
		var kind := int(op[3])
		op = ["set", key, op[2], kind]
		if kind == 0:
			if not settings.has(key) or not settings[key].has(VOLUME):
				return false
			settings[key].erase(VOLUME)
			if settings[key].is_empty():
				settings.erase(key)
		else:
			if not settings.has(key):
				settings[key] = {}
			settings[key][VOLUME] = kind
	elif op[0] == "set" and op.size() == 4 and op[2] is String:
		var value: Variant = _fitted(id, StringName(op[2]), op[3])
		if value == null:
			return false
		if not settings.has(key):
			settings[key] = {}
		settings[key][StringName(op[2])] = value
		op = ["set", key, op[2], value]
		if op[2] == "inputs":
			_fit_inputs(cell_of(key))
	elif op[0] == "link" and op.size() == 3 and op[2] is String:
		var from := own_key(build, op[2]) if _is_key(op[2]) else String(op[2])
		op = ["link", key, from]
		if not _takes(key):
			return false
		if from.is_empty():
			if not links.has(key):
				return false
			_unlink(key)
		elif _gives(from) and LogicKeys.part(from) != LogicKeys.part(key):
			links[key] = from
		else:
			return false
	else:
		return false
	unsaved = true
	if not quiet:
		extra_set.emit(op)
	if not _holding:
		extras_changed.emit()
	return true


## Everything set and linked at once, from others (SharedBuild): what doesn't fit is left out.
func take_extras(its_settings: Variant, its_links: Variant) -> void:
	settings = {}
	links = {}
	if its_settings is Dictionary:
		for key: Variant in its_settings:
			if key is String and its_settings[key] is Dictionary:
				for setting: Variant in its_settings[key]:
					if setting is String or setting is StringName:
						apply_extra(["set", key, String(setting), its_settings[key][setting]], true)
	if its_links is Dictionary:   # a processor's inputs in order: each must follow the one before
		var keys: Array = its_links.keys().filter(func(key: Variant) -> bool: return key is String and its_links[key] is String)
		keys.sort_custom(func(a: String, b: String) -> bool: return LogicKeys.slot(a) < LogicKeys.slot(b))
		for key: String in keys:
			apply_extra(["link", key, its_links[key]], true)
	extras_changed.emit()


## Whether a part has options (the tune tool).
static func is_tunable(id: StringName) -> bool:
	return PART_SETTINGS.has(id) or id in LogicKeys.NAMED


static func _is_key(key: String) -> bool:
	return LogicKeys.is_valid(key)


## Whether `key` is an input that can take a link: one of a part's inputs (LogicPorts), or a
## processor's input that is linked or the next one.
func _takes(key: String) -> bool:
	if not LogicKeys.is_valid(key):
		return false
	var id := id_at(cell_of(key))
	if LogicKeys.is_processor(id):
		var slot := LogicKeys.slot(key)
		var at := cell_of(key)
		var most := own_inputs(at).size() if has_own_inputs(at) else mini(processor_inputs(at).size() + 1, LogicKeys.input_room(id))
		return slot >= 1 and slot <= most
	return not LogicPorts.find(id, setting_of(cell_of(key)), "in", LogicKeys.suffix(key)).is_empty()


## Whether `key` is an output: one of a part's outputs (LogicPorts), or a named output of a processor.
func _gives(key: String) -> bool:
	if not LogicKeys.is_valid(key):
		return false
	var id := id_at(cell_of(key))
	if LogicKeys.is_processor(id):
		return not LogicKeys.output_name(key).is_empty()
	return not LogicPorts.find(id, setting_of(cell_of(key)), "out", LogicKeys.suffix(key)).is_empty()


## (setting, otherwise) -> the setting of the part at `at`, as LogicPorts asks for them.
func setting_of(at: Vector3i) -> Callable:
	return func(setting: StringName, otherwise: Variant) -> Variant:
		var value: Variant = get_setting(at, setting)
		return otherwise if value == null else value


## What kind of value an end gives or takes (LogicPorts.Kind): a processor's are numbers.
func kind_of(key: String, way: String) -> LogicPorts.Kind:
	var id := id_at(cell_of(key))
	if LogicKeys.is_processor(id):
		return LogicPorts.Kind.NUMBER
	var port := LogicPorts.find(id, setting_of(cell_of(key)), way, LogicKeys.suffix(key))
	return port.kind if not port.is_empty() else LogicPorts.Kind.NUMBER


## Whether the link into `input` joins kinds that don't go together (LogicPorts.unusual()).
func is_unusual(input: String) -> bool:
	return links.has(input) and LogicPorts.unusual(kind_of(links[input], "out"), kind_of(input, "in"))


## Unlinks an input; the inputs after it of a processor without inputs of its own move up one, so
## there are no gaps.
func _unlink(key: String) -> void:
	links.erase(key)
	var slot := LogicKeys.slot(key)
	if slot == 0 or not LogicKeys.is_processor(id_at(cell_of(key))) or has_own_inputs(cell_of(key)):
		return
	var at := cell_of(key)
	var number := slot + 1
	while links.has(LogicKeys.input(at, number)):
		links[LogicKeys.input(at, number - 1)] = links[LogicKeys.input(at, number)]
		links.erase(LogicKeys.input(at, number))
		number += 1


## What is linked to a processor's inputs, in order: the outputs they take ("" for one of its own
## inputs that isn't linked).
func processor_inputs(at: Vector3i) -> PackedStringArray:
	var out := PackedStringArray()
	if has_own_inputs(at):
		for i in own_inputs(at).size():
			out.append(links.get(LogicKeys.input(at, i + 1), ""))
		return out
	while out.size() < LogicKeys.MOST_INPUTS and links.has(LogicKeys.input(at, out.size() + 1)):
		out.append(links[LogicKeys.input(at, out.size() + 1)])
	return out


## How many of a processor's inputs are linked (its pins).
func linked_inputs(at: Vector3i) -> int:
	var count := 0
	for from in processor_inputs(at):
		if not from.is_empty():
			count += 1
	return count


## The names of a processor's inputs, in order (LogicKeys): its own, or after what is linked.
func input_names(at: Vector3i) -> PackedStringArray:
	var names := PackedStringArray()
	if has_own_inputs(at):
		for entry: Array in own_inputs(at):
			names.append(entry[0])
		return names
	for from in processor_inputs(at):
		names.append(source_name(from))
	return LogicKeys.unique(names)


## A processor's own inputs, [[name, description], …]; [] while they are named after what is linked.
func own_inputs(at: Vector3i) -> Array:
	var value: Variant = get_setting(at, &"inputs")
	return value if value is Array else []


func has_own_inputs(at: Vector3i) -> bool:
	return LogicKeys.is_processor(id_at(at)) and not own_inputs(at).is_empty()


## After a processor's own inputs were set: links past the last are dropped; with none of its own,
## the linked ones close up.
func _fit_inputs(at: Vector3i) -> void:
	var count := own_inputs(at).size()
	var linked: Array[String] = []
	for slot in range(1, LogicKeys.MOST_INPUTS + 1):
		var key := LogicKeys.input(at, slot)
		if links.has(key):
			if count == 0:
				linked.append(links[key])
				links.erase(key)
			elif slot > count:
				links.erase(key)
	for i in linked.size():
		links[LogicKeys.input(at, i + 1)] = linked[i]


## What an output is called where it is taken.
func source_name(key: String) -> String:
	return LogicPorts.source_name(id_at(cell_of(key)), LogicKeys.suffix(key), setting_of(cell_of(key)))


static func joint_input_name(servo: bool) -> String:
	return "Servo angle" if servo else "Hinge angle"


## The name of a part: its own for knobs, dials and processors, else what it is.
func name_of(at: Vector3i) -> String:
	var id := id_at(at)
	if id in LogicKeys.NAMED:
		var name := str(get_setting(at, &"name"))
		return name if not name.is_empty() else PartCatalog.title_of(id)
	return PartCatalog.title_of(id)


## The outputs a processor's code names, in order; none if the code has a mistake, or names more
## than its size has room for (as many as its inputs; `any_room`: whatever its size).
func outputs_of(at: Vector3i, any_room := false) -> PackedStringArray:
	var code := str(get_setting(at, &"code"))
	var room := LogicKeys.input_room(id_at(at)) if not any_room else LogicKeys.MOST_INPUTS   # (more is a mistake: then it has none)
	var seen := "%d:%s" % [room, code]
	if not _outputs_seen.has(seen):
		if _outputs_seen.size() > 64:
			_outputs_seen.clear()
		var program := UnpProgram.new()
		program.compile(code, PackedStringArray(), room)
		_outputs_seen[seen] = program.get_outputs()
	return _outputs_seen[seen]


## Whether a processor's code has a mistake: then it names no outputs, but keeps its links until it is put right.
func has_mistake(at: Vector3i) -> bool:
	return not UnpProgram.new().compile(str(get_setting(at, &"code")), PackedStringArray(), LogicKeys.MOST_INPUTS)


## `value` for a setting of a part with this id, within its range; null if there is no such setting.
static func _fitted(id: StringName, setting: StringName, value: Variant) -> Variant:
	if (setting == &"name" and id in LogicKeys.NAMED) or (id == &"slider" and setting in SLIDER_NAMES):
		var name := LogicKeys.clean_name(value).substr(0, most_name(id)).strip_edges() if value is String else ""
		return name if not name.is_empty() else null
	if setting == &"code" and LogicKeys.is_processor(id):
		return value if value is String and value.length() <= LogicKeys.MOST_CODE else null
	if setting == &"inputs" and LogicKeys.is_processor(id):
		return LogicKeys.clean_inputs(value)
	if setting == &"layout" and LogicKeys.is_processor(id):
		return LogicKeys.clean_layout(value)
	for entry: Array in PART_SETTINGS.get(id, []):
		if entry[0] != setting:
			continue
		if entry.size() == 3:
			return value if value is bool else null
		if not (value is float or value is int):
			return null
		var clamped := clampf(float(value), float(entry[3]), float(entry[4]))
		return roundf(clamped) if entry.size() == 7 else clamped
	return null


## How long the name of a part of kind `id` may be.
static func most_name(id: StringName) -> int:
	return PROCESSOR_NAMES.get(id, LogicKeys.MOST_NAME)


## Drops what belongs to parts that are no longer there, or to parts that have nothing to set, and
## marks of spaces that are no longer closed off.
func prune_extras() -> void:
	for key: String in settings.keys():
		var entry: Dictionary = settings[key]
		var cell := cell_of(key)
		if entry.has(VOLUME) and build.get_volume_at(cell) < 0:
			entry.erase(VOLUME)
		var id := id_at(cell)
		if not PART_SETTINGS.has(id) and not id in LogicKeys.NAMED:
			for setting: StringName in entry.keys():
				if setting != VOLUME:
					entry.erase(setting)
		if entry.is_empty():
			settings.erase(key)
	var gone := links.keys().filter(func(key: String) -> bool:
		var from: String = links[key]
		var output := LogicKeys.output_name(from)
		return not _gives(from) or LogicKeys.part(from) == LogicKeys.part(key) or (not output.is_empty() and not output in outputs_of(cell_of(from), true) and not has_mistake(cell_of(from))))   # (one too many for its size is kept: it may grow again)
	gone.sort_custom(func(a: String, b: String) -> bool: return LogicKeys.slot(a) > LogicKeys.slot(b))   # the last first: the others move up
	for key: String in gone:
		_unlink(key)
	for key: String in links.keys():   # inputs of parts that are no longer there, or not after one another
		if not _takes(key):
			links.erase(key)


## The kind of each space (VOLUME_KINDS), by its number in UnpBuild.get_volumes(). Of several
## marks in one space the last kind counts, as when it is made (UnpBuild.bake()).
func volume_kinds() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(build.get_volumes().size())
	for key: String in settings:
		if settings[key].has(VOLUME):
			var volume := build.get_volume_at(cell_of(key))
			if volume >= 0 and volume < out.size():
				out[volume] = maxi(out[volume], int(settings[key][VOLUME]))
	return out


## Makes a space (by its number in UnpBuild.get_volumes()) of a kind: its other marks go, and one is
## put on its first cell (none for a room). Each change is said to others (extra_set).
func set_volume_kind(volume: int, kind: int) -> void:
	var volumes := build.get_volumes()
	if locked or volume < 0 or volume >= volumes.size() or kind < 0 or kind >= VOLUME_KINDS.size():
		return
	var first := key_of(volumes[volume].first)
	for key: String in settings.keys():
		if key != first and settings[key].has(VOLUME) and build.get_volume_at(cell_of(key)) == volume:
			apply_extra(["set", key, String(VOLUME), 0])
	if kind == 0:
		if settings.has(first) and settings[first].has(VOLUME):
			apply_extra(["set", first, String(VOLUME), 0])
	elif int(settings.get(first, {}).get(VOLUME, 0)) != kind:
		apply_extra(["set", first, String(VOLUME), kind])


## What UnpBuild.bake() takes from the settings: the cell of each mark of a space -> its kind.
static func fills_of(its_settings: Dictionary) -> Dictionary:
	var out := {}
	for key: Variant in its_settings:
		if key is String and its_settings[key] is Dictionary and its_settings[key].has(VOLUME):
			var kind: Variant = its_settings[key][VOLUME]
			if (kind is int or kind is float) and int(kind) > 0:
				out[cell_of(key)] = int(kind)
	return out


## {settings, links}, as Vehicles takes them.
func extras() -> Dictionary:
	prune_extras()
	return {"settings": settings.duplicate(true), "links": links.duplicate()}


## Becomes another vehicle as a whole: its parts (UnpBuild.to_bytes()), settings and links. False, with
## nothing changed, if the parts can't be read.
func take_vehicle(title: String, of_file: String, moved: Vector3i, parts: PackedByteArray, its_settings: Dictionary, its_links: Dictionary) -> bool:
	var before := [name, file, shift, settings, links]
	name = title
	file = of_file
	shift = moved
	settings = {}
	links = {}
	var read := UnpBuild.new()   # (whoever hears of the new parts finds their settings and links with them)
	if read.take_bytes(parts):
		var own := own_keys(read, its_settings, its_links)
		settings = own[0]
		links = own[1]
		if take_parts(parts):
			return true
	name = before[0]
	file = before[1]
	shift = before[2]
	settings = before[3]
	links = before[4]
	return false


## Takes the parts from bytes (UnpBuild.to_bytes()). False, with nothing changed, if they can't be read.
func take_parts(bytes: PackedByteArray) -> bool:
	if not build.take_bytes(bytes):
		return false
	unsaved = false
	replaced.emit()
	return true
