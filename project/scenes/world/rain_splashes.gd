class_name RainSplashes
extends MultiMeshInstance3D
## Raindrops landing around the camera (rain_splash.gdshader). Every frame a few places are picked
## near the camera and followed along the falling rain from high above them: the splash lies on the
## first thing there, whatever it is (ground, stones, roofs, vehicles on the move, people, the leaves
## of trees), and nowhere else: never in the air, under a roof or under the ground. Water close by
## shows rings instead (rain_ripples.gdshaderinc).
##
## They go with the rain where the camera is, on every machine by itself: nothing is sent.

const MOST := 2700               # shown at once
const EACH_SECOND := 9000.0      # in the worst downpour
const LASTS := 0.3               # seconds
const TURN := 4.0                # seconds after which the shader's clock starts over
const REACH := 45.0              # metres around the camera; as many times that as it magnifies
const CLOSE := 10.0              # metres around it within which they land on all sides, beyond only where it looks
const MOST_ZOOM := 6.0           # beyond that they are no larger to the eye than drops far away
const WATER_FROM := 7.0          # metres from the camera
const LOOK_UPS := 5              # corners of the ground looked up in a frame at most (UnpPhysicsWorld.find_ground):
                                 # the physics know it only near what moves
const FROM_ABOVE := 30.0         # metres above the camera the drops are followed from
const TALLEST := 60.0            # metres: no tree is taller
const DOWN_TO := 30.0            # and below it
const DROPLETS := 6

var physics_world: UnpPhysicsWorld
var forests: Forests
var scatter: UnpTerrainView

var _clock := 0.0
var _next := 0
var _live := 0.0                 # seconds until the last one is over
var _due := 0.0
var _rng := RandomNumberGenerator.new()
var _look := ShaderMaterial.new()


func _init() -> void:
	name = "RainSplashes"
	top_level = true   # placed in the scene
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_look.shader = preload("res://assets/shaders/rain_splash.gdshader")
	_look.render_priority = 101   # after the clouds and the fog, as the rain
	_look.set_shader_parameter(&"lasts", LASTS)
	_look.set_shader_parameter(&"turn", TURN)
	_look.set_shader_parameter(&"seen_to", REACH)
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.use_colors = true
	multimesh.mesh = _make_mesh()
	multimesh.instance_count = MOST
	custom_aabb = AABB(Vector3.ONE * -5000.0, Vector3.ONE * 10000.0)
	visible = false


func _make_mesh() -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corner := func(at: Vector3, uv: Vector2, part: float) -> void:
		tool.set_uv(uv)
		tool.set_uv2(Vector2(part, 0.0))
		tool.add_vertex(at)
	const SQUARE: Array[Vector2] = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]
	for p in SQUARE:
		corner.call(Vector3(p.x, 0.0, p.y), p * 0.5 + Vector2(0.5, 0.5), 0.0)
	const SIDES := 10
	for i in SIDES:
		var a := Vector2.from_angle(TAU * i / SIDES)
		var b := Vector2.from_angle(TAU * (i + 1) / SIDES)
		for p in SQUARE:
			var along := a if p.x < 0.0 else b
			corner.call(Vector3(along.x, 0.0, along.y), Vector2((i + p.x * 0.5 + 0.5) / SIDES, p.y * 0.5 + 0.5), 1.0)
	for i in DROPLETS:
		for p in SQUARE:
			corner.call(Vector3(p.x, p.y, 0.0), p * 0.5 + Vector2(0.5, 0.5), 2.0 + i)
	var mesh := tool.commit()
	mesh.surface_set_material(0, _look)
	return mesh


## `fall`: how the rain falls (m/s, in the scene); `amount`: 0..1 of the worst downpour; `color`: how
## the light makes it look; `held`: the world stands still.
func update(camera: Camera3D, upright: Basis, fall: Vector3, amount: float, zoom: float, color: Color, held: bool, delta: float) -> void:
	if held:
		return
	_clock = fposmod(_clock + delta, TURN)
	_live = maxf(_live - delta, 0.0)
	if amount > 0.01:
		_land(camera, upright, fall, amount, clampf(zoom, 1.0, MOST_ZOOM), delta)
	visible = _live > 0.0
	if visible:
		_look.set_shader_parameter(&"clock", _clock)
		_look.set_shader_parameter(&"up", upright.y)
		_look.set_shader_parameter(&"tint", color)


## The scene's origin moved: none stays where it was.
func clear() -> void:
	_live = 0.0
	visible = false
	for i in MOST:
		multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))


func _land(camera: Camera3D, upright: Basis, fall: Vector3, amount: float, zoom: float, delta: float) -> void:
	_due = minf(_due + EACH_SECOND * amount * delta, MOST * delta / LASTS + 1.0)
	var count := int(_due)
	_due -= count
	if count == 0:
		return
	var down := fall.dot(upright.y)
	if down > -0.1:
		return
	var way := fall * (-(FROM_ABOVE + DOWN_TO) / down)
	var ahead := -camera.global_basis.z
	var looks := Vector2(ahead.dot(upright.x), ahead.dot(upright.z))
	var level := looks.length() > 0.5   # not nearly straight up or down
	var off_far := zoom > 1.0
	var before := way * (FROM_ABOVE / (FROM_ABOVE + DOWN_TO))
	var from := PackedVector3Array()
	for i in count:
		var off := REACH * zoom * pow(_rng.randf(), 1.45)   # denser close by
		var half_turn := PI if not level or (zoom < 1.5 and off < CLOSE) else 1.15 / zoom
		var flat := Vector2.from_angle(looks.angle() + _rng.randf_range(-half_turn, half_turn)) * off
		var over := camera.global_position + upright * Vector3(flat.x, 0.0, flat.y)
		from.append(over)
	# Drops where the ground isn't known yet are not seen.
	var found := physics_world.find_ground(from, LOOK_UPS)
	for i in count:
		if off_far and found[i].w >= 0.0:   # it may lie far higher or lower there
			from[i] = Vector3(found[i].x, found[i].y, found[i].z)
		from[i] -= before
	var hits := physics_world.cast_rays(from, way)
	# Trees stand in the way of the drops that would land near them.
	var above := PackedVector3Array()
	var grounds := PackedVector3Array()
	for i in count:
		var share := hits[i * 8]
		var at := from[i] + way * share if share >= 0.0 else Vector3(found[i].x, found[i].y, found[i].z)
		grounds.append(at)
		above.append(at + upright.y * TALLEST)
	var tops := forests.find_tops(above) if forests else PackedVector4Array()
	for i in count:
		if hits[i * 8] < 0.0 and found[i].w < 0.0:
			continue
		var at := grounds[i]
		var normal := Vector3(hits[i * 8 + 1], hits[i * 8 + 2], hits[i * 8 + 3])
		var moves := Vector3(hits[i * 8 + 4], hits[i * 8 + 5], hits[i * 8 + 6])
		var size := _rng.randf_range(0.45, 1.05)
		if not tops.is_empty() and tops[i].w >= 0.0 and tops[i].w < TALLEST:
			at = above[i] - upright.y * tops[i].w
			normal = Vector3(tops[i].x, tops[i].y, tops[i].z)
			moves = Vector3.ZERO
			size *= 0.6
		else:
			if hits[i * 8] < 0.0:   # the physics know the ground only near what moves
				normal = upright.y
			if scatter and hits[i * 8 + 7] == 0.0 and at.distance_squared_to(camera.global_position) < 400.0:   # further away stones are too small to tell
				var stone := scatter.cast_down_on_scatter(at + upright.y * 2.5, 2.5)
				if stone.hit:
					at = stone.position
					normal = stone.normal
			var deep := physics_world.get_water_level(at) - physics_world.get_altitude(at) if found[i].w != 0.0 else -1.0
			if deep > -0.01:
				# Close by the rings on the water show them (rain_ripples.gdshaderinc); further away these can't
				# be told, and a drop's crown stands up from the surface.
				if at.distance_to(camera.global_position) < WATER_FROM * zoom * _rng.randf_range(0.6, 1.4):
					continue
				at += upright.y * deep
				normal = upright.y
		_put(at, normal, moves, size)


func _put(at: Vector3, normal: Vector3, moves: Vector3, size: float) -> void:
	if not normal.is_normalized():
		normal = normal.normalized() if normal.length_squared() > 1e-6 else Vector3.UP
	var side := normal.cross(Vector3.RIGHT if absf(normal.x) < 0.9 else Vector3.FORWARD).normalized()
	multimesh.set_instance_transform(_next, Transform3D(Basis(side, normal, side.cross(normal)) * size, at))
	multimesh.set_instance_custom_data(_next, Color(_clock, _rng.randf(), 0.0))
	multimesh.set_instance_color(_next, Color(moves.x, moves.y, moves.z))
	_next = (_next + 1) % MOST
	_live = LASTS
