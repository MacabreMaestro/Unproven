class_name WeatherEffects
extends Node3D
## What the weather does close to the camera: rain, and dust or snow blown along the ground (GPU
## particles in a box that goes with the camera, see drifting_particles.gdshader; they stop at
## roofs via a height-field collider that follows the camera), spray off the waves, wet ground and
## plants bending in the wind. All of it goes by the weather there (Weather.look); clouds and
## distant rain are CloudLayer's, lightning is Lightning's.
##
## Rain comes in three layers and dust in two: ordinary drops, for the rain fewer and larger ones up to
## three times as far away, each standing for several, and many more tiny faint ones that look
## like the rain further away (each the smaller and slower the further it is from the camera), so
## it seems to go on into the distance without drawing it. Dust and snow keep to the ground and are
## blown over hills (a small picture of the ground around the camera, _update_ground_map). Zooming
## draws the same particles further along the view (streak.gdshader), so a magnified view is just
## as full and as calm as the normal one.
##
## Drops that land splash there for a moment (RainSplashes), and the water shaders draw rings where they fall on water and dull what it mirrors
## (the global `world_rain`).
##
## Under water, in whatever kind, the same boxes hold dark specks that drift with the current and
## sink slowly to the bottom, so swimming feels like moving.
##
## The wind shows as faint white streaks going with it, longer, wider, clearer and more of them the
## harder it blows; in a breeze they fade away, and below about 3 km/h there are none. They hang in
## the air around the camera, as many at every height: near the ground their box is lifted so that
## little of it is under the ground, and none are under water.
##
## Bugs hover over lakes and rivers and in the woods (Bugs), unless it blows or rains.
##
## Quality: the number of particles (QUALITY_SHARE), and no spray or dust on the lowest setting.

const RAIN_SPEED := 9.0             # m/s, falling
const RAIN_COLOR := Color(0.7, 0.76, 0.84, 0.34)
const SPLASH_COLOR := Color(0.8, 0.86, 0.92, 0.6)
const RAIN_SHINE := 2.6             # times as bright as the sky: drops gather its light. As bright as the clouds they couldn't be seen
const SAND_COLOR := Color(0.8, 0.68, 0.5, 0.75)
const SNOW_COLOR := Color(0.95, 0.97, 1.0, 0.75)
const DUST_COLOR := Color(0.62, 0.58, 0.5, 0.3)
const WIND_COLOR := Color(1.0, 1.0, 1.0, 0.085)
const WIND_FROM := 0.85             # m/s (about 3 km/h): no streaks in less wind
const WIND_LIFT := 12.0             # m: the wind's box is lifted by up to this much near the ground
enum Grain { STREAK, ON_GROUND, FLOATING }
const SPECK_COLOR := Color(0.035, 0.05, 0.045, 0.38)
const SPECK_DRIFT := Vector3(0.1, -0.09, 0.06)   # m/s: they sink; the flow of a river comes on top
## name: amount, half size of the box, streak length, width, colour's alpha share, near fade, what
## they are, metres after which a particle seems twice as far away (0: never)
const LAYERS := {
	"rain": [22000, Vector3(20, 14, 20), 0.6, 0.014, 1.0, 0.6, Grain.STREAK, 0.0],
	"rain_fine": [40000, Vector3(14, 10, 14), 0.24, 0.005, 0.6, 0.3, Grain.STREAK, 7.0],
	"rain_far": [15000, Vector3(60, 30, 60), 1.1, 0.035, 0.85, 4.0, Grain.STREAK, 0.0],
	"dust": [3000, Vector3(26, 4, 26), 0.3, 0.06, 1.0, 0.6, Grain.ON_GROUND, 0.0],
	"dust_fine": [5000, Vector3(16, 4, 16), 0.1, 0.022, 0.8, 0.3, Grain.ON_GROUND, 7.0],
	"wind": [320, Vector3(50, 25, 50), 14.0, 0.25, 1.0, 5.0, Grain.STREAK, 0.0],
	"specks": [3200, Vector3(11, 8, 11), 0.02, 0.03, 1.0, 0.25, Grain.FLOATING, 0.0],
	"specks_fine": [6000, Vector3(8, 6, 8), 0.01, 0.015, 0.75, 0.12, Grain.FLOATING, 5.0],
}
const QUALITY_SHARE: Array[float] = [0.3, 0.55, 0.8, 1.0]   # of the particles, per Settings.QUALITY_TIERS
const GROUND_SAMPLES := 32          # the ground picture for dust: samples across
const GROUND_ROWS_EACH_FRAME := 8   # made a few rows at a time
const SPRAY_AMOUNT := 900          # at the worst; fewer in a lesser wind (amount_ratio)
const SPRAY_FROM := 0.4             # sea_state: from here on, when the whitecaps are many (water.gdshader)
const SPRAY_COLOR := Color(0.72, 0.77, 0.8, 0.3)   # lit by the sky
const SPRAY_REACH := 80.0           # m
const BOLT_SECONDS := 0.28
const BREEZE := Vector2(1.3, 0.55)  # m/s, even on a calm day
const GUST_REPEAT := 256.0          # metres after which the gusts' pattern repeats (plant.gdshaderinc)
const WAVE_LENGTH := 38.0           # metres, as in plant.gdshaderinc
const CLOUD_BASE := 1500.0          # rain thins out above the clouds' undersides, up into them
const CLOUD_TOP := 3300.0           # as in cloud_cover.gdshaderinc

@export var weather: Weather
@export var view: WorldView
@export var physics_world: UnpPhysicsWorld
@export var lighting: LightingRig

## name -> [GPUParticles3D, its process ShaderMaterial, its draw ShaderMaterial]
var _layers := {}
var _collider: GPUParticlesCollisionHeightField3D
var _ground_kind := Color()      # what the ground near the camera is (UnpWorldSurface.get_materials)
var _ground_checked_at := Vector3.INF
var _spray: GPUParticles3D
var _leaves: FallingLeaves
var _splashes: RainSplashes
var _bugs: Bugs
var _effects := true   # Settings graphics.effects
var _wetness := 0.0
var _shown_wetness := 0.0         # what buildings and roads were last told
var _frozen := false              # photo mode or the vehicle editor
var _photo_frozen := false
var _still := false
var _zoom_view := [Vector3.ZERO, Vector3.FORWARD, 1.0]   # eye, forward, zoom: kept while frozen (streak.gdshader)
var _breeze := BREEZE             # follows the wind smoothly, for the plants
var _gust_offset := Vector2.ZERO  # how far the gusts have rolled
var _wave := Vector4(1.0, 0.0, 0.0, 0.0)   # see _roll_waves()
var _wave_seen := PackedFloat64Array()      # where the camera was then (to_world)
var _quality_scale := 1.0
var _lowest := false
# The ground picture for dust and snow (see _update_ground_map).
var _ground_image := Image.create_empty(GROUND_SAMPLES, GROUND_SAMPLES, false, Image.FORMAT_RF)
var _ground_texture: ImageTexture
var _ground_row := -1               # row being made; -1: none
var _ground_making := {}            # place, basis, span of the picture being made
var _ground_live := {}              # and of the one in use


func _ready() -> void:
	_build_layers()
	_build_spray()
	_leaves = FallingLeaves.new()
	add_child(_leaves)
	_splashes = RainSplashes.new()
	_splashes.physics_world = physics_world
	add_child(_splashes)
	_bugs = Bugs.new()
	add_child(_bugs)
	_read_quality()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_quality())


## What rain lands on besides solid things: the trees' leaves and the stones on the ground.
func set_ground_cover(forests: Forests, scatter: UnpTerrainView) -> void:
	_splashes.forests = forests
	_splashes.scatter = scatter


## Every particle system here, for ShaderWarmup.
func all_particles() -> Array[GPUParticles3D]:
	var out: Array[GPUParticles3D] = [_spray, _leaves]
	for layer: String in _layers:
		out.append(_layers[layer][0])
	return out


func _read_quality() -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))
	_quality_scale = QUALITY_SHARE[tier]
	_lowest = tier == 0
	_effects = bool(Settings.get_value("graphics", "effects"))


func _build_layers() -> void:
	for layer: String in LAYERS:
		var spec: Array = LAYERS[layer]
		var process := ShaderMaterial.new()
		process.shader = preload("res://assets/shaders/drifting_particles.gdshader")
		process.set_shader_parameter(&"half_size", spec[1])
		process.set_shader_parameter(&"length_", spec[2])
		process.set_shader_parameter(&"far_after", spec[7])
		var draw := ShaderMaterial.new()
		draw.shader = preload("res://assets/shaders/streak.gdshader")
		draw.set_shader_parameter(&"width", spec[3])
		draw.set_shader_parameter(&"near_fade", spec[5])
		draw.set_shader_parameter(&"round_", 0.0 if spec[6] == Grain.STREAK else 1.0)
		draw.set_shader_parameter(&"hugs_ground", 1.0 if spec[6] == Grain.ON_GROUND else 0.0)
		draw.render_priority = 101   # after the clouds (CloudLayer), which would be drawn over them
		var quad := QuadMesh.new()
		quad.size = Vector2.ONE
		quad.material = draw
		var particles := GPUParticles3D.new()
		particles.name = layer.to_pascal_case()
		particles.amount = spec[0]
		particles.lifetime = 20.0
		particles.randomness = 1.0
		particles.preprocess = 0.5
		particles.local_coords = false
		particles.process_material = process
		particles.draw_pass_1 = quad
		particles.collision_base_size = 0.05
		var reach: Vector3 = spec[1] * 1.5
		reach = Vector3.ONE * maxf(reach.x, reach.y) * 30.0   # drawn further away when zooming
		particles.visibility_aabb = AABB(-reach, reach * 2.0)
		particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		particles.amount_ratio = 0.0
		particles.emitting = false
		add_child(particles)
		_layers[layer] = [particles, process, draw]

	# Rain and dust stop on roofs and terrain: a height-field snapshot that follows the camera.
	_collider = GPUParticlesCollisionHeightField3D.new()
	_collider.name = "RainCollider"
	_collider.size = Vector3(40, 90, 40)   # over the tallest trees, or it would rain under them
	_collider.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_256
	_collider.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_ALWAYS
	_collider.follow_camera_enabled = true
	# Not grass and stones (UnpTerrainView's layer 2): drops land on the ground. Not the globe, which
	# lies around the camera in a shader of its own.
	_collider.heightfield_mask = 0xFFFFF & ~2 & ~WorldView.GLOBE_LAYER
	add_child(_collider)


func _build_spray() -> void:
	var drop := QuadMesh.new()
	drop.size = Vector2.ONE
	# Its own copy: lit by the sky, and none right before the eyes, where a drop would be a blot.
	var look := MaterialLibrary.get_material(&"mist").duplicate() as StandardMaterial3D
	look.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	look.distance_fade_min_distance = 3.0
	look.distance_fade_max_distance = 10.0
	drop.material = look
	_spray = GPUParticles3D.new()
	_spray.name = "Spray"
	_spray.amount = SPRAY_AMOUNT
	_spray.lifetime = 1.3
	_spray.process_material = MaterialLibrary.spray()
	_spray.draw_pass_1 = drop
	_spray.local_coords = false
	_spray.top_level = true   # the shader places drops in the scene
	_spray.visibility_aabb = AABB(Vector3.ONE * -5000.0, Vector3.ONE * 10000.0)
	_spray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_spray.emitting = false
	MaterialLibrary.spray().set_shader_parameter(&"reach", SPRAY_REACH)
	add_child(_spray)


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var started := PerfStats.begin()
	_drive_all(camera, delta)
	PerfStats.end(&"Rain, dust and spray", started)
	if PerfStats.enabled:
		var drawn := 0.0
		for layer: String in _layers:
			var particles: GPUParticles3D = _layers[layer][0]
			drawn += particles.amount * particles.amount_ratio if particles.emitting else 0.0
		PerfStats.count(&"Rain, dust and spray", &"particles", drawn + (SPRAY_AMOUNT * _spray.amount_ratio if _spray.emitting else 0.0))


func _drive_all(camera: Camera3D, delta: float) -> void:
	var look := weather.look
	var place := physics_world.to_world(camera.global_position)
	var wind := look.wind * UnpWeather.gust(place[0], place[2], weather.clock)
	var upright := physics_world.get_upright(camera.global_position)
	if not _frozen:
		_zoom_view = [camera.global_position, -camera.global_basis.z, view.zoom]
	var zoom: float = _zoom_view[2]
	var sky := lighting.cloud_color / 0.62 if lighting else Vector3.ONE
	var shown := not view.underwater

	# Rain: falls straight down in still air and slants with the wind, the same way whichever way
	# the camera looks.
	var fall := upright * Vector3(wind.x * 0.45, -RAIN_SPEED, wind.y * 0.45)
	# A downpour has two and a half times as many drops as before; light rain about as many.
	var rain := smoothstep(0.02, 0.9, look.rain)
	rain *= lerpf(0.4, 1.0, rain) * _quality_scale if shown else 0.0
	# Up in the clouds it gets less and less: the heavier the rain, the higher it reaches.
	rain *= 1.0 - smoothstep(CLOUD_BASE, CLOUD_BASE + maxf((CLOUD_TOP - CLOUD_BASE) * 0.8 * look.rain, 1.0), view.altitude)
	var wet_light := (sky * lerpf(1.0, RAIN_SHINE, smoothstep(0.1, 0.6, look.rain))).max(Vector3.ONE * 0.09)   # at night a glint
	RenderingServer.global_shader_parameter_set(&"world_rain", rain / maxf(_quality_scale, 0.01))   # whatever the quality
	var splash_light := wet_light * 0.85   # as bright as the drops themselves
	_splashes.update(camera, upright, fall, rain if _effects and not _lowest else 0.0, zoom,
			Color(SPLASH_COLOR.r * splash_light.x, SPLASH_COLOR.g * splash_light.y, SPLASH_COLOR.b * splash_light.z, SPLASH_COLOR.a), _frozen, delta)
	for layer: String in ["rain", "rain_fine", "rain_far"]:
		(_layers[layer][1] as ShaderMaterial).set_shader_parameter(&"floor_", view.water_top - view.altitude)   # none into the water
		(_layers[layer][1] as ShaderMaterial).set_shader_parameter(&"floor_fade", 0.15)
		_drive(layer, camera, upright, fall, rain, RAIN_COLOR, wet_light, zoom, 0.0, 0.0)

	# Dust or snow along the ground in the wind: none in a breeze, plenty in a gale, and the
	# stronger the wind the higher it is blown.
	if camera.global_position.distance_to(_ground_checked_at) > 25.0:
		_ground_checked_at = camera.global_position
		_ground_kind = view.ground_kind(place[0], place[2])
	var speed := wind.length()
	var loose := maxf(0.25, maxf(_ground_kind.g, _ground_kind.b))   # sand and snow blow most
	var dry := 1.0 - smoothstep(0.03, 0.2, look.rain)   # rain lays the dust, and hides the wind's streaks
	var dust := smoothstep(6.0, 18.0, speed) * loose * _quality_scale * dry
	if not shown or _lowest or not _effects or view.altitude_above_ground > 40.0:
		dust = 0.0
	var color := DUST_COLOR.lerp(SAND_COLOR, _ground_kind.g).lerp(SNOW_COLOR, _ground_kind.b)
	# A little slower than the wind; in a light wind it hugs the ground, in a gale it is blown up.
	var blow := upright * Vector3(wind.x * 0.8, -0.25 - 0.35 * _ground_kind.b, wind.y * 0.8)
	# The wind's streaks, in the air around the camera.
	var streaks := smoothstep(WIND_FROM, 6.0, speed) * lerpf(0.5, 1.0, _quality_scale) * dry
	if not shown or _lowest or not _effects:
		streaks = 0.0
	var stretch := lerpf(0.25, 1.0, smoothstep(WIND_FROM, 20.0, speed))
	var clear := smoothstep(WIND_FROM, 12.0, speed)   # in a breeze faint, in a gale as WIND_COLOR
	if dust > 0.01:
		_update_ground_map(camera.global_position, upright, zoom)
	for layer: String in ["dust", "dust_fine"]:
		_drive(layer, camera, upright, blow, dust, color, sky, zoom, 0.9 + speed * 0.06, lerpf(0.08, 0.6, smoothstep(10.0, 28.0, speed)))
	var air := upright * Vector3(wind.x, 0.0, wind.y)
	var lift := clampf(WIND_LIFT - view.altitude_above_ground, 0.0, WIND_LIFT)
	(_layers["wind"][1] as ShaderMaterial).set_shader_parameter(&"length_", float(LAYERS["wind"][2]) * stretch)
	(_layers["wind"][1] as ShaderMaterial).set_shader_parameter(&"floor_", view.water_top - view.altitude - lift)
	(_layers["wind"][2] as ShaderMaterial).set_shader_parameter(&"width", float(LAYERS["wind"][3]) * lerpf(0.4, 1.0, clear))
	var wind_color := Color(WIND_COLOR, WIND_COLOR.a * lerpf(0.15, 1.0, clear))
	_drive("wind", camera, upright, air, streaks, wind_color, sky, zoom, 0.8, 0.0, lift)
	# What floats in the water, up to its surface.
	var specks := 0.0 if shown or not _effects else lerpf(0.5, 1.0, _quality_scale)
	var flow: Vector2 = physics_world.get_water(camera.global_position).get("flow", Vector2.ZERO) if specks > 0.0 else Vector2.ZERO
	for layer: String in ["specks", "specks_fine"]:
		(_layers[layer][1] as ShaderMaterial).set_shader_parameter(&"ceiling_", view.under_by - 0.05)
		_drive(layer, camera, upright, upright * (SPECK_DRIFT + Vector3(flow.x, 0.0, flow.y)), specks, SPECK_COLOR, sky, zoom, 0.1, 0.0)
	_collider.visible = rain > 0.01 or dust > 0.01   # it costs a pass of its own
	# It follows the camera across by itself, not up and down: kept at its height (in steps, so it
	# isn't drawn anew for every small rise), or the ground and roofs would be out of its box
	# anywhere but near the sea.
	_collider.global_position.y = snappedf(camera.global_position.y, 4.0)

	_spray.emitting = weather.sea_state > SPRAY_FROM and view.altitude < SPRAY_REACH and not view.underwater and not _lowest and _effects
	# The higher the waves and the stronger the wind, the more is torn off them.
	_spray.amount_ratio = lerpf(0.12, 1.0, smoothstep(SPRAY_FROM, 1.0, weather.sea_state))
	var drop_look := (_spray.draw_pass_1 as QuadMesh).material as StandardMaterial3D
	drop_look.albedo_color = Color(SPRAY_COLOR.r * sky.x, SPRAY_COLOR.g * sky.y, SPRAY_COLOR.b * sky.z, SPRAY_COLOR.a)
	if view.surface() and _leaves._surface == null:
		_leaves.setup(view.surface(), physics_world)
		_bugs.setup(view.surface(), physics_world)
	if not _frozen:   # frozen, they hang where they are
		_leaves.update(camera, _breeze, view.altitude_above_ground, _effects and not _lowest and not view.underwater, delta)
	# Bugs stay out of wind and rain: from a fresh breeze or a shower on, hardly any are about.
	var calm := (1.0 - 0.95 * smoothstep(3.0, 9.0, look.wind.length())) * (1.0 - 0.95 * smoothstep(0.04, 0.3, look.rain))
	_bugs.update(camera, zoom, view.altitude_above_ground, calm, lighting.night() if lighting else 0.0, _effects and not _lowest and not view.underwater, _frozen, delta)
	MaterialLibrary.spray().set_shader_parameter(&"wind", wind)

	var raining := look.rain > 0.08
	_wetness = move_toward(_wetness, 1.0 if raining else 0.0, delta * (0.08 * look.rain if raining else 0.01))
	MaterialLibrary.terrain().set_shader_parameter(&"wetness", _wetness)
	if _wetness != _shown_wetness:
		_shown_wetness = _wetness
		for material in MaterialLibrary.structures():
			material.set_shader_parameter(&"wetness", _wetness)
	physics_world.set_ground_wetness(_wetness)
	if not _frozen:
		var blowing := look.wind if look.wind.length() > BREEZE.length() else BREEZE
		_breeze = _breeze.lerp(blowing, 1.0 - exp(-delta * 1.5))
		_gust_offset = (_gust_offset + _breeze * delta).posmod(GUST_REPEAT)
	_roll_waves(place, 0.0 if _frozen else delta)
	for material in MaterialLibrary.plants() + MaterialLibrary.trees():
		material.set_shader_parameter(&"wind", _breeze)
		material.set_shader_parameter(&"gust_offset", _gust_offset)
		material.set_shader_parameter(&"wave", _wave)


## How wet the rain has made the ground, 0..1.
func wetness() -> float:
	return _wetness


## The waves of wind that roll over fields and woods (plant.gdshaderinc). They are counted from the
## camera, so that a change of the wind's direction turns them around it and nothing far away jumps;
## what the camera moves is taken back out, so they stay where they are in the world.
func _roll_waves(place: PackedFloat64Array, delta: float) -> void:
	var speed := _breeze.length()
	var along := _breeze / maxf(speed, 0.01)
	var moved := Vector2.ZERO
	if not _wave_seen.is_empty():
		moved = Vector2(place[0] - _wave_seen[0], place[2] - _wave_seen[2])
	_wave_seen = place
	if moved.length() > 500.0:   # somewhere else altogether
		moved = Vector2.ZERO
	var rolled := (2.0 + speed * 0.8) * delta - moved.dot(along)
	_wave = Vector4(along.x, along.y, fposmod(_wave.z + rolled * TAU / WAVE_LENGTH, TAU), 1.0 - exp(-speed * 0.1))


## Moves a layer's box to the camera and sets how much of it there is and how it moves.
## `rise` 0: the whole box; otherwise the share of its height it reaches, from the bottom.
func _drive(layer: String, camera: Camera3D, upright: Basis, velocity: Vector3, amount: float, color: Color,
		sky: Vector3, zoom: float, swirl: float, rise: float, lift := 0.0) -> void:
	var parts: Array = _layers[layer]
	var particles: GPUParticles3D = parts[0]
	var on := amount > 0.01
	particles.amount_ratio = amount
	if particles.emitting != on:
		particles.emitting = on
		particles.visible = on   # those in the air live on for a while
		if on:
			particles.restart()
	if not on:
		return
	var centre := camera.global_position + upright.y * lift   # `lift` metres up: less of the box in the ground
	particles.global_position = camera.global_position
	var process: ShaderMaterial = parts[1]
	process.set_shader_parameter(&"centre", centre)
	process.set_shader_parameter(&"shown", amount * particles.amount)
	process.set_shader_parameter(&"box_basis", upright)
	process.set_shader_parameter(&"velocity", velocity)
	process.set_shader_parameter(&"swirl", swirl)
	process.set_shader_parameter(&"rise", rise)
	process.set_shader_parameter(&"spread", 0.3 if rise > 0.0 else 0.12)
	process.set_shader_parameter(&"frozen", 1.0 if _frozen else 0.0)
	var draw: ShaderMaterial = parts[2]
	var lit := Color(color.r * sky.x, color.g * sky.y, color.b * sky.z, color.a * LAYERS[layer][4])
	draw.set_shader_parameter(&"tint", lit)
	draw.set_shader_parameter(&"zoom", maxf(zoom, 1.0))
	draw.set_shader_parameter(&"zoom_eye", _zoom_view[0])
	draw.set_shader_parameter(&"zoom_forward", _zoom_view[1])
	if rise > 0.0:
		draw.set_shader_parameter(&"box_centre", centre)
		draw.set_shader_parameter(&"box_basis", upright)
		for material: ShaderMaterial in [process, draw]:
			_give_ground(material, centre, upright)


## The ground picture's place, as the shaders want it (particle_ground.gdshaderinc).
func _give_ground(material: ShaderMaterial, centre: Vector3, upright: Basis) -> void:
	if _ground_live.is_empty():
		material.set_shader_parameter(&"ground_known", 0.0)
		return
	var offset: Vector3 = (_ground_live.place as Vector3) - centre
	material.set_shader_parameter(&"ground_map", _ground_texture)
	material.set_shader_parameter(&"ground_centre", Vector3(offset.dot(upright.x), offset.dot(upright.y), offset.dot(upright.z)))
	material.set_shader_parameter(&"ground_span", _ground_live.span)
	material.set_shader_parameter(&"ground_known", 1.0)


## Keeps a small picture of the ground around the camera for dust and snow: how far below the
## camera it is, in the camera's own up and across (so it has the bend of the world in it). It
## covers what the dust is drawn over, zoomed in or not, and is made again a few rows a frame
## when the camera has gone some way or zoomed.
func _update_ground_map(camera_at: Vector3, upright: Basis, zoom: float) -> void:
	var half: Vector3 = LAYERS["dust"][1]
	# In steps of twice as far, a step ahead of the zoom: zooming in further finds the ground
	# already known, instead of dust and snow sinking into hills until the picture catches up.
	var span := half.x * 3.0 * pow(2.0, ceilf(log(maxf(zoom, 1.0) * 1.3) / log(2.0)))
	var rows := GROUND_ROWS_EACH_FRAME
	if _ground_row < 0:
		var resized: bool = _ground_live.is_empty() or not is_equal_approx(span, float(_ground_live.span))
		var stale: bool = resized or camera_at.distance_to(_ground_live.place) > _ground_live.span / 8.0
		if not stale:
			return
		_ground_making = {"place": camera_at, "basis": upright, "span": span}
		_ground_row = 0
		if resized:
			rows = GROUND_SAMPLES   # all at once (about a thousand heights, under a millisecond)
	var place: Vector3 = _ground_making.place
	var basis: Basis = _ground_making.basis
	var step: float = _ground_making.span / GROUND_SAMPLES
	for j in range(_ground_row, mini(_ground_row + rows, GROUND_SAMPLES)):
		for i in GROUND_SAMPLES:
			var at := place + basis * Vector3((i + 0.5) * step - _ground_making.span * 0.5, 0.0, (j + 0.5) * step - _ground_making.span * 0.5)
			# Any water counts as ground: it is blown over the surface, not along the bottom.
			var altitude := physics_world.get_altitude(at)
			var above := minf(physics_world.get_height_above_ground(at), altitude - maxf(physics_world.get_water_level(at), 0.0))
			_ground_image.set_pixel(i, j, Color(-above, 0.0, 0.0))
	_ground_row += rows
	if _ground_row >= GROUND_SAMPLES:
		_ground_row = -1
		if _ground_texture == null:
			_ground_texture = ImageTexture.create_from_image(_ground_image)
		else:
			_ground_texture.update(_ground_image)
		_ground_live = _ground_making


## Stops rain, dust and the gusts in mid-air (photo mode). The camera can still move through them.
func set_frozen(on: bool) -> void:
	_photo_frozen = on
	_freeze()


## The same while the vehicle editor is open, so that its picture of the world stays as it is.
func set_still(on: bool) -> void:
	_still = on
	_freeze()


func _freeze() -> void:
	_frozen = _photo_frozen or _still
	_spray.speed_scale = 0.0 if _frozen else 1.0
	_leaves.speed_scale = 0.0 if _frozen else 1.0   # leaves hang in the air


## The scene's origin moved (WorldView.origin_shifted): start everything again around the camera.
func shift(move: Transform3D) -> void:
	_zoom_view[0] = move * (_zoom_view[0] as Vector3)
	_ground_live = {}
	_ground_row = -1
	for layer: String in _layers:
		(_layers[layer][0] as GPUParticles3D).restart()
	_spray.restart()
	_splashes.clear()
	_bugs.shift()
