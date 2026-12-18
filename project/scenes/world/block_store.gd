class_name BlockStore
extends Node3D
## Owns every placed block: creates/removes the physics bodies (C++ UnpPhysicsWorld) and draws
## them with one MultiMesh per block type, refreshed from C++ in a single call per type per frame.

signal blocks_changed(count: int)

@export var physics_world: UnpPhysicsWorld
@export var view: WorldView

var _types: Array[Dictionary] = []      # per type: { ids: Array (body ids), packed: PackedInt64Array, multimesh }
var _type_of := {}                       # body id -> type index
var _dirty_ids := true


func _ready() -> void:
	process_priority = 110   # after WorldView: the scene's origin may have moved
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * BlockCatalog.SIZE
	for i in BlockCatalog.count():
		var type := BlockCatalog.get_type(i)
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = mesh
		var instance := MultiMeshInstance3D.new()
		instance.name = "Blocks_%s" % type.id
		instance.multimesh = multimesh
		instance.material_override = MaterialLibrary.get_material(type.id)
		if type.id == &"glass":
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
		_types.append({"ids": [], "packed": PackedInt64Array(), "multimesh": multimesh, "instance": instance})


## The collider view (F3): every block a flat box in its material's colour, no shadows.
func set_collider_view(on: bool) -> void:
	for i in _types.size():
		var type := BlockCatalog.get_type(i)
		var instance: MultiMeshInstance3D = _types[i].instance
		if on:
			var flat := ShaderMaterial.new()
			flat.shader = preload("res://assets/shaders/collider.gdshader")
			flat.set_shader_parameter(&"color", type.color)
			instance.material_override = flat
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			instance.material_override = MaterialLibrary.get_material(type.id)
			instance.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if type.id == &"glass"
				else GeometryInstance3D.SHADOW_CASTING_SETTING_ON)


func count() -> int:
	return _type_of.size()


func has_block(body_id: int) -> bool:
	return _type_of.has(body_id)


func type_index_of(body_id: int) -> int:
	return _type_of.get(body_id, -1)


## Returns the new body id, or -1.
func place(type_index: int, position: Vector3, rotation: Quaternion) -> int:
	var type := BlockCatalog.get_type(type_index)
	var id := physics_world.spawn_block(position, BlockCatalog.HALF_EXTENTS, rotation,
		type.density, type.friction, type.restitution)
	if id < 0:
		return -1
	_type_of[id] = type_index
	(_types[type_index].ids as Array).append(id)
	_mark_changed()
	return id


func remove(body_id: int) -> void:
	if not _type_of.has(body_id):
		return
	var type_index: int = _type_of[body_id]
	_type_of.erase(body_id)
	(_types[type_index].ids as Array).erase(body_id)
	physics_world.remove_body(body_id)
	_mark_changed()


func clear() -> void:
	for id: int in _type_of.keys():
		physics_world.remove_body(id)
	_type_of.clear()
	for t in _types:
		(t.ids as Array).clear()
	_mark_changed()


func get_transform_of(body_id: int) -> Transform3D:
	return physics_world.get_body_transform(body_id)


## All block origins (for placement overlap checks).
func positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	for id: int in _type_of:
		out.append(physics_world.get_body_transform(id).origin)
	return out


## Blocks whose centre is within `distance` of a position in the scene.
func ids_near(position: Vector3, distance: float) -> Array[int]:
	var out: Array[int] = []
	for id: int in _type_of:
		if physics_world.get_body_transform(id).origin.distance_squared_to(position) < distance * distance:
			out.append(id)
	return out


## Highest block (for lightning). Returns -1 if none.
func highest_block() -> int:
	var best := -1
	var best_y := -INF
	for id: int in _type_of:
		var y := physics_world.get_altitude(physics_world.get_body_transform(id).origin)
		if y > best_y:
			best_y = y
			best = id
	return best


## Positions and rotations are saved as they are in the world (see UnpPhysicsWorld).
func serialize() -> Array:
	var out: Array = []
	for id: int in _type_of:
		var t := physics_world.get_body_transform(id)
		out.append({
			"type": str(BlockCatalog.get_type(_type_of[id]).id),
			"position": Array(physics_world.to_world(t.origin)),
			"rotation": SaveSystem.quat_to_array(physics_world.to_world_rotation(t.origin, t.basis.get_rotation_quaternion())),
		})
	return out


func deserialize(blocks: Array) -> void:
	clear()
	for entry: Variant in blocks:
		if not entry is Dictionary:
			continue
		var type_index := BlockCatalog.index_of(StringName(str(entry.get("type", ""))))
		if type_index < 0:
			continue
		var position: Variant = entry.get("position")
		if position is Array and position.size() == 3:
			var at := physics_world.from_world(position[0], position[1], position[2])
			place(type_index, at, physics_world.from_world_rotation(at, SaveSystem.array_to_quat(entry.get("rotation"))))


func _mark_changed() -> void:
	_dirty_ids = true
	blocks_changed.emit(count())


func _process(_delta: float) -> void:
	if _dirty_ids:
		for t in _types:
			t.packed = PackedInt64Array(t.ids)
		_dirty_ids = false
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	for t in _types:
		physics_world.sync_multimesh(t.multimesh, t.packed, camera.global_position, view.building_distance())
