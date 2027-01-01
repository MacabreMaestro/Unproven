class_name WaterSplashes
extends MultiMeshInstance3D
## Water thrown up where something falls into it or runs through it (water_splash.gdshader): one kind
## of splash for everything, from a foot to a ship, of any size. WaterMotion says where and how large.
## Everything about them after that is worked out by the graphics card: a splash costs one instance.

const MOST := 192
const TURN := 60.0               # seconds after which the shader's clock starts over
const SIDES := 18
const DROPS := 26
const PUFFS := 5

var _clock := 0.0
var _next := 0
var _live := 0.0                 # seconds until the last one is over
var _look := ShaderMaterial.new()
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	name = "WaterSplashes"
	top_level = true   # placed in the scene
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_look.shader = preload("res://assets/shaders/water_splash.gdshader")
	_look.render_priority = 3   # after the water
	_look.set_shader_parameter(&"turn", TURN)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.use_colors = true
	multimesh.mesh = _make_mesh()
	multimesh.instance_count = MOST
	custom_aabb = AABB(Vector3.ONE * -5000.0, Vector3.ONE * 10000.0)
	clear()


func _make_mesh() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corner := func(at: Vector3, uv: Vector2, part: float) -> void:
		tool.set_uv(uv)
		tool.set_uv2(Vector2(part, 0.0))
		tool.add_vertex(at)
	const SQUARE: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for i in SIDES:
		var a := Vector2.from_angle(TAU * i / SIDES)
		var b := Vector2.from_angle(TAU * (i + 1) / SIDES)
		for p in SQUARE:
			var along := a if p.x < 0.0 else b
			corner.call(Vector3(along.x, 0.0, along.y), Vector2((i + p.x * 0.5 + 0.5) / SIDES, p.y * 0.5 + 0.5), 1.0)
	for i in DROPS + PUFFS:
		for p in SQUARE:
			corner.call(Vector3(p.x, p.y, 0.0), p * 0.5 + Vector2(0.5, 0.5), 2.0 + i)
	var mesh := tool.commit()
	mesh.surface_set_material(0, _look)
	return mesh


## A splash `size` metres large at a place on the water. `thrown`: how the water is thrown besides
## (m/s, in the scene); `crown` 0..1: how much it opens like something had fallen in.
func add(at: Vector3, size: float, thrown := Vector3.ZERO, crown := 1.0) -> void:
	var lasts := 1.15 * sqrt(size) + 0.25   # as long as its drops fly
	multimesh.set_instance_transform(_next, Transform3D(Basis.from_scale(Vector3.ONE * size), at))
	multimesh.set_instance_custom_data(_next, Color(_clock, _rng.randf(), lasts, crown))
	multimesh.set_instance_color(_next, Color(thrown.x, thrown.y, thrown.z))
	_next = (_next + 1) % MOST
	_live = maxf(_live, lasts)


func update(upright: Basis, color: Color, delta: float) -> void:
	_clock = fposmod(_clock + delta, TURN)
	_live = maxf(_live - delta, 0.0)
	visible = _live > 0.0
	if visible:
		_look.set_shader_parameter(&"clock", _clock)
		_look.set_shader_parameter(&"up", upright.y)
		_look.set_shader_parameter(&"tint", color)


## The scene's origin moved: they go with it.
func shift(move: Transform3D) -> void:
	for i in MOST:
		var one := multimesh.get_instance_transform(i)
		one.origin = move * one.origin
		multimesh.set_instance_transform(i, one)


func clear() -> void:
	_live = 0.0
	visible = false
	for i in MOST:
		multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
