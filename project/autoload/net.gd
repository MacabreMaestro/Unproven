extends Node
## Playing together: who is in the session, how they are connected, and who hosts. What is actually
## shared about the world is SharedWorld's business; this only carries its messages.
##
## One player hosts; everyone else is connected to the host and to nobody else, over Steam
## (SteamService, SteamPeer). Every player has the whole world, so hosting can move to someone else
## while playing:
##   _give_to()    as planned: an admin chose, the host leaves, or another computer runs it better.
##                 The new host is ready for the others before anyone moves.
##   _on_lost()    the host is gone. Everybody knows the same order: the first in it who is still
##                 there becomes the host, the others connect to them.
## Nobody loads anything again. There is only one such world (WorldShare, "the ball"): whoever can't
## be sure to be where it goes on leaves it, and keeps a copy that waits.
##
## A player is known by a number (1..MOST_MEMBERS) that stays theirs as long as the session lasts,
## whoever hosts. Their address is their Steam account. Nothing received is trusted to have the
## right shape, and objects are never decoded.

## The session started, ended, or someone came or went.
signal changed
## Something to tell the player.
signal notice(text: String)
## What join() is doing: text and how much of it is done (0..1).
signal join_progress(text: String, part: float)
## join() came to an end: "" if the world can be opened, otherwise what went wrong.
signal join_ended(problem: String)
## There are new measurements in `stats`.
signal measured
## There is no world to go on with here: it was closed, goes on without this player, or wasn't open yet.
signal put_out(reason: String)

enum Role { ALONE, HOST, GUEST }

const MOST_PLAYERS := 32
const MOST_MEMBERS := 250        # numbers given out in one session
var follow_for := 24.0         # seconds spent trying to reach a new host
const JOIN_FOR := 20.0
const RESEND := 3.0              # seconds of own changes that are sent again to a new host
var wait_for_rejoin := 35.0    # seconds a new host keeps the places of the others
const REMOVED := "The host removed you from this session."
const STUBBORN := 40.0           # seconds the only guest looks for a host who seems to be there
const MEASURE_EVERY := 2.0
const FLUSH_EVERY := 1.0 / 30.0  # quick messages go out together, only the newest of each kind
const PACKET := 1100             # bytes that travel in one piece
const BETTER := 2.0              # how much higher another computer's host_score() must be ...
const BETTER_FOR := 60.0         # ... and for how many seconds, to get the world by itself
const HOSTING_WORTH := 40.0      # of host_score(): what being the host already is worth (of 100)
const STALE_AFTER := 3.0 * MEASURE_EVERY   # seconds: older measurements don't count
const LIVE_SMOOTHING := 0.25     # share of each new measurement in the running one
const SETTLED := 300.0           # seconds a world stays at least where it has gone
const TEND_EVERY := 1.0
const MAP_PART := 48000          # bytes; a map drawn by hand is sent in parts ...
const PARTS_AHEAD := 8           # ... this many before the first has arrived, so play isn't held up
const WRONG_PASSWORD := "The password is wrong."
const DEFAULT_OPTIONS := {"friends": true, "public": false, "dedicated": false, "most": MOST_PLAYERS, "password": ""}

var role := Role.ALONE
## How everybody is doing: member -> {ping (ms to the host), fps, work (ms the processor needs for a frame)}.
var stats := {}
## Turns of the world that could be recovered (tokens), as somebody here has them.
var recoverable: Array = []
var member := 0                  # this player's number, 0 while alone
## Everyone: member -> {name, address, playing (bool: in the world, not loading), server (bool: a
## DedicatedServer, not a person), local (bool: plays beside the server on the same computer, under
## the same account, so the world can't go there)}.
var roster := {}
## The member who hosts.
var host_member := 0
## How the session was opened: {friends (bool: they can join without an invitation), public (bool: so
## can everyone), dedicated (bool: by a DedicatedServer), most, password
## (a hash, "" = none)}. Everybody has it, as anyone may become the host.
var options := DEFAULT_OPTIONS.duplicate()   # its name and admins belong to the world: WorldShare
## For the world scene when it opens a shared world: {config, share, map (UnpWorldMap), nation (0: this
## player has none there yet), known (they have been there)}.
var welcome := {}
## The running world (SharedWorld), or null.
var world: Node = null
## False while a guest is between two hosts.
var connected := true
## This player has joined the server that runs on this same computer, which keeps the world.
var beside_server := false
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
var _parcel := {}                # guest: {config, share, parts, got}: the map being received
var _outbox := {}                # host: peer id -> {kind * 1000 + member -> data}
var _flush_in := 0.0
var _measure_in := 0.0
var _hosting_since := 0          # ticks
var _fitter := [0, 0]            # host: member who runs it better, ticks since when
var _declined := {}              # host: member -> ticks when they could not take the world
var _holds := {}                 # host: member -> tokens of the turns they keep
var _fetched := {}               # host: token -> state, sent by someone who keeps it
var _told_friends := ""
var _unconfirmed: Array = []      # new host after a mishap: addresses of the others, until one has come along
var _closed := false             # guest: the close() it asked for has been done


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


## Who a player is to a world: the admins and the places of those who come back go by it.
static func key_of(address: int) -> String:
	return ("unproven %d" % address).sha256_text().left(32)


func member_name(who: int) -> String:
	return str((roster.get(who, {}) as Dictionary).get("name", "Somebody"))


## A player's colour, the same on every machine.
static func color_of(who: int) -> Color:
	return Color.from_hsv(fposmod(who * 0.381966, 1.0), 0.55, 0.85)


func is_server(who: int) -> bool:
	return roster.has(who) and roster[who].get("server", false)


func is_local(who: int) -> bool:
	return roster.has(who) and roster[who].get("local", false)


## Everyone who is a person, also those still loading.
func players() -> Array[int]:
	var out: Array[int] = []
	for who: int in roster:
		if not is_server(who):
			out.append(who)
	out.sort()
	return out


## Whether the world may go to another computer. A dedicated server keeps it unless told otherwise.
func can_move() -> bool:
	return world != null and (not options.dedicated or bool(world.share.get("moves", false)))


## The other players who are in the world.
func others() -> Array[int]:
	var out: Array[int] = []
	for who: int in roster:
		if who != member and roster[who].playing and not is_server(who):
			out.append(who)
	out.sort()
	return out


func own_key() -> String:
	return key_of(transport.own_address())


func is_admin(who: int) -> bool:
	return world != null and roster.has(who) and (world.share.get("admins", []) as Array).has(key_of(roster[who].address))


## Whether this player may remove others, move the world, go back to an earlier turn and close it.
func can_manage() -> bool:
	return role != Role.ALONE and connected and is_admin(member)


# ------------------------------------------------------------------ starting and ending

## Opens the running world to others; `how` as DEFAULT_OPTIONS, with the password in plain text, and
## the server's name, persistent and moves (see WorldShare).
## Returns "" or what went wrong. Await it.
func host(how := {}) -> String:
	if role != Role.ALONE or _busy:
		return "You are already playing together."
	_busy = true
	var chosen := DEFAULT_OPTIONS.duplicate()
	chosen.merge(how, true)
	options = {"friends": bool(chosen.friends), "public": bool(chosen.public), "dedicated": bool(chosen.dedicated),
		"most": clampi(int(chosen.most), 2, MOST_PLAYERS), "password": _hash_of(str(chosen.password))}
	var problem: String = await transport.create_lobby({"friends": options.friends, "public": options.public, "most": options.most + int(options.dedicated)})
	_busy = false
	if not problem.is_empty():
		return problem
	var peer: MultiplayerPeer = transport.open_host()
	if peer == null or world == null or not world.open_share(how):
		if peer:
			peer.close()
		transport.leave_lobby()
		return "The server could not be opened."
	multiplayer.multiplayer_peer = peer
	role = Role.HOST
	member = 1
	host_member = 1
	_used = 1
	_members.clear()
	_removed.clear()
	roster = {1: {"name": own_name() if not options.dedicated else world.share.name, "address": transport.own_address(), "playing": true, "server": options.dedicated, "local": false}}
	connected = true
	_settle()
	_tend()
	changed.emit()
	return ""


## The world has come to this machine: forget what was going on at the last one.
func _settle() -> void:
	_hosting_since = Time.get_ticks_msec()
	_fitter = [0, 0]
	_declined.clear()
	_outbox.clear()
	stats = {}
	_holds = {member: world.kept_turns()}
	_fetched.clear()
	_measure_in = 0.0
	_gather_recoverable()


func own_name() -> String:
	var own := clean_name(transport.own_name())
	return own if not own.is_empty() else "Player"


## Goes into a lobby, connects to its host and fetches their world. Ends with join_ended; then
## open the world scene. `beside`: not a lobby but the server on this computer (DedicatedServer).
func join(lobby: int, password := "", beside := false) -> void:
	if _busy or role != Role.ALONE:
		return
	_busy = true
	beside_server = beside
	_refused = ""
	welcome = {}
	_parcel = {}
	join_progress.emit("Asking Steam…", 0.0)
	var found: Dictionary = await transport.join_lobby(lobby) if not beside else {"host": transport.own_address()}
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


## Leaves the session. A persistent world goes on with whoever runs it best; another one is closed
## when the player who opened it leaves.
func leave() -> void:
	if role != Role.ALONE and connected and world:
		var mine: bool = world.share.get("owner") == own_key() and not beside_server
		if mine and not world.share.persistent:
			await close()
		elif role == Role.HOST:
			for who in _by_fitness():
				if can_move() and await _give_to(who, false):
					transport.tend_lobby(roster[who].address, {})
					break
			if role == Role.HOST and world and world.share.ball and not others().is_empty() and can_move():
				world.set_unsure(true)   # they may go on all the same
		elif _is_connected():
			_bye.rpc_id(1)
			await get_tree().create_timer(0.2).timeout
	if role == Role.GUEST and world:
		world.keep_copy()
	_stop()


## Ends the session for everybody. The world stays with this player, who plays on alone.
func close() -> void:
	if not can_manage():
		return
	if role == Role.HOST:
		await _close_for(member)
		_stop()
		return
	_closed = false
	_ask.rpc_id(1, "close", "")
	var give_up := Time.get_ticks_msec() + 5000
	while not _closed and role == Role.GUEST and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame


## Host: sends everybody home; `to` gets the world.
func _close_for(to: int) -> void:
	var by := member_name(to)
	if to != member:
		world.drop_ball()   # before anyone else can have it
	for peer: int in _members:
		_session_closed.rpc_id(peer, to, "%s closed the server." % by)
	connected = false
	await get_tree().create_timer(0.4).timeout


@rpc("authority", "call_remote", "reliable", 0)
func _session_closed(to: int, reason: String) -> void:
	if role != Role.GUEST:
		return
	if world and to == member:
		world.take_ball()
		_closed = true
		_stop()
	else:
		_put_out(reason.left(200))


## A guest goes on purpose, so nobody has to wonder whether the line broke.
@rpc("any_peer", "call_remote", "reliable", 0)
func _bye() -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == Role.HOST and _members.has(peer):
		roster[_members[peer]]["said_bye"] = true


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
	_outbox.clear()
	_holds.clear()
	_fetched.clear()
	_unconfirmed = []
	_told_friends = ""
	stats = {}
	recoverable = []
	_expected_until = 0
	connected = true
	beside_server = false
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
	return {"version": version(), "name": own_name(), "address": transport.own_address(), "member": known_as, "password": password}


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
		_turn_away(peer, REMOVED)
		return
	var known: Variant = info.get("member", 0)
	var who: int = known if known is int else 0
	var back: bool = who > 0 and who != member and roster.has(who) and roster[who].address == address and not _members.values().has(who)
	if who > 0 and not back:
		_turn_away(peer, "Your place in the game is gone. Join it again.")
		return
	if not back:
		if str(info.get("password", "")) != options.password:
			_turn_away(peer, WRONG_PASSWORD)
			return
		if players().size() >= options.most or _used >= MOST_MEMBERS:
			_turn_away(peer, "The game is full.")
			return
		_used += 1
		who = _used
	_members[peer] = who
	var title := clean_name(transport.name_of(address))
	if title.is_empty():
		title = clean_name(str(info.get("name", "")))
	roster[who] = {"name": title if not title.is_empty() else "Player %d" % who, "address": address, "playing": false,
		"server": back and is_server(who), "local": address == transport.own_address()}
	_unconfirmed = []
	var answer := {"member": who, "host": member, "options": options, "share": WorldShare.for_others(world.share)}
	if not back:
		answer.merge(world.describe())
		answer.merge(world.describe_player(key_of(address)))
	_welcome.rpc_id(peer, answer)
	_tell_roster()


func _turn_away(peer: int, reason: String) -> void:
	_refuse.rpc_id(peer, reason)
	await get_tree().create_timer(0.5).timeout
	if role == Role.HOST and _is_connected() and peer in multiplayer.get_peers():
		multiplayer.multiplayer_peer.disconnect_peer(peer)


# ------------------------------------------------------------------ what admins can do

## An admin removes someone for the rest of the session.
func remove_player(who: int) -> void:
	_manage("remove", str(who))


## Makes another player the host; this one stays. Nothing changes if they can't.
func hand_over(to: int) -> void:
	_manage("host", str(to))


## Everybody goes on from the state an earlier turn ended in (its token).
func recover(token: String) -> void:
	_manage("recover", token)


## Admins: a setting of the server that everyone follows (WorldShare: "global_chat", "overhead").
func set_server_option(key: String, on: bool) -> void:
	_manage("option", "%s=%d" % [key, 1 if on else 0])


func _manage(what: String, about: String) -> void:
	if can_manage():
		if role == Role.HOST:
			_do(what, about, member)
		else:
			_ask.rpc_id(1, what, about)


@rpc("any_peer", "call_remote", "reliable", 0)
func _ask(what: String, about: String) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role == Role.HOST and world and connected and _members.has(peer) and is_admin(_members[peer]):
		_do(what, about.left(32), _members[peer])


func _do(what: String, about: String, by: int) -> void:
	match what:
		"remove":
			var who := int(about)
			var peer: Variant = _members.find_key(who)
			if who == by or not roster.has(who) or is_server(who) or (who == member and is_local(by)):
				return
			if who == member:   # the host itself: the world has to go first
				if await _give_to(by, false):
					_put_out("%s removed you from this session." % member_name(by))
			elif peer != null:
				_removed[roster[who].address] = true
				_turn_away(peer, REMOVED)
		"host":
			if not await _give_to(int(about), true) and role == Role.HOST:
				notice.emit("%s can't take over right now." % member_name(int(about)))
		"close":
			if by != member:
				await _close_for(member if is_local(by) else by)   # beside a server: the world stays with that
				_put_out("%s closed the server." % member_name(by))
		"recover":
			await _recover(about, by)
		"option":
			var parts := about.split("=")
			if parts.size() == 2 and parts[0] in ["global_chat", "overhead"] and world and not world.share.is_empty():
				world.share[parts[0]] = parts[1] == "1"
				world.keep_copy()
				tell_share()


## Host: the state of an earlier turn, from here or from whoever keeps it, for everybody.
func _recover(token: String, by: int) -> void:
	var state: Dictionary = world.load_turn(token)
	if state.is_empty():
		for who: int in _holds:
			var peer: Variant = _members.find_key(who)
			if peer == null or not (_holds[who] as Array).has(token):
				continue
			_send_turn.rpc_id(peer, token)
			var give_up := Time.get_ticks_msec() + 6000
			while not _fetched.has(token) and _members.has(peer) and Time.get_ticks_msec() < give_up:
				await get_tree().process_frame
			if role != Role.HOST or world == null:
				return
			state = _fetched.get(token, {})
			_fetched.erase(token)
			if not state.is_empty():
				break
	if state.is_empty() or not connected:
		notice.emit("Nobody here has that state of the world.")
		return
	world.begin_turn_from(state)
	for peer: int in _members:
		if roster[_members[peer]].playing:
			_recovered.rpc_id(peer, state)
	_holds[member] = world.kept_turns()
	_gather_recoverable()
	tell_share()
	notice.emit("%s took the world back to an earlier state" % member_name(by))


@rpc("authority", "call_remote", "reliable", 0)
func _recovered(state: Dictionary) -> void:
	if role == Role.GUEST and world and world.is_ready:
		world.end_turn()
		world.go_back_to(state)
		notice.emit("The world was taken back to an earlier state")


@rpc("authority", "call_remote", "reliable", 0)
func _send_turn(token: String) -> void:
	if role == Role.GUEST and world:
		var state: Dictionary = world.load_turn(token.left(8))
		if not state.is_empty() and var_to_bytes(state).size() < 400000:
			_turn_sent.rpc_id(1, token, state)


@rpc("any_peer", "call_remote", "reliable", 0)
func _turn_sent(token: String, state: Dictionary) -> void:
	var who: int = _members.get(multiplayer.get_remote_sender_id(), 0)
	if role == Role.HOST and who != 0 and (_holds.get(who, []) as Array).has(token):
		_fetched[token] = state


## Host: what is known about the world as something shared, for everyone.
func tell_share() -> void:
	if role == Role.HOST and world:
		for peer: int in _members:
			_share_told.rpc_id(peer, WorldShare.for_others(world.share), recoverable)
		changed.emit()


@rpc("authority", "call_remote", "reliable", 0)
func _share_told(share: Dictionary, tokens: Array) -> void:
	if role == Role.GUEST and world:
		recoverable = tokens.slice(0, 64).map(func(token: Variant) -> String: return str(token).left(8))
		world.take_share(share)
		changed.emit()


func _gather_recoverable() -> void:
	recoverable = []
	for who: int in _holds:
		for token: String in _holds[who]:
			if not recoverable.has(token):
				recoverable.append(token)


# ------------------------------------------------------------------ joining, seen from the host

## A guest's world is open: from this moment it hears of every change, after the state as it is now.
## `keeps` are the turns it has the state of; `brings` is the line of its own copy, if that has
## something this world doesn't come from.
@rpc("any_peer", "call_remote", "reliable", 0)
func _enter(keeps: Array, brings: Dictionary) -> void:
	var peer := multiplayer.get_remote_sender_id()
	if role != Role.HOST or not _members.has(peer) or world == null:
		return
	var who: int = _members[peer]
	_holds[who] = keeps.slice(0, 32).map(func(token: Variant) -> String: return str(token).left(8))
	world.remember_turn(brings)
	_gather_recoverable()
	tell_share()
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
	_outbox.erase(peer)
	if not connected:   # they are on their way to the new host
		return
	var was: Dictionary = roster.get(who, {})
	roster.erase(who)
	stats.erase(who)
	_holds.erase(who)
	_gather_recoverable()
	if world:
		world.player_left(who)
		if was.get("playing", false) and not was.has("said_bye") and others().is_empty() and not _removed.has(was.address) and can_move() and not was.get("local", false):
			world.set_unsure(true)   # it may be this machine that is cut off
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
	options = {"friends": how.get("friends") == true, "public": how.get("public") == true, "dedicated": how.get("dedicated") == true,
		"most": clampi(int(how.get("most", 2)), 2, MOST_PLAYERS), "password": str(how.get("password", ""))}
	if world:   # back with a new host: the world is here already
		world.take_share(answer.get("share"))
		enter()
		return
	var recipe: Variant = answer.get("map")
	if not answer.get("config") is Dictionary or not recipe is Dictionary:
		_refused = "The host sent a world this game can't read."
		return
	_parcel = {"config": answer.config, "share": answer.get("share"), "parts": [], "got": 0,
		"nation": answer.nation if answer.get("nation") is int else 0, "known": answer.get("known") == true}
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
		welcome = {"config": _parcel.config, "share": _parcel.share, "map": map, "nation": _parcel.nation, "known": _parcel.known}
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
			stats.erase(who)
			if before[who].playing:
				notice.emit("%s left" % before[who].name)
	_greet(before.is_empty())
	changed.emit()


func _greet(silently := false) -> void:
	for who in others():
		if not _greeted.has(who):
			_greeted[who] = true
			transport.played_with(roster[who].address)
			if not silently:
				notice.emit("%s joined" % roster[who].name)


## The guest's world scene is ready for what is in it.
func enter() -> void:
	if role == Role.GUEST and _is_connected():
		_enter.rpc_id(1, world.kept_turns(), world.brings)


@rpc("authority", "call_remote", "reliable", 0)
func _state(state: Dictionary) -> void:
	if role != Role.GUEST or world == null:
		return
	var mine: Array = _recent.map(func(entry: Array) -> Array: return [entry[1], entry[2]])
	_recent.clear()
	connected = true
	world.apply_state(state)
	world.keep_copy()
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


## Guest: to the host, like send(), but not kept to be sent again to a new host (voice).
func send_unkept(kind: int, data: PackedByteArray) -> void:
	if role == Role.GUEST and connected and _is_connected():
		_up.rpc_id(1, kind, data)


## Host: passes on what `from` sent to one player (voice, to those near).
func pass_to(who: int, kind: int, from: int, data: PackedByteArray) -> void:
	if role == Role.HOST and roster.has(who):
		_hand_to(who, kind, from, data, false)


## Tells one player only; between guests the host passes it on unread. `fast`: it may get lost.
func send_to(who: int, kind: int, data: PackedByteArray, fast := false) -> void:
	if role == Role.HOST:
		_hand_to(who, kind, member, data, fast)
	elif role == Role.GUEST and connected and _is_connected():
		if fast:
			_up_fast_to.rpc_id(1, who, kind, data)
		else:
			_up_to.rpc_id(1, who, kind, data)


func _hand_to(who: int, kind: int, from: int, data: PackedByteArray, fast: bool) -> void:
	var peer: Variant = _members.find_key(who)
	if peer == null or not roster[who].playing:
		return
	if fast:
		(_outbox.get_or_add(peer, {}) as Dictionary)[kind * 1000 + from] = data
	else:
		_down.rpc_id(peer, kind, from, data)


## Host: something a guest has for one player.
func _take_private(peer: int, who: int, kind: int, data: PackedByteArray, fast: bool) -> void:
	if role != Role.HOST or world == null or not _members.has(peer) or data.size() > SharedWorld.MOST_BYTES or not world.is_private(kind):
		return
	if who == member:
		world.receive(kind, _members[peer], data)
	elif roster.has(who) and not (fast and data.size() > PACKET):
		_hand_to(who, kind, _members[peer], data, fast)


func _spread(kind: int, from: int, data: PackedByteArray, except: int) -> void:
	for peer: int in _members:
		if peer != except and roster[_members[peer]].playing:
			_down.rpc_id(peer, kind, from, data)


func _spread_fast(kind: int, from: int, data: PackedByteArray, except: int) -> void:
	for peer: int in _members:
		if peer != except and roster[_members[peer]].playing and world.concerns(_members[peer], kind, from):
			(_outbox.get_or_add(peer, {}) as Dictionary)[kind * 1000 + from] = data


## Host: sends each player what has gathered for them, in as few packets as possible.
func _flush() -> void:
	for peer: int in _outbox:
		var waiting: Dictionary = _outbox[peer]
		if waiting.is_empty() or not _members.has(peer):
			continue
		var packet := StreamPeerBuffer.new()
		for key: int in waiting:
			var data: PackedByteArray = waiting[key]
			if packet.get_size() > 0 and packet.get_size() + data.size() + 4 > PACKET:
				_down_fast.rpc_id(peer, packet.data_array)
				packet = StreamPeerBuffer.new()
			packet.put_u8(key / 1000)
			packet.put_u8(key % 1000)
			packet.put_u16(data.size())
			packet.put_data(data)
		_down_fast.rpc_id(peer, packet.data_array)
		waiting.clear()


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


@rpc("any_peer", "call_remote", "reliable", 1)
func _up_to(who: int, kind: int, data: PackedByteArray) -> void:
	_take_private(multiplayer.get_remote_sender_id(), who, kind, data, false)


@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func _up_fast_to(who: int, kind: int, data: PackedByteArray) -> void:
	_take_private(multiplayer.get_remote_sender_id(), who, kind, data, true)


@rpc("authority", "call_remote", "reliable", 1)
func _down(kind: int, from: int, data: PackedByteArray) -> void:
	if role == Role.GUEST and world:
		world.receive(kind, from, data)


@rpc("authority", "call_remote", "unreliable_ordered", 2)
func _down_fast(packet: PackedByteArray) -> void:
	if role != Role.GUEST or world == null:
		return
	var at := 0
	while at + 4 <= packet.size():
		var size := packet.decode_u16(at + 2)
		if at + 4 + size > packet.size():
			return
		world.receive(packet[at], packet[at + 1], packet.slice(at + 4, at + 4 + size))
		at += 4 + size


# ------------------------------------------------------------------ another host, as planned

## Makes another player the host. This one goes on as their guest, or leaves unless it is to `stay`.
## False if they can't: then nothing has changed.
func _give_to(to: int, stay: bool) -> bool:
	var peer: Variant = _members.find_key(to)
	if role != Role.HOST or _busy or peer == null or not roster[to].playing or is_local(to):
		return false
	_busy = true
	_prepared = 0
	_prepare.rpc_id(peer)
	var give_up := Time.get_ticks_msec() + 4000
	while _prepared == 0 and Time.get_ticks_msec() < give_up and _members.has(peer):
		await get_tree().process_frame
	if _prepared != 1 or not _members.has(peer) or world == null:
		_busy = false
		return false
	world.end_turn()
	world.drop_ball()   # before the other one takes it: there are never two
	_flush()
	for other: int in _members:
		_moved.rpc_id(other, to, 0 if stay else member)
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


## The world goes on with player `to`; `gone` leaves (0: nobody does).
@rpc("authority", "call_remote", "reliable", 0)
func _moved(to: int, gone: int) -> void:
	if role != Role.GUEST or not roster.has(to):
		return
	if world == null or not world.is_ready:
		_put_out("The host changed while you were joining. Join again.")
		return
	if _busy:
		return
	_busy = true
	connected = false
	world.end_turn()
	if gone != 0:
		roster.erase(gone)
		world.player_left(gone)
	if to == member:
		_take_over([])
	else:
		await _follow(to)


## Goes over to another player's machine. If that one is gone before it has begun, to whoever is next.
func _follow(to: int) -> void:
	if await _find(to, follow_for) or role != Role.GUEST:
		_busy = false
		return
	await _find_any(to)


## The host is gone: the first in the order who is still there becomes the new one.
func _find_any(gone: int) -> void:
	var order := roster.keys().filter(func(who: int) -> bool: return who != gone and roster[who].playing and not is_local(who))
	order.sort()
	var those := roster.keys().filter(func(who: int) -> bool: return who != member).map(func(who: int) -> int: return roster[who].address)
	roster.erase(gone)
	world.player_left(gone)
	if is_local(member):
		order.clear()
	for who: int in order:
		if who == member:
			_take_over(those)
			return
		if await _find(who, follow_for) or role != Role.GUEST:
			_busy = false
			return
		roster.erase(who)
		world.player_left(who)
	_busy = false
	_put_out("Nobody could be reached. Your copy of the world is kept.")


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


## This machine is the host now. The others are on their way here. After a mishap they may have
## stayed where they were, and only this machine is cut off: then none of `doubtful` (everyone
## there was) comes, though they are still in the session.
func _take_over(doubtful: Array) -> void:
	_hang_up()
	var server: MultiplayerPeer = _next_server if _next_server else transport.open_host()
	_next_server = null
	_busy = false
	if server == null:
		_put_out("The host is gone, and your computer could not take over. Your copy of the world is kept.")
		return
	multiplayer.multiplayer_peer = server
	role = Role.HOST
	host_member = member
	connected = true
	_members.clear()
	_recent.clear()
	_removed.clear()
	_expected_until = Time.get_ticks_msec() + int(wait_for_rejoin * 1000.0)
	_unconfirmed = doubtful
	for who: int in roster:
		roster[who].playing = who == member
	world.take_ball()
	_settle()
	_tend()
	notice.emit("You are now the host")
	changed.emit()


func _process(delta: float) -> void:
	if role == Role.ALONE:
		return
	_tend_in -= delta
	if _tend_in <= 0.0:
		_tend()
		if role == Role.ALONE:
			return
	_flush_in -= delta
	if _flush_in <= 0.0 and role == Role.HOST and connected:
		_flush_in = FLUSH_EVERY
		_flush()
	_measure_in -= delta
	if _measure_in <= 0.0:
		_measure()
	if not _refused.is_empty() and role == Role.GUEST and world and not _busy:
		_put_out(_refused)
		return
	if _expected_until > 0 and Time.get_ticks_msec() > _expected_until:
		_expected_until = 0
		if role != Role.HOST:
			return
		if not _unconfirmed.is_empty() and (not transport.is_online() or _unconfirmed.any(transport.is_present)):
			world.give_back_ball()
			_put_out("Your connection to the others broke, and they went on without you. Join them again.")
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
		# Others may have gone on while this machine was cut off. The later turn is the world.
		var there: Dictionary = transport.session_of(world.share.id)
		if not there.is_empty() and int(there.host) != transport.own_address() and int(there.turn) > int(world.share.turn):
			world.end_turn()
			world.drop_ball()
			_put_out("While you were cut off, the others went on with another host. Join them again.")
			return
		transport.tend_lobby(transport.own_address(), {"name": world.share.name, "world": world.title(), "version": version(), "players": players().size(),
			"most": options.most, "locked": 0 if options.password.is_empty() else 1, "share": world.share.id, "turn": world.share.turn, "public": int(options.public)})
	elif role == Role.GUEST and connected and roster.has(host_member):
		transport.tend_lobby(roster[host_member].address, {})
	if world and connected:
		var about := "On %s (%d of %d players)" % [world.share.get("name", ""), players().size(), options.most]
		if about != _told_friends:
			_told_friends = about
			transport.tell_friends(about, (options.friends or options.public) and players().size() < options.most, players().size())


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
	world.end_turn()
	var gone := host_member
	var company := others().filter(func(who: int) -> bool: return who != gone)
	var give_up := Time.get_ticks_msec() + int(STUBBORN * 1000.0)
	while true:
		# Perhaps only this connection broke.
		if await _reach(roster[gone].address, transport.attempt_time()) and await _come_back():
			_busy = false
			changed.emit()
			return
		if role != Role.GUEST:   # left meanwhile
			_busy = false
			return
		if not _refused.is_empty():   # the host is there, but has given the place away
			_busy = false
			_put_out(REMOVED if _refused == REMOVED else "Your connection broke for too long. Join again.")
			return
		if Time.get_ticks_msec() > give_up:
			if transport.is_online() and can_move():
				break
			if not can_move():
				_busy = false
				_put_out("The server is gone. Join again once it is back.")
				return
			_busy = false
			_put_out("Your connection to Steam is gone. The world goes on with the others; your copy is kept.")
			return
		# With others around it is soon clear where the world goes on. Alone, better look twice.
		if can_move() and transport.is_online() and (not company.is_empty() or not transport.is_present(roster[gone].address)):
			break
		await get_tree().create_timer(1.0).timeout
	await _find_any(gone)


# ------------------------------------------------------------------ how everyone is doing

## How well a computer runs the world right now: smooth pictures count most, then spare time and a
## short way. 0 to 90.
static func fitness(of: Dictionary) -> float:
	return minf(float(of.fps), 60.0) + clampf(1000.0 / maxf(float(of.work), 1.0), 0.0, 240.0) / 8.0 - clampf(float(of.ping) * 0.1, 0.0, 20.0)


## Which computer should host, 0 to 100, about a third each:
## - being the host already (HOSTING_WORTH): the world stays where it is unless it is clearly better
##   elsewhere;
## - the computer's benchmark score (PerformanceBenchmark, 1000 = the reference machine): 0 at 250,
##   a quarter more for each doubling, all of it at 4000. Not measured: counted as the reference;
## - how well it runs now (fitness(), smoothed: `live`).
## So the host keeps the world unless another computer is much stronger (four times the benchmark,
## both running well), or stronger while the host struggles (twice the benchmark, host at 30 fps).
static func host_score(of: Dictionary, hosting: bool) -> float:
	var bench := float(of.get("bench", 0.0))
	if not is_finite(bench) or bench <= 0.0:
		bench = 1000.0
	var benchmark := clampf(25.0 * log(bench / 250.0) / log(2.0), 0.0, 100.0)
	var live := clampf(float(of.get("live", fitness(of))) / 90.0 * 100.0, 0.0, 100.0)
	return ((HOSTING_WORTH if hosting else 0.0) + benchmark + live) / 3.0


## The other computers the world could go to, the best first: only those measured lately, and not
## one that could not take it a short while ago.
func _by_fitness() -> Array[int]:
	var now := Time.get_ticks_msec()
	var out: Array[int] = []
	for who: int in roster:
		if who != member and roster[who].playing and not is_local(who) and stats.has(who) \
				and now - int(stats[who].get("at", 0)) < STALE_AFTER * 1000.0 \
				and now - int(_declined.get(who, -SETTLED * 1000.0)) >= SETTLED * 1000.0:
			out.append(who)
	out.sort_custom(func(a: int, b: int) -> bool: return host_score(stats[a], false) > host_score(stats[b], false))
	return out


## What this computer does: replaced in the self test. Frames held back on purpose (a frame rate
## limit, or 20 fps with another window in front: Settings) don't make it look slow.
var measure := func() -> Dictionary:
	var fps := Engine.get_frames_per_second()
	if Engine.max_fps > 0 and fps >= Engine.max_fps * 0.9:
		fps = 60.0
	return {"fps": fps, "bench": float(Settings.get_value("benchmark", "score")),
		"work": (Performance.get_monitor(Performance.TIME_PROCESS) + Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0}


func _measure() -> void:
	_measure_in = MEASURE_EVERY
	if role != Role.HOST or not connected:
		return
	var own: Dictionary = measure.call()
	_keep_stats(member, 0, own.get("fps"), own.get("work"), own.get("bench"))
	for peer: int in _members:
		_ping.rpc_id(peer, Time.get_ticks_msec(), stats)
	measured.emit()
	_consider_moving()


@rpc("authority", "call_remote", "unreliable", 2)
func _ping(sent: int, all: Dictionary) -> void:
	if role != Role.GUEST or not connected:
		return
	var own: Dictionary = measure.call()
	_pong.rpc_id(1, sent, int(own.get("fps", 0)), float(own.get("work", 1000.0)), float(own.get("bench", 0.0)))
	stats = {}
	for who: Variant in all:
		if who is int and roster.has(who) and all[who] is Dictionary:
			var of: Dictionary = all[who]
			stats[who] = _read_stats(of.get("ping"), of.get("fps"), of.get("work"), of.get("bench"))
	measured.emit()


@rpc("any_peer", "call_remote", "unreliable", 2)
func _pong(sent: int, fps: int, work: float, bench: float) -> void:
	var who: int = _members.get(multiplayer.get_remote_sender_id(), 0)
	if role == Role.HOST and who != 0:
		_keep_stats(who, Time.get_ticks_msec() - sent, fps, work, bench)


## Host: a new measurement of a computer, with the running one (`live`) and when it came (`at`).
func _keep_stats(who: int, ping: Variant, fps: Variant, work: Variant, bench: Variant) -> void:
	var of := _read_stats(ping, int(fps) if fps is float and is_finite(fps) else fps, work, bench)
	var before: float = stats[who].get("live", fitness(of)) if stats.has(who) and stats[who] is Dictionary else fitness(of)
	of["live"] = lerpf(before, fitness(of), LIVE_SMOOTHING)
	of["at"] = Time.get_ticks_msec()
	stats[who] = of


## Whatever came: numbers in their ranges. Nothing usable reads as a computer that runs badly
## (it is never chosen for it) with an unknown benchmark.
static func _read_stats(ping: Variant, fps: Variant, work: Variant, bench: Variant = 0.0) -> Dictionary:
	return {"ping": clampi(ping if ping is int else 0, 0, 9999), "fps": clampi(fps if fps is int else 0, 0, 9999),
		"work": clampf(work if work is float and is_finite(work) else 1000.0, 0.0, 1000.0),
		"bench": clampf(bench if bench is float and is_finite(bench) else 0.0, 0.0, 1e6)}


## Host: the world goes to the computer that should host it (host_score()), if that stays so for
## a while. Any measurement that is missing, old or odd only keeps it here.
func _consider_moving() -> void:
	var now := Time.get_ticks_msec()
	var best := _by_fitness()
	if not world.share.moves or _busy or best.is_empty() or not stats.has(member) \
			or host_score(stats[best[0]], false) < host_score(stats[member], true) + BETTER \
			or roster.values().any(func(info: Dictionary) -> bool: return not info.playing):
		_fitter = [0, 0]
		return
	if _fitter[0] != best[0]:
		_fitter = [best[0], now]
	elif now - _fitter[1] > BETTER_FOR * 1000.0 and now - _hosting_since > SETTLED * 1000.0:
		_fitter = [0, 0]
		var to := best[0]
		if not await _give_to(to, true) and role == Role.HOST:
			_declined[to] = Time.get_ticks_msec()


# ------------------------------------------------------------------ the end

## The world is left; a copy of it stays (WorldShare).
func _put_out(reason: String) -> void:
	_refused = ""
	if world and world.is_ready:
		world.keep_copy()
	_stop()
	put_out.emit(reason)
