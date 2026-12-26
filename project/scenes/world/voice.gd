class_name Voice
extends Node
## Voice chat with the players nearby (Chat.LOCAL_RADIUS): push to talk ("voice_talk", T). The
## microphone is open only while the key is held (and a moment after), and only in a shared world
## with voice chat on (Settings "multiplayer", "voice_chat").
##
## What the microphone hears is taken from a muted bus ("Microphone", made here) by an
## AudioEffectCapture, made mono, brought down to RATE samples a second and each sample to one byte
## (mu-law), and sent every PACKET seconds: 16 kB a second while talking. The host passes it only to
## the players near the one who talks (SharedWorld). Each other player has a sound in the scene at
## their head that plays what comes (AudioStreamGenerator, bus "Voice"); their name tag shows a
## speaker meanwhile.
##
## In a vehicle editor shared with others (SharedBuild) there is a voice channel of its own:
## "editor_talk" (`, held) talks to those who build along, wherever they are, and only they hear it.

const RATE := 16000                # samples a second, sent
const PACKET := 0.04               # seconds of sound in one message
const AHEAD := 0.1                 # seconds of silence before what comes after a pause: room for late messages
const TAIL := 0.2                  # seconds the microphone stays open after the key is let go
const TALKING_FOR := 0.35          # seconds after the last sound that a player still counts as talking
const MOST_BYTES_PER_SECOND := 24000   # host: more from one player is dropped
const MIC_BUS := &"Microphone"
const OUT_BUS := &"Voice"

var player: Player
var shared: SharedWorld
## Set by the vehicle editor while others build along: the editor channel (SharedBuild.talk).
var building: SharedBuild

var _capture: AudioEffectCapture
var _mic: AudioStreamPlayer
var _open := false
var _close_in := 0.0
var _step := 3.0                   # samples of the mix for one sent
var _taken := 0.0                  # of those, gathered for the next one
var _sum := 0.0
var _out := PackedByteArray()
var _silent_for := 0.0             # seconds the open microphone gave nothing
var _told_silent := false
var _voices := {}                  # member -> {node: AudioStreamPlayer3D, playback, last: seconds}
var _editor_voices := {}           # the same in the editor channel, not placed in the scene
var _budgets := {}                 # host: member -> [second, bytes]
static var _decoded := PackedFloat32Array()


func _ready() -> void:
	_step = AudioServer.get_mix_rate() / RATE
	if _decoded.is_empty():
		_decoded.resize(256)
		for i in 256:
			_decoded[i] = decode(i)


func _exit_tree() -> void:
	_close_mic()


## Talking now (this player).
func is_talking() -> bool:
	return _open and _close_in <= 0.0


static func is_on() -> bool:
	return bool(Settings.get_value("multiplayer", "voice_chat"))


# ------------------------------------------------------------------ talking

func _process(delta: float) -> void:
	var held := Input.is_action_pressed(&"editor_talk", true) and get_viewport().gui_get_focus_owner() == null if building \
		else player != null and player.active and Input.is_action_pressed(&"voice_talk")
	var wants := Net.is_online() and is_on() and player != null and Game.state == Game.State.IN_GAME \
		and not Game.is_transitioning() and held
	if wants:
		_close_in = 0.0
		if not _open:
			_open_mic()
	elif _open:
		if _close_in <= 0.0:
			_close_in = TAIL
		_close_in -= delta
		if _close_in <= 0.0:
			_close_mic()
	if _open:
		_listen(delta)
	_hush()


func _open_mic() -> void:
	if _capture == null:
		var bus := AudioServer.get_bus_index(MIC_BUS)
		if bus < 0:
			AudioServer.add_bus()
			bus = AudioServer.bus_count - 1
			AudioServer.set_bus_name(bus, MIC_BUS)
			AudioServer.set_bus_mute(bus, true)   # heard by nobody here; the capture still gets it
			var capture := AudioEffectCapture.new()
			capture.buffer_length = 0.5
			AudioServer.add_bus_effect(bus, capture)
		_capture = AudioServer.get_bus_effect(bus, 0) as AudioEffectCapture
		_mic = AudioStreamPlayer.new()
		_mic.stream = AudioStreamMicrophone.new()
		_mic.bus = MIC_BUS
		add_child(_mic)
	_capture.clear_buffer()
	_mic.play()
	_open = true
	_close_in = 0.0
	_silent_for = 0.0
	_out.clear()


func _close_mic() -> void:
	if _mic:
		_mic.stop()
	_open = false
	if _out.size() > 0:
		_send()


## What the microphone heard since the last frame, on its way.
func _listen(delta: float) -> void:
	var frames := _capture.get_frames_available()
	if frames == 0:
		_silent_for += delta
		if _silent_for > 1.5 and not _told_silent:
			_told_silent = true
			Net.notice.emit("No sound comes from the microphone. Check that one is connected and that the game may use it (Windows privacy settings).")
		return
	_silent_for = 0.0
	feed(_capture.get_buffer(frames))


## Sound at the mix rate (stereo frames), to be sent. Also for tests.
func feed(frames: PackedVector2Array) -> void:
	if player and player.rig() and not frames.is_empty():   # their own mouth moves with it (third person)
		var power := 0.0
		for frame in frames:
			power += frame.x * frame.x
		player.rig().hear(sqrt(power / frames.size()))
	for frame in frames:
		_sum += (frame.x + frame.y) * 0.5
		_taken += 1.0
		if _taken >= _step:
			_out.append(encode(_sum / _taken))
			_taken -= _step
			_sum = 0.0
			if _out.size() >= int(RATE * PACKET):
				_send()


func _send() -> void:
	if building:
		building.talk(_out)
	elif shared:
		shared.talk(_out)
	_out = PackedByteArray()


## Mu-law: a sample -1..1 as one byte, finer for quiet sounds.
static func encode(sample: float) -> int:
	var x := clampf(sample, -1.0, 1.0)
	var y := signf(x) * log(1.0 + 255.0 * absf(x)) / log(256.0)
	return clampi(roundi((y + 1.0) * 127.5), 0, 255)


static func decode(byte: int) -> float:
	var y := byte / 127.5 - 1.0
	return signf(y) * (pow(256.0, absf(y)) - 1.0) / 255.0


# ------------------------------------------------------------------ hearing

## Sound from `from` (SharedWorld Kind.VOICE).
func take(from: int, data: PackedByteArray) -> void:
	var other := shared.get_other(from) if shared else null
	if other == null or not is_on() or data.is_empty() or not other.is_known() or player == null \
			or other.feet.distance_to(player.feet_position()) > Chat.LOCAL_RADIUS:
		return
	var voice: Dictionary = _voices.get(from, {})
	if voice.is_empty() or not is_instance_valid(voice.node):
		var node := AudioStreamPlayer3D.new()
		var stream := AudioStreamGenerator.new()
		stream.mix_rate = RATE
		stream.buffer_length = 1.0
		node.stream = stream
		node.bus = OUT_BUS if AudioServer.get_bus_index(OUT_BUS) >= 0 else &"Master"
		node.unit_size = 8.0
		node.max_distance = Chat.LOCAL_RADIUS
		node.position.y = Player.EYE_HEIGHT
		other.add_child(node)
		node.play()
		voice = {"node": node, "playback": node.get_stream_playback(), "last": -INF, "rig": other.rig()}
		_voices[from] = voice
	other.talking = true
	_play(voice, data)


## Sound from `from` in the editor channel (SharedBuild.heard): heard as it is, wherever they are.
func take_editor(from: int, data: PackedByteArray) -> void:
	if not is_on() or data.is_empty():
		return
	var voice: Dictionary = _editor_voices.get(from, {})
	if voice.is_empty() or not is_instance_valid(voice.node):
		var node := AudioStreamPlayer.new()
		var stream := AudioStreamGenerator.new()
		stream.mix_rate = RATE
		stream.buffer_length = 1.0
		node.stream = stream
		node.bus = OUT_BUS if AudioServer.get_bus_index(OUT_BUS) >= 0 else &"Master"
		add_child(node)
		node.play()
		voice = {"node": node, "playback": node.get_stream_playback(), "last": -INF}
		_editor_voices[from] = voice
	_play(voice, data)


## Whether `who` talks in the editor channel now.
func is_talking_in_editor(who: int) -> bool:
	return _editor_voices.has(who) and Time.get_ticks_msec() / 1000.0 - float(_editor_voices[who].last) < TALKING_FOR


func _play(voice: Dictionary, data: PackedByteArray) -> void:
	var playback: AudioStreamGeneratorPlayback = voice.playback
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(voice.last) > TALKING_FOR:   # after a pause: a little silence first
		var room := mini(playback.get_frames_available(), int(RATE * AHEAD))
		for i in room:
			playback.push_frame(Vector2.ZERO)
	voice.last = now
	var frames := PackedVector2Array()
	frames.resize(mini(data.size(), playback.get_frames_available()))
	var power := 0.0
	for i in frames.size():
		var sample := _decoded[data[i]]
		frames[i] = Vector2(sample, sample)
		power += sample * sample
	playback.push_buffer(frames)
	if voice.has("rig") and is_instance_valid(voice.rig) and not frames.is_empty():
		(voice.rig as CharacterRig).hear(sqrt(power / frames.size()))


## Those who stopped talking.
func _hush() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for who: int in _voices.keys():
		var voice: Dictionary = _voices[who]
		if not is_instance_valid(voice.node):
			_voices.erase(who)
			continue
		var other := shared.get_other(who) if shared else null
		if other and now - float(voice.last) > TALKING_FOR:
			other.talking = false


## Host: whether this much more from a player fits in what they may send.
func may_pass(who: int, size: int) -> bool:
	var second := Time.get_ticks_msec() / 1000
	var budget: Array = _budgets.get(who, [second, 0])
	if budget[0] != second:
		budget = [second, 0]
	budget[1] += size
	_budgets[who] = budget
	return budget[1] <= MOST_BYTES_PER_SECOND


func player_left(who: int) -> void:
	_voices.erase(who)
	if _editor_voices.has(who):
		if is_instance_valid(_editor_voices[who].node):
			(_editor_voices[who].node as Node).queue_free()
		_editor_voices.erase(who)
	_budgets.erase(who)
