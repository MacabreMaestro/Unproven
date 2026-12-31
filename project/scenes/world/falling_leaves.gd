class_name FallingLeaves
extends GPUParticles3D
## Leaves falling from the trees near the camera, and in arctic winters snow blown off them
## (falling_leaves.gdshader). Every half second it asks the world for the leafy crowns around and
## hands the nearest over; the particles do the rest. None in deserts (no leafy trees there), none
## high up or under water. What each player sees is their own: nothing is sent.
## Settings graphics.falling_leaves: 0 off, 1 few, 2 many.

const REACH := 45.0                 # metres around the camera
const MOST_CROWNS := 48             # as falling_leaves.gdshader
const LOOK_EVERY := 0.5             # seconds
const AMOUNTS: Array[int] = [0, 440, 1400]
const LIFETIME := 9.0               # seconds, longest; most reach the ground before
const HIGHEST := 60.0               # m above the ground: from there none are seen

var _process_material: ShaderMaterial
var _surface: UnpWorldSurface
var _physics_world: UnpPhysicsWorld
var _since := LOOK_EVERY
var _wanted := 0


func setup(surface: UnpWorldSurface, physics_world: UnpPhysicsWorld) -> void:
	_surface = surface
	_physics_world = physics_world


func _ready() -> void:
	name = "FallingLeaves"
	_process_material = ShaderMaterial.new()
	_process_material.shader = preload("res://assets/shaders/falling_leaves.gdshader")
	process_material = _process_material
	var leaf := QuadMesh.new()
	leaf.size = Vector2.ONE
	var look := ShaderMaterial.new()
	look.shader = preload("res://assets/shaders/falling_leaf.gdshader")
	leaf.material = look
	draw_pass_1 = leaf
	lifetime = LIFETIME
	local_coords = false
	top_level = true   # the shader places them in the scene
	visibility_aabb = AABB(Vector3.ONE * -5000.0, Vector3.ONE * 10000.0)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emitting = false
	_read_setting()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "graphics" and key == "falling_leaves":
			_read_setting())


func _read_setting() -> void:
	_wanted = AMOUNTS[clampi(int(Settings.get_value("graphics", "falling_leaves")), 0, AMOUNTS.size() - 1)]
	if _wanted > 0 and amount != _wanted:
		amount = _wanted


## Called by WeatherEffects each frame. `allowed`: effects on, not the lowest quality, not under water.
func update(camera: Camera3D, wind: Vector2, above_ground: float, allowed: bool, delta: float) -> void:
	var on := allowed and _wanted > 0 and _surface != null and above_ground < HIGHEST
	if not on:
		emitting = false
		return
	_process_material.set_shader_parameter(&"wind", wind)
	_since += delta
	if _since < LOOK_EVERY and emitting:
		return
	_since = 0.0
	var place := _physics_world.to_world(camera.global_position)
	var found := _surface.get_crowns(place[0], place[2], REACH, MOST_CROWNS)
	var count := found.size() / 7
	var crowns := PackedVector4Array()
	var traits := PackedVector4Array()
	for i in count:
		var k := i * 7
		var height := found[k + 3]
		var middle := _physics_world.from_world(found[k], found[k + 1] + height * 0.68, found[k + 2])
		var ground := _physics_world.from_world(found[k], found[k + 1], found[k + 2])
		crowns.append(Vector4(middle.x, middle.y, middle.z, height * 0.26))
		traits.append(Vector4(found[k + 4], found[k + 5], ground.y, found[k + 6]))
	crowns.resize(MOST_CROWNS)
	traits.resize(MOST_CROWNS)
	_process_material.set_shader_parameter(&"crowns", crowns)
	_process_material.set_shader_parameter(&"crown_traits", traits)
	_process_material.set_shader_parameter(&"crown_count", count)
	emitting = count > 0
