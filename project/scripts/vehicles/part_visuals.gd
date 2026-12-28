class_name PartVisuals
extends RefCounted
## The meshes of what logic parts show besides their shape (ControlLook puts them together and
## chooses their materials): the dial's flat pointer, its marks and the face behind them that lights
## up, the knob's cap with its line and the marks of its lowest and highest, the switch's rocker in
## its frame, a button's cap in its ring, a slider panel's tracks and knobs, a light's bulb in its socket, a processor's pins.
## Not solid, the same in the world and in the editor, and all inside the part's cell. The marks are
## flat, drawn by control_marks.gdshader on a square over the face. What UV2.x marks (1) can glow
## (control_glow.gdshader): a dial's face, a light's bulb.
## Meshes are in metres in the frame of a part that isn't turned: its low corner at 0, its top +y.

const POINTER_SWEEP := 135.0   # degrees either way a dial's pointer goes from its lowest to its highest
const KNOB_SWEEP := 90.0       # and a knob's line: left at its lowest, right at its highest
const SWITCH_TILT := 12.0      # degrees a switch's rocker tips: its -z end down off (0), its +z end at its last
const BUTTON_SINKS := 0.05     # cells a button's cap goes down while it is held
const DARK := Color(0.12, 0.12, 0.13)
const LIGHT := Color(0.92, 0.92, 0.9)
const ACCENT := Color(0.85, 0.2, 0.16)
const FACE := Color(0.8, 0.8, 0.78)    # a dial's face, behind its marks: what lights up
const MARK_COLOR := Color(0.04, 0.04, 0.045)
const MARKS := 11
const DIAL_FACE := 0.8         # cells up: the dial's sunk face (parts.cpp)
const KNOB_TOP := 1.0          # the top of a knob's cell, a switch's, a slider's and a button's: their
const SWITCH_TOP := 1.0        # moving parts stand on it (parts.cpp)
const SLIDER_TOP := 1.0
const MARKS_OUT := 0.36        # cells from the middle to the outer end of the marks
const SLIDER_TRAVEL := 0.28    # cells a slider's knob goes either way from the middle of its track
const SLIDER_TRACK := 0.075    # cells: the width of a track
const BULB_AT := Vector3(0.5, 0.82, 0.5)   # cells: the middle of a light's bulb
const GLASS_AT := Vector3(0.5, 0.5, 0.5)   # and of a bulb's glass (on its socket, parts.cpp)
const TOGGLE_TILT := 25.0      # degrees a toggle switch's lever tips either way
const LEVER_TILT := 35.0       # and a lever switch's
const PIVOT_Y := 1.07          # cells up: where a toggle's and a lever's handles turn
const METAL := Color(0.72, 0.73, 0.72)   # chrome and brass bits of the older looks
const BRASS := Color(0.72, 0.58, 0.3)
const YELLOW := Color(0.95, 0.78, 0.12)  # the collar of a mushroom button
const PINS_EACH := 4           # pins along each side of a block of a processor
const PIN_COLOR := Color(0.03, 0.03, 0.035)
const TRACK_COLOR := Color(0.03, 0.03, 0.035)

static var _meshes := {}
static var _materials := {}    # name -> ShaderMaterial
static var _glowing := 0.0     # what _triangle() marks, as UV2.x


## What moves (or glows): the dial's pointer, the knob's cap, the switch's rocker or handle, the
## button's cap, a slider's knob (in the middle of the panel: slider_x() says where each is), a
## light's bulb, an indicator's lens, a bulb's glass. `style`: the part's (VehicleDesign.PART_SETTINGS).
static func moving_mesh(kind: StringName, style := 0) -> ArrayMesh:
	return _cached(StringName("%s_moving%s" % [kind, _styled(style)]))


## What stays: the marks, the switch's frame, the button's ring, a light's socket, an indicator's
## bezel, a bulb's cage; a slider panel's `count` tracks.
static func still_mesh(kind: StringName, count := 1, style := 0) -> ArrayMesh:
	return _cached(&"slider_still_%d" % clampi(count, 1, LogicPorts.MOST_SLIDERS) if kind == &"slider" else StringName("%s_still%s" % [kind, _styled(style)]))


static func _styled(style: int) -> String:
	return "" if style <= 0 else "_%d" % style


## Where the light of a lamp comes from, in cells.
static func lamp_at(kind: StringName) -> Vector3:
	return GLASS_AT if kind == &"bulb" else BULB_AT


## Whether a part's still mesh is its marks (marks_material()).
static func has_marks(kind: StringName) -> bool:
	return kind == &"dial" or kind == &"knob"


## A dial's face behind its marks and pointer, which lights up (UV2.x = 1).
static func face_mesh() -> ArrayMesh:
	return _cached(&"dial_face")


## Cells across the panel to the middle of slider `i` of `count`.
static func slider_x(i: int, count: int) -> float:
	return 0.5 if count <= 1 else lerpf(0.24, 0.76, float(i) / float(count - 1))


## The pins of a processor `size` cells (x, z): `pins` along each side of its chip (front -z, right
## +x, back +z, left -x), in the middle of each, as small black blocks at its bottom. Each side has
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
			# A small black block at the bottom of the chip's side, out over the foot.
			var one := at - out * 0.01 + Vector3.UP * low - half
			var other := at + out * 0.03 + Vector3.UP * (low + 0.06) + half
			_box(tool, one.min(other), one.max(other), PIN_COLOR)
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
## A dial's pointer goes on round past its marks; a knob's line stops at them. A switch's rocker tips
## about its middle; a button's cap sinks.
static func turned_by(kind: StringName, share: float, style := 0) -> Transform3D:
	if kind == &"switch" and style > 0:   # a toggle's or a lever's handle, about its pivot
		var pivot := Vector3(0.5, PIVOT_Y, 0.5) * UnpBuild.get_grid()
		var tilt := TOGGLE_TILT if style == 1 else LEVER_TILT
		var angle := deg_to_rad(lerpf(-tilt, tilt, clampf(share, 0.0, 1.0)))
		return Transform3D(Basis(), pivot) * Transform3D(Basis(Vector3.RIGHT, angle), Vector3.ZERO) * Transform3D(Basis(), -pivot)
	if kind == &"button":
		return Transform3D(Basis(), Vector3(0.0, -BUTTON_SINKS * clampf(share, 0.0, 1.0), 0.0) * UnpBuild.get_grid())
	if kind == &"slider":   # along its track: its lowest toward +z, its highest toward -z
		return Transform3D(Basis(), Vector3(0.0, 0.0, lerpf(SLIDER_TRAVEL, -SLIDER_TRAVEL, clampf(share, 0.0, 1.0))) * UnpBuild.get_grid())
	if kind == &"switch":
		var base := Vector3(0.5, SWITCH_TOP + 0.02, 0.5) * UnpBuild.get_grid()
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
			&"dial_moving":   # a flat pointer from the middle, to -z at 0, on a dark hub
				var y := DIAL_FACE + 0.012
				_flat(tool, [Vector2(0.5, 0.15), Vector2(0.527, 0.5), Vector2(0.473, 0.5)], y, ACCENT)
				_flat(tool, [Vector2(0.473, 0.5), Vector2(0.527, 0.5), Vector2(0.515, 0.6), Vector2(0.485, 0.6)], y, ACCENT)
				_flat(tool, _ring_points(Vector2(0.5, 0.5), 0.05, 12), y + 0.003, DARK)
			&"dial_face":     # under the marks and pointer, as wide as the hollow (parts.cpp): it lights up
				_glowing = 1.0
				_flat(tool, _ring_points(Vector2(0.5, 0.5), 0.4, 32), DIAL_FACE + 0.002, FACE)
			&"dial_still":
				_marks_square(tool, DIAL_FACE + 0.006)
			&"knob_still":
				_marks_square(tool, KNOB_TOP + 0.004)
			&"switch_moving":   # a rocker, tipping about its middle, with a mark on its "on" end (+z)
				_box(tool, Vector3(0.33, SWITCH_TOP + 0.0, 0.25), Vector3(0.67, SWITCH_TOP + 0.07, 0.75), LIGHT)
				_box(tool, Vector3(0.42, SWITCH_TOP + 0.07, 0.62), Vector3(0.58, SWITCH_TOP + 0.074, 0.7), ACCENT)
			&"switch_still":    # the frame round the rocker
				for side: Array in [[0.28, 0.2, 0.72, 0.24], [0.28, 0.76, 0.72, 0.8], [0.28, 0.24, 0.32, 0.76], [0.68, 0.24, 0.72, 0.76]]:
					_box(tool, Vector3(side[0], SWITCH_TOP, side[1]), Vector3(side[2], SWITCH_TOP + 0.04, side[3]), DARK)
			&"button_moving":   # a round red cap, standing out of its ring
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.2, 0.08, ACCENT)
			&"button_still":    # the dark ring round it
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.27, 0.03, DARK)
			&"knob_moving":   # an eight-sided cap on top, with a light line along -z at 0
				_octagon(tool, Vector3(0.5, KNOB_TOP, 0.5), 0.22, 0.11, DARK)
				_box(tool, Vector3(0.475, KNOB_TOP + 0.11, 0.3), Vector3(0.525, KNOB_TOP + 0.122, 0.5), LIGHT)
			&"slider_moving":   # a square knob on its track, in the middle of the panel, with a line across
				_box(tool, Vector3(0.43, SLIDER_TOP, 0.44), Vector3(0.57, SLIDER_TOP + 0.07, 0.56), Color(0.6, 0.61, 0.63))
				_box(tool, Vector3(0.44, SLIDER_TOP + 0.07, 0.485), Vector3(0.56, SLIDER_TOP + 0.075, 0.515), DARK)
			&"light_moving":    # the bulb: a low dome in the middle of the hollow, that glows
				_glowing = 1.0
				_octagon(tool, Vector3(0.5, 0.7, 0.5), 0.22, 0.08, LIGHT)
				_octagon(tool, Vector3(0.5, 0.78, 0.5), 0.18, 0.06, LIGHT)
				_octagon(tool, Vector3(0.5, 0.84, 0.5), 0.11, 0.035, LIGHT)
			&"light_still":     # the ring it sits in
				_octagon(tool, Vector3(0.5, 0.7, 0.5), 0.3, 0.025, DARK)
			&"switch_moving_1":   # a toggle: a thin bat handle from its pivot, a ball on its end
				_octagon(tool, Vector3(0.5, PIVOT_Y - 0.02, 0.5), 0.03, 0.24, METAL)
				_octagon(tool, Vector3(0.5, PIVOT_Y + 0.2, 0.5), 0.05, 0.06, METAL)
			&"switch_still_1":    # its round plate and the nut it stands in
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.17, 0.025, DARK)
				_octagon(tool, Vector3(0.5, SWITCH_TOP + 0.025, 0.5), 0.08, 0.05, METAL)
			&"switch_moving_2":   # a lever: a flat arm from its pivot, a black grip on its end
				_box(tool, Vector3(0.465, PIVOT_Y - 0.03, 0.47), Vector3(0.535, PIVOT_Y + 0.34, 0.53), METAL)
				_octagon(tool, Vector3(0.5, PIVOT_Y + 0.32, 0.5), 0.065, 0.12, DARK)
			&"switch_still_2":    # its base plate and the two cheeks it turns between
				_box(tool, Vector3(0.3, SWITCH_TOP, 0.18), Vector3(0.7, SWITCH_TOP + 0.03, 0.82), DARK)
				for x: float in [0.4, 0.55]:
					_box(tool, Vector3(x, SWITCH_TOP + 0.03, 0.4), Vector3(x + 0.05, PIVOT_Y + 0.05, 0.6), DARK)
			&"button_moving_1":   # a square cap
				_box(tool, Vector3(0.32, SWITCH_TOP, 0.32), Vector3(0.68, SWITCH_TOP + 0.08, 0.68), ACCENT)
			&"button_still_1":    # its square frame
				for side: Array in [[0.26, 0.26, 0.74, 0.3], [0.26, 0.7, 0.74, 0.74], [0.26, 0.3, 0.3, 0.7], [0.7, 0.3, 0.74, 0.7]]:
					_box(tool, Vector3(side[0], SWITCH_TOP, side[1]), Vector3(side[2], SWITCH_TOP + 0.03, side[3]), DARK)
			&"button_moving_2":   # a mushroom head on a stem
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.1, 0.1, DARK)
				_octagon(tool, Vector3(0.5, SWITCH_TOP + 0.1, 0.5), 0.3, 0.07, ACCENT)
				_octagon(tool, Vector3(0.5, SWITCH_TOP + 0.17, 0.5), 0.24, 0.03, ACCENT)
			&"button_still_2":    # the yellow collar round its stem
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.2, 0.04, YELLOW)
			&"indicator_moving":   # a round jewel lens, domed, that glows
				_glowing = 1.0
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.13, 0.045, LIGHT)
				_octagon(tool, Vector3(0.5, SWITCH_TOP + 0.045, 0.5), 0.1, 0.03, LIGHT)
				_octagon(tool, Vector3(0.5, SWITCH_TOP + 0.075, 0.5), 0.06, 0.02, LIGHT)
			&"indicator_still":    # its chrome bezel
				_octagon(tool, Vector3(0.5, SWITCH_TOP, 0.5), 0.18, 0.03, METAL)
			&"indicator_moving_1":   # a square lens
				_glowing = 1.0
				_box(tool, Vector3(0.36, SWITCH_TOP, 0.36), Vector3(0.64, SWITCH_TOP + 0.04, 0.64), LIGHT)
			&"indicator_still_1", &"indicator_still_2":   # a dark bezel round it
				var outline: Array = _indicator_outline(String(name).ends_with("2"), 0.04)
				_prism(tool, outline, SWITCH_TOP, SWITCH_TOP + 0.025, DARK)
			&"indicator_moving_2":   # a triangular lens, pointing ahead (-z)
				_glowing = 1.0
				_prism(tool, _indicator_outline(true, 0.0), SWITCH_TOP, SWITCH_TOP + 0.04, LIGHT)
			&"bulb_moving", &"bulb_moving_1":   # the glass of a bulb, wide in the middle and round on top, that glows
				_glowing = 1.0
				var rings := [[0.22, 0.09], [0.27, 0.14], [0.33, 0.18], [0.41, 0.2], [0.5, 0.2], [0.58, 0.18], [0.65, 0.14], [0.7, 0.09], [0.73, 0.045]]
				for i in rings.size() - 1:
					var radius: float = rings[i][1]
					_octagon(tool, Vector3(0.5, rings[i][0], 0.5), radius, float(rings[i + 1][0]) - float(rings[i][0]), LIGHT)
			&"bulb_still_1":      # a cage: six bars round the glass, between a ring at the socket and a cap on top
				for i in 6:
					var angle := TAU * (i + 0.5) / 6.0
					var at := Vector2(0.5, 0.5) + Vector2(cos(angle), sin(angle)) * 0.25
					_box(tool, Vector3(at.x - 0.016, 0.2, at.y - 0.016), Vector3(at.x + 0.016, 0.8, at.y + 0.016), DARK)
				_bars_ring(tool, 0.26, 0.2, 0.03, DARK)
				_bars_ring(tool, 0.26, 0.5, 0.025, DARK)
				_octagon(tool, Vector3(0.5, 0.78, 0.5), 0.27, 0.03, DARK)
				_octagon(tool, Vector3(0.5, 0.81, 0.5), 0.07, 0.04, BRASS)
			&"slider_still_1", &"slider_still_2", &"slider_still_3":   # the tracks, dark and just over the top
				var count := int(String(name).right(1))
				for i in count:
					var x := slider_x(i, count)
					_box(tool, Vector3(x - SLIDER_TRACK * 0.5, SLIDER_TOP, 0.5 - SLIDER_TRAVEL - 0.07), Vector3(x + SLIDER_TRACK * 0.5, SLIDER_TOP + 0.004, 0.5 + SLIDER_TRAVEL + 0.07), TRACK_COLOR)
		_glowing = 0.0
		var flat: bool = name in [&"dial_still", &"knob_still", &"dial_moving", &"dial_face"]
		if not flat:   # flat ones have their own, up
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


## The outline (x, z) of an indicator's lens: a square, or a triangle pointing to -z; `out` cells bigger.
static func _indicator_outline(triangle: bool, out: float) -> Array:
	if triangle:
		var r := 0.17 + out * 2.0
		return [Vector2(0.5, 0.5 - r), Vector2(0.5 + r * 0.866, 0.5 + r * 0.5), Vector2(0.5 - r * 0.866, 0.5 + r * 0.5)]
	var h := 0.14 + out
	return [Vector2(0.5 - h, 0.5 - h), Vector2(0.5 + h, 0.5 - h), Vector2(0.5 + h, 0.5 + h), Vector2(0.5 - h, 0.5 + h)]


## Straight up from a convex outline (x, z) from `y0` to `y1`, closed on top.
static func _prism(tool: SurfaceTool, outline: Array, y0: float, y1: float, color: Color) -> void:
	var middle := Vector3.ZERO
	for p: Vector2 in outline:
		middle += Vector3(p.x, 0.0, p.y) / outline.size()
	for i in outline.size():
		var a: Vector2 = outline[i]
		var b: Vector2 = outline[(i + 1) % outline.size()]
		var p := Vector3(a.x, y0, a.y)
		var q := Vector3(b.x, y0, b.y)
		var up := Vector3.UP * (y1 - y0)
		_quad(tool, [p, q, q + up, p + up], (p + q) * 0.5 - Vector3(middle.x, y0, middle.z), color)
		_triangle(tool, [Vector3(middle.x, y1, middle.z), p + up, q + up], Vector3.UP, color)


## A thin ring of eight straight bars round the middle of the cell, `radius` out, at `y`.
static func _bars_ring(tool: SurfaceTool, radius: float, y: float, high: float, color: Color) -> void:
	for i in 8:
		var a := Vector2(0.5, 0.5) + Vector2.from_angle(TAU * i / 8.0) * radius
		var b := Vector2(0.5, 0.5) + Vector2.from_angle(TAU * (i + 1) / 8.0) * radius
		var along := (b - a).normalized()
		var across := Vector2(-along.y, along.x) * 0.014
		var corners: Array = [a - across, b - across, b + across, a + across]
		_prism(tool, corners, y, y + high, color)


## A box from `low` to `high`.
static func _box(tool: SurfaceTool, low: Vector3, high: Vector3, color: Color) -> void:
	var c := func(i: int) -> Vector3: return Vector3(high.x if i & 1 else low.x, high.y if i & 2 else low.y, high.z if i & 4 else low.z)
	var middle := (low + high) * 0.5
	for face: Array in [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]:
		var corners: Array[Vector3] = [c.call(face[0]), c.call(face[1]), c.call(face[2]), c.call(face[3])]
		_quad(tool, corners, (corners[0] + corners[2]) * 0.5 - middle, color)


## The square the marks are drawn on, `y` cells high: UV in cells.
static func _marks_square(tool: SurfaceTool, y: float) -> void:
	var low := 0.5 - MARKS_OUT - 0.02
	var high := 0.5 + MARKS_OUT + 0.02
	tool.set_normal(Vector3.UP)
	tool.set_color(LIGHT)
	for corner: Vector2 in [Vector2(low, low), Vector2(high, high), Vector2(high, low), Vector2(low, low), Vector2(low, high), Vector2(high, high)]:
		tool.set_uv(corner)
		tool.add_vertex(Vector3(corner.x, y, corner.y))


## A flat polygon facing up, `y` cells high, its corners (x, z) in order either way.
static func _flat(tool: SurfaceTool, corners: Array, y: float, color: Color) -> void:
	tool.set_normal(Vector3.UP)
	for i in range(1, corners.size() - 1):
		var points: Array[Vector3] = [Vector3(corners[0].x, y, corners[0].y), Vector3(corners[i].x, y, corners[i].y), Vector3(corners[i + 1].x, y, corners[i + 1].y)]
		_triangle(tool, points, Vector3.UP, color)


static func _ring_points(middle: Vector2, radius: float, count: int) -> Array:
	var out := []
	for i in count:
		out.append(middle + Vector2.from_angle(TAU * i / count) * radius)
	return out


## The dial's marks round its pointer, the knob's at the two ends of its line: black. `flat`: as the
## vehicle editor draws them (no lights).
static func marks_material(kind: StringName, flat := false) -> ShaderMaterial:
	var name := StringName("marks_%s_%s" % [kind, flat])
	if _materials.has(name):
		return _materials[name]
	var material := ShaderMaterial.new()
	material.shader = preload("res://assets/shaders/control_marks_flat.gdshader") if flat else preload("res://assets/shaders/control_marks.gdshader")
	material.set_shader_parameter(&"mark_outer", MARKS_OUT)
	material.set_shader_parameter(&"mark_color", Vector3(MARK_COLOR.r, MARK_COLOR.g, MARK_COLOR.b))
	_materials[name] = material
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
