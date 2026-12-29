extends Node
## Steam: signing in, friends, invitations and the lobby. A session (Net) has one lobby. Through it
## friends find the session, and the host only lets in who is in it. The lobby outlives its host:
## Steam makes another member its owner, and the owner hands it to whoever hosts the game.
##
## The app id is the project setting steam/initialization/app_data/app_id. 480 is Valve's test game: good
## for trying things out, shared by everyone who does. While it is used Steam is only started when
## it is needed, as your friends see you playing "Spacewar" from then on.
## Never started headless (except for a server, DedicatedServer) or with --no-steam.

## Someone asked this player to join them, or they chose "Join Game" in their friends list.
signal join_asked(lobby: int)
## What is known about friends or the lobby has changed.
signal changed

const TEST_APP := 480
const GAME := "unproven"         # lobbies of other games on the test app are left alone
const PATIENCE := 12.0           # seconds for Steam to answer

## Why Steam can't be used ("" = it can, or wasn't started yet).
var problem := ""
var lobby := 0
## For a server that this player runs on this computer: the port it listens at beside Steam, set by
## the server, or by a game that joins it. 0: none.
var local_port := 0
## Public servers, as Steam knew them when last asked (look_for_servers).
var public_servers: Array[Dictionary] = []

var _steam: Object
var _on := false
var _told := {}                  # what the lobby says now, as far as this machine wrote it
var _lobbies_asked := {}         # lobby -> ticks its details were last asked for


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	var asked := _lobby_on_command_line()
	if app_id() != TEST_APP or asked != 0:
		if start() and asked != 0:
			join_asked.emit.call_deferred(asked)


static func app_id() -> int:
	return int(ProjectSettings.get_setting("steam/initialization/app_data/app_id", TEST_APP))


## Steam starts the game with "+connect_lobby <id>" when someone accepts an invitation.
static func _lobby_on_command_line() -> int:
	var args := OS.get_cmdline_args()
	var at := args.find("+connect_lobby")
	return int(args[at + 1]) if at >= 0 and at + 1 < args.size() and args[at + 1].is_valid_int() else 0


## Connects to the running Steam program. False if that isn't possible: see `problem`.
func start() -> bool:
	if _on:
		return true
	if (DisplayServer.get_name() == "headless" and not DedicatedServer.is_one()) or "--no-steam" in OS.get_cmdline_user_args():
		problem = "Steam is switched off for this run of the game."
		return false
	if not Engine.has_singleton("Steam"):
		problem = "The Steam part of the game is missing (addons/godotsteam)."
		return false
	_steam = Engine.get_singleton("Steam")
	var answer: Dictionary = _steam.steamInitEx(app_id(), false)
	match int(answer.get("status", 1)):
		0: problem = ""
		2: problem = "Steam isn't running. Start it, sign in, then try again."
		3: problem = "Your Steam is out of date. Let it update, then try again."
		_: problem = "Steam could not be reached. Is it running, and does your account have this game?"
	if not problem.is_empty():
		return false
	_on = true
	_steam.initRelayNetworkAccess()   # finding the nearest relays takes a few seconds
	_steam.join_requested.connect(func(to: int, _friend: int) -> void: join_asked.emit(to))
	_steam.lobby_data_update.connect(func(_ok: int, _lobby: int, _member: int) -> void: changed.emit())
	_steam.lobby_chat_update.connect(func(_lobby: int, _who: int, _by: int, _what: int) -> void: changed.emit())
	set_process(true)
	changed.emit()
	return true


func is_on() -> bool:
	return _on


func _process(_delta: float) -> void:
	_steam.run_callbacks()


func _exit_tree() -> void:
	if _on:
		leave_lobby()
		_on = false
		_steam.steamShutdown()


# ------------------------------------------------------------------ what Net needs of a way to connect

## Seconds to give one attempt to connect.
func attempt_time() -> float:
	return 8.0


## Whether Steam itself is connected.
func is_online() -> bool:
	return _on and _steam.loggedOn()


## Whether another player still is in the session, as far as Steam knows.
func is_present(address: int) -> bool:
	return is_in_lobby(address)


## What is said about a shared world that is running: {host, turn, lobby, ...}, or {}. Looks at the own
## lobby and at those of friends.
func session_of(share: String) -> Dictionary:
	var own := lobby_details(lobby)
	if own.get("share") == share and int(own.host) != own_address():
		return own
	for friend in friends_playing():
		if friend.details.share == share:
			friend.details["lobby"] = friend.lobby
			return friend.details
	return {}


func own_address() -> int:
	return _steam.getSteamID() if _on else 0


func own_name() -> String:
	return _steam.getPersonaName() if _on else ""


func name_of(address: int) -> String:
	return _steam.getFriendPersonaName(address) if _on else ""


## Null if it can't be opened.
func open_host() -> MultiplayerPeer:
	var peer := SteamPeer.new()
	peer.admit = is_in_lobby
	return peer if _on and peer.open_host(_steam, local_port if DedicatedServer.is_one() else 0) == OK else null


func open_client(address: int) -> MultiplayerPeer:
	var peer := SteamPeer.new()
	return peer if _on and peer.open_client(_steam, address, local_port if address == own_address() else 0) == OK else null


## The address of a guest. `_claimed` is what they say it is; Steam knows better.
func address_of(peer: MultiplayerPeer, id: int, _claimed: int) -> int:
	return (peer as SteamPeer).steam_id_of(id)


# ------------------------------------------------------------------ the lobby

## Makes the lobby of a new session. `how`: friends, public (who finds it by themselves), most (people
## in it). Returns "" or what went wrong.
func create_lobby(how: Dictionary) -> String:
	if not start():
		return problem
	if not _steam.loggedOn():
		return "Steam has no connection right now. Try again in a moment."
	leave_lobby()
	var answer := []
	var on_created := func(result: int, made: int) -> void: answer.assign([result, made])
	_steam.lobby_created.connect(on_created)
	for attempt in 2:   # right after signing in the first one may time out
		answer.clear()
		_steam.createLobby(_steam.LOBBY_TYPE_PUBLIC if how.public else (_steam.LOBBY_TYPE_FRIENDS_ONLY if how.friends else _steam.LOBBY_TYPE_PRIVATE), how.most)
		await _wait_for(answer)
		if answer.is_empty() or answer[0] != _steam.RESULT_TIMEOUT:
			break
	_steam.lobby_created.disconnect(on_created)
	if answer.is_empty():
		return "Steam didn't answer. Check your connection and try again."
	if answer[0] != _steam.RESULT_OK or answer[1] == 0:
		return "Steam could not open a lobby (error %d). Check that you are online in Steam." % answer[0]
	lobby = answer[1]
	return ""


## Goes into a lobby. Returns {"host": their address} or {"problem": text}.
func join_lobby(id: int) -> Dictionary:
	if not start():
		return {"problem": problem}
	leave_lobby()
	var answer := []
	var on_joined := func(to: int, _permissions: int, _locked: bool, response: int) -> void:
		if to == id:
			answer.assign([response])
	_steam.lobby_joined.connect(on_joined)
	_steam.joinLobby(id)
	await _wait_for(answer)
	_steam.lobby_joined.disconnect(on_joined)
	if answer.is_empty():
		return {"problem": "Steam didn't answer. Check your connection and try again."}
	match int(answer[0]):
		_steam.CHAT_ROOM_ENTER_RESPONSE_SUCCESS: pass
		_steam.CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST: return {"problem": "This session has ended."}
		_steam.CHAT_ROOM_ENTER_RESPONSE_FULL: return {"problem": "The game is full."}
		_steam.CHAT_ROOM_ENTER_RESPONSE_NOT_ALLOWED: return {"problem": "You need an invitation to join this session."}
		_: return {"problem": "Steam didn't let you into this session (reason %d)." % answer[0]}
	lobby = id
	var details := lobby_details(id)
	if details.is_empty():
		leave_lobby()
		return {"problem": "That session belongs to another game."}
	return {"host": int(details.host)}


func _wait_for(answer: Array) -> void:
	var give_up := Time.get_ticks_msec() + int(PATIENCE * 1000.0)
	while answer.is_empty() and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame


func leave_lobby() -> void:
	if lobby != 0 and _on:
		_steam.leaveLobby(lobby)
		_steam.clearRichPresence()
	lobby = 0
	_told = {}


## What friends see of this player in Steam: that there is something to join, and who plays
## together. `open`: without an invitation.
func tell_friends(text: String, open: bool, people: int) -> void:
	if not _on or lobby == 0:
		return
	_steam.setRichPresence("status", text.left(100))
	_steam.setRichPresence("connect", "+connect_lobby %d" % lobby if open else "")
	_steam.setRichPresence("steam_player_group", str(lobby))
	_steam.setRichPresence("steam_player_group_size", str(people))


## Puts someone on Steam's list of people recently played with.
func played_with(address: int) -> void:
	if _on and address != own_address():
		_steam.setPlayedWith(address)


func is_in_lobby(who: int) -> bool:
	if lobby == 0:
		return false
	for i: int in _steam.getNumLobbyMembers(lobby):
		if _steam.getLobbyMemberByIndex(lobby, i) == who:
			return true
	return false


## Called now and then by everybody in the session. The host keeps the lobby's details up to date,
## which takes owning it; whoever else Steam made the owner passes it on.
func tend_lobby(host: int, details: Dictionary) -> void:
	if lobby == 0 or _steam.getLobbyOwner(lobby) != own_address():
		return
	if host != own_address():
		if is_in_lobby(host):
			_steam.setLobbyOwner(lobby, host)
		return
	var all := {"game": GAME, "host": str(host)}
	all.merge(details)
	if str(details.get("public", 0)) == "1":   # only for those: it says roughly where the host lives
		all["where"] = _own_whereabouts()
	for key: String in all:
		if _told.get(key) != str(all[key]):
			_told[key] = str(all[key])
			_steam.setLobbyData(lobby, key, _told[key])


## What a lobby says about its session: {host, name, world, version, players, most, locked, share, turn}, all text.
## {} if it isn't one of this game, or nothing is known about it yet.
func lobby_details(id: int) -> Dictionary:
	if not _on or _steam.getLobbyData(id, "game") != GAME:
		return {}
	var out := {}
	for key: String in ["host", "name", "world", "version", "players", "most", "locked", "share", "turn", "public", "where"]:
		out[key] = str(_steam.getLobbyData(id, key)).left(80 if key != "where" else 1024)
	return out if (out.host as String).is_valid_int() else {}


## Asks Steam about a lobby and waits for the answer (at most `timeout` seconds): what
## lobby_details() says then, or {} if it is gone or isn't one of this game's sessions.
func check_lobby(id: int, timeout := 4.0) -> Dictionary:
	if not _on or id == 0:
		return {}
	var answer := []
	var on_data := func(_ok: int, about: int, _member: int) -> void:
		if about == id:
			answer.assign([true])
	_steam.lobby_data_update.connect(on_data)
	if _steam.requestLobbyData(id):
		var until := Time.get_ticks_msec() + int(timeout * 1000.0)
		while answer.is_empty() and Time.get_ticks_msec() < until and _on:
			await get_tree().process_frame
	_steam.lobby_data_update.disconnect(on_data)
	return lobby_details(id) if not answer.is_empty() else {}


# ------------------------------------------------------------------ public servers

## Asks Steam for public servers; `public_servers` and `changed` follow. With `share`: for one world.
## Returns them: [{lobby, details, ping (ms, about; -1: not known)}], the nearest first.
func look_for_servers(share := "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _on:
		return out
	var answer := []
	var on_list := func(lobbies: Array) -> void: answer.assign([lobbies])
	_steam.lobby_match_list.connect(on_list)
	_steam.addRequestLobbyListStringFilter("game", GAME, _steam.LOBBY_COMPARISON_EQUAL)
	_steam.addRequestLobbyListStringFilter("public", "1", _steam.LOBBY_COMPARISON_EQUAL)
	if not share.is_empty():
		_steam.addRequestLobbyListStringFilter("share", share, _steam.LOBBY_COMPARISON_EQUAL)
	_steam.addRequestLobbyListDistanceFilter(_steam.LOBBY_DISTANCE_FILTER_WORLDWIDE)
	_steam.requestLobbyList()
	await _wait_for(answer)
	_steam.lobby_match_list.disconnect(on_list)
	if answer.is_empty():
		return out
	for found: int in answer[0]:
		var details := lobby_details(found)
		if not details.is_empty() and found != lobby and int(details.host) != own_address():
			out.append({"lobby": found, "details": details, "ping": _distance_to(details.where)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return (a.ping if a.ping >= 0 else 9999) < (b.ping if b.ping >= 0 else 9999))
	if share.is_empty():
		public_servers = out
		changed.emit()
	return out


## Where this computer is in Steam's network, as text: others can tell the ping from it before they connect.
func _own_whereabouts() -> String:
	var place: Dictionary = _steam.getLocalPingLocation()
	return _steam.convertPingLocationToString(place.location) if place.get("location") is PackedByteArray and int(place.get("age", -1)) >= 0 else ""


func _distance_to(where: String) -> int:
	if where.is_empty():
		return -1
	var place: Dictionary = _steam.parsePingLocationString(where)
	return _steam.estimatePingTimeFromLocalHost(place.location) if place.get("location") is PackedByteArray else -1


# ------------------------------------------------------------------ friends

## Friends in a session this player could join: [{name, id, lobby, details}], by name.
func friends_playing() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for friend in _friends():
		var game: Dictionary = _steam.getFriendGamePlayed(friend)
		var theirs: Variant = game.get("lobby", 0)
		if int(game.get("id", 0)) != app_id() or not theirs is int or theirs == 0 or theirs == lobby:
			continue
		if Time.get_ticks_msec() - int(_lobbies_asked.get(theirs, -100000)) > 5000:
			_lobbies_asked[theirs] = Time.get_ticks_msec()
			_steam.requestLobbyData(theirs)   # `changed` when it comes
		var details := lobby_details(theirs)
		if not details.is_empty():
			out.append({"name": name_of(friend), "id": friend, "lobby": theirs, "details": details})
	out.sort_custom(_by_name)
	return out


## Friends who are online and not in the own lobby: [{name, id, playing (bool: this game), lobby,
## details ({}: not in a session one could join)}]. Those who can be joined come first, then those
## who play. While the test app is used, "playing" means any game that uses it.
func friends_online() -> Array[Dictionary]:
	var sessions := {}
	for friend in friends_playing():
		sessions[friend.id] = friend
	var out: Array[Dictionary] = []
	for friend in _friends():
		if _steam.getFriendPersonaState(friend) != _steam.PERSONA_STATE_OFFLINE and not is_in_lobby(friend):
			var session: Dictionary = sessions.get(friend, {})
			out.append({"name": name_of(friend), "id": friend, "playing": int(_steam.getFriendGamePlayed(friend).get("id", 0)) == app_id(),
				"lobby": session.get("lobby", 0), "details": session.get("details", {})})
	var rank := func(of: Dictionary) -> int: return 0 if not of.details.is_empty() else (1 if of.playing else 2)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _by_name(a, b) if rank.call(a) == rank.call(b) else rank.call(a) < rank.call(b))
	return out


func invite(friend: int) -> bool:
	return lobby != 0 and _steam.inviteUserToLobby(lobby, friend)


func _friends() -> Array[int]:
	var out: Array[int] = []
	if _on:
		for i: int in _steam.getFriendCount(_steam.FRIEND_FLAG_IMMEDIATE):
			out.append(_steam.getFriendByIndex(i, _steam.FRIEND_FLAG_IMMEDIATE))
	return out


static func _by_name(a: Dictionary, b: Dictionary) -> bool:
	return str(a.name).naturalnocasecmp_to(str(b.name)) < 0
