class_name PistonLook
extends Node3D
## A piston of a heavy duty hinge (Rod in parts.h, UnpBuild.get_shape_rods()), only drawn: a cylinder
## that pivots on a pin where it is held on what the joint stands on and points at the eye of its rod
## on what the joint turns, and the rod, which points back. Each keeps its length, so the rod slides
## out of the cylinder as the joint opens and back in as it closes, at any angle. It doesn't collide.
## The same in the vehicle editor (EditorStage, as built) and the world (Vehicle, as it is: place()
## with the frames of the two bodies every time they are drawn). Drawn in the part's colour for its
## pistons (Rod.paint, the colour of the pins they pivot on): the cylinder in it, the rod lighter, the
## clevis darker. Each piston is two meshes, its brackets part of them.
##
## Its own frame is that of the vehicle as built (the editor's frame, or the world with top_level),
## and its meshes are placed in it.

const SIDES := 8

var _base_point := Vector3.ZERO    # metres, as built: where the cylinder is held
var _head_point := Vector3.ZERO    # the eye of the rod
var _axis := Vector3.RIGHT         # what the joint turns about, as built (the pins lie along it)
var _cylinder := MeshInstance3D.new()
var _rod := MeshInstance3D.new()


## The pistons of the joint of shape `shape` that begins at `at`, turned by `turn`, in the part's
## colours `paint` (0xRRGGBB each); none for a part with none. `flat`: drawn as the editor draws (unlit).
static func make_all(shape: int, at: Vector3i, turn: int, paint: PackedInt32Array, flat: bool, seen_up_to := 400.0) -> Array[PistonLook]:
	var out: Array[PistonLook] = []
	if shape < 0:
		return out
	var g := VehicleDesign.GRID
	for rod: Dictionary in UnpBuild.get_shape_rods(shape, turn):
		var look := PistonLook.new()
		look._base_point = (Vector3(at) + (rod.base as Vector3)) * g
		look._head_point = (Vector3(at) + (rod.head as Vector3)) * g
		look._axis = (rod.axis as Vector3).normalized()
		var i := int(rod.paint)
		var color := Color.hex((paint[i] << 8) | 0xFF) if i >= 0 and i < paint.size() else Color(0.3, 0.32, 0.35)
		var radius := float(rod.radius) * g
		look._cylinder.mesh = _cylinder_mesh(radius, float(rod.cylinder) * g, color)
		look._rod.mesh = _rod_mesh(radius * 0.5, float(rod.rod) * g, color)
		for node: MeshInstance3D in [look._cylinder, look._rod]:
			node.material_override = ControlLook.material_of(flat)
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			node.visibility_range_end = seen_up_to
			look.add_child(node)
		look.place(Transform3D.IDENTITY, Transform3D.IDENTITY)
		out.append(look)
	return out


## Puts the piston where it is with what the joint stands on at `base` and what it turns at `head`
## (each the frame of its body, from how it was built).
func place(base: Transform3D, head: Transform3D) -> void:
	var from := base * _base_point
	var to := head * _head_point
	var way := to - from
	if way.length() < 1e-5:
		return
	way = way.normalized()
	var turned := _frame(way, base.basis * _axis)
	_cylinder.transform = Transform3D(turned, from)
	_rod.transform = Transform3D(turned, to)


## A frame whose y is `way` and whose x is as near `pin` as it can be (where the pins lie).
static func _frame(way: Vector3, pin: Vector3) -> Basis:
	var x := pin - way * pin.dot(way)
	if x.length() < 1e-4:
		x = way.cross(Vector3.UP if absf(way.y) < 0.9 else Vector3.RIGHT)
	x = x.normalized()
	return Basis(x, way, x.cross(way))


## A cylinder along y from 0 to `length`, in a clevis on its pin (along x) at 0.
static func _cylinder_mesh(radius: float, length: float, color: Color) -> ArrayMesh:
	var made := _Made.new()
	made.tube(radius, 0.0, length, SIDES, color)
	made.tube(radius * 1.125, length - radius * 0.5, length, SIDES, color)   # the gland the rod comes out of
	var dark := color.darkened(0.35)
	for side: float in [-1.0, 1.0]:   # the clevis: a round cheek either side of the pin
		made.tube_x(radius * 0.75, side * radius * 0.75, side * radius, SIDES, dark)
	return made.mesh()


## Its rod along y from 0 to -`length`, with a round eye on its pin (along x) at 0.
static func _rod_mesh(radius: float, length: float, color: Color) -> ArrayMesh:
	var made := _Made.new()
	made.tube(radius, -length + radius * 1.5, -radius * 1.5, SIDES, color.lightened(0.45))
	made.tube_x(radius * 1.5, -radius, radius, SIDES, color.darkened(0.35))   # the eye, round so the head's edge passes it
	return made.mesh()


## Triangles in one mesh, with normals and colours.
class _Made:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func _add(p: Vector3, n: Vector3, color: Color) -> void:
		points.append(p)
		normals.append(n)
		colors.append(color)

	## A triangle whose front is the side its normal points to.
	func _triangle(a: Vector3, b: Vector3, c: Vector3, n: Vector3, color: Color) -> void:
		if (b - a).cross(c - a).dot(n) > 0.0:   # Godot draws clockwise as the front
			var t := b
			b = c
			c = t
		_add(a, n, color)
		_add(b, n, color)
		_add(c, n, color)

	## A closed tube of `sides` flat sides along y from `y0` to `y1`.
	func tube(radius: float, y0: float, y1: float, sides: int, color: Color) -> void:
		for i in sides:
			var a := TAU * (float(i) + 0.5) / sides
			var b := TAU * (float(i) + 1.5) / sides
			var pa := Vector3(cos(a), 0.0, sin(a)) * radius
			var pb := Vector3(cos(b), 0.0, sin(b)) * radius
			var n := Vector3(cos((a + b) * 0.5), 0.0, sin((a + b) * 0.5))
			var low := Vector3(0.0, y0, 0.0)
			var high := Vector3(0.0, y1, 0.0)
			_triangle(pa + low, pb + low, pb + high, n, color)
			_triangle(pa + low, pb + high, pa + high, n, color)
			_triangle(high, pa + high, pb + high, Vector3.UP, color)
			_triangle(low, pb + low, pa + low, Vector3.DOWN, color)

	## A closed tube of `sides` flat sides along x from `x0` to `x1`.
	func tube_x(radius: float, x0: float, x1: float, sides: int, color: Color) -> void:
		var turn := Basis(Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1))   # y to x, turned
		var start := points.size()
		tube(radius, x0, x1, sides, color)
		for i in range(start, points.size()):
			points[i] = turn * points[i]
			normals[i] = turn * normals[i]

	## A box about `middle`, `half` of it each way.
	func box(middle: Vector3, half: Vector3, color: Color) -> void:
		for axis in 3:
			for side: float in [-1.0, 1.0]:
				var n := Vector3.ZERO
				n[axis] = side
				var u := Vector3.ZERO
				u[(axis + 1) % 3] = half[(axis + 1) % 3]
				var v := Vector3.ZERO
				v[(axis + 2) % 3] = half[(axis + 2) % 3]
				var c := middle + n * half[axis]
				_triangle(c - u - v, c + u - v, c + u + v, n, color)
				_triangle(c - u - v, c + u + v, c - u + v, n, color)

	func mesh() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		var out := ArrayMesh.new()
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return out
