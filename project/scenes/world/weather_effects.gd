class_name WeatherEffects
extends Node3D
## What the weather does close to the camera: rain (GPU particles that stop at roofs via a
## height-field collider that follows the camera), spray off the waves, lightning bolts with a burst
## of light, wet ground and plants bending in the wind. All of it goes by the weather there
## (Weather.look); clouds and distant rain are CloudLayer's.

const RAIN_AMOUNT := 9000
const RAIN_SPEED := 18.0            # m/s, falling
const SPRAY_AMOUNT := 400
const SPRAY_REACH := 80.0           # m
const BOLT_SECONDS := 0.28
const BREEZE := Vector2(1.3, 0.55)  # m/s, even on a calm day
const GUST_REPEAT := 256.0          # metres after which the gusts' pattern repeats (plant.gdshaderinc)
const CLOUD_BASE := 1500.0          # no rain above the clouds

@export var weather: Weather
@export var view: WorldView
@export var physics_world: UnpPhysicsWorld

var _rain: GPUParticles3D
var _rain_process: ParticleProcessMaterial
var _collider: GPUParticlesCollisionHeightField3D
var _spray: GPUParticles3D
var _wetness := 0.0
var _frozen := false
var _breeze := BREEZE             # follows the wind smoothly, for the plants
var _gust_offset := Vector2.ZERO  # how far the gusts have rolled
var _quality_scale := 1.0


func _ready() -> void:
	_build_rain()
	_build_spray()
	_read_quality()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_quality())
	weather.lightning_strike.connect(spawn_bolt)


func _read_quality() -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))
	_quality_scale = [0.3, 0.55, 0.8, 1.0][tier]


func _build_rain() -> void:
	_rain_process = ParticleProcessMaterial.new()
	_rain_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_rain_process.emission_box_extents = Vector3(26, 0.5, 26)
	_rain_process.direction = Vector3.DOWN
	_rain_process.spread = 2.0
	_rain_process.gravity = Vector3.ZERO   # drops fall at a steady speed
	_rain_process.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT

	var drop := QuadMesh.new()
	drop.size = Vector2(0.012, 0.6)
	drop.material = MaterialLibrary.get_material(&"rain")

	_rain = GPUParticles3D.new()
	_rain.name = "Rain"
	_rain.amount = RAIN_AMOUNT
	_rain.lifetime = 1.6
	_rain.preprocess = 1.0
	_rain.process_material = _rain_process
	_rain.draw_pass_1 = drop
	_rain.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	_rain.visibility_aabb = AABB(Vector3(-60, -40, -60), Vector3(120, 50, 120))
	_rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain.amount_ratio = 0.0
	_rain.emitting = false
	add_child(_rain)

	# Rain stops on roofs and terrain: a height-field snapshot that follows the camera.
	_collider = GPUParticlesCollisionHeightField3D.new()
	_collider.name = "RainCollider"
	_collider.size = Vector3(60, 60, 60)
	_collider.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_512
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
	# Rain slants with the wind, and starts further upwind so that it still falls around the camera.
	var fall := Vector3(look.wind.x * 0.75, -RAIN_SPEED, look.wind.y * 0.75)
	var upright := physics_world.get_upright(camera.global_position)
	_rain.global_transform = Transform3D(upright, camera.global_position + upright * (Vector3(0, 16, 0) - Vector3(fall.x, 0, fall.z) * 14.0 / RAIN_SPEED))
	_rain_process.direction = fall.normalized()
	_rain_process.initial_velocity_min = fall.length() * 0.9
	_rain_process.initial_velocity_max = fall.length() * 1.1
	var ratio := 0.0 if view.underwater or view.altitude > CLOUD_BASE else smoothstep(0.02, 0.9, look.rain) * _quality_scale
	_rain.amount_ratio = ratio
	_rain.emitting = ratio > 0.01
	_collider.visible = _rain.emitting   # it costs a pass of its own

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


## Stops the rain in mid-air and the gusts (photo mode).
func set_frozen(on: bool) -> void:
	_frozen = on
	_rain.speed_scale = 0.0 if on else 1.0
	_spray.speed_scale = _rain.speed_scale


## The scene's origin moved (WorldView.origin_shifted): start the rain again around the camera.
func shift(_move: Transform3D) -> void:
	_rain.restart()
	_spray.restart()


## A jagged bolt from the clouds to `target`, with a light burst at the impact.
func spawn_bolt(target: Vector3) -> void:
	var top := target + physics_world.get_upright(target) * Vector3(randf_range(-15, 15), 110.0, randf_range(-15, 15))
	var points := PackedVector3Array([top])
	var segments := 14
	for i in range(1, segments):
		var t := float(i) / segments
		var p := top.lerp(target, t)
		p += Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)) * 6.0 * (1.0 - t * 0.6)
		points.append(p)
	points.append(target)

	var mesh := ImmediateMesh.new()
	var cam := get_viewport().get_camera_3d()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, MaterialLibrary.get_material(&"lightning"))
	for i in points.size() - 1:
		var a := points[i]
		var b := points[i + 1]
		var to_cam := (cam.global_position - a).normalized() if cam else Vector3.BACK
		var side := (b - a).cross(to_cam).normalized() * 0.35
		mesh.surface_add_vertex(a - side)
		mesh.surface_add_vertex(a + side)
		mesh.surface_add_vertex(b + side)
		mesh.surface_add_vertex(a - side)
		mesh.surface_add_vertex(b + side)
		mesh.surface_add_vertex(b - side)
	mesh.surface_end()

	var bolt := MeshInstance3D.new()
	bolt.mesh = mesh
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(bolt)
	var light := OmniLight3D.new()
	light.light_color = Color(0.8, 0.87, 1.0)
	light.light_energy = 12.0
	light.omni_range = 45.0
	light.position = target + Vector3.UP * 3.0
	add_child(light)

	var tween := create_tween()
	tween.tween_property(light, "light_energy", 0.0, BOLT_SECONDS)
	tween.parallel().tween_property(bolt, "transparency", 1.0, BOLT_SECONDS)
	tween.tween_callback(bolt.queue_free)
	tween.tween_callback(light.queue_free)
