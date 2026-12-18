class_name WeatherEffects
extends Node3D
## What the weather does close to the camera: rain, and dust or snow blown along the ground (GPU
## particles in a box that goes with the camera, see drifting_particles.gdshader; they stop at
## roofs via a height-field collider that follows the camera), spray off the waves, wet ground and
## plants bending in the wind. All of it goes by the weather there (Weather.look); clouds and
## distant rain are CloudLayer's, lightning is Lightning's.
##
## Rain and dust come in two layers each: ordinary drops, and many more tiny faint ones close by
## that look like the rain further away, so it seems to go on into the distance without drawing it.

const RAIN_SPEED := 9.0             # m/s, falling
const RAIN_COLOR := Color(0.7, 0.76, 0.84, 0.3)
const SAND_COLOR := Color(0.8, 0.68, 0.5, 0.75)
const SNOW_COLOR := Color(0.95, 0.97, 1.0, 0.75)
const DUST_COLOR := Color(0.62, 0.58, 0.5, 0.3)
## name: amount, half size of the box, streak length, width, colour's alpha share, near fade, dots
const LAYERS := {
	"rain": [5000, Vector3(14, 12, 14), 0.55, 0.012, 1.0, 0.6, false],
	"rain_fine": [9000, Vector3(6, 6, 6), 0.2, 0.0035, 0.55, 0.3, false],
	"dust": [2500, Vector3(18, 9, 18), 0.35, 0.07, 1.0, 0.6, true],
	"dust_fine": [3500, Vector3(7, 9, 7), 0.12, 0.025, 0.8, 0.3, true],
}
const SPRAY_AMOUNT := 400
const SPRAY_REACH := 80.0           # m
const BOLT_SECONDS := 0.28
const BREEZE := Vector2(1.3, 0.55)  # m/s, even on a calm day
const GUST_REPEAT := 256.0          # metres after which the gusts' pattern repeats (plant.gdshaderinc)
const CLOUD_BASE := 1500.0          # no rain above the clouds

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
var _wetness := 0.0
var _frozen := false
var _breeze := BREEZE             # follows the wind smoothly, for the plants
var _gust_offset := Vector2.ZERO  # how far the gusts have rolled
var _quality_scale := 1.0


func _ready() -> void:
	_build_layers()
	_build_spray()
	_read_quality()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_quality())


func _read_quality() -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))
	_quality_scale = [0.3, 0.55, 0.8, 1.0][tier]


func _build_layers() -> void:
	for layer: String in LAYERS:
		var spec: Array = LAYERS[layer]
		var process := ShaderMaterial.new()
		process.shader = preload("res://assets/shaders/drifting_particles.gdshader")
		process.set_shader_parameter(&"half_size", spec[1])
		process.set_shader_parameter(&"length_", spec[2])
		var draw := ShaderMaterial.new()
		draw.shader = preload("res://assets/shaders/streak.gdshader")
		draw.set_shader_parameter(&"width", spec[3])
		draw.set_shader_parameter(&"near_fade", spec[5])
		draw.set_shader_parameter(&"round_", 1.0 if spec[6] else 0.0)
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
		particles.visibility_aabb = AABB(-reach, reach * 2.0)
		particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		particles.amount_ratio = 0.0
		particles.emitting = false
		add_child(particles)
		_layers[layer] = [particles, process, draw]

	# Rain and dust stop on roofs and terrain: a height-field snapshot that follows the camera.
	_collider = GPUParticlesCollisionHeightField3D.new()
	_collider.name = "RainCollider"
	_collider.size = Vector3(40, 40, 40)
	_collider.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_256
	_collider.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_ALWAYS
	_collider.follow_camera_enabled = true
	add_child(_collider)


func _build_spray() -> void:
	var drop := QuadMesh.new()
	drop.size = Vector2.ONE
	drop.material = MaterialLibrary.get_material(&"mist")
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
	var look := weather.look
	var place := physics_world.to_world(camera.global_position)
	var wind := look.wind * UnpWeather.gust(place[0], place[2], weather.clock)
	var upright := physics_world.get_upright(camera.global_position)
	var zoom := view.zoom
	var sky := lighting.cloud_color / 0.62 if lighting else Vector3.ONE
	var shown := not view.underwater

	# Rain: falls straight down in still air and slants with the wind, the same way whichever way
	# the camera looks.
	var fall := upright * Vector3(wind.x * 0.45, -RAIN_SPEED, wind.y * 0.45)
	var rain := smoothstep(0.02, 0.9, look.rain) * _quality_scale if shown and view.altitude < CLOUD_BASE else 0.0
	for layer: String in ["rain", "rain_fine"]:
		_drive(layer, camera, upright, fall, rain, RAIN_COLOR, sky, zoom, 0.0, 0.0)

	# Dust or snow along the ground in the wind: none in a breeze, plenty in a gale, and the
	# stronger the wind the higher it is blown.
	if camera.global_position.distance_to(_ground_checked_at) > 25.0:
		_ground_checked_at = camera.global_position
		_ground_kind = view.ground_kind(place[0], place[2])
	var speed := wind.length()
	var loose := maxf(0.25, maxf(_ground_kind.g, _ground_kind.b))   # sand and snow blow most
	var dust := smoothstep(6.0, 18.0, speed) * loose * _quality_scale
	if not shown or view.altitude_above_ground > 40.0 or rain > 0.3:
		dust = 0.0
	var color := DUST_COLOR.lerp(SAND_COLOR, _ground_kind.g).lerp(SNOW_COLOR, _ground_kind.b)
	var blow := upright * Vector3(wind.x, -0.6 - 0.8 * _ground_kind.b, wind.y)
	for layer: String in ["dust", "dust_fine"]:
		_drive(layer, camera, upright, blow, dust, color, sky, zoom, 1.2 + speed * 0.08, lerpf(0.1, 0.6, smoothstep(8.0, 26.0, speed)))
	_collider.visible = rain > 0.01 or dust > 0.01   # it costs a pass of its own

	_spray.emitting = look.sea() > 0.35 and view.altitude < SPRAY_REACH and not view.underwater
	MaterialLibrary.spray().set_shader_parameter(&"wind", wind)

	var raining := look.rain > 0.08
	_wetness = move_toward(_wetness, 1.0 if raining else 0.0, delta * (0.08 * look.rain if raining else 0.01))
	MaterialLibrary.terrain().set_shader_parameter(&"wetness", _wetness)
	if not _frozen:
		var blowing := look.wind if look.wind.length() > BREEZE.length() else BREEZE
		_breeze = _breeze.lerp(blowing, 1.0 - exp(-delta * 1.5))
		_gust_offset = (_gust_offset + _breeze * delta).posmod(GUST_REPEAT)
	for material in MaterialLibrary.plants():
		material.set_shader_parameter(&"wind", _breeze)
		material.set_shader_parameter(&"gust_offset", _gust_offset)


## Moves a layer's box to the camera and sets how much of it there is and how it moves.
## `rise` 0: the whole box; otherwise the share of its height it reaches, from the bottom.
func _drive(layer: String, camera: Camera3D, upright: Basis, velocity: Vector3, amount: float, color: Color,
		sky: Vector3, zoom: float, swirl: float, rise: float) -> void:
	var parts: Array = _layers[layer]
	var particles: GPUParticles3D = parts[0]
	var on := amount > 0.01
	particles.amount_ratio = amount
	if particles.emitting != on:
		particles.emitting = on
		if on:
			particles.restart()
	if not on:
		return
	var half: Vector3 = LAYERS[layer][1]
	var centre := camera.global_position
	if rise > 0.0:   # the box stands on the ground under the camera
		centre -= upright.y * (minf(view.altitude_above_ground, 40.0) + 0.3 - half.y)
	particles.global_position = camera.global_position
	var process: ShaderMaterial = parts[1]
	process.set_shader_parameter(&"centre", centre)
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


## Stops rain, dust and the gusts in mid-air (photo mode). The camera can still move through them.
func set_frozen(on: bool) -> void:
	_frozen = on
	_spray.speed_scale = 0.0 if on else 1.0


## The scene's origin moved (WorldView.origin_shifted): start everything again around the camera.
func shift(_move: Transform3D) -> void:
	for layer: String in _layers:
		(_layers[layer][0] as GPUParticles3D).restart()
	_spray.restart()
