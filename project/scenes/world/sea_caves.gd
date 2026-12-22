class_name SeaCaves
extends Node3D
## The roofs of the caves in reefs on the sea floor (src/core/worldgen/sea_floor.h). The reef and
## the passage through it are part of the ground, which has one height at every place; the rock
## over the passage is a body of its own: drawn while the camera is near and near the water, solid
## while something moves there.
##
## Multiplayer: follows from the map and the seed; nothing is sent.

const SEEN := 450.0            # metres
const SOLID := 8.0             # beyond the reef's edge, from where something moving is or is about to be
const AHEAD := 0.5             # seconds
const HIGHEST := 60.0          # metres over the sea: from higher up the sea hides them

@export var physics_world: UnpPhysicsWorld
@export var player: Player

var _surface: UnpWorldSurface
var _roofs := {}               # Vector2i -> {node, data, bodies}
var _looked_at := PackedFloat64Array()
var _collider_view := false    # F3: only the roofs that are solid right now


func setup(surface: UnpWorldSurface) -> void:
	_surface = surface


func _physics_process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if _surface == null or camera == null:
		return
	var place := physics_world.to_world(camera.global_position)
	if place[1] > HIGHEST:
		if not _roofs.is_empty():
			_clear()
		return
	if _looked_at.is_empty() or Vector2(place[0] - _looked_at[0], place[2] - _looked_at[2]).length() > 40.0:
		_looked_at = place
		_look_around(place)
	for key: Vector2i in _roofs:
		var roof: Dictionary = _roofs[key]
		var at := physics_world.from_world(roof.data.x, 0.0, roof.data.z)
		(roof.node as Node3D).global_transform = Transform3D(physics_world.get_upright(at), at)
		var near := physics_world.get_distance_to_paths(at + physics_world.get_upright(at) * Vector3(0.0, roof.data.base, 0.0), AHEAD) < float(roof.data.radius) + SOLID
		if near and roof.bodies.is_empty():
			_make_solid(roof, at)
		elif not near and not roof.bodies.is_empty():
			_let_go(roof)
		(roof.node as Node3D).visible = not _collider_view or not roof.bodies.is_empty()


## F3: only the roofs that are solid right now, in a flat colour.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	var material: Material = MaterialLibrary.get_material(&"reef")
	if on:
		var flat := ShaderMaterial.new()
		flat.shader = preload("res://assets/shaders/collider.gdshader")
		flat.set_shader_parameter(&"color", Color(0.6, 0.55, 0.45))
		material = flat
	for key: Vector2i in _roofs:
		(_roofs[key].node as MeshInstance3D).material_override = material


func _look_around(place: PackedFloat64Array) -> void:
	var wanted := {}
	for data: Dictionary in _surface.get_cave_roofs(place[0], place[2], SEEN):
		var key := Vector2i(roundi(data.x), roundi(data.z))
		wanted[key] = true
		if _roofs.has(key) or (data.triangles as PackedVector3Array).is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = data.triangles
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = MaterialLibrary.get_material(&"reef")
		if _collider_view:
			set_collider_view.call_deferred(true)   # the flat colour for this one too
		add_child(node)
		_roofs[key] = {node = node, data = data, bodies = []}
	for key: Vector2i in _roofs.keys():
		if not wanted.has(key):
			_let_go(_roofs[key])
			(_roofs[key].node as Node).queue_free()
			_roofs.erase(key)


func _make_solid(roof: Dictionary, at: Vector3) -> void:
	var upright := physics_world.get_upright(at)
	var points: PackedVector3Array = roof.data.hulls
	for i in range(0, points.size(), 8):
		var middle := Vector3.ZERO
		for k in 8:
			middle += points[i + k] / 8.0
		var hull := PackedVector3Array()
		for k in 8:
			hull.append(upright * (points[i + k] - middle))
		(roof.bodies as Array).append(physics_world.add_static_hull(at + upright * middle, hull))


func _let_go(roof: Dictionary) -> void:
	for body: int in roof.bodies:
		physics_world.remove_body(body)
	roof.bodies = []


func _clear() -> void:
	for key: Vector2i in _roofs:
		_let_go(_roofs[key])
		(_roofs[key].node as Node).queue_free()
	_roofs.clear()
	_looked_at = PackedFloat64Array()
