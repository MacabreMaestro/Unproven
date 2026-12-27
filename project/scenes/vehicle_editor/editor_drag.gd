class_name EditorDrag
extends RefCounted
## Placing many parts in one drag (VehicleEditor): from the part where the mouse went down to where
## it is now. What is made depends on the part, so that the result is one even surface:
##
##   most parts   a line, or an area on a sheet through the first part: level when the camera looks
##                down or up, upright when it looks ahead. Shift adds depth, a box of them. Each is
##                one part's size from the last.
##   corners      just the one: their slopes don't join side by side.
##   wedges       side by side along their width, or one after another up and down their slope so
##                that the slopes join; Shift does both, a whole sloping face.
##   pyramids     along a diagonal of their slanted face, with inverse pyramids in the gaps; Shift
##                fills the triangle below that diagonal, with blocks inside. Stretched, as most parts.
##
## Lines go the way the mouse goes on the screen. With the mouse over a part (`end`: where the part
## being placed would go there), the drag goes from the first part to that cell instead, however the
## camera looks: a line, an area or a box between the two, along the ways the part can be laid side
## by side (wedges up their slope and along their width, pyramids along a diagonal). Parts are
## {at, shape, turn, size?} in cells: a stretched part is placed stretched, each its box from the last.

const MOST := 4096                 # parts in one drag
const STILL := 6.0                 # pixels: less, and it is still the one part
const REACH := 30.0                # metres from the first part a sheet goes at most


## `start`: the first part ({at, shape, turn}); `side`: the normal of the sheet to spread over (a
## cell step); `point`: where it was clicked (metres); `ray`: [from, way] under the mouse now; `screen`:
## metres -> pixels; `mouse`: pixels; `mouse_start`: where the click is seen now (pixels). `deep`: Shift.
## `end`: the cell the part would go to on the part under the mouse, null over nothing.
static func parts(start: Dictionary, side: Vector3i, point: Vector3, ray: Array, screen: Callable, mouse: Vector2,
		mouse_start: Vector2, deep: bool, end: Variant = null) -> Array[Dictionary]:
	var id := PartCatalog.id_of(start.shape)
	if end != null and (end as Vector3i).distance_to(start.at) * VehicleDesign.GRID > REACH:
		end = null   # far behind: as in the air
	if end == null and mouse.distance_to(mouse_start) < STILL:
		return [start]
	if end != null and end == start.at:
		return [start]
	if PartCatalog.family_of(id) in [&"corner", &"inner_corner"]:
		return [start]
	if id == &"pyramid" and Vector3i(start.get("size", Vector3i.ZERO)) == Vector3i.ZERO:
		return _pyramids(start, screen, mouse, deep, end)
	if PartCatalog.family_of(id) == &"wedge":
		return _wedges(start, screen, mouse, deep, end)
	if end != null:
		return _box_to(start, end)
	return _boxes(start, side, point, ray, deep)


## Every part from the first to the cell `end`, one part's size from the last: a line, area or box.
static func _box_to(start: Dictionary, end: Vector3i) -> Array[Dictionary]:
	var size := VehicleDesign.box_of(start)
	var counts := Vector3i.ZERO
	for axis in 3:
		counts[axis] = roundi(float(end[axis] - int(start.at[axis])) / size[axis])
	var out: Array[Dictionary] = []
	var step := Vector3i(signi(counts.x), signi(counts.y), signi(counts.z))
	for x in absi(counts.x) + 1:
		for y in absi(counts.y) + 1:
			for z in absi(counts.z) + 1:
				if out.size() >= MOST:
					return out
				var one: Dictionary = start.duplicate()
				one.at = start.at + Vector3i(x * step.x * size.x, y * step.y * size.y, z * step.z * size.z)
				out.append(one)
	return out


## How many steps of `way` (cells) the way from `start` to `end` goes, to the nearest.
static func _steps(start: Vector3i, end: Vector3i, way: Vector3i) -> int:
	var length := way.length_squared()
	var d := end - start
	return 0 if length == 0 else roundi(float(d.x * way.x + d.y * way.y + d.z * way.z) / length)


## A line or an area on the face, or a box.
static func _boxes(start: Dictionary, side: Vector3i, point: Vector3, ray: Array, deep: bool) -> Array[Dictionary]:
	var size := VehicleDesign.box_of(start)
	var grid := VehicleDesign.GRID
	var centre := (Vector3(start.at) + Vector3(size) * 0.5) * grid
	var normal := Vector3(side)
	var counts := Vector3i.ZERO
	var from: Vector3 = ray[0]
	var way: Vector3 = ray[1]
	if normal.length_squared() > 0.5:
		var hit: Variant = Plane(normal, point).intersects_ray(from, way)
		if hit == null:
			hit = Plane(normal, point).project(from + way * 4.0)
		hit = centre + ((hit as Vector3) - centre).limit_length(REACH)   # a ray nearly along the sheet
		for axis in 3:
			if side[axis] == 0:
				counts[axis] = roundi(((hit as Vector3)[axis] - centre[axis]) / (size[axis] * grid))
		if deep:
			var points := Geometry3D.get_closest_points_between_segments(centre - normal * 400.0, centre + normal * 400.0, from, from + way * 800.0)
			var along := clampf((points[0] - centre).dot(normal), -REACH, REACH)
			var axis := 0 if side.x != 0 else 1 if side.y != 0 else 2
			counts[axis] = roundi(along / (size[axis] * grid)) * (1 if side[axis] > 0 else -1)
	var out: Array[Dictionary] = []
	var step := Vector3i(signi(counts.x), signi(counts.y), signi(counts.z))
	for x in absi(counts.x) + 1:
		for y in absi(counts.y) + 1:
			for z in absi(counts.z) + 1:
				if out.size() >= MOST:
					return out
				var one: Dictionary = start.duplicate()
				one.at = start.at + Vector3i(x * step.x * size.x, y * step.y * size.y, z * step.z * size.z)
				out.append(one)
	return out


## The turned part's own direction `local` in cells of the vehicle.
static func _turned(turn: int, local: Vector3i) -> Vector3i:
	return Vector3i((UnpBuild.get_turn_basis(turn) * Vector3(local)).round())


## Which of `ways` (cells) the mouse went along on the screen, and how many steps: [way, steps].
static func _along(start: Dictionary, ways: Array[Vector3i], screen: Callable, mouse: Vector2) -> Array:
	var size := VehicleDesign.box_of(start)
	var centre := (Vector3(start.at) + Vector3(size) * 0.5) * VehicleDesign.GRID
	var from: Vector2 = screen.call(centre)
	var best: Array = [Vector3i.ZERO, 0]
	var nearest := INF
	for way in ways:
		var step: Vector2 = (screen.call(centre + Vector3(way) * VehicleDesign.GRID) as Vector2) - from
		if step.length_squared() < 1.0:
			continue
		var t := (mouse - from).dot(step) / step.length_squared()
		if t <= 0.3:
			continue
		var off := (mouse - from - step * t).length()
		if off < nearest:
			nearest = off
			best = [way, roundi(t)]
	return best


## How far along two ways (cells) the mouse is on the screen: [steps along the first, along the second].
static func _across(start: Dictionary, first: Vector3i, second: Vector3i, screen: Callable, mouse: Vector2) -> Vector2i:
	var size := VehicleDesign.box_of(start)
	var centre := (Vector3(start.at) + Vector3(size) * 0.5) * VehicleDesign.GRID
	var from: Vector2 = screen.call(centre)
	var a: Vector2 = (screen.call(centre + Vector3(first) * VehicleDesign.GRID) as Vector2) - from
	var b: Vector2 = (screen.call(centre + Vector3(second) * VehicleDesign.GRID) as Vector2) - from
	var det := a.x * b.y - a.y * b.x
	if absf(det) < 1.0:
		return Vector2i.ZERO
	var m := mouse - from
	return Vector2i(roundi((m.x * b.y - m.y * b.x) / det), roundi((a.x * m.y - a.y * m.x) / det))


static func _wedges(start: Dictionary, screen: Callable, mouse: Vector2, deep: bool, end: Variant = null) -> Array[Dictionary]:
	var own := VehicleDesign.own_box_of(start)
	var sideways := _turned(start.turn, Vector3i(own.x, 0, 0))
	var up_slope := _turned(start.turn, Vector3i(0, own.y, own.z))
	var out: Array[Dictionary] = []
	if deep or end != null:
		var steps := _across(start, sideways, up_slope, screen, mouse)
		if end != null:   # as far along each as the cell under the mouse is
			steps = Vector2i(_steps(start.at, end, sideways), _steps(start.at, end, up_slope))
		for i in absi(steps.x) + 1:
			for j in absi(steps.y) + 1:
				if out.size() < MOST:
					var one: Dictionary = start.duplicate()
					one.at = start.at + sideways * i * signi(steps.x) + up_slope * j * signi(steps.y)
					out.append(one)
		return out
	var found := _along(start, [sideways, -sideways, up_slope, -up_slope], screen, mouse)
	for i in mini(int(found[1]), MOST - 1) + 1:
		var one: Dictionary = start.duplicate()
		one.at = start.at + (found[0] as Vector3i) * i
		out.append(one)
	return out


static func _pyramids(start: Dictionary, screen: Callable, mouse: Vector2, deep: bool, end: Variant = null) -> Array[Dictionary]:
	var locals: Array[Vector3i] = [Vector3i(1, -1, 0), Vector3i(-1, 1, 0), Vector3i(1, 0, -1), Vector3i(-1, 0, 1), Vector3i(0, 1, -1), Vector3i(0, -1, 1)]
	var ways: Array[Vector3i] = []
	for local in locals:
		ways.append(_turned(start.turn, local))
	var found := _along(start, ways, screen, mouse)
	if end != null:   # the diagonal that goes furthest toward the cell under the mouse
		found = [Vector3i.ZERO, 0]
		for way in ways:
			if _steps(start.at, end, way) > int(found[1]):
				found = [way, _steps(start.at, end, way)]
	var steps: int = mini(found[1], 60)
	if steps <= 0:
		return [start]
	var local := locals[ways.find(found[0])]
	var pyramid: int = start.shape
	var inverse := PartCatalog.number_of(&"inverse_pyramid")
	var block := PartCatalog.number_of(&"block")
	var out: Array[Dictionary] = []
	if not deep:
		var gap := local.min(Vector3i.ZERO)   # the cell under the face between two pyramids
		for i in steps + 1:
			out.append(_one(start, pyramid, local * i))
			if i < steps:
				out.append(_one(start, inverse, local * i + gap))
		return out
	# The triangle under the diagonal: by how far under the slanted face each cell is.
	var last := local * steps
	var low := last.min(Vector3i.ZERO)
	var high := last.max(Vector3i.ZERO)
	for x in range(low.x, high.x + 1):
		for y in range(low.y, high.y + 1):
			for z in range(low.z, high.z + 1):
				var under := x + y + z
				var shape := pyramid if under == 0 else inverse if under == -1 else block if under < -1 else -1
				if shape >= 0 and out.size() < MOST:
					out.append(_one(start, shape, Vector3i(x, y, z)))
	return out


static func _one(start: Dictionary, shape: int, local: Vector3i) -> Dictionary:
	var one: Dictionary = start.duplicate()
	one.shape = shape
	one.at = start.at + _turned(start.turn, local)
	return one
