extends Node
## Playing together: who is in the session, how they are connected, and who hosts. What is actually
## shared about the world is SharedWorld's business; this only carries its messages.
##
## One player hosts; everyone else is connected to the host and to nobody else, over Steam
## (SteamService, SteamPeer). Every player has the whole world, so hosting can move to someone else
## while playing:
##   hand_over()   the host chooses. The new host is ready for the others before anyone moves.
##   _on_lost()    the host is gone. Everybody knows the same order: the first in it who is still
##                 there becomes the host, the others connect to them.
## Nobody loads anything again. If nobody can be reached, everyone plays on alone.
##
## A player is known by a number (1..MOST_MEMBERS) that stays theirs as long as the session lasts,
## whoever hosts. Their address is their Steam account. Nothing received is trusted to have the
## right shape, and objects are never decoded.

## The session started, ended, or someone came or went.
signal changed
## Something to tell the player.
signal notice(text: String)
## This machine hosts from now on, after being a guest.
signal became_host
## What join() is doing: text and how much of it is done (0..1).
signal join_progress(text: String, part: float)
## join() came to an end: "" if the world can be opened, otherwise what went wrong.
signal join_ended(problem: String)
## There is no world to go on with here: it wasn't open yet, or the host removed this player.
signal put_out(reason: String)

enum Role { ALONE, HOST, GUEST }

const MOST_PLAYERS := 8
const MOST_MEMBERS := 250        # numbers given out in one session
const FOLLOW_FOR := 24.0         # seconds spent trying to reach a new host
const JOIN_FOR := 20.0
const RESEND := 3.0              # seconds of own changes that are sent again to a new host
const WAIT_FOR_REJOIN := 35.0    # seconds a new host keeps the places of the others
const TEND_EVERY := 1.0
const MAP_PART := 48000          # bytes; a map drawn by hand is sent in parts ...
const PARTS_AHEAD := 8           # ... this many before the first has arrived, so play isn't held up
const DEFAULT_OPTIONS := {"friends": true, "most": MOST_PLAYERS, "password": ""}

var role := Role.ALONE
var member := 0                  # this player's number, 0 while alone
## Everyone: member -> {name, address, playing (bool: in the world, not loading)}.
var roster := {}
## The member who hosts.
var host_member := 0
## How the session was opened: {friends (bool: they can join without an invitation), most, password
## (a hash, "" = none)}. Everybody has it, as anyone may become the host.
var options := DEFAULT_OPTIONS.duplicate()
## For the world scene when it opens a shared world: {config, map (UnpWorldMap)}.
var welcome := {}
## The running world (SharedWorld), or null.
var world: Node = null
## False while a guest is between two hosts.
var connected := true
## How players reach each other. The self test puts a LocalTransport here.
var transport: Object = SteamService

var _members := {}               # host: peer id -> member
var _used := 1                   # highest member number given out
var _recent: Array = []          # [ticks, kind, data] of the last changes sent
var _next_server: MultiplayerPeer   # opened for a handover that is being prepared
var _prepared := 0               # host: answer to a handover, 1 yes, -1 no
var _expected_until := 0         # new host: ticks until the others must be back
var _greeted := {}               # members whose arrival was announced (a new host makes everybody arrive again)
var _busy := false               # an attempt to connect, or a change of host, is running
var _refused := ""
var _removed := {}               # host: addresses that may not come back this session
var _tend_in := 0.0
var _parts := {}                 # host: peer id -> {bytes, next}: maps being sent
var _parcel := {}                # guest: {config, parts, got}: the map being received


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # a menu must not cut the connection
	multiplayer.server_relay = false           # guests only ever talk to the host
	multiplayer.peer_disconnected.connect(_on_peer_left)
	multiplayer.server_disconnected.connect(_on_lost)


func is_online() -> bool:
	return role != Role.ALONE


## Whether somebody else is in this world too: then it goes on whatever one player does. A host who
## is alone can still pause it.
func has_company() -> bool:
	return role == Role.GUEST or (role == Role.HOST and not others().is_empty())


## True where the world is decided: the host, or anyone playing alone.
func is_authority() -> bool:
	return role != Role.GUEST


static func clean_name(text: String) -> String:
	var out := ""
	for c in text.strip_edges().left(32):
		if c.unicode_at(0) >= 32 and c.unicode_at(0) != 127:
			out += c
	return out.strip_edges()


static func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version"))


static func _hash_of(password: String) -> String:
	return "" if password.is_empty() else ("unproven session " + password).sha256_text()


## Who a player is to a world they come back to.
static func _key_of(address: int) -> String:
	return ("unproven %d" % address).sha256_text().left(32)


func member_name(who: int) -> String:
	return str((roster.get(who, {}) as Dictionary).get("name", "Somebody"))


## A player's colour, the same on every machine.
static func color_of(who: int) -> Color:
	return Color.from_hsv(fposmod(who * 0.381966, 1.0), 0.55, 0.85)


## The other players who are in the world.
func others() -> Array[int]:
	var out: Array[int] = []
	for who: int in roster:
		if who != member and roster[who].playing:
			out.append(who)
	out.sort()
	return out


# ------------------------------------------------------------------ starting and ending

## Opens the running world to others; `how` as DEFAULT_OPTIONS, with the password in plain text.
## Returns "" or what went wrong. Await it.
func host(how := {}) -> String:
	if role != Role.ALONE or _busy:
		return "You are already playing together."
	_busy = true
	var chosen := DEFAULT_OPTIONS.duplicate()
	chosen.merge(how, true)
	options = {"friends": bool(chosen.friends), "most": clampi(int(chosen.most), 2, MOST_PLAYERS), "password": _hash_of(str(chosen.password))}
	var problem: String = await transport.create_lobby(options.friends, options.most)
	_busy = false
	if not problem.is_empty():
		return problem
	var peer: MultiplayerPeer = transport.open_host()
	if peer == null or world == null:
		transport.leave_lobby()
		return "The session could not be opened."
	multiplayer.multiplayer_peer = peer
	role = Role.HOST
	member = 1
	host_member = 1
	_used = 1
	_members.clear()
	_removed.clear()
	roster = {1: {"name": _own_name(), "address": transport.own_address(), "playing": true}}
	connected = true
	_tend()
	changed.emit()
	return ""


func _own_name() -> String:
	var own := clean_name(transport.own_name())
	return own if not own.is_empty() else "Player"


## Goes into a lobby, connects to its host and fetches their world. Ends with join_ended; then
## open the world scene.
func join(lobby: int, password := "") -> void:
	if _busy or role != Role.ALONE:
		return
	_busy = true
	_refused = ""
	welcome = {}
	_parcel = {}
	join_progress.emit("Asking Steam…", 0.0)
	var found: Dictionary = await transport.join_lobby(lobby)
	var problem := str(found.get("problem", ""))
	if problem.is_empty() and _refused.is_empty():
		join_progress.emit("Connecting to the host…", 0.0)
		if not await _reach(found.host, JOIN_FOR) and _refused.is_empty():
			problem = "The host could not be reached."
	if not problem.is_empty() or not _refused.is_empty():
		_end_join(_refused if not _refused.is_empty() else problem)
		return
	role = Role.GUEST
	_hello.rpc_id(1, _introduction(0, _hash_of(password)))
	var give_up := Time.get_ticks_msec() + 180000   # a big drawn map over a slow line
	while welcome.is_empty() and _refused.is_empty() and _is_connected() and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame
	if not _refused.is_empty() or welcome.is_empty():
		_end_join(_refused if not _refused.is_empty() else "The connection was lost while the world was being fetched.")
		return
	_busy = false
	changed.emit()
	join_ended.emit("")


func _end_join(problem: String) -> void:
	_busy = false
	welcome = {}
	_stop()
	join_ended.emit(problem)


## Stops trying to join.
func cancel_join() -> void:
	if world == null and role != Role.HOST and (_busy or role == Role.GUEST):
		_refused = "Cancelled."
		if not _busy:
			_stop()


func is_joining() -> bool:
	return _busy and world == null


## Leaves the session. A host with others in the world hands it over first, if anyone can take it.
func leave() -> void:
	if role == Role.HOST and connected:
		for who in others():
			if await _give_to(who, false):
				transport.tend_lobby(roster[who].address, {})
				break
	_stop()


## The session is over for this machine.
func _stop() -> void:
	role = Role.ALONE   # first: closing a connection reports that it is lost
	_hang_up()
	if _next_server:
		_next_server.close()
		_next_server = null
	transport.leave_lobby()
	member = 0
	host_member = 0
	roster = {}
	options = DEFAULT_OPTIONS.duplicate()
	_members.clear()
	_recent.clear()
	_greeted.clear()
	_parts.clear()
	_parcel = {}
	_expected_until = 0
	connected = true
	changed.emit()


func _hang_up() -> void:
	if _has_peer():
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = null


## Without a session Godot has a stand-in (OfflineMultiplayerPeer).
func _has_peer() -> bool:
	return multiplayer.multiplayer_peer != null and not multiplayer.multiplayer_peer is OfflineMultiplayerPeer


func _is_connected() -> bool:
	return _has_peer() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


## Tries to get through to another player's machine.
func _reach(address: int, seconds: float) -> bool:
	_hang_up()
	var peer: MultiplayerPeer = transport.open_client(address)
	if peer == null:
		return false
	multiplayer.multiplayer_peer = peer
	var give_up := Time.get_ticks_msec() + int(seconds * 1000.0)
	while peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING and Time.get_ticks_msec() < give_up \
			and _refused.is_empty():
		await get_tree().process_frame
	if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		return true
	_hang_up()
	return false


func _introduction(known_as: int, password: String) -> Dictionary:
	return {"version": version(), "name": _own_name(), "address": transport.own_address(), "member": known_as, "password": password}


# ------------------------------------------------------------------ joining, seen from the host

@rpc("any_peer", "call_remote", "reliable", 0)
func _hello(info: Dictionary) -> void:
	if role != Role.HOST or world == null:
		return
	var peer := multiplayer.get_remote_sender_id()
	if _members.has(peer):
		return
	if str(info.get("version", "")) != version():
		_turn_away(peer, "The host plays version %s of the game, you have %s." % [version(), str(info.get("version", "another one")).left(20)])
		return
	var claimed: Variant = info.get("address")
	var address: int = transport.address_of(multiplayer.multiplayer_peer, peer, claimed if claimed is int else 0)
	if address == 0 or _removed.has(address):
		_turn_away(peer, "The host removed you from this session.")
		return
	var known: Variant = info.get("member", 0)
	var who: int = known if known is int else 0
	var back: bool = who > 0 and who != member and roster.has(who) and roster[who].address == address and not _members.values().has(who)
	if who > 0 and not back:
		_turn_away(peer, "Your place in the game is gone. Join it again.")
		return
	if not back:
		if str(info.get("password", "")) != options.password:
			_turn_away(peer, "The password is wrong.")
			return
		if roster.size() >= options.most or _used >= MOST_MEMBERS:
			_turn_away(peer, "The game is full.")
			return
		_used += 1
		who = _used
	_members[peer] = who
	var title := clean_name(transport.name_of(address))
	if title.is_empty():
		title = clean_name(str(info.get("name", "")))
	roster[who] = {"name": title if not title.is_empty() else "Player %d" % who, "address": address, "playing": false}
	world.set_player_key(who, _key_of(address))
	var answer := {"member": who, "host": member, "options": options}
	if not back:
		answer.merge(world.describe())
	_welcome.rpc_id(peer, answer)
	_tell_roster()


func _turn_away(peer: int, reason: String) -> void:
	_refuse.rpc_id(peer, reason)
	await get_tree().create_timer(0.5).timeout
	if role == Role.HOST and _is_connected() and peer in multiplayer.get_peers():
		multiplayer.multiplayer_peer.disconnect_peer(peer)


## The host removes someone for the rest of the session.
func remove_player(who: int) -> void:
	var peer: Variant = _members.find_key(who)
	if role == Role.HOST and who != member and peer != null:
		_removed[roster[who].address] = true
		_turn_away(peer, "The host removed you from this session.")


## A guest's world is open: from this moment it hears of every change, after the state as it is now.
@rpc("any_peer", "call_remote", "reliable", 0)
func _enter() -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role != Role.HOST or not _members.has(peer) or world == null:
		return
	var who: int = _members[peer]
	_state.rpc_id(peer, world.state_for(who))
	if not roster[who].playing:
		roster[who].playing = true
		_tell_roster()
		_greet()


func _tell_roster() -> void:
	for peer: int in _members:
		_set_roster.rpc_id(peer, roster, _used)
	_tend()
	changed.emit()


func _on_peer_left(peer: int) -> void:
	if role != Role.HOST or not _members.has(peer):
		return
	var who: int = _members[peer]
	_members.erase(peer)
	_parts.erase(peer)
	if not connected:   # they are on their way to the new host
		return
	var was: Dictionary = roster.get(who, {})
	roster.erase(who)
	if world:
		world.player_left(who)
	_greeted.erase(who)
	_tell_roster()
	if was.get("playing", false):
		notice.emit("%s left" % was.name)


# ------------------------------------------------------------------ joining, seen from the guest

@rpc("authority", "call_remote", "reliable", 0)
func _refuse(reason: String) -> void:
	if role == Role.GUEST:
		_refused = reason.left(200)


@rpc("authority", "call_remote", "reliable", 0)
func _welcome(answer: Dictionary) -> void:
	if role != Role.GUEST or not answer.get("member") is int or not answer.get("host") is int or not answer.get("options") is Dictionary:
		return
	member = answer.member
	host_member = answer.host
	var how: Dictionary = answer.options
	options = {"friends": bool(how.get("friends", false)), "most": clampi(int(how.get("most", 2)), 2, MOST_PLAYERS), "password": str(how.get("password", ""))}
	if world:   # back with a new host: the world is here already
		_enter.rpc_id(1)
		return
	var recipe: Variant = answer.get("map")
	if not answer.get("config") is Dictionary or not recipe is Dictionary:
		_refused = "The host sent a world this game can't read."
		return
	_parcel = {"config": answer.config, "parts": [], "got": 0}
	# The same seed makes the same map everywhere, so it is made here rather than sent.
	if MapFile.can_be_made(recipe):
		join_progress.emit("Creating the world from its seed…", 0.0)
		var made: Array = [null]
		var task := WorkerThreadPool.add_task(func() -> void: made[0] = MapFile.make(recipe), true, "Make the host's map")
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		if made[0] != null:
			_take_map(made[0])
			return
	if role == Role.GUEST and _is_connected() and not _parcel.is_empty():
		join_progress.emit("Receiving the map…", 0.0)
		_ask_for_map.rpc_id(1)


func _take_map(map: UnpWorldMap) -> void:
	if role == Role.GUEST and world == null and not _parcel.is_empty():
		welcome = {"config": _parcel.config, "map": map}
		_parcel = {}


@rpc("any_peer", "call_remote", "reliable", 0)
func _ask_for_map() -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role != Role.HOST or world == null or not _members.has(peer) or _parts.has(peer):
		return
	_parts[peer] = {"bytes": world.map_bytes(), "next": 0}
	for i in PARTS_AHEAD:
		_send_part(peer)


func _send_part(peer: int) -> void:
	var parcel: Dictionary = _parts[peer]
	var count := ceili((parcel.bytes as PackedByteArray).size() / float(MAP_PART))
	if parcel.next < count:
		_map_part.rpc_id(peer, parcel.next, count, (parcel.bytes as PackedByteArray).slice(parcel.next * MAP_PART, (parcel.next + 1) * MAP_PART))
		parcel.next += 1


@rpc("any_peer", "call_remote", "reliable", 0)
func _got_part() -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == Role.HOST and _parts.has(peer):
		_send_part(peer)


@rpc("authority", "call_remote", "reliable", 0)
func _map_part(index: int, count: int, bytes: PackedByteArray) -> void:
	if role != Role.GUEST or _parcel.is_empty():
		return
	var parts: Array = _parcel.parts
	if index != parts.size() or count < 1 or count > 4000 or index >= count or bytes.size() > MAP_PART:
		_refused = "The map arrived damaged. Try again."
		return
	parts.append(bytes)
	_got_part.rpc_id(1)
	join_progress.emit("Receiving the map…", float(parts.size()) / count)
	if parts.size() < count:
		return
	var all := PackedByteArray()
	for part: PackedByteArray in parts:
		all.append_array(part)
	var map := MapFile.from_bytes(all)
	if map == null:
		_refused = "The host sent a map this game can't read."
	else:
		_take_map(map)


@rpc("authority", "call_remote", "reliable", 0)
func _set_roster(all: Dictionary, used: int) -> void:
	if role != Role.GUEST:
		return
	var before := roster
	roster = {}
	for who: Variant in all:
		var info: Variant = all[who]
		if who is int and info is Dictionary and info.get("name") is String and info.get("address") is int and info.get("playing") is bool:
			roster[who] = info
	_used = used
	for who: int in before:
		if not roster.has(who):
			if world:
				world.player_left(who)
			_greeted.erase(who)
			if before[who].playing:
				notice.emit("%s left" % before[who].name)
	_greet(before.is_empty())
	changed.emit()


func _greet(silently := false) -> void:
	for who in others():
		if not _greeted.has(who):
			_greeted[who] = true
			if not silently:
				notice.emit("%s joined" % roster[who].name)


## The guest's world scene is ready for what is in it.
func enter() -> void:
	if role == Role.GUEST and _is_connected():
		_enter.rpc_id(1)


@rpc("authority", "call_remote", "reliable", 0)
func _state(state: Dictionary) -> void:
	if role != Role.GUEST or world == null:
		return
	var mine: Array = _recent.map(func(entry: Array) -> Array: return [entry[1], entry[2]])
	_recent.clear()
	connected = true
	world.apply_state(state)
	for change: Array in mine:
		send(change[0], change[1])


# ------------------------------------------------------------------ messages of the world

## Tells everyone about a change. It arrives, in order; with a host that has just gone, later.
func send(kind: int, data: PackedByteArray) -> void:
	if role == Role.ALONE:
		return
	var now := Time.get_ticks_msec()
	_recent.append([now, kind, data])
	while connected and _recent[0][0] < now - RESEND * 1000.0:
		_recent.pop_front()
	if role == Role.HOST:
		_spread(kind, member, data, 0)
	elif connected and _is_connected():
		_up.rpc_id(1, kind, data)


## The same for what is out of date a moment later: it may get lost.
func send_fast(kind: int, data: PackedByteArray) -> void:
	if role == Role.HOST:
		_spread_fast(kind, member, data, 0)
	elif role == Role.GUEST and connected and _is_connected():
		_up_fast.rpc_id(1, kind, data)


## The host sends something to one player only.
func send_to(who: int, kind: int, data: PackedByteArray) -> void:
	var peer: Variant = _members.find_key(who)
	if role == Role.HOST and peer != null:
		_down.rpc_id(peer, kind, member, data)


func _spread(kind: int, from: int, data: PackedByteArray, except: int) -> void:
	for peer: int in _members:
		if peer != except and roster[_members[peer]].playing:
			_down.rpc_id(peer, kind, from, data)


func _spread_fast(kind: int, from: int, data: PackedByteArray, except: int) -> void:
	for peer: int in _members:
		if peer != except and roster[_members[peer]].playing and world.concerns(_members[peer], kind, from):
			_down_fast.rpc_id(peer, kind, from, data)


@rpc("any_peer", "call_remote", "reliable", 1)
func _up(kind: int, data: PackedByteArray) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == Role.HOST and world and _members.has(peer) and world.receive(kind, _members[peer], data):
		_spread(kind, _members[peer], data, peer)


@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func _up_fast(kind: int, data: PackedByteArray) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == Role.HOST and world and _members.has(peer) and world.receive(kind, _members[peer], data):
		_spread_fast(kind, _members[peer], data, peer)


@rpc("authority", "call_remote", "reliable", 1)
func _down(kind: int, from: int, data: PackedByteArray) -> void:
	if role == Role.GUEST and world:
		world.receive(kind, from, data)


@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _down_fast(kind: int, from: int, data: PackedByteArray) -> void:
	if role == Role.GUEST and world:
		world.receive(kind, from, data)


# ------------------------------------------------------------------ another host, as planned

## Makes another player the host and goes on as their guest. False if they can't: then nothing has
## changed.
func hand_over(to: int) -> bool:
	var done: bool = await _give_to(to, true)
	if not done and role == Role.HOST:
		notice.emit("%s can't take over right now." % member_name(to))
	return done


func _give_to(to: int, stay: bool) -> bool:
	var peer: Variant = _members.find_key(to)
	if role != Role.HOST or _busy or peer == null or not roster[to].playing:
		return false
	_busy = true
	_prepared = 0
	_prepare.rpc_id(peer)
	var give_up := Time.get_ticks_msec() + 4000
	while _prepared == 0 and Time.get_ticks_msec() < give_up and _members.has(peer):
		await get_tree().process_frame
	if _prepared != 1:
		_busy = false
		return false
	for other: int in _members:
		_moved.rpc_id(other, to)
	connected = false
	await get_tree().create_timer(0.4).timeout   # let it go out, and take in what is still coming
	if not stay:
		_busy = false
		return true
	transport.tend_lobby(roster[to].address, {})
	role = Role.GUEST
	_members.clear()
	await _follow(to)
	return true


@rpc("authority", "call_remote", "reliable", 0)
func _prepare() -> void:
	if role != Role.GUEST or world == null or _busy:
		return
	if _next_server == null:
		_next_server = transport.open_host()
	_answer_prepare.rpc_id(1, _next_server != null)
	var opened := _next_server
	await get_tree().create_timer(15.0).timeout
	if opened and _next_server == opened:   # it never came to it
		opened.close()
		_next_server = null


@rpc("any_peer", "call_remote", "reliable", 0)
func _answer_prepare(can: bool) -> void:
	if role == Role.HOST and _busy:
		_prepared = 1 if can else -1


@rpc("authority", "call_remote", "reliable", 0)
func _moved(to: int) -> void:
	if role != Role.GUEST or not roster.has(to):
		return
	if world == null or not world.is_ready:
		_put_out("The host changed while you were joining. Join again.")
		return
	if _busy:
		return
	_busy = true
	connected = false
	if to == member:
		_take_over()
	else:
		await _follow(to)


## Goes over to another player's machine.
func _follow(to: int) -> void:
	var there := await _find(to, FOLLOW_FOR)
	_busy = false
	if not there and role != Role.ALONE:
		_play_alone()


func _find(who: int, seconds: float) -> bool:
	var address: int = roster[who].address
	var give_up := Time.get_ticks_msec() + int(seconds * 1000.0)
	_refused = ""
	while Time.get_ticks_msec() < give_up and role == Role.GUEST:
		if await _reach(address, transport.attempt_time()):
			if await _come_back():
				notice.emit("%s is now the host" % member_name(who))
				changed.emit()
				return true
			_refused = ""
		await get_tree().create_timer(0.3).timeout
	return false


## Connected to a host who knows this player already: asks for the old place.
func _come_back() -> bool:
	_hello.rpc_id(1, _introduction(member, options.password))
	var answer_by := Time.get_ticks_msec() + 8000
	while not connected and _refused.is_empty() and _is_connected() and Time.get_ticks_msec() < answer_by:
		await get_tree().process_frame
	return connected


## This machine is the host now. The others are on their way here.
func _take_over() -> void:
	_hang_up()
	var server: MultiplayerPeer = _next_server if _next_server else transport.open_host()
	_next_server = null
	_busy = false
	if server == null:
		_play_alone()
		return
	multiplayer.multiplayer_peer = server
	role = Role.HOST
	host_member = member
	connected = true
	_members.clear()
	_recent.clear()
	_removed.clear()
	_expected_until = Time.get_ticks_msec() + int(WAIT_FOR_REJOIN * 1000.0)
	for who: int in roster:
		roster[who].playing = who == member
	_tend()
	notice.emit("You are now the host")
	became_host.emit()
	changed.emit()


func _process(delta: float) -> void:
	if role == Role.ALONE:
		return
	_tend_in -= delta
	if _tend_in <= 0.0:
		_tend()
	if not _refused.is_empty() and role == Role.GUEST and world and not _busy:
		_put_out(_refused)
		return
	if _expected_until > 0 and Time.get_ticks_msec() > _expected_until:
		_expected_until = 0
		if role != Role.HOST:
			return
		for who: int in roster.keys():
			if who != member and not _members.values().has(who):
				roster.erase(who)
				if world:
					world.player_left(who)
		_tell_roster()


## Keeps what friends see of the session up to date.
func _tend() -> void:
	_tend_in = TEND_EVERY
	if role == Role.HOST and world:
		transport.tend_lobby(transport.own_address(), {"world": world.title(), "version": version(), "players": roster.size(),
			"most": options.most, "locked": 0 if options.password.is_empty() else 1})
	elif role == Role.GUEST and connected and roster.has(host_member):
		transport.tend_lobby(roster[host_member].address, {})


# ------------------------------------------------------------------ another host, unplanned

## A guest's connection to the host broke. Everybody else notices too, within a few seconds.
func _on_lost() -> void:
	if role != Role.GUEST or _busy:
		return
	if not _refused.is_empty():
		_put_out(_refused)
		return
	if world == null or not world.is_ready:
		_put_out("The connection to the host was lost.")
		return
	_busy = true
	connected = false
	notice.emit("The host is gone. Looking for a new one…")
	changed.emit()
	var gone := host_member
	# Perhaps only this connection broke.
	if await _reach(roster[gone].address, transport.attempt_time()) and await _come_back():
		_busy = false
		changed.emit()
		return
	_refused = ""
	if role != Role.GUEST:   # left meanwhile
		_busy = false
		return
	var order := roster.keys().filter(func(who: int) -> bool: return who != gone and roster[who].playing)
	order.sort()
	roster.erase(gone)
	if world:
		world.player_left(gone)
	for who: int in order:
		if who == member:
			_take_over()
			return
		if await _find(who, FOLLOW_FOR):
			_busy = false
			return
		if role != Role.GUEST:
			_busy = false
			return
		roster.erase(who)
		world.player_left(who)
	_busy = false
	_play_alone()


func _play_alone() -> void:
	_stop()
	if world:
		world.session_ended()
		notice.emit("Nobody could be reached. You are playing on in your own copy of this world.")


func _put_out(reason: String) -> void:
	_refused = ""
	_stop()
	put_out.emit(reason)
