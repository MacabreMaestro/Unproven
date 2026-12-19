class_name SteamPeer
extends MultiplayerPeerExtension
## Carries Godot's multiplayer over Steam: one host, everyone else connected to the host only.
## Traffic goes through Valve's relays, encrypted: no open ports, and nobody learns an address.
## The host gives each guest its number in the first message; a guest counts as connected from then.
##
## Why not GodotSteam's SteamMultiplayerPeer: a guest of that can't open a host of its own before it
## leaves (changing hosts needs that), and it can't be tested with a single account.

const PORT := 0                  # Steam's "virtual port"; the game has one
const LONGEST := 500000          # bytes in one message; Steam takes 512 kB
const WAIT_FOR_ADMISSION := 6.0  # seconds someone may knock before `admit` says yes

## Host: Callable(steam_id) -> bool, whether this account may connect. Asked again for a few
## seconds: the news that someone came into the lobby may arrive after they do.
var admit := Callable()

var _steam: Object
var _listen := 0
var _listen_here := 0           # host: for players on this same computer (a server they run beside the game)
var _from_here := {}             # host: connections that came in there
var _connections := {}           # peer id -> connection
var _ids := {}                   # connection -> peer id; 0 = not connected yet
var _knocking := {}              # host: connection -> ticks until they are turned away
var _ending := {}                # connections that are over, once what came last has been read
var _newest := {}                # peer id -> number of the last unreliable message taken
var _waiting: Array = []         # [peer id, bytes, reliable]
var _status := CONNECTION_DISCONNECTED
var _own_id := 0
var _target := 0
var _mode := TRANSFER_MODE_RELIABLE
var _channel := 0
var _refusing := false


## With a `local_port`, programs on this computer can connect without Steam in between, as Steam
## can't connect an account with itself.
func open_host(steam: Object, local_port := 0) -> Error:
	_start(steam)
	_listen = _steam.createListenSocketP2P(PORT, {})
	if _listen != 0 and local_port != 0:
		_listen_here = _steam.createListenSocketIP("127.0.0.1:%d" % local_port, {})
	if _listen == 0 or (local_port != 0 and _listen_here == 0):
		_close_sockets()
		_stop()
		return ERR_CANT_CREATE
	_own_id = 1
	_status = CONNECTION_CONNECTED
	return OK


## With a `local_port`: to the host on this computer.
func open_client(steam: Object, host_steam_id: int, local_port := 0) -> Error:
	_start(steam)
	var connection: int = _steam.connectP2P(host_steam_id, PORT, {}) if local_port == 0 \
			else _steam.connectByIPAddress("127.0.0.1:%d" % local_port, {})
	if connection == 0:
		_stop()
		return ERR_CANT_CONNECT
	_ids[connection] = 0
	_status = CONNECTION_CONNECTING
	return OK


func _start(steam: Object) -> void:
	_steam = steam
	_steam.network_connection_status_changed.connect(_on_status)


func _stop() -> void:
	if _steam and _steam.network_connection_status_changed.is_connected(_on_status):
		_steam.network_connection_status_changed.disconnect(_on_status)
	_status = CONNECTION_DISCONNECTED


## The Steam account behind a peer. Steam has checked it.
func steam_id_of(peer: int) -> int:
	return _account_of(_connections[peer]) if _connections.has(peer) else 0


func _account_of(connection: int) -> int:
	return _steam.getSteamID() if _from_here.has(connection) else int(_steam.getConnectionInfo(connection).get("identity", 0))


func _on_status(connection: int, info: Dictionary, _before: int) -> void:
	var now := int(info.get("connection_state", 0))
	if not _ids.has(connection):
		var door := int(info.get("listen_socket", 0))
		if door == 0 or not door in [_listen, _listen_here] or now != _steam.CONNECTION_STATE_CONNECTING:
			return   # another peer's
		if _refusing:
			_steam.closeConnection(connection, 0, "", false)
			return
		_ids[connection] = 0
		if door == _listen_here:
			_from_here[connection] = true
		_knocking[connection] = Time.get_ticks_msec() + int(WAIT_FOR_ADMISSION * 1000.0)
		_answer_door()
	elif now == _steam.CONNECTION_STATE_CONNECTED:
		if _listen != 0 and _ids[connection] == 0:
			_let_in(connection)
	elif now != _steam.CONNECTION_STATE_CONNECTING and now != _steam.CONNECTION_STATE_FINDING_ROUTE:
		_ending[connection] = true


func _answer_door() -> void:
	for connection: int in _knocking.keys():
		var who := _account_of(connection)
		if not admit.is_valid() or admit.call(who):
			_knocking.erase(connection)
			_steam.acceptConnection(connection)
		elif Time.get_ticks_msec() > _knocking[connection]:
			_drop(connection)


func _let_in(connection: int) -> void:
	var id := randi_range(2, 0x7FFFFFFF)
	while _connections.has(id):
		id = randi_range(2, 0x7FFFFFFF)
	var said := PackedByteArray([0, 0, 0, 0])
	said.encode_u32(0, id)
	_steam.sendMessageToConnection(connection, said, _steam.NETWORKING_SEND_RELIABLE_NO_NAGLE)
	_ids[connection] = id
	_connections[id] = connection
	peer_connected.emit(id)


## A connection is over, whoever ended it. What was sent last still goes out.
func _drop(connection: int) -> void:
	var id: int = _ids.get(connection, 0)
	_ids.erase(connection)
	_from_here.erase(connection)
	_knocking.erase(connection)
	_ending.erase(connection)
	_steam.closeConnection(connection, 0, "", true)
	if _listen == 0:
		_stop()   # SceneMultiplayer sees it and says that the server is gone
	elif _connections.has(id):
		_connections.erase(id)
		_newest.erase(id)
		peer_disconnected.emit(id)


func _take(connection: int, message: Dictionary) -> void:
	var bytes: PackedByteArray = message.payload
	var reliable: bool = int(message.flags) & _steam.NETWORKING_SEND_RELIABLE != 0
	if _listen == 0 and _ids[connection] == 0:
		if reliable and bytes.size() == 4 and bytes.decode_u32(0) > 1 and bytes.decode_u32(0) <= 0x7FFFFFFF:
			_own_id = bytes.decode_u32(0)
			_ids[connection] = 1
			_connections[1] = connection
			_status = CONNECTION_CONNECTED
			peer_connected.emit(1)
		return
	var from: int = _ids[connection]
	if not reliable:   # what was overtaken on the way is out of date
		if int(message.message_number) < int(_newest.get(from, 0)):
			return
		_newest[from] = int(message.message_number)
	_waiting.append([from, bytes, reliable])


# ------------------------------------------------------------------ what Godot asks

func _poll() -> void:
	if _status == CONNECTION_DISCONNECTED:
		return
	if not _knocking.is_empty():
		_answer_door()
	for connection: int in _ids.keys():
		while _ids.has(connection) and not _knocking.has(connection):
			var messages: Array = _steam.receiveMessagesOnConnection(connection, 64)
			for message: Dictionary in messages:
				_take(connection, message)
			if messages.size() < 64:
				break
	if _waiting.is_empty():
		for connection: int in _ending.keys():
			_drop(connection)


func _put_packet_script(bytes: PackedByteArray) -> Error:
	if bytes.size() > LONGEST:
		return ERR_INVALID_PARAMETER
	var flags: int = _steam.NETWORKING_SEND_RELIABLE_NO_NAGLE if _mode == TRANSFER_MODE_RELIABLE else _steam.NETWORKING_SEND_NO_NAGLE
	var result := OK
	for id: int in _connections:
		if _target == 0 or _target == id or (_target < 0 and -_target != id):
			if int(_steam.sendMessageToConnection(_connections[id], bytes, flags).get("result", 0)) != _steam.RESULT_OK \
					and _mode == TRANSFER_MODE_RELIABLE:
				result = ERR_UNAVAILABLE
	return result


func _get_packet_script() -> PackedByteArray:
	return _waiting.pop_front()[1] if not _waiting.is_empty() else PackedByteArray()


func _get_available_packet_count() -> int:
	return _waiting.size()


func _get_max_packet_size() -> int:
	return LONGEST


func _get_packet_peer() -> int:
	return _waiting[0][0] if not _waiting.is_empty() else 0


func _get_packet_channel() -> int:
	return 0


func _get_packet_mode() -> TransferMode:
	return TRANSFER_MODE_RELIABLE if _waiting.is_empty() or _waiting[0][2] else TRANSFER_MODE_UNRELIABLE_ORDERED


func _set_target_peer(peer: int) -> void:
	_target = peer


func _set_transfer_mode(mode: TransferMode) -> void:
	_mode = mode


func _get_transfer_mode() -> TransferMode:
	return _mode


func _set_transfer_channel(channel: int) -> void:   # everything reliable arrives in one order
	_channel = channel


func _get_transfer_channel() -> int:
	return _channel


func _is_server() -> bool:
	return _own_id == 1


func _is_server_relay_supported() -> bool:
	return false


func _get_unique_id() -> int:
	return _own_id


func _set_refuse_new_connections(on: bool) -> void:
	_refusing = on


func _is_refusing_new_connections() -> bool:
	return _refusing


func _get_connection_status() -> ConnectionStatus:
	return _status


func _disconnect_peer(peer: int, _at_once: bool) -> void:
	if _connections.has(peer):
		_drop(_connections[peer])


func _close() -> void:
	if _steam == null or _status == CONNECTION_DISCONNECTED:
		return
	_stop()
	for connection: int in _ids:
		_steam.closeConnection(connection, 0, "", true)
	_close_sockets()
	_ids.clear()
	_from_here.clear()
	_connections.clear()
	_knocking.clear()
	_ending.clear()
	_waiting.clear()


func _close_sockets() -> void:
	for door: int in [_listen, _listen_here]:
		if door != 0:
			_steam.closeListenSocket(door)
	_listen = 0
	_listen_here = 0
