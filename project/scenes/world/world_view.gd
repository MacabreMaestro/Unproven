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
const MAX_DETAIL_ZOOM := 2.0         # zooming further than this doesn't load finer ground
const VEIL_LONGEST := 0.8            # seconds the view may stay veiled while zoomed detail loads
const VEIL_LOAD_MS := 16.0           # time per frame for loading while it is veiled
const VEIL_DARKEST := 0.8            # the veil is a soft fade, not a black screen
const VEIL_FROM := 40.0              # tiles (and stone and plant cells / 4) waiting: a big load
const VEIL_AFTER := 0.2              # seconds it must last before the view fades
const VEIL_IN := 5.0                 # per second
const VEIL_OUT := 2.5
const TALLEST := 3600.0              # nothing on the planet stands higher (m)
const BUILDINGS_UP_TO := 4000.0      # m; further away a block is smaller than a pixel
const UPLOAD_MS := 2.0               # time per frame for new ground and objects
const UPLOAD_ZOOMED_MS := 3.0
const AIR_HEIGHT := 8000.0           # m, as in world_common.gdshaderinc
const CLEAR_AIR := 1.0 / 150000.0    # share of the view lost per metre at sea level
const STORM_AIR := 1.0 / 9000.0
const FOG_AIR := 1.0 / 45.0
const WATER_HAZE := 3.0 / 70.0
const MAX_PUSHERS := 16              # as in plant.gdshaderinc
const PUSH_DISTANCE := 60.0
const PUSH_RISE := 5.0               # how quickly plants give way (per second)
const PUSH_SETTLE := 2.2             # how quickly they come to rest after
const PUSH_SPRING := 7.0             # radians per second of their swing back
const BOUNCES_SPEED := 45.0          # m/s
const BOUNCES_HEIGHT := 300.0        # m above the ground
const CLEAR_WATER := 2.5             # times the object distance up to which you see into the sea
const DEPTH_SIZE := 128              # pixels of the picture of the sea's depth
const DEPTH_STEP := 16.0             # metres between them
const _STONES := {
	UnpTerrainView.SCATTER_ROUND_STONE: ScatterMeshes.Stone.ROUND, UnpTerrainView.SCATTER_FLAT_STONE: ScatterMeshes.Stone.FLAT,
	UnpTerrainView.SCATTER_TALL_STONE: ScatterMeshes.Stone.TALL, UnpTerrainView.SCATTER_POINTED_STONE: ScatterMeshes.Stone.POINTED,
}
## How far plants and stones throw shadows (m), per Settings.SHADOW_LEVELS.
const PLANT_SHADOWS: Array[float] = [0.0, 30.0, 70.0, 160.0]
const STONE_SHADOWS: Array[float] = [0.0, 60.0, 140.0, 280.0]

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig
@export var weather: Weather

## Set by photo mode: 0 = normal, 1 = thick fog.
var fog := 0.0
## How much larger than normal things look (1 = not zoomed).
var zoom := 1.0
## Whether the camera is under water.
var underwater := false
## How far it is under the surface, of the sea or a lake (m).
var under_by := 0.0
## Altitude of the camera above the sea (m).
var altitude := 0.0
var altitude_above_ground := 0.0

var _surface: UnpWorldSurface
var _map: UnpWorldMap
var _terrain: UnpTerrainView
var _material: ShaderMaterial
var _globe: MeshInstance3D
var _globe_material: ShaderMaterial
var _clouds: CloudLayer
var _dim: ColorRect
var _view_distance := 150000.0
var _object_distance := 250.0
var _tiles_up_to := 150000.0   # above this altitude only the globe is drawn
var _loading := true
var _haze_reach := INF         # m: beyond this the air hides everything (fog, storms)
var _veil := -1.0                 # seconds the view has been veiled for zoomed detail; -1 = open
var _veil_wait := 0.0             # seconds a big load has been waiting while zooming in
var _collider_view := false       # F3: only what physics sees (ColliderView)
var _collider_ground: ShaderMaterial
var _shadow_reach := 0.0          # last height above the ground the sun's shadows were set for
var _last_zoom := 1.0
## What else pushes plants aside, as get_moving() has it: other players (SharedWorld).
var other_movers := PackedVector4Array()
var _push_marks: Array[Dictionary] = []
var _inside_ground := false       # the camera (photo mode) is under the ground's surface   # see _push_plants()
var _steady_for := 1.0            # seconds since the camera last was fast or high
var _last_place := Vector3.ZERO   # of the camera, in the scene
# The sea's depth around the camera, drawn on another thread.
var _depth_texture: ImageTexture
var _depth_at := Vector2(INF, INF)   # centre in world metres
var _depth_job := -1                 # WorkerThreadPool task
var _depth_image: Image              # written by that task
var _depth_next := Vector2.ZERO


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


## The pictures of the planet, for setup(). Takes a while; made on a worker.
static func make_pictures(map: UnpWorldMap) -> Dictionary:
	return {"net": _with_mipmaps(map.to_ground_image()), "unrolled": _with_mipmaps(map.to_unrolled_ground_image(map.get_resolution() * 2))}


## Call once, when the physics world's origin is near where the camera will be. `pictures`: those of
## make_pictures() and CloudLayer.make_pictures(), empty if nothing is drawn.
func setup(surface: UnpWorldSurface, map: UnpWorldMap, pictures: Dictionary) -> void:
	_surface = surface
	_map = map
	_material = MaterialLibrary.terrain()
	_terrain.material = _material
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_GRASS, ScatterMeshes.grass(), ScatterMeshes.grass(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SHRUB, ScatterMeshes.shrub(), ScatterMeshes.shrub(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SEAGRASS, ScatterMeshes.seagrass(), ScatterMeshes.seagrass(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_WEED, ScatterMeshes.weed(), ScatterMeshes.weed(true))
	for kind: int in [UnpTerrainView.SCATTER_SEAGRASS, UnpTerrainView.SCATTER_WEED]:
		_terrain.set_scatter_reach(kind, MaterialLibrary.WEED_REACH)
	for kind: int in _STONES:
		_terrain.set_scatter_mesh(kind, ScatterMeshes.stone(_STONES[kind]), ScatterMeshes.stone(_STONES[kind], true))
	# The planet's picture takes over where its pixels are about as fine as the tiles.
	_tiles_up_to = clampf(200.0 * map.get_side_m() / map.get_resolution(), 150000.0, 2500000.0)
	if not pictures.is_empty():
		_clouds = CloudLayer.new(pictures, map.get_side_m())
		_clouds.name = "Clouds"
		add_child(_clouds)
		_globe_material.set_shader_parameter(&"net_picture", pictures.net)
		_globe_material.set_shader_parameter(&"picture", pictures.unrolled)
		_globe_material.set_shader_parameter(&"net_side", map.get_side_m())
		_globe_material.set_shader_parameter(&"cloud_cover", _clouds.cover_texture)
		_globe_material.set_shader_parameter(&"net_weather", _clouds.whole_texture)
		_globe_material.set_shader_parameter(&"weather", _clouds.whole_unrolled_texture)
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
	var shadows := maxi(0, Settings.SHADOW_LEVELS.find(str(Settings.get_value("graphics", "shadows"))))
	var plants := {UnpTerrainView.SCATTER_GRASS: &"grass_shadow", UnpTerrainView.SCATTER_SHRUB: &"shrub_shadow"}
	for kind: int in plants:   # shrubs stand out further than grass
		var distance := PLANT_SHADOWS[shadows] * (1.0 if kind == UnpTerrainView.SCATTER_GRASS else 1.4)
		var material := MaterialLibrary.get_material(plants[kind]) as ShaderMaterial
		material.set_shader_parameter(&"shadow_distance", maxf(distance, 1.0))
		_terrain.set_scatter_shadow(kind, material, distance)
	for kind: int in _STONES:
		_terrain.set_scatter_shadow(kind, null, STONE_SHADOWS[shadows])
	if _clouds:
		_clouds.set_quality(maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality")))))


## False while the surroundings are still being built (the loading fade waits for this).
func is_loaded() -> bool:
	return not _loading


## How many pieces of the surroundings are still missing.
func get_missing() -> int:
	return _terrain.get_missing_count() + _terrain.get_missing_scatter_count()


## Distance (m) up to which the ground and the sea are drawn as tiles, if the planet isn't in the
## way. From high up it is at least enough to see what is below.
func view_distance() -> float:
	return minf(maxf(_view_distance, altitude * 3.0), _haze_reach)


## The same for buildings, vehicles and players.
func building_distance() -> float:
	return minf(view_distance(), BUILDINGS_UP_TO * zoom)


## The same for small things: plants, stones, later doors and people.
func object_distance() -> float:
	return _object_distance * zoom


## What the ground is like at a place on the flat plane: r rock, g sand, b snow, a cliff (0..1).
func ground_kind(x: float, z: float) -> Color:
	return _surface.get_materials(x, z) if _surface else Color()


func get_terrain() -> UnpTerrainView:
	return _terrain


## Bounced light is worked out from everything around the camera, again and again while that moves
## on. At flying speed and from high up that costs the most and shows the least.
func _pause_bounces(speed: float, delta: float) -> void:
	_steady_for = 0.0 if speed > BOUNCES_SPEED or altitude_above_ground > BOUNCES_HEIGHT else _steady_for + delta
	lighting.pause_bounces(_steady_for < 0.7)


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
	_pause_bounces(at.distance_to(_last_place) / maxf(delta, 0.001), delta)
	_last_place = at
	var place := physics_world.to_world(at)
	altitude = place[1]
	var ground_below := physics_world.get_height_above_ground(at)
	under_by = maxf(0.0, physics_world.get_water_level(at) - altitude)
	underwater = under_by > 0.0
	underwater = underwater and ground_below > -0.5   # inside the ground (photo mode) isn't in the sea
	var above_ground := maxf(0.0, ground_below)
	_inside_ground = ground_below < -0.5
	altitude_above_ground = above_ground
	# As far as the tallest mountain can rise above the horizon.
	camera.far = horizon_distance(altitude) + horizon_distance(TALLEST) + 1000.0
	camera.near = maxf(0.05, camera.far / 8e6)

	var half_height := tan(deg_to_rad(camera.fov) * 0.5)
	zoom = maxf(1.0, tan(deg_to_rad(NORMAL_FOV) * 0.5) / half_height)
	var size := get_viewport().get_visible_rect().size
	var half_angle := atan(half_height * Vector2(size.x / maxf(size.y, 1.0), 1.0).length())
	var detail_zoom := minf(zoom, MAX_DETAIL_ZOOM)
	var tiles := altitude < _tiles_up_to
	var budget := 50.0 if _loading else (VEIL_LOAD_MS if _veil >= 0.0 else (UPLOAD_MS if zoom < 1.2 else UPLOAD_ZOOMED_MS))
	var started := PerfStats.begin()
	if tiles:
		var objects := 0.0 if _collider_view else object_distance()
		_terrain.update_view(at, -camera.global_basis.z, physics_world.get_origin_x(), physics_world.get_origin_z(),
			above_ground, view_distance(), objects, object_distance() * CLEAR_WATER, detail_zoom, half_angle, budget)
	else:
		_terrain.hide_all()
	PerfStats.end(&"Ground and objects (loading)", started)
	PerfStats.count(&"Ground and objects (loading)", &"ground triangles", _terrain.get_triangle_count())
	PerfStats.count(&"Ground and objects (loading)", &"tiles", _terrain.get_drawn_count())
	PerfStats.count(&"Ground and objects (loading)", &"sea tiles", _terrain.get_sea_count())
	_material.set_shader_parameter(&"lod_range", _terrain.get_base_range(detail_zoom))
	if _collider_ground:
		_collider_ground.set_shader_parameter(&"lod_range", _terrain.get_base_range(detail_zoom))
	_reach_shadows(above_ground)
	var sea_range := _terrain.get_sea_base_range(detail_zoom)
	var water := MaterialLibrary.water()
	water.set_shader_parameter(&"lod_range", sea_range)
	water.set_shader_parameter(&"waves_to", object_distance())
	water.set_shader_parameter(&"far_from", object_distance())
	water.set_shader_parameter(&"far_to", object_distance() * CLEAR_WATER * 0.95)
	_measure_sea(place)
	(MaterialLibrary.get_material(&"water_far") as ShaderMaterial).set_shader_parameter(&"lod_range", sea_range)
	for material in MaterialLibrary.plants() + [MaterialLibrary.get_material(&"pebble")]:
		(material as ShaderMaterial).set_shader_parameter(&"fade_distance", object_distance())

	var missing := _terrain.get_missing_count() if tiles else 0
	if _loading and missing == 0 and _terrain.get_missing_scatter_count() == 0:
		_loading = false
	# Zooming in asks for finer ground and more objects at once. Rather than show them popping in,
	# the view fades softly while most of it loads (or a moment has passed), then fades back.
	var waiting := missing + _terrain.get_missing_scatter_count() * 0.25
	var zooming_in := minf(zoom, MAX_DETAIL_ZOOM) > minf(_last_zoom, MAX_DETAIL_ZOOM) + 0.001
	_last_zoom = zoom
	if _loading:
		_veil = -1.0
	elif _veil >= 0.0:
		_veil += delta
		if (waiting < 3.0 and not zooming_in) or _veil > VEIL_LONGEST:
			_veil = -1.0
	elif zooming_in and waiting > VEIL_FROM:
		# Only a big load that is still going after a moment: a small one just loads, unseen.
		_veil_wait += delta
		if _veil_wait > VEIL_AFTER:
			_veil = 0.0
			_veil_wait = 0.0
	else:
		_veil_wait = 0.0
	if _veil >= 0.0:
		_dim.color.a = move_toward(_dim.color.a, VEIL_DARKEST, delta * VEIL_IN)
	elif not _loading:
		_dim.color.a = move_toward(_dim.color.a, 0.0, delta * (VEIL_OUT if _dim.color.a < VEIL_DARKEST + 0.01 else 10.0))

	var upright := physics_world.get_upright(at)
	lighting.set_up_hint(upright.y)
	_set_air(at, place, above_ground)
	_show_planet(at, place, upright)
	if _clouds:
		started = PerfStats.begin()
		_clouds.update(camera, place, upright, weather, lighting, underwater or _collider_view or _inside_ground, delta)
		PerfStats.end(&"Clouds", started)
	_push_plants(at, delta)


## The collider view (F3): the ground in one flat colour, no sea, clouds, planet, grass or stones.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	if on and _collider_ground == null:
		_collider_ground = ShaderMaterial.new()
		_collider_ground.shader = preload("res://assets/shaders/collider.gdshader")
		_collider_ground.set_shader_parameter(&"ground", true)
		_collider_ground.set_shader_parameter(&"color", Color(0.42, 0.47, 0.4))
	_terrain.set_material(_collider_ground if on else _material)
	_terrain.set_sea_visible(not on)
	_terrain.set_scatter_visible(not on)   # plants and stones have no colliders
	# The globe goes too (_show_planet).


## The sun's shadows reach down to the ground from as high as the camera is, so what flies
## (the character, later vehicles) still throws its shadow; small things' shadows don't grow.
func _reach_shadows(above_ground: float) -> void:
	var height := snappedf(minf(above_ground, 1200.0), 10.0)
	if height != _shadow_reach:
		_shadow_reach = height
		lighting.set_shadow_reach_above(height)


## Keeps a picture of how deep the sea is around the camera: waves grow with the depth.
func _measure_sea(place: PackedFloat64Array) -> void:
	if _depth_job >= 0 and WorkerThreadPool.is_task_completed(_depth_job):
		WorkerThreadPool.wait_for_task_completion(_depth_job)
		_depth_job = -1
		_depth_at = _depth_next
		if _depth_texture == null:
			_depth_texture = ImageTexture.create_from_image(_depth_image)
			for material: ShaderMaterial in [MaterialLibrary.water(), MaterialLibrary.spray()]:
				material.set_shader_parameter(&"depth_map", _depth_texture)
		else:
			_depth_texture.update(_depth_image)
	var at := Vector2(snappedf(place[0], DEPTH_STEP), snappedf(place[2], DEPTH_STEP))
	if _depth_job < 0 and altitude < 5000.0 and (_depth_at.x == INF or at.distance_to(_depth_at) > DEPTH_SIZE * DEPTH_STEP * 0.12):
		_depth_next = at
		_depth_job = WorkerThreadPool.add_task(func() -> void: _depth_image = _surface.make_depths(at.x, at.y, DEPTH_STEP, DEPTH_SIZE),
			false, "Measure the sea")
	var centre := Vector3(_depth_at.x - physics_world.get_origin_x(), _depth_at.y - physics_world.get_origin_z(), DEPTH_SIZE * DEPTH_STEP)
	for material: ShaderMaterial in [MaterialLibrary.water(), MaterialLibrary.spray()]:
		material.set_shader_parameter(&"depth_place", centre if _depth_at.x != INF else Vector3(0.0, 0.0, 1.0))


func _exit_tree() -> void:
	if _depth_job >= 0:
		WorkerThreadPool.wait_for_task_completion(_depth_job)
		_depth_job = -1


## The air between the camera and everything: clear, or thick in fog and rain.
func _set_air(at: Vector3, place: PackedFloat64Array, above_ground: float) -> void:
	var rs := RenderingServer
	lighting.set_storm_level(weather.look.gloom())
	rs.global_shader_parameter_set(&"world_state", Vector4(weather.sea_time(), weather.look.sea(), lighting.shadow_strength(), lighting.direct_light()))
	var horizon := lighting.horizon_color
	rs.global_shader_parameter_set(&"world_view", Vector4(at.x, at.y, at.z, altitude))
	rs.global_shader_parameter_set(&"world_place",
		Vector4(place[0] - physics_world.get_origin_x(), above_ground, place[2] - physics_world.get_origin_z(), 1.0 if _inside_ground else 0.0))
	rs.global_shader_parameter_set(&"world_horizon_color", horizon)
	rs.global_shader_parameter_set(&"world_zenith_color", lighting.zenith_color)
	rs.global_shader_parameter_set(&"world_sun_direction", lighting.light_direction())
	rs.global_shader_parameter_set(&"world_sun_glow", lighting.sun_glow)
	var brightness := clampf((horizon.x + horizon.y + horizon.z) * 0.6, 0.02, 1.0)
	var water := Vector3(0.03, 0.17, 0.21) * brightness * exp(-under_by * 0.02)
	var north := _map.direction_at(Vector2(place[0], place[2]) / 1000.0).y
	rs.global_shader_parameter_set(&"world_under", under_by)
	rs.global_shader_parameter_set(&"world_warmth", 1.0 - smoothstep(0.3, 0.75, absf(north)))
	rs.global_shader_parameter_set(&"world_water_color", water)

	var bad := maxf(weather.look.rain * 0.8, fog)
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
	# In thick weather near the ground nothing far can be seen: don't build it. (Clear air never
	# hides the horizon, so then it is the view distance that counts.)
	var at_eye := density * exp(-maxf(altitude, 0.0) / height)
	_haze_reach = INF if bad < 0.4 or underwater else maxf(5.3 / maxf(at_eye, 1e-9), maxf(4000.0, _object_distance * 4.0))
	environment.fog_light_color = Color(horizon.x, horizon.y, horizon.z).linear_to_srgb()


func _show_planet(at: Vector3, place: PackedFloat64Array, upright: Basis) -> void:
	# From inside the ground it was a pale plane with cloud shadows on it.
	_globe.visible = not underwater and not _inside_ground and not _collider_view
	if not _globe.visible:
		return
	_globe.global_transform = Transform3D(upright, at)
	var horizon := atan2(horizon_distance(altitude), PLANET_RADIUS)
	_globe_material.set_shader_parameter(&"reach", minf(horizon * 1.02 + 0.02, 1.6))
	_globe_material.set_shader_parameter(&"even_rings", smoothstep(0.1, 0.9, horizon))
	var side := _map.get_side_m()
	_globe_material.set_shader_parameter(&"net_at", Vector2(fposmod(place[0] / side + 0.5, 2.0), fposmod(place[2] / side + 0.5, 2.0)))
	_globe_material.set_shader_parameter(&"from_space", smoothstep(_tiles_up_to, _tiles_up_to * 1.8, altitude))
	var clouds := smoothstep(CloudLayer.FADE_FROM, CloudLayer.FADE_TO, altitude)
	_globe_material.set_shader_parameter(&"clouds", clouds)
	if clouds <= 0.0:
		return
	var km := Vector2(place[0], place[2]) / 1000.0
	var up := _map.direction_at(km)
	var right := _map.right_at(km)
	_globe_material.set_shader_parameter(&"turn", Basis(right, up, right.cross(up)))
	_globe_material.set_shader_parameter(&"shrink", clampf(PI * 0.5 / horizon, 1.0, 40000.0 / _map.get_size_km()))
	_globe_material.set_shader_parameter(&"cloud_color", lighting.cloud_color.lerp(Vector3.ONE * 0.8, 0.6))
	if _clouds:
		_globe_material.set_shader_parameter(&"cloud_drift", _clouds.drift_at(weather.clock))


## Tells the plants what is moving through them.
## Plants give way to what moves through them, gradually, and spring back with a little bounce
## after it has gone. Each mover leaves marks where it has been: a mark presses the plants around
## it while the mover is on it, then lets go and swings out (PUSH_SPRING) and settles.
func _push_plants(at: Vector3, delta: float) -> void:
	var movers := physics_world.get_moving(at, PUSH_DISTANCE, MAX_PUSHERS)
	for other in other_movers:
		if Vector3(other.x, other.y, other.z).distance_to(at) < PUSH_DISTANCE:
			movers.append(other)
	for mark: Dictionary in _push_marks:
		mark.held = false
	for mover in movers:
		var place := Vector3(mover.x, mover.y, mover.z)
		var mark: Dictionary = {}
		for m: Dictionary in _push_marks:
			if m.released < 0.0 and (m.at as Vector3).distance_to(place) < maxf(0.5, mover.w * 0.6):
				mark = m
				break
		if mark.is_empty():
			mark = {"at": place, "radius": mover.w, "strength": 0.0, "released": -1.0}
			_push_marks.append(mark)
		mark.held = true
		mark.radius = mover.w
	var kept: Array[Dictionary] = []
	for mark: Dictionary in _push_marks:
		if mark.held:
			mark.strength = lerpf(mark.strength, 1.0, 1.0 - exp(-delta * PUSH_RISE))
		else:
			if mark.released < 0.0:
				mark.released = 0.0
				mark.from = mark.strength
			mark.released += delta
			var t: float = mark.released
			mark.strength = mark.from * exp(-t * PUSH_SETTLE) * cos(t * PUSH_SPRING)
			if t > 3.0:
				continue
		kept.append(mark)
	# Too many: the weakest go first.
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return absf(a.strength) > absf(b.strength))
	kept.resize(mini(kept.size(), MAX_PUSHERS))
	_push_marks = kept
	var pushers := PackedVector4Array()
	var strengths := PackedFloat32Array()
	for mark: Dictionary in _push_marks:
		var p: Vector3 = mark.at
		pushers.append(Vector4(p.x, p.y, p.z, mark.radius))
		strengths.append(mark.strength)
	var count := pushers.size()
	pushers.resize(MAX_PUSHERS)
	strengths.resize(MAX_PUSHERS)
	for material in MaterialLibrary.pushed():
		material.set_shader_parameter(&"pushers", pushers)
		material.set_shader_parameter(&"push_strength", strengths)
		material.set_shader_parameter(&"pusher_count", count)


func _shift_origin(around: Vector3) -> void:
	var place := physics_world.to_world(around)
	var x := roundi(place[0] / ORIGIN_STEP) * ORIGIN_STEP
	var z := roundi(place[2] / ORIGIN_STEP) * ORIGIN_STEP
	if x == physics_world.get_origin_x() and z == physics_world.get_origin_z():
		return
	var move := physics_world.set_origin(x, z, around)
	_last_place = move * _last_place
	for mark: Dictionary in _push_marks:
		mark.at = move * (mark.at as Vector3)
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
