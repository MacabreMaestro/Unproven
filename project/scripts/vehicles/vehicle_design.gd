class_name VehicleDesign
extends RefCounted
## A vehicle as it is built: the parts (UnpBuild, C++), its name, where in the area of the editor it
## stands, and what is set for its parts (`settings`) and how they are linked (`links`). No drawing
## here, so the editor, files, other players and the vehicles in the world all use the same thing.
##
## The area: AREA cells each way, its near edge FRONT metres in front of the editor, its bottom level
## with it. Its frame has x to the right and -z away from the editor, 0 at the middle of the near edge.
##
## Settings and links are keyed by the cell a part begins in ("x,y,z"). They aren't undone with the
## parts; what belongs to parts that are gone is dropped when the vehicle is saved or spawned.

const GRID := 0.2          # metres
const AREA := 500          # cells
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
var unsaved := false                 # changed since it was last saved (or begun)
var shift := Vector3i.ZERO           # moved by the move tool
var fixed := Vector3i.ZERO           # where it stands if it isn't centred by itself
var settings := {}                   # "x,y,z" -> {setting: value}: speeds, ranges (PART_SETTINGS)
var links := {}                      # "x,y,z" of an input -> "x,y,z" of the output it takes
## What can be set for a part: id -> [[setting, label, default, lowest, highest, step]], a bool for a switch.
const PART_SETTINGS := {
	&"servo": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0], [&"spin", "Free spin", false]],
	&"servo_3x3": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0], [&"spin", "Free spin", false]],
	&"hinge": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_bent": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_3x3": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_half": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"hinge_bent_half": [[&"speed", "Speed", 30.0, 0.0, 100.0, 1.0], [&"strength", "Strength", 50.0, 0.0, 100.0, 1.0]],
	&"knob": [[&"min", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max", "Highest", 100.0, -100000.0, 100000.0, 0.01],
		[&"start", "Value at spawn", 0.0, -100000.0, 100000.0, 0.01], [&"step", "Step", 1.0, 0.01, 1000.0, 0.01],
		[&"sensitivity", "Sensitivity (per second held)", 50.0, 0.1, 10000.0, 0.1]],
	&"dial": [[&"min", "Lowest", 0.0, -100000.0, 100000.0, 0.01], [&"max", "Highest", 100.0, -100000.0, 100000.0, 0.01]],
}
## What parts take and give for logic: id -> [takes, gives].
const PORTS := {&"servo": ["Angle (degrees), or speed with free spin", "Angle"], &"servo_3x3": ["Angle (degrees), or speed with free spin", "Angle"],
	&"hinge": ["Angle (degrees)", "Angle"], &"hinge_bent": ["Angle (degrees)", "Angle"], &"hinge_3x3": ["Angle (degrees)", "Angle"],
	&"hinge_half": ["Angle (degrees)", "Angle"], &"hinge_bent_half": ["Angle (degrees)", "Angle"],
	&"dial": ["Value", "Value"], &"knob": ["", "Value"]}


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
	var half := AREA / 2
	return at.clamp(Vector3i(-half, 0, -AREA) - low, Vector3i(half, AREA, 0) - high - Vector3i.ONE)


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


# ------------------------------------------------------------------ settings and links

static func key_of(cell: Vector3i) -> String:
	return "%d,%d,%d" % [cell.x, cell.y, cell.z]


static func cell_of(key: String) -> Vector3i:
	var numbers := key.split(",")
	return Vector3i(int(numbers[0]), int(numbers[1]), int(numbers[2])) if numbers.size() == 3 else Vector3i.ZERO


## The id of the part that begins at a cell, &"" if none does.
func id_at(cell: Vector3i) -> StringName:
	var part := build.get_part(cell)
	return PartCatalog.id_of(part.shape) if not part.is_empty() and part.at == cell else &""


func get_setting(cell: Vector3i, setting: StringName) -> Variant:
	var of: Dictionary = settings.get(key_of(cell), {})
	if of.has(setting):
		return of[setting]
	for entry: Array in PART_SETTINGS.get(id_at(cell), []):
		if entry[0] == setting:
			return entry[2]
	return null


func set_setting(cell: Vector3i, setting: StringName, value: Variant) -> void:
	if not locked:
		apply_extra(["set", key_of(cell), String(setting), value])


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
	var id := id_at(cell_of(key))
	if op[0] == "set" and op.size() == 4 and op[2] is String:
		var value: Variant = _fitted(id, StringName(op[2]), op[3])
		if value == null:
			return false
		if not settings.has(key):
			settings[key] = {}
		settings[key][StringName(op[2])] = value
		op = ["set", key, op[2], value]
	elif op[0] == "link" and op.size() == 3 and op[2] is String:
		var from: String = op[2]
		if not PORTS.has(id) or (PORTS[id][0] as String).is_empty():
			return false
		if from.is_empty():
			links.erase(key)
		elif _is_key(from) and from != key and PORTS.has(id_at(cell_of(from))):
			links[key] = from
		else:
			return false
	else:
		return false
	unsaved = true
	if not quiet:
		extra_set.emit(op)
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
	if its_links is Dictionary:
		for key: Variant in its_links:
			if key is String and its_links[key] is String:
				apply_extra(["link", key, its_links[key]], true)
	extras_changed.emit()


static func _is_key(key: String) -> bool:
	var numbers := key.split(",")
	return numbers.size() == 3 and numbers[0].is_valid_int() and numbers[1].is_valid_int() and numbers[2].is_valid_int()


## `value` for a setting of a part with this id, within its range; null if there is no such setting.
static func _fitted(id: StringName, setting: StringName, value: Variant) -> Variant:
	for entry: Array in PART_SETTINGS.get(id, []):
		if entry[0] != setting:
			continue
		if entry.size() == 3:
			return value if value is bool else null
		if not (value is float or value is int):
			return null
		return clampf(float(value), float(entry[3]), float(entry[4]))
	return null


## Drops what belongs to parts that are no longer there, or to parts that have nothing to set.
func prune_extras() -> void:
	for key: String in settings.keys():
		if not PART_SETTINGS.has(id_at(cell_of(key))):
			settings.erase(key)
	for key: String in links.keys():
		var to := id_at(cell_of(key))
		var from := id_at(cell_of(links[key]))
		if not PORTS.has(to) or (PORTS[to][0] as String).is_empty() or not PORTS.has(from) or key == links[key]:
			links.erase(key)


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
	settings = its_settings
	links = its_links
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
