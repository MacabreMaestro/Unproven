class_name WorldView
extends Node3D
## Everything seen of the world from the current camera, whoever moves it (player or photo mode):
## the ground and small things on it (C++ UnpTerrainView), the sea, the haze and the view
## distances. Runs after the cameras have moved each frame.
##
## Multiplayer: this is purely local. Every machine shows its own player's surroundings and builds
## nothing else. The world itself is the same everywhere because it follows from the map alone.
##
## It also keeps the scene near zero: far from the origin 32-bit positions get coarse, so when the
## camera has gone far enough everything is moved back (see UnpPhysicsWorld and origin_shifted).

## The whole scene moved by `offset`. Add it to every scene position you remember.
signal origin_shifted(offset: Vector3)

const ORIGIN_STEP := 4096            # texture patterns repeat in this distance
const SHIFT_BEYOND := 3000.0
const NORMAL_FOV := 75.0             # zoom 1
const MAX_DETAIL_ZOOM := 3.0         # zooming further than this doesn't load finer ground
const HAZE_START := 0.7              # share of the view distance that stays clear
const UPLOAD_MS := 2.0               # time per frame for new ground and objects
const UPLOAD_ZOOMED_MS := 6.0
const SEA_LEVEL := 0.0
const _SEA_RINGS := 72
const _SEA_SECTORS := 96

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig

## Set by photo mode: 0 = normal, 1 = thick fog.
var fog := 0.0
## How much larger than normal things look (1 = not zoomed).
var zoom := 1.0
## Whether the camera is under the sea.
var underwater := false

var _surface: UnpWorldSurface
var _terrain: UnpTerrainView
var _material: ShaderMaterial
var _sea: MeshInstance3D
var _dim: ColorRect
var _view_distance := 10000.0
var _object_distance := 400.0
var _loading := true


func _ready() -> void:
	process_priority = 100
	_terrain = UnpTerrainView.new()
	_terrain.name = "Terrain"
	add_child(_terrain)
	_build_sea()
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_dim)
	_read_settings()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_settings()
			if key == "quality" and _surface:
				_show_surface())


## Call once, when the physics world's origin is near where the camera will be.
func setup(surface: UnpWorldSurface) -> void:
	_surface = surface
	_material = MaterialLibrary.terrain()
	_terrain.material = _material
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_GRASS, ScatterMeshes.grass(), false)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_STONE, ScatterMeshes.stone(), true)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SHRUB, ScatterMeshes.shrub(), true)
	_show_surface()


## Starts loading from scratch (also when the ground's detail changes with the graphics quality).
func _show_surface() -> void:
	var tier := Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality")))
	_terrain.set_surface(_surface, 64 if tier >= 2 else 32)
	_loading = true


func _read_settings() -> void:
	_view_distance = float(Settings.get_value("graphics", "view_distance")) * 1000.0
	_object_distance = float(Settings.get_value("graphics", "object_distance"))


## False while the surroundings are still being built (the loading fade waits for this).
func is_loaded() -> bool:
	return not _loading


## Distance (m) up to which the ground, buildings and the like are drawn, with the current zoom.
func view_distance() -> float:
	return _view_distance * sqrt(zoom)


## The same for small things: plants, stones, later doors and people.
func object_distance() -> float:
	return _object_distance * zoom


func get_terrain() -> UnpTerrainView:
	return _terrain


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or _surface == null:
		return
	if Vector2(camera.global_position.x, camera.global_position.z).length() > SHIFT_BEYOND:
		_shift_origin(camera.global_position)

	var at := camera.global_position
	var above_ground := maxf(0.0, at.y - physics_world.get_ground_height(at))
	var half_height := tan(deg_to_rad(camera.fov) * 0.5)
	zoom = maxf(1.0, tan(deg_to_rad(NORMAL_FOV) * 0.5) / half_height)
	var size := get_viewport().get_visible_rect().size
	var half_angle := atan(half_height * Vector2(size.x / maxf(size.y, 1.0), 1.0).length())
	var detail_zoom := minf(zoom, MAX_DETAIL_ZOOM)

	_terrain.update_view(at, -camera.global_basis.z, physics_world.get_origin_x(), physics_world.get_origin_z(),
		above_ground, view_distance(), object_distance(), detail_zoom, half_angle, 50.0 if _loading else (UPLOAD_MS if zoom < 1.2 else UPLOAD_ZOOMED_MS))
	_material.set_shader_parameter(&"lod_range", _terrain.get_base_range(detail_zoom))
	for kind: StringName in [&"grass", &"shrub", &"pebble"]:
		(MaterialLibrary.get_material(kind) as ShaderMaterial).set_shader_parameter(&"fade_distance", object_distance())

	var missing := _terrain.get_missing_count()
	if _loading and missing == 0 and _terrain.get_missing_scatter_count() == 0:
		_loading = false
	# A quick zoom can ask for a lot at once: dim a little until it is there.
	var waiting := clampf((missing - 12) / 60.0, 0.0, 1.0) if zoom > 1.2 and not _loading else 0.0
	_dim.color.a = move_toward(_dim.color.a, 0.25 * waiting, delta * 2.0)

	_sea.position = Vector3(at.x, SEA_LEVEL, at.z)
	underwater = at.y < SEA_LEVEL
	_set_haze(at, above_ground)


func _set_haze(at: Vector3, above_ground: float) -> void:
	var rs := RenderingServer
	var horizon := lighting.horizon_color
	rs.global_shader_parameter_set(&"world_view", Vector4(at.x, at.y, at.z, above_ground))
	rs.global_shader_parameter_set(&"world_horizon_color", horizon)
	rs.global_shader_parameter_set(&"world_zenith_color", lighting.zenith_color)
	rs.global_shader_parameter_set(&"world_sun_direction", lighting.light_direction())
	rs.global_shader_parameter_set(&"world_sun_glow", lighting.sun_glow)
	var brightness := clampf((horizon.x + horizon.y + horizon.z) * 0.6, 0.02, 1.0)
	var water := Vector3(0.03, 0.17, 0.21) * brightness * exp(minf(at.y, 0.0) * 0.02)
	rs.global_shader_parameter_set(&"world_water_color", water)

	var end := view_distance()
	var start := end * HAZE_START
	# Bad weather pulls the haze in from the end of the view distance.
	var bad := maxf(lighting.storm_level * 0.8, fog)
	if bad > 0.0:
		end = exp(lerpf(log(end), log(minf(end, 140.0 if fog > 0.0 else 1500.0)), bad))
		start = end * lerpf(HAZE_START, 0.02, sqrt(bad))
	if underwater:
		start = 0.0
		end = 70.0
		horizon = water
	rs.global_shader_parameter_set(&"world_haze", Vector4(start, end, 1.0 - bad, 1.0 if underwater else 0.0))
	# The same for objects without a shader of their own.
	var environment := lighting.environment
	environment.fog_depth_begin = start
	environment.fog_depth_end = end
	environment.fog_light_color = Color(horizon.x, horizon.y, horizon.z).linear_to_srgb()


func _shift_origin(around: Vector3) -> void:
	var x := roundi((around.x + physics_world.get_origin_x()) / ORIGIN_STEP) * ORIGIN_STEP
	var z := roundi((around.z + physics_world.get_origin_z()) / ORIGIN_STEP) * ORIGIN_STEP
	var offset := Vector3(physics_world.get_origin_x() - x, 0.0, physics_world.get_origin_z() - z)
	if offset == Vector3.ZERO:
		return
	physics_world.set_origin(x, z)
	origin_shifted.emit(offset)


## A disc with rings that get wider with distance, one unit in radius (the shader scales it).
func _build_sea() -> void:
	var vertices := PackedVector3Array([Vector3.ZERO])
	var indices := PackedInt32Array()
	for ring in _SEA_RINGS:
		var radius := pow(10.0, lerpf(-4.0, 0.0, float(ring) / (_SEA_RINGS - 1)))
		for sector in _SEA_SECTORS:
			var angle := TAU * sector / _SEA_SECTORS
			vertices.append(Vector3(cos(angle), 0.0, sin(angle)) * radius)
	for sector in _SEA_SECTORS:
		var next := (sector + 1) % _SEA_SECTORS
		indices.append_array([0, 1 + sector, 1 + next])
		for ring in _SEA_RINGS - 1:
			var a := 1 + ring * _SEA_SECTORS
			var b := a + _SEA_SECTORS
			indices.append_array([a + sector, b + sector, b + next, a + sector, b + next, a + next])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-2e5, -5000, -2e5), Vector3(4e5, 5001, 4e5))
	_sea = MeshInstance3D.new()
	_sea.name = "Sea"
	_sea.mesh = mesh
	_sea.material_override = MaterialLibrary.water()
	_sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sea.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_sea)
