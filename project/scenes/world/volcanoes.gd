class_name Volcanoes
extends Node3D
## What makes the world's volcanoes (WorldSurface::place_volcanoes) look alive:
##   - a smoke column from each crater, thicker and taller the larger it is, bent by the wind and
##     seen from far away;
##   - a red glow above the crater that lights the smoke and shows at night from afar;
##   - close up, boulders strewn over the crater and wisps of steam rising from its cracks.
## The black rock and the glowing magma in its cracks are the ground's (terrain.gdshader: the
## nearest volcanoes are handed to it). Only volcanoes within REACH of the camera get any of it.
##
## Multiplayer: from the map and the weather alone; nothing is sent.

const REACH := 120000.0          # metres
const LIGHT_REACH := 15000.0
const CLOSE_REACH := 4000.0      # boulders and steam
const MOST_SHOWN_ON_GROUND := 4  # as terrain.gdshader

@export var physics_world: UnpPhysicsWorld
@export var weather: Weather

var _surface: UnpWorldSurface
var _volcanoes: Array = []       # from UnpWorldSurface.get_volcanoes()
var _shown := {}                 # index -> {root, plume, glow, light, close}
var _check := 0.0
var _on_ground := PackedVector4Array()

static var _glow_material: StandardMaterial3D
static var _boulder_material: StandardMaterial3D


func setup(surface: UnpWorldSurface) -> void:
	_surface = surface
	_volcanoes = surface.get_volcanoes()


func _exit_tree() -> void:
	MaterialLibrary.terrain().set_shader_parameter(&"volcano_count", 0)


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
	var nearest: Array = []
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
		(parts.close as Node3D).visible = away < CLOSE_REACH
		nearest.append([away, v])
	_show_on_ground(nearest)


## The nearest few, for the ground's black rock and magma (terrain.gdshader), on the flat plane.
func _show_on_ground(nearest: Array) -> void:
	nearest.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var list := PackedVector4Array()
	for k in mini(nearest.size(), MOST_SHOWN_ON_GROUND):
		var v: Dictionary = nearest[k][1]
		list.append(Vector4(float(v.x) - physics_world.get_origin_x(), float(v.z) - physics_world.get_origin_z(), v.crater, v.radius))
	if list == _on_ground:
		return
	_on_ground = list.duplicate()
	var count := list.size()
	list.resize(MOST_SHOWN_ON_GROUND)
	MaterialLibrary.terrain().set_shader_parameter(&"volcanoes", list)
	MaterialLibrary.terrain().set_shader_parameter(&"volcano_count", count)


func _build(v: Dictionary) -> Dictionary:
	var crater: float = v.crater
	var depth: float = float(v.rim) - float(v.floor)
	# 0 a small volcano, 1 a large one: its smoke grows with it.
	var size := smoothstep(500.0, 6000.0, float(v.radius))
	var root := Node3D.new()
	add_child(root)
	var at := physics_world.from_world(v.x, v.floor, v.z)
	root.global_transform = Transform3D(physics_world.get_upright(at), at)
	var plume := SmokePlume.new()
	plume.width = crater * lerpf(0.35, 0.6, size)
	plume.rise = lerpf(500.0, 3200.0, size)
	plume.color = Color(0.21, 0.2, 0.19, lerpf(0.35, 0.65, size))
	plume.near_range = maxf(6000.0, plume.rise * 3.0)
	plume.position = Vector3.UP * depth * 0.3
	root.add_child(plume)
	# The glow: seen from afar, mostly at night (it is added to what is behind it).
	var glow := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * crater * 1.2
	glow.mesh = quad
	var material := _glow().duplicate() as StandardMaterial3D
	# Only from afar: close up the crater itself, its cracks and light show it.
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
	var close := _build_close(v)
	root.add_child(close)
	return {root = root, plume = plume, glow = glow, light = light, close = close}


## Boulders over the crater and its rim, and steam from its floor. The same for everyone: from the
## volcano's place.
func _build_close(v: Dictionary) -> Node3D:
	var close := Node3D.new()
	close.visible = false
	var crater: float = v.crater
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([roundi(float(v.x)), roundi(float(v.z)), 41])
	var count := clampi(roundi(crater * 0.25), 40, 260)
	var boulders := MultiMesh.new()
	boulders.transform_format = MultiMesh.TRANSFORM_3D
	boulders.mesh = ScatterMeshes.stone(ScatterMeshes.Stone.POINTED)
	boulders.instance_count = count
	for k in count:
		# More of them toward the rim, where they fell from.
		var r := crater * 1.15 * sqrt(rng.randf())
		var a := rng.randf() * TAU
		var x := float(v.x) + cos(a) * r
		var z := float(v.z) + sin(a) * r
		var ground := _surface.get_height(x, z)
		var size := rng.randf_range(1.8, 4.0) * (1.0 + 2.5 * pow(rng.randf(), 4.0))   # now and then a big one
		var turn := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(size, size * rng.randf_range(0.6, 1.0), size))
		boulders.set_instance_transform(k, Transform3D(turn, Vector3(x - float(v.x), ground - float(v.floor) - size * 0.15, z - float(v.z))))
	var stones := MultiMeshInstance3D.new()
	stones.multimesh = boulders
	stones.material_override = _boulder()
	stones.visibility_range_end = CLOSE_REACH
	close.add_child(stones)
	# Wisps of steam from the cracks: a few, small and pale.
	for k in 5:
		var r := crater * 0.7 * sqrt(rng.randf())
		var a := rng.randf() * TAU
		var x := float(v.x) + cos(a) * r
		var z := float(v.z) + sin(a) * r
		var steam := SmokePlume.new()
		steam.width = 6.0
		steam.rise = 40.0
		steam.color = Color(0.85, 0.85, 0.83, 0.22)
		steam.far_range = 2500.0
		steam.near_range = 0.0
		steam.heavy = false
		steam.position = Vector3(x - float(v.x), _surface.get_height(x, z) - float(v.floor) + 1.0, z - float(v.z))
		close.add_child(steam)
	return close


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


static func _boulder() -> StandardMaterial3D:
	if _boulder_material:
		return _boulder_material
	_boulder_material = StandardMaterial3D.new()
	_boulder_material.albedo_color = Color(0.08, 0.075, 0.072)
	_boulder_material.roughness = 0.92
	return _boulder_material


## For the performance overlay and tests.
func shown_count() -> int:
	return _shown.size()
