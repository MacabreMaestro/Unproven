class_name InlandWaters
extends Node3D
## Draws rivers and lakes (src/core/worldgen/waters.h; the physics knows them by itself). Their
## meshes are made in squares on worker threads: fine ones close by, ever larger and coarser ones
## further out, which leave out what is too narrow to be seen. Most squares of a world hold no
## water and cost nothing.
##
## Multiplayer: everything follows from the world's map and seed, and the date. Nothing is sent.

## Side of a square, metres between the rows of a river, half the width a river must have to be in
## it, how far away such squares are used, and the pieces rivers are divided into for their waves to
## move (metres; 0: not at all. The shader lets the waves go flat before the finest squares end).
const LEVELS: Array[Array] = [
	[512.0, 8.0, 0.0, 420.0, 1.6],
	[2048.0, 8.0, 0.0, 3500.0, 0.0],
	[8192.0, 40.0, 2.5, 14000.0, 0.0],
	[32768.0, 160.0, 7.0, 50000.0, 0.0],   # every river (the narrowest are 15 m across)
	[131072.0, 600.0, 14.0, 180000.0, 0.0],
]
## What lakes mirror of the land that isn't on the screen (_look_around): how high it stands above
## the water in this many directions, and its colour; looked up at these distances (metres).
const DIRECTIONS := 64
const LOOKS: Array[float] = [25.0, 60.0, 130.0, 260.0, 520.0, 1050.0, 2100.0, 4200.0, 8500.0]
const TREE_HEIGHT := 14.0
const SPLIT := 4                 # squares of one level across one of the next
const MOST_JOBS := 4
const KEPT := 400                # squares remembered
## Arctic rivers run in these parts of the year (0 = the first day of spring there).
const SUMMER_FROM := 0.14
const SUMMER_TO := 0.56

@export var physics_world: UnpPhysicsWorld
@export var view: WorldView
@export var weather: Weather

var year := 0.0                  # SunPath.year_fraction, set by the world

var _surface: UnpWorldSurface
var _map: UnpWorldMap
var _squares := {}               # Vector3i (level, x, z) -> {node (null: no water), used}; missing: not made yet
var _jobs := {}                  # Vector3i -> task id
var _results := {}               # Vector3i -> Dictionary, written by the tasks
var _lock := Mutex.new()
var _round := 0
var _wanted: Array = []          # [distance, key] of squares to make
var _material: ShaderMaterial
var _turned_material: ShaderMaterial
var _runs := true
var _around := Image.create_empty(DIRECTIONS, 1, false, Image.FORMAT_RGBAF)   # colour, rise (tangent)
var _around_texture: ImageTexture
var _around_next := 0
var _around_from := Vector2.INF
var _around_level := 0.0       # of the water, when it was last begun anew
var _around_left := 0          # directions still to be looked in
var _shown := {}                # where from and how the squares on show were chosen; empty: choose anew


func _ready() -> void:
	process_priority = 104   # after WorldView: the scene's origin may have moved


func setup(surface: UnpWorldSurface, map: UnpWorldMap) -> void:
	_surface = surface
	_map = map
	_material = MaterialLibrary.get_material(&"inland_water") as ShaderMaterial
	_turned_material = MaterialLibrary.get_material(&"inland_water_turned") as ShaderMaterial


func _exit_tree() -> void:
	for key: Vector3i in _jobs:
		WorkerThreadPool.wait_for_task_completion(_jobs[key])
	_jobs.clear()


## How many squares of water are still to be made.
func get_missing() -> int:
	return _wanted.size() + _jobs.size()


## False while the water close by is still being made.
func is_loaded() -> bool:
	if _surface == null or DisplayServer.get_name() == "headless":
		return true
	return _round > 1 and not _wanted.any(func(w: Array) -> bool: return w[0] < 3000.0)


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if _surface == null or camera == null:
		return
	var place := physics_world.to_world(camera.global_position)
	_set_season(place)
	if DisplayServer.get_name() == "headless":   # nothing is drawn there
		return
	var started := PerfStats.begin()
	_take_results()
	_round += 1
	# Standing still or nearly so, all of it is as it was.
	var from := Vector3(place[0], view.altitude_above_ground, place[2])
	var how := [view.zoom, view.view_distance(), physics_world.get_origin_x(), physics_world.get_origin_z()]
	if _shown.is_empty() or not _wanted.is_empty() or _shown.how != how or from.distance_to(_shown.from) > maxf(2.0, from.y * 0.01):
		_shown = {"from": from, "how": how}
		_choose(place)
		_start_jobs()
		_forget()
	_look_around(place, camera.global_position)
	var wind := weather.wind_at(camera.global_position).length()
	for material: ShaderMaterial in [_material, _turned_material]:
		material.set_shader_parameter(&"chop", smoothstep(2.5, 9.0, wind))
		material.set_shader_parameter(&"clouds", clampf(maxf(weather.look.cloud, weather.look.gloom()), 0.0, 1.0))
		material.set_shader_parameter(&"cloud_color", weather.lighting.cloud_color)
		material.set_shader_parameter(&"far_from", view.object_distance() * 2.0)
		material.set_shader_parameter(&"far_to", view.object_distance() * 5.0)
	PerfStats.end(&"Rivers and lakes", started)


## Keeps a ring of the land around the camera for lakes to mirror (inland_water.gdshader): two
## directions a frame, all of them at once when the camera has gone far, none while it stays.
func _look_around(place: PackedFloat64Array, at: Vector3) -> void:
	if view.altitude_above_ground > 400.0 or get_child_count() == 0:
		return
	var here := Vector2(place[0], place[2])
	var gone := _around_from.distance_to(here)
	var all := gone > 400.0
	var level := physics_world.get_water_level(at)
	if level < 0.5:
		level = place[1] - view.altitude_above_ground
	if gone > 15.0 or absf(level - _around_level) > 1.0:
		_around_from = here
		_around_level = level
		_around_left = DIRECTIONS
	if _around_left <= 0:
		return
	var looks := DIRECTIONS if all else 2
	_around_left -= looks
	for k in looks:
		_around_next = (_around_next + 1) % DIRECTIONS
		var way := Vector2.from_angle((_around_next + 0.5) / DIRECTIONS * TAU - PI)
		var most := 0.0
		var color := Color(0.06, 0.1, 0.05)
		for far in LOOKS:
			var there := here + way * far
			var on := _surface.get_height(there.x, there.y) if _on_map(there) else 0.0
			var woods := _surface.get_forest_cover(there.x, there.y) if on > level and _on_map(there) and far < 3000.0 else 0.0
			var rise := (on + TREE_HEIGHT * smoothstep(0.1, 0.5, woods) - level - far * far / (2.0 * WorldView.PLANET_RADIUS)) / far
			if rise > most:
				most = rise
				var kind := _surface.get_materials(there.x, there.y)
				color = Color(0.09, 0.12, 0.04).lerp(Color(0.5, 0.3, 0.12), kind.g).lerp(Color(0.6, 0.66, 0.74), kind.b)
				color = color.lerp(Color(0.14, 0.13, 0.12), kind.r * (1.0 - kind.b)).lerp(Color(0.025, 0.055, 0.025), smoothstep(0.05, 0.5, woods))
				if on > 1100.0:
					color = color.lerp(Color(0.6, 0.66, 0.74), 0.6)
		_around.set_pixel(_around_next, 0, Color(color.r, color.g, color.b, most))
	if _around_texture == null:
		_around_texture = ImageTexture.create_from_image(_around)
		for material: ShaderMaterial in [_material, _turned_material]:
			material.set_shader_parameter(&"around", _around_texture)
	else:
		_around_texture.update(_around)


func _on_map(at: Vector2) -> bool:
	return maxf(absf(at.x), absf(at.y)) < _map.get_side_m() * 0.5


func _choose(place: PackedFloat64Array) -> void:
	_wanted.clear()
	for key: Vector3i in _squares:
		if _squares[key].node:
			(_squares[key].node as Node3D).visible = false
	if view.altitude < WorldView.TILES_UP_TO:
		var top := LEVELS.size() - 1
		var side: float = LEVELS[top][0]
		var reach := minf(LEVELS[top][3], view.view_distance())
		for z in range(floori((place[2] - reach) / side), floori((place[2] + reach) / side) + 1):
			for x in range(floori((place[0] - reach) / side), floori((place[0] + reach) / side) + 1):
				_show(Vector3i(top, x, z), place, reach)


func _set_season(place: PackedFloat64Array) -> void:
	var north := _map.direction_at(Vector2(place[0], place[2]) / 1000.0).y
	var now := fposmod(year + (0.5 if north < 0.0 else 0.0), 1.0)
	var runs := now > SUMMER_FROM and now < SUMMER_TO
	if runs != _runs or _round == 0:
		_runs = runs
		physics_world.set_arctic_rivers(runs)
		for material: ShaderMaterial in [_material, _turned_material]:
			material.set_shader_parameter(&"arctic_runs", runs)


## Shows the water of a square: its own mesh, or those of the smaller squares in it where it is near. False if
## something is still missing; then coarser water stands in for it.
func _show(key: Vector3i, place: PackedFloat64Array, reach: float) -> bool:
	var side: float = LEVELS[key.x][0]
	var away := Vector3(maxf(absf((key.y + 0.5) * side - place[0]) - side * 0.5, 0.0), maxf(view.altitude_above_ground - 200.0, 0.0),
		maxf(absf((key.z + 0.5) * side - place[2]) - side * 0.5, 0.0)).length()
	if away > reach:
		return true
	if key.x > 0 and away < float(LEVELS[key.x - 1][3]) * minf(view.zoom, 4.0):
		var complete := true
		for i in SPLIT * SPLIT:
			var child := Vector3i(key.x - 1, key.y * SPLIT + i % SPLIT, key.z * SPLIT + i / SPLIT)
			complete = _show(child, place, reach) and complete
		if complete or not _squares.has(key):
			return complete
		_hide_below(key)
	if not _squares.has(key):
		_wanted.append([away / side, key] if key.x > 0 else [0.0, key])
		return false
	var square: Dictionary = _squares[key]
	square.used = _round
	if square.node:
		var node := square.node as MeshInstance3D
		node.visible = true
		var corner: Vector2 = square.corner
		node.position = Vector3(corner.x - physics_world.get_origin_x(), 0.0, corner.y - physics_world.get_origin_z())
	return true


func _hide_below(key: Vector3i) -> void:
	for i in SPLIT * SPLIT:
		var child := Vector3i(key.x - 1, key.y * SPLIT + i % SPLIT, key.z * SPLIT + i / SPLIT)
		if _squares.has(child) and _squares[child].node:
			(_squares[child].node as Node3D).visible = false
		if child.x > 0:
			_hide_below(child)


func _start_jobs() -> void:
	if _wanted.is_empty() or _jobs.size() >= MOST_JOBS:
		return
	_wanted.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for w: Array in _wanted:
		var key: Vector3i = w[1]
		if _jobs.size() >= MOST_JOBS:
			return
		if not _jobs.has(key):
			_jobs[key] = WorkerThreadPool.add_task(_make.bind(key), false, "Water")


## On a worker thread. Past the edge of the map it is the same water as on it, perhaps turned.
func _make(key: Vector3i) -> void:
	var level: Array = LEVELS[key.x]
	var side: float = level[0]
	var map_side := _map.get_side_m()
	var x: float = (key.y + 0.5) * side
	var z: float = (key.z + 0.5) * side
	var i := floorf(x / map_side + 0.5)
	var j := floorf(z / map_side + 0.5)
	var turned := absf(fmod(i + j, 2.0)) > 0.5
	x -= i * map_side
	z -= j * map_side
	if turned:
		x = -x
		z = -z
	var made := _surface.make_water(x - side * 0.5, z - side * 0.5, side, level[1], level[2], level[4])
	made.turned = turned
	_lock.lock()
	_results[key] = made
	_lock.unlock()


func _take_results() -> void:
	_lock.lock()
	var results := _results
	if view.is_loaded():   # one a frame
		results = {}
		for key: Vector3i in _results:
			results[key] = _results[key]
			_results.erase(key)
			break
	else:
		_results = {}
	_lock.unlock()
	for key: Vector3i in results:
		WorkerThreadPool.wait_for_task_completion(_jobs[key])
		_jobs.erase(key)
		var made: Dictionary = results[key]
		var square := {"node": null, "used": _round}
		if made.has("arrays"):
			var side: float = LEVELS[key.x][0]
			var turned: bool = made.turned
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, made.arrays, [], {}, made.format)
			var node := MeshInstance3D.new()
			node.mesh = mesh
			node.material_override = _turned_material if turned else _material
			# Where the shader puts it: turned, and bent down with the planet's curve.
			node.custom_aabb = AABB(Vector3(-side if turned else 0.0, float(made.low) - 6000.0, -side if turned else 0.0),
				Vector3(side, float(made.high) - float(made.low) + 6100.0, side))
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			node.visible = false
			add_child(node)
			square.node = node
			square.corner = Vector2(key.y + (1 if turned else 0), key.z + (1 if turned else 0)) * side
		_squares[key] = square
		_shown = {}


func _forget() -> void:
	if _squares.size() <= KEPT:
		return
	for key: Vector3i in _squares.keys():
		if _round - int(_squares[key].used) > 600:
			if _squares[key].node:
				(_squares[key].node as Node).queue_free()
			_squares.erase(key)


func set_collider_view(on: bool) -> void:
	visible = not on
