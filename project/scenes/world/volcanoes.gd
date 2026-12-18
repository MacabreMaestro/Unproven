class_name Volcanoes
extends Node3D
## What makes the world's volcanoes (WorldSurface::place_volcanoes) look alive: a dark smoke
## plume from each crater, drifting with the wind and seen from far away, a red glow in the crater
## that lights the smoke and shows at night from afar, and glowing patches on the crater floor,
## drawn only close up. Only volcanoes within REACH of the camera get any of it.
##
## Multiplayer: from the seed and the weather alone; nothing is sent.

const REACH := 120000.0          # metres
const LIGHT_REACH := 15000.0
const PATCHES_REACH := 3000.0

@export var physics_world: UnpPhysicsWorld
@export var weather: Weather

var _volcanoes: Array = []       # from UnpWorldSurface.get_volcanoes()
var _shown := {}                 # index -> {root, plume, glow, light, patches}
var _check := 0.0

static var _glow_material: StandardMaterial3D
static var _patch_material: ShaderMaterial


func setup(surface: UnpWorldSurface) -> void:
	_volcanoes = surface.get_volcanoes()


func _process(delta: float) -> void:
	if _volcanoes.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var place := physics_world.to_world(camera.global_position)
	_check -= delta
	if _check <= 0.0:
		_check = 1.0
		for i in _volcanoes.size():
			var v: Dictionary = _volcanoes[i]
			var away := Vector2(float(v.x) - place[0], float(v.z) - place[2]).length()
			if away < REACH and not _shown.has(i):
				_shown[i] = _build(v)
			elif away > REACH * 1.1 and _shown.has(i):
				(_shown[i].root as Node).queue_free()
				_shown.erase(i)
	for i: int in _shown:
		var v: Dictionary = _volcanoes[i]
		var parts: Dictionary = _shown[i]
		var root: Node3D = parts.root
		var at := physics_world.from_world(v.x, v.floor, v.z)
		root.global_transform = Transform3D(physics_world.get_upright(at), at)
		# In the volcano's own frame (map directions, +y up), as the plume wants it.
		(parts.plume as SmokePlume).wind = weather.wind_at(at) if weather else Vector3.ZERO
		var away := camera.global_position.distance_to(at)
		(parts.light as OmniLight3D).visible = away < LIGHT_REACH
		(parts.patches as Node3D).visible = away < PATCHES_REACH


func _build(v: Dictionary) -> Dictionary:
	var crater: float = v.crater
	var depth: float = float(v.rim) - float(v.floor)
	var root := Node3D.new()
	add_child(root)
	var at := physics_world.from_world(v.x, v.floor, v.z)
	root.global_transform = Transform3D(physics_world.get_upright(at), at)
	var plume := SmokePlume.new()
	plume.width = crater * 0.6
	plume.rise = clampf(crater * 8.0, 600.0, 2200.0)
	plume.color = Color(0.2, 0.19, 0.18, 0.6)
	plume.near_range = maxf(6000.0, plume.rise * 3.0)
	plume.position = Vector3.UP * depth * 0.3
	root.add_child(plume)
	# The glow: seen from afar, mostly at night (it is added to what is behind it).
	var glow := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * crater * 1.2
	glow.mesh = quad
	var material := _glow().duplicate() as StandardMaterial3D
	# Only from afar: close up the crater itself, its patches and light show it.
	material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	material.distance_fade_min_distance = crater * 3.0
	material.distance_fade_max_distance = crater * 8.0
	glow.material_override = material
	glow.position = Vector3.UP * (depth + crater * 0.3)   # where it lights the smoke, above the rim
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow.visibility_range_end = 60000.0
	root.add_child(glow)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.42, 0.15)
	light.light_energy = 6.0
	light.omni_range = crater * 2.5
	light.position = Vector3.UP * depth * 0.6
	light.shadow_enabled = false
	root.add_child(light)
	var patches := Node3D.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([v.x, v.z])
	for k in 6:
		var patch := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2.ONE * crater * rng.randf_range(0.12, 0.3)
		patch.mesh = plane
		patch.material_override = _patch()
		var a := rng.randf() * TAU
		var r := rng.randf() * crater * 0.35
		patch.position = Vector3(cos(a) * r, 0.4, sin(a) * r)
		patch.rotation.y = rng.randf() * TAU
		patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		patches.add_child(patch)
	root.add_child(patches)
	return {root = root, plume = plume, glow = glow, light = light, patches = patches}


static func _glow() -> StandardMaterial3D:
	if _glow_material:
		return _glow_material
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1.0, 0.45, 0.15, 0.55))
	gradient.set_color(1, Color(1.0, 0.2, 0.05, 0.0))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	_glow_material = StandardMaterial3D.new()
	_glow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glow_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_glow_material.albedo_texture = texture
	_glow_material.no_depth_test = false
	return _glow_material


static func _patch() -> ShaderMaterial:
	if _patch_material:
		return _patch_material
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add;
uniform sampler2D lumps : filter_linear_mipmap;
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float n = texture(lumps, UV * 1.3 + vec2(TIME * 0.004, 0.0)).r;
	float hot = smoothstep(0.45, 0.75, n) * (1.0 - smoothstep(0.55, 1.0, d));
	float flicker = 0.85 + 0.15 * sin(TIME * 1.7 + n * 12.0);
	ALBEDO = mix(vec3(0.7, 0.08, 0.0), vec3(1.0, 0.55, 0.1), smoothstep(0.65, 0.9, n)) * hot * flicker * 3.0;
}
"""
	var noise := NoiseTexture2D.new()
	noise.noise = FastNoiseLite.new()
	noise.seamless = true
	noise.width = 128
	noise.height = 128
	noise.generate_mipmaps = true
	_patch_material = ShaderMaterial.new()
	_patch_material.shader = shader
	_patch_material.set_shader_parameter(&"lumps", noise)
	return _patch_material


## For the performance overlay and tests.
func shown_count() -> int:
	return _shown.size()
