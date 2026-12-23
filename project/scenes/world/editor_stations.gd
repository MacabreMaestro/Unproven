class_name EditorStations
extends Node3D
## The vehicle editors of this world, where vehicles are built (for now a green cube each). A new world
## starts with one in front of the character; they are saved with the world and stand where they are.
##
## Multiplayer: the host sends where they are. What someone builds at one is their own business: the
## editor runs only on their computer (VehicleEditor).

const SIZE := 1.0                  # metres
const COLOR := Color(0.2, 0.72, 0.34)
const SEEN_UP_TO := 2000.0         # metres
const SOLID_FROM := 5.0            # metres from where something moving is or is about to be
const SOLID_UNTIL := 8.0
const AHEAD := 0.5                 # seconds
const CHECK_TICKS := 6

signal opened(index: int)

@export var physics_world: UnpPhysicsWorld
@export var reach: Reach

var _stations: Array[Dictionary] = []   # {place: [x, altitude, z] of its middle, body (-1: nothing is near), node}
var _collider_view := false
var _tick := 0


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
	_add([place[0], _corner_heights(best)[0] + SIZE * 0.5 - 0.02, place[2]])


## Lowest and highest altitude of the ground under one.
func _corner_heights(at: Vector3) -> Vector2:
	var out := Vector2(INF, -INF)
	for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2.ZERO]:
		var height := physics_world.get_ground_height(physics_world.move_over_ground(at, Vector3(corner.x, 0.0, corner.y) * SIZE * 0.5))
		out = Vector2(minf(out.x, height), maxf(out.y, height))
	return out


func _add(place: Array) -> void:
	var node := MeshInstance3D.new()
	node.mesh = BoxMesh.new()
	(node.mesh as BoxMesh).size = Vector3.ONE * SIZE
	node.material_override = MaterialLibrary.get_material(&"editor_station")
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
				"Vehicles are built in the marked area in front of it.\nLook at one there and press %s to bring it back." % InputActions.text(&"return_vehicle"))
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
func position_of(index: int) -> Vector3:
	var place: Array = _stations[index].place
	return physics_world.from_world(place[0], place[1], place[2])


## Where things are built at one, in the scene: the middle of the area's near edge, -z away from it
## (VehicleDesign). Level with the bottom of the vehicle editor.
func area_of(index: int) -> Transform3D:
	var at := position_of(index)
	var turn := Basis(physics_world.get_upright(at))
	return Transform3D(turn, at - turn.y * SIZE * 0.5 - turn.z * (SIZE * 0.5 + VehicleDesign.FRONT))


## The one whose building area `at` is in, up to `margin` metres outside it; the nearest if the areas
## of several overlap there. -1 for none.
func area_holding(at: Vector3, margin := 2.0) -> int:
	var side := VehicleDesign.AREA * VehicleDesign.GRID
	var best := -1
	var best_away := INF
	for i in _stations.size():
		var local := area_of(i).affine_inverse() * at
		if absf(local.x) > side * 0.5 + margin or local.z > margin or local.z < -side - margin or local.y < -margin or local.y > side + margin:
			continue
		var away := position_of(i).distance_squared_to(at)
		if away < best_away:
			best = i
			best_away = away
	return best


## Where one stands in front of it, between it and its area: {feet, look} (the way to the area).
func front_of(index: int) -> Dictionary:
	var area := area_of(index)
	return {"feet": area * Vector3(0.0, 0.5, VehicleDesign.FRONT * 0.5), "look": -area.basis.z}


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


func serialize() -> Array:
	return _stations.map(func(station: Dictionary) -> Array: return station.place)


func deserialize(places: Variant) -> void:
	clear()
	if not places is Array:
		return
	for place: Variant in places.slice(0, 1000):
		if place is Array and place.size() == 3 and place.all(func(v: Variant) -> bool: return (v is float or v is int) and is_finite(v)):
			_add(place)


## F3: flat colours, and only those that are solid.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	var material := MaterialLibrary.get_material(&"editor_station")
	if on:
		material = ShaderMaterial.new()
		(material as ShaderMaterial).shader = preload("res://assets/shaders/collider.gdshader")
		(material as ShaderMaterial).set_shader_parameter(&"color", COLOR)
	for station in _stations:
		(station.node as MeshInstance3D).material_override = material


func _process(_delta: float) -> void:
	_put_in_place()


func _put_in_place() -> void:
	var camera := get_viewport().get_camera_3d()
	for i in _stations.size():
		var node: MeshInstance3D = _stations[i].node
		var at := position_of(i)
		node.visible = camera != null and camera.global_position.distance_to(at) < SEEN_UP_TO and (not _collider_view or _stations[i].body >= 0)
		if node.visible:
			node.global_transform = Transform3D(physics_world.get_upright(at), at)
