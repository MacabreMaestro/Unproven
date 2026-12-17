class_name WeatherEffects
extends Node3D
## Visual weather around the camera: rain (GPU particles that stop at roofs via a height-field
## collider that follows the camera), lightning bolts with a light burst, wet terrain and
## choppy water. Driven by Storm.level; amount scales with graphics quality.

const RAIN_AMOUNT := 9000
const BOLT_SECONDS := 0.28
const BREEZE := Vector2(2.6, 1.1)   # m/s, even on a calm day
const GUST_REPEAT := 256.0          # metres after which the gusts' pattern repeats (scatter.gdshader)
const CLOUD_BASE := 1500.0          # no rain above the clouds

@export var storm: Storm
@export var view: WorldView
@export var physics_world: UnpPhysicsWorld

var _rain: GPUParticles3D
var _rain_process: ParticleProcessMaterial
var _collider: GPUParticlesCollisionHeightField3D
var _wetness := 0.0
var _frozen := false
var _breeze := BREEZE             # follows the wind smoothly, for the plants
var _gust_offset := Vector2.ZERO  # how far the gusts have rolled
var _quality_scale := 1.0


func _ready() -> void:
	_build_rain()
	_read_quality()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_quality())
	if storm:
		storm.lightning_strike.connect(spawn_bolt)


func _read_quality() -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))
	_quality_scale = [0.3, 0.55, 0.8, 1.0][tier]


func _build_rain() -> void:
	_rain_process = ParticleProcessMaterial.new()
	_rain_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_rain_process.emission_box_extents = Vector3(26, 0.5, 26)
	_rain_process.direction = Vector3.DOWN
	_rain_process.spread = 2.0
	_rain_process.initial_velocity_min = 16.0
	_rain_process.initial_velocity_max = 20.0
	_rain_process.gravity = Vector3(0, -9.8, 0)
	_rain_process.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT

	var drop := QuadMesh.new()
	drop.size = Vector2(0.018, 0.55)
	drop.material = MaterialLibrary.get_material(&"rain")

	_rain = GPUParticles3D.new()
	_rain.name = "Rain"
	_rain.amount = RAIN_AMOUNT
	_rain.lifetime = 1.6
	_rain.preprocess = 1.0
	_rain.process_material = _rain_process
	_rain.draw_pass_1 = drop
	_rain.visibility_aabb = AABB(Vector3(-30, -40, -30), Vector3(60, 50, 60))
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


func _process(delta: float) -> void:
	if storm == null:
		return
	var level := storm.look()
	var camera := get_viewport().get_camera_3d()
	if camera:
		var upright := physics_world.get_upright(camera.global_position)
		_rain.global_transform = Transform3D(upright, camera.global_position + upright.y * 16.0)
	var ratio := 0.0 if view.underwater or view.altitude > CLOUD_BASE else clampf((level - 0.25) / 0.75, 0.0, 1.0) * _quality_scale
	_rain.amount_ratio = ratio
	_rain.emitting = ratio > 0.01
	# Rain slants with the wind.
	var wind := storm.wind_velocity
	_rain_process.gravity = Vector3(wind.x * 0.6, -9.8, wind.z * 0.6)

	_wetness = move_toward(_wetness, 1.0 if level > 0.4 else 0.0, delta * (0.05 if level > 0.4 else 0.01))
	MaterialLibrary.terrain().set_shader_parameter(&"wetness", _wetness)
	MaterialLibrary.water().set_shader_parameter(&"choppiness", 0.15 + 0.85 * level)
	if not _frozen:
		_breeze = _breeze.lerp(BREEZE + Vector2(wind.x, wind.z), 1.0 - exp(-delta * 1.5))
		_gust_offset = (_gust_offset + _breeze * delta).posmod(GUST_REPEAT)
	for kind: StringName in [&"grass", &"shrub"]:
		var material := MaterialLibrary.get_material(kind) as ShaderMaterial
		material.set_shader_parameter(&"wind", _breeze)
		material.set_shader_parameter(&"gust_offset", _gust_offset)


## Stops the rain in mid-air and the gusts (photo mode).
func set_frozen(on: bool) -> void:
	_frozen = on
	_rain.speed_scale = 0.0 if on else 1.0


## The scene's origin moved (WorldView.origin_shifted): start the rain again around the camera.
func shift(_move: Transform3D) -> void:
	_rain.restart()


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
