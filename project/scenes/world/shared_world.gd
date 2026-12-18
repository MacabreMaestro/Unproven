class_name SharedWorld
extends Node3D
## What players in the same world tell each other (Net carries it). As little as possible: the
## ground, plants, weather, waves, icebergs and volcanoes follow from the map, the seed, the clock
## and the weather settings on every machine by itself.
##
##   PLAYER   where someone is and looks, 15 times a second while that changes
##   BODIES   blocks on the move, 10 times a second, at most 32 in one packet
##   SETTLED  blocks that came to rest: exactly where
##   PLACE, REMOVE   blocks placed and removed
##   WEATHER, CLOCK  the host's settings and time
##   STRIKE   lightning
##
## Blocks: every machine simulates all of them, so they move at once and smoothly everywhere. Where
## the results differ, the machine of the player nearest to a block is right (`_is_mine`): it says
## where the block is, the others follow. So nobody has to simulate what is far away from them, and
## a new host changes nothing. A block is known by the same number on every machine (BlockStore).
##
## The host checks and passes on what guests send (receive() returning true).

enum Kind { PLACE, REMOVE, SETTLED, WEATHER, CLOCK, STRIKE, PLAYER, BODIES }

const PLAYER_EVERY := 1.0 / 15.0
const PLAYER_AT_LEAST := 1.0       # seconds: said again even if nothing changed
const BODIES_EVERY := 0.1
const CLOCK_EVERY := 5.0
const BODIES_IN_PACKET := 32       # so it fits one datagram
const LOOKED_AT := 300             # awake blocks looked at each time; more take turns
const MOVED := 0.01                # metres
const TURNED := 0.01               # radians
const SILENT := 1.5                # seconds without news of a block: it lies where it was last said to be
const CONCERNS := 3000.0           # metres: further away, others are told of movement once a second
const STRIKES_APART := 2000.0      # players closer together than this share their lightning
const MOST_BLOCKS := 100000

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var blocks: BlockStore
@export var build_tool: BuildTool
@export var weather: Weather
@export var tracks: Tracks
@export var view: WorldView
@export var hud: Hud

## The world scene.
var world: Node
## Where players of this world were last: Net.player_key() -> {position, yaw, pitch}. Saved with it.
var places := {}
## False while a guest waits for the state of the world.
var is_ready := true

var _others := {}          # member -> OtherPlayer
var _keys := {}            # member -> player key (host)
var _known := {}           # block number -> where it was last said to be (UnpPhysicsWorld.get_body_place)
var _heard := {}           # block number -> ticks when that was
var _moving := {}          # block number -> true: ours, and others were told that it moves
var _applying := false     # blocks are changing because someone else said so
var _player_in := 0.0
var _bodies_in := 0.0
var _clock_in := 0.0
var _since_player := 0.0
var _last_player := PackedByteArray()
var _turn := 0
var _concerned := {}       # host: [member, from, kind] -> ticks it was last passed on
var _strides := {}         # member -> [last flat place, metres since the last print, left]


func _ready() -> void:
	process_priority = 106   # after WorldView: the scene's origin may have moved
	Net.world = self
	Net.notice.connect(_on_notice)
	Net.changed.connect(_on_changed)
	if Net.is_online():
		_on_changed()
	blocks.block_placed.connect(_on_placed)
	blocks.block_removed.connect(_on_removed)
	weather.settings_changed.connect(func() -> void:
		if Net.role == Net.Role.HOST:
			Net.send(Kind.WEATHER, var_to_bytes(_weather_settings())))
	weather.struck_here.connect(func(record: Dictionary) -> void:
		if Net.is_online():
			Net.send(Kind.STRIKE, _write_strike(record)))


func _exit_tree() -> void:
	if Net.world == self:
		Net.world = null


func _on_notice(text: String) -> void:
	hud.show_toast(text, 4.0)


## Opens this world to others. Returns "" or what went wrong.
func open(port := 0) -> String:
	blocks.renumber()
	var problem := Net.host(port)
	if problem.is_empty():
		blocks.member = Net.member
		_known.clear()
		for number: int in blocks.numbers():
			_remember(number)
	return problem


func _on_changed() -> void:
	for who in Net.others():
		if not _others.has(who):
			var other := OtherPlayer.new()
			other.setup(physics_world, who)
			add_child(other)
			_others[who] = other
		_others[who].set_title(Net.member_name(who))
	if not Net.is_online():
		session_ended()


func player_left(who: int) -> void:
	if _others.has(who):
		_note_place(who)
		_others[who].queue_free()
		_others.erase(who)
	_strides.erase(who)


## Back to a world of one's own.
func session_ended() -> void:
	for who: int in _others.keys():
		player_left(who)
	_known.clear()
	_moving.clear()
	blocks.member = 0


## Feet of the other players nearby, in the scene.
func others_near(position: Vector3, distance: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for other: OtherPlayer in _others.values():
		if other.is_known() and other.feet.distance_squared_to(position) < distance * distance:
			out.append(other.feet)
	return out


func other_count() -> int:
	return _others.size()


func get_other(who: int) -> OtherPlayer:
	return _others.get(who)


# ------------------------------------------------------------------ joining

## Host: the world itself, for someone who hasn't got it.
func describe() -> Dictionary:
	return {"config": world.config, "map": MapFile.to_bytes(world.world_map)}


func set_player_key(who: int, key: String) -> void:
	_keys[who] = key


func _note_place(who: int) -> void:
	var other: OtherPlayer = _others.get(who)
	if other and other.is_known() and _keys.has(who) and not str(_keys[who]).is_empty():
		places[_keys[who]] = {"position": Array(other.place), "yaw": other.yaw, "pitch": other.pitch}


## Where everyone is, to save with the world.
func all_places() -> Dictionary:
	for who: int in _others:
		_note_place(who)
	return places


## Host: everything in the world as it is now, for one player.
func state_for(who: int) -> Dictionary:
	var state: Dictionary = world.collect_state()
	state.erase("blocks")
	state.erase("selected_block")
	var mine: Variant = places.get(_keys.get(who, ""))
	state["player"] = mine if mine is Dictionary else {"position": Array(physics_world.to_world(_free_place_near_me())), "yaw": player.yaw, "pitch": 0.0}
	var buffer := StreamPeerBuffer.new()
	buffer.put_u32(blocks.count())
	for number: int in blocks.numbers():
		_write_block(buffer, number)
	state["block_data"] = buffer.data_array
	return state


## On the ground a few steps from the host, where no block is.
func _free_place_near_me() -> Vector3:
	var feet := player.feet_position()
	for i in 24:
		var away := Vector2.from_angle(i * 2.4) * (2.5 + i * 0.4)
		var spot := physics_world.put_on_ground(physics_world.move_over_ground(feet, Vector3(away.x, 0.0, away.y)), 0.05)
		if blocks.ids_near(spot, 2.2).is_empty():
			return spot
	return feet


## Guest: the world as the host has it. The first time, everything; after a change of host only
## what differs is touched. `mine`: own changes [kind, data] the host may not have had yet.
func apply_state(state: Dictionary, mine: Array) -> void:
	var first := not is_ready
	if first:
		var saved: Variant = state.get("players")
		places = saved if saved is Dictionary else {}
		world.restore(state)
	else:
		_take_clock([state.get("day"), state.get("time_of_day")], true)
	var kept := {}
	var gone := {}
	for change: Array in mine:
		if change[0] == Kind.PLACE:
			kept[(change[1] as PackedByteArray).decode_u32(0)] = true
		elif change[0] == Kind.REMOVE:
			gone[(change[1] as PackedByteArray).decode_u32(0)] = true
	_applying = true
	blocks.member = Net.member
	var data: Variant = state.get("block_data")
	var buffer := _reader(data if data is PackedByteArray else PackedByteArray())
	var count := buffer.get_u32() if buffer.get_size() >= 4 else 0
	var there := {}
	for i in mini(count, MOST_BLOCKS):
		var block := _read_block(buffer)
		if block.is_empty():
			break
		there[block.number] = true
		if gone.has(block.number):
			continue
		if blocks.body_of(block.number) < 0:
			_place(block)
		_put(block.number, block.place)
	for number: int in blocks.numbers():
		if not there.has(number) and not kept.has(number):
			blocks.remove(blocks.body_of(number))
	_applying = false
	_moving.clear()
	_last_player = PackedByteArray()
	is_ready = true


# ------------------------------------------------------------------ taking in

## A message from `from`. On the host, true if the others should have it too.
func receive(kind: int, from: int, data: PackedByteArray) -> bool:
	if not is_ready or data.size() > 65536:
		return false
	match kind:
		Kind.PLAYER: return _receive_player(from, data)
		Kind.BODIES: return _receive_bodies(data)
		Kind.SETTLED: return _receive_settled(data)
		Kind.PLACE: return _receive_place(from, data)
		Kind.REMOVE: return _receive_remove(data)
		Kind.STRIKE: return _receive_strike(data)
		Kind.WEATHER, Kind.CLOCK:
			if from == Net.host_member and Net.role == Net.Role.GUEST:
				var said: Variant = bytes_to_var(data) if data.size() >= 4 else null
				if kind == Kind.CLOCK and said is Array and said.size() == 2:
					_take_clock(said, false)
				elif kind == Kind.WEATHER and said is Dictionary:
					weather.take_settings(said)
	return false


## Host: whether a player should hear now of someone's movement. Those far away hear it once a second.
func concerns(who: int, kind: int, from: int) -> bool:
	var a := _place_of(who)
	var b := _place_of(from)
	if a == Vector3.INF or b == Vector3.INF or a.distance_to(b) < CONCERNS:
		return true
	var key := [who, kind, from]
	var now := Time.get_ticks_msec()
	if now - int(_concerned.get(key, -10000)) < 1000:
		return false
	_concerned[key] = now
	return true


func _place_of(who: int) -> Vector3:
	if who == Net.member:
		return player.feet_position()
	var other: OtherPlayer = _others.get(who)
	return other.feet if other and other.is_known() else Vector3.INF


static func _is_sane(place: PackedFloat64Array) -> bool:
	for value in place:
		if not is_finite(value):
			return false
	if place.size() == 7 and Vector4(place[3], place[4], place[5], place[6]).length_squared() < 0.5:
		return false   # not a rotation
	return absf(place[0]) < 1e10 and absf(place[2]) < 1e10 and absf(place[1]) < 1e6


func _reader(data: PackedByteArray) -> StreamPeerBuffer:
	var buffer := StreamPeerBuffer.new()
	buffer.data_array = data
	return buffer


# ------------------------------------------------------------------ players

func _write_player() -> PackedByteArray:
	var place := physics_world.to_world(player.feet_position())
	var buffer := StreamPeerBuffer.new()
	buffer.put_double(place[0])
	buffer.put_double(place[2])
	buffer.put_float(place[1])
	buffer.put_half(player.yaw)
	buffer.put_half(player.pitch)
	buffer.put_u8((1 if player.is_crouched() else 0) | (2 if player.is_on_ground() else 0) | (4 if player.is_swimming() else 0))
	return buffer.data_array


func _receive_player(from: int, data: PackedByteArray) -> bool:
	var other: OtherPlayer = _others.get(from)
	if data.size() != 25 or other == null:
		return false
	var buffer := _reader(data)
	var x := buffer.get_double()
	var z := buffer.get_double()
	var place := PackedFloat64Array([x, buffer.get_float(), z])
	var yaw := buffer.get_half()
	var pitch := buffer.get_half()
	var flags := buffer.get_u8()
	if not _is_sane(place) or not is_finite(yaw) or not is_finite(pitch):
		return false
	other.take({"place": place, "yaw": yaw, "pitch": clampf(pitch, -1.6, 1.6),
		"crouched": flags & 1 != 0, "ground": flags & 2 != 0, "swimming": flags & 4 != 0})
	return true


## The others leave prints too, and push grass aside.
func _follow_others(delta: float) -> void:
	var pushing := PackedVector4Array()
	for who: int in _others:
		var other: OtherPlayer = _others[who]
		if not other.visible:
			continue
		pushing.append(Vector4(other.feet.x, other.feet.y, other.feet.z, Player.RADIUS))
		var place := physics_world.to_world(other.feet)
		var last: Array = _strides.get_or_add(who, [place, 0.0, false])
		var moved := Vector2(place[0] - last[0][0], place[2] - last[0][2])
		last[0] = place
		if moved.length() > 3.0 or not other.on_ground or other.swimming:
			continue
		last[1] += moved.length()
		if last[1] > 0.95:
			last[1] = 0.0
			last[2] = not last[2]
			tracks.step_of_other(place, moved.angle(), last[2], moved.length() / maxf(delta, 0.001))
	view.other_movers = pushing


# ------------------------------------------------------------------ blocks

func _write_block(buffer: StreamPeerBuffer, number: int) -> void:
	var body := blocks.body_of(number)
	var place := physics_world.get_body_place(body)
	buffer.put_u32(number)
	buffer.put_u8(blocks.type_index_of(body))
	buffer.put_double(place[0])
	buffer.put_double(place[2])
	for i: int in [1, 3, 4, 5, 6]:
		buffer.put_float(place[i])


## {} if it makes no sense.
func _read_block(buffer: StreamPeerBuffer) -> Dictionary:
	if buffer.get_available_bytes() < 41:
		return {}
	var number := buffer.get_u32()
	var type := buffer.get_u8()
	var x := buffer.get_double()
	var z := buffer.get_double()
	var place := PackedFloat64Array([x, buffer.get_float(), z])
	for i in 4:
		place.append(buffer.get_float())
	return {"number": number, "type": type, "place": place} if type < BlockCatalog.count() and number > 0 and _is_sane(place) else {}


func _place(block: Dictionary) -> void:
	var place: PackedFloat64Array = block.place
	var frame := physics_world.frame_at(place[0], place[1], place[2])
	blocks.place(block.type, frame.origin, frame.basis.get_rotation_quaternion() * Quaternion(place[3], place[4], place[5], place[6]).normalized(), block.number)


func _on_placed(number: int) -> void:
	if not Net.is_online():
		return
	_remember(number)
	if _applying:
		return
	var buffer := StreamPeerBuffer.new()
	_write_block(buffer, number)
	Net.send(Kind.PLACE, buffer.data_array)


func _on_removed(number: int) -> void:
	_known.erase(number)
	_heard.erase(number)
	_moving.erase(number)
	if Net.is_online() and not _applying:
		Net.send(Kind.REMOVE, _number_data(number))


func _number_data(number: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(4)
	data.encode_u32(0, number)
	return data


func _receive_place(from: int, data: PackedByteArray) -> bool:
	var block := _read_block(_reader(data))
	if block.is_empty() or blocks.body_of(block.number) >= 0:
		return false
	if Net.role == Net.Role.HOST:
		# Two players can put a block in the same place at once: the first one counts.
		var at := physics_world.frame_at(block.place[0], block.place[1], block.place[2]).origin
		if block.number >> BlockStore.MEMBER_SHIFT != from or blocks.count() >= MOST_BLOCKS \
				or not blocks.ids_near(at, BlockCatalog.SIZE * 0.5).is_empty():
			Net.send_to(from, Kind.REMOVE, _number_data(block.number))
			return false
	_applying = true
	_place(block)
	_applying = false
	return true


func _receive_remove(data: PackedByteArray) -> bool:
	if data.size() != 4:
		return false
	var body := blocks.body_of(data.decode_u32(0))
	if body < 0:
		return false
	_applying = true
	blocks.remove(body)
	_applying = false
	return true


func _remember(number: int) -> void:
	_known[number] = physics_world.get_body_place(blocks.body_of(number))
	_heard[number] = Time.get_ticks_msec()


## True if no other player is nearer to the block than this one: then this machine has the say.
func _is_mine(at: Vector3) -> bool:
	var own := player.feet_position().distance_squared_to(at)
	for who: int in _others:
		var other: OtherPlayer = _others[who]
		if other.is_known():
			var theirs := other.feet.distance_squared_to(at)
			if theirs < own or (theirs == own and who < Net.member):
				return false
	return true


## Puts a block where it is said to be, at rest or moving. On the move, small differences are evened
## out bit by bit.
func _put(number: int, place: PackedFloat64Array, velocity := Vector3.ZERO, spin := Vector3.ZERO, awake := false) -> void:
	var body := blocks.body_of(number)
	if body < 0:
		return
	var was := physics_world.get_body_place(body)
	physics_world.set_body_place(body, place, velocity, spin, awake)
	_remember(number)   # in our own copy of the map
	var now: PackedFloat64Array = _known[number]
	if awake and _distance(was, now) < 0.6:
		var turn := _rotation(was).slerp(_rotation(now), 0.5)
		physics_world.set_body_place(body, PackedFloat64Array([(was[0] + now[0]) * 0.5, (was[1] + now[1]) * 0.5, (was[2] + now[2]) * 0.5,
			turn.x, turn.y, turn.z, turn.w]), physics_world.get_body_motion(body)[0], physics_world.get_body_motion(body)[1], true)


static func _distance(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	return Vector3(a[0] - b[0], a[1] - b[1], a[2] - b[2]).length()


static func _rotation(place: PackedFloat64Array) -> Quaternion:
	return Quaternion(place[3], place[4], place[5], place[6]).normalized()


## Says where our blocks are that move, and corrects those of others that have strayed.
func _report_bodies() -> void:
	var awake := physics_world.get_awake_bodies()
	var now := Time.get_ticks_msec()
	var movers: Array[int] = []
	var still_up := {}
	var looked := mini(awake.size(), LOOKED_AT)
	for i in awake.size():
		still_up[awake[i]] = true
	for i in looked:
		var body := awake[(_turn + i) % awake.size()]
		var number := blocks.number_of(body)
		if number == 0 or not _known.has(number):
			continue
		var place := physics_world.get_body_place(body)
		var known: PackedFloat64Array = _known[number]
		if _distance(place, known) < MOVED and _rotation(place).angle_to(_rotation(known)) < TURNED:
			continue
		if _is_mine(blocks.get_transform_of(body).origin):
			if movers.size() < BODIES_IN_PACKET:
				movers.append(number)
				_remember(number)
				_moving[number] = true
		elif now - int(_heard[number]) > SILENT * 1000.0:
			_put(number, known)
	_turn = (_turn + looked) % maxi(awake.size(), 1)
	if not movers.is_empty():
		Net.send_fast(Kind.BODIES, _write_bodies(movers))
	var settled: Array[int] = []
	for number: int in _moving.keys():
		var body := blocks.body_of(number)
		if body < 0 or not still_up.has(body):
			_moving.erase(number)
			if body >= 0 and _is_mine(blocks.get_transform_of(body).origin):
				_remember(number)
				settled.append(number)
	if not settled.is_empty():
		var buffer := StreamPeerBuffer.new()
		for number in settled.slice(0, 1000):
			_write_block(buffer, number)
		Net.send(Kind.SETTLED, buffer.data_array)


## Positions are from the first block's, so 12 bytes are enough for each.
func _write_bodies(numbers: Array[int]) -> PackedByteArray:
	var first: PackedFloat64Array = _known[numbers[0]]
	var buffer := StreamPeerBuffer.new()
	buffer.put_double(first[0])
	buffer.put_double(first[2])
	for number in numbers:
		var place: PackedFloat64Array = _known[number]
		var motion := physics_world.get_body_motion(blocks.body_of(number))
		buffer.put_u32(number)
		buffer.put_float(place[0] - first[0])
		buffer.put_float(place[1])
		buffer.put_float(place[2] - first[2])
		for value: float in [place[3], place[4], place[5], place[6], motion[0].x, motion[0].y, motion[0].z, motion[1].x, motion[1].y, motion[1].z]:
			buffer.put_half(value)
	return buffer.data_array


func _receive_bodies(data: PackedByteArray) -> bool:
	if data.size() < 16 + 36 or (data.size() - 16) % 36 != 0 or data.size() > 16 + 36 * BODIES_IN_PACKET:
		return false
	var buffer := _reader(data)
	var x := buffer.get_double()
	var z := buffer.get_double()
	for i in (data.size() - 16) / 36:
		var number := buffer.get_u32()
		var dx := buffer.get_float()
		var altitude := buffer.get_float()
		var dz := buffer.get_float()
		var v := PackedFloat32Array()
		for k in 10:
			v.append(buffer.get_half())
		var place := PackedFloat64Array([x + dx, altitude, z + dz, v[0], v[1], v[2], v[3]])
		var velocity := Vector3(v[4], v[5], v[6])
		var spin := Vector3(v[7], v[8], v[9])
		if not _is_sane(place) or not velocity.is_finite() or not spin.is_finite():
			return false
		var body := blocks.body_of(number)
		if body < 0 or (_moving.has(number) and _is_mine(blocks.get_transform_of(body).origin)):
			continue   # gone, or ours to say
		_put(number, place, velocity.limit_length(300.0), spin.limit_length(50.0), true)
	return true


func _receive_settled(data: PackedByteArray) -> bool:
	var buffer := _reader(data)
	while buffer.get_available_bytes() > 0:
		var block := _read_block(buffer)
		if block.is_empty():
			return false
		if not _moving.has(block.number):
			_put(block.number, block.place)
	return true


# ------------------------------------------------------------------ clock and weather

func _weather_settings() -> Dictionary:
	var out := weather.serialize()
	out.erase("strikes")
	out.erase("weathered")
	return out


## The host set another time, or says what time it is.
func tell_clock() -> void:
	if Net.role == Net.Role.HOST:
		_clock_in = CLOCK_EVERY
		Net.send(Kind.CLOCK, var_to_bytes([world.day, world.time_of_day]))


func _take_clock(said: Array, at_once: bool) -> void:
	if said[0] is int and said[1] is float and is_finite(said[1]):
		world.follow_clock(maxi(said[0], 1), clampf(said[1], 0.0, 1.0), at_once)


func _write_strike(record: Dictionary) -> PackedByteArray:
	var buffer := StreamPeerBuffer.new()
	buffer.put_double(record.x)
	buffer.put_double(record.z)
	buffer.put_float(record.y)
	buffer.put_u32(record.seed)
	buffer.put_u32(maxi(0, blocks.number_of(record.block)))
	return buffer.data_array


func _receive_strike(data: PackedByteArray) -> bool:
	if data.size() != 28:
		return false
	var buffer := _reader(data)
	var x := buffer.get_double()
	var z := buffer.get_double()
	var place := PackedFloat64Array([x, buffer.get_float(), z])
	var shape := buffer.get_u32()
	if not _is_sane(place):
		return false
	weather.add_strike({"x": place[0], "y": place[1], "z": place[2], "clock": weather.clock, "seed": shape,
		"block": blocks.body_of(buffer.get_u32())})
	return true


## Lightning strikes near each player; of players close together the first makes it for all.
func _makes_lightning() -> bool:
	for who: int in _others:
		var other: OtherPlayer = _others[who]
		if who < Net.member and other.is_known() and other.feet.distance_to(player.feet_position()) < STRIKES_APART:
			return false
	return true


# ------------------------------------------------------------------ giving out

func _process(delta: float) -> void:
	weather.makes_lightning = _makes_lightning()
	build_tool.others = others_near(player.feet_position(), BuildTool.REACH + 3.0)
	_follow_others(delta)


func _physics_process(delta: float) -> void:
	if not Net.is_online() or not is_ready or _others.is_empty():
		return
	_player_in -= delta
	_since_player += delta
	if _player_in <= 0.0:
		_player_in = PLAYER_EVERY
		var now := _write_player()
		if now != _last_player or _since_player > PLAYER_AT_LEAST:
			_last_player = now
			_since_player = 0.0
			Net.send_fast(Kind.PLAYER, now)
	_bodies_in -= delta
	if _bodies_in <= 0.0:
		_bodies_in = BODIES_EVERY
		var started := PerfStats.begin()
		_report_bodies()
		PerfStats.end(&"Multiplayer", started)
	_clock_in -= delta
	if _clock_in <= 0.0:
		tell_clock()
