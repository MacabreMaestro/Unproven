class_name Bugs
extends MultiMeshInstance3D
## Bugs in small clouds that hover over lakes and rivers and in the woods, most of all in rainforest
## (bugs.gdshader), a few of them glow-bugs, more of them the darker it is. Where the clouds are is
## given by the place alone, so everyone sees them in the same places, and they are there again when
## one comes back; how each bug flies is worked out by the graphics card. In wind and rain hardly any
## are about. None in the desert away from water, in the cold, out at sea or under water.
##
## Squares around the camera are looked at one in a frame, nearest first; zooming, those further along
## the view too.

const SQUARE := 12.0             # metres; at most one cloud in each
const REACH := 42.0              # metres around the camera, as many times that as it magnifies
const MOST_ZOOM := 4.0
const MOST := 110                # clouds shown at once
const IN_CLOUD := 24
const LOOK_EVERY := 0.25         # seconds
const KEPT := 4000               # squares remembered
const GLOW_BY_WATER := 0.1       # share of them that glow at night
const GLOW_IN_WOODS := 0.08
const GLOW_BY_DAY := 0.01
const TURN := 600.0              # seconds after which the shader's clock starts over

var _physics_world: UnpPhysicsWorld
var _surface: UnpWorldSurface
var _squares := {}               # Vector2i -> null (none) or [x, altitude, z, chance, share that glows, wide, two random numbers]
var _next_ones: Array[Vector2i] = []   # squares to look at next, nearest first
var _clock := 0.0
var _since := LOOK_EVERY
var _look := ShaderMaterial.new()


func _init() -> void:
	name = "Bugs"
	top_level = true   # placed in the scene
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_look.shader = preload("res://assets/shaders/bugs.gdshader")
	_look.render_priority = 4   # after the water
	_look.set_shader_parameter(&"seen_to", REACH)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = _make_mesh()
	multimesh.instance_count = MOST
	multimesh.visible_instance_count = 0
	custom_aabb = AABB(Vector3.ONE * -5000.0, Vector3.ONE * 10000.0)
	visible = false


func _make_mesh() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	const CORNERS: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for i in IN_CLOUD:
		for corner in CORNERS:
			tool.set_uv(corner * 0.5 + Vector2(0.5, 0.5))
			tool.set_uv2(Vector2((i + 0.5) / IN_CLOUD, 0.0))
			tool.add_vertex(Vector3(corner.x, corner.y, 0.0))
	var mesh := tool.commit()
	mesh.surface_set_material(0, _look)
	return mesh


func setup(surface: UnpWorldSurface, physics_world: UnpPhysicsWorld) -> void:
	_surface = surface
	_physics_world = physics_world


## Called each frame. `allowed`: effects on, not the lowest quality, not under water; `calm`: 0..1,
## how little wind and rain there is; `night`: 0..1; `held`: the world stands still.
func update(camera: Camera3D, zoom: float, above_ground: float, calm: float, night: float, allowed: bool, held: bool, delta: float) -> void:
	zoom = clampf(zoom, 1.0, MOST_ZOOM)
	visible = allowed and _surface != null and above_ground < REACH * zoom
	if not visible or held:
		return
	_clock = fposmod(_clock + delta, TURN)
	_look.set_shader_parameter(&"clock", _clock)
	_since += delta
	var place := _physics_world.to_world(camera.global_position)
	var here := Vector2(place[0], place[2])
	var upright := _physics_world.get_upright(camera.global_position)
	var ahead := -camera.global_basis.z
	var looks := Vector2(ahead.dot(upright.x), ahead.dot(upright.z)).normalized()
	if _since >= LOOK_EVERY:
		_since = 0.0
		_show(here, looks, zoom, calm, night)
	elif not _next_ones.is_empty():
		_look_at(_next_ones.pop_front())


func _show(here: Vector2, looks: Vector2, zoom: float, calm: float, night: float) -> void:
	if _squares.size() > KEPT:
		_squares.clear()
	var reach := REACH * zoom
	var narrow := cos(1.0 / zoom)
	var from := Vector2i(((here - Vector2.ONE * reach) / SQUARE).floor())
	var to := Vector2i(((here + Vector2.ONE * reach) / SQUARE).floor())
	var unknown: Array[Vector2i] = []
	var shown := 0
	for z in range(from.y, to.y + 1):
		for x in range(from.x, to.x + 1):
			var off := (Vector2(x, z) + Vector2(0.5, 0.5)) * SQUARE - here
			var away := off.length()
			if away > reach or (away > REACH and off.dot(looks) < away * narrow):
				continue
			var square := Vector2i(x, z)
			if not _squares.has(square):
				unknown.append(square)
				continue
			var cloud: Variant = _squares[square]
			if cloud == null or shown >= MOST:
				continue
			# The fewer are about, the fewer clouds, and those that go get thinner first.
			var many := clampf((float(cloud[3]) * calm - float(cloud[6])) * 6.0, 0.0, 1.0)
			if many <= 0.0:
				continue
			var at := _physics_world.from_world(cloud[0], cloud[1], cloud[2])
			multimesh.set_instance_transform(shown, Transform3D(_physics_world.get_upright(at), at))
			multimesh.set_instance_custom_data(shown, Color(float(cloud[7]), lerpf(0.3, 1.0, many), lerpf(GLOW_BY_DAY, float(cloud[4]), night), float(cloud[5])))
			shown += 1
	multimesh.visible_instance_count = shown
	var middle := here / SQUARE - Vector2(0.5, 0.5)
	unknown.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return Vector2(a).distance_squared_to(middle) < Vector2(b).distance_squared_to(middle))
	_next_ones = unknown


## What lives in a square: the same for everyone, whenever they come by.
func _look_at(square: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([square.x, square.y, 7411])
	var x := (square.x + rng.randf()) * SQUARE
	var z := (square.y + rng.randf()) * SQUARE
	var lives := _surface.get_habitat(x, z)
	var height := lives[0]
	var over_water := lives[1] > height and height > -1.0
	var top := maxf(height, lives[1])
	var chance := maxf(lerpf(0.32, 0.85, lives[3]) * smoothstep(0.1, 0.5, lives[2]), 0.0)   # woods, rainforest
	if over_water or lives[6] > 0.3:
		chance = maxf(chance, 0.6)
	elif lives[5] > 0.5:   # desert
		chance = 0.0
	chance *= 1.0 - smoothstep(0.15, 0.5, lives[4])   # arctic
	if chance <= 0.0 or top < 0.3:
		_squares[square] = null
		return
	var by_water := over_water or lives[6] > 0.3
	var wide := rng.randf_range(0.5, 1.3)
	var over := rng.randf_range(0.5, 1.1) if by_water else rng.randf_range(1.0, 2.8)
	_squares[square] = [x, top + over + wide * 0.4, z, chance, GLOW_BY_WATER if by_water else GLOW_IN_WOODS, wide, rng.randf(), rng.randf()]


## The scene's origin moved.
func shift() -> void:
	_since = LOOK_EVERY
