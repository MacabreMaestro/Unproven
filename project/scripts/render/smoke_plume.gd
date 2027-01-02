class_name SmokePlume
extends Node3D
## A column of smoke, for anything from a chimney to a volcano: set `width` and `rise` (metres)
## and keep `wind` up to date (m/s, in the plume's own frame: +y its up); the plume leans and
## drifts with it. Its puffs move with the node, so moving the scene's origin never tears it.
##
## Two layers, both GPU particles drawn as soft, lit billboards (cheap: no volumes are traced),
## drawn after the clouds so that clouds farther away never hide them (smoke_puff.gdshader):
##   far:  a few very large puffs, all that shows from afar, and enough on its own;
##   near: many smaller, denser puffs that give the column its body close up. Only within
##         `near_range` and only with the Particle effects setting on.
## Beyond `far_range` nothing is drawn. Each plume costs one or two draw calls.
##
## Multiplayer: purely a look. Whatever starts a plume (a volcano, a fire) is what is shared.

@export var width := 40.0              # metres across where it comes out
@export var rise := 300.0              # metres it climbs before it has spread out and faded
@export var color := Color(0.22, 0.21, 0.2, 0.55)
@export var far_range := 90000.0
@export var near_range := 6000.0
@export var heavy := true              # allowed the near layer

var wind := Vector3.ZERO

var _far: GPUParticles3D
var _near: GPUParticles3D
var _check := 0.0

static var _puff_texture: Texture2D
const _PUFF_SHADER := preload("res://assets/shaders/smoke_puff.gdshader")


func _ready() -> void:
	_far = _layer(16, 0.55, 2.6)
	_near = _layer(90, 0.22, 1.0)
	_near.emitting = false
	_apply_wind()


func _layer(amount: int, size_share: float, life_scale: float) -> GPUParticles3D:
	var climb := clampf(rise / 30.0, 2.0, 40.0)   # m/s
	var life := rise / climb * life_scale
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = width * 0.35
	process.direction = Vector3.UP
	process.spread = 12.0
	process.initial_velocity_min = climb * 0.8
	process.initial_velocity_max = climb * 1.2
	process.damping_min = climb / (life * 0.9)   # it slows as it spreads, to a stop near its end
	process.damping_max = climb / (life * 0.6)
	process.angle_min = -180.0
	process.angle_max = 180.0
	process.angular_velocity_min = -8.0
	process.angular_velocity_max = 8.0
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.25))
	grow.add_point(Vector2(1.0, 1.0))
	process.scale_curve = _curve_texture(grow)
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0.0))
	fade.set_color(1, Color(1, 1, 1, 0.0))
	fade.add_point(0.12, Color(1, 1, 1, 1.0))
	fade.add_point(0.55, Color(1, 1, 1, 0.7))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	process.color_ramp = ramp
	var particles := GPUParticles3D.new()
	particles.amount = amount
	particles.lifetime = life
	particles.preprocess = life
	particles.process_material = process
	particles.local_coords = true
	particles.fixed_fps = 15   # slow, large puffs: no need for more
	particles.visibility_aabb = AABB(Vector3(-rise * 3.0, -width, -rise * 3.0), Vector3(rise * 6.0, rise * 2.5, rise * 6.0))
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	var size := maxf(width, rise * size_share)
	quad.size = Vector2(size, size)
	quad.material = puff_material(color, size * 0.3)
	particles.draw_pass_1 = quad
	add_child(particles)
	return particles


## For puffs of anything. `soft`: metres over which they fade where they meet the ground.
static func puff_material(albedo: Color, soft: float) -> ShaderMaterial:
	var draw := ShaderMaterial.new()
	draw.shader = _PUFF_SHADER
	draw.render_priority = 101   # after the clouds (CloudLayer), which fade it only where nearer
	draw.set_shader_parameter(&"albedo", albedo)
	draw.set_shader_parameter(&"puff", _texture())
	draw.set_shader_parameter(&"proximity_fade_distance", soft)
	return draw


static func _curve_texture(curve: Curve) -> CurveTexture:
	var texture := CurveTexture.new()
	texture.curve = curve
	return texture


## A soft, lumpy puff, made once for every plume.
static func _texture() -> Texture2D:
	if _puff_texture:
		return _puff_texture
	var noise := FastNoiseLite.new()
	noise.frequency = 0.06
	noise.fractal_octaves = 3
	var size := 64
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - size * 0.5, y + 0.5 - size * 0.5).length() / (size * 0.5)
			var lump := 0.6 + 0.4 * noise.get_noise_2d(x, y)
			var a := clampf((1.0 - smoothstep(0.35, 1.0, d)) * lump * 1.4, 0.0, 1.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	image.generate_mipmaps()
	_puff_texture = ImageTexture.create_from_image(image)
	return _puff_texture


## While the vehicle editor is open every plume holds still (World._hold_still()).
static var frozen := false


func _process(delta: float) -> void:
	var speed := 0.0 if frozen else 1.0
	if _far.speed_scale != speed:
		_far.speed_scale = speed
		_near.speed_scale = speed
	_check -= delta
	if _check > 0.0:
		return
	_check = 0.5
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var far := camera.global_position.distance_to(global_position)
	_far.visible = far < far_range
	_far.emitting = _far.visible
	var near := heavy and far < near_range and bool(Settings.get_value("graphics", "effects"))
	if _near.emitting != near:
		_near.emitting = near
	_apply_wind()


func _apply_wind() -> void:
	# Drifts with the wind (a pull toward its speed), a little slower than it.
	for layer: GPUParticles3D in [_far, _near]:
		if layer:
			(layer.process_material as ParticleProcessMaterial).gravity = wind * 0.06


## For the performance overlay.
func particle_count() -> int:
	return (_far.amount if _far.emitting else 0) + (_near.amount if _near.emitting else 0)
