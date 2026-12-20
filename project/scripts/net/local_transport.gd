class_name LocalTransport
extends RefCounted
## Stands in for Steam (SteamService) in the multiplayer self test: copies of the game on one
## computer, which Steam can't connect as they share an account. An address is a UDP port here, and
## only this computer is listened to. Never used for playing.

var address := 0
var title := ""


func _init(own: int, player: String) -> void:
	address = own
	title = player


## What the test says about the others: who still seems to be there, and whether the line works.
var present: Array[int] = []
var online := true
var cut := false                 # nobody can be reached from here


func is_online() -> bool:
	return online


func is_present(who: int) -> bool:
	return present.has(who)


func session_of(_share: String) -> Dictionary:
	return {}


func tell_friends(_text: String, _open: bool, _people: int) -> void:
	pass


func played_with(_address: int) -> void:
	pass


func attempt_time() -> float:
	return 2.5


func own_address() -> int:
	return address


func own_name() -> String:
	return title


func name_of(_address: int) -> String:
	return ""   # their own word is taken for it


func open_host() -> MultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	peer.set_bind_ip("127.0.0.1")
	if peer.create_server(address) != OK:
		return null
	# Patient: copies that share a slow computer can be busy loading for many seconds.
	peer.peer_connected.connect(func(id: int) -> void: peer.get_peer(id).set_timeout(64, 20000, 30000))
	return peer


func open_client(to: int) -> MultiplayerPeer:
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client("127.0.0.1", 9 if cut else to) != OK:
		return null
	peer.get_peer(1).set_timeout(32, 12000, 20000)
	return peer


func address_of(_peer: MultiplayerPeer, _id: int, claimed: int) -> int:
	return claimed


func create_lobby(_how: Dictionary) -> String:
	return ""


func join_lobby(id: int) -> Dictionary:
	return {"host": id}


func leave_lobby() -> void:
	pass


func tend_lobby(_host: int, _details: Dictionary) -> void:
	pass
