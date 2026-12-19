class_name MapDetails
extends RefCounted
## Works out the rivers, lakes and volcanoes a map will have, for showing them on it (MapView).
## They follow from the real ground, so that takes a moment: it happens on a worker, on a copy of
## the map, and the last result is kept for every page that shows the same map.

static var _key := []                 # map and revision of the last result
static var _mesh: ArrayMesh
static var _count := 0
static var _running: MapDetails

var _of := []
var _copy: UnpWorldMap
var _arrays := []
var _most := 0
var _task := -1


## The mesh for map_details.gdshader (null: none on this map). Only valid if is_ready().
static func mesh() -> ArrayMesh:
	return _mesh


static func is_ready(map: UnpWorldMap) -> bool:
	return _key == _key_of(map)


## The last result belongs to this map, though it may have been painted on since.
static func is_for(map: UnpWorldMap) -> bool:
	return not _key.is_empty() and _key[0] == map.get_instance_id()


## Rivers or lakes, whichever are more.
static func count() -> int:
	return _count


## Starts working on it unless it is known or something is still running. Call it now and then
## until is_ready(); true when a new result has just come in (perhaps for an older state).
static func update(map: UnpWorldMap) -> bool:
	if _running:
		if not WorkerThreadPool.is_task_completed(_running._task):
			return false
		finish()
		return true
	if not is_ready(map):
		_running = MapDetails.new()
		_running._of = _key_of(map)
		_running._copy = map.copy()
		_running._task = WorkerThreadPool.add_task(_running._work, false, "Find rivers and lakes")
	return false


static func finish() -> void:
	if _running == null:
		return
	WorkerThreadPool.wait_for_task_completion(_running._task)
	_key = _running._of
	_count = _running._most
	_mesh = null
	if not _running._arrays.is_empty():
		_mesh = ArrayMesh.new()
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _running._arrays, [], {},
			(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT))
	_running = null


## When the game closes.
static func clear() -> void:
	finish()
	_mesh = null
	_key = []


static func _key_of(map: UnpWorldMap) -> Array:
	return [map.get_instance_id(), map.get_revision()]


func _work() -> void:
	var surface := UnpWorldSurface.new()
	surface.create_in_background(_copy)
	_arrays = surface.make_map_details()
	_most = surface.count_map_details()
