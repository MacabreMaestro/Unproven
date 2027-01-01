class_name BuildSelection
extends RefCounted
## The select tool's box and what is copied (VehicleEditor). The box is in cells: `low` the first
## one in it, `high` the first one past it. Its handles: one on each side, which moves that side,
## and three arrows from the middle, which move the whole box along x, y or z.
##
## The clipboard keeps parts as they are, with their settings and the links among them, its cells
## counted from its own low corner. Pasting turns and mirrors it as a whole. What is pasted is made
## of new bodies, joined to nothing (VehicleEditor merges them on), which hold together as they did.
## What was cut also keeps its links to parts that stay (the first time it is pasted); what was
## copied doesn't.

## The handles, in the order EditorStage draws them: the sides -x, +x, -y, +y, -z, +z, then the
## arrows along x, y and z (from the middle; ARROWS is the first of them).
const HANDLES: Array[Vector3i] = [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.DOWN, Vector3i.UP, Vector3i.FORWARD, Vector3i.BACK,
	Vector3i.RIGHT, Vector3i.UP, Vector3i.BACK]
const ARROWS := 6
const MOST := 4096                 # parts copied at once

var low := Vector3i.ZERO
var high := Vector3i.ZERO          # == low: nothing chosen
## [{at, key, shape, turn, size, paint, flags, body, head}] (UnpBuild.get_part()): `at` and `key` from the clipboard's
## low corner, the bodies as they were. Parts may begin in one cell (turned differently).
var clipboard: Array[Dictionary] = []
var clip_size := Vector3i.ZERO
var clip_settings := {}            # "x,y,z" (from the low corner) -> {setting: value}
var clip_links := {}               # the same, input -> output (LogicKeys), both in the clipboard
var links_in := {}                 # cut: input in the clipboard -> output that stays (as it is in the vehicle)
var links_out := {}                # cut: input that stays -> output in the clipboard


func is_empty() -> bool:
	return low == high


func clear() -> void:
	low = Vector3i.ZERO
	high = Vector3i.ZERO


## The whole vehicle.
func choose_all(design: VehicleDesign) -> void:
	if design.build.get_count() == 0:
		clear()
		return
	low = design.build.get_low()
	high = design.build.get_high() + Vector3i.ONE


## Just the cells of a part.
func choose(part: Dictionary) -> void:
	low = part.at
	high = low + VehicleDesign.box_of(part)


## Grows (or shrinks) the box to take in a part: the sides nearest to it move.
func take_in(part: Dictionary) -> void:
	if is_empty():
		choose(part)
		return
	var part_low: Vector3i = part.at
	var part_high: Vector3i = part_low + VehicleDesign.box_of(part)
	var inside := true
	for axis in 3:
		inside = inside and part_low[axis] >= low[axis] and part_high[axis] <= high[axis]
	if not inside:
		low = low.min(part_low)
		high = high.max(part_high)
		return
	# Already in: the side nearest to it comes in up to the part, so it is left out.
	var best := -1
	var best_gap := 1 << 30
	for i in 6:
		var axis := i / 2
		var gap: int = part_low[axis] - low[axis] if i % 2 == 0 else high[axis] - part_high[axis]
		if gap < best_gap:
			best_gap = gap
			best = i
	var axis := best / 2
	if best % 2 == 0:
		low[axis] = mini(part_high[axis], high[axis] - 1)
	else:
		high[axis] = maxi(part_low[axis], low[axis] + 1)


## Where a handle is on a box (metres).
## Where a handle is: the middle of its side, or for an arrow where it begins (the middle).
static func handle_point(box: AABB, handle: int) -> Vector3:
	if handle >= ARROWS:
		return box.get_center()
	return box.get_center() + Vector3(HANDLES[handle]) * box.size * 0.5


## The box moved by a handle `cells` along its axis: one side, or the whole box (an arrow).
func moved(handle: int, start_low: Vector3i, start_high: Vector3i, cells: Vector3i) -> void:
	if handle >= ARROWS:
		var step := Vector3i.ZERO
		step[handle - ARROWS] = cells[handle - ARROWS]
		low = start_low + step
		high = start_high + step
		return
	var axis := handle / 2
	low = start_low
	high = start_high
	if handle % 2 == 0:
		low[axis] = mini(start_low[axis] + cells[axis], high[axis] - 1)
	else:
		high[axis] = maxi(start_high[axis] + cells[axis], low[axis] + 1)


## The parts that begin in the box.
func parts_in(design: VehicleDesign) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if is_empty():
		return out
	for part: Dictionary in design.build.get_parts_in(low, high - Vector3i.ONE):
		var at: Vector3i = part.at
		if at.x >= low.x and at.y >= low.y and at.z >= low.z and at.x < high.x and at.y < high.y and at.z < high.z:
			out.append(part)
	return out


## Copies what is in the box (`cut`: with its links to the rest). False if nothing is.
func copy(design: VehicleDesign, cut := false) -> bool:
	var parts := parts_in(design)
	if parts.is_empty() or parts.size() > MOST:
		return false
	var from := Vector3i.ONE * (1 << 30)
	var to := -from
	for part in parts:
		from = from.min(part.at)
		to = to.max(part.at + VehicleDesign.box_of(part))
	clipboard.clear()
	clip_settings = {}
	clip_links = {}
	links_in = {}
	links_out = {}
	var inside := {}
	for part in parts:
		inside[LogicKeys.key_of(part.key)] = true
	for part in parts:
		var one: Dictionary = part.duplicate()
		one.at = part.at - from
		one.key = part.key - from
		clipboard.append(one)
		var key := VehicleDesign.key_of(part.key)
		if design.settings.has(key):
			clip_settings[VehicleDesign.key_of(one.key)] = (design.settings[key] as Dictionary).duplicate()
	for input: String in design.links:
		var output: String = design.links[input]
		var takes := inside.has(LogicKeys.part(input))
		var gives := inside.has(LogicKeys.part(output))
		if takes and gives:
			clip_links[LogicKeys.moved(input, -from)] = LogicKeys.moved(output, -from)
		elif takes and cut:
			links_in[LogicKeys.moved(input, -from)] = output
		elif gives and cut:
			links_out[input] = LogicKeys.moved(output, -from)
	clip_size = to - from
	return true


## Turns the clipboard a quarter round an axis (as J, K and L turn a part).
func turn_clipboard(axis: int, back: bool) -> void:
	var turn := Basis(Vector3(Vector3i.RIGHT if axis == 0 else Vector3i.UP if axis == 1 else Vector3i.BACK), PI / 2 * (-1.0 if back else 1.0))
	_transform(func(cell_low: Vector3, cell_high: Vector3) -> Array:
		var a := (turn * cell_low).round()
		var b := (turn * cell_high).round()
		return [a.min(b), a.max(b)],
		func(part: Dictionary) -> void:
			part.turn = turned(part.turn, turn)
			part.size = Vector3i((turn * Vector3(VehicleDesign.box_of(part))).round().abs()))


## The turn that is `turn` and then `by` (whole quarter turns).
static func turned(turn: int, by: Basis) -> int:
	var wanted := by * UnpBuild.get_turn_basis(turn)
	for i in UnpBuild.get_turns():
		if UnpBuild.get_turn_basis(i).is_equal_approx(wanted):
			return i
	return turn


## Mirrors the clipboard along an axis (as U, I and O mirror a part).
func mirror_clipboard(axis: int) -> void:
	_transform(func(cell_low: Vector3, cell_high: Vector3) -> Array:
		var a := cell_low
		var b := cell_high
		a[axis] = -cell_high[axis]
		b[axis] = -cell_low[axis]
		return [a, b],
		func(part: Dictionary) -> void:
			var shape: int = part.shape
			part.paint = _mirrored_paints(part, axis)
			part.shape = UnpBuild.get_mirrored_shape(shape, part.turn, axis)
			part.turn = UnpBuild.get_mirrored_turn(shape, part.turn, axis))


static func _mirrored_paints(part: Dictionary, axis: int) -> PackedInt32Array:
	var paints: PackedInt32Array = part.paint
	var out := paints.duplicate()
	for i in paints.size():
		var to := UnpBuild.get_mirrored_paint(part.shape, part.turn, axis, i)
		if to >= 0 and to < out.size():
			out[to] = paints[i]
	return out


## Moves every part's box by `cells` (low, high corners -> [low, high]) and then changes the part
## (`change` sees its box as it was).
func _transform(cells: Callable, change: Callable) -> void:
	var moved: Array[Dictionary] = []
	var lows: Array[Vector3] = []  # where each part's box goes
	var from := Vector3.ONE * 1e9
	for part in clipboard:
		var box: Array = cells.call(Vector3(part.at), Vector3(part.at + VehicleDesign.box_of(part)))
		lows.append(box[0])
		from = from.min(box[0])
	var new_keys := {}             # "x,y,z" as it was -> as it is now
	var settings := {}
	for i in clipboard.size():
		var part := clipboard[i]
		var one: Dictionary = part.duplicate()
		change.call(one)
		one.at = Vector3i(lows[i] - from)
		one.key = one.at + UnpBuild.get_shape_key(one.shape, one.turn, one.size, int(one.get("setup", 0)))
		moved.append(one)
		var key := VehicleDesign.key_of(part.key)
		new_keys[key] = VehicleDesign.key_of(one.key)
		if clip_settings.has(key):
			settings[new_keys[key]] = clip_settings[key]
	var moved_key := func(key: String) -> Variant:   # null: not a part of the clipboard
		var to: Variant = new_keys.get(LogicKeys.part(key))
		return null if to == null else to + LogicKeys.suffix(key)
	var links := {}
	for key: String in clip_links:
		var input: Variant = moved_key.call(key)
		var output: Variant = moved_key.call(clip_links[key])
		if input != null and output != null:
			links[input] = output
	var inward := {}
	for key: String in links_in:
		var input: Variant = moved_key.call(key)
		if input != null:
			inward[input] = links_in[key]
	var outward := {}
	for key: String in links_out:
		var output: Variant = moved_key.call(links_out[key])
		if output != null:
			outward[key] = output
	clipboard = moved
	clip_settings = settings
	clip_links = links
	links_in = inward
	links_out = outward
	var size := Vector3i.ZERO
	for part in clipboard:
		size = size.max(part.at + VehicleDesign.box_of(part))
	clip_size = size


## The clipboard's parts where they would go with its low corner at `at` (`key` as in the clipboard, with the
## bodies they had: VehicleEditor gives them new ones).
func pasted_at(at: Vector3i) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for part in clipboard:
		var one: Dictionary = part.duplicate()
		one.at = at + part.at
		out.append(one)
	return out
