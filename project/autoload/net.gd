extends Node
## Playing together: who is in the session, how they are connected, and who hosts. What is actually
## shared about the world is SharedWorld's business; this only carries its messages.
##
## One player hosts; everyone else is connected to the host and to nobody else (ENet over UDP; the
## host needs a reachable address: the same network, or a forwarded port). Every player has the
## whole world, so hosting can move to someone else while playing:
##   hand_over()   the host chooses. The new host opens its port first; only then does anyone move.
##   _on_lost()    the host is gone. Everybody knows the same order: the first in it who is still
##                 there becomes the host, the others connect to them.
## Nobody loads anything again. If nobody can be reached, everyone plays on alone.
##
## A player is known by a number (1..MOST_MEMBERS) that stays theirs as long as the session lasts,
## whoever hosts. Nothing received is trusted to have the right shape, and objects are never decoded.

## The session started, ended, or someone came or went.
signal changed
## Something to tell the player.
signal notice(text: String)
## This machine hosts from now on, after being a guest.
signal became_host
## join() came to an end: "" if the world can be opened, otherwise what went wrong.
signal join_ended(problem: String)
## The session ended before the world was open: there is nothing to play on with.
signal lost_before_start(reason: String)

enum Role { ALONE, HOST, GUEST }

const DEFAULT_PORT := 24870
const MOST_PLAYERS := 8
const MOST_MEMBERS := 250        # numbers given out in one session
const ATTEMPT := 2.5             # seconds to reach one address
const FOLLOW_FOR := 14.0         # seconds spent trying to reach a new host
const JOIN_FOR := 6.0
const RESEND := 3.0              # seconds of own changes that are sent again to a new host
const WAIT_FOR_REJOIN := 25.0    # seconds a new host keeps the places of the others

var role := Role.ALONE
var member := 0                  # this player's number, 0 while alone
## Everyone: member -> {name, port, addresses (Array), playing (bool: in the world, not loading)}.
var roster := {}
## The member who hosts.
var host_member := 0
## For the world scene when it opens a shared world: {config, map (UnpWorldMap)}.
var welcome := {}
## The running world (SharedWorld), or null.
var world: Node = null
## False while a guest is between two hosts.
var connected := true

var _members := {}               # host: peer id -> member
var _used := 1                   # highest member number given out
var _host_address := ""          # guest: where the host was reached
var _host_port := DEFAULT_PORT
var _recent: Array = []          # [ticks, kind, data] of the last changes sent
var _next_server: ENetMultiplayerPeer   # opened for a handover that is being prepared
var _prepared := 0               # host: answer to a handover, 1 yes, -1 no
var _expected_until := 0         # new host: ticks until the others must be back
var _greeted := {}               # members whose arrival was announced (a new host makes everybody arrive again)
var _busy := false               # an attempt to connect, or a change of host, is running
var _refused := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # a menu must not cut the connection
	multiplayer.server_relay = false           # guests only ever talk to the host
	multiplayer.peer_disconnected.connect(_on_peer_left)
	multiplayer.server_disconnected.connect(_on_lost)


func is_online() -> bool:
	return role != Role.ALONE


## True where the world is decided: the host, or anyone playing alone.
func is_authority() -> bool:
	return role != Role.GUEST


func player_name() -> String:
	var chosen := clean_name(str(Settings.get_value("multiplayer", "name")))
	return chosen if not chosen.is_empty() else "Player"


static func clean_name(text: String) -> String:
	var out := ""
	for c in text.strip_edges().left(24):
		if c.unicode_at(0) >= 32 and c.unicode_at(0) != 127:
			out += c
	return out.strip_edges()


## Who this player is to a world they come back to: a random number made on this machine, sent only
## as a hash.
func player_key() -> String:
	var id := str(Settings.get_value("multiplayer", "id"))
	if id.length() < 32:
		id = Crypto.new().generate_random_bytes(16).hex_encode()
		Settings.set_value("multiplayer", "id", id)
	return ("unproven " + id).sha256_text().left(32)


func member_name(who: int) -> String:
	return str((roster.get(who, {}) as Dictionary).get("name", "Somebody"))


## The other players who are in the world.
func others() -> Array[int]:
	var out: Array[int] = []
	for who: int in roster:
		if who != member and roster[who].playing:
			out.append(who)
	out.sort()
	return out


## Addresses of this machine in its own network, for others to type in.
static func local_addresses() -> Array[String]:
	var out: Array[String] = []
	for address in IP.get_local_addresses():
		var parts := address.split(".")
		if parts.size() != 4:
			continue
		if parts[0] == "10" or (parts[0] == "192" and parts[1] == "168") \
				or (parts[0] == "172" and int(parts[1]) >= 16 and int(parts[1]) <= 31):
			out.append(address)
	return out


# ------------------------------------------------------------------ starting and ending

## Opens the running world to others. Returns "" or what went wrong.
func host(port := 0) -> String:
	if role != Role.ALONE:
		return "Already playing together."
	port = port if port > 0 else int(Settings.get_value("multiplayer", "port"))
	var peer := _open_server(port)
	if peer == null:
		return "Port %d could not be opened. Another program may be using it." % port
	multiplayer.multiplayer_peer = peer
	role = Role.HOST
	member = 1
	host_member = 1
	_used = 1
	_members.clear()
	roster = {1: {"name": player_name(), "port": port, "addresses": [], "playing": true}}
	connected = true
	changed.emit()
	return ""


func _open_server(port: int) -> ENetMultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	if port < 1024 or port > 65535 or peer.create_server(port, MOST_PLAYERS - 1) != OK:
		return null
	peer.host.compress(ENetConnection.COMPRESS_RANGE_CODER)
	return peer


## Connects to a host and fetches its world. Ends with join_ended; then open the world scene.
func join(address: String, port: int) -> void:
	if _busy or role != Role.ALONE:
		return
	_busy = true
	_refused = ""
	welcome = {}
	if not await _reach(address, port, JOIN_FOR):
		_busy = false
		_stop()
		join_ended.emit("No game answered at %s, port %d." % [address, port])
		return
	role = Role.GUEST
	_hello.rpc_id(1, _introduction(0))
	var give_up := Time.get_ticks_msec() + 60000
	while welcome.is_empty() and _refused.is_empty() and _is_connected() and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame
	_busy = false
	if welcome.is_empty():
		var why := _refused if not _refused.is_empty() else "The connection was lost while the world was being sent."
		_stop()
		join_ended.emit(why)
		return
	changed.emit()
	join_ended.emit("")


## Stops trying to join.
func cancel_join() -> void:
	if world == null and role != Role.HOST and (_busy or role == Role.GUEST):
		_refused = "Cancelled."
		_stop()


## Leaves the session. A host with others in the world hands it over first, if anyone can take it.
func leave() -> void:
	if role == Role.HOST and connected:
		for who in others():
			if await _give_to(who, false):
				break
	_stop()


## The session is over for this machine.
func _stop() -> void:
	role = Role.ALONE   # first: closing a connection reports that it is lost
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = null
	if _next_server:
		_next_server.close()
		_next_server = null
	member = 0
	host_member = 0
	roster = {}
	_members.clear()
	_recent.clear()
	_greeted.clear()
	connected = true
	changed.emit()


func _is_connected() -> bool:
	var peer := multiplayer.multiplayer_peer
	return peer is ENetMultiplayerPeer and peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


## Tries to get through to an address.
func _reach(address: String, port: int, seconds: float) -> bool:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	var peer := ENetMultiplayerPeer.new()
	if address.is_empty() or port < 1 or port > 65535 or peer.create_client(address, port) != OK:
		multiplayer.multiplayer_peer = null
		return false
	peer.host.compress(ENetConnection.COMPRESS_RANGE_CODER)
	multiplayer.multiplayer_peer = peer
	var give_up := Time.get_ticks_msec() + int(seconds * 1000.0)
	while peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame
	if peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		peer.close()
		multiplayer.multiplayer_peer = null
		return false
	peer.get_peer(1).set_timeout(32, 5000, 10000)
	_host_address = address
	_host_port = port
	return true


func _introduction(known_as: int) -> Dictionary:
	return {"version": str(ProjectSettings.get_setting("application/config/version")), "name": player_name(), "key": player_key(),
		"port": int(Settings.get_value("multiplayer", "port")), "addresses": local_addresses(), "member": known_as}


# ------------------------------------------------------------------ joining, seen from the host

@rpc("any_peer", "call_remote", "reliable", 0)
func _hello(info: Dictionary) -> void:
	if role != Role.HOST:
		return
	var peer := multiplayer.get_remote_sender_id()
	if _members.has(peer):
		return
	var version := str(ProjectSettings.get_setting("application/config/version"))
	if str(info.get("version", "")) != version:
		_turn_away(peer, "The host plays version %s of the game." % version)
		return
	var known: Variant = info.get("member", 0)
	var who: int = known if known is int else 0
	var back: bool = who > 0 and roster.has(who) and who != member and not _members.values().has(who)
	if who > 0 and not back:
		_turn_away(peer, "Your place in the game is gone. Join it again.")
		return
	if not back:
		if roster.size() >= MOST_PLAYERS or _used >= MOST_MEMBERS:
			_turn_away(peer, "The game is full.")
			return
		_used += 1
		who = _used
	var connection := (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(peer)
	connection.set_timeout(32, 30000, 60000)   # loading the world keeps a machine busy
	var addresses: Array = [connection.get_remote_address()]
	var own: Variant = info.get("addresses")
	if own is Array:
		for address: Variant in own.slice(0, 4):
			if address is String and (address as String).is_valid_ip_address() and not addresses.has(address):
				addresses.append(address)
	var port: Variant = info.get("port")
	_members[peer] = who
	roster[who] = {"name": clean_name(str(info.get("name", ""))), "playing": false, "addresses": addresses,
		"port": clampi(port if port is int else DEFAULT_PORT, 1024, 65535)}
	if roster[who].name.is_empty():
		roster[who].name = "Player %d" % who
	if world:
		world.set_player_key(who, str(info.get("key", "")).left(64))
	var answer := {"member": who, "host": member}
	if not back:
		answer.merge(world.describe())
	_welcome.rpc_id(peer, answer)
	_tell_roster()


func _turn_away(peer: int, reason: String) -> void:
	_refuse.rpc_id(peer, reason)
	await get_tree().create_timer(0.5).timeout
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer and peer in multiplayer.get_peers():
		multiplayer.multiplayer_peer.disconnect_peer(peer)


## A guest's world is open: from this moment it hears of every change, after the state as it is now.
@rpc("any_peer", "call_remote", "reliable", 0)
func _enter() -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role != Role.HOST or not _members.has(peer) or world == null:
		return
	var who: int = _members[peer]
	(multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(peer).set_timeout(32, 5000, 10000)
	_state.rpc_id(peer, world.state_for(who))
	if not roster[who].playing:
		roster[who].playing = true
		_tell_roster()
		_greet()


func _tell_roster() -> void:
	for peer: int in _members:
		_set_roster.rpc_id(peer, roster, _used)
	changed.emit()


func _on_peer_left(peer: int) -> void:
	if role != Role.HOST or not _members.has(peer):
		return
	var who: int = _members[peer]
	_members.erase(peer)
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
	_refused = reason.left(200)


@rpc("authority", "call_remote", "reliable", 0)
func _welcome(answer: Dictionary) -> void:
	if role != Role.GUEST or not answer.get("member") is int or not answer.get("host") is int:
		return
	member = answer.member
	host_member = answer.host
	if world:   # back with a new host: the world is here already
		_enter.rpc_id(1)
		return
	if not answer.get("config") is Dictionary or not answer.get("map") is PackedByteArray:
		_refused = "The host sent a world this game can't read."
		return
	var map := MapFile.from_bytes(answer.map)
	if map == null:
		_refused = "The host sent a map this game can't read."
		return
	welcome = {"config": answer.config, "map": map}


@rpc("authority", "call_remote", "reliable", 0)
func _set_roster(all: Dictionary, used: int) -> void:
	if role != Role.GUEST:
		return
	var before := roster
	roster = {}
	for who: Variant in all:
		var info: Variant = all[who]
		if who is int and info is Dictionary and info.get("name") is String and info.get("port") is int \
				and info.get("addresses") is Array and info.get("playing") is bool:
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
	if role == Role.GUEST:
		_enter.rpc_id(1)


@rpc("authority", "call_remote", "reliable", 0)
func _state(state: Dictionary) -> void:
	if role != Role.GUEST or world == null:
		return
	var mine: Array = _recent.map(func(entry: Array) -> Array: return [entry[1], entry[2]])
	_recent.clear()
	connected = true
	world.apply_state(state, mine)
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

## Makes another player the host and goes on as their guest. False if they can't (their port is
## taken, or they don't answer): then nothing has changed.
func hand_over(to: int) -> bool:
	var done: bool = await _give_to(to, true)
	if not done and role == Role.HOST:
		notice.emit("%s can't host: their port could not be opened." % member_name(to))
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
	role = Role.GUEST
	_members.clear()
	await _follow(to)
	return true


@rpc("authority", "call_remote", "reliable", 0)
func _prepare() -> void:
	if role != Role.GUEST or world == null or _busy:
		return
	if _next_server == null:
		_next_server = _open_server(roster[member].port)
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
	if role != Role.GUEST or _busy or not roster.has(to):
		return
	if world == null or not world.is_ready:
		_give_up("The host changed while you were joining. Join again.")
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
	if not there:
		_play_alone()


func _find(who: int, seconds: float) -> bool:
	var info: Dictionary = roster[who]
	var same_machine := _host_address in ["127.0.0.1", "::1", "localhost"]
	var give_up := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < give_up and not (info.addresses as Array).is_empty():
		for address: Variant in info.addresses:
			if address in ["127.0.0.1", "::1"] and not same_machine and host_member != member:
				continue   # that was the old host's own machine, not this one
			if not await _reach(str(address), info.port, ATTEMPT):
				continue
			_refused = ""
			_hello.rpc_id(1, _introduction(member))
			var answer_by := Time.get_ticks_msec() + 8000
			while not connected and _refused.is_empty() and _is_connected() and Time.get_ticks_msec() < answer_by:
				await get_tree().process_frame
			if connected:
				notice.emit("%s is now the host" % member_name(who))
				changed.emit()
				return true
		await get_tree().create_timer(0.3).timeout
	return false


## This machine is the host now. The others are on their way here.
func _take_over() -> void:
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	var server := _next_server if _next_server else _open_server(roster[member].port)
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
	_expected_until = Time.get_ticks_msec() + int(WAIT_FOR_REJOIN * 1000.0)
	for who: int in roster:
		roster[who].playing = who == member
	notice.emit("You are now the host")
	became_host.emit()
	changed.emit()


func _process(_delta: float) -> void:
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


# ------------------------------------------------------------------ another host, unplanned

## A guest's connection to the host broke. Everybody else notices too, within a few seconds.
func _on_lost() -> void:
	if role != Role.GUEST or _busy:
		return
	if world == null or not world.is_ready:
		_give_up("The connection to the host was lost.")
		return
	_busy = true
	connected = false
	notice.emit("The host is gone. Looking for a new one…")
	changed.emit()
	var gone := host_member
	var old_address := _host_address
	var old_port := _host_port
	# Perhaps only this connection broke.
	if await _reach(old_address, old_port, ATTEMPT):
		_hello.rpc_id(1, _introduction(member))
		var answer_by := Time.get_ticks_msec() + 5000
		while not connected and _refused.is_empty() and _is_connected() and Time.get_ticks_msec() < answer_by:
			await get_tree().process_frame
		if connected:
			_busy = false
			changed.emit()
			return
		_refused = ""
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
		roster.erase(who)
		world.player_left(who)
	_busy = false
	_play_alone()


func _play_alone() -> void:
	_stop()
	if world:
		world.session_ended()
		notice.emit("Nobody could be reached. You are playing on in your own copy of this world.")


func _give_up(reason: String) -> void:
	_stop()
	lost_before_start.emit(reason)
