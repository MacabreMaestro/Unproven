class_name PartVisuals
extends RefCounted
## The meshes of what logic parts show besides their shape (ControlLook puts them together): the
## dial's pointer and its marks, the knob's cap with its line and the marks of its lowest and highest,
## the switch's lever on its base, a slider panel's tracks and knobs, a light's bulb in its socket,
## a processor's pins. Not solid, and the same in the world and in the editor. The marks are flat,
## drawn by control_marks.gdshader on a square over the face (with their own material, on the mesh:
## those who show them don't override it).
##
## What moves (moving_mesh()) is drawn with control_glow.gdshader: what UV2.x marks can glow.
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
const SLIDER_TRAVEL := 0.28    # cells a slider's knob goes either way from the middle of its track
const SLIDER_TRACK := 0.075    # cells: the width of a track
const BULB_AT := Vector3(0.5, 0.82, 0.5)   # cells: the middle of a light's bulb
const PINS_EACH := 4           # pins along each side of a block of a processor
const PIN_COLOR := Color(0.62, 0.63, 0.66)   # tinned metal, seen on a chip of any colour
const TRACK_COLOR := Color(0.03, 0.03, 0.035)

static var _meshes := {}
static var _glowing := 0.0     # what _triangle() marks, as UV2.x


## What moves (or glows): the dial's pointer, the knob's cap, the switch's lever, a slider's knob
## (in the middle of the panel: slider_x() says where each is), a light's bulb.
static func moving_mesh(kind: StringName) -> ArrayMesh:
	return _cached(&"%s_moving" % kind)


## What stays: the marks, the switch's base, a light's socket; a slider panel's `count` tracks.
static func still_mesh(kind: StringName, count := 1) -> ArrayMesh:
	return _cached(&"slider_still_%d" % clampi(count, 1, LogicPorts.MOST_SLIDERS) if kind == &"slider" else &"%s_still" % kind)


## Cells across the panel to the middle of slider `i` of `count`.
static func slider_x(i: int, count: int) -> float:
	return 0.5 if count <= 1 else lerpf(0.24, 0.76, float(i) / float(count - 1))


## The pins of a processor `size` cells (x, z): `pins` along each side of its chip (front -z, right
## +x, back +z, left -x), in the middle of each, as small legs bent out over its foot. Each side has
## room for PINS_EACH a block.
static func pins_mesh(size: Vector2i, pins: PackedInt32Array) -> ArrayMesh:
	var name := StringName("pins_%dx%d_%s" % [size.x, size.y, ",".join(Array(pins).map(func(n: int) -> String: return str(n)))])
	if _meshes.has(name):
		return _meshes[name]
	var w := float(size.x)
	var l := float(size.y)
	var inset := 0.1            # the chip's sides, in from the part's (parts.cpp)
	var low := 0.15             # the top of the foot
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Each side: [the middle of its edge of the chip, along it, out from it, its length in blocks].
	var sides: Array = [[Vector3(w * 0.5, 0, inset), Vector3.RIGHT, Vector3.FORWARD, w], [Vector3(w - inset, 0, l * 0.5), Vector3.BACK, Vector3.RIGHT, l],
		[Vector3(w * 0.5, 0, l - inset), Vector3.LEFT, Vector3.BACK, w], [Vector3(inset, 0, l * 0.5), Vector3.FORWARD, Vector3.LEFT, l]]
	for side in mini(pins.size(), 4):
		var middle: Vector3 = sides[side][0]
		var along: Vector3 = sides[side][1]
		var out: Vector3 = sides[side][2]
		var blocks: float = sides[side][3]
		var room := roundi(blocks) * PINS_EACH
		var pitch := (blocks - inset * 2.0) / room
		var count := mini(pins[side], room)
		for k in count:
			var at := middle + along * ((k - (count - 1) * 0.5) * pitch)
			var half := along.abs() * pitch * 0.18
			# The leg out of the chip's side, then its foot on the foot.
			_box(tool, (at + Vector3.UP * (low + 0.02) - half).min(at + out * 0.035 + Vector3.UP * (low + 0.1) + half),
				(at + Vector3.UP * (low + 0.02) - half).max(at + out * 0.035 + Vector3.UP * (low + 0.1) + half), PIN_COLOR)
			_box(tool, (at + out * 0.02 + Vector3.UP * low - half).min(at + out * 0.075 + Vector3.UP * (low + 0.025) + half),
				(at + out * 0.02 + Vector3.UP * low - half).max(at + out * 0.075 + Vector3.UP * (low + 0.025) + half), PIN_COLOR)
	tool.generate_normals()
	var mesh := tool.commit()
	if mesh.get_surface_count() > 0:
		var arrays := mesh.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in points.size():
			points[i] *= UnpBuild.get_grid()
		arrays[Mesh.ARRAY_VERTEX] = points
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, MaterialLibrary.get_material(&"vehicle"))
	if _meshes.size() > 400:   # pins of many counts: keep it from growing without end
		for old: StringName in _meshes.keys().filter(func(key: StringName) -> bool: return String(key).begins_with("pins_")):
			_meshes.erase(old)
	_meshes[name] = mesh
	return mesh


## A part at `at` turned by `turn`, in metres in the frame of its build.
static func frame_of(at: Vector3i, turn: int) -> Transform3D:
	var grid := UnpBuild.get_grid()
	var half := Vector3.ONE * 0.5 * grid
	return Transform3D(UnpBuild.get_turn_basis(turn), Vector3(at) * grid + half) * Transform3D(Basis(), -half)


## How far the moving part is turned, `share` of the way from its lowest (0) to its highest (1).
## A dial's pointer goes on round past its marks; a knob's line stops at them. A switch's lever
## leans over from its base, on top of the part.
static func turned_by(kind: StringName, share: float) -> Transform3D:
	if kind == &"slider":   # along its track: its lowest toward +z, its highest toward -z
		return Transform3D(Basis(), Vector3(0.0, 0.0, lerpf(SLIDER_TRAVEL, -SLIDER_TRAVEL, clampf(share, 0.0, 1.0))) * UnpBuild.get_grid())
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
			&"dial_moving":   # a pointer from the middle of the sunk face, pointing to -z at 0; both glow
				_glowing = 1.0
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
			&"knob_moving":   # an eight-sided cap on top, with a line along -z at 0 that glows
				_octagon(tool, Vector3(0.5, 1.0, 0.5), 0.22, 0.12, DARK)
				_glowing = 1.0
				_box(tool, Vector3(0.475, 1.12, 0.3), Vector3(0.525, 1.135, 0.5), LIGHT)
			&"slider_moving":   # a square knob on its track, in the middle of the panel, with a line across
				_box(tool, Vector3(0.43, 1.0, 0.44), Vector3(0.57, 1.07, 0.56), Color(0.6, 0.61, 0.63))
				_box(tool, Vector3(0.44, 1.07, 0.485), Vector3(0.56, 1.075, 0.515), DARK)
			&"light_moving":    # the bulb: a low dome in the middle of the hollow, that glows
				_glowing = 1.0
				_octagon(tool, Vector3(0.5, 0.7, 0.5), 0.22, 0.08, LIGHT)
				_octagon(tool, Vector3(0.5, 0.78, 0.5), 0.18, 0.06, LIGHT)
				_octagon(tool, Vector3(0.5, 0.84, 0.5), 0.11, 0.035, LIGHT)
			&"light_still":     # the ring it sits in
				_octagon(tool, Vector3(0.5, 0.7, 0.5), 0.3, 0.025, DARK)
			&"slider_still_1", &"slider_still_2", &"slider_still_3":   # the tracks, dark and just over the top
				var count := int(String(name).right(1))
				for i in count:
					var x := slider_x(i, count)
					_box(tool, Vector3(x - SLIDER_TRACK * 0.5, 1.0, 0.5 - SLIDER_TRAVEL - 0.07), Vector3(x + SLIDER_TRACK * 0.5, 1.004, 0.5 + SLIDER_TRAVEL + 0.07), TRACK_COLOR)
		_glowing = 0.0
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
			elif not name.ends_with(&"_moving"):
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
	tool.set_uv2(Vector2(_glowing, 0.0))   # control_glow.gdshader: whether it glows
	for p in corners:
		tool.add_vertex(p)
