class_name Vehicle
extends Node3D
## One vehicle in the world: its main body, and what moves on it. Made from the parts (bytes of a
## UnpBuild) by UnpBakedVehicle, which leaves one mesh and one collision shape for each body:
##
##   main    everything that isn't built on a joint
##   pivot   built on a pivot: a body of its own on a hinge, opened and closed with "use"
##   rotor   built on a rotor: only seen, it touches nothing. "Use" at its hub starts and stops it
##
## The physics moves it (UnpPhysicsWorld); this draws it where it is between two steps, like the
## character, so that nobody sees the two shake against each other. Vehicles makes and keeps them.

const OPEN_ANGLE := PI * 0.5
const BLOCKED_AFTER := 1.6       # seconds: a pivot that hasn't come far by then tries the other way
const ROTOR_SPEED := 22.0        # radians per second
const HUB := 0.6                 # metres around a rotor's hub where one can use it
const SEEN_UP_TO := 6000.0       # metres
const MOST_UNPACKED := 16000000  # bytes
const COLORS: Array[Color] = [Color(0.36, 0.6, 0.86), Color(0.95, 0.75, 0.25)]   # F3: main, pivots

var id := 0
var title := ""
var owner_key := ""                 # Net.own_key() of who made it
var parts := PackedByteArray()      # pack()
var place := PackedFloat64Array()   # UnpPhysicsWorld.get_body_place() of the main body, until it is made
## What is open or turning, for each body: -1, 0 or 1 (the way a pivot is open). Empty: nothing is.
var used := PackedInt32Array()
var holder := 0                     # the player whose computer says where it is (Vehicles)
var bodies := PackedInt64Array()    # ids in the physics, -1 for what is only seen; empty until it is made

var _hinges := PackedInt32Array()
var _infos: Array[Dictionary] = []
var _nodes: Array[MeshInstance3D] = []
var _before: Array[Transform3D] = []
var _now: Array[Transform3D] = []
var _turned := PackedFloat32Array()   # rotors: how far, and how fast
var _speeds := PackedFloat32Array()
var _waits := PackedFloat32Array()    # pivots: seconds since they were told to move, -1: no longer looked at
var _baked: UnpBakedVehicle
var _physics: UnpPhysicsWorld


func is_made() -> bool:
	return not bodies.is_empty()


## The parts (UnpBuild.to_bytes()) as they are kept and sent: their size, then zstd.
static func pack(bytes: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(4)
	out.encode_u32(0, bytes.size())
	out.append_array(bytes.compress(FileAccess.COMPRESSION_ZSTD))
	return out


## Back to bytes of UnpBuild; empty if it can't be.
static func unpack(packed: PackedByteArray) -> PackedByteArray:
	var size_then := packed.decode_u32(0) if packed.size() > 4 else 0
	return packed.slice(4).decompress(size_then, FileAccess.COMPRESSION_ZSTD) if size_then > 0 and size_then <= MOST_UNPACKED else PackedByteArray()


## The slow part, on any thread. Null if the parts can't be read.
static func bake(packed: PackedByteArray) -> UnpBakedVehicle:
	var build := UnpBuild.new()
	return build.bake(Vehicles.DENSITY) if build.take_bytes(unpack(packed)) else null


## Puts it into the world, cell 0 of the build at `frame` in the scene.
func make(physics: UnpPhysicsWorld, baked: UnpBakedVehicle, frame: Transform3D) -> bool:
	_physics = physics
	_baked = baked
	if int(baked.get_body(0).solids) == 0:
		return false
	var made := physics.spawn_vehicle(baked, frame)
	bodies = made.bodies
	_hinges = made.hinges
	for i in bodies.size():
		_infos.append(baked.get_body(i))
		var node := MeshInstance3D.new()
		node.mesh = _mesh(baked.get_mesh(i))
		node.material_override = MaterialLibrary.get_material(&"vehicle")
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.visibility_range_end = SEEN_UP_TO
		node.top_level = true
		add_child(node)
		_nodes.append(node)
		_before.append(frame)
		_now.append(frame)
	_turned.resize(bodies.size())
	_speeds.resize(bodies.size())
	_waits.resize(bodies.size())
	_waits.fill(-1.0)
	var wanted := used
	used = PackedInt32Array()
	used.resize(bodies.size())
	for i in mini(wanted.size(), used.size()):
		if wanted[i] != 0:
			use(i, wanted[i])
	_draw_at(1.0)
	return true


static func _mesh(arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if not arrays.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func remove() -> void:
	for body in bodies:
		if body >= 0:
			_physics.remove_body(body)
	bodies = PackedInt64Array()
	queue_free()


func info(body: int) -> Dictionary:
	return _infos[body]


## Where its main body is, in the scene.
func frame() -> Transform3D:
	return _now[0]


func get_place() -> PackedFloat64Array:
	return _physics.get_body_place(bodies[0]) if is_made() else place


func bounds() -> AABB:
	return _baked.get_bounds()


# ------------------------------------------------------------------ what moves on it

func is_pivot(body: int) -> bool:
	return _hinges[body] >= 0


## The rotor one can use at a point of the scene on a body of it, or -1.
func rotor_at(body: int, at: Vector3) -> int:
	var here := _now[body].affine_inverse() * at
	var best := -1
	var nearest := HUB
	for i in _infos.size():
		if _infos[i].kind == &"rotor" and _infos[i].parent == body and here.distance_to(_infos[i].hinge) < nearest:
			nearest = here.distance_to(_infos[i].hinge)
			best = i
	return best


## `state`: 0 = closed or standing still, 1 or -1 = open (that way) or turning.
func use(body: int, state: int) -> void:
	if body <= 0 or body >= used.size():
		return
	used[body] = clampi(state, -1, 1)
	if is_pivot(body):
		_waits[body] = 0.0
		_physics.set_hinge(_hinges[body], used[body] * OPEN_ANGLE)


func angle_of(body: int) -> float:
	return _physics.get_hinge_angle(_hinges[body])


## Pivots that were to open and can't, each once.
func take_blocked(delta: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in _waits.size():
		if _waits[i] < 0.0:
			continue
		_waits[i] += delta
		if _waits[i] > BLOCKED_AFTER:
			_waits[i] = -1.0
			if used[i] != 0 and absf(angle_of(i)) < OPEN_ANGLE * 0.4:
				out.append(i)
	return out


# ------------------------------------------------------------------ drawing

## Reads the result of the last step (the physics steps after this, like for the character).
func follow() -> void:
	for i in bodies.size():
		_before[i] = _now[i]
		if bodies[i] >= 0:
			_now[i] = _physics.get_body_transform(bodies[i])


## The scene's origin moved.
func shift(move: Transform3D) -> void:
	for i in bodies.size():
		_before[i] = move * _before[i]
		_now[i] = _physics.get_body_transform(bodies[i]) if bodies[i] >= 0 else move * _now[i]
	_draw_at(Engine.get_physics_interpolation_fraction())


func _process(delta: float) -> void:
	if not is_made():
		return
	for i in bodies.size():
		if _infos[i].kind == &"rotor":
			_speeds[i] = move_toward(_speeds[i], used[i] * ROTOR_SPEED, delta * ROTOR_SPEED * 0.4)
			_turned[i] = fposmod(_turned[i] + _speeds[i] * delta, TAU)
	_draw_at(Engine.get_physics_interpolation_fraction())


func _draw_at(share: float) -> void:
	for i in _nodes.size():
		var at: Transform3D
		if bodies[i] >= 0:
			at = _now[i] if _before[i] == _now[i] else _before[i].interpolate_with(_now[i], share)
		else:   # on what carries it, which comes before it
			var hinge: Vector3 = _infos[i].hinge
			at = _nodes[_infos[i].parent].global_transform * Transform3D(Basis((_infos[i].axis as Vector3).normalized(), _turned[i]), hinge) \
				* Transform3D(Basis(), -hinge)
		if _nodes[i].global_transform != at:
			_nodes[i].global_transform = at


## F3: the shapes the physics has, without what is only seen.
func set_collider_view(on: bool) -> void:
	for i in _nodes.size():
		_nodes[i].visible = not on or bodies[i] >= 0
		_nodes[i].mesh = _mesh(_baked.get_collider_mesh(i) if on else _baked.get_mesh(i))
		if on:
			var flat := ShaderMaterial.new()
			flat.shader = preload("res://assets/shaders/collider.gdshader")
			flat.set_shader_parameter(&"color", COLORS[mini(i, 1)])
			_nodes[i].material_override = flat
		else:
			_nodes[i].material_override = MaterialLibrary.get_material(&"vehicle")
