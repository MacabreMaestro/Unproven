class_name PistonLook
extends Node3D
## A piston of a heavy duty joint (Rod in parts.h, UnpBuild.get_shape_rods()), only drawn: a
## cylinder that pivots where it is held on what the joint stands on and points at the eye of its
## rod on what the joint turns, and the rod, which points back. Each keeps its length, so the rod
## slides out of the cylinder as the joint opens and back in as it closes, at any angle. Neither
## collides. The same in the vehicle editor (EditorStage, as built) and the world (Vehicle, as it
## is: place() with the frames of the two bodies every time they are drawn).
##
## Its own frame is that of the vehicle as built (the editor's frame, or the world with top_level),
## and its two meshes are placed in it.

const CYLINDER_COLOR := Color(0.3, 0.32, 0.35)
const ROD_COLOR := Color(0.8, 0.82, 0.85)
const SIDES := 8

var _base_point := Vector3.ZERO    # metres, as built: where the cylinder is held
var _head_point := Vector3.ZERO    # and the eye of the rod
var _cylinder := MeshInstance3D.new()
var _rod := MeshInstance3D.new()


## The pistons of the joint of shape `shape` that begins at `at`, turned by `turn`; none for a part
## with none. `flat`: drawn as the editor draws (unlit).
static func make_all(shape: int, at: Vector3i, turn: int, flat: bool, seen_up_to := 400.0) -> Array[PistonLook]:
	var out: Array[PistonLook] = []
	if shape < 0:
		return out
	for rod: Dictionary in UnpBuild.get_shape_rods(shape, turn):
		var look := PistonLook.new()
		look._base_point = (Vector3(at) + (rod.base as Vector3)) * VehicleDesign.GRID
		look._head_point = (Vector3(at) + (rod.head as Vector3)) * VehicleDesign.GRID
		var radius := float(rod.radius) * VehicleDesign.GRID
		look._cylinder.mesh = _tube(radius, float(rod.cylinder) * VehicleDesign.GRID, CYLINDER_COLOR)
		look._rod.mesh = _tube(radius * 0.5, -float(rod.rod) * VehicleDesign.GRID, ROD_COLOR)
		for node: MeshInstance3D in [look._cylinder, look._rod]:
			node.material_override = ControlLook.material_of(flat)
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			node.visibility_range_end = seen_up_to
			look.add_child(node)
		look.place(Transform3D.IDENTITY, Transform3D.IDENTITY)
		out.append(look)
	return out


## Puts the cylinder and rod where they are with what the joint stands on at `base` and what it
## turns at `head` (each the frame of its body, from how it was built).
func place(base: Transform3D, head: Transform3D) -> void:
	var from := base * _base_point
	var to := head * _head_point
	var way := to - from
	if way.length() < 1e-5:
		return
	way = way.normalized()
	var side := way.cross(Vector3.UP if absf(way.y) < 0.9 else Vector3.RIGHT).normalized()
	var turned := Basis(side, way, side.cross(way))
	_cylinder.transform = Transform3D(turned, from)
	_rod.transform = Transform3D(turned, to)


## A closed tube of `SIDES` flat sides along y, from 0 to `length` (below 0 for a negative one).
static func _tube(radius: float, length: float, color: Color) -> ArrayMesh:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var add := func(p: Vector3, n: Vector3) -> void:
		points.append(p)
		normals.append(n)
		colors.append(color)
	var down := length < 0.0
	for i in SIDES:
		var a := TAU * (float(i) + 0.5) / SIDES
		var b := TAU * (float(i) + 1.5) / SIDES
		var pa := Vector3(cos(a), 0.0, sin(a)) * radius
		var pb := Vector3(cos(b), 0.0, sin(b)) * radius
		var n := Vector3(cos((a + b) * 0.5), 0.0, sin((a + b) * 0.5))
		var top := Vector3(0.0, length, 0.0)
		# Wound so that the outside faces outward whichever way it goes.
		var quad := [pa, pb, pb + top, pa, pb + top, pa + top] if down else [pa, pa + top, pb + top, pa, pb + top, pb]
		for p: Vector3 in quad:
			add.call(p, n)
		var cap := Vector3.UP if not down else Vector3.DOWN
		var ends := [top, pb + top, pa + top] if not down else [top, pa + top, pb + top]
		for p: Vector3 in ends:
			add.call(p, cap)
		var starts := [Vector3.ZERO, pa, pb] if not down else [Vector3.ZERO, pb, pa]
		for p: Vector3 in starts:
			add.call(p, -cap)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
