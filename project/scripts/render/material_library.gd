class_name MaterialLibrary
extends RefCounted
## Shared materials, created once and cached (same Material = fewer GPU state changes).
## Everything is procedural (noise textures), so the game needs no texture assets yet.
## PLANTS are in pairs: each one and its shadow on the ground.
##   MaterialLibrary.get_material(&"timber")   blocks: timber, stone, steel, glass
##   get_material(&"grass") / (&"shrub") / (&"pebble") small things on the ground, (&"player")
##   TREES / trees(): the models of trees and bushes, and the pictures of them far away
##   MaterialLibrary.terrain() / water() / get_material(&"water_far") / (&"inland_water") / ghost(valid); get_material(&"rain") / (&"lightning")

const TERRAIN_SHADER := preload("res://assets/shaders/terrain.gdshader")
const WATER_SHADER := preload("res://assets/shaders/water.gdshader")
const WATER_FAR_SHADER := preload("res://assets/shaders/water_far.gdshader")
const INLAND_WATER_SHADER := preload("res://assets/shaders/inland_water.gdshader")
const SCATTER_SHADER := preload("res://assets/shaders/scatter.gdshader")
const GLASS_SHADER := preload("res://assets/shaders/glass.gdshader")

const PLANT_SHADOW_SHADER := preload("res://assets/shaders/plant_shadow.gdshader")
const SPRAY_SHADER := preload("res://assets/shaders/spray.gdshader")
const PLANTS: Array[StringName] = [&"grass", &"grass_shadow", &"shrub", &"shrub_shadow"]
const _SWAY := {&"grass": 1.0, &"grass_shadow": 1.0, &"shrub": 0.4, &"shrub_shadow": 0.4}

const TREE_SHADER := preload("res://assets/shaders/tree.gdshader")
const TREE_FAR_SHADER := preload("res://assets/shaders/tree_far.gdshader")
const TREES: Array[StringName] = [&"tree_wood", &"tree_leaves", &"bush_wood", &"bush_leaves", &"tree_far"]
const PUSHED: Array[StringName] = [&"bush_wood", &"bush_leaves"]   # trees stand, bushes give way

static var _cache := {}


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


## Everything that is pushed aside by what moves through it.
static func pushed() -> Array[ShaderMaterial]:
	var out := plants()
	for kind in PUSHED:
		out.append(get_material(kind) as ShaderMaterial)
	return out


## The four pictures of leaves (UnpWorldSurface.make_leaf_picture) side by side.
static func leaf_pictures() -> Texture2D:
	if not _cache.has(&"leaf_pictures"):
		const SIDE := 512
		var all := Image.create_empty(SIDE * 4, SIDE, false, Image.FORMAT_LA8)
		for i in 4:
			var one := UnpWorldSurface.make_leaf_picture(i, SIDE)
			one.clear_mipmaps()
			all.blit_rect(one, Rect2i(0, 0, SIDE, SIDE), Vector2i(i * SIDE, 0))
		all.generate_mipmaps()
		_cache[&"leaf_pictures"] = ImageTexture.create_from_image(all)
	return _cache[&"leaf_pictures"]


## The waves as the physics has them, for everything that draws them.
static func _add_waves(material: ShaderMaterial) -> void:
	material.set_shader_parameter(&"waves", UnpPhysicsWorld.get_waves())


static func ghost(valid: bool) -> Material:
	return get_material(&"ghost_valid" if valid else &"ghost_invalid")


## Tiling noise, made in the background the first time it is drawn.
static func noise_texture(frequency: float, seamless := true, as_normal := false,
		stretch := Vector2.ONE) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = frequency
	noise.fractal_octaves = 4
	var texture := NoiseTexture2D.new()
	texture.width = int(512 * stretch.x)
	texture.height = int(512 * stretch.y)
	texture.seamless = seamless
	texture.as_normal_map = as_normal
	texture.bump_strength = 6.0
	texture.generate_mipmaps = true
	texture.noise = noise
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
			m.set_shader_parameter(&"ripple_normal", noise_texture(0.02, true, true))
			_add_waves(m)
			return m
		&"inland_water", &"inland_water_turned":
			var m := ShaderMaterial.new()
			m.shader = INLAND_WATER_SHADER
			m.set_shader_parameter(&"ripple_normal", noise_texture(0.02, true, true))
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
			return m
		&"grass", &"shrub", &"pebble":
			var m := ShaderMaterial.new()
			m.shader = SCATTER_SHADER
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			match material_name:
				&"shrub":
					m.set_shader_parameter(&"color_bottom", Color(0.2, 0.19, 0.1))
					m.set_shader_parameter(&"color_top", Color(0.42, 0.43, 0.24))
					m.set_shader_parameter(&"sway", _SWAY[&"shrub"])
				&"pebble":
					m.set_shader_parameter(&"color_bottom", Color(0.3, 0.29, 0.28))
					m.set_shader_parameter(&"color_top", Color(0.46, 0.45, 0.43))
					m.set_shader_parameter(&"stone", true)
			return m
		&"tree_wood", &"tree_leaves", &"bush_wood", &"bush_leaves":
			var m := ShaderMaterial.new()
			m.shader = TREE_SHADER
			m.set_shader_parameter(&"noise", noise_texture(0.012))
			m.set_shader_parameter(&"leaf_pictures", leaf_pictures())
			m.set_shader_parameter(&"leafy", material_name in [&"tree_leaves", &"bush_leaves"])
			m.set_shader_parameter(&"sway", 0.3 if material_name in PUSHED else 0.07)
			return m
		&"tree_far":
			var m := ShaderMaterial.new()
			m.shader = TREE_FAR_SHADER
			return m
		&"player":
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.78, 0.42, 0.2)
			m.roughness = 0.7
			return m
		&"timber":
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.62, 0.45, 0.28)
			m.albedo_texture = noise_texture(0.03, true, false, Vector2(0.25, 1.0))   # stretched = grain
			m.roughness = 0.72
			m.normal_enabled = true
			m.normal_texture = noise_texture(0.05, true, true, Vector2(0.25, 1.0))
			m.normal_scale = 0.35
			return m
		&"stone":
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.58, 0.57, 0.55)
			m.albedo_texture = noise_texture(0.04)
			m.roughness = 0.9
			m.normal_enabled = true
			m.normal_texture = noise_texture(0.06, true, true)
			m.normal_scale = 0.8
			return m
		&"steel":
			var m := StandardMaterial3D.new()
			m.albedo_color = Color(0.56, 0.6, 0.66)
			m.metallic = 1.0
			m.roughness = 0.32
			m.roughness_texture = noise_texture(0.08)
			m.anisotropy_enabled = true
			m.anisotropy = 0.4
			return m
		&"glass":
			# Real screen-space refraction (see glass.gdshader): what's behind is bent by the block.
			var m := ShaderMaterial.new()
			m.shader = GLASS_SHADER
			m.set_shader_parameter(&"waviness", noise_texture(0.02, true, true))
			return m
		&"ghost_valid", &"ghost_invalid":
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var color := Color(0.45, 0.95, 0.6, 0.32) if material_name == &"ghost_valid" else Color(1.0, 0.3, 0.3, 0.32)
			m.albedo_color = color
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.no_depth_test = false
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
