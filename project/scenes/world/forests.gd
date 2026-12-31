class_name Forests
extends Node3D
## Trees and bushes. Where they stand follows from the seed (src/core/worldgen/forest.h) and
## UnpForestView draws them; this node gives it the models, makes the pictures of them that are shown
## from afar, tells the shaders the season, and lets physics know about the few trees that matter.
##
## Physics: a tree is an upright box, made only while a character or a moving thing is within a few
## metres of it or about to be, so trees never cost anything in empty woods and never look for each other.
## A fallen trunk is such a box too, along it, and a big rock (UnpWorldSurface.get_big_rocks) a rough
## hull of nine corners. Bushes have none: they bend aside like grass.
##
## Multiplayer: every machine works out the same trees and makes the same boxes near whatever moves
## on it. Nothing is sent. How exactly leaves sway is each machine's own.

const NEAR_REACH: Array[float] = [35.0, 50.0, 65.0, 80.0]   # metres up to which trees are models, per Settings.QUALITY_TIERS
const FADE := 14.0              # metres over which models fade into pictures
const SHADOWS: Array[float] = [0.0, 60.0, 160.0, 280.0]   # metres, per Settings.SHADOW_LEVELS: as far as the sun's reach
const BUSH_REACH := 450.0
const MOST_ZOOM := 2.2          # models reach this much further in a zoomed view
const PICTURE_SIZE := 256       # pixels of one tree's picture
const TILE := 1.2               # its side, in tree heights (tree_far.gdshader: TILE_SIZE)
const LOADED_WITHIN := 700.0    # metres of forest that must be there before the world is shown
const SOLID_FROM := 6.0         # metres from where something moving is or is about to be: trees become solid
const SOLID_UNTIL := 9.0
const AHEAD := 0.5              # seconds it looks ahead
const BOX_TOP := 0.85           # height of the box, as a share of the tree
const LOG_BOX := 0.85           # half the sides of a fallen trunk's box, as a share of its radius (length: of its half)
const ROCK_SHAPE := Vector2(0.86, 0.6)   # of a big rock's hull: how wide at the foot and near the top, as a share of its size
const LOG_SUNK := 0.75          # its middle lies this many radii above the ground (TreeMeshes._dead)
const MOST_MOVERS := 24
const CHECK_TICKS := 8          # physics ticks between looks at what is near

static var _pictures: Texture2D   # the same for every world
static var _directions: Texture2D

@export var physics_world: UnpPhysicsWorld
@export var view: WorldView
@export var player: Player

var year := 0.0                 # SunPath.year_fraction, set by the world
var _season := -Vector4.ONE      # last sent to the shaders (world_season)
var _reach_shown := Vector4.ZERO

var _surface: UnpWorldSurface
var _map: UnpWorldMap
var _forest: UnpForestView
var _reach := 3000.0
var _near := 100.0
var _solid := {}                # Vector2i (decimetres) -> body id, or -1: something is in its place
var _boxes: MultiMeshInstance3D # the solid ones, shown in the collider view
var _box_list := {}             # the same keys -> [world x, altitude, z, radius, height], and yaw and tilt if it lies, or a rock's eight numbers
var _tick := 0
var _cleared := PackedFloat64Array()   # UnpWorldSurface.set_clearings(): saved with the world


func _ready() -> void:
	process_priority = 105   # after WorldView: the scene's origin may have moved
	_forest = UnpForestView.new()
	_forest.name = "ForestView"
	add_child(_forest)
	_boxes = MultiMeshInstance3D.new()
	_boxes.multimesh = MultiMesh.new()
	_boxes.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_boxes.multimesh.mesh = BoxMesh.new()
	var flat := ShaderMaterial.new()
	flat.shader = preload("res://assets/shaders/collider.gdshader")
	flat.set_shader_parameter(&"color", Color(0.5, 0.36, 0.22))
	_boxes.material_override = flat
	_boxes.visible = false
	add_child(_boxes)
	_read_settings()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_settings())


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"world_season", Vector4.ZERO)   # the menu has none


func setup(surface: UnpWorldSurface, map: UnpWorldMap) -> void:
	_surface = surface
	_map = map
	if DisplayServer.get_name() == "headless":   # nothing is drawn there
		return
	var models: Array[Mesh] = []
	for kind: int in TreeMeshes.Kind.values():
		for variant in TreeMeshes.VARIANTS[kind]:
			models.append(TreeMeshes.create(kind, variant))
			_forest.set_model(models.size() - 1, models[-1])
			if models.size() % 4 == 0:
				await get_tree().process_frame   # so the loading screen keeps moving
	var far: ShaderMaterial = MaterialLibrary.get_material(&"tree_far")
	_forest.set_far_mesh(_far_mesh(far))
	if _pictures == null:
		_directions = await _take_pictures(models, true)
		_pictures = await _take_pictures(models, false)
	far.set_shader_parameter(&"pictures", _pictures)
	far.set_shader_parameter(&"directions", _directions)
	var outlines := _forest.get_outlines()
	var wide := PackedVector3Array()
	var high := PackedVector3Array()
	for i in range(0, outlines.size(), 6):
		wide.append(Vector3(outlines[i], outlines[i + 1], outlines[i + 2]))
		high.append(Vector3(outlines[i + 3], outlines[i + 4], outlines[i + 5]))
	far.set_shader_parameter(&"outline_wide", wide)
	far.set_shader_parameter(&"outline_high", high)
	if is_inside_tree():
		_forest.set_surface(surface)


## The square the pictures are drawn on: two pieces, one on the other, so that the shader can fit it
## to a trunk below and a crown above, or to a spruce's point.
static func _far_mesh(material: Material) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var corners := PackedVector3Array()
	var places := PackedVector2Array()
	for y: float in [-0.5, 0.0, 0.5]:
		for x: float in [-0.5, 0.5]:
			corners.append(Vector3(x, y, 0.0))
			places.append(Vector2(x + 0.5, 0.5 - y))
	arrays[Mesh.ARRAY_VERTEX] = corners
	arrays[Mesh.ARRAY_TEX_UV] = places
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 1, 2, 3, 2, 4, 3, 3, 4, 5])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


## Takes the trees and bushes out of a rectangle: x, z, half its sides, yaw (world metres).
func clear_area(area: PackedFloat64Array) -> void:
	if _cleared.size() >= Vehicles.MOST_CLEARINGS * 5:
		return
	for i in range(0, _cleared.size(), 5):   # a vehicle made again and again in one place
		if _is_same(_cleared.slice(i, i + 5), area):
			return
	_cleared.append_array(area)
	_surface.set_clearings(_cleared)
	_forest.refresh_clearings()
	view.get_terrain().refresh_clearings()


## Where rain coming down on these places in the scene meets the leaves of trees (UnpForestView.find_tops).
func find_tops(places: PackedVector3Array) -> PackedVector4Array:
	return _forest.find_tops(places, maxf(_season.z, 0.0))


static func _is_same(a: PackedFloat64Array, b: PackedFloat64Array) -> bool:
	for i in a.size():
		if absf(a[i] - b[i]) > 0.05:
			return false
	return true


func serialize() -> Array:
	return Array(_cleared)


func deserialize(saved: Variant) -> void:
	var areas := PackedFloat64Array()
	if saved is Array and saved.size() % 5 == 0 and saved.size() <= Vehicles.MOST_CLEARINGS * 5 \
			and saved.all(func(v: Variant) -> bool: return (v is float or v is int) and is_finite(v)):
		areas = PackedFloat64Array(saved)
	if areas == _cleared:
		return
	var fewer := not _cleared.is_empty()
	_cleared = areas
	_surface.set_clearings(areas)
	if fewer and _pictures:
		_forest.set_surface(_surface)   # some trees may be back
	else:
		_forest.refresh_clearings()
	view.get_terrain().refresh_clearings()


## How many squares of woods around the camera are still missing.
func get_missing() -> int:
	return _forest.get_missing_count(LOADED_WITHIN) if _pictures else 1


## False while the woods around the camera are still being planted.
func is_loaded() -> bool:
	return DisplayServer.get_name() == "headless" or (_pictures != null and _forest.get_missing_count(LOADED_WITHIN) == 0)


## Trees that are solid right now.
func get_solid_count() -> int:
	return _box_list.size()


## F3: only the boxes of trees that are solid right now.
func set_collider_view(on: bool) -> void:
	_forest.visible = not on
	_boxes.visible = on


func _read_settings() -> void:
	_reach = float(Settings.get_value("graphics", "tree_distance")) * 1000.0
	_near = NEAR_REACH[maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))]
	var shadows := SHADOWS[maxi(0, Settings.SHADOW_LEVELS.find(str(Settings.get_value("graphics", "shadows"))))]
	_forest.set_shadow_distance(shadows)
	MaterialLibrary.get_material(&"tree_far").set_shader_parameter(&"shadow_reach", shadows)
	MaterialLibrary.terrain().set_shader_parameter(&"tree_shadow_reach", maxf(shadows, 1.0))   # none: the stand-in everywhere


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or _surface == null or not _forest.visible:
		return
	var started := PerfStats.begin()
	var zoom := minf(view.zoom, MOST_ZOOM)
	var near := minf(_near * zoom, _reach * 0.5)
	_forest.update_view(camera.global_position, physics_world.get_origin_x(), physics_world.get_origin_z(),
		view.altitude_above_ground, _reach, near, BUSH_REACH * zoom, view.work_ms * 0.5)
	var reach := Vector4(near - FADE, near, _reach * 0.88, _reach)
	# Only when they change: every change sends the materials anew.
	var season := _season_at(camera.global_position)
	if _changed(season, _season, 0.002):
		_season = season
		RenderingServer.global_shader_parameter_set(&"world_season", season)
	if not reach.is_equal_approx(_reach_shown):
		_reach_shown = reach
		for material in MaterialLibrary.trees():
			material.set_shader_parameter(&"reach", reach)
	MaterialLibrary.terrain().set_shader_parameter(&"tree_reach", Vector2(reach.z, reach.w))
	PerfStats.end(&"Forests", started)
	PerfStats.count(&"Forests", &"trees close", _forest.get_near_count())
	PerfStats.count(&"Forests", &"trees far", _forest.get_far_count())


## Whether `a` differs from `b` by more than `by` anywhere, or has just reached 0 or 1 (so the end
## of a season is shown exactly).
static func _changed(a: Vector4, b: Vector4, by: float) -> bool:
	for i in 4:
		if absf(a[i] - b[i]) > by or (a[i] != b[i] and (a[i] == 0.0 or a[i] == 1.0)):
			return true
	return false


## x fresh spring leaves, y autumn colours, z leaves fallen, 0..1 each. Near the equator trees keep
## their leaves all year. Leaves fall at a steady rate through autumn until the trees stand bare in
## winter (tree_common.gdshaderinc: own_shedding), and come out again over the end of winter.
func _season_at(position: Vector3) -> Vector4:
	var place := physics_world.to_world(position)
	var north := _map.direction_at(Vector2(place[0], place[2]) / 1000.0).y
	var now := fposmod(year + (0.5 if north < 0.0 else 0.0), 1.0)   # 0 = the first day of spring here
	var strength := smoothstep(0.15, 0.3, absf(north))
	var fresh := 1.0 - smoothstep(0.08, 0.24, now) if now < 0.5 else smoothstep(0.85, 0.95, now)
	var autumn := smoothstep(0.47, 0.64, now) * (1.0 - smoothstep(0.82, 0.86, now))
	var fallen := clampf((now - 0.55) / 0.25, 0.0, 1.0) * (1.0 - smoothstep(0.88, 1.0, now))
	# Winter, for snow blowing off the trees (FallingLeaves): wherever it is cold, not only away
	# from the equator, so it isn't scaled by `strength`.
	var winter := smoothstep(0.78, 0.84, now) * (1.0 - smoothstep(0.96, 1.0, now)) + 1.0 - smoothstep(0.0, 0.06, now)
	return Vector4(fresh * strength, autumn * strength, fallen * strength, clampf(winter, 0.0, 1.0))


# ------------------------------------------------------------------ pictures

## Draws every model once, from the side with and without its leaves and from above, into one
## picture (tree_far.gdshader): their colours, or the directions their faces look. So from afar a tree looks like what it turns into close up.
func _take_pictures(models: Array[Mesh], directions: bool) -> Texture2D:
	const COLUMNS := 12   # tree_far.gdshader: TILES
	const ROWS_EACH := 5   # tree_far.gdshader: ROWS_EACH
	const LOOKS := 4       # from the front, bare, from above, from its right side
	const ROWS := ROWS_EACH * LOOKS
	var stage := SubViewport.new()
	stage.size = Vector2i(COLUMNS, ROWS) * PICTURE_SIZE
	stage.own_world_3d = true
	stage.transparent_bg = true
	stage.msaa_3d = Viewport.MSAA_4X
	stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = ROWS * TILE
	camera.near = 0.1
	camera.far = 20.0
	camera.position = Vector3(0.0, 0.0, 10.0)
	stage.add_child(camera)
	var wood := ShaderMaterial.new()
	wood.shader = preload("res://assets/shaders/tree_bake.gdshader")
	wood.set_shader_parameter(&"directions", directions)
	var leaves := wood.duplicate() as ShaderMaterial
	leaves.set_shader_parameter(&"leafy", true)
	for model in models.size():
		var column := model % COLUMNS
		for look in LOOKS:   # front, bare, from above, right side
			var row := look * ROWS_EACH + model / COLUMNS
			var mesh := models[model]
			if look == 1:   # only its wood
				var bare := ArrayMesh.new()
				bare.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(0))
				mesh = bare
			var item := MeshInstance3D.new()
			item.mesh = mesh
			item.set_surface_override_material(0, wood)
			if mesh.get_surface_count() > 1:
				item.set_surface_override_material(1, leaves)
			var middle := Vector3((column + 0.5 - COLUMNS * 0.5) * TILE, (ROWS * 0.5 - row - 0.5) * TILE, 0.0)
			if look == 2:
				item.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), middle)   # its top toward the camera
			elif look == 3:   # its +x toward the camera
				item.transform = Transform3D(Basis(Vector3.UP, -PI * 0.5), middle + Vector3.DOWN * (TILE * 0.5 - 0.05))
			else:
				item.position = middle + Vector3.DOWN * (TILE * 0.5 - 0.05)
			stage.add_child(item)
	add_child(stage)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := stage.get_texture().get_image()
	stage.queue_free()
	image.convert(Image.FORMAT_RGBA8)
	return ImageTexture.create_from_image(UnpForestView.finish_picture(image))


# ------------------------------------------------------------------ physics

func _physics_process(_delta: float) -> void:
	_tick += 1
	if _surface == null or _tick % CHECK_TICKS != 0:
		return
	var paths := physics_world.get_paths(AHEAD, MOST_MOVERS)
	var wanted := {}
	for path in range(0, paths.size(), 2):
		var from := Vector3(paths[path].x, paths[path].y, paths[path].z)
		var way := Vector3(paths[path + 1].x, paths[path + 1].y, paths[path + 1].z)
		var radius := paths[path].w
		var steps := ceili(way.length() / SOLID_UNTIL)
		for step in steps + 1:   # along where it is about to be
			var at := from + way * (float(step) / maxi(steps, 1))
			if physics_world.get_height_above_ground(at) > 25.0 + radius:
				continue
			_look_at_trees(at, radius, wanted)
	for key: Vector2i in _solid.keys():
		if not wanted.has(key):
			if _solid[key] >= 0:
				physics_world.remove_body(_solid[key])
			_solid.erase(key)
			_box_list.erase(key)
	if _boxes.visible:
		_show_boxes()


func _look_at_trees(at: Vector3, radius: float, wanted: Dictionary) -> void:
	var place := physics_world.to_world(at)
	_look_at_list(_surface.get_trees(place[0], place[2], SOLID_UNTIL + radius), 5, place, radius, wanted)
	_look_at_list(_surface.get_fallen_trunks(place[0], place[2], SOLID_UNTIL + radius), 7, place, radius, wanted)
	_look_at_list(_surface.get_big_rocks(place[0], place[2], SOLID_UNTIL + radius), 8, place, radius, wanted)


func _look_at_list(found: PackedFloat64Array, each: int, place: PackedFloat64Array, radius: float, wanted: Dictionary) -> void:
	for i in range(0, found.size(), each):
		var key := Vector2i(roundi(found[i] * 10.0), roundi(found[i + 2] * 10.0))
		if wanted.has(key):
			continue
		if not _solid.has(key):
			if Vector2(found[i] - place[0], found[i + 2] - place[2]).length() > SOLID_FROM + radius:
				continue
			_make_solid(key, found.slice(i, i + each))
		wanted[key] = true


## Not where something already is: a tree never throws out what stands in its place (a character
## put down inside it). It is looked at again once nothing is near any more.
func _make_solid(key: Vector2i, tree: PackedFloat64Array) -> void:
	var half := _box_half(tree)
	var at := _box_at(tree)
	_solid[key] = -1
	if tree.size() > 7:   # a rock: eight corners and a top
		if not physics_world.is_box_free(at, half):
			return
		var points := PackedVector3Array([at.basis * Vector3(0.0, half.y * 0.97, 0.0)])
		for i in 8:
			var high := i & 2 != 0
			var wide := ROCK_SHAPE.y if high else ROCK_SHAPE.x
			points.append(at.basis * Vector3(half.x * wide * (1.0 if i & 1 else -1.0), half.y * (0.55 if high else -1.0), half.z * wide * (1.0 if i & 4 else -1.0)))
		_solid[key] = physics_world.add_static_hull(at.origin, points)
		_box_list[key] = tree
		return
	if tree.size() > 5:
		if not physics_world.is_box_free(at, half * Vector3(1.0, 1.5, 1.5)):
			return
		var corners := PackedVector3Array()
		for i in 8:
			corners.append(at.basis * (half * Vector3(1.0 if i & 1 else -1.0, 1.0 if i & 2 else -1.0, 1.0 if i & 4 else -1.0)))
		_solid[key] = physics_world.add_static_hull(at.origin, corners)
		_box_list[key] = tree
		return
	if not physics_world.is_box_free(at, half * Vector3(1.5, 1.0, 1.5)):
		return
	_solid[key] = physics_world.add_static_box(at.origin, half)
	_box_list[key] = tree


static func _box_half(tree: PackedFloat64Array) -> Vector3:
	if tree.size() > 7:
		return Vector3(tree[3], (tree[5] + tree[7]) * 0.5, tree[4])
	if tree.size() > 5:
		return Vector3(tree[4] * 0.5, tree[3], tree[3]) * LOG_BOX
	return Vector3(tree[3], tree[4] * BOX_TOP * 0.5, tree[3])


func _box_at(tree: PackedFloat64Array) -> Transform3D:
	if tree.size() > 7:
		var middle := physics_world.from_world(tree[0], tree[1] + (tree[5] - tree[7]) * 0.5, tree[2])
		return Transform3D(physics_world.get_upright(middle) * Basis(Vector3.UP, tree[6]), middle)
	var over := tree[3] * LOG_SUNK if tree.size() > 5 else tree[4] * BOX_TOP * 0.5 - 0.2
	var centre := physics_world.from_world(tree[0], tree[1] + over, tree[2])
	var basis := physics_world.get_upright(centre)
	if tree.size() > 5:
		basis = basis * Basis(Vector3.UP, tree[5]) * Basis(Vector3.BACK, tree[6])
	return Transform3D(basis, centre)


func solid_count() -> int:
	return _box_list.size()


func _show_boxes() -> void:
	var mm := _boxes.multimesh
	mm.instance_count = _box_list.size()
	var i := 0
	for key: Vector2i in _box_list:
		var tree: PackedFloat64Array = _box_list[key]
		mm.set_instance_transform(i, _box_at(tree).scaled_local(_box_half(tree) * 2.0))
		i += 1
