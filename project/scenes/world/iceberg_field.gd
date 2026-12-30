class_name IcebergField
extends Node3D
## Icebergs in polar seas. Where no arctic land is near, broad fields of them; off arctic coasts
## (which have ice shelves instead, see WorldSurface::ice_shelf) only a few strays. Winter fills
## the polar seas with them; through spring they melt away, until in high summer only a few are
## left nearest the poles. They keep to deep water, most of each one under it.
##
## Cheap by design: icebergs are only worked out in cells near the camera, a few cells a frame;
## they are drawn through one MultiMesh for each of a few shapes; and only those near the player
## get a collider (a fixed hull: they never move, whatever hits them).
##
## Multiplayer: everything follows from the world's seed, the place and the date. Nothing about
## icebergs is stored or sent.

const CELL := 1500.0              # metres
const REACH := 16                 # cells out from the camera's cell: drawn up to ~24 km
const CELLS_PER_FRAME := 24
const HIGHEST := 12000.0          # m: from higher up none are drawn
const REGION := 24000.0           # how far around to look for arctic land
const COLLIDE_FROM := 30.0        # metres from where something moving is or is about to be: a collider
const COLLIDE_UNTIL := 60.0
const AHEAD := 1.0                # seconds
const MOST_AHEAD := 3000.0        # metres of those looked through
const DEEPER_THAN := -60.0        # sea floor, metres
const SHAPES := 6                 # 0, 4, 5 tabular; 1 dome; 2 pinnacle; 3 wedge (_berg_mesh)
const HIDDEN_PER_SHOWN := 4.0     # depth under the water for each metre above it

@export var physics_world: UnpPhysicsWorld
@export var player: Player

var year := 0.0                   # SunPath.year_fraction, set by the world

var _surface: UnpWorldSurface
var _map: UnpWorldMap
var _seed := 0
var _cells := {}                  # Vector2i -> Array of [x, z, radius, height, shape, yaw, keep, pole]
var _regions := {}                # Vector2i -> bool: arctic land near
var _todo: Array[Vector2i] = []
var _centre := Vector2i(1 << 30, 0)
var _meshes: Array[MultiMeshInstance3D] = []
var _corners: Array[PackedVector3Array] = []   # of each shape
var _dirty := true
var _season := -1.0               # the winter share the shown set was picked for
var _holder: Node3D
var _colliders := {}              # "x,z" -> body id
var _collider_sizes := {}         # the same keys -> _size_now() they were made for
var _collider_view := false       # F3: only the ones that are solid right now
var _solid_shown := {}            # the same keys -> [MeshInstance3D, berg], for F3
var _solid_holder: Node3D
static var _solid_material: ShaderMaterial
var _shown := 0


func setup(surface: UnpWorldSurface, map: UnpWorldMap) -> void:
	_surface = surface
	_map = map
	_seed = map.get_seed()
	_holder = Node3D.new()
	add_child(_holder)
	_solid_holder = Node3D.new()
	_solid_holder.visible = false
	add_child(_solid_holder)
	var material := ShaderMaterial.new()
	material.shader = preload("res://assets/shaders/iceberg.gdshader")
	for shape in SHAPES:
		var holder := MultiMeshInstance3D.new()
		holder.multimesh = MultiMesh.new()
		holder.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		holder.multimesh.mesh = _berg_mesh(shape)
		holder.material_override = material
		_holder.add_child(holder)
		_meshes.append(holder)
		var corners := {}   # each once: the hull around them is what is solid
		for p: Vector3 in holder.multimesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			if p.y > 0.5 or p.y < -HIDDEN_PER_SHOWN + 0.1 or absf(p.y) < 0.1:   # top, waterline, foot: enough for a hull
				corners[p] = true
		_corners.append(PackedVector3Array(corners.keys()))


func _process(_delta: float) -> void:
	if _surface == null:
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var place := physics_world.to_world(camera.global_position)
	_holder.visible = place[1] < HIGHEST and not _collider_view
	if place[1] >= HIGHEST:
		return
	var cell := Vector2i(floori(place[0] / CELL), floori(place[2] / CELL))
	if cell != _centre:
		_move_to(cell)
	for i in mini(CELLS_PER_FRAME, _todo.size()):
		var c: Vector2i = _todo.pop_back()
		if not _cells.has(c):
			_cells[c] = _make_cell(c)
			_dirty = true
	# The season moves slowly: look again now and then, not every frame.
	var winter := _winter(1.0)
	if absf(winter - _season) > 0.01:
		_season = winter
		_dirty = true
	if _dirty and (_todo.is_empty() or Engine.get_process_frames() % 15 == 0):
		_dirty = false
		_show()
	_collide()
	if _collider_view:
		for key: String in _solid_shown:
			var berg: Array = _solid_shown[key][1]
			var at := physics_world.from_world(berg[0], 0.0, berg[1])
			(_solid_shown[key][0] as Node3D).global_transform = Transform3D(physics_world.get_upright(at) * _turn_and_size(berg, _collider_sizes[key]), at)


## F3: only the icebergs that are solid right now, in a flat colour.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	if _solid_holder:
		_solid_holder.visible = on
	if _holder:
		_holder.visible = not on


## The scene's origin moved (WorldView.origin_shifted): they go along at once, and are placed exactly
## with the next change.
func shift(move: Transform3D) -> void:
	if _holder:
		_holder.transform = move * _holder.transform
		_dirty = true


## How much of the year it is winter in the hemisphere `north` says (1 north, -1 south): 1 in
## midwinter, 0 in midsummer.
func _winter(north: float) -> float:
	return 0.5 - 0.5 * sin(year * TAU) * signf(north)


func _move_to(cell: Vector2i) -> void:
	_centre = cell
	var keep := {}
	_todo.clear()
	for dz in range(-REACH, REACH + 1):
		for dx in range(-REACH, REACH + 1):
			if dx * dx + dz * dz > REACH * REACH:
				continue
			var c := cell + Vector2i(dx, dz)
			if _cells.has(c):
				keep[c] = _cells[c]
			else:
				_todo.append(c)
	_cells = keep
	# Nearest first (they are taken from the back).
	_todo.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - cell).length_squared() > (b - cell).length_squared())
	_dirty = true


func _arctic_land_near(x: float, z: float) -> bool:
	var region := Vector2i(floori(x / REGION), floori(z / REGION))
	if _regions.has(region):
		return _regions[region]
	var found := false
	for j in 5:
		for i in 5:
			var px := (region.x + i * 0.5 - 0.5) * REGION
			var pz := (region.y + j * 0.5 - 0.5) * REGION
			if _surface.get_height(px, pz) > 0.0 and _surface.get_materials(px, pz).b > 0.6:
				found = true
	_regions[region] = found
	return found


func _make_cell(c: Vector2i) -> Array:
	var cx := (c.x + 0.5) * CELL
	var cz := (c.y + 0.5) * CELL
	var out := []
	if _surface.get_materials(cx, cz).b < 0.6 or _surface.get_height(cx, cz) > DEEPER_THAN:
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([_seed, c.x, c.y, 77])
	var field := not _arctic_land_near(cx, cz)
	var count: int = rng.randi_range(0, 3) if field else (1 if rng.randf() < 0.12 else 0)
	var up := _map.direction_at(Vector2(cx, cz) / 1000.0)
	var pole := smoothstep(0.75, 0.97, absf(up.y))
	for i in count:
		var x := (c.x + rng.randf()) * CELL
		var z := (c.y + rng.randf()) * CELL
		var bed := _surface.get_height(x, z)
		if bed > DEEPER_THAN:
			continue
		var radius := rng.randf_range(35.0, 170.0)
		# Mostly low, now and then a tall one; above the water at most a quarter of how deep it
		# is, so none of it sits on the floor.
		var height := minf(lerpf(0.07, 0.42, pow(rng.randf(), 1.6)) * radius, (-bed - 6.0) / HIDDEN_PER_SHOWN)
		out.append([x, z, radius, height, rng.randi() % SHAPES, rng.randf() * TAU, rng.randf(), pole, signf(up.y)])
	return out


## How much of a berg is there at this time of year, 0..1: all of them in midwinter; by midsummer
## only some of those nearest the pole. Each melts away, and freezes again, over a few weeks.
func _size_now(berg: Array) -> float:
	var there := lerpf(0.06 * berg[7], 1.0, smoothstep(0.1, 0.9, _winter(berg[8])))
	return smoothstep(0.0, 1.0, (there - berg[6]) / 0.12)


## Where one of the bergs within `reach` metres of a place is, any of them; Vector2.INF if none is.
func any_near(x: float, z: float, reach: float) -> Vector2:
	var near: Array[Vector2] = []
	for c: Vector2i in _cells:
		for berg: Array in _cells[c]:
			var at := Vector2(berg[0], berg[1])
			if at.distance_to(Vector2(x, z)) < reach and _size_now(berg) > 0.12:
				near.append(at)
	return near.pick_random() if not near.is_empty() else Vector2.INF


static func _turn_and_size(berg: Array, size: float) -> Basis:
	return Basis(Vector3.UP, berg[5]).scaled_local(Vector3(berg[2], berg[3], berg[2]) * size)


func _show() -> void:
	var lists: Array[Array] = []
	for shape in SHAPES:
		lists.append([])
	_shown = 0
	_holder.transform = Transform3D.IDENTITY
	for c: Vector2i in _cells:
		for berg: Array in _cells[c]:
			var size := _size_now(berg)
			if size < 0.12:   # less than that is a floe, not a berg
				continue
			var at := physics_world.from_world(berg[0], 0.0, berg[1])
			var basis := physics_world.get_upright(at) * _turn_and_size(berg, size)
			lists[berg[4]].append(Transform3D(basis, at))
			_shown += 1
	for shape in SHAPES:
		var mm := _meshes[shape].multimesh
		var list: Array = lists[shape]
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])


func _collide() -> void:
	if player == null or Engine.get_process_frames() % 10 != 0:
		return
	var place := physics_world.to_world(player.feet_position())
	var near := {}
	for c: Vector2i in _cells:
		if absf((c.x + 0.5) * CELL - place[0]) > MOST_AHEAD or absf((c.y + 0.5) * CELL - place[2]) > MOST_AHEAD:
			continue
		for berg: Array in _cells[c]:
			var key := "%d,%d" % [roundi(berg[0]), roundi(berg[1])]
			var d := physics_world.get_distance_to_paths(physics_world.from_world(berg[0], 0.0, berg[1]), AHEAD) - float(berg[2]) * 1.2
			var size := _size_now(berg)
			if size < 0.12 or d > (COLLIDE_UNTIL if _colliders.has(key) else COLLIDE_FROM):
				continue
			near[key] = true
			if _colliders.has(key) and absf(size - _collider_sizes[key]) > 0.05:   # melted on
				_let_go(key)
			if not _colliders.has(key):
				_collider_sizes[key] = size
				_colliders[key] = physics_world.add_static_hull(physics_world.from_world(berg[0], 0.0, berg[1]),
					Transform3D(_turn_and_size(berg, size), Vector3.ZERO) * _corners[berg[4]])
				var solid := MeshInstance3D.new()
				solid.mesh = _meshes[berg[4]].multimesh.mesh
				solid.material_override = _solid()
				_solid_holder.add_child(solid)
				_solid_shown[key] = [solid, berg]
	for key: String in _colliders.keys():
		if not near.has(key):
			_let_go(key)


func _let_go(key: String) -> void:
	physics_world.remove_body(_colliders[key])
	_colliders.erase(key)
	_collider_sizes.erase(key)
	if _solid_shown.has(key):
		(_solid_shown[key][0] as Node).queue_free()
		_solid_shown.erase(key)


static func _solid() -> ShaderMaterial:
	if _solid_material == null:
		_solid_material = ShaderMaterial.new()
		_solid_material.shader = preload("res://assets/shaders/collider.gdshader")
		_solid_material.set_shader_parameter(&"color", Color(0.55, 0.8, 0.95))
	return _solid_material


func shown_count() -> int:
	return _shown


## A unit iceberg: 1 across (radius), 1 above the water, HIDDEN_PER_SHOWN below. Rough and
## faceted. 0, 4, 5: tabular, sheer, with a top that is flat on the whole but has low rises and
## dips; 1: dome; 2: a pinnacle; 3: a tilted wedge, its top uneven too.
static func _berg_mesh(shape: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242 + shape
	var sides := 11
	# Rings from the top down: [height, radius]
	var rings: Array = []
	match shape:
		0, 4, 5: rings = [[1.0, 0.22], [1.0, 0.5], [1.0, 0.75], [1.0, 0.9], [0.95, 1.0], [0.0, 1.02], [-1.2, 0.95], [-3.0, 0.75], [-HIDDEN_PER_SHOWN, 0.4]]
		1: rings = [[1.0, 0.25], [0.8, 0.65], [0.4, 0.92], [0.0, 1.0], [-1.5, 0.95], [-3.2, 0.6], [-HIDDEN_PER_SHOWN, 0.25]]
		2: rings = [[1.0, 0.08], [0.6, 0.35], [0.25, 0.8], [0.0, 1.0], [-1.6, 0.9], [-3.3, 0.55], [-HIDDEN_PER_SHOWN, 0.2]]
		_: rings = [[1.0, 0.3], [1.0, 0.6], [1.0, 0.85], [0.9, 0.95], [0.0, 1.0], [-1.4, 0.92], [-3.1, 0.65], [-HIDDEN_PER_SHOWN, 0.3]]
	var wobble: Array[float] = []
	for i in sides:
		wobble.append(rng.randf_range(0.72, 1.12))
	var points: Array = []
	for r in rings.size():
		var row: Array[Vector3] = []
		for i in sides:
			var a := TAU * (i + rng.randf_range(-0.2, 0.2)) / sides
			var radius: float = rings[r][1] * wobble[i] * rng.randf_range(0.9, 1.08)
			var y: float = rings[r][0]
			if y >= 1.0 and rings[r][1] < 0.8:
				y += rng.randf_range(-0.12, 0.08)   # rises and dips across the top
			if shape == 3:
				y += 0.35 * cos(a) * smoothstep(0.0, 1.0, y)   # the top leans
			elif r > 0 and y > 0.0:
				y += rng.randf_range(-0.06, 0.06)
			row.append(Vector3(cos(a) * radius, y, sin(a) * radius))
		points.append(row)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var snow := Color(0.93, 0.96, 0.99)
	var ice := Color(0.62, 0.8, 0.9)
	var deep := Color(0.25, 0.55, 0.68)
	var colour := func(p: Vector3) -> Color:
		return deep.lerp(ice, smoothstep(-2.0, 0.0, p.y)) if p.y < 0.3 else ice.lerp(snow, smoothstep(0.3, 0.9, p.y))
	var tri := func(a: Vector3, b: Vector3, c: Vector3) -> void:
		for p: Vector3 in [a, c, b]:   # Godot's front faces wind clockwise
			tool.set_color(colour.call(p))
			tool.add_vertex(p)
	var top_centre := Vector3(0.0, (points[0] as Array).reduce(func(s: float, p: Vector3) -> float: return s + p.y, 0.0) / sides + 0.02, 0.0)
	var bottom_centre := Vector3(0.0, -HIDDEN_PER_SHOWN - 0.3, 0.0)
	for i in sides:
		var j := (i + 1) % sides
		tri.call(top_centre, points[0][j], points[0][i])
		for r in rings.size() - 1:
			var a: Vector3 = points[r][i]
			var b: Vector3 = points[r][j]
			var c: Vector3 = points[r + 1][i]
			var d: Vector3 = points[r + 1][j]
			tri.call(a, b, c)
			tri.call(b, d, c)
		tri.call(bottom_centre, points[rings.size() - 1][i], points[rings.size() - 1][j])
	tool.generate_normals()   # flat: every face its own, which looks like broken ice
	return tool.commit()
