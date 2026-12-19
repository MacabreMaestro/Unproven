class_name Lightning
extends Node3D
## Draws lightning strikes (Weather.struck): the bolt, its flash, a puff of smoke and sparks that
## jump out and wander about where it hits, and a burnt mark on the ground that fades over five
## minutes. Everything about a strike's look follows from its record (Weather.strike()), so every
## player sees the same bolt; the sparks and smoke are only decoration.
##
## Bolts come in three kinds, picked by the seed: a single stroke, one with a few branches, and a
## tree of them. They grow down from the cloud in a fraction of a second, then flash a few times.

const SEEN_UP_TO := 6000.0          # m: further strikes only light up the sky
const EFFECTS_UP_TO := 600.0        # m: sparks, smoke and the flash on the ground
const GROW_SECONDS := 0.12
const MARK_SIZE := 5.0              # m across
const MARK_SECONDS := 300.0         # as Weather.STRIKES_KEPT
const SPARKS := 70

@export var weather: Weather
@export var physics_world: UnpPhysicsWorld
@export var view: WorldView

# Burnt marks being shown: {record, decal}
var _marks: Array[Dictionary] = []
var _mark_texture: ImageTexture
var _bolt_shader := preload("res://assets/shaders/bolt.gdshader")


func _ready() -> void:
	weather.struck.connect(_on_struck)
	_mark_texture = _make_mark_texture(128)


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	# Marks: placed where their strike was (the scene moves now and then), faded with age, and
	# gone when they are old or out of sight.
	var shown: Array[Dictionary] = []
	for mark in _marks:
		var record: Dictionary = mark.record
		var decal: Decal = mark.decal
		var age := weather.clock - float(record.clock)
		var at := physics_world.from_world(record.x, record.y, record.z)
		var far := camera == null or at.distance_to(camera.global_position) > view.object_distance()
		if age > MARK_SECONDS or age < -1.0 or not weather.strikes.has(record):
			if decal:
				decal.queue_free()
			continue
		if decal == null:   # a strike on the sea leaves nothing behind
			shown.append(mark)
			continue
		decal.visible = not far
		decal.global_transform = Transform3D(physics_world.get_upright(at), at)
		decal.modulate.a = 1.0 - smoothstep(MARK_SECONDS * 0.4, MARK_SECONDS, age)
		shown.append(mark)
	_marks = shown
	# Strikes kept in the weather that have no mark yet: e.g. after loading a world.
	if _marks.size() < weather.strikes.size():
		for record in weather.strikes:
			if not _marks.any(func(m: Dictionary) -> bool: return m.record == record):
				_add_mark(record)


func _on_struck(record: Dictionary) -> void:
	var camera := get_viewport().get_camera_3d()
	var at := physics_world.from_world(record.x, record.y, record.z)
	var away := at.distance_to(camera.global_position) if camera else 0.0
	if away < SEEN_UP_TO:
		_draw_bolt(record, at)
	if away < EFFECTS_UP_TO:
		_burst(at)
	_add_mark(record)


# ------------------------------------------------------------------ the bolt

## The bolt's lines from the cloud down to `at`, in the scene's directions around `at`:
## an array of [from, to, how far down from, how far down to, width, brightness].
static func bolt_lines(seed_: int, up: Vector3, height: float) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var kind := rng.randi() % 3   # 0 single, 1 a few branches, 2 a tree
	var lines: Array = []
	var flat := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized() * height * rng.randf_range(0.1, 0.35)
	var top := up * height + flat
	# The stepped leader: crooked steps down. The first half heads anywhere below; from halfway
	# it makes for the place it hits (the origin).
	var points := PackedVector3Array([top])
	var p := top
	var steps := 28
	for i in range(1, steps + 1):
		var t := float(i) / steps
		var straight := p.lerp(Vector3.ZERO, 1.0 / (steps - i + 1)) if t > 0.5 else p + (Vector3.ZERO - top) / steps + flat * 0.02
		var jag := height / steps * (0.9 if t < 0.95 else 0.2)
		p = straight + Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.3, 0.3), rng.randf_range(-1, 1)) * jag
		if i == steps:
			p = Vector3.ZERO
		points.append(p)
	for i in points.size() - 1:
		lines.append([points[i], points[i + 1], float(i) / steps, float(i + 1) / steps, 1.6, 1.0])
	# Branches: they split off and fade out before they reach anything.
	var chance: float = [0.0, 0.16, 0.42][kind]
	for i in range(1, points.size() - 3):
		if rng.randf() < chance:
			_branch(rng, lines, points[i], (points[i + 1] - points[i]).normalized(), float(i) / steps, height / steps,
				rng.randi_range(4, 12), 0.75, 2 if kind == 2 else 1)
	return lines


static func _branch(rng: RandomNumberGenerator, lines: Array, from: Vector3, heading: Vector3, down: float, step: float,
		count: int, bright: float, depth: int) -> void:
	var out := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized()
	var way := (heading + out * rng.randf_range(0.5, 1.2)).normalized()
	var p := from
	for k in count:
		var q := p + (way + Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.2, 0.1), rng.randf_range(-0.5, 0.5))) * step * 0.8
		var fade := bright * (1.0 - float(k) / count)
		lines.append([p, q, down + k * 0.015, down + (k + 1) * 0.015, 0.8, fade])
		if depth > 1 and rng.randf() < 0.18:
			_branch(rng, lines, q, way, down + (k + 1) * 0.015, step * 0.7, rng.randi_range(3, 6), fade * 0.7, depth - 1)
		p = q


func _draw_bolt(record: Dictionary, at: Vector3) -> void:
	var up := physics_world.get_upright(at).y
	var lines := bolt_lines(int(record.seed), up, Weather.BOLT_HEIGHT)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var indices := PackedInt32Array()
	for line: Array in lines:
		var a: Vector3 = line[0]
		var b: Vector3 = line[1]
		var base := vertices.size()
		for corner in [[a, -1.0, line[2]], [a, 1.0, line[2]], [b, 1.0, line[3]], [b, -1.0, line[3]]]:
			vertices.append(corner[0])
			normals.append(b - a)
			uvs.append(Vector2(corner[1], corner[2]))
			uv2s.append(Vector2(line[4], line[5]))
		indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := ShaderMaterial.new()
	material.shader = _bolt_shader
	material.set_shader_parameter(&"reached", 0.0)
	material.set_shader_parameter(&"strength", 0.35)
	var bolt := MeshInstance3D.new()
	bolt.mesh = mesh
	bolt.material_override = material
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bolt.custom_aabb = AABB(Vector3.ONE * -Weather.BOLT_HEIGHT, Vector3.ONE * Weather.BOLT_HEIGHT * 2.0)
	add_child(bolt)
	bolt.global_position = at
	# Grows down dimly, then the return stroke: brilliant, flickering two or three times.
	var rng := RandomNumberGenerator.new()
	rng.seed = int(record.seed) + 1
	var tween := create_tween()
	tween.tween_method(func(v: float) -> void: material.set_shader_parameter(&"reached", v), 0.0, 1.0, GROW_SECONDS)
	for i in rng.randi_range(2, 4):
		tween.tween_method(func(v: float) -> void: material.set_shader_parameter(&"strength", v), 3.0, 0.6, rng.randf_range(0.06, 0.12))
		tween.tween_interval(rng.randf_range(0.02, 0.07))
	tween.tween_method(func(v: float) -> void: material.set_shader_parameter(&"strength", v), 0.6, 0.0, 0.15)
	tween.tween_callback(bolt.queue_free)


# ------------------------------------------------------------------ where it hits

func _burst(at: Vector3) -> void:
	var upright := physics_world.get_upright(at)
	var light := OmniLight3D.new()
	light.light_color = Color(0.92, 0.95, 1.0)
	# Only around the place it hits: brighter or wider, it turned players and the ground around them
	# white for a moment, often with the bolt itself out of view.
	light.light_energy = 14.0
	light.omni_range = 55.0
	light.shadow_enabled = false
	add_child(light)
	light.global_position = at + upright.y * 4.0
	var tween := create_tween()
	tween.tween_property(light, "light_energy", 0.0, 0.3).set_delay(GROW_SECONDS + 0.05)
	tween.tween_callback(light.queue_free)

	var holder := Node3D.new()
	add_child(holder)
	holder.global_transform = Transform3D(upright, at)
	holder.add_child(_sparks())
	holder.add_child(_smoke())
	get_tree().create_timer(6.0, false).timeout.connect(holder.queue_free)


## Small white sparks that jump out and wander about for a couple of seconds.
static func _sparks() -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = 75.0
	process.initial_velocity_min = 4.0
	process.initial_velocity_max = 11.0
	process.gravity = Vector3(0, -4.0, 0)
	process.damping_min = 2.0
	process.damping_max = 4.0
	process.turbulence_enabled = true
	process.turbulence_noise_strength = 6.0
	process.turbulence_noise_scale = 1.5
	process.turbulence_influence_min = 0.15
	process.turbulence_influence_max = 0.35
	process.scale_min = 0.6
	process.scale_max = 1.4
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 1))
	fade.set_color(1, Color(1, 1, 1, 0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	process.color_ramp = ramp
	var spark := QuadMesh.new()
	spark.size = Vector2.ONE * 0.06
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	look.vertex_color_use_as_albedo = true
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.albedo_color = Color(4.0, 4.0, 3.8)
	spark.material = look
	var particles := GPUParticles3D.new()
	particles.amount = SPARKS
	particles.lifetime = 2.6
	particles.randomness = 0.5
	particles.one_shot = true
	particles.explosiveness = 0.95
	particles.process_material = process
	particles.draw_pass_1 = spark
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-20, -5, -20), Vector3(40, 25, 40))
	particles.position = Vector3.UP * 0.3
	return particles


## A light patch of smoke that rises, spreads and thins out.
static func _smoke() -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 1.2
	process.direction = Vector3.UP
	process.spread = 40.0
	process.initial_velocity_min = 0.6
	process.initial_velocity_max = 1.8
	process.gravity = Vector3(0, 0.3, 0)
	process.damping_min = 0.5
	process.damping_max = 1.0
	process.scale_min = 2.0
	process.scale_max = 3.5
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.4))
	grow.add_point(Vector2(1.0, 1.6))
	var grow_texture := CurveTexture.new()
	grow_texture.curve = grow
	process.scale_curve = grow_texture
	var fade := Gradient.new()
	fade.set_color(0, Color(0.75, 0.75, 0.75, 0.5))
	fade.set_color(1, Color(0.6, 0.6, 0.6, 0.0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	process.color_ramp = ramp
	var puff := QuadMesh.new()
	puff.size = Vector2.ONE
	var look := MaterialLibrary.get_material(&"mist").duplicate() as Material
	if look is BaseMaterial3D:
		(look as BaseMaterial3D).vertex_color_use_as_albedo = true
		(look as BaseMaterial3D).billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	puff.material = look
	var particles := GPUParticles3D.new()
	particles.amount = 18
	particles.lifetime = 4.5
	particles.one_shot = true
	particles.explosiveness = 0.9
	particles.process_material = process
	particles.draw_pass_1 = puff
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-15, -3, -15), Vector3(30, 25, 30))
	return particles


func _add_mark(record: Dictionary) -> void:
	var at := physics_world.from_world(record.x, record.y, record.z)
	if physics_world.get_ground_height(at) < -0.2:
		_marks.append({"record": record, "decal": null})   # on the sea: the flash and sparks only
		return
	var decal := Decal.new()
	decal.size = Vector3(MARK_SIZE, 4.0, MARK_SIZE)
	decal.texture_albedo = _mark_texture
	decal.albedo_mix = 1.0
	decal.upper_fade = 0.3
	decal.lower_fade = 0.3
	decal.cull_mask = 1
	decal.visible = false
	add_child(decal)
	_marks.append({"record": record, "decal": decal})


## A burnt patch: black in the middle, grey streaks thrown outwards, soft and ragged at the edge.
static func _make_mark_texture(size: int) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5C0_4C11
	var rays := PackedFloat32Array()
	for i in 48:
		rays.append(rng.randf())
	var noise := FastNoiseLite.new()
	noise.seed = 77
	noise.frequency = 6.0 / size
	var image := Image.create_empty(size, size, true, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5, y + 0.5) / size * 2.0 - Vector2.ONE
			var r := d.length()
			var angle := fposmod(atan2(d.y, d.x) / TAU, 1.0) * rays.size()
			var ray := lerpf(rays[int(angle) % rays.size()], rays[(int(angle) + 1) % rays.size()], fposmod(angle, 1.0))
			var ragged := noise.get_noise_2d(x, y) * 0.18
			var burnt := 1.0 - smoothstep(0.15, 0.55 + ragged, r)
			var streak := (1.0 - smoothstep(0.3, 0.75 + 0.3 * ray + ragged, r)) * smoothstep(0.35, 0.8, ray)
			var alpha := clampf(maxf(burnt, streak * 0.7) * (1.0 - smoothstep(0.85, 1.0, r)), 0.0, 1.0)
			var shade := lerpf(0.33, 0.04, burnt)   # grey ash outside, black in the middle
			image.set_pixel(x, y, Color(shade, shade, shade * 0.97, alpha * 0.92))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
