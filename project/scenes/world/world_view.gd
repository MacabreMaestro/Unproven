class_name WorldView
extends Node3D
## Everything seen of the world from the current camera, whoever moves it (player or photo mode):
## the ground, the sea and the small things on it (C++ UnpTerrainView), the clouds, the air, and
## the planet as a whole. Runs after the cameras have moved each frame.
##
## From far to near: a picture of the planet on a sphere (globe.gdshader), always there; tiles of
## ground and sea up to the view distance, finer the nearer they are; plants and stones up to the
## object distance. All of it depends only on where the camera is.
##
## Multiplayer: this is purely local. Every machine shows its own player's surroundings and builds
## nothing else. The world itself is the same everywhere because it follows from the map alone.
##
## It also keeps the scene near zero: far from the origin 32-bit positions get coarse, so when the
## camera has gone far enough everything is moved back (see UnpPhysicsWorld and origin_shifted).

## The whole scene moved. Apply `move` to every scene position and direction you remember.
signal origin_shifted(move: Transform3D)

const CloudLayer := preload("res://scenes/world/cloud_layer.gd")
const ORIGIN_STEP := 4096            # texture patterns and waves repeat in this distance
const SHIFT_BEYOND := 3000.0         # from high up, further: nothing near shows the difference
const PLANET_RADIUS := 40.0e6 / TAU
const NORMAL_FOV := 75.0             # zoom 1
const MAX_DETAIL_ZOOM := 3.0         # zooming further than this doesn't load finer ground
const TALLEST := 3600.0              # nothing on the planet stands higher (m)
const BUILDINGS_UP_TO := 4000.0      # m; further away a block is smaller than a pixel
const UPLOAD_MS := 2.0               # time per frame for new ground and objects
const UPLOAD_ZOOMED_MS := 6.0
const AIR_HEIGHT := 8000.0           # m, as in world_common.gdshaderinc
const CLEAR_AIR := 1.0 / 150000.0    # share of the view lost per metre at sea level
const STORM_AIR := 1.0 / 500.0
const FOG_AIR := 1.0 / 45.0
const WATER_HAZE := 3.0 / 70.0
const MAX_PUSHERS := 16              # as in scatter.gdshader
const PUSH_DISTANCE := 60.0

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig

## Set by photo mode: 0 = normal, 1 = thick fog.
var fog := 0.0
## The world's clock in seconds, for the clouds. Set by the world.
var clock := 0.0
## How much larger than normal things look (1 = not zoomed).
var zoom := 1.0
## Whether the camera is under the sea.
var underwater := false
## Altitude of the camera above the sea (m).
var altitude := 0.0

var _surface: UnpWorldSurface
var _map: UnpWorldMap
var _terrain: UnpTerrainView
var _material: ShaderMaterial
var _globe: MeshInstance3D
var _globe_material: ShaderMaterial
var _clouds: CloudLayer
var _dim: ColorRect
var _view_distance := 150000.0
var _object_distance := 400.0
var _tiles_up_to := 150000.0   # above this altitude only the globe is drawn
var _loading := true
var _last_place := Vector3.ZERO   # of the camera, in the scene


func _ready() -> void:
	process_priority = 100
	_terrain = UnpTerrainView.new()
	_terrain.name = "Terrain"
	add_child(_terrain)
	_build_globe()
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
			if key == "ground_detail" and _surface:
				_show_surface())


## Call once, when the physics world's origin is near where the camera will be.
func setup(surface: UnpWorldSurface, map: UnpWorldMap) -> void:
	_surface = surface
	_map = map
	_material = MaterialLibrary.terrain()
	_terrain.material = _material
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_GRASS, ScatterMeshes.grass(), false)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SHRUB, ScatterMeshes.shrub(), true)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_ROUND_STONE, ScatterMeshes.stone(ScatterMeshes.Stone.ROUND), true)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_FLAT_STONE, ScatterMeshes.stone(ScatterMeshes.Stone.FLAT), true)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_TALL_STONE, ScatterMeshes.stone(ScatterMeshes.Stone.TALL), true)
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_POINTED_STONE, ScatterMeshes.stone(ScatterMeshes.Stone.POINTED), true)
	# The planet's picture takes over where its pixels are about as fine as the tiles.
	_tiles_up_to = clampf(200.0 * map.get_side_m() / map.get_resolution(), 150000.0, 2500000.0)
	if DisplayServer.get_name() != "headless":   # nothing is drawn there
		_clouds = CloudLayer.new(map.get_seed(), map.get_side_m())
		_clouds.name = "Clouds"
		add_child(_clouds)
		_globe_material.set_shader_parameter(&"net_picture", _with_mipmaps(map.to_ground_image()))
		_globe_material.set_shader_parameter(&"picture", _with_mipmaps(map.to_unrolled_ground_image(map.get_resolution() * 2)))
		_globe_material.set_shader_parameter(&"net_side", map.get_side_m())
		_globe_material.set_shader_parameter(&"cloud_cover", _clouds.cover_texture)
	_read_settings()
	_show_surface()


static func _with_mipmaps(image: Image) -> ImageTexture:
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## Starts loading from scratch (also when the ground's detail changes).
func _show_surface() -> void:
	var level := clampi(int(Settings.get_value("graphics", "ground_detail")), 0, Settings.GROUND_DETAILS.size() - 1)
	var cells: int = Settings.GROUND_DETAILS[level]
	_terrain.set_surface(_surface, cells)
	_terrain.set_sea(maxi(16, cells / 2), MaterialLibrary.water(), MaterialLibrary.get_material(&"water_far"))
	_loading = true


func _read_settings() -> void:
	_view_distance = float(Settings.get_value("graphics", "view_distance")) * 1000.0
	_object_distance = float(Settings.get_value("graphics", "object_distance"))
	if _clouds:
		_clouds.set_quality(maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality")))))


## False while the surroundings are still being built (the loading fade waits for this).
func is_loaded() -> bool:
	return not _loading


## Distance (m) up to which the ground and the sea are drawn as tiles, if the planet isn't in the
## way. From high up it is at least enough to see what is below.
func view_distance() -> float:
	return maxf(_view_distance, altitude * 3.0)


## The same for buildings, vehicles and players.
func building_distance() -> float:
	return minf(view_distance(), BUILDINGS_UP_TO * zoom)


## The same for small things: plants, stones, later doors and people.
func object_distance() -> float:
	return _object_distance * zoom


func get_terrain() -> UnpTerrainView:
	return _terrain


## Distance to the horizon, over the sea, from this altitude.
static func horizon_distance(eye: float) -> float:
	var h := maxf(eye, 0.0)
	return sqrt(h * (2.0 * PLANET_RADIUS + h))


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or _surface == null:
		return
	var at := camera.global_position
	if Vector2(at.x, at.z).length() > maxf(SHIFT_BEYOND, physics_world.get_altitude(at) * 0.1):
		_shift_origin(at)
		at = camera.global_position
	if at.distance_to(_last_place) > maxf(2000.0, altitude * 0.5):   # somewhere else altogether
		_loading = true
		_dim.color.a = 1.0
	_last_place = at
	var place := physics_world.to_world(at)
	altitude = place[1]
	underwater = altitude < 0.0
	var above_ground := maxf(0.0, physics_world.get_height_above_ground(at))
	# As far as the tallest mountain can rise above the horizon.
	camera.far = horizon_distance(altitude) + horizon_distance(TALLEST) + 1000.0
	camera.near = maxf(0.05, camera.far / 8e6)

	var half_height := tan(deg_to_rad(camera.fov) * 0.5)
	zoom = maxf(1.0, tan(deg_to_rad(NORMAL_FOV) * 0.5) / half_height)
	var size := get_viewport().get_visible_rect().size
	var half_angle := atan(half_height * Vector2(size.x / maxf(size.y, 1.0), 1.0).length())
	var detail_zoom := minf(zoom, MAX_DETAIL_ZOOM)
	var tiles := altitude < _tiles_up_to
	if tiles:
		_terrain.update_view(at, -camera.global_basis.z, physics_world.get_origin_x(), physics_world.get_origin_z(),
			above_ground, view_distance(), object_distance(), detail_zoom, half_angle, 50.0 if _loading else (UPLOAD_MS if zoom < 1.2 else UPLOAD_ZOOMED_MS))
	else:
		_terrain.hide_all()
	_material.set_shader_parameter(&"lod_range", _terrain.get_base_range(detail_zoom))
	var sea_range := _terrain.get_sea_base_range(detail_zoom)
	var near_sea := sea_range * 16.0   # where the last tiles with the near sea's material end
	MaterialLibrary.water().set_shader_parameter(&"lod_range", sea_range)
	MaterialLibrary.water().set_shader_parameter(&"far_from", near_sea * 0.45)
	MaterialLibrary.water().set_shader_parameter(&"far_to", near_sea * 0.8)
	(MaterialLibrary.get_material(&"water_far") as ShaderMaterial).set_shader_parameter(&"lod_range", sea_range)
	for kind: StringName in [&"grass", &"shrub", &"pebble"]:
		(MaterialLibrary.get_material(kind) as ShaderMaterial).set_shader_parameter(&"fade_distance", object_distance())

	var missing := _terrain.get_missing_count() if tiles else 0
	if _loading and missing == 0 and _terrain.get_missing_scatter_count() == 0:
		_loading = false
	# A quick zoom can ask for a lot at once: dim a little until it is there.
	var waiting := clampf((missing - 12) / 60.0, 0.0, 1.0) if zoom > 1.2 and not _loading else 0.0
	if not _loading:
		_dim.color.a = move_toward(_dim.color.a, 0.25 * waiting, delta * 2.0)

	var upright := physics_world.get_upright(at)
	_set_air(at, place, above_ground)
	_show_planet(at, place, upright)
	if _clouds:
		_clouds.update(camera, place, upright, clock, cloud_share(), lighting.light_direction(),
			lighting.light_color(), lighting.cloud_color, underwater)
	_push_plants(at)


## Share of the sky that is covered.
func cloud_share() -> float:
	return lerpf(lighting.cloudiness, 1.0, lighting.storm_level)


## The air between the camera and everything: clear, or thick in fog and storms.
func _set_air(at: Vector3, place: PackedFloat64Array, above_ground: float) -> void:
	var rs := RenderingServer
	var horizon := lighting.horizon_color
	rs.global_shader_parameter_set(&"world_view", Vector4(at.x, at.y, at.z, altitude))
	rs.global_shader_parameter_set(&"world_place",
		Vector4(place[0] - physics_world.get_origin_x(), above_ground, place[2] - physics_world.get_origin_z(), 0.0))
	rs.global_shader_parameter_set(&"world_horizon_color", horizon)
	rs.global_shader_parameter_set(&"world_zenith_color", lighting.zenith_color)
	rs.global_shader_parameter_set(&"world_sun_direction", lighting.light_direction())
	rs.global_shader_parameter_set(&"world_sun_glow", lighting.sun_glow)
	var brightness := clampf((horizon.x + horizon.y + horizon.z) * 0.6, 0.02, 1.0)
	var water := Vector3(0.03, 0.17, 0.21) * brightness * exp(minf(altitude, 0.0) * 0.02)
	rs.global_shader_parameter_set(&"world_water_color", water)

	var bad := maxf(lighting.storm_level * 0.8, fog)
	var density := exp(lerpf(log(CLEAR_AIR), log(FOG_AIR if fog > 0.0 else STORM_AIR), bad))
	var height := lerpf(AIR_HEIGHT, 400.0 if fog > 0.0 else 1800.0, bad)
	density *= exp(bad * maxf(0.0, altitude - above_ground) / height)   # bad weather lies on the ground
	if underwater:
		density = WATER_HAZE
		horizon = water
	rs.global_shader_parameter_set(&"world_haze", Vector4(density, height, 1.0 - bad, 1.0 if underwater else 0.0))
	# The same for objects without a shader of their own.
	var environment := lighting.environment
	environment.fog_density = density if underwater else density * exp(-maxf(altitude, 0.0) / height)
	environment.fog_light_color = Color(horizon.x, horizon.y, horizon.z).linear_to_srgb()


func _show_planet(at: Vector3, place: PackedFloat64Array, upright: Basis) -> void:
	_globe.visible = not underwater
	if underwater:
		return
	_globe.global_transform = Transform3D(upright, at)
	var horizon := atan2(horizon_distance(altitude), PLANET_RADIUS)
	_globe_material.set_shader_parameter(&"reach", minf(horizon * 1.02 + 0.02, 1.6))
	_globe_material.set_shader_parameter(&"even_rings", smoothstep(0.1, 0.9, horizon))
	var side := _map.get_side_m()
	_globe_material.set_shader_parameter(&"net_at", Vector2(fposmod(place[0] / side + 0.5, 2.0), fposmod(place[2] / side + 0.5, 2.0)))
	_globe_material.set_shader_parameter(&"from_space", smoothstep(_tiles_up_to, _tiles_up_to * 1.8, altitude))
	var clouds := smoothstep(CloudLayer.FADE_FROM, CloudLayer.FADE_TO, altitude)
	_globe_material.set_shader_parameter(&"clouds", clouds * cloud_share())
	if clouds <= 0.0:
		return
	var km := Vector2(place[0], place[2]) / 1000.0
	var up := _map.direction_at(km)
	var right := _map.right_at(km)
	_globe_material.set_shader_parameter(&"turn", Basis(right, up, right.cross(up)))
	_globe_material.set_shader_parameter(&"shrink", clampf(PI * 0.5 / horizon, 1.0, 40000.0 / _map.get_size_km()))
	_globe_material.set_shader_parameter(&"cloud_color", lighting.cloud_color.lerp(Vector3.ONE * 0.8, 0.6))
	if _clouds:
		_globe_material.set_shader_parameter(&"cloud_drift", _clouds.drift_at(clock))


## Tells the plants what is moving through them.
func _push_plants(at: Vector3) -> void:
	var pushers := physics_world.get_moving(at, PUSH_DISTANCE, MAX_PUSHERS)
	var count := pushers.size()
	pushers.resize(MAX_PUSHERS)
	for kind: StringName in [&"grass", &"shrub"]:
		var material := MaterialLibrary.get_material(kind) as ShaderMaterial
		material.set_shader_parameter(&"pushers", pushers)
		material.set_shader_parameter(&"pusher_count", count)


func _shift_origin(around: Vector3) -> void:
	var place := physics_world.to_world(around)
	var x := roundi(place[0] / ORIGIN_STEP) * ORIGIN_STEP
	var z := roundi(place[2] / ORIGIN_STEP) * ORIGIN_STEP
	if x == physics_world.get_origin_x() and z == physics_world.get_origin_z():
		return
	var move := physics_world.set_origin(x, z, around)
	_last_place = move * _last_place
	origin_shifted.emit(move)


## A disc of rings around the place below the camera (see globe.gdshader).
func _build_globe() -> void:
	const RINGS := 48
	const SECTORS := 192
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	for ring in RINGS + 1:
		for sector in SECTORS:
			var angle := TAU * sector / SECTORS
			vertices.append(Vector3(cos(angle), float(ring) / RINGS, sin(angle)))
	for ring in RINGS:
		for sector in SECTORS:
			var next := (sector + 1) % SECTORS
			var a := ring * SECTORS
			var b := a + SECTORS
			indices.append_array([a + sector, b + sector, b + next, a + sector, b + next, a + next])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_globe_material = ShaderMaterial.new()
	_globe_material.shader = preload("res://assets/shaders/globe.gdshader")
	_globe = MeshInstance3D.new()
	_globe.name = "Globe"
	_globe.mesh = mesh
	_globe.material_override = _globe_material
	_globe.custom_aabb = AABB(Vector3.ONE * -2e7, Vector3.ONE * 4e7)
	_globe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_globe.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_globe)
