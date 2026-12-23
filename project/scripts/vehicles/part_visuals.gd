class_name PartVisuals
extends RefCounted
## What knobs and dials show besides their shape: the dial's pointer and its marks, the knob's cap
## with its line. Not solid, and the same in the world, in the editor and on the part icons.
##
## Meshes are in metres in the frame of a part that isn't turned: its low corner at 0, its top +y.

const POINTER_SWEEP := 135.0   # degrees either way a dial's pointer goes from its lowest to its highest
const KNOB_SWEEP := 90.0       # and a knob's line: left at its lowest, right at its highest
const DARK := Color(0.12, 0.12, 0.13)
const LIGHT := Color(0.92, 0.92, 0.9)
const ACCENT := Color(0.85, 0.2, 0.16)
const MARKS := 11

static var _meshes := {}


## What moves: the dial's pointer, the knob's cap.
static func moving_mesh(kind: StringName) -> ArrayMesh:
	return _cached(&"%s_moving" % kind)


## What stays: the dial's marks. Empty for a knob.
static func still_mesh(kind: StringName) -> ArrayMesh:
	return _cached(&"%s_still" % kind)


## A part at `at` turned by `turn`, in metres in the frame of its build.
static func frame_of(at: Vector3i, turn: int) -> Transform3D:
	var grid := UnpBuild.get_grid()
	var half := Vector3.ONE * 0.5 * grid
	return Transform3D(UnpBuild.get_turn_basis(turn), Vector3(at) * grid + half) * Transform3D(Basis(), -half)


## How far the moving part is turned, `share` of the way from its lowest (0) to its highest (1).
## A dial's pointer goes on round past its marks; a knob's line stops at them.
static func turned_by(kind: StringName, share: float) -> Transform3D:
	var middle := Vector3(0.5, 0.0, 0.5) * UnpBuild.get_grid()
	var degrees := lerpf(-POINTER_SWEEP, POINTER_SWEEP, share) if kind == &"dial" else lerpf(-KNOB_SWEEP, KNOB_SWEEP, clampf(share, 0.0, 1.0))
	return Transform3D(Basis(), middle) * Transform3D(Basis(Vector3.UP, -deg_to_rad(degrees)), Vector3.ZERO) * Transform3D(Basis(), -middle)


static func _cached(name: StringName) -> ArrayMesh:
	if not _meshes.has(name):
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		match name:
			&"dial_moving":   # a pointer from the middle of the sunk face, pointing to -z at 0
				_box(tool, Vector3(0.47, 0.8, 0.14), Vector3(0.53, 0.86, 0.53), ACCENT)
				_box(tool, Vector3(0.43, 0.8, 0.43), Vector3(0.57, 0.88, 0.57), DARK)
			&"dial_still":
				for i in MARKS:
					var angle := deg_to_rad(lerpf(-POINTER_SWEEP, POINTER_SWEEP, i / float(MARKS - 1)))
					var way := Vector3(sin(angle), 0.0, -cos(angle))
					var long := 0.07 if i % 5 == 0 else 0.04
					_bar(tool, Vector3(0.5, 0.8, 0.5) + way * (0.36 - long), Vector3(0.5, 0.8, 0.5) + way * 0.36, 0.025, 0.02, LIGHT)
			&"knob_moving":   # an eight-sided cap on top, with a line along -z at 0
				_octagon(tool, Vector3(0.5, 1.0, 0.5), 0.22, 0.12, DARK)
				_box(tool, Vector3(0.475, 1.12, 0.3), Vector3(0.525, 1.135, 0.5), LIGHT)
		tool.generate_normals()
		var mesh := tool.commit()
		if mesh.get_surface_count() > 0:   # in metres
			var arrays := mesh.surface_get_arrays(0)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in points.size():
				points[i] *= UnpBuild.get_grid()
			arrays[Mesh.ARRAY_VERTEX] = points
			mesh = ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_meshes[name] = mesh
	return _meshes[name]


## A box from `low` to `high`.
static func _box(tool: SurfaceTool, low: Vector3, high: Vector3, color: Color) -> void:
	var c := func(i: int) -> Vector3: return Vector3(high.x if i & 1 else low.x, high.y if i & 2 else low.y, high.z if i & 4 else low.z)
	var middle := (low + high) * 0.5
	for face: Array in [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]:
		var corners: Array[Vector3] = [c.call(face[0]), c.call(face[1]), c.call(face[2]), c.call(face[3])]
		_quad(tool, corners, (corners[0] + corners[2]) * 0.5 - middle, color)


## A flat bar from `a` to `b` on a face, `wide` across and `high` up.
static func _bar(tool: SurfaceTool, a: Vector3, b: Vector3, wide: float, high: float, color: Color) -> void:
	var across := (b - a).cross(Vector3.UP).normalized() * wide * 0.5
	var up := Vector3.UP * high
	var corners: Array[Vector3] = [a - across, b - across, b + across, a + across]
	var middle := (a + b) * 0.5 + up * 0.5
	_quad(tool, [corners[0] + up, corners[1] + up, corners[2] + up, corners[3] + up], Vector3.UP, color)
	for i in 4:
		var p := corners[i]
		var q := corners[(i + 1) % 4]
		_quad(tool, [p, q, q + up, p + up], (p + q) * 0.5 + up * 0.5 - middle, color)


static func _octagon(tool: SurfaceTool, base: Vector3, half: float, high: float, color: Color) -> void:
	var ring: Array[Vector3] = []
	for i in 8:
		var angle := TAU * (i + 0.5) / 8.0
		ring.append(base + Vector3(cos(angle), 0.0, sin(angle)) * half / cos(PI / 8.0))
	var up := Vector3.UP * high
	for i in 8:
		var p := ring[i]
		var q := ring[(i + 1) % 8]
		_quad(tool, [p, q, q + up, p + up], (p + q) * 0.5 - base, color)
		_triangle(tool, [base + up, p + up, q + up], Vector3.UP, color)


## Its front faces `outward`, which is how Godot sees it: clockwise from the front.
static func _quad(tool: SurfaceTool, corners: Array[Vector3], outward: Vector3, color: Color) -> void:
	_triangle(tool, [corners[0], corners[1], corners[2]], outward, color)
	_triangle(tool, [corners[0], corners[2], corners[3]], outward, color)


static func _triangle(tool: SurfaceTool, corners: Array[Vector3], outward: Vector3, color: Color) -> void:
	if (corners[1] - corners[0]).cross(corners[2] - corners[0]).dot(outward) > 0.0:
		corners = [corners[0], corners[2], corners[1]]
	tool.set_color(color)
	for p in corners:
		tool.add_vertex(p)
