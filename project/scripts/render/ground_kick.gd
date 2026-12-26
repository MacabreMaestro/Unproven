class_name GroundKick
extends Node3D
## Bursts of sand, snow or mud from the ground (kick.gdshader), drawn with the same soft grains as
## what the wind blows along (streak.gdshader). A few emitters take turns, so quick bursts don't
## cut each other off; an emitter that has nothing to do costs nothing.

const EMITTERS := 10
const GRAINS := 160
const SAND := Color(0.82, 0.62, 0.4, 0.85)
const SNOW := Color(0.95, 0.97, 1.0, 0.8)
const SOIL := Color(0.42, 0.36, 0.27, 0.55)

var light := Vector3.ONE   # what the sky's light does to their colour
var _emitters: Array[GPUParticles3D] = []
var _next := 0


## The world stands still (photo mode's pause): the grains hang where they are.
func set_held(on: bool) -> void:
	for one in _emitters:
		one.speed_scale = 0.0 if on else 1.0


func _ready() -> void:
	for i in EMITTERS:
		var process := ShaderMaterial.new()
		process.shader = preload("res://assets/shaders/kick.gdshader")
		var draw := ShaderMaterial.new()
		draw.shader = preload("res://assets/shaders/streak.gdshader")
		draw.set_shader_parameter(&"near_fade", 0.12)
		draw.set_shader_parameter(&"round_", 1.0)
		var quad := QuadMesh.new()
		quad.size = Vector2.ONE
		quad.material = draw
		var one := GPUParticles3D.new()
		one.amount = GRAINS
		one.one_shot = true
		one.explosiveness = 0.93
		one.emitting = false
		one.local_coords = false
		one.process_material = process
		one.draw_pass_1 = quad
		one.top_level = true
		one.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		one.visibility_aabb = AABB(Vector3.ONE * -6.0, Vector3.ONE * 12.0)
		add_child(one)
		_emitters.append(one)


## The colour of what comes off this kind of ground (UnpWorldSurface.get_materials).
static func color_of(kind: Color) -> Color:
	return SOIL.lerp(SAND, kind.g).lerp(SNOW, kind.b)


## One burst at a place in the scene. `normal` of the ground there, `push` in m/s. `options`:
## amount 0..1, width (m, of a grain), lasts (s), weight (m/s2), drag (1/s), scatter, patch, drift.
func burst(at: Vector3, normal: Vector3, push: Vector3, color: Color, options := {}) -> void:
	var one := _emitters[_next]
	_next = (_next + 1) % EMITTERS
	var along := push.slide(normal)
	along = along.normalized() if along.length() > 0.01 else normal.cross(Vector3(0.31, 0.2, 0.93)).normalized()
	var process: ShaderMaterial = one.process_material
	process.set_shader_parameter(&"origin", at)
	process.set_shader_parameter(&"ground", Basis(normal.cross(along), normal, along))
	process.set_shader_parameter(&"push", push)
	process.set_shader_parameter(&"scatter", options.get("scatter", 0.5))
	process.set_shader_parameter(&"patch_size", options.get("patch", Vector2(0.05, 0.1)))
	process.set_shader_parameter(&"weight", options.get("weight", 6.0))
	process.set_shader_parameter(&"drag", options.get("drag", 1.5))
	process.set_shader_parameter(&"drift", options.get("drift", Vector3.ZERO))
	var draw: ShaderMaterial = (one.draw_pass_1 as QuadMesh).material
	draw.set_shader_parameter(&"tint", Color(color.r * light.x, color.g * light.y, color.b * light.z, color.a))
	draw.set_shader_parameter(&"width", options.get("width", 0.04))
	one.global_position = at
	one.lifetime = options.get("lasts", 0.8)
	one.amount_ratio = clampf(options.get("amount", 1.0), 0.0, 1.0)
	one.restart()
	one.emitting = true
