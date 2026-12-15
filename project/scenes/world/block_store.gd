class_name BlockStore
extends Node3D
## Owns every placed block: creates/removes the physics bodies (C++ UnpPhysicsWorld) and draws
## them with one MultiMesh per block type, refreshed from C++ in a single call per type per frame.

signal blocks_changed(count: int)

## Blocks that fall below this height (off the map) are removed.
const KILL_HEIGHT := -40.0

@export var physics_world: UnpPhysicsWorld

var _types: Array[Dictionary] = []      # per type: { ids: Array (body ids), packed: PackedInt64Array, multimesh }
var _type_of := {}                       # body id -> type index
var _dirty_ids := true


func _ready() -> void:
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
		_types.append({"ids": [], "packed": PackedInt64Array(), "multimesh": multimesh})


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


## Highest block (for lightning). Returns -1 if none.
func highest_block() -> int:
	var best := -1
	var best_y := -INF
	for id: int in _type_of:
		var y := physics_world.get_body_transform(id).origin.y
		if y > best_y:
			best_y = y
			best = id
	return best


func serialize() -> Array:
	var out: Array = []
	for id: int in _type_of:
		var t := physics_world.get_body_transform(id)
		out.append({
			"type": str(BlockCatalog.get_type(_type_of[id]).id),
			"position": SaveSystem.vec3_to_array(t.origin),
			"rotation": SaveSystem.quat_to_array(t.basis.get_rotation_quaternion()),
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
		place(type_index, SaveSystem.array_to_vec3(entry.get("position")), SaveSystem.array_to_quat(entry.get("rotation")))


func _mark_changed() -> void:
	_dirty_ids = true
	blocks_changed.emit(count())


func _process(_delta: float) -> void:
	if _dirty_ids:
		for t in _types:
			t.packed = PackedInt64Array(t.ids)
		_dirty_ids = false
	for t in _types:
		physics_world.sync_multimesh(t.multimesh, t.packed)


func _physics_process(_delta: float) -> void:
	# Cull blocks that fell off the world (cheap: a handful per second at most).
	if Engine.get_physics_frames() % 30 != 0:
		return
	var fallen: Array[int] = []
	for id: int in _type_of:
		if physics_world.get_body_transform(id).origin.y < KILL_HEIGHT:
			fallen.append(id)
	for id in fallen:
		remove(id)
