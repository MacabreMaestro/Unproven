class_name SharedBuild
extends Node
## Building one vehicle with others, each in their own editor (VehicleEditor). Part of SharedWorld.
##
## The player whose vehicle it is (the owner) invites others. They only watch until the owner
## unlocks it; then they can change it, save a copy and spawn it. They have a design of their own
## for this (`visit.design`); what is on their own vehicle editor stays as it is.
##
## Changes travel as steps (VehicleDesign.stepped). The owner puts everyone's steps in order and
## tells all guests. A guest's own step counts for them at once; when the owner's step comes in
## between, it is taken first and the own ones that are still on their way are put on top again.
## Every step of the owner's carries its number and a fingerprint of the result: whoever misses one
## or has something else asks for the whole build (WANT).
##
## Part options and logic links (VehicleDesign.apply_extra()) go the same way, but lighter: a guest
## sends each change (EXTRA, numbered), the owner takes it and tells everyone all options and links
## (EXTRAS) a moment later, with how many of that guest's changes are in them; the guest puts those
## still on their way on top again.
##
## The session outlives the editors: guests can come back until they leave or are removed, and they
## can go on while the owner is out in the world. Nobody else in the world hears any of this, only
## who has an editor open (EDITING), as just those can be invited.

signal changed                       # who builds with whom
signal visit_began                   # `visit.design` can be shown
signal visit_ended(reason: String)
signal notice(text: String)
signal said(from: int, text: String)               # in the editor chat of those who build together
signal heard(from: int, sound: PackedByteArray)    # voice in the same: Voice, mu-law

## Owner to guest: INVITE [title], OUT [] (removed, or not invited any more),
##   STATE [number, steps seen from them, another vehicle?, title, unlocked, who is here, parts],
##   STEP [number, whose, fingerprint, bytes], INFO [title, unlocked, who is here],
##   EXTRAS [settings, links, changes seen from them]
## Guest to owner: JOIN [], AWAY [], BYE [] (or no), WANT [], CHANGE [its number, bytes],
##   EXTRA [its number, change]
enum What { INVITE, OUT, STATE, STEP, INFO, EXTRAS, JOIN, AWAY, BYE, WANT, CHANGE, EXTRA }

const PIECE := 32000                 # bytes sent at once ...
const PIECE_EVERY := 0.05            # ... and seconds between two pieces
const MOST_TOGETHER := 6_000_000     # bytes of one message
const LOOK_EVERY := 1.0 / 15.0
const ASK_AGAIN := 60.0              # seconds after somebody said no
const EXTRAS_EVERY := 0.1            # seconds: options and links are told at most this often
const MOST_SOUND := 4000             # bytes of voice in one message

var hud: Hud
var voice: Voice                     # its editor channel is used while others build along (EditorChat)
## Set by the editor: whether it is open, and where its camera is in the vehicle's frame.
var is_editing := false
var camera := Transform3D.IDENTITY

## As the owner: member -> {state ("invited", "here", "away"), seen (steps of theirs)}.
var guests := {}
var unlocked := false
## As a guest: {} or {host, state ("joining", "here", "away"), title, unlocked, here (members), design, number, pending, sent, …}.
var visit := {}
var invitations := {}                # member -> title
var editing := {}                    # members who have an editor open
var looks := {}                      # member -> {at (Transform3D), heard (seconds)}: who builds along, where their cameras are

var _own: VehicleDesign
var _number := 0                     # steps of the own vehicle
var _refused := {}                   # member -> when (seconds) they said no
var _queues := {}                    # member -> pieces still to be sent
var _coming := {}                    # member -> pieces of what they are sending
var _piece_in := 0.0
var _look_in := 0.0
var _since_look := 0.0
var _last_look := PackedByteArray()
var _tell_in := 0.0
var _keep_in := INF
var _line := []                      # the connection: [host, connected]
var _told_title := ""
var _extras_in := 0.0
var _extras_due := false             # the own vehicle's options or links changed since they were told


static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _exit_tree() -> void:
	if _keep_in != INF:
		VehicleLibrary.keep_current()


## In the editor, or over the world.
func _note(text: String) -> void:
	if is_editing:
		notice.emit(text)
	elif hud:
		hud.show_toast(text)


func is_possible() -> bool:
	return Net.is_online()


func is_visiting() -> bool:
	return not visit.is_empty() and visit.state == "here"


## Those who build at the same vehicle as this player right now.
func companions() -> Array[int]:
	var out: Array[int] = []
	if is_visiting():
		out.assign(visit.here)
		out.erase(Net.member)
	elif is_editing:
		out = _here()
	return out


# ------------------------------------------------------------------ the own vehicle

func _here() -> Array[int]:
	var out: Array[int] = []
	for who: int in guests:
		if guests[who].state == "here":
			out.append(who)
	return out


func _get_own() -> VehicleDesign:
	if _own == null:
		_own = VehicleLibrary.current()
		_own.stepped.connect(func(bytes: PackedByteArray) -> void: _tell_step(Net.member, bytes))
		_own.replaced.connect(_on_other_vehicle)
		_own.extras_changed.connect(func() -> void: _extras_due = true)
	return _own


func title_of_own() -> String:
	var title := _get_own().name
	return title if not title.is_empty() else "A new vehicle"


## Why this player can't be invited now, "" if they can.
func why_not_invite(who: int) -> String:
	if guests.has(who):
		return "Already invited"
	if not editing.has(who):
		return "Not at a vehicle editor"
	if _now() - float(_refused.get(who, -INF)) < ASK_AGAIN:
		return "Said no just now"
	return ""


func invite(who: int) -> void:
	if not why_not_invite(who).is_empty():
		return
	guests[who] = {"state": "invited", "seen": 0}
	_send(who, What.INVITE, [title_of_own()])
	changed.emit()


func remove(who: int) -> void:
	if guests.erase(who):
		_send(who, What.OUT)
		_tell_info()


func set_unlocked(on: bool) -> void:
	if unlocked != on:
		unlocked = on
		_tell_info()


func _info() -> Array:
	var here := _here()
	if is_editing and not is_visiting():
		here.append(Net.member)
	return [title_of_own(), unlocked, here]


func _tell_info() -> void:
	_told_title = title_of_own()
	for who in _here():
		_send(who, What.INFO, _info())
	changed.emit()


func _tell_state(who: int, another := false) -> void:
	_send(who, What.STATE, [_number, guests[who].seen, another] + _info() + [Vehicle.pack(_get_own().build.to_bytes())])
	_tell_extras(who)


func _tell_extras(who: int) -> void:
	var own := _get_own()
	_send(who, What.EXTRAS, [own.settings, own.links, guests[who].get("extras_seen", 0)])


func _tell_step(whose: int, bytes: PackedByteArray) -> void:
	_number += 1
	for who in _here():   # they know their own
		_send(who, What.STEP, [_number, whose, _get_own().build.get_fingerprint(), bytes if who != whose else PackedByteArray()])


## Loaded, or begun anew: the guests go along, but they may only watch again.
func _on_other_vehicle() -> void:
	_number += 1
	unlocked = false
	for who in _here():
		_tell_state(who, true)
	_told_title = title_of_own()
	changed.emit()


func _take_from_guest(from: int, what: What, said: Array) -> void:
	var guest: Dictionary = guests.get(from, {})
	if guest.is_empty():
		if what != What.BYE:
			_send(from, What.OUT)
		return
	match what:
		What.JOIN:
			var is_back: bool = guest.state == "away"
			guest.state = "here"
			_tell_state(from)
			_tell_info()
			_note("%s is building with you%s" % [Net.member_name(from), " again" if is_back else ""])
		What.AWAY:
			guest.state = "away"
			_tell_info()
		What.BYE:
			if guest.state == "invited":
				_refused[from] = _now()
				_note("%s doesn't want to build along now" % Net.member_name(from))
			else:
				_note("%s left your build" % Net.member_name(from))
			guests.erase(from)
			_tell_info()
		What.WANT:
			_tell_state(from)
		What.EXTRA:
			if guest.state != "here" or said.size() != 2 or not said[0] is int or not said[1] is Array or said[0] <= guest.get("extras_seen", 0):
				return
			guest.extras_seen = said[0]
			if unlocked:
				_get_own().apply_extra(said[1], true)
			_extras_due = true   # also when it was refused: they get the options as they are
		What.CHANGE:
			if guest.state != "here" or said.size() != 2 or not said[0] is int or not said[1] is PackedByteArray or said[0] != guest.seen + 1:
				return   # what is missing in between comes again after a WANT
			guest.seen += 1
			if not unlocked:
				_tell_state(from)
				return
			_get_own().take_step(said[1])
			_tell_step(from, said[1])
			if not is_editing or is_visiting():   # else the editor sees to it
				_keep_in = minf(_keep_in, 5.0)


# ------------------------------------------------------------------ at somebody else's

func join(host: int) -> void:
	if not visit.is_empty() and visit.host != host:
		leave()
	if visit.is_empty():
		if not invitations.has(host):
			return
		visit = {"host": host, "title": invitations[host], "unlocked": false, "here": [], "design": VehicleDesign.new(),
			"number": -1, "pending": [], "sent": 0, "want_in": INF, "put_again": false, "extras_pending": [], "extras_sent": 0}
		(visit.design as VehicleDesign).stepped.connect(_on_own_change)
		(visit.design as VehicleDesign).extra_set.connect(_on_own_extra)
	invitations.erase(host)
	visit.state = "joining"
	visit.want_in = 6.0
	_send(host, What.JOIN)
	changed.emit()


func refuse(host: int) -> void:
	if invitations.erase(host):
		_send(host, What.BYE)
		changed.emit()


## For good; stepping out of the editor only makes one "away".
func leave() -> void:
	if not visit.is_empty():
		_send(visit.host, What.BYE)
		_end_visit("")


func _end_visit(reason: String) -> void:
	if visit.is_empty():
		return
	visit = {}
	looks.clear()
	if not is_editing and not reason.is_empty():
		_note(reason)
	visit_ended.emit(reason)
	changed.emit()


func _on_own_change(bytes: PackedByteArray) -> void:
	visit.sent += 1
	visit.pending.append([visit.sent, bytes])
	_send(visit.host, What.CHANGE, [visit.sent, bytes])


func _on_own_extra(op: Array) -> void:
	visit.extras_sent += 1
	visit.extras_pending.append([visit.extras_sent, op])
	_send(visit.host, What.EXTRA, [visit.extras_sent, op])


func _take_extras(said: Array) -> void:
	if visit.state != "here" or said.size() != 3 or not said[0] is Dictionary or not said[1] is Dictionary or not said[2] is int:
		return
	var seen: int = said[2]
	visit.extras_pending = visit.extras_pending.filter(func(one: Array) -> bool: return one[0] > seen)
	var design: VehicleDesign = visit.design
	design.take_extras(said[0], said[1])
	for one: Array in visit.extras_pending:
		design.apply_extra(one[1], true)


func _want() -> void:
	if visit.want_in == INF:
		visit.want_in = 4.0   # and again, if nothing comes
		_send(visit.host, What.WANT)


func _take_from_host(what: What, said: Array) -> void:
	match what:
		What.OUT:
			_end_visit("%s has ended building together" % Net.member_name(visit.host) if visit.state != "joining" else "The invitation isn't there any more")
		What.INFO:
			if _take_info(said):
				changed.emit()
		What.STATE:
			_take_state(said)
		What.EXTRAS:
			_take_extras(said)
		What.STEP:
			if visit.state == "here" and said.size() == 4 and said[0] is int and said[1] is int and said[2] is int and said[3] is PackedByteArray:
				_take_step(said[0], said[1], said[2], said[3])


func _take_info(said: Array) -> bool:
	if said.size() != 3 or not said[0] is String or not said[1] is bool or not said[2] is Array or not said[2].all(func(who: Variant) -> bool: return who is int):
		return false
	var design: VehicleDesign = visit.design
	if visit.state == "here" and visit.unlocked != said[1]:
		_note("You can build now" if said[1] else "You can only watch now")
	visit.title = Storage.clean_name(said[0])
	visit.unlocked = said[1]
	visit.here = said[2]
	design.name = visit.title
	design.locked = not visit.unlocked
	return true


func _take_state(said: Array) -> void:
	if visit.state == "away" or said.size() != 7 or not said[0] is int or not said[1] is int or not said[2] is bool or not said[6] is PackedByteArray or not _take_info(said.slice(3, 6)):
		return
	var parts := Vehicle.unpack(said[6])
	var design: VehicleDesign = visit.design
	var first: bool = visit.state == "joining"
	if not (design.take_parts(parts) if first or said[2] else design.correct(parts)):
		_end_visit("This vehicle can't be read")
		return
	visit.number = said[0]
	visit.want_in = INF
	visit.pending = visit.pending.filter(func(one: Array) -> bool: return one[0] > said[1])
	if said[2]:   # they were meant for the vehicle before: only their numbers still count
		visit.pending = visit.pending.map(func(one: Array) -> Array: return [one[0], PackedByteArray()])
		visit.extras_pending = []
	for one: Array in visit.pending:   # they may not have arrived
		design.take_step(one[1])
		_send(visit.host, What.CHANGE, one)
	visit.state = "here"
	if first:
		visit_began.emit()
	changed.emit()


func _take_step(number: int, whose: int, fingerprint: int, bytes: PackedByteArray) -> void:
	if number <= visit.number:
		return
	if number != visit.number + 1:
		_want()
		return
	visit.number = number
	var pending: Array = visit.pending
	if whose == Net.member:
		if pending.is_empty():
			_want()
			return
		bytes = pending.pop_front()[1]
	var design: VehicleDesign = visit.design
	design.take_step(bytes)
	visit.put_again = not pending.is_empty()   # once for all that has come in this frame
	if pending.is_empty() and design.build.get_fingerprint() != fingerprint:
		_want()


# ------------------------------------------------------------------ the editors

## The editor was opened or closed.
func set_editing(on: bool) -> void:
	is_editing = on
	looks.clear()
	_tell_in = 0.0
	if not on and not visit.is_empty() and visit.state != "away":
		visit.state = "away"
		visit.want_in = INF
		_send(visit.host, What.AWAY)
	if not guests.is_empty():
		_tell_info()


func take_editing(from: int, data: PackedByteArray) -> bool:
	if data.size() != 1 or data[0] > 1:
		return false
	if editing.has(from) != (data[0] == 1):
		if data[0] == 1:
			editing[from] = true
		else:
			editing.erase(from)
		changed.emit()
	return true


func _tell_look() -> void:
	var to := companions()
	if to.is_empty():
		return
	var buffer := StreamPeerBuffer.new()
	buffer.put_u8(visit.host if is_visiting() else Net.member)
	for axis in 3:
		buffer.put_float(camera.origin[axis])
	var turn := camera.basis.get_euler()
	buffer.put_half(turn.x)
	buffer.put_half(turn.y)
	if buffer.data_array == _last_look and _since_look < 1.0:
		return
	_last_look = buffer.data_array
	_since_look = 0.0
	for who in to:
		Net.send_to(who, SharedWorld.Kind.BUILD_LOOK, _last_look, true)


func take_look(from: int, data: PackedByteArray) -> void:
	if data.size() != 17 or data[0] != (visit.host if is_visiting() else Net.member) or not companions().has(from):
		return
	var at := Vector3(data.decode_float(1), data.decode_float(5), data.decode_float(9))
	var turn := Vector2(data.decode_half(13), data.decode_half(15))
	if at.is_finite() and turn.is_finite() and at.length() < 1000.0:
		looks[from] = {"at": Transform3D(Basis.from_euler(Vector3(turn.x, turn.y, 0.0)), at), "heard": _now()}


# ------------------------------------------------------------------ talking while building together

## Those who build together have a chat and a voice channel of their own, which nobody else hears
## (SharedWorld Kind.BUILD_TALK: [0 a line of text / 1 sound, whose vehicle it is, bytes]).
func say(text: String) -> void:
	_talk_to_all(0, text.to_utf8_buffer(), false)


func talk(sound: PackedByteArray) -> void:
	_talk_to_all(1, sound, true)


func _talk_to_all(kind: int, bytes: PackedByteArray, fast: bool) -> void:
	var data := PackedByteArray([kind, _room()])
	data.append_array(bytes)
	for who in companions():
		Net.send_to(who, SharedWorld.Kind.BUILD_TALK, data, fast)


## Whose vehicle the ones here build at.
func _room() -> int:
	return visit.host if is_visiting() else Net.member


func take_talk(from: int, data: PackedByteArray) -> void:
	if data.size() < 3 or data[1] != _room() or not is_editing or not companions().has(from):
		return
	if data[0] == 0:
		var text := Chat.clean(data.slice(2).get_string_from_utf8())
		if not text.is_empty():
			said.emit(from, text)
	elif data[0] == 1 and data.size() <= 2 + MOST_SOUND:
		heard.emit(from, data.slice(2))


func player_left(who: int) -> void:
	for all: Dictionary in [editing, invitations, looks, _queues, _coming, _refused]:
		all.erase(who)
	if guests.erase(who):
		_tell_info()
	if not visit.is_empty() and visit.host == who:
		_end_visit("The player this vehicle belongs to has left" if Net.is_online() else "The connection has ended")
	changed.emit()


# ------------------------------------------------------------------ sending

func _send(who: int, what: What, said: Array = []) -> void:
	var bytes := var_to_bytes([what] + said)
	var queue: Array = _queues.get_or_add(who, [])
	var waits := not queue.is_empty()
	for from in range(0, bytes.size(), PIECE):
		var piece := PackedByteArray([1 if from + PIECE < bytes.size() else 0])   # more to come?
		piece.append_array(bytes.slice(from, from + PIECE))
		queue.append(piece)
	if not waits:
		Net.send_to(who, SharedWorld.Kind.BUILD, queue.pop_front())


func receive(from: int, data: PackedByteArray) -> void:
	if data.size() < 2:
		return
	var so_far: PackedByteArray = _coming.get(from, PackedByteArray())
	so_far.append_array(data.slice(1))
	if so_far.size() > MOST_TOGETHER:
		_coming.erase(from)
		return
	if data[0] == 1:
		_coming[from] = so_far
		return
	_coming.erase(from)
	var said: Variant = bytes_to_var(so_far) if so_far.size() >= 4 else null
	if not said is Array or said.is_empty() or not said[0] is int:
		return
	var what: int = said[0]
	said = said.slice(1)
	if what == What.INVITE:
		if said.size() == 1 and said[0] is String:
			invitations[from] = Storage.clean_name(said[0])
			changed.emit()
	elif what >= What.JOIN:
		_take_from_guest(from, what, said)
	elif not visit.is_empty() and visit.host == from:
		_take_from_host(what, said)
	elif what == What.OUT and invitations.erase(from):
		changed.emit()


## After the connection was broken anything may be missing.
func _check_line() -> void:
	var now := [Net.host_member, Net.role == Net.Role.HOST or Net.connected]
	if now == _line:
		return
	_line = now
	if not now[1]:
		return
	_queues.clear()
	_coming.clear()
	for who in _here():
		_tell_state(who)
	if not visit.is_empty():
		if visit.state == "here":
			visit.want_in = INF
			_want()
		elif visit.state == "joining":
			visit.want_in = 0.0


func _process(delta: float) -> void:
	_keep_in -= delta
	if _keep_in <= 0.0:
		_keep_in = INF
		VehicleLibrary.keep_current()
	if not Net.is_online():
		return
	_check_line()
	_piece_in -= delta
	if _piece_in <= 0.0:
		_piece_in = PIECE_EVERY
		for who: int in _queues:
			var queue: Array = _queues[who]
			if not queue.is_empty():
				Net.send_to(who, SharedWorld.Kind.BUILD, queue.pop_front())
	_tell_in -= delta
	if _tell_in <= 0.0:   # again and again, for those who have come since
		_tell_in = 5.0
		Net.send(SharedWorld.Kind.EDITING, PackedByteArray([1 if is_editing else 0]))
	_look_in -= delta
	_since_look += delta
	if _look_in <= 0.0:
		_look_in = LOOK_EVERY
		_tell_look()
	if not guests.is_empty() and title_of_own() != _told_title:
		_tell_info()
	_extras_in -= delta
	if _extras_due and _extras_in <= 0.0:
		_extras_due = false
		_extras_in = EXTRAS_EVERY
		for who in _here():
			_tell_extras(who)
	if not visit.is_empty():
		if visit.put_again:
			visit.put_again = false
			for one: Array in visit.pending:
				(visit.design as VehicleDesign).take_step(one[1])
		visit.want_in -= delta
		if visit.want_in <= 0.0:
			visit.want_in = 6.0
			_send(visit.host, What.JOIN if visit.state == "joining" else What.WANT)
	for who: int in looks.keys():
		if _now() - looks[who].heard > 2.5:
			looks.erase(who)
