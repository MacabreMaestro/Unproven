class_name VehicleDesign
extends RefCounted
## A vehicle as it is built: the parts (UnpBuild, C++), its name, and where in the area of the
## workbench it stands. No drawing here, so the editor, files, other players and the vehicles in the
## world all use the same thing.
##
## The area: AREA cells each way, its near edge FRONT metres in front of the workbench, its bottom
## level with it. Its frame has x to the right and -z away from the workbench, 0 at the middle of the
## near edge.

const GRID := 0.2          # metres
const AREA := 500          # cells
const FRONT := 1.0         # metres
const ABOVE := 1           # cells: how high it is put above the ground

signal changed(chunks: Array)        # these chunks have to be drawn again
signal replaced                      # everything may be different
signal stepped(bytes: PackedByteArray)   # what was changed here, for others who build along

var build := UnpBuild.new()
var name := ""                       # "" = never saved
var file := ""                       # where (VehicleLibrary)
var locked := false                  # somebody else's, only to look at
var unsaved := false                 # changed since it was last saved (or begun)
var shift := Vector3i.ZERO           # moved by the move tool
var fixed := Vector3i.ZERO           # where it stands if it isn't centred by itself


func _init() -> void:
	_begin()


func _begin() -> void:
	build.clear()
	build.begin()
	build.place(Vector3i.ZERO, PartCatalog.number_of(&"block"), 0, false, Vector3i.ZERO, 0xFFFFFF)
	build.end(1)
	build.forget_steps()


## True for the single block every vehicle begins with.
func is_new() -> bool:
	return name.is_empty() and not unsaved and build.get_count() == 1 and shift == Vector3i.ZERO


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


## Takes the parts from bytes (UnpBuild.to_bytes()). False, with nothing changed, if they can't be read.
func take_parts(bytes: PackedByteArray) -> bool:
	if not build.take_bytes(bytes):
		return false
	unsaved = false
	replaced.emit()
	return true
