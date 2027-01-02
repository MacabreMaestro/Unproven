class_name EditorStations
extends Node3D
## The vehicle editors of this world, where vehicles are built. Each is a green console on a dark
## plinth, its screen (-z) turned to the one using it and the building area behind it (+z), so that
## what is built stands in front of them beyond the console; with a mast and a yellow beacon to be found
## from afar; solid as a cube of SIZE (the mast is only to be seen). A new world starts with one in
## front of the character; they are saved with the world and stand where they are. The building area of each
## has its own size (size_of()), up to VehicleDesign.AREA each way: the area grows from its near edge.
##
## Multiplayer: the host sends where they are. What someone builds at one is their own business: the
## editor runs only on their computer (VehicleEditor).

const SIZE := 1.0                  # metres
const COLOR := Color(0.2, 0.72, 0.34)
const SEEN_UP_TO := 2000.0         # metres
const RETURN_FROM := 50.0          # metres round the building area from where a vehicle goes back (R)
const SOLID_FROM := 5.0            # metres from where something moving is or is about to be
const SOLID_UNTIL := 8.0
const AHEAD := 0.5                 # seconds
const CHECK_TICKS := 6
const PLINTH := Color(0.22, 0.24, 0.27)
const SCREEN := Color(0.16, 0.62, 0.82)
const BEACON := Color(1.0, 0.78, 0.2)

signal opened(index: int)
signal resized(index: int)            # by set_size() here

@export var physics_world: UnpPhysicsWorld
@export var reach: Reach

var _stations: Array[Dictionary] = []   # {place: [x, altitude, z, turn] of its middle and maybe the size of its area in cells (+ [x, y, z]), body (-1: nothing is near), node}
var _collider_view := false
var _tick := 0
var _model: ArrayMesh
var _box: BoxMesh


func _ready() -> void:
	process_priority = 106   # after WorldView: the scene's origin may have moved


## Puts one on the ground near a place in the scene, a few steps `ahead`, where it stands best.
func add_before(feet: Vector3, ahead: Vector3) -> void:
	var best := feet + ahead
	var best_worth := -INF
	for i in 12:
		var turn := (i + 1) / 2 * 0.35 * (1.0 if i % 2 == 0 else -1.0)
		var at := physics_world.put_on_ground(physics_world.move_over_ground(feet, ahead.rotated(Vector3.UP, turn)), 0.0)
		var corners := _corner_heights(at)
		var slope: float = corners[1] - corners[0]
		var sunk := physics_world.get_water_level(at) - physics_world.get_altitude(at)
		var worth := -slope - i * 0.03 - (10.0 if sunk > 0.1 else 0.0)
		if worth > best_worth:
			best_worth = worth
			best = at
	var place := physics_world.to_world(best)
	# Its screen (and the building area in front of it) faces the one who put it there.
	var local := Basis(physics_world.get_upright(best)).inverse() * (best - feet)
	_add([place[0], _corner_heights(best)[0] + SIZE * 0.5 - 0.02, place[2], atan2(local.x, local.z)])


## Lowest and highest altitude of the ground under one.
func _corner_heights(at: Vector3) -> Vector2:
	var out := Vector2(INF, -INF)
	for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2.ZERO]:
		var height := physics_world.get_ground_height(physics_world.move_over_ground(at, Vector3(corner.x, 0.0, corner.y) * SIZE * 0.5))
		out = Vector2(minf(out.x, height), maxf(out.y, height))
	return out


func _add(place: Array) -> void:
	if _model == null:
		_model = make_model()
		_box = BoxMesh.new()
		_box.size = Vector3.ONE * SIZE
	var node := MeshInstance3D.new()
	node.mesh = _box if _collider_view else _model
	node.material_override = _material()
	add_child(node)
	_stations.append({"place": place, "body": -1, "node": node})
	_make_solid()
	_put_in_place()


## They are solid only while something is near that could touch them.
func _physics_process(_delta: float) -> void:
	_tick += 1
	if _tick % CHECK_TICKS == 0:
		_make_solid()


func _make_solid() -> void:
	for i in _stations.size():
		var station := _stations[i]
		var at := position_of(i)
		var away := physics_world.get_distance_to_paths(at, AHEAD) - SIZE
		if station.body < 0 and away < SOLID_FROM:
			station.body = physics_world.add_static_box(at, Vector3.ONE * SIZE * 0.5)
			reach.add(station.body, func() -> void: opened.emit(i), "Open the vehicle editor",
				"%s: return a vehicle within 50 m to the editor" % InputActions.text(&"return_vehicle"))
		elif station.body >= 0 and away > SOLID_UNTIL:
			_let_go(station)


func _let_go(station: Dictionary) -> void:
	if station.body >= 0:
		reach.forget(station.body)
		physics_world.remove_body(station.body)
		station.body = -1


## How many are solid now.
func solid_count() -> int:
	return _stations.filter(func(station: Dictionary) -> bool: return station.body >= 0).size()


func count() -> int:
	return _stations.size()


## Middle of one, in the scene.
## Which way one stands: upright, turned about its up by the angle it was put down with (the screen
## looks along its -z).
func _turn_of(index: int) -> Basis:
	var place: Array = _stations[index].place
	var turn := float(place[3]) if place.size() > 3 else 0.0
	return Basis(physics_world.get_upright(position_of(index))) * Basis(Vector3.UP, turn)


func position_of(index: int) -> Vector3:
	var place: Array = _stations[index].place
	return physics_world.from_world(place[0], place[1], place[2])


## Where things are built at one, in the scene: the middle of the area's near edge, -z away from it
## (VehicleDesign), on the side of it away from its screen. Level with the bottom of the vehicle editor.
func area_of(index: int) -> Transform3D:
	var at := position_of(index)
	var turn := _turn_of(index)
	var back := turn * Basis(Vector3.UP, PI)   # facing away from the screen
	return Transform3D(back, at - turn.y * SIZE * 0.5 + turn.z * (SIZE * 0.5 + VehicleDesign.FRONT))


## How large the building area of one is, in cells.
func size_of(index: int) -> Vector3i:
	var place: Array = _stations[index].place
	return fitting(Vector3i(int(place[4]), int(place[5]), int(place[6]))) if place.size() == 7 else Vector3i.ONE * VehicleDesign.AREA


static func fitting(cells: Vector3i) -> Vector3i:
	return cells.clamp(Vector3i.ONE * VehicleDesign.LEAST_AREA, Vector3i.ONE * VehicleDesign.AREA)


func set_size(index: int, cells: Vector3i) -> void:
	cells = fitting(cells)
	if cells == size_of(index):
		return
	var place: Array = (_stations[index].place as Array).slice(0, 4)
	if place.size() < 4:
		place.append(0.0)
	_stations[index].place = place + [cells.x, cells.y, cells.z]
	resized.emit(index)


## The sizes of all, from the host (sizes()).
func take_sizes(said: PackedInt32Array) -> void:
	for i in mini(_stations.size(), said.size() / 3):
		set_size(i, Vector3i(said[i * 3], said[i * 3 + 1], said[i * 3 + 2]))


func sizes() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in _stations.size():
		var cells := size_of(i)
		out.append_array([cells.x, cells.y, cells.z])
	return out


## The one whose building area `at` is in, or up to `margin` metres outside it on any side (RETURN_FROM: from
## where a vehicle can be brought back); of several the one it is nearest to the area of, then the nearest
## editor. -1 for none.
func area_holding(at: Vector3, margin := RETURN_FROM) -> int:
	var best := -1
	var best_away := Vector2(INF, INF)
	for i in _stations.size():
		var local := area_of(i).affine_inverse() * at
		var cells := size_of(i)
		var low := Vector3(-(cells.x / 2), 0, -cells.z) * VehicleDesign.GRID
		var outside := local - local.clamp(low, low + Vector3(cells) * VehicleDesign.GRID)
		if maxf(absf(outside.x), maxf(absf(outside.y), absf(outside.z))) > margin:
			continue
		var away := Vector2(outside.length(), position_of(i).distance_to(at))
		if away.x < best_away.x - 0.01 or (away.x < best_away.x + 0.01 and away.y < best_away.y):
			best = i
			best_away = away
	return best


## Where one stands to use it: half a metre in front of its screen, looking at it and the area
## beyond. {feet, look}.
func front_of(index: int) -> Dictionary:
	return stand_at(area_of(index))


## The same for the area of one, given as area_of gives it.
static func stand_at(area: Transform3D) -> Dictionary:
	return {"feet": area * Vector3(0.0, 0.5, VehicleDesign.FRONT + SIZE + 0.5), "look": -area.basis.z}


func clear() -> void:
	for station in _stations:
		_let_go(station)
		(station.node as Node).queue_free()
	_stations.clear()


## Where they are: [x, altitude, z] each.
func get_places() -> Array[PackedFloat64Array]:
	var out: Array[PackedFloat64Array] = []
	for station in _stations:
		out.append(PackedFloat64Array(station.place))
	return out


## The ground each stands on: x, z, half its sides, yaw (Structures.set_clearings()).
func get_areas() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	for station in _stations:
		var place: Array = station.place
		out.append_array([place[0], place[2], SIZE * 0.5 + 0.3, SIZE * 0.5 + 0.3, place[3] if place.size() > 3 else 0.0])
	return out


func serialize() -> Array:
	return _stations.map(func(station: Dictionary) -> Array: return station.place)


func deserialize(places: Variant) -> void:
	clear()
	if not places is Array:
		return
	for place: Variant in places.slice(0, 1000):
		# [x, altitude, z, turn, size]: older ones have no turn and face north, or no size (the largest).
		if place is Array and place.size() in [3, 4, 7] and place.all(func(v: Variant) -> bool: return (v is float or v is int) and is_finite(v)):
			_add(place)


## F3: flat colours, and only those that are solid.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	var material := _material()
	for station in _stations:
		(station.node as MeshInstance3D).material_override = material
		(station.node as MeshInstance3D).mesh = _box if on else _model


func _material() -> Material:
	if not _collider_view:
		return MaterialLibrary.get_material(&"editor_station")
	var material := ShaderMaterial.new()   # F3: what is solid
	material.shader = preload("res://assets/shaders/collider.gdshader")
	material.set_shader_parameter(&"color", COLOR)
	return material


## The look of one: flat faces in a few colours (in the corners of the mesh), its middle at 0.
static func make_model() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := SIZE * 0.5
	_add_box(tool, Vector3(-h, -h, -h), Vector3(h, -h + 0.15, h), PLINTH)
	# The console seen from the side (z, y), the screen on its slope toward the area.
	var side := PackedVector2Array([Vector2(-0.44, -0.35), Vector2(0.4, -0.35), Vector2(0.4, h), Vector2(0.08, h), Vector2(-0.44, 0.12)])
	_add_prism(tool, side, -0.42, 0.42, COLOR)
	var low := Vector2(-0.44, 0.12)
	var high := Vector2(0.08, h)
	var along := (high - low).normalized()
	var out := Vector2(-along.y, along.x) * -1.0   # away from the console
	var a := low + along * 0.06 + out * 0.012
	var b := high - along * 0.06 + out * 0.012
	_add_prism(tool, PackedVector2Array([a, b, b - out * 0.02, a - out * 0.02]), -0.34, 0.34, SCREEN)
	# The mast at the back, and its beacon.
	_add_box(tool, Vector3(0.3, h, 0.26), Vector3(0.36, 1.45, 0.32), PLINTH)
	_add_box(tool, Vector3(0.21, 1.42, 0.17), Vector3(0.45, 1.66, 0.41), BEACON)
	return tool.commit()


static func _add_box(tool: SurfaceTool, low: Vector3, high: Vector3, color: Color) -> void:
	_add_prism(tool, PackedVector2Array([Vector2(low.z, low.y), Vector2(high.z, low.y), Vector2(high.z, high.y), Vector2(low.z, high.y)]), low.x, high.x, color)


## A convex outline in (z, y), from x = `left` to `right`.
static func _add_prism(tool: SurfaceTool, outline: PackedVector2Array, left: float, right: float, color: Color) -> void:
	var at := func(p: Vector2, x: float) -> Vector3: return Vector3(x, p.y, p.x)
	var count := outline.size()
	for i in range(1, count - 1):   # the two ends
		_add_face(tool, [at.call(outline[0], right), at.call(outline[i], right), at.call(outline[i + 1], right)], Vector3.RIGHT, color)
		_add_face(tool, [at.call(outline[0], left), at.call(outline[i], left), at.call(outline[i + 1], left)], Vector3.LEFT, color)
	var middle := Vector2.ZERO
	for p in outline:
		middle += p / count
	for i in count:   # around
		var p: Vector2 = outline[i]
		var q: Vector2 = outline[(i + 1) % count]
		var edge := q - p
		var normal := Vector2(edge.y, -edge.x).normalized()
		if normal.dot((p + q) * 0.5 - middle) < 0.0:
			normal = -normal
		var n := Vector3(0.0, normal.y, normal.x)
		_add_face(tool, [at.call(p, left), at.call(q, left), at.call(q, right)], n, color)
		_add_face(tool, [at.call(p, left), at.call(q, right), at.call(p, right)], n, color)


## One triangle, turned so that its front is toward `normal` (Godot: clockwise seen from the front).
static func _add_face(tool: SurfaceTool, corners: Array, normal: Vector3, color: Color) -> void:
	var a: Vector3 = corners[0]
	var b: Vector3 = corners[1]
	var c: Vector3 = corners[2]
	if (b - a).cross(c - a).dot(normal) > 0.0:
		var swap := b
		b = c
		c = swap
	tool.set_color(color)
	tool.set_normal(normal)
	for corner: Vector3 in [a, b, c]:
		tool.add_vertex(corner)


func _process(_delta: float) -> void:
	_put_in_place()


func _put_in_place() -> void:
	var camera := get_viewport().get_camera_3d()
	for i in _stations.size():
		var node: MeshInstance3D = _stations[i].node
		var at := position_of(i)
		node.visible = camera != null and camera.global_position.distance_to(at) < SEEN_UP_TO and (not _collider_view or _stations[i].body >= 0)
		if node.visible:
			node.global_transform = Transform3D(_turn_of(i), at)
