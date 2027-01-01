class_name Vehicle
extends Node3D
## One vehicle in the world: its main body, and what moves on it. Made from the parts (bytes of a
## UnpBuild) by UnpBakedVehicle, which leaves one mesh and one collision shape for each body:
##
##   main    everything that isn't built on a servo or a hinge
##   servo   built on a servo's head: turned to an angle, or spun
##   hinge   built on a hinge's top: swung between its limits
##
## A servo or hinge goes where its input says (logic, from a knob, a dial, a slider, another joint or
## a processor), or else opens and closes with "use". Its settings (speed, strength, free spin) and the
## values of knobs, switches and sliders come with the vehicle and are the same for everyone.
## Processors run their programs (UnpProgram, compiled once here) every frame, each after those it
## takes from. Logic parts show what they do with a ControlLook each: pointers, backlights, lights.
## Engines, wheels, seats and what is between them are its `machines` (VehicleDrive).
##
## The physics moves it (UnpPhysicsWorld); this draws it where it is between two steps, like the
## character, so that nobody sees the two shake against each other. Vehicles makes and keeps them.

## A knob, slider, switch or button (its output) was moved: by a player here or elsewhere, or by logic.
signal control_moved(key: String, value: float)

const OPEN_ANGLE := 90.0         # degrees, what "use" opens to
const BLOCKED_AFTER := 1.6       # seconds: a joint that hasn't come far by then tries the other way
const MOST_SPEED := 12.0         # radians per second, at speed 100
const MOST_SLIDE := 2.0          # metres per second a carriage slides at speed 100 (10 cells)
const SEEN_UP_TO := 6000.0       # metres
const DETAILS := 0.05            # metres: about the size of an engine's small details (UnpBakedVehicle.get_far_indices())
const GLASS_CLEAR_UP_TO := 80.0  # metres: further away windows are opaque (cheaper, and so it looks from there)
const MOST_UNPACKED := 16000000  # bytes
const FREE := -1                 # nobody in a seat (`seated`)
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
var knobs := {}                     # the output of a knob, switch or slider ("x,y,z", "x,y,z/out/Slider 2") -> its value now
var holder := 0                     # the player whose computer says where it is (Vehicles)
var locked := true                  # only who made it (or the host) may clear it or take it back to an editor
var editor := -1                    # the vehicle editor it was spawned from (EditorStations), -1: not known
var bodies := PackedInt64Array()    # ids in the physics, -1 for one with nothing solid; empty until it is made
var seated := {}                    # which seat (VehicleDrive.info.seats) -> the player in it (Net member)
var machines: VehicleDrive          # its drivetrain and seats, null if it has none

var _hinges := PackedInt32Array()
var _infos: Array[Dictionary] = []
var _keys: Array[String] = []         # "x,y,z" of the joint of each body ("" for the main one, "loose:<id>" for loose ones)
var _controls: Array[Dictionary] = [] # logic parts: {key, kind, at, turn, body, look (ControlLook)}
var _nodes: Array[MeshInstance3D] = []
var _pistons: Array = []               # [PistonLook, the body it is held on, the body it turns]
var _before: Array[Transform3D] = []
var _now: Array[Transform3D] = []
var _waits := PackedFloat32Array()    # seconds since "use" moved it, -1: no longer looked at
var _knob_rest := {}                  # where held knobs are between their steps
var _kinds := {}                      # "x,y,z" of a logic part (controls_of()) -> its id
var _sets := {}                       # an input that moves a knob or slider -> what it was given last
var _switch_ways := {}                # which way a switch of three positions goes next: 1 or -1
const HERE := -1                      # "who" of what is done on this computer
var _pressed := {}                    # push buttons held down by players: key -> {who (Net member, HERE for this computer): true}
var _processors: Array[Dictionary] = [] # {key, program, inputs (what they take), outputs (names)}, in the order they run
var _outputs := {}                    # "x,y,z/out/Name" of a processor -> what it gives now
var _inputs := PackedFloat64Array()   # reused for every processor's inputs
var _changed := true                  # something its links follow changed: they are followed again this frame
var _angles := PackedFloat32Array()   # each joint's angle when its links were last followed
var _cells: UnpBuild                  # the parts, read when first asked which part is where (part_at())
var _ladders: Variant = null          # ladders(), found when first asked
var _dry: Variant = null              # dry_spaces(), made when first asked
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


## The slow part, on any thread: {baked, controls}, baked null if the parts can't be read. `fills`:
## what its closed spaces become (VehicleDesign.fills_of()); what stands in a hidden one shows nothing.
static func bake(packed: PackedByteArray, fills := {}) -> Dictionary:
	var build := UnpBuild.new()
	if not build.take_bytes(unpack(packed)):
		return {"baked": null, "controls": []}
	var baked := build.bake(fills)
	var hidden := {}
	for at: Vector3i in baked.get_hidden():
		hidden[at] = true
	var controls := controls_of(build).filter(func(control: Dictionary) -> bool: return not hidden.has(control.at))
	return {"baked": baked, "controls": controls}


## The logic parts of a build that show more than their shape (ControlLook): [{key, kind (its id),
## at, turn, body_id}], body_id 0 on the main body.
static func controls_of(build: UnpBuild) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var kinds := {}
	for kind: StringName in ControlLook.KINDS:
		kinds[PartCatalog.number_of(kind)] = kind
	if build.get_count() == 0:
		return out
	var low := build.get_low()
	var high := build.get_high()
	for part: Dictionary in build.get_parts_in(low, high):
		var at: Vector3i = part.at
		if kinds.has(part.shape):
			out.append({"key": key_of(part.key), "kind": kinds[part.shape], "at": at, "turn": int(part.turn), "body_id": int(part.body), "paint": part.paint})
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
		_keys.append("" if i == 0 else ("loose:%d" % int(_infos[i].id)) if _infos[i].kind == &"loose" else key_of(_infos[i].joint_key))
		var node := MeshInstance3D.new()
		node.mesh = _mesh(baked.get_mesh(i), baked.get_far_indices(i))
		node.material_override = MaterialLibrary.get_material(&"vehicle")
		node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		node.visibility_range_end = SEEN_UP_TO
		node.top_level = true
		add_child(node)
		_add_glass(node, baked.get_glass_mesh(i))
		_add_glass(node, baked.get_dark_glass_mesh(i), true)
		_nodes.append(node)
		_before.append(frame)
		_now.append(frame)
	for i in range(1, bodies.size()):   # what only shows how heavy duty joints move
		for look in PistonLook.make_all(int(_infos[i].get("shape", -1)), _infos[i].joint, int(_infos[i].get("joint_turn", 0)), _infos[i].get("paint", PackedInt32Array()), false, SEEN_UP_TO):
			look.top_level = true
			add_child(look)
			look.global_transform = Transform3D.IDENTITY
			_pistons.append([look, int(_infos[i].parent), i])
	_waits.resize(bodies.size())
	_waits.fill(-1.0)
	var wanted := used
	used = PackedInt32Array()
	used.resize(bodies.size())
	for i in mini(wanted.size(), used.size()):
		used[i] = clampi(wanted[i], -1, 1)
	var drive := baked.get_drive(settings)
	if not drive.is_empty():
		_kinds = VehicleDrive.kinds_of(drive)
	_make_controls(controls)
	_make_processors()
	if not drive.is_empty():
		machines = VehicleDrive.new(self, physics, baked, drive, _add_moving)
		machines.give(_outputs)
	_drive(true)
	_draw_at(1.0)
	return true


## Something drawn on a body that moves on it (VehicleDrive), from the arrays of its mesh.
func _add_moving(arrays: Array, body: int) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = _mesh(arrays)
	node.material_override = MaterialLibrary.get_material(&"vehicle")
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.visibility_range_end = SEEN_UP_TO
	_nodes[body].add_child(node)
	return node


## A body's windows, which go with it: see-through near, opaque from GLASS_CLEAR_UP_TO on.
## `dark`: those in the walls of hidden spaces, opaque from any distance.
static func _add_glass(to: MeshInstance3D, arrays: Array, dark := false) -> void:
	if arrays.is_empty():
		return
	var mesh := _mesh(arrays)
	for far: bool in [true] if dark else [false, true]:
		var glass := MeshInstance3D.new()
		glass.mesh = mesh
		glass.material_override = MaterialLibrary.get_material(&"vehicle_glass_far" if far else &"vehicle_glass")
		glass.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		glass.visibility_range_begin = GLASS_CLEAR_UP_TO if far and not dark else 0.0
		glass.visibility_range_end = SEEN_UP_TO if far else GLASS_CLEAR_UP_TO
		to.add_child(glass)


## `far`: what is drawn of it once DETAILS is less than a pixel, zoomed or not ([]: all of it).
static func _mesh(arrays: Array, far := PackedInt32Array()) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if not arrays.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {} if far.is_empty() else {DETAILS: far})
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


## Where one of its bodies is drawn this frame (between physics steps), in the scene.
func drawn_frame(body: int) -> Transform3D:
	return _nodes[body].global_transform


## The same, worked out now: for what is placed before the vehicles are drawn (the player in a seat).
func frame_between(body: int) -> Transform3D:
	var of := solid_of(body)
	return _before[of].interpolate_with(_now[of], Engine.get_physics_interpolation_fraction())


# ------------------------------------------------------------------ seats

func seat_count() -> int:
	return (machines.info.seats as Array).size() if machines != null else 0


## The player in a seat, FREE if nobody is.
func occupant(seat: int) -> int:
	return int(seated.get(seat, FREE))


## Who drives it: whoever is in the first of its seats that is taken, FREE if nobody is in any.
func driver() -> int:
	var first := -1
	for seat: int in seated:
		if first < 0 or seat < first:
			first = seat
	return occupant(first)


## `who` sits down in a seat, or gets up from it (FREE). Nobody is in two seats.
func set_occupant(seat: int, who: int) -> void:
	var drove := driver()
	if who == FREE:
		seated.erase(seat)
	else:
		leave_seats(who)
		seated[seat] = who
	if driver() != drove:
		if machines != null:
			machines.let_go()
		if driver() != FREE:
			holder = driver()   # their computer says where it is
	_changed = true


func leave_seats(who: int) -> void:
	for seat: int in seated.keys():
		if seated[seat] == who:
			set_occupant(seat, FREE)


## The seat of the part at a point on one of its bodies (as part_at()), -1 if none is there.
func seat_at(body: int, at: Vector3, way: Vector3) -> int:
	if seat_count() == 0:
		return -1
	var key := part_at(body, at, way)
	return machines.seat_index(LogicKeys.cell(key)) if _kinds.get(key, &"") == &"driver_seat" else -1


## Whoever sits in a seat, in the frame of its body: at the floor under their hips, y up the
## seat's back, -z the way it faces. `body`: which one that is.
func seat_place(seat: int) -> Dictionary:
	var of: Dictionary = machines.info.seats[seat]
	var up: Vector3 = of.up
	return {"body": solid_of(of.body), "frame": Transform3D(Basis(up.cross(-(of.forward as Vector3)), up, -(of.forward as Vector3)), (of.hips as Vector3) - up * CharacterRig.SEAT_HEIGHT)}


## The body whose frame a body goes with: itself, or for one with nothing solid what carries it.
func solid_of(body: int) -> int:
	var at := body
	for depth in 32:
		if at <= 0 or bodies[at] >= 0:
			break
		at = int(_infos[at].parent)
	return maxi(at, 0)


## The grips of its ladders (the parts with a "ladder" kind): [{body (the solid one it goes with),
## at (the middle of the grip, metres in that body's frame), up (the way it is climbed), out (from
## the wall), across (along the grip), span (m), kind (0 a handle, 1 a wide one, 2 a ladder of
## rails), box (AABB: its cells)}].
func ladders() -> Array[Dictionary]:
	if _ladders == null:
		var found: Array[Dictionary] = []
		if is_made() and _cells_ready() and _cells.get_count() > 0:
			var index := {}
			for i in _infos.size():
				index[int(_infos[i].id)] = i
			var grid := UnpBuild.get_grid()
			for part: Dictionary in _cells.get_parts_in(_cells.get_low(), _cells.get_high()):
				var info := UnpBuild.get_shape_info(part.shape)
				if int(info.get("ladder", -1)) < 0:
					continue
				var turn := int(part.turn)
				var basis := UnpBuild.get_turn_basis(turn)
				var line := UnpBuild.get_joint_line(part.shape, turn)
				var size := Vector3(UnpBuild.get_shape_size(part.shape, turn))
				found.append({"body": solid_of(int(index.get(int(part.body), 0))), "at": (Vector3(part.at) + (line[0] as Vector3)) * grid,
					"up": basis * Vector3.UP, "out": basis * Vector3.BACK, "across": basis * Vector3.RIGHT,
					"span": float(info.grip_span) * grid, "kind": int(info.ladder), "box": AABB(Vector3(part.at) * grid, size * grid)})
		_ladders = found
	return _ladders


func body_count() -> int:
	return _now.size()


func get_place() -> PackedFloat64Array:
	return _physics.get_body_place(bodies[0]) if is_made() else place


func bounds() -> AABB:
	return _baked.get_bounds()


## Its closed spaces, where no water is drawn (WaterMotion): {low, size (metres), texture}, {} if none.
func dry_spaces() -> Dictionary:
	if _dry == null:
		_dry = _baked.get_dry_spaces()
		if not _dry.is_empty():
			var layers: Array[Image] = _dry.images
			var texture := ImageTexture3D.new()
			texture.create(Image.FORMAT_R8, layers[0].get_width(), layers[0].get_height(), layers.size(), false, layers)
			_dry = {"low": _dry.low, "size": _dry.size, "texture": texture}
	return _dry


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
	_changed = true
	_drive(true)


## Whether a body turns or slides on another.
func is_joint(body: int) -> bool:
	return body > 0 and body < _hinges.size() and _hinges[body] >= 0


## Degrees from how it was built (servos: as far round as it went); a carriage: blocks along its track.
func angle_of(body: int) -> float:
	if body <= 0 or body >= _hinges.size() or _hinges[body] < 0:
		return 0.0
	var now := _physics.get_hinge_angle(_hinges[body])
	return now / VehicleDesign.GRID if slides(body) else -rad_to_deg(now)


## Whether it is a carriage, which slides (its angle_of() in cells).
func slides(body: int) -> bool:
	return body > 0 and body < _infos.size() and _infos[body].kind == &"carriage"


## Where "use" takes a carriage: 1 the end ahead (if there is track ahead, else the one behind),
## -1 the other one, 0 where it was built. In metres.
func _slide_end(body: int, state: int) -> float:
	var low := float(_infos[body].low)
	var high := float(_infos[body].high)
	if state == 0:
		return 0.0
	var first := high if high > 0.1 else low
	return first if state > 0 else (low if high > 0.1 else high)


## Joints that "use" opened and can't move, each once.
func take_blocked(delta: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in _waits.size():
		if _waits[i] < 0.0:
			continue
		_waits[i] += delta
		if _waits[i] > BLOCKED_AFTER:
			_waits[i] = -1.0
			var far := absf(_slide_end(i, used[i])) / VehicleDesign.GRID if slides(i) else OPEN_ANGLE   # where it was going, from where it was built
			if used[i] != 0 and not _setting(_keys[i], &"spin", false) and absf(angle_of(i)) < far * 0.4:
				out.append(i)
	return out


## Whether "use" may open it the other way (a hinge only where its limits allow).
func opens_both_ways(body: int) -> bool:
	return _infos[body].kind == &"servo" or (float(_infos[body].low) < -0.1 and float(_infos[body].high) > 0.1)


func _setting(key: String, name: StringName, otherwise: Variant) -> Variant:
	var of: Variant = settings.get(key)
	return of.get(name, otherwise) if of is Dictionary else otherwise


## (setting, otherwise) -> a setting of the logic part at `key`, what it is until set if it isn't
## (VehicleDesign.default_of()), as LogicPorts and ControlLook ask for them.
func _setting_of(key: String) -> Callable:
	var id: StringName = _kinds.get(key, &"")
	return func(name: StringName, otherwise: Variant) -> Variant:
		var given: Variant = VehicleDesign.default_of(id, name)
		return _setting(key, name, otherwise if given == null else given)


## What an output gives: a knob, switch or slider its value, a dial what goes into it, a servo or
## hinge its angle, a processor's output what its program last gave.
func value_of(key: String, depth := 0) -> float:
	if _outputs.has(key):
		return float(_outputs[key])
	if knobs.has(key):
		return float(knobs[key])
	if machines != null and machines.has_output(key):
		return machines.value_of(key)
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
		if slides(i):   # metres along its track, within it
			var low := float(_infos[i].low)
			var high := float(_infos[i].high)
			var to := value_of(links[key]) * VehicleDesign.GRID if links.has(key) else _slide_end(i, used[i])
			var pace := clampf(float(_setting(key, &"speed", 30.0)), 0.0, 100.0) * 0.01 * MOST_SLIDE
			var force := clampf(float(_setting(key, &"strength", 50.0)), 0.0, 100.0) * 0.01 * float(_infos[i].torque)   # N at 100
			_physics.set_hinge_drive(_hinges[i], false, clampf(to, minf(low, 0.0), maxf(high, 0.0)), pace, force)
			continue
		var spin: bool = _setting(key, &"spin", false)
		var speed := clampf(float(_setting(key, &"speed", 30.0)), 0.0, 100.0) * 0.01 * MOST_SPEED
		var torque := clampf(float(_setting(key, &"strength", 50.0)), 0.0, 100.0) * 0.01 * float(_infos[i].torque)   # its N m at 100 (UnpBuild.get_shape_info())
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
			if not LogicKeys.suffix(key).is_empty() and LogicKeys.is_processor(_kinds.get(LogicKeys.part(key), &"")):
				found[LogicKeys.part(key)] = true
	var made := {}
	for key: String in found:
		var at := LogicKeys.cell(key)
		var inputs := PackedStringArray()
		var names := PackedStringArray()
		var own: Variant = _setting(key, &"inputs", [])   # its own inputs, each linked or not ("")
		if own is Array and not (own as Array).is_empty():
			for i in mini((own as Array).size(), LogicKeys.MOST_INPUTS):
				inputs.append(links.get(LogicKeys.input(at, i + 1), ""))
				names.append(str(own[i][0]))
		else:
			while inputs.size() < LogicKeys.MOST_INPUTS and links.has(LogicKeys.input(at, inputs.size() + 1)):
				var from: String = links[LogicKeys.input(at, inputs.size() + 1)]
				inputs.append(from)
				names.append(_source_name(from))
		var program := UnpProgram.new()
		var code: Variant = _setting(key, &"code", LogicKeys.DEFAULT_CODE)
		program.compile(code if code is String else "", LogicKeys.unique(names), LogicKeys.input_room(_kinds.get(key, &"")))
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


## Runs every processor once; whether any gave something new.
func _run_processors(delta: float) -> bool:
	var changed := false
	for processor in _processors:
		var inputs: PackedStringArray = processor.inputs
		_inputs.resize(inputs.size())
		for i in inputs.size():
			_inputs[i] = value_of(inputs[i]) if not inputs[i].is_empty() else 0.0
		var program: UnpProgram = processor.program
		if not program.is_compiled():
			continue
		program.run(_inputs, delta)
		var values := program.get_output_values()
		var outputs: PackedStringArray = processor.outputs
		var at := LogicKeys.cell(processor.key)
		for i in mini(values.size(), outputs.size()):
			var key := LogicKeys.output(at, outputs[i])
			var value := values[i] if is_finite(values[i]) else 0.0   # (what isn't a number reaches nothing)
			if float(_outputs.get(key, NAN)) != value:
				_outputs[key] = value
				changed = true
	return changed


## What an output is called where a processor takes it (VehicleDesign.source_name(), from what is here).
func _source_name(key: String) -> String:
	var part := LogicKeys.part(key)
	var id: StringName = _kinds.get(part, &"")
	var body := _keys.find(part)
	if id.is_empty() and body > 0:
		id = _infos[body].kind   # &"servo", &"hinge" or &"carriage"
	return LogicPorts.source_name(id, LogicKeys.suffix(key), _setting_of(part))


## The tip of a part in the world (Vehicles): a knob's or dial's name and value, a slider panel's
## values, whether a light is lit, a processor's name and what it gives, what a servo or hinge is
## given and where it is; "" for any other part.
func tip_of(key: String) -> String:
	for control in _controls:
		if control.key == key and control.kind == &"slider":
			var shown := PackedStringArray()
			var values := _values_of(key)
			for i in values.size():
				shown.append("%s %s" % [LogicPorts.slider_name(_setting_of(key), i), _number(float(knobs.get(values[i], 0.0)))])
			return ", ".join(shown)
		if control.key == key and control.kind in LogicKeys.LAMPS:
			return "%s: %s" % [_name_of(key, PartCatalog.title_of(control.kind)), ("Lit (%d)" % LogicPorts.number_of(_light_color(control))) if _is_lit(key) else "Dark"]
		if control.key == key and not LogicKeys.is_processor(control.kind):
			var value := float(knobs.get(key, 0.0)) if control.kind != &"dial" else (value_of(links[key]) if links.has(key) else 0.0)
			if control.kind == &"switch" and knob_range(key).y < 1.5:
				return "%s: %s" % [_name_of(key, PartCatalog.title_of(control.kind)), "On" if value > 0.5 else "Off"]
			if control.kind == &"button":
				var words := ["Pressed", "Up"] if is_push_button(key) else ["On", "Off"]
				return "%s: %s" % [_name_of(key, PartCatalog.title_of(control.kind)), words[0] if value > 0.5 else words[1]]
			return "%s: %s" % [_name_of(key, PartCatalog.title_of(control.kind)), _number(value)]
	if machines != null and _kinds.has(key):
		var machine := machines.tip_of(key, _kinds[key])
		if not machine.is_empty():
			return machine
	for processor in _processors:
		if processor.key == key:
			var at := LogicKeys.cell(key)
			var outputs := PackedStringArray()
			for name: String in processor.outputs:
				outputs.append("%s %s" % [name, _number(value_of(LogicKeys.output(at, name)))])
			return "%s: %s" % [_name_of(key, "Processor"), ", ".join(outputs) if not outputs.is_empty() else "No outputs"]
	if settings.has(key) and settings[key] is Dictionary and (settings[key] as Dictionary).has(&"code"):   # a processor linked to nothing
		return _name_of(key, "Processor")
	var body := _keys.find(key)
	if body > 0 and _hinges[body] >= 0 and slides(body):
		var to := value_of(links[key]) if links.has(key) else _slide_end(body, used[body]) / VehicleDesign.GRID
		return "Carriage: Given %s, at %s blocks" % [_number(to), _number(angle_of(body))]
	if body > 0 and _hinges[body] >= 0:
		var given := value_of(links[key]) if links.has(key) else float(used[body]) * OPEN_ANGLE
		return "%s: Given %s, at %s°" % ["Servo" if _infos[body].kind == &"servo" else "Hinge", _number(given), _number(angle_of(body))]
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
			var part := _cells.get_part(hit.part, hit.turn)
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
	if not part.is_empty():
		return key_of(part.key)
	# What stands on a control above its cell (a switch's rocker, a button's cap, a knob): that control.
	var best := ""
	var nearest := UnpBuild.get_grid() * 0.9
	for control: Dictionary in _controls:
		var middle := (Vector3(control.at) + Vector3(0.5, 0.5, 0.5)) * UnpBuild.get_grid()
		if control.body == body and here.distance_to(middle) < nearest:
			nearest = here.distance_to(middle)
			best = control.key
	return best


## What the part at a point is made of (its number in PartCatalog.MATERIALS), as part_at().
func material_at(body: int, at: Vector3, way: Vector3) -> int:
	var key := part_at(body, at, way)
	return int(_cells.get_keyed(LogicKeys.cell(key)).get("material", 0)) if not key.is_empty() else 0


# ------------------------------------------------------------------ knobs, dials, sliders, lights

func _make_controls(controls: Array) -> void:
	for control: Dictionary in controls:
		_kinds[control.key] = control.kind
	for control: Dictionary in controls:
		var body := 0
		for i in _infos.size():
			if int(_infos[i].id) == int(control.get("body_id", 0)):
				body = i
		var one := control.duplicate()
		one.body = body
		var key: String = control.key
		if control.kind == &"button" and _setting_of(key).call(&"toggle", false) != true:
			knobs[key] = 0.0   # a push button is up, even if it was saved while held
		for value_key in _values_of(key):   # knobs, switches, buttons and sliders keep their value here
			if not knobs.has(value_key):
				var start := float(_setting_of(key).call(_own(value_key, &"start"), 0.0))
				knobs[value_key] = clampf(roundf(start) if control.kind == &"switch" else start, knob_range(value_key).x, knob_range(value_key).y)
		var look := ControlLook.make(control.kind, control.at, control.turn, _setting_of(key))
		look.show_paints(control.get("paint", PackedInt32Array()))
		if LogicKeys.is_processor(control.kind):
			var inputs := 0   # those linked (with inputs of its own, there may be gaps)
			for slot in range(1, LogicKeys.MOST_INPUTS + 1):
				if links.has(LogicKeys.input(control.at, slot)):
					inputs += 1
			look.show_pins(inputs)
			look.show_name(_name_of(key, ""))   # blank until it is named
		_nodes[body].add_child(look)
		one.look = look
		_controls.append(one)
	_turn_controls()


## The values a logic part keeps (in `knobs`): a knob's, switch's or button's, each slider's; none for others.
func _values_of(key: String) -> PackedStringArray:
	match _kinds.get(key, &""):
		&"knob", &"switch", &"button":
			return PackedStringArray([key])
		&"slider":
			var out := PackedStringArray()
			for i in LogicPorts.slider_count(_setting_of(key)):
				out.append(key + LogicPorts.slider_suffix("out", i))
			return out
	return PackedStringArray()


## The setting of the slider an output is of (&"min" -> &"min_2" for the second), else `name`.
func _own(key: String, name: StringName) -> StringName:
	if _kinds.get(LogicKeys.part(key), &"") != &"slider":
		return name
	return LogicPorts.slider_setting(name, maxi(LogicPorts.slider_of(LogicKeys.suffix(key)), 0))


## The logic part an output is of: {key, kind, at (its cell), turn, body, look}, {} if there is none.
func control_of(key: String) -> Dictionary:
	var part := LogicKeys.part(key)
	for control in _controls:
		if control.key == part:
			return control
	return {}


## [lowest, highest] of the value of a knob, dial or slider (its output), or a switch's position.
func knob_range(key: String) -> Vector2:
	var part := LogicKeys.part(key)
	var setting := _setting_of(part)
	if _kinds.get(part) == &"switch":
		return Vector2(0.0, 2.0 if setting.call(&"three", false) == true else 1.0)
	if _kinds.get(part) == &"button":
		return Vector2(0.0, 1.0)
	var low := float(setting.call(_own(key, &"min"), 0.0))
	var high := float(setting.call(_own(key, &"max"), 100.0))
	return Vector2(minf(low, high), maxf(low, high))


## The knob, or slider of a slider panel, at a point of the scene on one of its bodies: what it gives
## ("x,y,z", "x,y,z/out/Slider 2"), "" if none is there.
func knob_at(body: int, at: Vector3) -> String:
	var knob := _control_at(body, at, &"knob")
	if not knob.is_empty():
		return knob
	var panel := _control_at(body, at, &"slider")
	if panel.is_empty():
		return ""
	# The slider nearest across the panel, from wherever it is looked at.
	var control: Dictionary = _controls[_controls.find_custom(func(one: Dictionary) -> bool: return one.key == panel)]
	var here := (PartVisuals.frame_of(control.at, control.turn).affine_inverse() * (_now[body].affine_inverse() * at)) / UnpBuild.get_grid()
	var count := LogicPorts.slider_count(_setting_of(panel))
	var best := 0
	for i in count:
		if absf(here.x - PartVisuals.slider_x(i, count)) < absf(here.x - PartVisuals.slider_x(best, count)):
			best = i
	return panel + LogicPorts.slider_suffix("out", best)


## The switch at a point of the scene on one of its bodies, "" if none is there.
func switch_at(body: int, at: Vector3) -> String:
	return _control_at(body, at, &"switch")


## The same for a button.
func button_at(body: int, at: Vector3) -> String:
	return _control_at(body, at, &"button")


## Whether a button is a push button (down only while held), not a toggle.
func is_push_button(key: String) -> bool:
	return _kinds.get(key) == &"button" and _setting_of(key).call(&"toggle", false) != true


## A player presses (`down`) or lets go of a push button: it is down while a player holds it or its
## Press input is on. A toggle button turns over on each press instead. What it gives now.
func press_button(key: String, down: bool, who := HERE) -> float:
	if is_push_button(key):
		var holders: Dictionary = _pressed.get(key, {})
		if down:
			holders[who] = true
			_pressed[key] = holders
		else:
			holders.erase(who)
			if holders.is_empty():
				_pressed.erase(key)
		_changed = true
		_settle_button(key)
	elif down and _kinds.get(key) == &"button":
		_set_value(key, 0.0 if float(knobs.get(key, 0.0)) > 0.5 else 1.0)
	return float(knobs.get(key, 0.0))


## A player who has gone lets go of every button they held.
func let_go_for(who: int) -> void:
	for key: String in _pressed.keys():
		if (_pressed[key] as Dictionary).has(who):
			press_button(key, false, who)


func _settle_button(key: String) -> void:
	var held_by_logic := links.has(key) and value_of(links[key]) > 0.5
	_set_value(key, 1.0 if _pressed.has(key) or held_by_logic else 0.0)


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


## Turns a knob or moves a slider `way` (1 up, -1 down): held, by its sensitivity per second for
## `delta`; pressed (delta 0), by one step. Its new value. A slider's step is a twentieth of its
## travel, and its speed (sensitivity) a share of its travel a second.
func turn_knob(key: String, way: float, delta: float) -> float:
	var span := knob_range(key)
	var step := maxf(absf(float(_setting(key, &"step", 1.0))), 0.0001)
	var speed := float(_setting(key, &"sensitivity", 50.0))
	if _kinds.get(LogicKeys.part(key)) == &"slider":
		step = maxf((span.y - span.x) / 20.0, 0.0001)
		speed = float(_setting_of(LogicKeys.part(key)).call(&"sensitivity", 50.0)) * 0.01 * (span.y - span.x)
	var now := float(knobs.get(key, 0.0))
	var by := signf(way) * step if delta <= 0.0 else way * speed * delta
	var next := clampf(now + by, span.x, span.y)
	if delta > 0.0:
		_knob_rest[key] = float(_knob_rest.get(key, now)) + by
		next = clampf(snappedf(_knob_rest[key], step), span.x, span.y) if _kinds.get(LogicKeys.part(key)) != &"slider" else clampf(_knob_rest[key], span.x, span.y)
	set_knob(key, next)
	return next


func set_knob(key: String, value: float, who := HERE) -> void:
	if is_push_button(key):   # what a player does to it (told by others too): held or let go
		if is_finite(value):
			press_button(key, value > 0.5, who)
		return
	_set_value(key, value)


func _set_value(key: String, value: float) -> void:
	if not is_finite(value) or float(knobs.get(key, NAN)) == value:
		return
	knobs[key] = value
	_changed = true
	_drive()
	_turn_controls()
	control_moved.emit(key, value)


func let_go_of_knob(key: String) -> void:
	_knob_rest.erase(key)


## Knobs, sliders, switches and toggle buttons whose "Set" input changed move to where it says, as if
## a player moved them (in between, players can): a knob or slider 0 to its lowest and 1 to its
## highest, a switch or toggle button on above 0.5 (with three positions, to the nearest). A push
## button's "Press" input holds it down for as long as it is on. What they are given when the vehicle is made only
## counts from when it changes.
func _follow_sets() -> void:
	for control: Dictionary in _controls:
		if is_push_button(control.key):   # held while its Press input is on: every step, not on a change
			_settle_button(control.key)
			continue
		if control.kind != &"knob" and control.kind != &"slider" and control.kind != &"switch" and control.kind != &"button":
			continue
		for value_key in _values_of(control.key):
			var input: String = control.key + (LogicPorts.slider_suffix("in", LogicPorts.slider_of(LogicKeys.suffix(value_key))) if control.kind == &"slider" else "")
			if not links.has(input):
				continue
			var given := value_of(links[input])
			if not is_finite(given):
				continue
			if _sets.has(input) and absf(given - float(_sets[input])) > 0.000001:
				var span := knob_range(value_key)
				if control.kind == &"switch" or control.kind == &"button":
					set_knob(value_key, clampf(roundf(given), span.x, span.y) if span.y > 1.5 else (1.0 if given > 0.5 else 0.0))
				else:
					set_knob(value_key, lerpf(span.x, span.y, clampf(given, 0.0, 1.0)))
			_sets[input] = given


func _turn_controls() -> void:
	for control: Dictionary in _controls:
		var key: String = control.key
		var look: ControlLook = control.look
		match control.kind:
			&"knob", &"dial", &"switch", &"button":
				var value := float(knobs.get(key, 0.0)) if control.kind != &"dial" else (value_of(links[key]) if links.has(key) else 0.0)
				var span := knob_range(key)
				look.show_share(0.5 if span.y <= span.x else (value - span.x) / (span.y - span.x))
				if control.kind == &"dial":
					var light := LogicKeys.named_input(control.at, "Light")
					look.show_backlight(LogicPorts.color_of(value_of(links[light])) if links.has(light) else Color.BLACK)
			&"slider":
				var values := _values_of(key)
				for i in values.size():
					var span := knob_range(values[i])
					look.show_share(0.5 if span.y <= span.x else (float(knobs.get(values[i], 0.0)) - span.x) / (span.y - span.x), i)
			&"light", &"indicator", &"bulb":
				look.show_lit(_light_color(control))


## What a lamp shines in, black while it is dark: what its Color input is given, whatever its On says;
## while that isn't linked, the colour of its glass as long as On is given more than 0.5.
func _light_color(control: Dictionary) -> Color:
	if links.has(control.key):
		return LogicPorts.color_of(value_of(links[control.key]))
	var on := LogicKeys.named_input(LogicKeys.cell(control.key), "On")
	return (control.look as ControlLook).tint() if links.has(on) and value_of(links[on]) > 0.5 else Color.BLACK


func _is_lit(key: String) -> bool:
	for control in _controls:
		if control.key == key and control.kind in LogicKeys.LAMPS:
			return _light_color(control).get_luminance() > 0.001
	return false


# ------------------------------------------------------------------ drawing

## Reads the result of the last step (the physics steps after this, like for the character).
func follow() -> void:
	for i in bodies.size():
		_before[i] = _now[i]
		if bodies[i] >= 0:
			_now[i] = _physics.get_body_transform(bodies[i])
	if machines != null and is_made():
		machines.step()


## The scene's origin moved.
func shift(move: Transform3D) -> void:
	for i in bodies.size():
		_before[i] = move * _before[i]
		_now[i] = _physics.get_body_transform(bodies[i]) if bodies[i] >= 0 else move * _now[i]
	_draw_at(Engine.get_physics_interpolation_fraction())


func _process(delta: float) -> void:
	if not is_made():
		return
	var changed := _changed
	_changed = false
	if machines != null and machines.give(_outputs):
		changed = true
	if not _processors.is_empty() and _run_processors(delta):
		changed = true
	# What follows other joints, dials and the rest, only when something they follow changed: a
	# vehicle standing still costs next to nothing.
	if not links.is_empty() and (_joints_moved() or changed):
		_follow_sets()
		_drive()
		_turn_controls()
	_draw_at(Engine.get_physics_interpolation_fraction())


## Whether a joint turned since the last time (and notes how far each is round now).
func _joints_moved() -> bool:
	var moved := _angles.size() != bodies.size()
	_angles.resize(bodies.size())
	for i in range(1, bodies.size()):
		if _hinges[i] >= 0:
			var angle := angle_of(i)
			if absf(angle - _angles[i]) > 0.0001:
				_angles[i] = angle
				moved = true
	return moved


func _draw_at(share: float) -> void:
	for i in _nodes.size():
		var at: Transform3D
		if bodies[i] >= 0:
			at = _now[i] if _before[i] == _now[i] else _before[i].interpolate_with(_now[i], share)
		else:   # nothing solid: it goes with what carries it, which comes before it
			at = _nodes[_infos[i].parent].global_transform
		if _nodes[i].global_transform != at:
			_nodes[i].global_transform = at
	if machines != null:
		machines.draw(share)
	for piston: Array in _pistons:
		(piston[0] as PistonLook).place(_nodes[piston[1]].global_transform, _nodes[piston[2]].global_transform)


## F3: the shapes the physics has. Secondary bodies have none (they touch nothing), so they aren't
## there.
func set_collider_view(on: bool) -> void:
	for piston: Array in _pistons:
		(piston[0] as PistonLook).visible = not on
	for i in _nodes.size():
		_nodes[i].visible = not on or int(_infos[i].solids) > 0
		_nodes[i].mesh = _mesh(_baked.get_collider_mesh(i)) if on else _mesh(_baked.get_mesh(i), _baked.get_far_indices(i))
		for child in _nodes[i].get_children():
			(child as Node3D).visible = not on
		if on:
			var flat := ShaderMaterial.new()
			flat.shader = preload("res://assets/shaders/collider.gdshader")
			flat.set_shader_parameter(&"color", COLORS[0 if i == 0 else 1])
			_nodes[i].material_override = flat
		else:
			_nodes[i].material_override = MaterialLibrary.get_material(&"vehicle")
