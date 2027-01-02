class_name StructureEffects
extends Node3D
## What goes with structures that fall or are put together (Structures): dust, sparks and sounds, and the
## light of the street lamps nearest to the camera at night.
##
## Everything comes from a few emitters and lights that are made once and used again, so however much
## happens at once, it costs no more. Further away than one could see it there is nothing.

const REACH := 420.0             # metres up to which dust and sparks are made
const MOST := 8                  # of each at once: the oldest makes way
const LIGHTS: Array[int] = [0, 4, 7, 10]   # lamps that light their surroundings, per Settings.QUALITY_TIERS
const LIGHT_REACH := 75.0        # metres to the furthest of them
const LIGHT_RANGE := 15.0
const LIGHT_ENERGY := 2.2
const LAMP_HEAD := Vector3(0.0, 4.6, 0.9)   # structure_models.cpp: street_lamp
const LOOK_EVERY := 0.4          # s between two looks which lamps are near

@export var physics_world: UnpPhysicsWorld
@export var sounds: WorldSounds

var _dust: Array[GPUParticles3D] = []
var _sparks: Array[GPUParticles3D] = []
var _next_dust := 0
var _next_spark := 0
var _lights: Array[OmniLight3D] = []
var _lamps: Array[Vector3] = []  # where lamps are, in the scene, the nearest first
var _look_in := 0.0
var _rising: Array[Dictionary] = []   # {at, size, until, next}: something is being put together there


func _ready() -> void:
	process_priority = 106   # after Structures
	if DisplayServer.get_name() == "headless":
		set_process(false)
		return
	_read_settings()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_settings())


func _read_settings() -> void:
	var count := LIGHTS[maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))]
	while _lights.size() > count:
		(_lights.pop_back() as Node).queue_free()
	while _lights.size() < count:
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.7, 0.36)
		light.omni_range = LIGHT_RANGE
		light.omni_attenuation = 1.2
		light.shadow_enabled = false
		light.visible = false
		add_child(light)
		_lights.append(light)


## Something falls. `frame`: where it stands in the scene. `tall`, `wide`: metres.
func fall(frame: Transform3D, wide: float, tall: float, power: bool, wooden: bool) -> void:
	if not _is_seen(frame.origin):
		return
	var size := maxf(wide, tall)
	if size > 3.5 and not wooden:
		_puff(frame.translated_local(Vector3(0.0, tall * 0.25, 0.0)), clampf(wide, 2.0, 40.0), clampf(size / 20.0, 0.25, 1.0))
		sounds.play_at("collapse", frame * Vector3(0.0, tall * 0.3, 0.0), lerpf(-9.0, 3.0, clampf(size / 30.0, 0.0, 1.0)), lerpf(1.35, 0.8, clampf(size / 30.0, 0.0, 1.0)))
	else:
		_puff(frame, clampf(wide, 0.6, 5.0), 0.12)
		sounds.play_at("timber" if wooden else "hit_small", frame * Vector3(0.0, 0.8, 0.0))
	if power:
		_spark(frame * Vector3(0.0, maxf(tall * 0.85, 0.5), 0.0), 1.0)
		sounds.play_at("zap", frame * Vector3(0.0, tall * 0.85, 0.0))


## Something is put together for `seconds`.
func rise(frame: Transform3D, wide: float, tall: float, seconds: float) -> void:
	if _is_seen(frame.origin) and _rising.size() < MOST:
		_rising.append({"frame": frame, "wide": wide, "tall": tall, "since": 0.0, "until": seconds, "next": 0.0})


## The street lamps that shine, as Structures finds them.
func set_lamps(frames: Array[Transform3D]) -> void:
	_look_in = LOOK_EVERY
	_lamps.clear()
	for frame in frames:
		_lamps.append(frame * LAMP_HEAD)


## Whether it is time to look for them again.
func wants_lamps(night: float) -> bool:
	return not _lights.is_empty() and night > 0.02 and _look_in <= 0.0


func show_lamps(camera: Vector3, night: float, delta: float) -> void:
	_look_in -= delta
	if night <= 0.02:
		_lamps.clear()
	_lamps.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.distance_squared_to(camera) < b.distance_squared_to(camera))
	# The last of them has just faded out where the next one begins, so none ever jumps on.
	var reach := LIGHT_REACH
	if _lamps.size() > _lights.size():
		reach = minf(reach, _lamps[_lights.size()].distance_to(camera))
	for i in _lights.size():
		var light := _lights[i]
		var share := 0.0
		if i < _lamps.size():
			light.position = _lamps[i]
			share = night * (1.0 - smoothstep(reach * 0.7, reach, _lamps[i].distance_to(camera)))
		light.visible = share > 0.01
		light.light_energy = LIGHT_ENERGY * share


## The scene's origin has moved.
func shift(move: Transform3D) -> void:
	for node: Node3D in _dust + _sparks:
		node.transform = move * node.transform
	for i in _lamps.size():
		_lamps[i] = move * _lamps[i]
	for one in _rising:
		one.frame = move * (one.frame as Transform3D)


func _process(delta: float) -> void:
	for one in _rising:
		one.since += delta
		one.next -= delta
		if one.next <= 0.0 and one.since < one.until * 0.92:
			# Pieces settle from the ground up (assembly.gdshaderinc), a knock and a little dust with each.
			one.next = clampf(one.until / 22.0, 0.16, 0.6) * randf_range(0.7, 1.3)
			var height: float = one.tall * one.since / one.until
			var at: Vector3 = (one.frame as Transform3D) * Vector3(randf_range(-0.45, 0.45) * one.wide, height, randf_range(-0.45, 0.45) * one.wide)
			sounds.play_at("knock_home", at, randf_range(-5.0, 0.0), randf_range(0.85, 1.15))
			if randf() < 0.45:
				_puff(Transform3D((one.frame as Transform3D).basis, at), clampf(one.wide * 0.25, 0.5, 4.0), 0.1)
			elif randf() < 0.4:
				_spark(at, 0.35)
	_rising = _rising.filter(func(one: Dictionary) -> bool: return one.since < one.until)


func _is_seen(at: Vector3) -> bool:
	var camera := get_viewport().get_camera_3d()
	return is_processing() and camera != null and camera.global_position.distance_to(at) < REACH


func _puff(frame: Transform3D, wide: float, share: float) -> void:
	if _dust.size() < MOST:
		_dust.append(_make_dust())
	var dust := _dust[_next_dust]
	_next_dust = (_next_dust + 1) % MOST
	dust.transform = Transform3D(frame.basis.orthonormalized(), frame.origin)
	dust.amount_ratio = clampf(share * 1.3, 0.15, 1.0)
	var process := dust.process_material as ParticleProcessMaterial
	process.emission_box_extents = Vector3(wide * 0.45, 0.4, wide * 0.45)
	process.scale_min = clampf(wide * 0.42, 0.8, 9.0)
	process.scale_max = process.scale_min * 1.9
	process.initial_velocity_max = clampf(wide * 0.3, 0.8, 5.0)
	dust.restart()


func _spark(at: Vector3, share: float) -> void:
	if _sparks.size() < MOST:
		_sparks.append(_make_sparks())
	var sparks := _sparks[_next_spark]
	_next_spark = (_next_spark + 1) % MOST
	sparks.position = at
	sparks.amount_ratio = share
	sparks.restart()


func _make_dust() -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.direction = Vector3.UP
	process.spread = 75.0
	process.initial_velocity_min = 0.3
	process.gravity = Vector3(0.0, 0.15, 0.0)
	process.damping_min = 0.8
	process.damping_max = 1.6
	process.angle_min = -180.0
	process.angle_max = 180.0
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.55))
	grow.add_point(Vector2(1.0, 1.0))
	var growing := CurveTexture.new()
	growing.curve = grow
	process.scale_curve = growing
	process.color_ramp = _ramp(Color.WHITE, Color(1.0, 1.0, 1.0, 0.0))
	process.color_ramp.gradient.add_point(0.35, Color(1.0, 1.0, 1.0, 0.8))
	var puff := QuadMesh.new()
	puff.material = SmokePlume.puff_material(Color(0.6, 0.54, 0.45, 0.85), 1.0)
	return _make(process, puff, 64, 5.5, 34.0)


func _make_sparks() -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = 110.0
	process.initial_velocity_min = 1.5
	process.initial_velocity_max = 6.5
	process.gravity = Vector3(0.0, -9.0, 0.0)
	process.scale_min = 0.5
	process.scale_max = 1.3
	process.color_ramp = _ramp(Color(1.0, 0.9, 0.65, 1.0), Color(1.0, 0.35, 0.08, 0.0))
	var spark := QuadMesh.new()
	spark.size = Vector2.ONE * 0.05
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	look.vertex_color_use_as_albedo = true
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.albedo_color = Color(5.0, 4.2, 3.2)
	spark.material = look
	return _make(process, spark, 48, 1.3, 9.0)


func _make(process: ParticleProcessMaterial, mesh: Mesh, amount: int, seconds: float, around: float) -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.amount = amount
	particles.lifetime = seconds
	particles.randomness = 0.4
	particles.one_shot = true
	particles.explosiveness = 0.9
	particles.emitting = false
	particles.local_coords = true   # they go along when the scene's origin moves
	particles.process_material = process
	particles.draw_pass_1 = mesh
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-around, -around * 0.4, -around), Vector3(around * 2.0, around * 1.6, around * 2.0))
	add_child(particles)
	return particles


static func _ramp(from: Color, to: Color) -> GradientTexture1D:
	var fade := Gradient.new()
	fade.set_color(0, from)
	fade.set_color(1, to)
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	return ramp
