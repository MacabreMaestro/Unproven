class_name MaterialLibrary
extends RefCounted
## Shared materials, created once and cached (same Material = fewer GPU state changes).
## Everything is procedural (noise textures), so the game needs no texture assets yet.
## PLANTS are in pairs: each one and its shadow on the ground (small ferns have none: they stand in the shade).
##   MaterialLibrary.get_material(&"grass") / (&"shrub") / (&"pebble") small things on the ground, (&"player")
##   TREES / trees(): the models of trees and bushes, and the pictures of them far away
##   MaterialLibrary.terrain() / water() / get_material(&"water_far") / (&"inland_water"); get_material(&"rain") / (&"lightning")

const TERRAIN_SHADER := preload("res://assets/shaders/terrain.gdshader")
const WATER_SHADER := preload("res://assets/shaders/water.gdshader")
const WATER_FAR_SHADER := preload("res://assets/shaders/water_far.gdshader")
const INLAND_WATER_SHADER := preload("res://assets/shaders/inland_water.gdshader")
const SCATTER_SHADER := preload("res://assets/shaders/scatter.gdshader")

const STRUCTURE_SHADERS := {
	&"structure": preload("res://assets/shaders/structure.gdshader"),
	&"structure_middle": preload("res://assets/shaders/structure_middle.gdshader"),
	&"structure_block": preload("res://assets/shaders/structure_block.gdshader"),
	&"structure_way": preload("res://assets/shaders/structure_way.gdshader"),
	&"structure_way_far": preload("res://assets/shaders/structure_way.gdshader"),
	&"structure_wire": preload("res://assets/shaders/structure_wire.gdshader"),
}

const PLANT_SHADOW_SHADER := preload("res://assets/shaders/plant_shadow.gdshader")
const SPRAY_SHADER := preload("res://assets/shaders/spray.gdshader")
const PLANTS: Array[StringName] = [&"grass", &"grass_shadow", &"shrub", &"shrub_shadow", &"small_fern"]
const _SWAY := {&"grass": 1.0, &"grass_shadow": 1.0, &"shrub": 0.55, &"shrub_shadow": 0.55}

const TREE_SHADER := preload("res://assets/shaders/tree.gdshader")
const TREE_FAR_SHADER := preload("res://assets/shaders/tree_far.gdshader")
const TREES: Array[StringName] = [&"tree_wood", &"tree_leaves", &"bush_wood", &"bush_leaves", &"tree_far"]
const PUSHED: Array[StringName] = [&"bush_wood", &"bush_leaves"]   # trees stand, bushes give way
const WEEDS: Array[StringName] = [&"seagrass", &"weed"]   # under water

const FERN_REACH := 85.0    # metres: trees hide them further away
const WEED_REACH := 110.0   # metres: water hides them further away

static var _cache := {}
static var _noise := {}               # [frequency, as normals, stretch] -> texture
static var _noise_lock := Mutex.new()   # prepare() runs on a worker
static var _wave_materials: Array[ShaderMaterial] = []   # those that draw the waves (_add_waves)
static var _heading := Vector3(0.0, 0.0, 1.0)            # from, to, turned (set_sea_heading)


static func get_material(material_name: StringName) -> Material:
	if not _cache.has(material_name):
		_cache[material_name] = _create(material_name)
	return _cache[material_name]


static func terrain() -> ShaderMaterial:
	return get_material(&"terrain") as ShaderMaterial


static func water() -> ShaderMaterial:
	return get_material(&"water") as ShaderMaterial


static func spray() -> ShaderMaterial:
	return get_material(&"spray") as ShaderMaterial


static func plants() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for kind in PLANTS:
		out.append(get_material(kind) as ShaderMaterial)
	return out


static func trees() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for kind in TREES:
		out.append(get_material(kind) as ShaderMaterial)
	return out


## Buildings and roads (Structures); the wires have nothing in common with them.
static func structures() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for kind: StringName in STRUCTURE_SHADERS:
		if kind != &"structure_wire":
			out.append(get_material(kind) as ShaderMaterial)
	return out


## Everything that is pushed aside by what moves through it.
static func pushed() -> Array[ShaderMaterial]:
	var out := plants()
	for kind in PUSHED + WEEDS:
		out.append(get_material(kind) as ShaderMaterial)
	return out


## The waves as the physics has them, for everything that draws them.
static func _add_waves(material: ShaderMaterial) -> void:
	_wave_materials.append(material)
	_show_heading(material)


## Everything the sun glitters on (sun_glitter_at in cloud_cover.gdshaderinc).
static func waters() -> Array[ShaderMaterial]:
	return [water(), get_material(&"water_far"), get_material(&"inland_water"), get_material(&"inland_water_turned")]


## The picture of the wind around (CloudLayer), for the whitecaps seen from afar.
static func set_sea_air(air: Texture2D) -> void:
	for material: ShaderMaterial in [water(), get_material(&"water_far") as ShaderMaterial]:
		material.set_shader_parameter(&"sea_air", air)


## Which way the waves run (Weather: sea_from, sea_to, sea_turned).
static func set_sea_heading(from: int, to: int, turned: float) -> void:
	var changed := from != _heading.x or to != _heading.y
	_heading = Vector3(from, to, turned)
	for material in _wave_materials:
		if changed:
			_show_heading(material)
		else:
			material.set_shader_parameter(&"sea_turned", turned)


static func _show_heading(material: ShaderMaterial) -> void:
	var from := int(_heading.x)
	var to := int(_heading.y)
	material.set_shader_parameter(&"waves", UnpPhysicsWorld.get_waves(from))
	material.set_shader_parameter(&"next_waves", UnpPhysicsWorld.get_waves(to))
	material.set_shader_parameter(&"sea_turned", _heading.z)
	# Foam drifts with the waves: a whole number of 4096 m in the sea's hour, as SEA_DRIFT.
	var drift := func(h: int) -> Vector2:
		var a := TAU * h / UnpPhysicsWorld.get_wave_headings()
		return Vector2(roundf(2.0 * cos(a)), roundf(2.0 * sin(a)))
	var a: Vector2 = drift.call(from)
	var b: Vector2 = drift.call(to)
	material.set_shader_parameter(&"foam_drift", Vector4(a.x, a.y, b.x, b.y))


## Makes the noise everything uses, so it is ready when the materials are. Takes a while: meant for
## a worker, behind the loading screen.
static func prepare() -> void:
	for kind: Array in [[0.012], [0.02, true]]:
		noise_texture.callv(kind)
	leaf_texture()


## Tiling noise. Made the first time it is asked for; materials that want the same share it.
static func noise_texture(frequency: float, as_normal := false, stretch := Vector2.ONE) -> Texture2D:
	var key := [frequency, as_normal, stretch]
	_noise_lock.lock()
	if not _noise.has(key):
		var noise := FastNoiseLite.new()
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.frequency = frequency
		noise.fractal_octaves = 4
		var image := noise.get_seamless_image(int(512 * stretch.x), int(512 * stretch.y))
		if as_normal:
			image.convert(Image.FORMAT_RGBA8)
			image.bump_map_to_normal_map(6.0)
		image.generate_mipmaps(as_normal)
		_noise[key] = ImageTexture.create_from_image(image)
	var texture: Texture2D = _noise[key]
	_noise_lock.unlock()
	return texture


## Random numbers without any order, 64 x 64 of them (tree_far.gdshader: quick_noise).
static func chance_texture() -> Texture2D:
	_noise_lock.lock()
	if not _noise.has(&"chances"):
		var rng := RandomNumberGenerator.new()
		rng.seed = 19
		var bytes := PackedByteArray()
		for i in 64 * 64:
			bytes.append(rng.randi() & 255)
		_noise[&"chances"] = ImageTexture.create_from_image(Image.create_from_data(64, 64, false, Image.FORMAT_R8, bytes))
	var texture: Texture2D = _noise[&"chances"]
	_noise_lock.unlock()
	return texture


## Leaves lying over each other, to repeat in every direction (tree.gdshader): red = how light each
## is, with its rib, green = whether there is one; blue and alpha the same for needles.
static func leaf_texture() -> Texture2D:
	_noise_lock.lock()
	if not _noise.has(&"leaves"):
		const SIZE := 256
		var bytes := PackedByteArray()
		bytes.resize(SIZE * SIZE * 4)
		var rng := RandomNumberGenerator.new()
		rng.seed = 41
		for needles: bool in [false, true]:
			var channel := 2 if needles else 0
			for i in 620 if needles else 190:
				var at := Vector2(rng.randf(), rng.randf()) * SIZE
				var way := Vector2.from_angle(rng.randf_range(0.9, 2.2) if needles else rng.randf() * TAU)
				var half := rng.randf_range(13.0, 20.0)
				var wide := half * (0.1 if needles else rng.randf_range(0.42, 0.56))
				var tone := rng.randf_range(0.28, 0.82)
				var reach := ceili(half)
				for y in range(-reach, reach + 1):
					for x in range(-reach, reach + 1):
						var s := (x * way.x + y * way.y) / half      # -1..1 from stalk to tip
						if absf(s) >= 1.0:
							continue
						var t := (y * way.x - x * way.y) / wide
						var edge := (1.0 - s * s) * (1.0 - 0.35 * s)   # broadest below the middle
						if absf(t) > edge:
							continue
						var light := tone + 0.1 * signf(t) - (0.16 if absf(t) * wide < 0.8 and not needles else 0.0) - 0.22 * smoothstep(0.6, 1.0, absf(t) / edge)
						var p := (posmod(int(at.y) + y, SIZE) * SIZE + posmod(int(at.x) + x, SIZE)) * 4 + channel
						bytes[p] = clampi(int(light * 255.0), 0, 255)
						bytes[p + 1] = 255
		var image := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, bytes)
		image.generate_mipmaps()
		_noise[&"leaves"] = ImageTexture.create_from_image(image)
	var texture: Texture2D = _noise[&"leaves"]
	_noise_lock.unlock()
	return texture


static func _soft_dot() -> Texture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color.WHITE)
	gradient.set_color(1, Color(1, 1, 1, 0))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	return texture


static func _create(material_name: StringName) -> Material:
	match material_name:
		&"terrain":
			var m := ShaderMaterial.new()
			m.shader = TERRAIN_SHADER
			m.set_shader_parameter(&"detail_noise", noise_texture(0.012))
			return m
		&"water":
			var m := ShaderMaterial.new()
			m.shader = WATER_SHADER
			_add_waves(m)
			return m
		&"inland_water", &"inland_water_turned":
			var m := ShaderMaterial.new()
			m.shader = INLAND_WATER_SHADER
			m.render_priority = 1   # over the sea, which it fades into where a river ends
			m.set_shader_parameter(&"ripple_normal", noise_texture(0.02, true))
			m.set_shader_parameter(&"turn", Vector2.ONE if material_name == &"inland_water" else -Vector2.ONE)
			return m
		&"reef":
			var m := ShaderMaterial.new()
			m.shader = preload("res://assets/shaders/reef.gdshader")
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			return m
		&"spray":
			var m := ShaderMaterial.new()
			m.shader = SPRAY_SHADER
			_add_waves(m)
			return m
		&"mist":
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.vertex_color_use_as_albedo = true
			m.vertex_color_is_srgb = true
			m.albedo_color = Color(0.72, 0.77, 0.8, 0.3)
			m.albedo_texture = _soft_dot()
			m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
			m.billboard_keep_scale = true
			return m
		&"grass_shadow", &"shrub_shadow":
			var m := ShaderMaterial.new()
			m.shader = PLANT_SHADOW_SHADER
			m.render_priority = -10   # on the ground, under everything else that is transparent
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			m.set_shader_parameter(&"sway", _SWAY[material_name])
			return m
		&"water_far":
			var m := ShaderMaterial.new()
			m.shader = WATER_FAR_SHADER
			_add_waves(m)   # its whitecaps gather where the near sea's do
			return m
		&"grass", &"shrub", &"small_fern", &"pebble":
			var m := ShaderMaterial.new()
			m.shader = SCATTER_SHADER
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			match material_name:
				&"shrub", &"small_fern":
					m.set_shader_parameter(&"color_bottom", Color(0.26, 0.25, 0.14))
					m.set_shader_parameter(&"color_top", Color(0.42, 0.43, 0.24))
					m.set_shader_parameter(&"sway", _SWAY[&"shrub"])
				&"pebble":
					m.set_shader_parameter(&"color_bottom", Color(0.235, 0.225, 0.21))
					m.set_shader_parameter(&"color_top", Color(0.345, 0.33, 0.305))
					m.set_shader_parameter(&"stone", true)
			return m
		&"seagrass", &"weed":
			var m := ShaderMaterial.new()
			m.shader = preload("res://assets/shaders/seaweed.gdshader")
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			m.set_shader_parameter(&"fade_distance", WEED_REACH)
			if material_name == &"weed":
				m.set_shader_parameter(&"color_bottom", Color(0.1, 0.13, 0.05))
				m.set_shader_parameter(&"color_top", Color(0.34, 0.36, 0.12))
				m.set_shader_parameter(&"limp", 0.6)
			return m
		&"tree_wood", &"tree_leaves", &"bush_wood", &"bush_leaves":
			var m := ShaderMaterial.new()
			m.shader = TREE_SHADER
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			m.set_shader_parameter(&"leafy", material_name in [&"tree_leaves", &"bush_leaves"])
			m.set_shader_parameter(&"sway", 0.4 if material_name in PUSHED else 0.08)
			if material_name in [&"tree_leaves", &"bush_leaves"]:
				m.set_shader_parameter(&"leaves", leaf_texture())
			return m
		&"structure", &"structure_middle", &"structure_block", &"structure_way", &"structure_way_far", &"structure_wire":
			var m := ShaderMaterial.new()
			m.shader = STRUCTURE_SHADERS[material_name]
			if material_name != &"structure_wire":
				m.set_shader_parameter(&"noise", noise_texture(0.012))
				m.set_shader_parameter(&"reaches", UnpStructureView.get_reaches())
				m.set_shader_parameter(&"palette", ImageTexture.create_from_image(UnpStructureView.get_palette()))
			if material_name == &"structure_way_far":
				m.set_shader_parameter(&"plain_bands", true)
			return m
		&"tree_far":
			var m := ShaderMaterial.new()
			m.shader = TREE_FAR_SHADER
			m.set_shader_parameter(&"chances", chance_texture())
			return m
		&"editor_station":   # its colours are in the corners of its mesh (EditorStations.make_model)
			var m := StandardMaterial3D.new()
			m.vertex_color_use_as_albedo = true
			m.vertex_color_is_srgb = true
			m.roughness = 0.75
			return m
		&"vehicle":   # its colours are in the corners of its mesh
			var m := ShaderMaterial.new()
			m.shader = preload("res://assets/shaders/vehicle.gdshader")
			return m
		&"vehicle_glass":   # its windows near, and far away (opaque)
			var m := ShaderMaterial.new()
			m.shader = preload("res://assets/shaders/vehicle_glass.gdshader")
			return m
		&"vehicle_glass_far":
			var m := ShaderMaterial.new()
			m.shader = preload("res://assets/shaders/vehicle_glass_far.gdshader")
			return m
		&"player":
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.78, 0.42, 0.2)
			m.roughness = 0.7
			return m
		&"rain":
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color = Color(0.7, 0.76, 0.84, 0.28)
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA   # no thick streaks right before your eyes
			m.distance_fade_min_distance = 0.6
			m.distance_fade_max_distance = 5.0
			return m
		&"lightning":
			# Shaded + strong emission (unshaded output is capped at 1.0 and wouldn't glare).
			var m := StandardMaterial3D.new()
			m.albedo_color = Color.BLACK
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.emission_enabled = true
			m.emission = Color(0.8, 0.88, 1.0)
			m.emission_energy_multiplier = 12.0
			return m
	push_error("MaterialLibrary: unknown material '%s'" % material_name)
	return StandardMaterial3D.new()
