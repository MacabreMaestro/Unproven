extends Node
## Tries the real Steam with one account, which no automatic test can: needs Steam running, opens a
## window and a private lobby for a few seconds.
##   godot --path project res://scenes/tests/steam_check.tscn -- --default-settings
## A host and a guest (SteamPeer) in this one process talk through Steam's sockets. What it can't
## show is two accounts finding each other and the relays in between.

const PATIENCE := 12.0

var _failures: PackedStringArray = []
var _got := {"host": [], "guest": []}


func _ready() -> void:
	await _run()
	SteamService.leave_lobby()
	print("STEAM CHECK %s" % ("PASS" if _failures.is_empty() else "FAIL\n  - " + "\n  - ".join(_failures)))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(ok: bool, text: String) -> bool:
	if not ok:
		_failures.append(text)
	return ok


func _until(done: Callable) -> bool:
	var give_up := Time.get_ticks_msec() + int(PATIENCE * 1000.0)
	while not done.call() and Time.get_ticks_msec() < give_up:
		await get_tree().process_frame
	return done.call()


func _side(title: String, peer: MultiplayerPeer) -> SceneMultiplayer:
	var node := Node.new()
	node.name = title
	add_child(node)
	var api := SceneMultiplayer.new()
	get_tree().set_multiplayer(api, node.get_path())
	api.multiplayer_peer = peer
	api.server_relay = false
	api.peer_packet.connect(func(from: int, bytes: PackedByteArray) -> void: _got[title].append([from, bytes]))
	return api


func _run() -> void:
	if not _check(SteamService.start(), SteamService.problem):
		return
	var problem: String = await SteamService.create_lobby({"friends": false, "public": false, "most": 4})
	if not _check(problem.is_empty(), problem):
		return
	var me: int = SteamService.own_address()
	SteamService.tend_lobby(me, {"world": "Check", "version": Net.version(), "players": 1, "most": 4, "locked": 0})
	var details: Dictionary = SteamService.lobby_details(SteamService.lobby)
	_check(details.get("host") == str(me) and details.get("world") == "Check", "the lobby doesn't say what it was told: %s" % details)
	_check(SteamService.is_in_lobby(me), "not in the own lobby")
	print("friends in a session: %d, online: %d" % [SteamService.friends_playing().size(), SteamService.friends_online().size()])

	var server: MultiplayerPeer = SteamService.open_host()
	var client: MultiplayerPeer = SteamService.open_client(me)
	if not _check(server != null and client != null, "the sockets could not be opened"):
		return
	var host := _side("host", server)
	var guest := _side("guest", client)
	var lost := [false]
	guest.server_disconnected.connect(func() -> void: lost[0] = true)
	if not _check(await _until(func() -> bool: return host.get_peers().size() == 1 and guest.get_peers().size() == 1), "host and guest didn't connect"):
		return
	var id: int = host.get_peers()[0]
	_check(guest.get_unique_id() == id, "the guest has another number than the host thinks")
	_check(SteamService.address_of(server, id, 0) == me, "the guest's account isn't known")

	var big := PackedByteArray()
	big.resize(Net.MAP_PART * 2)
	big.fill(7)
	for i in 20:
		guest.send_bytes(PackedByteArray([i]), 1, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
		host.send_bytes(PackedByteArray([i]), id, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED, 2)
	host.send_bytes(big, 0, MultiplayerPeer.TRANSFER_MODE_RELIABLE, 1)
	_check(await _until(func() -> bool: return _got.host.size() == 20 and _got.guest.size() == 21), "messages are missing: %d, %d" % [_got.host.size(), _got.guest.size()])
	_check(_got.host.map(func(m: Array) -> int: return m[1][0]) == range(20), "messages came in another order")
	_check(_got.host[0][0] == id and _got.guest.any(func(m: Array) -> bool: return m[1] == big), "messages came damaged")

	# A second host while the first still runs isn't possible; a guest who becomes one is.
	host.send_bytes(PackedByteArray([99]), id, MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	server.disconnect_peer(id)
	_check(await _until(func() -> bool: return lost[0]), "the guest didn't notice being put out")
	_check((_got.guest.back()[1] as PackedByteArray)[0] == 99, "the last words didn't arrive")
	server.close()
	var again: MultiplayerPeer = SteamService.open_host()
	_check(again != null, "a new host can't be opened after the old one closed")
	if again:
		again.close()

	# Nobody who isn't in the lobby gets in.
	var strict: MultiplayerPeer = SteamService.open_host()
	(strict as SteamPeer).admit = func(_who: int) -> bool: return false
	host.multiplayer_peer = strict
	guest.multiplayer_peer = SteamService.open_client(me)
	await get_tree().create_timer(SteamPeer.WAIT_FOR_ADMISSION + 1.5).timeout
	_check(host.get_peers().is_empty() and guest.get_peers().is_empty(), "someone who wasn't admitted got in")
	strict.close()
