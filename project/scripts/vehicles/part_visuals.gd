class_name PartVisuals
extends RefCounted
## What knobs, dials and switches show besides their shape: the dial's pointer and its marks, the
## knob's cap with its line and the marks of its lowest and highest, the switch's lever on its base. Not solid, and the same in the world and
## in the editor. The marks are flat, drawn by control_marks.gdshader on a square over the face
## (with their own material, on the mesh: those who show them don't override it).
##
## Meshes are in metres in the frame of a part that isn't turned: its low corner at 0, its top +y.

const POINTER_SWEEP := 135.0   # degrees either way a dial's pointer goes from its lowest to its highest
const KNOB_SWEEP := 90.0       # and a knob's line: left at its lowest, right at its highest
const SWITCH_TILT := 32.0      # degrees a switch's lever leans: toward -z off (0), +z at its last
const DARK := Color(0.12, 0.12, 0.13)
const LIGHT := Color(0.92, 0.92, 0.9)
const ACCENT := Color(0.85, 0.2, 0.16)
const MARKS := 11
const DIAL_FACE := 0.8         # cells up: the dial's sunk face, the knob's top is 1
const MARKS_OUT := 0.36        # cells from the middle to the outer end of the marks

static var _meshes := {}


## What moves: the dial's pointer, the knob's cap, the switch's lever.
static func moving_mesh(kind: StringName) -> ArrayMesh:
	return _cached(&"%s_moving" % kind)


## What stays: the marks, the switch's base.
static func still_mesh(kind: StringName) -> ArrayMesh:
	return _cached(&"%s_still" % kind)


## A part at `at` turned by `turn`, in metres in the frame of its build.
static func frame_of(at: Vector3i, turn: int) -> Transform3D:
	var grid := UnpBuild.get_grid()
	var half := Vector3.ONE * 0.5 * grid
	return Transform3D(UnpBuild.get_turn_basis(turn), Vector3(at) * grid + half) * Transform3D(Basis(), -half)


## How far the moving part is turned, `share` of the way from its lowest (0) to its highest (1).
## A dial's pointer goes on round past its marks; a knob's line stops at them. A switch's lever
## leans over from its base, on top of the part.
static func turned_by(kind: StringName, share: float) -> Transform3D:
	if kind == &"switch":
		var base := Vector3(0.5, 1.0, 0.5) * UnpBuild.get_grid()
		var lean := deg_to_rad(lerpf(-SWITCH_TILT, SWITCH_TILT, clampf(share, 0.0, 1.0)))
		return Transform3D(Basis(), base) * Transform3D(Basis(Vector3.RIGHT, lean), Vector3.ZERO) * Transform3D(Basis(), -base)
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
				_marks_square(tool, DIAL_FACE)
			&"knob_still":
				_marks_square(tool, 1.0)
			&"switch_moving":   # a lever, narrow at its base and round at its end: a teardrop
				_octagon(tool, Vector3(0.5, 1.0, 0.5), 0.035, 0.2, LIGHT)
				_octagon(tool, Vector3(0.5, 1.16, 0.5), 0.06, 0.035, LIGHT)
				_octagon(tool, Vector3(0.5, 1.195, 0.5), 0.07, 0.06, LIGHT)
				_octagon(tool, Vector3(0.5, 1.255, 0.5), 0.05, 0.03, LIGHT)
			&"switch_still":    # the round base it stands in
				_octagon(tool, Vector3(0.5, 1.0, 0.5), 0.15, 0.03, DARK)
				_octagon(tool, Vector3(0.5, 1.03, 0.5), 0.08, 0.02, DARK)
			&"knob_moving":   # an eight-sided cap on top, with a line along -z at 0
				_octagon(tool, Vector3(0.5, 1.0, 0.5), 0.22, 0.12, DARK)
				_box(tool, Vector3(0.475, 1.12, 0.3), Vector3(0.525, 1.135, 0.5), LIGHT)
		var marks: bool = name in [&"dial_still", &"knob_still"]
		if not marks:   # the marks' square has its own, up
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
			if marks:
				mesh.surface_set_material(0, _marks_material(name.trim_suffix(&"_still")))
			elif name.ends_with(&"_still"):
				mesh.surface_set_material(0, MaterialLibrary.get_material(&"vehicle"))
		_meshes[name] = mesh
	return _meshes[name]


## A box from `low` to `high`.
static func _box(tool: SurfaceTool, low: Vector3, high: Vector3, color: Color) -> void:
	var c := func(i: int) -> Vector3: return Vector3(high.x if i & 1 else low.x, high.y if i & 2 else low.y, high.z if i & 4 else low.z)
	var middle := (low + high) * 0.5
	for face: Array in [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]:
		var corners: Array[Vector3] = [c.call(face[0]), c.call(face[1]), c.call(face[2]), c.call(face[3])]
		_quad(tool, corners, (corners[0] + corners[2]) * 0.5 - middle, color)


## The square the marks are drawn on, just over a face `up` cells high: UV in cells.
static func _marks_square(tool: SurfaceTool, up: float) -> void:
	var low := 0.5 - MARKS_OUT - 0.02
	var high := 0.5 + MARKS_OUT + 0.02
	var y := up + 0.004
	tool.set_normal(Vector3.UP)
	tool.set_color(LIGHT)
	for corner: Vector2 in [Vector2(low, low), Vector2(high, high), Vector2(high, low), Vector2(low, low), Vector2(low, high), Vector2(high, high)]:
		tool.set_uv(corner)
		tool.add_vertex(Vector3(corner.x, y, corner.y))


## The dial's marks round its pointer, the knob's at the two ends of its line.
static func _marks_material(kind: StringName) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = preload("res://assets/shaders/control_marks.gdshader")
	material.set_shader_parameter(&"mark_outer", MARKS_OUT)
	material.set_shader_parameter(&"mark_color", Vector3(LIGHT.r, LIGHT.g, LIGHT.b))
	if kind == &"dial":
		material.set_shader_parameter(&"mark_count", MARKS)
		material.set_shader_parameter(&"mark_long_every", 5)
		material.set_shader_parameter(&"mark_sweep", deg_to_rad(POINTER_SWEEP))
	else:
		material.set_shader_parameter(&"mark_count", 2)
		material.set_shader_parameter(&"mark_long_every", 1)
		material.set_shader_parameter(&"mark_sweep", deg_to_rad(KNOB_SWEEP))
		material.set_shader_parameter(&"mark_long", 0.09)
	return material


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
