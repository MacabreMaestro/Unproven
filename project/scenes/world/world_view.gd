class_name WorldView
extends Node3D
## Everything seen of the world from the current camera, whoever moves it (player or photo mode):
## the ground, the sea and the small things on it (C++ UnpTerrainView), the clouds, the air, and
## the planet as a whole. Runs after the cameras have moved each frame.
##
## From far to near: the map's picture on a sphere (globe.gdshader), always there; tiles of
## ground and sea up to the view distance, finer the nearer they are; plants and stones up to the
## object distance. From high up the mountains sink to nubs and the tiles turn into that same picture,
## which is all there is in space. All of it depends only on where the camera is.
##
## Higher still, the map is drawn larger and larger around the place under the camera, and then
## turns into the globe: the map once round the planet, as in the map editor (_show_planet). It only
## looks so: everything still moves over the endless map round a planet the Earth's size, so the
## place under the camera is always the one it is over, and one comes down where one aimed.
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
const GLOBE_LAYER := 1 << 19         # render layer of the globe only: what must not stop the rain (WeatherEffects)
const MAX_DETAIL_ZOOM := 2.0         # zooming further than this doesn't load finer ground
const ARRIVED := 300.0               # m: somewhere new can be seen once the ground below is in pieces this fine
const ARRIVE_LONGEST := 1.0          # seconds
const MIST_CLEARS := 3.0             # per second, after arriving
const TALLEST := 3600.0              # nothing on the planet stands higher (m)
const UNDER_MARGIN := 0.03           # m past the water's surface before the camera counts as in or out of it
# The ground's colours, as terrain.gdshader's defaults (for ground_color()).
const GRASS_COLOR := Color(0.2, 0.31, 0.12)
const GRASS_DRY_COLOR := Color(0.39, 0.39, 0.18)
const SAND_COLOR := Color(0.7, 0.62, 0.45)
const DESERT_COLOR := Color(0.76, 0.56, 0.34)
const SNOW_COLOR := Color(0.79, 0.83, 0.88)
const ROCK_COLOR := Color(0.4, 0.38, 0.36)
const DESERT_ROCK_COLOR := Color(0.55, 0.36, 0.24)
const LEAST_WORK_MS := 0.7           # time per frame for putting in what has been built
const MOST_WORK_MS := 4.0
const FIRST_WORK_MS := 50.0          # behind the loading screen
const LATE := 1.3                    # times the usual: a frame that took this long came late
const TILES_UP_TO := 140000.0        # above this altitude the tiles look like the globe: only that is drawn (world_common: seen_height)
const SHRINK_FROM := 300000.0       # from higher up the planet is drawn nearer and smaller (world_common: space_shrink)
# Going up, the endless map fades into the air and the globe comes out of it (_show_globe):
const VEIL_FROM := 20000.0           # altitudes over which the air thickens to a veil, ...
const VEIL_THICK := Vector2(70000.0, 110000.0)   # ... lies thickest, ...
const VEIL_GONE := 400000.0          # ... and thins out again
const VEIL_MOST := 0.94              # how much of the ground it hides at most
const MAP_GONE := Vector2(30000.0, 85000.0)      # altitudes over which the map fades out
const GLOBE_IN := Vector2(65000.0, 110000.0)     # and over which the globe fades in
const CARRIED_FROM := 60000.0        # above this the globe and the sky turn with the camera's flight (see _carry_globe) ...
const TRUE_BELOW := 30000.0          # ... and below this again with the map under it
const JUMP := 50000.0                # m in one frame: the camera was put somewhere else
## What one looks into under water.
const WATER_COLORS := {&"sea": Vector3(0.03, 0.17, 0.21), &"lake": Vector3(0.03, 0.15, 0.16), &"river": Vector3(0.06, 0.17, 0.15),
	&"oasis": Vector3(0.17, 0.115, 0.05)}
const EFFECTS_UP_TO := 2500.0        # m above the ground: from there no contact shadow or reflection can be seen
const ABOVE_WEATHER := Vector2(4000.0, 12000.0)   # altitudes between which storms are left below
const AIR_HEIGHT := 8000.0           # m, as in world_common.gdshaderinc
const CLEAR_AIR := 1.0 / 150000.0    # share of the view lost per metre at sea level
const WATER_HAZE := 3.0 / 70.0         # share of the view lost per metre
const WATER_MURK := {&"sea": 1.0, &"lake": 1.0, &"river": 1.5, &"oasis": 22.0}   # times that: an arm's length or two in mud
const MAX_PUSHERS := 16              # as in plant.gdshaderinc
const PUSH_DISTANCE := 60.0
const PUSH_RISE := 5.0               # how quickly plants give way (per second)
const PUSH_SETTLE := 2.2             # how quickly they come to rest after
const PUSH_SPRING := 7.0             # radians per second of their swing back
const CLEAR_WATER := 2.5             # times the object distance up to which you see into the sea
const WAVES_REACH := 2500.0          # m out to which waves are drawn, at least
const DEPTH_SIZE := 320              # pixels of the picture of the sea's depth: 5 km across, as far as waves are drawn
const DEPTH_STEP := 16.0             # metres between them
const SHORE_SIZE := 448              # the same for how far it is to the shore: 900 m across
const SHORE_STEP := 2.0
const SHORE_UP_TO := 600.0           # m of altitude from where waves running up a beach can be made out
const _STONES := {
	UnpTerrainView.SCATTER_ROUND_STONE: ScatterMeshes.Stone.ROUND, UnpTerrainView.SCATTER_FLAT_STONE: ScatterMeshes.Stone.FLAT,
	UnpTerrainView.SCATTER_TALL_STONE: ScatterMeshes.Stone.TALL, UnpTerrainView.SCATTER_POINTED_STONE: ScatterMeshes.Stone.POINTED,
}
## How far plants and stones throw shadows (m), per Settings.SHADOW_LEVELS.
const PLANT_SHADOWS: Array[float] = [0.0, 30.0, 70.0, 160.0]
const STONE_SHADOWS: Array[float] = [0.0, 60.0, 140.0, 280.0]

const BARE_STONE := 0.65           # of the ground's colour that is rock's: no footprints from here on

@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig
@export var weather: Weather

## How much larger than normal things look (1 = not zoomed).
var zoom := 1.0
## Whether the camera is under water.
var underwater := false
## How far it is under the surface, of the sea or a lake (m).
var _water_kind := &"sea"         # what the camera is in or over
var _humidity := 0.0              # how much rainforest air is round the camera (LightingRig.set_humidity)
var under_by := 0.0
## Height (as `altitude`) of the water's surface around the camera, -1e6 if there is none: the sea's
## over land that is not below it, a lake's or river's over them.
var water_top := -1e6
## Altitude of the camera above the sea (m).
var altitude := 0.0
var altitude_above_ground := 0.0
var still := false                # the vehicle editor is open: what moves by itself in the shaders stays where it is
var _still_time := 0.0

var _surface: UnpWorldSurface
var _map: UnpWorldMap
var _terrain: UnpTerrainView
var _material: ShaderMaterial
var _globe: MeshInstance3D
var _globe_material: ShaderMaterial
var _globe_job := -1                 # WorkerThreadPool task drawing the globe's picture
var _globe_image: Image              # written by it
var _globe_ready := false
## Where the camera is over the globe, and which way is along the map there (x): the map's own
## direction_at() and right_at() near the ground, carried along by the camera's flight above (see
## _carry_globe). The globe, the sun, the moon and the stars all go by these.
var globe_up := Vector3.UP
var globe_right := Vector3.RIGHT
var _globe_place := Vector2(INF, INF)   # km on the map, last frame
var _globe_offset := Quaternion.IDENTITY   # from the map's place to where the flight has carried it, on the globe
var _clouds: CloudLayer
var _waterline := Waterline.new()
var _mist: ColorRect                 # over the view when it has just come somewhere new
var _view_distance := 150000.0
var _object_distance := 250.0
var _loading := true
var _haze_reach := INF         # m: beyond this the air hides everything (fog, storms)
var _opened := false              # everything has been there once: no loading screen any more
var _arriving := -1.0             # seconds since the camera came somewhere else altogether; -1 = long ago
var _usual_frame := 0.016         # seconds
var _collider_view := false       # F3: only what physics sees (ColliderView)
var _collider_ground: ShaderMaterial
var _collider_rocks: MeshInstance3D
var _rocks_shown := PackedVector3Array()
var _shadow_reach := 0.0          # last height above the ground the sun's shadows were set for
## Milliseconds per frame for putting finished ground, plants, trees and water into the scene, a piece
## at a time. Less when frames come late, more when there is time to spare.
var work_ms := FIRST_WORK_MS
## What else pushes plants aside, as get_moving() has it: other players (SharedWorld).
var other_movers := PackedVector4Array()
var _push_marks: Array[Dictionary] = []   # see _push_plants()
var _inside_ground := false       # the camera (photo mode) is under the ground's surface
var _last_place := Vector3.ZERO   # of the camera, in the scene
# Of the sea around the camera, see _measure_sea().
var _depths: MeasuredPicture
var _shore: MeasuredPicture


func _ready() -> void:
	add_child(_waterline)
	process_priority = 100
	get_tree().process_frame.connect(_keep_near_origin)
	_terrain = UnpTerrainView.new()
	_terrain.name = "Terrain"
	add_child(_terrain)
	_build_globe()
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	_mist = ColorRect.new()
	_mist.color = Color(0, 0, 0, 0)
	_mist.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mist.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_mist)
	_read_settings()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_settings()
			if key == "ground_detail" and _surface:
				_show_surface())


## The picture of the planet, for setup(). Takes a while; made on a worker.
static func make_pictures(map: UnpWorldMap) -> Dictionary:
	return {"net": _with_mipmaps(map.to_ground_image())}


## Call once, when the physics world's origin is near where the camera will be. `pictures`: those of
## make_pictures() and CloudLayer.make_pictures(), empty if nothing is drawn.
## The world's surface (null until setup()).
func surface() -> UnpWorldSurface:
	return _surface


func setup(surface: UnpWorldSurface, map: UnpWorldMap, pictures: Dictionary) -> void:
	_surface = surface
	_map = map
	_material = MaterialLibrary.terrain()
	_depths = MeasuredPicture.new(surface.make_depths, DEPTH_STEP, DEPTH_SIZE, [MaterialLibrary.water(), MaterialLibrary.spray()], &"depth_map", &"depth_place")
	_shore = MeasuredPicture.new(surface.make_shore, SHORE_STEP, SHORE_SIZE, [MaterialLibrary.water(), MaterialLibrary.spray(), _material], &"shore_map", &"shore_place")
	_terrain.material = _material
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_GRASS, ScatterMeshes.grass(), ScatterMeshes.grass(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SHRUB, ScatterMeshes.shrub(), ScatterMeshes.shrub(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SEAGRASS, ScatterMeshes.seagrass(), ScatterMeshes.seagrass(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_WEED, ScatterMeshes.weed(), ScatterMeshes.weed(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_LONG_GRASS, ScatterMeshes.long_grass(), ScatterMeshes.long_grass(true))
	_terrain.set_scatter_mesh(UnpTerrainView.SCATTER_SMALL_FERN, ScatterMeshes.small_fern(), ScatterMeshes.small_fern(true))
	for kind: int in [UnpTerrainView.SCATTER_SEAGRASS, UnpTerrainView.SCATTER_LONG_GRASS, UnpTerrainView.SCATTER_WEED]:
		_terrain.set_scatter_reach(kind, MaterialLibrary.WEED_REACH)
	_terrain.set_scatter_reach(UnpTerrainView.SCATTER_SMALL_FERN, MaterialLibrary.FERN_REACH)
	for kind: int in _STONES:
		_terrain.set_scatter_mesh(kind, ScatterMeshes.stone(_STONES[kind]), ScatterMeshes.stone(_STONES[kind], true))
	if not pictures.is_empty():
		_clouds = CloudLayer.new(pictures, map.get_side_m())
		_clouds.name = "Clouds"
		add_child(_clouds)
		for material: ShaderMaterial in [_globe_material, _material]:
			material.set_shader_parameter(&"net_picture", pictures.net)
			material.set_shader_parameter(&"net_side", map.get_side_m())
		# Only needed from far out: drawn meanwhile, not behind the loading screen.
		var width := mini(map.get_resolution() * 2, 4096)
		_globe_job = WorkerThreadPool.add_task(func() -> void:
			var image := map.to_ground_globe(width)
			image.generate_mipmaps()
			_globe_image = image, false, "Draw the globe")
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
	_terrain.set_sea(maxi(16, cells), MaterialLibrary.water(), MaterialLibrary.get_material(&"water_far"))   # as coarse as the ground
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


## The same for small things: plants, stones, later doors and people.
func object_distance() -> float:
	return _object_distance * zoom


## Metres out to which the sea's waves are drawn (beyond, it is flat).
func _waves_reach() -> float:
	return maxf(object_distance() * CLEAR_WATER, WAVES_REACH * minf(zoom, 2.0))


## What the ground is like at a place on the flat plane: r rock, g sand, b snow, a cliff (0..1).
func ground_kind(x: float, z: float) -> Color:
	return _surface.get_materials(x, z) if _surface else Color()


## Whether the ground there is drawn as bare stone (terrain.gdshader: `rock`): where it is, it takes
## no footprints and feet sound on it. Each triangle has one look, that of its square's first corner.
func is_bare_stone(x: float, z: float) -> bool:
	if _surface == null:
		return false
	const CELL := 4.0   # kGroundCell
	var corner := Vector2(floorf(x / CELL), floorf(z / CELL)) * CELL
	var kind := _surface.get_materials(corner.x, corner.y)
	var height := _surface.get_height(x, z)
	# Along the triangle this place is on.
	var step_x := 0.1 if x - corner.x < CELL * 0.5 else -0.1
	var step_z := 0.1 if z - corner.y < CELL * 0.5 else -0.1
	var slope := Vector2((_surface.get_height(x + step_x, z) - height) / step_x, (_surface.get_height(x, z + step_z) - height) / step_z)
	var up := 1.0 / sqrt(1.0 + slope.length_squared())
	var rock := maxf(kind.r, 1.0 - smoothstep(0.55, 0.75, up))
	rock *= 1.0 - 0.6 * smoothstep(0.86, 0.97, up) * (1.0 - kind.a)
	if height > 900.0 + 4000.0 * kind.g and up > 0.7:   # the snow of the tops lies on it
		return false
	return rock > BARE_STONE and not (kind.b > 0.5 and up > 0.7)


## Roughly the colour the ground is drawn with at a place in the world (as terrain.gdshader paints
## it, without the fine patterns): grass, desert, arctic snow and ice, beach sand, snow caps, rock.
## For what is kicked up from it.
func ground_color(x: float, z: float) -> Color:
	if _surface == null:
		return GroundKick.SOIL
	var kind := _surface.get_materials(x, z)
	var height := _surface.get_height(x, z)
	var color := GRASS_COLOR.lerp(GRASS_DRY_COLOR, 0.4).lerp(DESERT_COLOR, kind.g).lerp(SNOW_COLOR, kind.b)
	var beach := (1.0 - smoothstep(2.2, 4.2, height)) * (1.0 - kind.a) * (1.0 - 0.8 * kind.b)
	color = color.lerp(SAND_COLOR, beach)
	color = color.lerp(ROCK_COLOR.lerp(DESERT_ROCK_COLOR, kind.g), kind.r)
	var snow_line := 900.0 + 4000.0 * kind.g
	color = color.lerp(SNOW_COLOR, smoothstep(snow_line, snow_line + 250.0, height))
	return color


func get_terrain() -> UnpTerrainView:
	return _terrain


## The view split along the water's surface while it crosses the camera's lens. The surface's tilt
## comes from the water level a little to either side (the waves).
func _show_waterline(camera: Camera3D, at: Vector3, up: Vector3, below_surface: float, water: bool) -> void:
	if not water or absf(below_surface) > 1.0 or _collider_view:
		_waterline.visible = false
		return
	var side := camera.global_basis.x - up * camera.global_basis.x.dot(up)
	side = side.normalized() if side.length_squared() > 1e-6 else up.cross(Vector3.FORWARD).normalized()
	var ahead := up.cross(side)
	var level := physics_world.get_water_level(at)
	var normal := up
	var across := physics_world.get_water_level(at + side * 0.5)
	var along := physics_world.get_water_level(at + ahead * 0.5)
	if across > -1e5 and along > -1e5:
		normal = (up - side * (across - level) * 2.0 - ahead * (along - level) * 2.0).normalized()
	var density: float = WATER_HAZE * WATER_MURK[_water_kind]
	var color: Vector3 = WATER_COLORS[_water_kind] * clampf((lighting.horizon_color.x + lighting.horizon_color.y + lighting.horizon_color.z) * 0.6, 0.004, 1.0)
	_waterline.show_for(camera, below_surface, normal, up, underwater, density, color)


## Distance to the horizon, over the sea, from this altitude.
static func horizon_distance(eye: float) -> float:
	var h := maxf(eye, 0.0)
	return sqrt(h * (2.0 * PLANET_RADIUS + h))


## Before anything else in a frame, so everything in it goes by the same origin.
func _keep_near_origin() -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or _surface == null:
		return
	var at := camera.global_position
	if Vector2(at.x, at.z).length() > maxf(SHIFT_BEYOND, physics_world.get_altitude(at) * 0.1):
		_shift_origin(at)


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or _surface == null:
		return
	var at := camera.global_position
	if at.distance_to(_last_place) > maxf(2000.0, altitude * 0.5):   # somewhere else altogether
		_loading = true
		_arriving = 0.0
	_last_place = at
	var place := physics_world.to_world(at)
	altitude = place[1]
	var ground_below := physics_world.get_height_above_ground(at)
	var water_here := physics_world.get_water(at)
	var below_surface := float(water_here.get("level", -1e6)) - altitude
	under_by = maxf(0.0, below_surface)
	var ground_height := altitude - ground_below
	water_top = float(water_here.level) if water_here.has("level") else (0.0 if ground_height > -2.0 else -1e6)
	_water_kind = &"oasis" if water_here.get("muddy", false) else water_here.get("kind", &"sea")
	# Under water once all of the camera's lens is (Waterline draws the part of the view below the
	# surface until then), with a little either way so that it doesn't flicker in and out.
	var up := physics_world.get_upright(at).y
	var lens := Waterline.reach(camera, up).x
	underwater = below_surface > lens + (UNDER_MARGIN * 0.3 if underwater else UNDER_MARGIN)
	underwater = underwater and ground_below > -0.5   # inside the ground (photo mode) isn't in the sea
	_show_waterline(camera, at, up, below_surface, water_here.has("level") and ground_below > -0.5)
	var above_ground := maxf(0.0, ground_below)
	_inside_ground = ground_below < -0.5
	altitude_above_ground = above_ground
	# As far as the tallest mountain can rise above the horizon.
	camera.far = (horizon_distance(altitude) + horizon_distance(TALLEST) + 1000.0) * minf(1.0, SHRINK_FROM / maxf(altitude, 1.0))
	camera.near = maxf(0.05, camera.far / 8e6)

	var half_height := tan(deg_to_rad(camera.fov) * 0.5)
	zoom = maxf(1.0, tan(deg_to_rad(NORMAL_FOV) * 0.5) / half_height)
	var size := get_viewport().get_visible_rect().size
	var half_angle := atan(half_height * Vector2(size.x / maxf(size.y, 1.0), 1.0).length())
	var detail_zoom := minf(zoom, MAX_DETAIL_ZOOM)
	var tiles := altitude < TILES_UP_TO
	_plan_work(delta)
	var started := PerfStats.begin()
	if tiles:
		var objects := 0.0 if _collider_view else object_distance()
		_terrain.update_view(at, -camera.global_basis.z, physics_world.get_origin_x(), physics_world.get_origin_z(),
			above_ground, view_distance(), objects, _waves_reach(), detail_zoom, half_angle, work_ms)
	else:
		_terrain.hide_all()
	PerfStats.end(&"Ground and objects (loading)", started)
	PerfStats.count(&"Ground and objects (loading)", &"ground triangles", _terrain.get_triangle_count())
	PerfStats.count(&"Ground and objects (loading)", &"tiles", _terrain.get_drawn_count())
	PerfStats.count(&"Ground and objects (loading)", &"sea tiles", _terrain.get_sea_count())
	_material.set_shader_parameter(&"lod_range", _terrain.get_base_range(detail_zoom))
	if _collider_view:
		_collider_ground.set_shader_parameter(&"lod_range", _terrain.get_base_range(detail_zoom))
		var solid := physics_world.get_ground_tiles().slice(0, 64)
		_collider_ground.set_shader_parameter(&"solid_count", solid.size())
		solid.resize(64)
		_collider_ground.set_shader_parameter(&"solid", solid)
		_show_solid_rocks()
	_reach_shadows(above_ground)
	var sea_range := _terrain.get_sea_base_range(detail_zoom)
	var water := MaterialLibrary.water()
	water.set_shader_parameter(&"lod_range", sea_range)
	water.set_shader_parameter(&"waves_to", _waves_reach() * 0.95)
	water.set_shader_parameter(&"far_from", object_distance())
	water.set_shader_parameter(&"far_to", object_distance() * CLEAR_WATER * 0.95)
	_measure_sea(place)
	(MaterialLibrary.get_material(&"water_far") as ShaderMaterial).set_shader_parameter(&"lod_range", sea_range)
	for material in MaterialLibrary.plants() + [MaterialLibrary.get_material(&"pebble")]:
		(material as ShaderMaterial).set_shader_parameter(&"fade_distance", object_distance())
	var ferns := MaterialLibrary.get_material(&"small_fern") as ShaderMaterial
	ferns.set_shader_parameter(&"fade_distance", minf(object_distance(), MaterialLibrary.FERN_REACH))

	var missing := _terrain.get_missing_count() if tiles else 0
	if _loading and missing == 0 and _terrain.get_missing_scatter_count() == 0:
		_loading = false
	_opened = _opened or not _loading
	_show_arrival(delta, tiles)

	var upright := physics_world.get_upright(at)
	lighting.set_up_hint(upright.y)
	_set_air(at, place, above_ground)
	_show_planet(at, upright, place)
	if _clouds:
		started = PerfStats.begin()
		_clouds.update(camera, place, upright, weather, lighting, underwater or _collider_view or _inside_ground, delta)
		PerfStats.end(&"Clouds", started)
	_push_plants(at, delta)


## Nothing is put into the scene at the cost of a smooth picture.
func _plan_work(delta: float) -> void:
	if not _opened:
		work_ms = FIRST_WORK_MS
		return
	if delta > _usual_frame * LATE:
		work_ms *= 0.7
	else:
		work_ms += 0.05
	work_ms = clampf(work_ms, LEAST_WORK_MS, MOST_WORK_MS)
	_usual_frame = lerpf(_usual_frame, minf(delta, 0.1), 0.05)


## For the first moments somewhere else there is nothing but a coarse picture of the ground: they
## pass in mist, which then clears while everything else comes up.
func _show_arrival(delta: float, tiles: bool) -> void:
	if not tiles:   # nothing to build: nothing to hide
		_arriving = -1.0
		_mist.color.a = 0.0
	if not _opened or _arriving < 0.0:
		_mist.color.a = move_toward(_mist.color.a, 0.0, delta * MIST_CLEARS)
		return
	_arriving += delta
	var width := _terrain.get_width_below()
	if not tiles or altitude_above_ground > 5000.0 or (width > 0.0 and width <= maxf(ARRIVED, altitude_above_ground)) or _arriving > ARRIVE_LONGEST:
		_arriving = -1.0
	var color := lighting.horizon_color
	_mist.color = Color(color.x, color.y, color.z).clamp().linear_to_srgb()


## The collider view (F3): the ground in one flat colour, no sea, clouds, planet, grass or stones.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	if on and _collider_ground == null:
		_collider_ground = ShaderMaterial.new()
		_collider_ground.shader = preload("res://assets/shaders/collider.gdshader")
		_collider_ground.set_shader_parameter(&"ground", true)
		_collider_ground.set_shader_parameter(&"color", Color(0.2, 0.22, 0.24))
		_collider_ground.set_shader_parameter(&"solid_side", float(physics_world.get_ground_tile_size()))
	_terrain.set_material(_collider_ground if on else _material)
	_terrain.set_sea_visible(not on)
	_terrain.set_scatter_visible(not on)   # plants and stones have no colliders
	if _collider_rocks != null:
		_collider_rocks.visible = on
	# The globe goes too (_show_planet).


## Collider view: the big rocks that are solid now are ground, in its colour and with their real shape.
func _show_solid_rocks() -> void:
	var faces := physics_world.get_solid_rocks()
	if faces == _rocks_shown:
		return
	_rocks_shown = faces
	if _collider_rocks == null:
		_collider_rocks = MeshInstance3D.new()
		var flat := ShaderMaterial.new()
		flat.shader = _collider_ground.shader
		flat.set_shader_parameter(&"color", Color(0.55, 0.72, 0.5))   # collider.gdshader: solid_color
		_collider_rocks.material_override = flat
		add_child(_collider_rocks)
	var mesh := ArrayMesh.new()
	if not faces.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = faces
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_collider_rocks.mesh = mesh


## The sun's shadows reach down to the ground from as high as the camera is, so what flies
## (the character, later vehicles) still throws its shadow; small things' shadows don't grow.
func _reach_shadows(above_ground: float) -> void:
	var height := snappedf(minf(above_ground, 1200.0), 10.0)
	if height != _shadow_reach:
		_shadow_reach = height
		lighting.set_shadow_reach_above(height)


## Keeps pictures of the sea around the camera: how deep it is (waves grow with the depth), and closer
## by how far it is to the shore (waves roll in along it).
func _measure_sea(place: PackedFloat64Array) -> void:
	var at := Vector2(place[0], place[2])
	var origin := Vector2(physics_world.get_origin_x(), physics_world.get_origin_z())
	_depths.follow(at, origin, altitude < 5000.0)
	_shore.follow(at, origin, altitude < SHORE_UP_TO)


func _exit_tree() -> void:
	for picture: MeasuredPicture in [_depths, _shore]:
		if picture:
			picture.finish()
	if _globe_job >= 0:
		WorkerThreadPool.wait_for_task_completion(_globe_job)
	_globe_job = -1
	RenderingServer.global_shader_parameter_set(&"world_globe", Vector4(1.0, 1.0, 0.0, 0.0))


## The air between the camera and everything: clear, or thick in fog and rain.
func _set_air(at: Vector3, place: PackedFloat64Array, above_ground: float) -> void:
	var rs := RenderingServer
	lighting.set_storm_level(weather.look.gloom() * (1.0 - smoothstep(ABOVE_WEATHER.x, ABOVE_WEATHER.y, altitude)))
	lighting.set_depth(under_by)
	lighting.set_screen_effects(above_ground < EFFECTS_UP_TO)
	var damp := _map.get_rainforest(Vector2(place[0], place[2]) / 1000.0) * (1.0 - smoothstep(60.0, 400.0, above_ground))
	_humidity = move_toward(_humidity, damp, get_process_delta_time() * 0.2)   # it changes over a few seconds
	lighting.set_humidity(_humidity)
	rs.global_shader_parameter_set(&"world_state", Vector4(_still_time if still else weather.sea_time(), maxf(weather.sea_state, 0.0), lighting.shadow_strength(), lighting.direct_light()))
	var horizon := lighting.horizon_color
	rs.global_shader_parameter_set(&"world_view", Vector4(at.x, at.y, at.z, altitude))
	rs.global_shader_parameter_set(&"world_place",
		Vector4(place[0] - physics_world.get_origin_x(), above_ground, place[2] - physics_world.get_origin_z(), 1.0 if _inside_ground else 0.0))
	rs.global_shader_parameter_set(&"world_sun_direction", lighting.light_direction())
	var brightness := clampf((horizon.x + horizon.y + horizon.z) * 0.6, 0.004, 1.0)
	var water: Vector3 = WATER_COLORS[_water_kind] * brightness * exp(-under_by * 0.035)   # darker the deeper (world_common: water_light)
	var north := _map.direction_at(Vector2(place[0], place[2]) / 1000.0).y
	rs.global_shader_parameter_set(&"world_under", under_by)
	rs.global_shader_parameter_set(&"world_ticks", Time.get_ticks_msec() * 0.001)
	rs.global_shader_parameter_set(&"world_warmth", 1.0 - smoothstep(0.3, 0.75, absf(north)))
	rs.global_shader_parameter_set(&"world_water_color", water)

	# The air of fine weather, all round the planet. Rain and fog are only where they are: they are
	# drawn with the clouds (clouds_on_screen.gdshader). In fog the sky, its stars and the moon go too.
	var density := CLEAR_AIR
	var height := AIR_HEIGHT
	if underwater:
		density = WATER_HAZE * WATER_MURK[_water_kind]
		horizon = water
	rs.global_shader_parameter_set(&"world_haze", Vector4(density, height, 1.0 if underwater else 1.0 - lighting.sun_fogged, 1.0 if underwater else 0.0))
	# The same for objects without a shader of their own.
	var environment := lighting.environment
	environment.fog_density = density if underwater else density * exp(-maxf(altitude, 0.0) / height)
	# In the middle of heavy rain nothing far can be seen: don't build it.
	var rain := weather.look.rain if altitude < CloudLayer.RAIN_FROM else 0.0
	_haze_reach = INF if rain < 0.6 or underwater else maxf(lerpf(30000.0, 9000.0, (rain - 0.6) / 0.4), _object_distance * 4.0)
	environment.fog_light_color = Color(horizon.x, horizon.y, horizon.z).linear_to_srgb()


func _show_planet(at: Vector3, upright: Basis, place: PackedFloat64Array) -> void:
	var side := _map.get_side_m()
	var origin := Vector2(fposmod(physics_world.get_origin_x() / side + 0.5, 2.0), fposmod(physics_world.get_origin_z() / side + 0.5, 2.0))
	for material: ShaderMaterial in [_globe_material, _material]:
		material.set_shader_parameter(&"net_at", origin)
	_grow_map(place)
	# From inside the ground it was a pale plane with cloud shadows on it.
	_globe.visible = not underwater and not _inside_ground and not _collider_view
	if not _globe.visible:
		return
	_globe.global_transform = Transform3D(upright, at)
	var horizon := atan2(horizon_distance(altitude), PLANET_RADIUS)
	_globe_material.set_shader_parameter(&"reach", minf(horizon * 1.02 + 0.02, 1.6))
	_globe_material.set_shader_parameter(&"even_rings", smoothstep(0.1, 0.9, horizon))


## The endless map near the ground, the globe from space, and between them a veil of air that hides
## the one going and the other coming (world_globe in world_common.gdshaderinc). The map can't simply
## turn into the globe: a world 400 km round wrapped once round a planet the Earth's size is drawn a
## hundred times larger than its ground, and anything moving between the two pictures sweeps across
## the view. So each stays as it is and only fades, the map out and the globe in, where the veil is
## thick. The globe lies where the planet is, the size it is, the place under the camera on top.
func _grow_map(place: PackedFloat64Array) -> void:
	if _globe_job >= 0 and WorkerThreadPool.is_task_completed(_globe_job):
		WorkerThreadPool.wait_for_task_completion(_globe_job)
		_globe_job = -1
		_globe_material.set_shader_parameter(&"globe_picture", ImageTexture.create_from_image(_globe_image))
		_globe_image = null
		_globe_ready = true
	_carry_globe(place)
	var veil := VEIL_MOST * _log_step(VEIL_FROM, VEIL_THICK.x, altitude) * (1.0 - _log_step(VEIL_THICK.y, VEIL_GONE, altitude))
	var map_share := 1.0 - _log_step(MAP_GONE.x, MAP_GONE.y, altitude)
	var globe := _log_step(GLOBE_IN.x, GLOBE_IN.y, altitude) if _globe_ready else 0.0
	var rs := RenderingServer
	rs.global_shader_parameter_set(&"world_globe", Vector4(map_share, 1.0, globe, veil))
	rs.global_shader_parameter_set(&"world_globe_turn", Basis(globe_right, globe_up, globe_right.cross(globe_up)))


## Whether globe_up and globe_right are known (they are from the first frame drawn on).
func globe_carried() -> bool:
	return _globe_place.x != INF


## Near the ground the globe is the map under the camera. In space it would spin: a craft going
## round a planet the Earth's size passes over a small world a hundred times on the way, and the sun
## would rise and set as often. So above CARRIED_FROM the place on the globe is carried along with
## the camera, as far round the planet as it has gone; coming down it is brought back to the map's
## own under the veil (by TRUE_BELOW), before the ground shows again.
func _carry_globe(place: PackedFloat64Array) -> void:
	var km := Vector2(place[0], place[2]) / 1000.0
	var true_up := _map.direction_at(km)
	var true_right := _map.right_at(km)
	var truth := Basis(true_right, true_up, true_right.cross(true_up)).orthonormalized()
	var moved := (km - _globe_place) * 1000.0
	var last := _globe_place
	_globe_place = km
	if last.x == INF or altitude <= TRUE_BELOW:
		_globe_offset = Quaternion.IDENTITY
	elif altitude < CARRIED_FROM:
		# Between: part of the way from the map's place to where the flight has carried it, all of
		# it by TRUE_BELOW, so coming down the sky turns back evenly while the veil hides the ground.
		pass
	elif moved.length() > JUMP and _map.direction_at(last).dot(true_up) < 0.9999:
		_globe_offset = Quaternion.IDENTITY   # put somewhere else altogether
	else:
		# Round the planet by the way it went (x along the map, z down it), as far as it went. Over
		# the map's edge into a copy turned round, the map's ways reverse: so does `right`.
		var right := globe_right
		var up := globe_up
		if moved.length() > JUMP:
			right = -right if _map.right_at(last).dot(true_right) < 0.0 else right
		else:
			var toward := right * moved.x + right.cross(up) * moved.y
			var angle := moved.length() / PLANET_RADIUS
			var axis := up.cross(toward).normalized()
			if angle > 0.0 and axis.is_normalized():
				up = up.rotated(axis, angle).normalized()
				right = right.rotated(axis, angle)
		right = (right - up * right.dot(up)).normalized()
		_globe_offset = Quaternion((Basis(right, up, right.cross(up)) * truth.inverse()).orthonormalized())
	var share := _log_step(TRUE_BELOW, CARRIED_FROM, altitude)
	var seen := Basis(Quaternion.IDENTITY.slerp(_globe_offset, share)) * truth
	globe_right = seen.x.normalized()
	globe_up = seen.y.normalized()


## 0 up to `from`, 1 from `to`, smoothly by doublings in between.
static func _log_step(from: float, to: float, value: float) -> float:
	return smoothstep(0.0, 1.0, log(maxf(value, 1.0) / from) / log(to / from))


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
	_globe.layers = GLOBE_LAYER
	_globe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_globe.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_globe)


## Holds the waves, the water and everything else that moves by itself in the shaders where they are
## (the vehicle editor draws the world only when something changes). The weather goes on.
func set_still(on: bool) -> void:
	if on and not still:
		_still_time = weather.sea_time()
	still = on
