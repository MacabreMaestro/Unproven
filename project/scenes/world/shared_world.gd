class_name SharedWorld
extends Node3D
## What players in the same world tell each other (Net carries it). As little as possible: the
## ground, plants, weather, waves, icebergs and volcanoes follow from the map, the seed and the
## clock on every machine by itself.
##
##   PLAYER   where someone is and looks, 15 times a second while that changes
##   CLOCK    the host's time
##   WEATHER  the weather someone has set around them (Weather.own_patches)
##   STRIKE   lightning
##   VEHICLE  a vehicle somebody made: its parts, place and what is open on it (Vehicles)
##   VEHICLE_GONE, VEHICLE_USED   removed; opened, closed, started or stopped
##   VEHICLE_HOLDERS   the host: whose word counts for where each vehicle is
##   VEHICLE_MOVES     where the vehicles someone holds are, 15 times a second while they move
##   EDITING  somebody has gone to a vehicle editor, or left it
##   BUILD, BUILD_LOOK   between players who build one vehicle together (SharedBuild), to one of them each
##   CHAT     a line of text chat (Chat)
##   VOICE    sound from someone's microphone (Voice); the host passes it only to those near
##   NATION   the nation somebody plays for here
##   EDITOR_SIZES   the host: how large the building area of each vehicle editor is (EditorStations)
##   STRUCTURES   what fell or was put up (Structures)
##   BUILD_TALK   chat and voice of those who build together, a channel of their own (SharedBuild)
##
## The host checks and passes on what guests send (receive() returning true).

enum Kind { WEATHER, CLOCK, STRIKE, PLAYER, VEHICLE, VEHICLE_GONE, VEHICLE_USED, VEHICLE_HOLDERS, VEHICLE_MOVES, EDITING, BUILD, BUILD_LOOK, CHAT, VOICE, BUILD_TALK, NATION, EDITOR_SIZES, STRUCTURES }

const MOST_BYTES := 65536          # in one message
const PLAYER_EVERY := 1.0 / 20.0
const PLAYER_AT_LEAST := 1.0       # seconds: said again even if nothing changed
const CLOCK_EVERY := 5.0
const WEATHER_EVERY := 10.0        # seconds: said again, in case someone came in between
const CONCERNS := 3000.0           # metres: further away, others are told of movement once a second
const STRIKES_APART := 2000.0      # players closer together than this share their lightning

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var weather: Weather
@export var tracks: Tracks
@export var view: WorldView
@export var hud: Hud
@export var vehicles: Vehicles
@export var water_motion: WaterMotion
@export var structures: Structures

## The world scene.
var world: Node
## Where players of this world were last: Net.key_of() -> {position, yaw, pitch}. Saved with it.
var places := {}
## The nation each player of this world plays for: Net.key_of() -> its number. Saved with it.
var nations := {}
## What makes it one world on many computers (WorldShare); {} until it is opened to others.
var share := {}
## The line of this computer's own copy when it joined, if it had something the world doesn't come from.
var brings := {}
## False while a guest waits for the state of the world.
var is_ready := true
## Vehicles built together.
var building := SharedBuild.new()
## Talking to those nearby.
var voice := Voice.new()

var _others := {}          # member -> OtherPlayer
var _keys := {}            # member -> Net.key_of()
var _share_before := {}    # as it was before take_ball()
var _recipe := {}          # see describe()
var _map_bytes := PackedByteArray()
var _player_in := 0.0
var _clock_in := 0.0
var _weather_in := 0.0
var _since_player := 0.0
var _last_player := PackedByteArray()
var _concerned := {}       # host: [member, from, kind] -> ticks it was last passed on
var _ride := []            # [vehicle, body] this player was last carried by (_riding())
var _ride_off := 0.0       # s since they were last on it


func _ready() -> void:
	process_priority = 106   # after WorldView: the scene's origin may have moved
	building.hud = hud
	building.voice = voice
	add_child(building)
	voice.player = player
	voice.shared = self
	add_child(voice)
	hud.chat.player = player
	hud.chat.shared = self
	hud.chat.said_nearby = hud.name_tags.say
	hud.chat.typing_changed.connect(func() -> void: _player_in = 0.0)
	hud.name_tags.shared = self
	hud.name_tags.physics_world = physics_world
	Net.world = self
	Net.notice.connect(_on_notice)
	Net.changed.connect(_on_changed)
	if Net.is_online():
		_on_changed()
	weather.patches_changed.connect(_tell_weather)
	structures.changed_here.connect(_tell_structures)
	weather.struck_here.connect(func(record: Dictionary) -> void:
		if Net.is_online():
			Net.send(Kind.STRIKE, _write_strike(record)))


func _exit_tree() -> void:
	if Net.world == self:
		Net.world = null


func _on_notice(text: String) -> void:
	hud.show_toast(text, 4.0)
	hud.chat.system(text)


func _on_changed() -> void:
	for who: int in Net.roster:
		_keys[who] = Net.key_of(Net.roster[who].address)
	for who in Net.others():
		if not _others.has(who):
			var other := OtherPlayer.new()
			other.setup(physics_world, who, vehicles)
			other.rig().foot_down.connect(tracks.foot_down.bind(who))   # their prints where their feet come down
			add_child(other)
			_others[who] = other
			if is_ready:   # came in after this player: everyone welcomes them alike
				hud.chat.welcome(Net.member_name(who))
		_others[who].set_title(Net.member_name(who))
	if not Net.is_online():
		session_ended()


func player_left(who: int) -> void:
	if _others.has(who):
		_note_place(who)
		weather.end_patches(who)
		_others[who].queue_free()
		_others.erase(who)
	_keys.erase(who)
	building.player_left(who)
	vehicles.player_left(who)
	hud.chat.player_left(who)
	voice.player_left(who)


## Back to a world of one's own.
func session_ended() -> void:
	for who: int in _others.keys():
		player_left(who)
	building.unlocked = false


func other_count() -> int:
	return _others.size()


func get_other(who: int) -> OtherPlayer:
	return _others.get(who)


# ------------------------------------------------------------------ joining

## Host: the world itself, for someone who hasn't got it.
func describe() -> Dictionary:
	if _recipe.is_empty():
		_recipe = MapFile.recipe(world.world_map)
	return {"config": world.config, "map": _recipe, "share": WorldShare.for_others(share)}


## Host: what is known here of a player who comes in, by their Net.key_of().
func describe_player(key: String) -> Dictionary:
	return {"nation": nation_of(key), "known": places.has(key)}


## The map itself, for someone who can't make it from its recipe.
func map_bytes() -> PackedByteArray:
	if _map_bytes.is_empty():
		_map_bytes = MapFile.to_bytes(world.world_map)
	return _map_bytes


## What friends see it called.
func title() -> String:
	return str(world.config.get("name", "World"))


func _note_place(who: int) -> void:
	var other: OtherPlayer = _others.get(who)
	if other and other.is_known() and _keys.has(who):
		places[_keys[who]] = {"position": Array(other.place), "yaw": other.yaw, "pitch": other.pitch, "seat": vehicles.seat_of(who)}


## Where everyone is, to save with the world.
func all_places() -> Dictionary:
	for who: int in _others:
		_note_place(who)
	if Net.is_online() and is_ready and not Net.is_server(Net.member):
		places[Net.own_key()] = {"position": Array(physics_world.to_world(player.feet_position())), "yaw": player.yaw, "pitch": player.pitch, "seat": player.seating.describe()}
	return places


## Who plays for which nation, to save with the world.
func all_nations() -> Dictionary:
	if Net.is_online() and is_ready and world.nation > 0:
		nations[Net.own_key()] = world.nation
	return nations


func nation_of(key: String) -> int:
	return int(nations.get(key, 0))


## The nation this player has chosen.
func tell_nation() -> void:
	all_nations()
	_tell(Kind.NATION, PackedByteArray([world.nation]))


# ------------------------------------------------------------------ one world on many computers

## Host: the world is opened to others. `how`: name, persistent, moves.
func open_share(how: Dictionary) -> bool:
	var title := Net.clean_name(str(how.get("name", "")))
	if title.is_empty():
		title = str(share.get("name", "")) if not share.is_empty() else "%s's server" % Net.own_name()
	if share.is_empty():
		share = WorldShare.create(title, Net.own_key(), Net.own_name())
	elif not share.ball:
		return false
	share.name = title
	share.holder = Net.own_name()
	share.unsure = false
	share.persistent = bool(how.get("persistent", share.persistent))
	share.moves = bool(how.get("moves", share.moves))
	return world.save_copy()


## Guest: what the host says about it.
func take_share(said: Variant) -> void:
	var now := WorldShare.read(said)
	if now.is_empty() or (not share.is_empty() and share.id != now.id):
		return
	now.admin = (now.admins as Array).has(Net.own_key())
	share = now


## Guest, before the world opens: this computer may have a copy already. Returns its slot.
func find_copy() -> String:
	var slot := SaveSystem.find_share(share.id)
	var old := SaveSystem.load_world(slot) if not slot.is_empty() else {}
	if not old.is_empty():
		var was: Dictionary = old.share
		var got_to := float(old.state.get("play_time", 0.0))
		var last: Array = (share.history as Array).filter(func(entry: Dictionary) -> bool: return entry.token == was.token)
		# Kept as a turn of its own if the world doesn't come from it, or if this was the world.
		if was.ball or (was.token != share.token and last.is_empty()):
			SaveSystem.write_turn(slot, old.config, old.state, was)
			if was.token != share.token and last.is_empty():
				brings = WorldShare.entry_of(was, got_to)
	return slot


func remember_turn(said: Dictionary) -> void:
	var entry := WorldShare.read_entry(said)
	if not entry.is_empty() and entry.token != share.token:
		WorldShare.remember(share, entry)


## Tokens of the turns this computer has the state of.
func kept_turns() -> Array[String]:
	return SaveSystem.list_turns(world.slot)


func load_turn(token: String) -> Dictionary:
	return SaveSystem.load_turn(world.slot, token)


## The world is about to go to another computer, or back: keeps how it is now.
func end_turn() -> void:
	if is_ready and not share.is_empty():
		SaveSystem.write_turn(world.slot, world.config, world.collect_state(), share)


## From now on the world is the one here.
func take_ball() -> void:
	_share_before = share
	share = WorldShare.take(share, Net.own_name(), world.play_time)
	world.save_copy()


## It wasn't so: the others still have it.
func give_back_ball() -> void:
	share = _share_before
	drop_ball()


func drop_ball() -> void:
	share.ball = false
	share.unsure = false
	world.save_copy()


func set_unsure(on: bool) -> void:
	if share.unsure != on:
		share.unsure = on
		world.save_copy()


## Guest: writes this computer's copy.
func keep_copy() -> void:
	if is_ready and not share.is_empty():
		world.save_copy()


## Host: everybody goes on from the state of an earlier turn.
func begin_turn_from(state: Dictionary) -> void:
	end_turn()
	share = WorldShare.take(share, Net.own_name(), world.play_time)
	go_back_to(state)
	world.save_copy()


## The world as in `state`; whoever is in it stays where they are.
func go_back_to(state: Dictionary) -> void:
	world.go_back_to(state)


## Host: everything in the world as it is now, for one player.
func state_for(who: int) -> Dictionary:
	var state: Dictionary = world.collect_state()
	var patches := weather.others.duplicate()
	patches.erase(who)
	patches[Net.member] = weather.own_patches()
	state["patches"] = patches
	var mine: Variant = places.get(_keys.get(who, ""))
	state["player"] = (mine as Dictionary).duplicate() if mine is Dictionary else _first_place(who)
	state.player["nation"] = nation_of(_keys.get(who, ""))
	return state


## Where someone new begins: at the first vehicle editor, those who come one after the other side by side.
func _first_place(who: int) -> Dictionary:
	var stations: EditorStations = world.editor_stations
	if stations.count() == 0:
		return {"position": Array(physics_world.to_world(_free_place_near_me())), "yaw": player.level_look().x, "pitch": 0.0}
	var at: Dictionary = world.place_at_editor(0, (who % 5 - 2) * 1.2)
	return {"position": Array(physics_world.to_world(at.feet)), "yaw": at.yaw, "pitch": at.pitch}


## On the ground a few steps behind the host.
func _free_place_near_me() -> Vector3:
	var away := Basis(Vector3.UP, player.level_look().x) * Vector3(0.0, 0.0, 2.5)
	return physics_world.put_on_ground(physics_world.move_over_ground(player.feet_position(), away), 0.05)


## Guest: the world as the host has it. After a change of host only the clock can differ.
func apply_state(state: Dictionary) -> void:
	if is_ready:
		_take_clock([state.get("day"), state.get("time_of_day"), state.get("time_held"), state.get("clock")], true)
	else:
		var saved: Variant = state.get("players")
		places = saved if saved is Dictionary else {}
		world.restore(state)
		var patches: Variant = state.get("patches")
		if patches is Dictionary:
			for who: Variant in patches:
				if who is int and patches[who] is PackedFloat64Array:
					weather.take_patches(who, patches[who])
	_last_player = PackedByteArray()
	is_ready = true


# ------------------------------------------------------------------ taking in

## A message from `from`. On the host, true if the others should have it too.
func receive(kind: int, from: int, data: PackedByteArray) -> bool:
	if not is_ready or data.size() > MOST_BYTES:
		return false
	match kind:
		Kind.PLAYER: return _receive_player(from, data)
		Kind.STRIKE: return _receive_strike(data)
		Kind.WEATHER: return data.size() % 8 == 0 and weather.take_patches(from, data.to_float64_array())
		Kind.CLOCK:
			if from == Net.host_member and Net.role == Net.Role.GUEST:
				var said: Variant = bytes_to_var(data) if data.size() >= 4 else null
				if said is Array:
					_take_clock(said, false)
		Kind.VEHICLE: return _receive_vehicle(from, data)
		Kind.VEHICLE_GONE: return _receive_vehicle_gone(from, data)
		Kind.VEHICLE_USED:
			if data.size() == 7:
				return vehicles.take_used(data.decode_s32(0), data.decode_u16(4), data.decode_s8(6))
			if data.size() == 5:    # locked or unlocked
				return vehicles.take_locked(data.decode_s32(0), data[4] != 0, _keys.get(from, ""))
			if data.size() == 15:   # a knob, or a slider of a panel
				var key := LogicKeys.key_of(Vector3i(data.decode_s16(4), data.decode_s16(6), data.decode_s16(8))) + LogicPorts.slider_suffix("out", data[14])
				return vehicles.take_knob(data.decode_s32(0), key, data.decode_float(10), from)
			if data.size() == 9:    # someone sat down in a seat, or got up
				return vehicles.take_seat(data.decode_s32(0), data[4], data.decode_s32(5), from)
		Kind.VEHICLE_MOVES: return vehicles.take_moves(from, data)
		Kind.VEHICLE_HOLDERS:
			if from == Net.host_member and Net.role == Net.Role.GUEST and data.size() % 8 == 0:
				vehicles.take_holders(data.to_int32_array())
		Kind.EDITING: return building.take_editing(from, data)
		Kind.BUILD: building.receive(from, data)
		Kind.BUILD_LOOK: building.take_look(from, data)
		Kind.BUILD_TALK: building.take_talk(from, data)
		Kind.NATION:
			if data.size() == 1 and _keys.has(from) and data[0] > 0 and data[0] <= (world.world_map.get_politics().nations as Array).size():
				nations[_keys[from]] = data[0]
				return true
		Kind.EDITOR_SIZES:
			if from == Net.host_member and Net.role == Net.Role.GUEST and data.size() % 12 == 0:
				world.editor_stations.take_sizes(data.to_int32_array())
		Kind.STRUCTURES:
			if data.size() > 1 and data.size() % 8 == 1:
				return structures.take(data.slice(1).to_int64_array(), data[0] != 0, from == Net.host_member and Net.role == Net.Role.GUEST)
		Kind.CHAT: return hud.chat.take(from, data)
		Kind.VOICE:
			if Net.role == Net.Role.HOST and voice.may_pass(from, data.size()):
				_pass_voice(from, data)
			voice.take(from, data)
	return false


## Sound from this player's microphone (Voice), for those near.
func talk(data: PackedByteArray) -> void:
	if Net.role == Net.Role.HOST:
		_pass_voice(Net.member, data)
	else:
		Net.send_unkept(Kind.VOICE, data)


## Host: passes sound on to the players near the one who talks.
func _pass_voice(from: int, data: PackedByteArray) -> void:
	var at := _place_of(from)
	if at == Vector3.INF:
		return
	for who in Net.others():
		if who != from and _place_of(who).distance_to(at) <= Chat.LOCAL_RADIUS + 10.0:
			Net.pass_to(who, Kind.VOICE, from, data)


## Host: whether guests may send this to one player only, without the host looking at it.
func is_private(kind: int) -> bool:
	return kind == Kind.BUILD or kind == Kind.BUILD_LOOK or kind == Kind.BUILD_TALK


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
	return absf(place[0]) < 1e10 and absf(place[2]) < 1e10 and absf(place[1]) < 1e6


func _reader(data: PackedByteArray) -> StreamPeerBuffer:
	var buffer := StreamPeerBuffer.new()
	buffer.data_array = data
	return buffer


# ------------------------------------------------------------------ players

## The player's place and how they move, 35 bytes; climbing (Climb), 18 more; carried by a vehicle (on
## it, climbing it, or jumping about on it), 17 more: which of its bodies and where on it, so that the
## others show them where they are on it as they see it, without lagging behind it however fast it goes.
## In a seat (Seating), that place is the seat's.
const PLAYER_BYTES := 35
const CLIMB_BYTES := 18
const RIDE_BYTES := 17
const CLIMBING := 32       # flags: the climbing part follows
const RIDING := 64         # and the vehicle part
const SITTING := 128       # in a seat of it
const RIDE_AFTER := 1.5    # s off a vehicle (in the air) that they are still taken to be on it


func _write_player() -> PackedByteArray:
	# Where the body is drawn (between physics steps), so it matches the time it is said at.
	var place := physics_world.to_world(player.global_position)
	var climb := player.climb.describe(Engine.get_physics_interpolation_fraction()) if player.climb != null else {"mode": Climb.NONE}
	var seated := player.is_seated()
	var ride := _riding(climb) if not seated else player.seating.riding()
	var look := player.level_look() if not seated else Vector2(player.yaw, player.pitch)   # in a seat, from the way it faces
	var buffer := StreamPeerBuffer.new()
	buffer.put_double(place[0])
	buffer.put_double(place[2])
	buffer.put_float(place[1])
	buffer.put_half(look.x)
	buffer.put_half(look.y)
	buffer.put_u8((1 if player.is_crouched() else 0) | (2 if player.is_on_ground() else 0) | (4 if player.is_swimming() else 0)
		| (8 if hud.chat.is_typing_nearby() else 0) | (16 if player.is_preparing_jump() else 0)
		| (CLIMBING if int(climb.mode) != Climb.NONE else 0) | (RIDING if not ride.is_empty() else 0) | (SITTING if seated else 0))
	buffer.put_u8(player.move_state)   # how the legs go: Player.move_state
	for axis in 3:   # and exactly how fast they step (Player.motion)
		buffer.put_half(player.motion[axis])
	buffer.put_u8(roundi(player.rig().held_back * 127.0) | (128 if player.rig().cramped else 0))
	if int(climb.mode) != Climb.NONE:
		buffer.put_u8(int(climb.mode) | (8 if climb.mirror else 0))
		buffer.put_u8(clampi(int(climb.top), 0, 255))
		buffer.put_float(climb.at)
		buffer.put_half(climb.rung)
		buffer.put_half(climb.edge)
		buffer.put_half(climb.way)
		# The ladder's frame: in the vehicle's that carries them, else in their own (upright where they are).
		var basis: Basis = climb.basis if climb.vehicle != 0 else player.global_basis.inverse() * (climb.basis as Basis)
		var turn := basis.get_rotation_quaternion()
		if turn.w < 0.0:
			turn = -turn
		buffer.put_half(turn.x)
		buffer.put_half(turn.y)
		buffer.put_half(turn.z)
	if not ride.is_empty():
		var vehicle: Vehicle = ride[0]
		var local: Vector3 = ride[2] if seated else vehicle.drawn_frame(ride[1]).affine_inverse() * player.global_position
		buffer.put_32(vehicle.id)
		buffer.put_u8(ride[1])
		for axis in 3:
			buffer.put_float(local[axis])
	# Last, when it was said (ms, wrapping): the others play it back at the pace it was said,
	# however unevenly it reaches them. Not part of telling whether anything changed.
	buffer.put_u16(Time.get_ticks_msec() & 0xffff)
	return buffer.data_array


## The vehicle that carries the player, [vehicle, body], or []: the one they climb, stand on, or were
## on a moment ago and are still near (a jump on a deck).
func _riding(climb: Dictionary) -> Array:
	var handle := player.character_handle()
	var found := []
	if int(climb.mode) != Climb.NONE:
		var vehicle: Vehicle = vehicles.get_vehicle(int(climb.vehicle)) if int(climb.vehicle) != 0 else null
		if vehicle != null and vehicle.is_made():
			found = [vehicle, int(climb.body)]
	elif handle >= 0:
		found = vehicles.vehicle_of_body(physics_world.get_character_carrier(handle))
	if not found.is_empty():
		_ride = found
		_ride_off = 0.0
		return found
	_ride_off += PLAYER_EVERY
	if _ride.is_empty() or not is_instance_valid(_ride[0]) or not (_ride[0] as Vehicle).is_made() or _ride_off > RIDE_AFTER \
			or player.is_on_ground() or int(climb.mode) != Climb.NONE:
		_ride = []
		return []
	var vehicle: Vehicle = _ride[0]
	var near := (vehicle.drawn_frame(_ride[1]).affine_inverse() * player.global_position).distance_to(vehicle.bounds().get_center())
	if near > vehicle.bounds().size.length() * 0.5 + 2.0:
		_ride = []
	return _ride


func _receive_player(from: int, data: PackedByteArray) -> bool:
	var other: OtherPlayer = _others.get(from)
	if data.size() < PLAYER_BYTES or other == null:
		return false
	var buffer := _reader(data)
	var x := buffer.get_double()
	var z := buffer.get_double()
	var place := PackedFloat64Array([x, buffer.get_float(), z])
	var yaw := buffer.get_half()
	var pitch := buffer.get_half()
	var flags := buffer.get_u8()
	if data.size() != PLAYER_BYTES + (CLIMB_BYTES if flags & CLIMBING else 0) + (RIDE_BYTES if flags & RIDING else 0):
		return false
	var move := buffer.get_u8()
	var motion := Vector3(buffer.get_half(), buffer.get_half(), buffer.get_half())
	var effort := buffer.get_u8()
	var state := {"place": place, "yaw": yaw, "held_back": (effort & 127) / 127.0, "cramped": effort & 128 != 0, "pitch": clampf(pitch, -1.6, 1.6),
		"crouched": flags & 1 != 0, "ground": flags & 2 != 0, "swimming": flags & 4 != 0, "typing": flags & 8 != 0,
		"preparing": flags & 16 != 0, "sitting": flags & SITTING != 0, "move": move, "motion": motion.limit_length(20.0)}
	if flags & CLIMBING:
		var kind := buffer.get_u8()
		var climb := {"mode": clampi(kind & 7, Climb.NONE, Climb.MANTLE), "mirror": kind & 8 != 0, "top": buffer.get_u8(),
			"at": buffer.get_float(), "rung": buffer.get_half(), "edge": buffer.get_half(), "way": buffer.get_half()}
		var turn := Vector3(buffer.get_half(), buffer.get_half(), buffer.get_half())
		var values := [climb.at, climb.rung, climb.edge, climb.way]
		if not turn.is_finite() or turn.length() > 1.01 or values.any(func(value: float) -> bool: return not is_finite(value) or absf(value) > 1e5):
			return false
		climb["turn"] = Quaternion(turn.x, turn.y, turn.z, sqrt(maxf(1.0 - turn.length_squared(), 0.0))).normalized()
		climb.rung = clampf(climb.rung, 0.05, 5.0)
		state["climb"] = climb
	if flags & RIDING:
		var ride := [buffer.get_32(), buffer.get_u8(), Vector3(buffer.get_float(), buffer.get_float(), buffer.get_float())]
		if not (ride[2] as Vector3).is_finite() or (ride[2] as Vector3).length() > 1e5:
			return false
		state["ride"] = ride
	var said := buffer.get_u16()
	if not _is_sane(place) or not is_finite(yaw) or not is_finite(pitch) or not motion.is_finite():
		return false
	other.take(state, said)
	return true


## The others push grass aside (their prints: CharacterRig.foot_down, Tracks).
func _follow_others() -> void:
	var pushing := PackedVector4Array()
	for who: int in _others:
		var other: OtherPlayer = _others[who]
		if not other.visible:
			continue
		pushing.append(Vector4(other.feet.x, other.feet.y, other.feet.z, Player.RADIUS))
		if other.is_loose():
			water_motion.add_person(who, other.rig(), other.velocity)
	view.other_movers = pushing


# ------------------------------------------------------------------ structures

## They fell, or were put up, on this computer.
func _tell_structures(ids: PackedInt64Array, stand: bool) -> void:
	if Net.is_online():
		for i in range(0, ids.size(), Structures.MOST_AT_ONCE):
			_tell(Kind.STRUCTURES, PackedByteArray([int(stand)]) + ids.slice(i, i + Structures.MOST_AT_ONCE).to_byte_array())


# ------------------------------------------------------------------ vehicles

## Everyone in this world with a body.
func players() -> Array[int]:
	var out: Array[int] = []
	if not Net.is_server(Net.member):
		out.append(Net.member)
	for who: int in _others:
		if (_others[who] as OtherPlayer).is_known():
			out.append(who)
	return out


## Metres from a player to a place in the scene, INF if they aren't there.
func distance_to(who: int, at: Vector3) -> float:
	var place := _place_of(who) if players().has(who) else Vector3.INF
	return INF if place == Vector3.INF else place.distance_to(at)


func _tell(kind: Kind, data: PackedByteArray) -> void:
	if Net.is_online() and is_ready:
		Net.send(kind, data)


func tell_vehicle(said: Dictionary) -> void:
	_tell(Kind.VEHICLE, var_to_bytes(said))


func tell_vehicle_gone(id: int) -> void:
	_tell(Kind.VEHICLE_GONE, PackedInt32Array([id]).to_byte_array())


func tell_vehicle_used(id: int, body: int, state: int) -> void:
	var data := PackedByteArray()
	data.resize(7)
	data.encode_s32(0, id)
	data.encode_u16(4, body)
	data.encode_s8(6, state)
	_tell(Kind.VEHICLE_USED, data)


func tell_vehicle_knob(id: int, key: String, value: float) -> void:
	var cell := LogicKeys.cell(key)
	var data := PackedByteArray()
	data.resize(15)
	data.encode_s32(0, id)
	for i in 3:
		data.encode_s16(4 + i * 2, cell[i])
	data.encode_float(10, value)
	data[14] = maxi(LogicPorts.slider_of(LogicKeys.suffix(key)), 0)
	_tell(Kind.VEHICLE_USED, data)


func tell_vehicle_locked(id: int, on: bool) -> void:
	var data := PackedByteArray()
	data.resize(5)
	data.encode_s32(0, id)
	data[4] = 1 if on else 0
	_tell(Kind.VEHICLE_USED, data)


## `who` is in a seat now (Vehicle.FREE: nobody). `to`: only that player (the host), 0 everyone.
func tell_vehicle_seat(id: int, seat: int, who: int, to := 0) -> void:
	var data := PackedByteArray()
	data.resize(9)
	data.encode_s32(0, id)
	data[4] = seat
	data.encode_s32(5, who)
	if to == 0:
		_tell(Kind.VEHICLE_USED, data)
	else:
		Net.send_to(to, Kind.VEHICLE_USED, data)


func tell_vehicle_holders(said: PackedInt32Array) -> void:
	_tell(Kind.VEHICLE_HOLDERS, said.to_byte_array())


func tell_vehicle_moves(data: PackedByteArray) -> void:
	Net.send_fast(Kind.VEHICLE_MOVES, data)


func _receive_vehicle(from: int, data: PackedByteArray) -> bool:
	var said: Variant = bytes_to_var(data) if data.size() >= 4 else null
	if not said is Dictionary:
		return false
	if Net.role == Net.Role.HOST and str(said.get("owner", "")) != _keys.get(from, ""):
		return false
	if vehicles.take(said):
		return true
	if Net.role == Net.Role.HOST and said.get("id") is int and vehicles.get_vehicle(said.id) == null:
		Net.send_to(from, Kind.VEHICLE_GONE, PackedInt32Array([said.id]).to_byte_array())   # no room for it
	return false


func _receive_vehicle_gone(from: int, data: PackedByteArray) -> bool:
	if data.size() != 4:
		return false
	var vehicle := vehicles.get_vehicle(data.decode_s32(0))
	if vehicle == null:
		return false
	var key: String = _keys.get(from, "")
	if Net.role == Net.Role.HOST and vehicle.locked and vehicle.owner_key != key and not (share.get("admins", []) as Array).has(key):
		return false
	vehicles.remove(vehicle.id, false)
	return true


# ------------------------------------------------------------------ clock and weather

func _tell_weather() -> void:
	if Net.is_online() and is_ready:
		_weather_in = WEATHER_EVERY
		Net.send(Kind.WEATHER, weather.own_patches().to_byte_array())


## The host changed the size of a vehicle editor's building area.
func tell_editor_sizes() -> void:
	if Net.role == Net.Role.HOST:
		_tell(Kind.EDITOR_SIZES, world.editor_stations.sizes().to_byte_array())


## The host set another time, or says what time it is.
func tell_clock() -> void:
	if Net.role == Net.Role.HOST:
		_clock_in = CLOCK_EVERY
		Net.send(Kind.CLOCK, var_to_bytes([world.day, world.time_of_day, world.time_held, world.clock]))


func _take_clock(said: Array, at_once: bool) -> void:
	if said.size() == 4 and said[0] is int and said[1] is float and is_finite(said[1]) and said[2] is bool and said[3] is float and is_finite(said[3]):
		world.follow_clock(maxi(said[0], 1), clampf(said[1], 0.0, 1.0), said[2], maxf(said[3], 0.0), at_once)


func _write_strike(record: Dictionary) -> PackedByteArray:
	var buffer := StreamPeerBuffer.new()
	buffer.put_double(record.x)
	buffer.put_double(record.z)
	buffer.put_float(record.y)
	buffer.put_u32(record.seed)
	return buffer.data_array


func _receive_strike(data: PackedByteArray) -> bool:
	if data.size() != 24:
		return false
	var buffer := _reader(data)
	var x := buffer.get_double()
	var z := buffer.get_double()
	var place := PackedFloat64Array([x, buffer.get_float(), z])
	var shape := buffer.get_u32()
	if not _is_sane(place):
		return false
	weather.add_strike({"x": place[0], "y": place[1], "z": place[2], "clock": weather.clock, "seed": shape})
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
	weather.makes_lightning = _makes_lightning() and not Net.is_server(Net.member)
	_follow_others()


func _physics_process(delta: float) -> void:
	if not Net.is_online() or not is_ready or _others.is_empty():
		return
	_player_in -= delta
	_since_player += delta
	if _player_in <= 0.0 and not Net.is_server(Net.member):
		_player_in = PLAYER_EVERY
		var now := _write_player()
		if now.slice(0, -2) != _last_player.slice(0, -2) or _since_player > PLAYER_AT_LEAST:
			_last_player = now
			_since_player = 0.0
			Net.send_fast(Kind.PLAYER, now)
	_clock_in -= delta
	if _clock_in <= 0.0:
		tell_clock()
	_weather_in -= delta
	if _weather_in <= 0.0:
		_weather_in = WEATHER_EVERY
		if not weather.own_patches().is_empty():
			_tell_weather()
