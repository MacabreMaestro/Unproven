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
	if locked:
		return
	var key := key_of(cell)
	if not settings.has(key):
		settings[key] = {}
	settings[key][setting] = value
	unsaved = true
	extras_changed.emit()


## Links `to` (an input) to `from` (an output); `from` empty unlinks it.
func link(to: Vector3i, from: Variant) -> void:
	if locked:
		return
	if from == null:
		links.erase(key_of(to))
	else:
		links[key_of(to)] = key_of(from)
	unsaved = true
	extras_changed.emit()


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
