class_name VehicleDesign
extends RefCounted
## What a vehicle is made of: blocks in the cells of a grid (docs/decisions/0002-vehicle-grid.md),
## with every change undoable. No drawing and no physics here, so the editor, saved files and later
## the vehicles in the world all use the same thing.
##
## A cell's middle is at `cell * GRID` metres; -z is ahead.

const GRID := 0.2                # metres
const REACH := 150               # cells from the first block in any direction (30 m)
const MOST_BLOCKS := 100000
const MOST_UNDO := 500
const FORMAT := 1
const BLOCK := &"block"          # the only part so far

signal changed(cell: Vector3i)   # a block was placed or removed there
signal replaced                  # everything may be different

var name := ""                   # "" = never saved
var unsaved := false             # changed since it was last saved (or begun)
var blocks := {}                 # Vector3i -> part

var _done: Array[Array] = []     # [cell, part, placed], the newest last
var _undone: Array[Array] = []
var _low := Vector3i.ZERO        # the cells it spans
var _high := Vector3i.ZERO
var _span_known := true


func _init() -> void:
	blocks[Vector3i.ZERO] = BLOCK


## True for the single block every vehicle begins with.
func is_new() -> bool:
	return name.is_empty() and blocks.size() == 1 and blocks.has(Vector3i.ZERO)


## Starts over.
func reset() -> void:
	name = ""
	unsaved = false
	blocks = {Vector3i.ZERO: BLOCK}
	_forget()


## "" or why no block can go there.
func why_not(cell: Vector3i) -> String:
	if blocks.has(cell):
		return "There is already a block here."
	if maxi(absi(cell.x), maxi(absi(cell.y), absi(cell.z))) > REACH:
		return "A vehicle can reach %d m from its first block." % roundi(REACH * GRID)
	if blocks.size() >= MOST_BLOCKS:
		return "A vehicle can have %d blocks." % MOST_BLOCKS
	return ""


func place(cell: Vector3i, part := BLOCK) -> bool:
	if not why_not(cell).is_empty():
		return false
	_apply([cell, part, true])
	_done.append([cell, part, true])
	_after_edit()
	return true


## The last block stays: without it there would be nothing to build on.
func remove(cell: Vector3i) -> bool:
	if not blocks.has(cell) or blocks.size() == 1:
		return false
	var edit := [cell, blocks[cell], false]
	_apply(edit)
	_done.append(edit)
	_after_edit()
	return true


func _after_edit() -> void:
	_undone.clear()
	if _done.size() > MOST_UNDO:
		_done.pop_front()


func _apply(edit: Array) -> void:
	if edit[2]:
		blocks[edit[0]] = edit[1]
		_low = _low.min(edit[0])
		_high = _high.max(edit[0])
	else:
		var cell: Vector3i = edit[0]
		blocks.erase(cell)
		for axis in 3:   # it may have been the outermost
			if cell[axis] == _low[axis] or cell[axis] == _high[axis]:
				_span_known = false
	unsaved = true
	changed.emit(edit[0])


func can_undo() -> bool:
	return not _done.is_empty()


func can_redo() -> bool:
	return not _undone.is_empty()


func undo() -> void:
	if can_undo():
		var edit: Array = _done.pop_back()
		_undone.append(edit)
		_apply([edit[0], edit[1], not edit[2]])


func redo() -> void:
	if can_redo():
		var edit: Array = _undone.pop_back()
		_done.append(edit)
		_apply(edit)


func _forget() -> void:
	_done.clear()
	_undone.clear()
	_span_known = false
	replaced.emit()


## The cells it spans, in metres.
func bounds() -> AABB:
	if not _span_known:
		_span_known = true
		_low = Vector3i.MAX
		_high = Vector3i.MIN
		for cell: Vector3i in blocks:
			_low = _low.min(cell)
			_high = _high.max(cell)
	return AABB((Vector3(_low) - Vector3.ONE * 0.5) * GRID, Vector3(_high - _low + Vector3i.ONE) * GRID)


## The first block along a ray (metres): {cell, face}, the face as the way out of it; {} if there is none.
func find_along(from: Vector3, direction: Vector3) -> Dictionary:
	# In cells, each from n to n + 1; from where the ray enters the box around it all.
	var box := bounds()
	var entry: Variant = from if box.has_point(from) else box.intersects_ray(from, direction)
	if entry == null or direction.is_zero_approx():
		return {}
	var way := direction.normalized()
	var at := ((entry as Vector3) - way * GRID * 0.01) / GRID + Vector3.ONE * 0.5
	var cell := Vector3i(at.floor())
	var step := Vector3i(way.sign())
	var gap := Vector3(INF, INF, INF)     # along the ray from one boundary to the next, per axis
	var next := Vector3(INF, INF, INF)    # to the next boundary
	for axis in 3:
		if step[axis] != 0:
			gap[axis] = absf(1.0 / way[axis])
			next[axis] = ((cell[axis] + 1.0 - at[axis]) if step[axis] > 0 else (at[axis] - cell[axis])) * gap[axis]
	var face := Vector3i.ZERO
	var most := ceili((box.size.x + box.size.y + box.size.z) / GRID) + 6
	for i in most:
		if blocks.has(cell) and face != Vector3i.ZERO:
			return {"cell": cell, "face": face}
		var axis := next.min_axis_index()
		cell[axis] += step[axis]
		next[axis] += gap[axis]
		face = Vector3i.ZERO
		face[axis] = -step[axis]
	return {}


# ------------------------------------------------------------------ as data

func to_data() -> Dictionary:
	var parts := {}
	for cell: Vector3i in blocks:
		(parts.get_or_add(str(blocks[cell]), []) as Array).append_array([cell.x, cell.y, cell.z])
	return {"format": FORMAT, "grid": GRID, "name": name, "parts": parts}


## False, with nothing changed, if it can't be read.
func take_data(data: Dictionary) -> bool:
	if int(data.get("format", 0)) != FORMAT or not data.get("parts") is Dictionary:
		return false
	var read := {}
	for part: Variant in data.parts:
		var cells: Variant = data.parts[part]
		if str(part) != str(BLOCK) or not cells is Array or (cells as Array).size() % 3 != 0:
			return false
		for i in range(0, (cells as Array).size(), 3):
			var cell := Vector3i(int(cells[i]), int(cells[i + 1]), int(cells[i + 2]))
			if maxi(absi(cell.x), maxi(absi(cell.y), absi(cell.z))) > REACH or read.size() > MOST_BLOCKS:
				return false
			read[cell] = BLOCK
	if read.is_empty():
		return false
	name = str(data.get("name", ""))
	blocks = read
	unsaved = false
	_forget()
	return true
