class_name Lightning
extends Node3D
## Draws lightning strikes (Weather.struck): the bolt, its flash, a puff of smoke and sparks that
## jump out and wander about where it hits, and a burnt mark on the ground that fades over five
## minutes. Everything about a strike's look follows from its record (Weather.strike()), so every
## player sees the same bolt; the sparks and smoke are only decoration.
##
## Each strike has a size (strike_size(), from its seed): small ones come down nearly straight,
## big ones as a tree of branches, broken up down to a metre or so. The size also decides how wide
## and deep the burnt crater is and how many sparks fly. Bolts grow down from the cloud in a
## fraction of a second, then flash a few times.

const SEEN_UP_TO := 2000.0          # m: further strikes only light up the sky, no bolt is drawn
const AFTERGLOW_SECONDS := 1.6      # the bolt lingers faintly, as if burnt into the eye
const EFFECTS_UP_TO := 600.0        # m: sparks, smoke and the flash on the ground
const GROW_SECONDS := 0.12
const MARK_SIZE := 10.0             # m across, for a strike of middling size
const MARK_SECONDS := 300.0         # as Weather.STRIKES_KEPT
const MARK_KINDS := 4               # different burnt patterns
const SPARKS := 140                 # for the biggest strike

@export var weather: Weather
@export var physics_world: UnpPhysicsWorld
@export var view: WorldView

# Burnt marks being shown: {record, decal}
var _marks: Array[Dictionary] = []
var _mark_textures: Array[ImageTexture] = []    # made when first needed
var _mark_normals: Array[ImageTexture] = []
var _bolt_shader := preload("res://assets/shaders/bolt.gdshader")
var _bolts: Array[Dictionary] = []   # being worked out: {record, job, arrays}
var _mark_job := -1                  # WorkerThreadPool task making the burnt patterns
var _mark_images: Array = []         # what it made: [albedo, normal map] for each


func _ready() -> void:
	weather.struck.connect(_on_struck)
	_mark_job = WorkerThreadPool.add_task(func() -> void:
		for kind in MARK_KINDS:
			_mark_images.append(_make_mark(128, kind)), false, "Draw burnt patterns")


func _exit_tree() -> void:
	for bolt in _bolts:
		WorkerThreadPool.wait_for_task_completion(bolt.job)
	_bolts.clear()
	if _mark_job >= 0:
		WorkerThreadPool.wait_for_task_completion(_mark_job)
		_mark_job = -1


func _process(_delta: float) -> void:
	_show_bolts()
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
		var upright := physics_world.get_upright(at)
		var ground := physics_world.from_world(record.x, maxf(physics_world.get_ground_height(at), 0.0) + 0.5, record.z)
		decal.global_transform = Transform3D(upright * Basis(Vector3.UP, float(mark.turn)), ground)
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
		_draw_bolt(record, at, away)
	if away < EFFECTS_UP_TO:
		_burst(at, strike_size(int(record.seed)))
	_add_mark(record)


# ------------------------------------------------------------------ the bolt

## How big a strike is, 0..1, from its seed: most are modest, a few are huge. It decides how much the
## bolt branches, how bright and wide it is, the mark it leaves and the sparks.
static func strike_size(seed_: int) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_ ^ 0x2B1D_7E55
	return pow(rng.randf(), 1.6)


## The bolt's lines from the cloud down to `at`, in the scene's directions around `at`:
## an array of [from, to, how far down from, how far down to, width, brightness].
## The stepped leader comes down in crooked steps of tens of metres, each of which is broken up
## again and again down to pieces `finest` metres long, so it is jagged at every size. Branches split
## off it and branch again, as many as the strike is big; some bolts are nearly straight.
static func bolt_lines(seed_: int, up: Vector3, height: float, finest := 1.0) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var size := strike_size(seed_)
	var crooked := rng.randf_range(0.25, 0.75)
	var lines: Array = []
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	var ahead := side.cross(up)
	var lean := (side * rng.randf_range(-1, 1) + ahead * rng.randf_range(-1, 1)).normalized()
	var top := up * height + lean * height * rng.randf_range(0.1, 0.35)
	# The leader: the first half heads anywhere below; from halfway it makes for the place it hits.
	var points := PackedVector3Array([top])
	var p := top
	var steps := 30
	for i in range(1, steps + 1):
		var t := float(i) / steps
		var straight := p.lerp(Vector3.ZERO, 1.0 / (steps - i + 1)) if t > 0.5 else p - top / steps + lean * height * 0.006
		var jag := height / steps * crooked * (1.0 if t < 0.95 else 0.25)
		p = straight + (side * rng.randf_range(-1, 1) + ahead * rng.randf_range(-1, 1) + up * rng.randf_range(-0.3, 0.3)) * jag
		if i == steps:
			p = Vector3.ZERO
		points.append(p)
	var width := lerpf(1.2, 2.6, size)
	var bright := lerpf(0.75, 1.25, size)
	_jagged(rng, lines, points, 0.0, 1.0 / steps, width, bright, bright, crooked, finest, side, ahead, up)
	# Branches, and branches of branches.
	var chance := lerpf(0.04, 0.5, size) * rng.randf_range(0.5, 1.0)
	var depth := 1 + int(size * 2.5)
	for i in range(1, points.size() - 3):
		if rng.randf() < chance:
			_branch(rng, lines, points[i], points[i + 1] - points[i], float(i) / steps, height / steps * 0.7,
				rng.randi_range(3, 4 + int(size * 10)), bright * 0.9, width * 0.55, depth, crooked, finest, side, ahead, up)
	return lines


static func _branch(rng: RandomNumberGenerator, lines: Array, from: Vector3, heading: Vector3, down: float, step: float,
		count: int, bright: float, width: float, depth: int, crooked: float, finest: float, side: Vector3, ahead: Vector3, up: Vector3) -> void:
	var out := (side * rng.randf_range(-1, 1) + ahead * rng.randf_range(-1, 1)).normalized()
	var way := (heading.normalized() + out * rng.randf_range(0.5, 1.3)).normalized()
	var points := PackedVector3Array([from])
	var p := from
	for k in count:
		p += (way + side * rng.randf_range(-0.5, 0.5) * crooked + ahead * rng.randf_range(-0.5, 0.5) * crooked + up * rng.randf_range(-0.35, 0.05)) * step
		points.append(p)
	# Fainter and thinner toward its end, where it dies out in the air.
	_jagged(rng, lines, points, down, 0.02, width, bright, bright * 0.3, crooked, finest, side, ahead, up)
	if depth > 1:
		for k in range(1, points.size() - 1):
			if rng.randf() < 0.22:
				_branch(rng, lines, points[k], way, down + k * 0.02, step * 0.6, rng.randi_range(2, 5),
					bright * lerpf(1.0, 0.2, float(k) / count) * 0.7, width * 0.6, depth - 1, crooked, finest, side, ahead, up)


## Lines through `points`, each piece broken up into finer crooked ones down to `finest` metres.
## `down`: how far down the first point is (0..1 of the bolt), `per_point` more for each.
static func _jagged(rng: RandomNumberGenerator, lines: Array, points: PackedVector3Array, down: float, per_point: float, width: float,
		bright_from: float, bright_to: float, crooked: float, finest: float, side: Vector3, ahead: Vector3, up: Vector3) -> void:
	var count := points.size() - 1
	for i in count:
		var fine := PackedVector3Array([points[i], points[i + 1]])
		while (fine[1] - fine[0]).length() > finest and fine.size() < 4096:
			var finer := PackedVector3Array([fine[0]])
			for k in fine.size() - 1:
				var a := fine[k]
				var b := fine[k + 1]
				var shift := (b - a).length() * 0.22 * crooked
				finer.append((a + b) * 0.5 + (side * rng.randf_range(-1, 1) + ahead * rng.randf_range(-1, 1) + up * rng.randf_range(-0.4, 0.4)) * shift)
				finer.append(b)
			fine = finer
		var pieces := fine.size() - 1
		for k in pieces:
			var t := (i + float(k) / pieces) / count
			var t2 := (i + float(k + 1) / pieces) / count
			lines.append([fine[k], fine[k + 1], down + per_point * (i + float(k) / pieces), down + per_point * (i + float(k + 1) / pieces),
				width * lerpf(1.0, 0.6, t), lerpf(bright_from, bright_to, t2)])


## Works the bolt's mesh out on another thread (it has thousands of pieces); _process shows it.
func _draw_bolt(record: Dictionary, at: Vector3, away: float) -> void:
	var up := physics_world.get_upright(at).y
	var bolt := {"record": record, "arrays": []}
	# Finer than a pixel or two isn't seen.
	bolt.job = WorkerThreadPool.add_task(func() -> void:
		bolt.arrays = _bolt_arrays(bolt_lines(int(record.seed), up, Weather.BOLT_HEIGHT, clampf(away / 500.0, 1.0, 12.0))), false, "Draw a bolt")
	_bolts.append(bolt)


## Shows the bolts that have been worked out.
func _show_bolts() -> void:
	var waiting: Array[Dictionary] = []
	for bolt in _bolts:
		if WorkerThreadPool.is_task_completed(bolt.job):
			WorkerThreadPool.wait_for_task_completion(bolt.job)
			var record: Dictionary = bolt.record
			_show_bolt(bolt.arrays, record, physics_world.from_world(record.x, record.y, record.z))
		else:
			waiting.append(bolt)
	_bolts = waiting


static func _bolt_arrays(lines: Array) -> Array:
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
	return arrays


func _show_bolt(arrays: Array, record: Dictionary, at: Vector3) -> void:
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
	tween.tween_method(func(v: float) -> void: material.set_shader_parameter(&"strength", v), 0.6, 0.12, 0.1)
	# The afterimage: a faint, cooler trace of the bolt that dies away.
	tween.tween_method(func(v: float) -> void:
		material.set_shader_parameter(&"strength", 0.12 * v * v)
		material.set_shader_parameter(&"color", Color(1.0, 1.0, 1.0).lerp(Color(0.72, 0.68, 1.0), 1.0 - v)), 1.0, 0.0, AFTERGLOW_SECONDS)
	tween.tween_callback(bolt.queue_free)


# ------------------------------------------------------------------ where it hits

func _burst(at: Vector3, size: float) -> void:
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
	holder.add_child(_sparks(size))
	holder.add_child(_smoke(size))
	get_tree().create_timer(6.0, false).timeout.connect(holder.queue_free)


## Small white sparks that jump out and wander about for a couple of seconds: more of them, and
## further, the bigger the strike.
static func _sparks(size: float) -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3.UP
	process.spread = 80.0
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = lerpf(0.5, 2.5, size)
	process.initial_velocity_min = lerpf(5.0, 9.0, size)
	process.initial_velocity_max = lerpf(14.0, 26.0, size)
	process.gravity = Vector3(0, -4.0, 0)
	process.damping_min = 2.0
	process.damping_max = 4.0
	process.turbulence_enabled = true
	process.turbulence_noise_strength = 6.0
	process.turbulence_noise_scale = 1.5
	process.turbulence_influence_min = 0.15
	process.turbulence_influence_max = 0.35
	process.scale_min = 0.6
	process.scale_max = 2.0
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 1))
	fade.set_color(1, Color(1, 1, 1, 0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	process.color_ramp = ramp
	var spark := QuadMesh.new()
	spark.size = Vector2.ONE * 0.12
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	look.vertex_color_use_as_albedo = true
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.albedo_color = Color(4.0, 4.0, 3.8)
	spark.material = look
	var particles := GPUParticles3D.new()
	particles.amount = maxi(24, roundi(SPARKS * lerpf(0.35, 1.0, size)))
	particles.lifetime = 3.2
	particles.randomness = 0.6
	particles.one_shot = true
	particles.explosiveness = 0.95
	particles.process_material = process
	particles.draw_pass_1 = spark
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	particles.visibility_aabb = AABB(Vector3(-40, -8, -40), Vector3(80, 45, 80))
	particles.position = Vector3.UP * 0.3
	return particles


## A light patch of smoke that rises, spreads and thins out.
static func _smoke(size: float) -> GPUParticles3D:
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = lerpf(1.0, 3.0, size)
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
	particles.amount = roundi(lerpf(12.0, 36.0, size))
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
	if _mark_job >= 0:   # only waits for the patterns if a strike comes very early
		WorkerThreadPool.wait_for_task_completion(_mark_job)
		_mark_job = -1
	if _mark_textures.is_empty():
		for pair: Array in _mark_images:
			_mark_textures.append(ImageTexture.create_from_image(pair[0]))
			_mark_normals.append(ImageTexture.create_from_image(pair[1]))
		_mark_images.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = int(record.seed) + 2
	var across := MARK_SIZE * lerpf(0.5, 1.6, strike_size(int(record.seed))) * rng.randf_range(0.85, 1.15)
	var kind := rng.randi() % MARK_KINDS
	var decal := Decal.new()
	decal.size = Vector3(across, 6.0, across * rng.randf_range(0.8, 1.2))
	decal.texture_albedo = _mark_textures[kind]
	decal.texture_normal = _mark_normals[kind]
	decal.albedo_mix = 1.0
	decal.normal_fade = 0.4
	decal.upper_fade = 0.3
	decal.lower_fade = 0.3
	decal.cull_mask = 1
	decal.visible = false
	add_child(decal)
	_marks.append({"record": record, "decal": decal, "turn": rng.randf() * TAU})


## A burnt crater: a dark glassy pit with a raised rim, ash around it, and branching streaks burnt
## outwards along the ground the way the current spread (Lichtenberg figures). Ragged at the edge,
## soft where it ends. [albedo, normal map] as images: runs on another thread.
static func _make_mark(size: int, kind: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5C0_4C11 + kind * 7919
	var noise := FastNoiseLite.new()
	noise.seed = 77 + kind
	noise.frequency = 6.0 / size
	# The streaks: random walks outwards from the middle that fork, drawn into a field of darkness.
	var streaks := PackedFloat32Array()
	streaks.resize(size * size)
	var walkers: Array = []
	for i in rng.randi_range(5, 9):
		walkers.append([Vector2.ONE * size * 0.5, rng.randf() * TAU, 1.0])
	while not walkers.is_empty():
		var walker: Array = walkers.pop_back()
		var p: Vector2 = walker[0]
		var heading: float = walker[1]
		var strength: float = walker[2]
		while strength > 0.05:
			heading += rng.randf_range(-0.5, 0.5)
			p += Vector2.from_angle(heading) * 1.5
			var r := p.distance_to(Vector2.ONE * size * 0.5) / (size * 0.5)
			if r > 0.95:
				break
			strength -= 0.006 + 0.01 * r
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var x := int(p.x) + dx
					var y := int(p.y) + dy
					if x >= 0 and y >= 0 and x < size and y < size:
						streaks[y * size + x] = maxf(streaks[y * size + x], strength * (1.0 if dx == 0 and dy == 0 else 0.45))
			if rng.randf() < 0.035 and walkers.size() < 40:
				walkers.append([p, heading + rng.randf_range(-1.1, 1.1), strength * 0.75])
	var heights := PackedFloat32Array()
	heights.resize(size * size)
	var image := Image.create_empty(size, size, true, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5, y + 0.5) / size * 2.0 - Vector2.ONE
			var ragged := noise.get_noise_2d(x, y) * 0.16
			var r := d.length() * (1.0 - ragged)
			var pit := 1.0 - smoothstep(0.0, 0.22, r)                       # glassy, nearly black
			var burnt := 1.0 - smoothstep(0.12, 0.42, r)
			var rim := exp(-pow((r - 0.26) / 0.07, 2.0))
			var ash := (1.0 - smoothstep(0.3, 0.62, r)) * (0.6 + 0.4 * noise.get_noise_2d(x * 3.0, y * 3.0))
			var streak := streaks[y * size + x] * (1.0 - smoothstep(0.7, 0.95, r))
			heights[y * size + x] = -0.9 * pit * pit + 0.35 * rim
			var alpha := clampf(maxf(maxf(burnt, ash * 0.75), streak) * (1.0 - smoothstep(0.85, 1.0, r)), 0.0, 1.0)
			var shade := lerpf(lerpf(0.3, 0.12, streak), 0.02, maxf(burnt, pit))   # grey ash, dark streaks, black in the middle
			image.set_pixel(x, y, Color(shade * 1.04, shade, shade * 0.95, alpha * 0.95))
	image.generate_mipmaps()
	var normals := Image.create_empty(size, size, true, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var hx := heights[y * size + mini(x + 1, size - 1)] - heights[y * size + maxi(x - 1, 0)]
			var hy := heights[mini(y + 1, size - 1) * size + x] - heights[maxi(y - 1, 0) * size + x]
			var n := Vector3(-hx * 4.0, -hy * 4.0, 1.0).normalized()
			normals.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, 1.0))
	normals.generate_mipmaps()
	return [image, normals]
