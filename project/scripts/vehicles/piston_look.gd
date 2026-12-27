class_name PistonLook
extends Node3D
## A piston of a heavy duty joint (Rod in parts.h, UnpBuild.get_shape_rods()), only drawn, in one of
## two kinds:
##   a pivoting piston (heavy duty hinges): a cylinder that pivots in a clevis where it is held on
##     what the joint stands on and points at the eye of its rod on what the joint turns, and the
##     rod, which points back. Each keeps its length, so the rod slides out of the cylinder as the
##     joint opens and back in as it closes, at any angle.
##   a rack and pinion (heavy duty servos): a cylinder at each end of a line on what the joint
##     stands on, and between them a toothed bar that moves along it as far as the head has turned
##     (Rod.rack cells per radian), from where it stands as built (Rod.phase: a servo built turned).
## Neither collides. The same in the vehicle editor (EditorStage, as built) and the world (Vehicle,
## as it is: place() with the frames of the two bodies every time they are drawn). Each piston is
## two or three meshes, its brackets part of them.
##
## Its own frame is that of the vehicle as built (the editor's frame, or the world with top_level),
## and its meshes are placed in it.

const CYLINDER_COLOR := Color(0.3, 0.32, 0.35)
const ROD_COLOR := Color(0.8, 0.82, 0.85)
const BRACKET_COLOR := Color(0.22, 0.23, 0.25)
const SIDES := 8
const TEETH := 7                   # on each side of a rack's bar

var _base_point := Vector3.ZERO    # metres, as built: where the cylinder is held (a rack: one end of its line)
var _head_point := Vector3.ZERO    # the eye of the rod (a rack: the other end)
var _axis := Vector3.UP            # what the joint turns about, as built
var _rack := 0.0                   # metres the bar moves per radian, 0 for a pivoting piston
var _phase := 0.0                  # radians: where the bar stands as built
var _cylinder := MeshInstance3D.new()
var _other := MeshInstance3D.new() # a rack's second cylinder
var _rod := MeshInstance3D.new()


## The pistons of the joint of shape `shape` that begins at `at`, turned by `turn`; none for a part
## with none. `flat`: drawn as the editor draws (unlit).
static func make_all(shape: int, at: Vector3i, turn: int, flat: bool, seen_up_to := 400.0) -> Array[PistonLook]:
	var out: Array[PistonLook] = []
	if shape < 0:
		return out
	var g := VehicleDesign.GRID
	for rod: Dictionary in UnpBuild.get_shape_rods(shape, turn):
		var look := PistonLook.new()
		look._base_point = (Vector3(at) + (rod.base as Vector3)) * g
		look._head_point = (Vector3(at) + (rod.head as Vector3)) * g
		look._axis = (rod.axis as Vector3).normalized()
		look._rack = float(rod.rack) * g
		look._phase = float(rod.phase)
		var radius := float(rod.radius) * g
		var nodes: Array[MeshInstance3D] = [look._cylinder, look._rod]
		if look._rack != 0.0:
			look._cylinder.mesh = _rack_cylinder(radius, float(rod.cylinder) * g)
			look._other.mesh = look._cylinder.mesh
			look._rod.mesh = _rack_bar(radius * 0.5, float(rod.rod) * g)
			nodes.append(look._other)
		else:
			look._cylinder.mesh = _cylinder_mesh(radius, float(rod.cylinder) * g)
			look._rod.mesh = _rod_mesh(radius * 0.5, float(rod.rod) * g)
		for node in nodes:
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
	if _rack != 0.0:
		_place_rack(base, head)
		return
	var from := base * _base_point
	var to := head * _head_point
	var way := to - from
	if way.length() < 1e-5:
		return
	way = way.normalized()
	var turned := _frame(way, base.basis * _axis)
	_cylinder.transform = Transform3D(turned, from)
	_rod.transform = Transform3D(turned, to)


func _place_rack(base: Transform3D, head: Transform3D) -> void:
	var way := (_head_point - _base_point).normalized()
	var along := _frame(way, _axis)
	_cylinder.transform = base * Transform3D(along, _base_point)
	_other.transform = base * Transform3D(_frame(-way, _axis), _head_point)
	# How far the head has turned on the base about the joint's axis, the right-hand way.
	var turned := base.basis.inverse() * head.basis
	var across := _axis.cross(Vector3.UP if absf(_axis.y) < 0.9 else Vector3.RIGHT).normalized()
	var now := turned * across
	var angle := atan2(_axis.dot(across.cross(now)), across.dot(now))
	var middle := (_base_point + _head_point) * 0.5 + way * (_rack * (angle + _phase))
	_rod.transform = base * Transform3D(along, middle)


## A frame whose y is `way` and whose x is as near `pin` as it can be (where brackets' pins lie).
static func _frame(way: Vector3, pin: Vector3) -> Basis:
	var x := pin - way * pin.dot(way)
	if x.length() < 1e-4:
		x = way.cross(Vector3.UP if absf(way.y) < 0.9 else Vector3.RIGHT)
	x = x.normalized()
	return Basis(x, way, x.cross(way))


## A pivoting piston's cylinder along y from 0 to `length`, in a clevis at 0.
static func _cylinder_mesh(radius: float, length: float) -> ArrayMesh:
	var made := _Made.new()
	made.tube(radius, 0.0, length, SIDES, CYLINDER_COLOR)
	made.tube(radius * 1.12, length - radius * 0.5, length, SIDES, CYLINDER_COLOR)   # the gland the rod comes out of
	# The clevis: two cheeks either side of the pin, which lies along x.
	for side: float in [-1.0, 1.0]:
		made.box(Vector3(side * radius * 0.85, 0.0, 0.0), Vector3(radius * 0.18, radius * 0.75, radius * 0.6), BRACKET_COLOR)
	made.box(Vector3.ZERO, Vector3(radius * 1.1, radius * 0.22, radius * 0.22), ROD_COLOR)   # the pin
	return made.mesh()


## Its rod along y from 0 to -`length`, with an eye at 0.
static func _rod_mesh(radius: float, length: float) -> ArrayMesh:
	var made := _Made.new()
	made.tube(radius, -length, 0.0, SIDES, ROD_COLOR)
	made.box(Vector3.ZERO, Vector3(radius * 1.3, radius * 1.6, radius * 1.6), BRACKET_COLOR)   # the eye
	made.box(Vector3.ZERO, Vector3(radius * 1.9, radius * 0.45, radius * 0.45), ROD_COLOR)    # its pin
	return made.mesh()


## A rack's cylinder along y from 0 to `length`, with a flange at its outer end.
static func _rack_cylinder(radius: float, length: float) -> ArrayMesh:
	var made := _Made.new()
	made.tube(radius, 0.0, length, SIDES, CYLINDER_COLOR)
	made.box(Vector3(0.0, radius * 0.25, 0.0), Vector3(radius * 1.2, radius * 0.25, radius * 1.2), BRACKET_COLOR)
	made.tube(radius * 1.1, length - radius * 0.4, length, SIDES, CYLINDER_COLOR)
	return made.mesh()


## A rack's bar, square, `length` long along y about 0, with teeth on its sides across x.
static func _rack_bar(half: float, length: float) -> ArrayMesh:
	var made := _Made.new()
	made.box(Vector3.ZERO, Vector3(half, length * 0.5, half), ROD_COLOR)
	var gap := length * 0.5 / TEETH
	for i in TEETH:
		var y := -length * 0.25 + (float(i) + 0.5) * gap
		for side: float in [-1.0, 1.0]:
			made.box(Vector3(0.0, y, side * half * 1.2), Vector3(half * 0.8, gap * 0.25, half * 0.25), CYLINDER_COLOR)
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
