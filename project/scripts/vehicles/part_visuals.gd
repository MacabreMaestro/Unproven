class_name PartVisuals
extends RefCounted
## The meshes of what logic parts show besides their shape (ControlLook puts them together and
## chooses their materials): the dial's flat pointer, its marks and the face behind them that lights
## up, the knob's cap with its line and the marks of its lowest and highest, the switch's rocker in
## its frame, a button's cap in its ring, a slider panel's tracks and knobs, a light's bulb in its socket, a processor's pins.
## Not solid, the same in the world and in the editor, and all inside the part's cell.
##
## Made as the parts are (and every new one must be): flat faces, each with its own normal
## (_triangle()), in the colours of their corners, drawn with the parts' own materials (ControlLook).
## Round things are low surfaces of revolution (_lathe()), bars are swept along their paths with
## mitred bends (_sweep()). No smooth normals and no shader of their own: those made them look
## unlike everything else. The marks are flat, drawn by control_marks.gdshader on a square over the
## face. UV.x marks (1) the glass a lamp shines through (lamp_glass.gdshader): a dial's face, a
## light's dome, a lens, a bulb's glass. UV.y: which of the part's own colours a piece takes (_slot,
## SLOTS): made white, colored() gives a copy in the part's colours.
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
const BULB_AT := Vector3(0.5, 0.62, 0.5)   # cells: the middle of a light's bulb
const GLASS_AT := Vector3(0.5, 0.5, 0.5)   # and of a bulb's glass (on its socket, parts.cpp)
const TOGGLE_TILT := 25.0      # degrees a toggle switch's lever tips either way
const LEVER_TILT := 35.0       # and a lever switch's
const PIVOT_Y := 1.07          # cells up: where a toggle's and a lever's handles turn
const METAL := Color(0.72, 0.73, 0.72)   # chrome bits of the older looks (a lever's arm, a toggle's nut)
const PINS_EACH := 4           # pins along each side of a block of a processor
const PIN_COLOR := Color(0.03, 0.03, 0.035)
const TRACK_COLOR := Color(0.03, 0.03, 0.035)
const WHITE := Color(1, 1, 1)  # what takes a colour of the part (_slot): that colour, as it is
const SLOTS := 2               # the colours a control's look takes (parts.cpp: Shape::decor): what one
                               # holds or what glows (1), what holds that (2)
const GLASS_ALPHA := 0.55      # how much of a lamp's glass is seen while it is off (lamp_glass.gdshader)

static var _meshes := {}
static var _materials := {}    # name -> ShaderMaterial
static var _glowing := 0.0     # what _triangle() marks, as UV.x
static var _slot := 0          # and as UV.y: which of the part's own colours it takes (0: none, its own)
static var _slots_of := {}     # mesh -> [its triangles' corners, each triangle's _slot]: slot_faces()
static var _colored := {}      # "mesh id|colours|alpha" -> the copy colored() made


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


## A dial's face behind its marks and pointer, which lights up (UV.x = 1).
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


## The triangles of one of these meshes that take a colour of the part (_slot): [their corners
## (three each, metres), the slot of each], for the vehicle editor to find what is painted.
static func slot_faces(mesh: Mesh) -> Array:
	if _slots_of.has(mesh):
		return _slots_of[mesh]
	var corners := PackedVector3Array()
	var slots := PackedByteArray()
	if mesh != null and mesh.get_surface_count() > 0:
		var arrays := mesh.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var marks: Variant = arrays[Mesh.ARRAY_TEX_UV]
		if marks is PackedVector2Array and (marks as PackedVector2Array).size() == points.size():
			for i in range(0, points.size() - 2, 3):
				var slot := roundi((marks as PackedVector2Array)[i].y)
				if slot > 0:
					corners.append_array([points[i], points[i + 1], points[i + 2]])
					slots.append(slot)
	_slots_of[mesh] = [corners, slots]
	return _slots_of[mesh]


## A copy of one of these meshes with what takes a colour of the part (_slot) in `colors` (one for
## each slot, in order; white where there are fewer) and everything `alpha` opaque (a lamp's glass).
## The same colours give the same copy.
static func colored(mesh: Mesh, colors: Array[Color], alpha := 1.0) -> Mesh:
	if mesh == null or mesh.get_surface_count() == 0:
		return mesh
	var key := "%d|%s|%s" % [mesh.get_instance_id(), colors, alpha]
	if _colored.has(key):
		return _colored[key]
	var arrays := mesh.surface_get_arrays(0)
	var corner_colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var marks: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	for i in corner_colors.size():
		var slot := roundi(marks[i].y)
		var color := corner_colors[i]
		if slot > 0:
			color = colors[slot - 1] if slot <= colors.size() else WHITE
		color.a = alpha
		corner_colors[i] = color
	arrays[Mesh.ARRAY_COLOR] = corner_colors
	var copy := ArrayMesh.new()
	copy.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if _colored.size() > 512:   # many differently painted lamps: start again rather than grow
		_colored.clear()
	_colored[key] = copy
	return copy


## A part at `at` turned by `turn`, in metres in the frame of its build.
static func frame_of(at: Vector3i, turn: int) -> Transform3D:
	var grid := UnpBuild.get_grid()
	var half := Vector3.ONE * 0.5 * grid
	return Transform3D(UnpBuild.get_turn_basis(turn), Vector3(at) * grid + half) * Transform3D(Basis(), -half)


## How far the moving part is turned, `share` of the way from its lowest (0) to its highest (1).
## A dial's pointer goes on round past its marks; a knob's line stops at them. A switch's rocker tips
## about its middle; a button's cap sinks. A lamp's glass stays where it is.
static func turned_by(kind: StringName, share: float, style := 0) -> Transform3D:
	if kind in LogicKeys.LAMPS:   # their glass doesn't move (a triangle turned like a knob is askew)
		return Transform3D()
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
				_slot = 1
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.32, 0.0), Vector2(0.32, 0.05), Vector2(0.28, 0.07), Vector2(0.0, 0.07)], 4, WHITE, Basis().scaled(Vector3(0.7, 1.0, 1.06)))
				_slot = 0
				_box(tool, Vector3(0.44, SWITCH_TOP + 0.07, 0.6), Vector3(0.56, SWITCH_TOP + 0.074, 0.68), ACCENT)
			&"switch_still":    # the frame round the rocker
				_slot = 2
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.44, 0.0), Vector2(0.44, 0.03), Vector2(0.41, 0.045), Vector2(0.38, 0.045), Vector2(0.38, 0.0)], 4, WHITE, Basis().scaled(Vector3(0.78, 1.0, 1.0)))
			&"switch_moving_1":   # a toggle: a thin bat handle from its pivot, tapering to a round end
				_slot = 1
				_lathe(tool, Vector3(0.5, PIVOT_Y - 0.03, 0.5), [Vector2(0.0, 0.0), Vector2(0.035, 0.0), Vector2(0.028, 0.17), Vector2(0.045, 0.2), Vector2(0.05, 0.225), Vector2(0.04, 0.25), Vector2(0.0, 0.26)], 8, WHITE)
			&"switch_still_1":    # its round plate, and the nut it stands in
				_slot = 2
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.18, 0.0), Vector2(0.18, 0.015), Vector2(0.16, 0.028), Vector2(0.0, 0.03)], 8, WHITE)
				_slot = 0
				_lathe(tool, Vector3(0.5, SWITCH_TOP + 0.028, 0.5), [Vector2(0.08, 0.0), Vector2(0.08, 0.045), Vector2(0.06, 0.055), Vector2(0.0, 0.055)], 6, METAL)
			&"switch_moving_2":   # a lever: a flat arm from its pivot, a round grip on its end
				_box(tool, Vector3(0.47, PIVOT_Y - 0.03, 0.475), Vector3(0.53, PIVOT_Y + 0.3, 0.525), METAL)
				_slot = 1
				_lathe(tool, Vector3(0.5, PIVOT_Y + 0.26, 0.5), [Vector2(0.0, 0.0), Vector2(0.05, 0.0), Vector2(0.065, 0.04), Vector2(0.065, 0.12), Vector2(0.05, 0.15), Vector2(0.0, 0.155)], 8, WHITE)
			&"switch_still_2":    # its base plate and the two cheeks it turns between
				_slot = 2
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.4, 0.0), Vector2(0.4, 0.02), Vector2(0.37, 0.035), Vector2(0.0, 0.035)], 4, WHITE, Basis().scaled(Vector3(0.7, 1.0, 1.15)))
				for x: float in [0.41, 0.54]:
					_box(tool, Vector3(x, SWITCH_TOP + 0.035, 0.42), Vector3(x + 0.05, PIVOT_Y + 0.05, 0.58), WHITE)
			&"button_moving":   # a round cap, bevelled at its top, standing out of its ring
				_slot = 1
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.19, 0.0), Vector2(0.19, 0.06), Vector2(0.165, 0.085), Vector2(0.0, 0.09)], 8, WHITE)
			&"button_still":    # the ring round it
				_slot = 2
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.27, 0.0), Vector2(0.27, 0.015), Vector2(0.245, 0.032), Vector2(0.205, 0.032), Vector2(0.205, 0.0)], 8, WHITE)
			&"button_moving_1":   # a square cap
				_slot = 1
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.25, 0.0), Vector2(0.25, 0.06), Vector2(0.22, 0.085), Vector2(0.0, 0.09)], 4, WHITE)
			&"button_still_1":    # its square frame
				_slot = 2
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.35, 0.0), Vector2(0.35, 0.015), Vector2(0.325, 0.032), Vector2(0.27, 0.032), Vector2(0.27, 0.0)], 4, WHITE)
			&"button_moving_2":   # a mushroom head on a stem
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.0, 0.0), Vector2(0.09, 0.0), Vector2(0.09, 0.1), Vector2(0.0, 0.1)], 8, DARK)
				_slot = 1
				_lathe(tool, Vector3(0.5, SWITCH_TOP + 0.09, 0.5), [Vector2(0.0, 0.0), Vector2(0.12, 0.0), Vector2(0.27, 0.02), Vector2(0.285, 0.05), Vector2(0.25, 0.1), Vector2(0.16, 0.14), Vector2(0.0, 0.16)], 8, WHITE)
			&"button_still_2":    # the collar round its stem
				_slot = 2
				_lathe(tool, Vector3(0.5, SWITCH_TOP, 0.5), [Vector2(0.21, 0.0), Vector2(0.21, 0.025), Vector2(0.18, 0.045), Vector2(0.1, 0.045), Vector2(0.1, 0.0)], 8, WHITE)
			&"knob_moving":   # a round cap, bevelled at its top, with a light line along -z at 0
				_slot = 1
				_lathe(tool, Vector3(0.5, KNOB_TOP, 0.5), [Vector2(0.21, 0.0), Vector2(0.22, 0.02), Vector2(0.22, 0.09), Vector2(0.19, 0.115), Vector2(0.0, 0.12)], 8, WHITE)
				_slot = 0
				_box(tool, Vector3(0.48, KNOB_TOP + 0.115, 0.31), Vector3(0.52, KNOB_TOP + 0.126, 0.5), LIGHT)
			&"slider_moving":   # a knob on its track, in the middle of the panel, bevelled, with a line across
				_slot = 1
				_lathe(tool, Vector3(0.5, SLIDER_TOP, 0.5), [Vector2(0.1, 0.0), Vector2(0.1, 0.05), Vector2(0.08, 0.07), Vector2(0.0, 0.07)], 4, WHITE, Basis().scaled(Vector3(1.0, 1.0, 0.85)))
				_slot = 0
				_box(tool, Vector3(0.44, SLIDER_TOP + 0.07, 0.487), Vector3(0.56, SLIDER_TOP + 0.075, 0.513), DARK)
			&"light_moving":    # the bulb: round, twice as wide as the exposed one, on its collar in the hollow, that glows
				_glowing = 1.0
				_slot = 1
				_lathe(tool, Vector3(0.5, 0.0, 0.5), [Vector2(0.0, 0.35), Vector2(0.24, 0.35), Vector2(0.33, 0.43), Vector2(0.385, 0.52), Vector2(0.4, 0.61),
					Vector2(0.385, 0.7), Vector2(0.33, 0.81), Vector2(0.24, 0.9), Vector2(0.125, 0.955), Vector2(0.0, 0.97)], 12, WHITE)
			&"light_still":     # the collar it sits in
				_slot = 2
				_lathe(tool, Vector3(0.5, 0.3, 0.5), [Vector2(0.32, 0.0), Vector2(0.32, 0.03), Vector2(0.27, 0.07), Vector2(0.2, 0.07), Vector2(0.2, 0.0)], 12, WHITE)
			&"indicator_moving", &"indicator_moving_1", &"indicator_moving_2":   # a lens, domed, that glows: round, square or a triangle pointing ahead (-z)
				_glowing = 1.0
				_slot = 1
				var sides := _indicator_sides(name)
				var r := _indicator_size(sides)
				_lathe(tool, _indicator_middle(sides), [Vector2(0.0, 0.0), Vector2(r, 0.0), Vector2(r, 0.02), Vector2(r * 0.8, 0.05), Vector2(r * 0.45, 0.068), Vector2(0.0, 0.074)], sides, WHITE)
			&"indicator_still", &"indicator_still_1", &"indicator_still_2":   # the bezel round it
				_slot = 2
				var sides := _indicator_sides(name)
				var r := _indicator_size(sides)
				var out := _indicator_out(sides)
				_lathe(tool, _indicator_middle(sides), [Vector2(out, 0.0), Vector2(out, 0.018), Vector2(out - 0.025, 0.034), Vector2(r, 0.034), Vector2(r, 0.0)], sides, WHITE)
			&"bulb_moving", &"bulb_moving_1":   # the glass of a bulb on its collar, wide and round above, that glows
				_glowing = 1.0
				_slot = 1
				_lathe(tool, Vector3(0.5, 0.0, 0.5), [Vector2(0.0, 0.24), Vector2(0.125, 0.24), Vector2(0.15, 0.3), Vector2(0.195, 0.39), Vector2(0.21, 0.47), Vector2(0.195, 0.56), Vector2(0.145, 0.63), Vector2(0.075, 0.67), Vector2(0.0, 0.68)], 8, WHITE)
			&"bulb_still_1":      # a cage: bars up from the foot's rim, round the glass and over its top
				_slot = 2
				# Each bar one piece from the foot's ring to the cap on top, bent smoothly (mitred), clear
				# of the glass all the way; the hoop round the middle is just wider than the bars, so
				# where they cross no faces lie on each other.
				var path: Array[Vector2] = [Vector2(0.235, 0.1), Vector2(0.25, 0.2), Vector2(0.255, 0.33), Vector2(0.25, 0.47), Vector2(0.225, 0.6), Vector2(0.175, 0.695), Vector2(0.1, 0.758), Vector2(0.03, 0.78)]
				for i in 6:
					var way := Vector3.FORWARD.rotated(Vector3.UP, TAU * (i + 0.5) / 6.0)
					var points: Array[Vector3] = []
					for point in path:
						points.append(Vector3(0.5, 0.0, 0.5) + way * point.x + Vector3.UP * point.y)
					_sweep(tool, points, way.cross(Vector3.UP), 0.026, WHITE)
				_lathe(tool, Vector3(0.5, 0.44, 0.5), [Vector2(0.27, 0.0), Vector2(0.27, 0.032), Vector2(0.23, 0.032), Vector2(0.23, 0.0)], 12, WHITE)   # a hoop round its middle
				_lathe(tool, Vector3(0.5, 0.08, 0.5), [Vector2(0.255, 0.0), Vector2(0.255, 0.035), Vector2(0.2, 0.035), Vector2(0.2, 0.0)], 12, WHITE)   # one on the foot
				_lathe(tool, Vector3(0.5, 0.762, 0.5), [Vector2(0.0, 0.0), Vector2(0.05, 0.0), Vector2(0.05, 0.022), Vector2(0.035, 0.034), Vector2(0.0, 0.036)], 6, WHITE)   # and a low cap where the bars meet
			&"slider_still_1", &"slider_still_2", &"slider_still_3":   # the tracks, dark and just over the top
				var count := int(String(name).right(1))
				for i in count:
					var x := slider_x(i, count)
					_box(tool, Vector3(x - SLIDER_TRACK * 0.5, SLIDER_TOP, 0.5 - SLIDER_TRAVEL - 0.07), Vector3(x + SLIDER_TRACK * 0.5, SLIDER_TOP + 0.004, 0.5 + SLIDER_TRAVEL + 0.07), TRACK_COLOR)
		_glowing = 0.0
		_slot = 0
		var mesh := tool.commit()   # with the normals of its faces: never generate_normals() (smooth)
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


## How many sides an indicator's lens has: round (8), square or a triangle.
static func _indicator_sides(name: StringName) -> int:
	return 4 if String(name).ends_with("_1") else 3 if String(name).ends_with("_2") else 8


## How far out from the middle its corners are, in cells: the lens of each about as big to see.
static func _indicator_size(sides: int) -> float:
	return 0.13 if sides == 8 else 0.19 if sides == 4 else 0.18


## And its bezel's outer corners: a bezel as wide all round.
static func _indicator_out(sides: int) -> float:
	return _indicator_size(sides) + 0.05 / cos(PI / sides)


## Where the middle of its lens and bezel is, on the part's top: a triangle's corner is twice as far
## from its middle as its back side is, so it goes back a quarter of that to sit in the middle of the
## cell, as far from its front as its back.
static func _indicator_middle(sides: int) -> Vector3:
	return Vector3(0.5, SWITCH_TOP, 0.5 + (_indicator_out(sides) * 0.25 if sides == 3 else 0.0))


## A surface of revolution about the upright through `base`: `profile` (out, up) in cells, from one
## end to the other, turned round in `sides` straight faces, a corner on -z (a triangle points to -z,
## a square has its sides along x and z). A point of the profile on the axis closes it there.
## `shape`: how it is stretched or turned about its base after (a rocker is longer than it is wide).
static func _lathe(tool: SurfaceTool, base: Vector3, profile: Array, sides: int, color: Color, shape := Basis()) -> void:
	var start := PI if sides != 4 else PI * 0.75   # Vector3(sin, 0, cos): -z at PI
	var ring := func(k: int, i: int) -> Vector3:
		var point: Vector2 = profile[k]
		var angle := start + TAU * i / sides
		return base + shape * Vector3(sin(angle) * point.x, point.y, cos(angle) * point.x)
	var middle := base + shape * Vector3(0.0, (float(profile[0].y) + float(profile[-1].y)) * 0.5, 0.0)
	for k in profile.size() - 1:
		for i in sides:
			var a: Vector3 = ring.call(k, i)
			var b: Vector3 = ring.call(k, i + 1)
			var c: Vector3 = ring.call(k + 1, i + 1)
			var d: Vector3 = ring.call(k + 1, i)
			# Out from the axis, or along it where the profile runs across (a flat top or bottom).
			var across := (a + b + c + d) * 0.25
			var out := across - Vector3(middle.x, across.y, middle.z)
			var along := (Vector2(profile[k + 1]) - Vector2(profile[k]))
			var outward := out.normalized() * along.y - (base + shape * Vector3.UP - base).normalized() * along.x
			if float(profile[k].x) > 1e-5:
				_triangle(tool, [a, b, c], outward, color)
			if float(profile[k + 1].x) > 1e-5:
				_triangle(tool, [a, c, d], outward, color)


## A square bar `thick` cells across along `points`, which lie in one plane; `across` is square to
## that plane. Where it bends its corners are mitred (on the line halfway between its two lengths), so
## it is as thick all the way and its pieces neither gap nor cut into each other. Its ends are open:
## they go into something (a cage's foot ring and cap).
static func _sweep(tool: SurfaceTool, points: Array[Vector3], across: Vector3, thick: float, color: Color) -> void:
	across = across.normalized()
	var half := thick * 0.5
	var rings: Array = []   # for each point, the bar's four corners there
	for k in points.size():
		var before: Vector3 = (points[k] - points[k - 1]).normalized() if k > 0 else (points[1] - points[0]).normalized()
		var after: Vector3 = (points[k + 1] - points[k]).normalized() if k < points.size() - 1 else before
		var out_before := before.cross(across).normalized()
		var out_after := after.cross(across).normalized()
		var out := (out_before + out_after).normalized()
		out *= half / maxf(out.dot(out_after), 0.3)   # longer on the mitre, as thick square to the bar
		var side := across * half
		rings.append([points[k] - out - side, points[k] + out - side, points[k] + out + side, points[k] - out + side])
	for k in points.size() - 1:
		var middle: Vector3 = (points[k] + points[k + 1]) * 0.5
		for i in 4:
			var a: Vector3 = rings[k][i]
			var b: Vector3 = rings[k][(i + 1) % 4]
			var c: Vector3 = rings[k + 1][(i + 1) % 4]
			var d: Vector3 = rings[k + 1][i]
			_quad(tool, [a, b, c, d], (a + b + c + d) * 0.25 - middle, color)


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
	tool.set_uv2(Vector2.ZERO)
	for corner: Vector2 in [Vector2(low, low), Vector2(high, high), Vector2(high, low), Vector2(low, low), Vector2(low, high), Vector2(high, high)]:
		tool.set_uv(corner)
		tool.add_vertex(Vector3(corner.x, y, corner.y))


## A flat polygon facing up, `y` cells high, its corners (x, z) in order either way.
static func _flat(tool: SurfaceTool, corners: Array, y: float, color: Color) -> void:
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


## Its front faces `outward`, which is how Godot sees it: clockwise from the front.
static func _quad(tool: SurfaceTool, corners: Array[Vector3], outward: Vector3, color: Color) -> void:
	_triangle(tool, [corners[0], corners[1], corners[2]], outward, color)
	_triangle(tool, [corners[0], corners[2], corners[3]], outward, color)


## A flat face: its normal is its own (all three corners), toward `outward`.
static func _triangle(tool: SurfaceTool, corners: Array[Vector3], outward: Vector3, color: Color) -> void:
	var normal := (corners[1] - corners[0]).cross(corners[2] - corners[0])
	if normal.length_squared() < 1e-14:
		return   # no face at all (a point on the axis)
	if normal.dot(outward) > 0.0:
		corners = [corners[0], corners[2], corners[1]]
	tool.set_normal((normal if normal.dot(outward) > 0.0 else -normal).normalized())
	tool.set_color(color)
	tool.set_uv(Vector2(_glowing, _slot))   # lamp_glass.gdshader: glass that lights up; and its colour
	tool.set_uv2(Vector2.ZERO)               # the editor's body and grid (vehicle_editing.gdshaderinc): none
	for p in corners:
		tool.add_vertex(p)
