class_name Vehicle
extends Node3D
## One vehicle in the world: its main body, and what moves on it. Made from the parts (bytes of a
## UnpBuild) by UnpBakedVehicle, which leaves one mesh and one collision shape for each body:
##
##   main    everything that isn't built on a servo or a hinge
##   servo   built on a servo's head: turned to an angle, or spun
##   hinge   built on a hinge's top: swung between its limits
##
## A servo or hinge goes where its input says (logic, from a knob, a dial, another joint or a
## processor), or else opens and closes with "use". Its settings (speed, strength, free spin) and the
## knobs' values come with the vehicle and are the same for everyone. Processors run their programs
## (UnpProgram, compiled once here) every frame, each after those it takes from.
##
## The physics moves it (UnpPhysicsWorld); this draws it where it is between two steps, like the
## character, so that nobody sees the two shake against each other. Vehicles makes and keeps them.

const OPEN_ANGLE := 90.0         # degrees, what "use" opens to
const BLOCKED_AFTER := 1.6       # seconds: a joint that hasn't come far by then tries the other way
const MOST_SPEED := 12.0         # radians per second, at speed 100
const MOST_TORQUE := 3000.0      # N m of a small servo or hinge at strength 100; large ones twice that
const SEEN_UP_TO := 6000.0       # metres
const MOST_UNPACKED := 16000000  # bytes
const LINK_DEPTH := 16           # links followed from one input, against loops
const COLORS: Array[Color] = [Color(0.36, 0.6, 0.86), Color(0.95, 0.75, 0.25)]   # F3: main, the others

var id := 0
var title := ""
var owner_key := ""                 # Net.own_key() of who made it
var parts := PackedByteArray()      # pack()
var place := PackedFloat64Array()   # UnpPhysicsWorld.get_body_place() of the main body, until it is made
## What "use" has opened or started, for each body: -1, 0 or 1 (the way it is open). Empty: nothing is.
var used := PackedInt32Array()
var settings := {}                  # "x,y,z" of a part -> {setting: value}, as VehicleDesign has them
var links := {}                     # an input -> the output it takes (LogicKeys)
var knobs := {}                     # "x,y,z" of a knob -> its value now
var holder := 0                     # the player whose computer says where it is (Vehicles)
var locked := true                  # only who made it (or the host) may clear it or take it back to an editor
var editor := -1                    # the vehicle editor it was spawned from (EditorStations), -1: not known
var bodies := PackedInt64Array()    # ids in the physics, -1 for one with nothing solid; empty until it is made

var _hinges := PackedInt32Array()
var _infos: Array[Dictionary] = []
var _keys: Array[String] = []         # "x,y,z" of the joint of each body ("" for the main one, "loose:<id>" for loose ones)
var _controls: Array[Dictionary] = [] # knobs and dials: {key, kind, at, turn, body, node}
var _nodes: Array[MeshInstance3D] = []
var _before: Array[Transform3D] = []
var _now: Array[Transform3D] = []
var _waits := PackedFloat32Array()    # seconds since "use" moved it, -1: no longer looked at
var _knob_rest := {}                  # where held knobs are between their steps
var _kinds := {}                      # "x,y,z" of a knob, dial or switch -> which
var _switch_ways := {}                # which way a switch of three positions goes next: 1 or -1
var _processors: Array[Dictionary] = [] # {key, program, inputs (what they take), outputs (names)}, in the order they run
var _outputs := {}                    # "x,y,z/out/Name" of a processor -> what it gives now
var _inputs := PackedFloat64Array()   # reused for every processor's inputs
var _cells: UnpBuild                  # the parts, read when first asked which part is where (part_at())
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


## The slow part, on any thread: {baked, controls}, baked null if the parts can't be read.
static func bake(packed: PackedByteArray) -> Dictionary:
	var build := UnpBuild.new()
	if not build.take_bytes(unpack(packed)):
		return {"baked": null, "controls": []}
	return {"baked": build.bake(Vehicles.DENSITY), "controls": controls_of(build)}


## The knobs, dials and switches of a build: [{key, kind, at, turn, body_id}], body_id 0 on the
## main body.
static func controls_of(build: UnpBuild) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var kinds := {}
	for kind: StringName in [&"knob", &"dial", &"switch"]:
		kinds[PartCatalog.number_of(kind)] = kind
	if build.get_count() == 0:
		return out
	var low := build.get_low()
	var high := build.get_high()
	for at: Vector3i in build.get_parts_in(low, high):
		var part := build.get_part(at)
		if kinds.has(part.shape):
			out.append({"key": key_of(at), "kind": kinds[part.shape], "at": at, "turn": int(part.turn), "body_id": int(part.body)})
	return out


static func key_of(cell: Vector3i) -> String:
	return "%d,%d,%d" % [cell.x, cell.y, cell.z]


## Puts it into the world, cell 0 of the build at `frame` in the scene.
func make(physics: UnpPhysicsWorld, baked: UnpBakedVehicle, frame: Transform3D, controls: Array = []) -> bool:
	_physics = physics
	_baked = baked
	if int(baked.get_body(0).solids) == 0:
		return false
	var made := physics.spawn_vehicle(baked, frame)
	bodies = made.bodies
	_hinges = made.hinges
	for i in bodies.size():
		_infos.append(baked.get_body(i))
		_keys.append("" if i == 0 else ("loose:%d" % int(_infos[i].id)) if _infos[i].kind == &"loose" else key_of(_infos[i].joint))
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
	_waits.resize(bodies.size())
	_waits.fill(-1.0)
	var wanted := used
	used = PackedInt32Array()
	used.resize(bodies.size())
	for i in mini(wanted.size(), used.size()):
		used[i] = clampi(wanted[i], -1, 1)
	_make_controls(controls)
	_make_processors()
	_drive(true)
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


## Where one of its bodies is, in the scene (0: the main one).
func body_frame(body: int) -> Transform3D:
	return _now[body]


func body_count() -> int:
	return _now.size()


func get_place() -> PackedFloat64Array:
	return _physics.get_body_place(bodies[0]) if is_made() else place


func bounds() -> AABB:
	return _baked.get_bounds()


# ------------------------------------------------------------------ what moves on it

## A body on a servo or hinge whose input isn't linked: "use" opens and closes it.
func is_usable(body: int) -> bool:
	return body > 0 and body < _hinges.size() and _hinges[body] >= 0 and not links.has(_keys[body])


## "Open", "Start" and so on: what "use" does to it now.
func use_text(body: int) -> String:
	if not is_usable(body):
		return ""
	if _setting(_keys[body], &"spin", false):
		return "Start" if used[body] == 0 else "Stop"
	return "Open" if used[body] == 0 else "Close"


## `state`: 0 = closed or standing still, 1 or -1 = open (that way) or turning.
func use(body: int, state: int) -> void:
	if body <= 0 or body >= used.size():
		return
	used[body] = clampi(state, -1, 1)
	_waits[body] = 0.0 if state != 0 else -1.0
	_drive(true)


## Degrees from how it was built (servos: as far round as it went).
func angle_of(body: int) -> float:
	return -rad_to_deg(_physics.get_hinge_angle(_hinges[body])) if body > 0 and body < _hinges.size() and _hinges[body] >= 0 else 0.0


## Joints that "use" opened and can't move, each once.
func take_blocked(delta: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in _waits.size():
		if _waits[i] < 0.0:
			continue
		_waits[i] += delta
		if _waits[i] > BLOCKED_AFTER:
			_waits[i] = -1.0
			if used[i] != 0 and not _setting(_keys[i], &"spin", false) and absf(angle_of(i)) < OPEN_ANGLE * 0.4:
				out.append(i)
	return out


## Whether "use" may open it the other way (a hinge only where its limits allow).
func opens_both_ways(body: int) -> bool:
	return _infos[body].kind == &"servo" or (float(_infos[body].low) < -0.1 and float(_infos[body].high) > 0.1)


func _setting(key: String, name: StringName, otherwise: Variant) -> Variant:
	var of: Variant = settings.get(key)
	return of.get(name, otherwise) if of is Dictionary else otherwise


## What an output gives: a knob its value, a dial what goes into it, a servo or hinge its angle, a
## processor's output what its program last gave.
func value_of(key: String, depth := 0) -> float:
	if _outputs.has(key):
		return float(_outputs[key])
	if knobs.has(key):
		return float(knobs[key])
	var body := _keys.find(key)
	if body > 0:
		return angle_of(body)
	if depth < LINK_DEPTH and links.has(key):
		return value_of(links[key], depth + 1)
	return 0.0


## Sets each servo and hinge going where it should. Only what changed goes to the physics.
func _drive(_all_of_them := false) -> void:
	for i in range(1, bodies.size()):
		if _hinges[i] < 0:
			continue
		var key := _keys[i]
		var spin: bool = _setting(key, &"spin", false)
		var speed := clampf(float(_setting(key, &"speed", 30.0)), 0.0, 100.0) * 0.01 * MOST_SPEED
		var torque := clampf(float(_setting(key, &"strength", 50.0)), 0.0, 100.0) * 0.01 * MOST_TORQUE * (2.0 if _infos[i].large else 1.0)
		var value := 0.0
		if links.has(key):
			value = value_of(links[key])
		elif spin:
			value = used[i] * 50.0
		else:
			value = used[i] * OPEN_ANGLE
		if spin:   # 0..100 of its speed, the other way below 0
			_physics.set_hinge_drive(_hinges[i], true, -clampf(value, -100.0, 100.0) * 0.01 * MOST_SPEED, MOST_SPEED, torque)
		else:      # degrees; clockwise looking at its head
			var low := rad_to_deg(float(_infos[i].low))
			var high := rad_to_deg(float(_infos[i].high))
			var wanted := -value
			if high > low:
				wanted = clampf(wanted, low, high)
			_physics.set_hinge_drive(_hinges[i], false, deg_to_rad(wanted), speed, torque)


# ------------------------------------------------------------------ processors

## The processors that are linked to anything, each with its program compiled for the inputs it has.
func _make_processors() -> void:
	var found := {}
	for to: String in links:
		for key: String in [to, links[to]]:
			if not LogicKeys.suffix(key).is_empty():
				found[LogicKeys.part(key)] = true
	var made := {}
	for key: String in found:
		var at := LogicKeys.cell(key)
		var inputs := PackedStringArray()
		var names := PackedStringArray()
		while inputs.size() < LogicKeys.MOST_INPUTS and links.has(LogicKeys.input(at, inputs.size() + 1)):
			var from: String = links[LogicKeys.input(at, inputs.size() + 1)]
			inputs.append(from)
			names.append(_source_name(from))
		var program := UnpProgram.new()
		var code: Variant = _setting(key, &"code", LogicKeys.DEFAULT_CODE)
		program.compile(code if code is String else "", LogicKeys.unique(names))
		var outputs := program.get_outputs()
		for name in outputs:
			_outputs[LogicKeys.output(at, name)] = 0.0
		made[key] = {"key": key, "program": program, "inputs": inputs, "outputs": outputs}
	# Each after the processors it takes from (when they don't take from each other in a ring).
	var done := {}
	var order := func(own: Callable, key: String) -> void:
		done[key] = true
		for from: String in made[key].inputs:
			var source := LogicKeys.part(from)
			if made.has(source) and not done.has(source):
				own.call(own, source)
		_processors.append(made[key])
	for key: String in made:
		if not done.has(key):
			order.call(order, key)


func _run_processors(delta: float) -> void:
	for processor in _processors:
		var inputs: PackedStringArray = processor.inputs
		_inputs.resize(inputs.size())
		for i in inputs.size():
			_inputs[i] = value_of(inputs[i])
		var program: UnpProgram = processor.program
		if not program.is_compiled():
			continue
		program.run(_inputs, delta)
		var values := program.get_output_values()
		var outputs: PackedStringArray = processor.outputs
		var at := LogicKeys.cell(processor.key)
		for i in mini(values.size(), outputs.size()):
			_outputs[LogicKeys.output(at, outputs[i])] = values[i]


## What an output is called where a processor takes it (VehicleDesign.source_name(), from what is here).
func _source_name(key: String) -> String:
	var output := LogicKeys.output_name(key)
	if not output.is_empty():
		return output
	for control in _controls:
		if control.key == key:
			var name: Variant = _setting(key, &"name", "")
			return name if name is String and not name.is_empty() else PartCatalog.title_of(control.kind)
	var body := _keys.find(key)
	if body > 0:
		return VehicleDesign.joint_input_name(_infos[body].kind == &"servo")
	return "Nothing"


## The tip of a part in the world (Vehicles): a knob's or dial's name and value, a processor's name
## and what it gives, what a servo or hinge is given and where it is; "" for any other part.
func tip_of(key: String) -> String:
	for control in _controls:
		if control.key == key:
			var value := float(knobs.get(key, 0.0)) if control.kind != &"dial" else (value_of(links[key]) if links.has(key) else 0.0)
			if control.kind == &"switch" and knob_range(key).y < 1.5:
				return "%s: %s" % [_name_of(key, PartCatalog.title_of(control.kind)), "on" if value > 0.5 else "off"]
			return "%s: %s" % [_name_of(key, PartCatalog.title_of(control.kind)), _number(value)]
	for processor in _processors:
		if processor.key == key:
			var at := LogicKeys.cell(key)
			var outputs := PackedStringArray()
			for name: String in processor.outputs:
				outputs.append("%s %s" % [name, _number(value_of(LogicKeys.output(at, name)))])
			return "%s: %s" % [_name_of(key, "Processor"), ", ".join(outputs) if not outputs.is_empty() else "no outputs"]
	if settings.has(key) and settings[key] is Dictionary and (settings[key] as Dictionary).has(&"code"):   # a processor linked to nothing
		return _name_of(key, "Processor")
	var body := _keys.find(key)
	if body > 0 and _hinges[body] >= 0:
		var given := value_of(links[key]) if links.has(key) else float(used[body]) * OPEN_ANGLE
		return "%s: given %s, at %s°" % ["Servo" if _infos[body].kind == &"servo" else "Hinge", _number(given), _number(angle_of(body))]
	return ""


func _name_of(key: String, otherwise: String) -> String:
	var name: Variant = _setting(key, &"name", "")
	return name if name is String and not name.is_empty() else otherwise


static func _number(value: float) -> String:
	return "0" if absf(value) < 0.05 else ("%.1f" % value).trim_suffix(".0")


## Where a ray from `from` to `to` (in the scene) first meets a secondary body, which the physics'
## rays don't find: {hit, body_id, position, distance} as UnpPhysicsWorld.raycast gives it, or {}.
func cast_ghosts(from: Vector3, to: Vector3) -> Dictionary:
	var best := {}
	var length := from.distance_to(to)
	for i in range(1, bodies.size()):
		if bodies[i] < 0 or not _infos[i].get("ghost", false) or not _cells_ready():
			continue
		var into := _now[i].affine_inverse()
		var start := into * from
		var way := into.basis * (to - from).normalized()
		var gone := 0.0
		for tries in 12:   # past parts of other bodies, which aren't here in this body's frame
			var hit := _cells.cast(start, way)
			if hit.is_empty() or gone + float(hit.distance) > length:
				break
			var part := _cells.get_part(hit.part)
			var of := int(part.get("head", 0)) if hit.moving else int(part.get("body", 0))
			if of == int(_infos[i].id):
				var distance := gone + float(hit.distance)
				if best.is_empty() or distance < float(best.distance):
					best = {"hit": true, "body_id": bodies[i], "position": _now[i] * (hit.point as Vector3), "distance": distance}
				break
			gone += float(hit.distance) + 0.01
			start = (hit.point as Vector3) + way * 0.01
	return best


func _cells_ready() -> bool:
	if _cells == null:
		_cells = UnpBuild.new()
		if not _cells.take_bytes(unpack(parts)):
			_cells = null
			return false
	return true


## "x,y,z" of the part at a point on one of its bodies (a hit of a ray going `way`), "" if none.
func part_at(body: int, at: Vector3, way: Vector3) -> String:
	if not _cells_ready():
		return ""
	var here := _now[body].affine_inverse() * (at + way.normalized() * 0.02)   # just inside what was hit
	var part := _cells.get_part(Vector3i((here / UnpBuild.get_grid()).floor()))
	return key_of(part.at) if not part.is_empty() else ""


# ------------------------------------------------------------------ knobs and dials

func _make_controls(controls: Array) -> void:
	for control: Dictionary in controls:
		var body := 0
		for i in _infos.size():
			if int(_infos[i].id) == int(control.get("body_id", 0)):
				body = i
		var one := control.duplicate()
		one.body = body
		_kinds[control.key] = control.kind
		if control.kind != &"dial" and not knobs.has(control.key):   # knobs and switches keep their value here
			var start := float(_setting(control.key, &"start", 0.0))
			knobs[control.key] = clampf(roundf(start) if control.kind == &"switch" else start, knob_range(control.key).x, knob_range(control.key).y)
		var node := MeshInstance3D.new()
		node.mesh = PartVisuals.moving_mesh(control.kind)
		node.material_override = MaterialLibrary.get_material(&"vehicle")
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.visibility_range_end = 400.0
		_nodes[body].add_child(node)
		var still := MeshInstance3D.new()
		still.mesh = PartVisuals.still_mesh(control.kind)   # with its own material
		still.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		still.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		still.visibility_range_end = 400.0
		still.transform = PartVisuals.frame_of(control.at, control.turn)
		_nodes[body].add_child(still)
		one.node = node
		_controls.append(one)
	_turn_controls()


## [lowest, highest] of a knob's or dial's value, or a switch's position.
func knob_range(key: String) -> Vector2:
	if _kinds.get(key) == &"switch":
		return Vector2(0.0, 2.0 if _setting(key, &"three", false) == true else 1.0)
	var low := float(_setting(key, &"min", 0.0))
	var high := float(_setting(key, &"max", 100.0))
	return Vector2(minf(low, high), maxf(low, high))


## The knob at a point of the scene on one of its bodies, "" if none is there.
func knob_at(body: int, at: Vector3) -> String:
	return _control_at(body, at, &"knob")


## The switch at a point of the scene on one of its bodies, "" if none is there.
func switch_at(body: int, at: Vector3) -> String:
	return _control_at(body, at, &"switch")


## Flips a switch to its next position: with three it goes 0, 1, 2 and back. Its new position.
func flip_switch(key: String) -> float:
	var last := knob_range(key).y
	var now := clampf(roundf(float(knobs.get(key, 0.0))), 0.0, last)
	var way := int(_switch_ways.get(key, 1))
	if now + way > last or now + way < 0.0:
		way = -way
	_switch_ways[key] = way
	set_knob(key, now + way)
	return now + way


func _control_at(body: int, at: Vector3, kind: StringName) -> String:
	var here := _now[body].affine_inverse() * at
	var best := ""
	var nearest := UnpBuild.get_grid() * 0.9
	for control: Dictionary in _controls:
		if control.kind == kind and control.body == body:
			var middle := (Vector3(control.at) + Vector3(0.5, 0.5, 0.5)) * UnpBuild.get_grid()
			if here.distance_to(middle) < nearest:
				nearest = here.distance_to(middle)
				best = control.key
	return best


## Turns a knob `way` (1 up, -1 down): held, by its sensitivity per second for `delta`; pressed
## (delta 0), by one step. Its new value.
func turn_knob(key: String, way: float, delta: float) -> float:
	var step := maxf(absf(float(_setting(key, &"step", 1.0))), 0.0001)
	var span := knob_range(key)
	var now := float(knobs.get(key, 0.0))
	var by := signf(way) * step if delta <= 0.0 else way * float(_setting(key, &"sensitivity", 50.0)) * delta
	var next := clampf(now + by, span.x, span.y)
	if delta > 0.0:
		_knob_rest[key] = float(_knob_rest.get(key, now)) + by
		next = clampf(snappedf(_knob_rest[key], step), span.x, span.y)
	set_knob(key, next)
	return next


func set_knob(key: String, value: float) -> void:
	if not is_finite(value) or float(knobs.get(key, NAN)) == value:
		return
	knobs[key] = value
	_drive()
	_turn_controls()


func let_go_of_knob(key: String) -> void:
	_knob_rest.erase(key)


func _turn_controls() -> void:
	for control: Dictionary in _controls:
		var key: String = control.key
		var value := float(knobs.get(key, 0.0)) if control.kind != &"dial" else (value_of(links[key]) if links.has(key) else 0.0)
		var span := knob_range(key)
		var share := 0.5 if span.y <= span.x else (value - span.x) / (span.y - span.x)
		(control.node as MeshInstance3D).transform = PartVisuals.frame_of(control.at, control.turn) * PartVisuals.turned_by(control.kind, share)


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
	if not _processors.is_empty():
		_run_processors(delta)
	if not links.is_empty():   # what follows other joints, and dials, as those move
		_drive()
		_turn_controls()
	_draw_at(Engine.get_physics_interpolation_fraction())


func _draw_at(share: float) -> void:
	for i in _nodes.size():
		var at: Transform3D
		if bodies[i] >= 0:
			at = _now[i] if _before[i] == _now[i] else _before[i].interpolate_with(_now[i], share)
		else:   # nothing solid: it goes with what carries it, which comes before it
			at = _nodes[_infos[i].parent].global_transform
		if _nodes[i].global_transform != at:
			_nodes[i].global_transform = at


## F3: the shapes the physics has. Secondary bodies have none (they touch nothing), so they aren't
## there.
func set_collider_view(on: bool) -> void:
	for i in _nodes.size():
		_nodes[i].visible = not on or int(_infos[i].solids) > 0
		_nodes[i].mesh = _mesh(_baked.get_collider_mesh(i) if on else _baked.get_mesh(i))
		for child in _nodes[i].get_children():
			(child as Node3D).visible = not on
		if on:
			var flat := ShaderMaterial.new()
			flat.shader = preload("res://assets/shaders/collider.gdshader")
			flat.set_shader_parameter(&"color", COLORS[0 if i == 0 else 1])
			_nodes[i].material_override = flat
		else:
			_nodes[i].material_override = MaterialLibrary.get_material(&"vehicle")
