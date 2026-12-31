class_name WorldSounds
extends Node3D
## Everything heard in the world. This is the ear: where it is, which way it faces, what shuts it in
## (walls, water). What makes the sounds are its four parts: NatureSounds (weather, water, animals),
## BodySounds (people), BushSounds (what goes through bushes) and VehicleSounds.
##
## Every sound comes from a place in the world. The engine puts it to the left or right; how loud and
## how dull it is with distance, and that it is quieter behind one's back, is worked out here (aim()),
## all from one line for each sound in SoundBook. Sounds that go on are SoundLoops; those that don't
## are played with play_at().
##
## Silent while the vehicle editor is open, while photo mode holds the world still, and until the
## world is on the screen. Purely local: nothing is sent to other players, since what makes the
## sounds (steps, strikes, joints) is the same everywhere.

const MOST := 48                 # short sounds at once
const ABSORBED := 0.045          # dB per metre lost above ABSORBED_FROM, by the air
const ABSORBED_FROM := 3200.0    # Hz
const DULLER_BEHIND := 0.45      # of the dB lost behind one's back, as much again up there
const AGAIN := 0.045             # s: the same sound at the same place again so soon is one sound, not two
const PANS := 1.5                # how far to the side things sound (times the engine's 0.5)
const LOOKS := 24.0              # metres: walls further off than this don't shut anything in
const LOOKS_A_FRAME := 2

@export var world: Node3D        # its scene (world.gd)
@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var weather: Weather
@export var weather_effects: WeatherEffects
@export var view: WorldView
@export var vehicles: Vehicles
@export var shared: SharedWorld
@export var photo_mode: PhotoMode
@export var vehicle_editor: VehicleEditor
@export var icebergs: IcebergField

## The ear, this frame.
var ear := Vector3.ZERO
var ahead := Vector3.FORWARD
var under_water := false
## 0 outdoors .. 1 shut in on every side; and how far the walls are, in metres.
var shut_in := 0.0
var walls_at := LOOKS
## What is overhead within LOOKS: {position, body_id}, {} for the sky.
var roof := {}
## 0 (nothing of the world is heard) .. 1.
var presence := 0.0

var nature := NatureSounds.new()
var bodies := BodySounds.new()
var bushes := BushSounds.new()
var machines := VehicleSounds.new()

var _ways := PackedVector3Array()    # looked along for walls: x and z on the map, y up
var _open := PackedFloat32Array()    # for each, metres until something is in the way
var _look_next := 0
var _players: Array[AudioStreamPlayer3D] = []
var _shots: Array[Dictionary] = []   # being played: {node, name, at, db}
var _free: Array[AudioStreamPlayer3D] = []


func _ready() -> void:
	process_priority = 120   # after the cameras, the scene's origin and the vehicles have moved
	_ways.append(Vector3.UP)
	for i in 5:
		_ways.append(Vector3(cos(i * TAU / 5.0), 1.1, sin(i * TAU / 5.0)).normalized())
	for i in 8:
		_ways.append(Vector3(cos((i + 0.5) * TAU / 8.0), 0.12, sin((i + 0.5) * TAU / 8.0)).normalized())
	_open.resize(_ways.size())
	_open.fill(LOOKS)
	for i in MOST:
		var node := AudioStreamPlayer3D.new()
		prepare(node)
		add_child(node)
		_players.append(node)
	_free = _players.duplicate()
	for part: Node in [nature, bodies, bushes, machines]:
		part.set(&"sounds", self)
		add_child(part)


func _exit_tree() -> void:
	Sounds.clear_effects()


## Settings of a player in the world that never change.
static func prepare(node: AudioStreamPlayer3D) -> void:
	node.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED   # aim() does it
	node.attenuation_filter_cutoff_hz = ABSORBED_FROM
	node.panning_strength = PANS
	node.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED   # the scene's origin jumps
	node.max_db = 6.0


# ------------------------------------------------------------------ how it is heard

## 0 for what lies ahead .. 1 for what is behind one's back. Close by there is no behind.
func behind(at: Vector3) -> float:
	var way := at - ear
	var away := way.length()
	if away < 0.05:
		return 0.0
	return smoothstep(0.45, -0.75, ahead.dot(way / away)) * smoothstep(0.4, 2.0, away)


## `how`: a sound's line in SoundBook.
func reaches(how: Array, at: Vector3) -> bool:
	var reach: float = how[SoundBook.REACH]
	return presence > 0.001 and (reach <= 0.0 or ear.distance_to(at) < reach)


## Sets a player up for a sound at a place: how loud, how dull. `db`: added to the sound's own.
func aim(node: AudioStreamPlayer3D, how: Array, at: Vector3, db: float) -> void:
	var away := ear.distance_to(at)
	var back := behind(at) * float(how[SoundBook.BEHIND])
	var loud := float(how[SoundBook.DB]) + db + back + linear_to_db(maxf(presence, 0.0001))
	loud -= 20.0 * log(maxf(away / float(how[SoundBook.NEAR]), 1.0)) / log(10.0)
	var reach := float(how[SoundBook.REACH])
	if reach > 0.0:   # fades out over the last third, instead of ending
		loud += linear_to_db(maxf(1.0 - smoothstep(reach * 0.66, reach, away), 0.0001))
	node.global_position = at if away > 0.05 else ear + ahead * 0.05
	node.volume_db = clampf(loud, -80.0, 6.0)
	# The air takes the high tones. The engine applies attenuation_filter_db the more the quieter a
	# sound is; divided by that, it is what is wanted here whatever its loudness.
	var dull := clampf(away * ABSORBED, 0.0, 30.0) - back * DULLER_BEHIND
	var share := 1.0 - minf(1.0, db_to_linear(node.volume_db))
	node.attenuation_filter_db = -minf(dull / share, 60.0) if share > 0.05 else 0.0


## Plays a sound once at a place in the scene. `db`: louder or quieter than SoundBook has it.
## Returns whether it can be heard.
func play_at(name: String, at: Vector3, db := 0.0, pitch := 1.0) -> bool:
	var how := SoundBook.of(name)
	if presence < 0.05 or not reaches(how, at) or not is_finite(db):
		return false
	var now := Time.get_ticks_msec() * 0.001
	for shot in _shots:
		if shot.name == name and now - float(shot.since) < AGAIN and (shot.at as Vector3).distance_squared_to(at) < 0.25:
			shot.db = maxf(shot.db, db)   # aimed anew every frame
			return true
	var sound := Sounds.stream(name)
	if sound == null:
		return false
	var node: AudioStreamPlayer3D
	if _free.is_empty():   # the quietest makes way
		var least := 0
		for i in _shots.size():
			if _shots[i].node.volume_db < _shots[least].node.volume_db:
				least = i
		node = _shots[least].node
		_shots.remove_at(least)
	else:
		node = _free.pop_back()
	node.stream = sound
	node.bus = how[SoundBook.BUS]
	node.pitch_scale = clampf(pitch, 0.1, 4.0)
	aim(node, how, at, db)
	node.play()
	_shots.append({"node": node, "name": name, "how": how, "at": at, "db": db, "since": now})
	return true


## How many short sounds are being played, and how many that go on (F2, tests).
func count() -> Vector2i:
	var loops := 0
	for node in find_children("*", "SoundLoop", true, false):
		loops += int((node as SoundLoop).playing)
	return Vector2i(_shots.size(), loops)


## How open it is towards a way (x and z on the map), 0..1: a wall to windward keeps the wind off.
func open_towards(way: Vector2) -> float:
	var total := 0.0
	var sum := 0.0
	for i in _ways.size():
		var along := Vector2(_ways[i].x, _ways[i].z).dot(way)
		var weight := maxf(0.12, along)
		total += weight
		sum += weight * smoothstep(1.0, LOOKS, _open[i])
	return sum / total


# ------------------------------------------------------------------ every frame

func _process(passed: float) -> void:
	# The engine takes over where sounds are at its physics steps: more often is of no use.
	_since += passed
	if _since < 1.0 / 75.0:
		return
	var delta := minf(_since, 0.25)
	_since = 0.0
	var camera := get_viewport().get_camera_3d()
	if camera == null or not world.is_loaded():
		return
	var started := PerfStats.begin()
	var editing := vehicle_editor.is_open()
	Sounds.hushed = editing
	var still := editing or photo_mode.frozen
	presence = move_toward(presence, 0.0 if still or Game.is_transitioning() else 1.0, delta * (3.0 if still else 1.2))
	ear = camera.global_position
	ahead = -camera.global_basis.z
	under_water = view.underwater
	_look_for_walls()
	_muffle(delta)
	if not still:
		nature.update(delta)
		bodies.update(delta)
		bushes.update(delta)
		machines.update(delta)
	else:
		_quiet_loops(delta)
	_follow_shots()
	PerfStats.end(&"Sounds", started)
	if PerfStats.enabled:
		var playing := count()
		PerfStats.count(&"Sounds", &"playing", playing.x + playing.y)


## While the world stands still, what goes on in it fades with `presence` and then stops.
func _quiet_loops(delta: float) -> void:
	for node in find_children("*", "SoundLoop", true, false):
		var loop := node as SoundLoop
		loop.drive(loop.global_position, 0.0, delta, loop.pitch_scale)


## Short sounds stay where they are in the world while one turns and walks.
func _follow_shots() -> void:
	var still: Array[Dictionary] = []
	for shot in _shots:
		var node: AudioStreamPlayer3D = shot.node
		if node.playing and presence > 0.001:
			aim(node, shot.how, shot.at, shot.db)
			still.append(shot)
		else:
			node.stop()
			_free.append(node)
	_shots = still


## Whether a vehicle editor stands at a place.
func editor_near(at: Vector3) -> bool:
	var stations: EditorStations = world.editor_stations
	for i in stations.count():
		if stations.position_of(i).distance_to(at) < EditorStations.SIZE:
			return true
	return false


## A few looks each frame, in turn: up, slanting up and to every side.
func _look_for_walls() -> void:
	var upright := physics_world.get_upright(ear)
	for n in LOOKS_A_FRAME:
		var i := _look_next
		_look_next = (_look_next + 1) % _ways.size()
		var hit := physics_world.raycast(ear, ear + upright * _ways[i] * LOOKS)
		_open[i] = float(hit.distance) if hit.hit else LOOKS
		if i == 0:
			roof = hit if hit.hit else {}
	var shut := 0.0
	var near := 0.0
	for i in _open.size():
		shut += 1.0 - smoothstep(1.0, LOOKS, _open[i])
		near += _open[i]
	# A hill or a wall to one side shuts nothing in: only what surrounds one does.
	shut_in = smoothstep(0.45, 0.92, shut / _open.size())
	walls_at = near / _open.size()


var _since := 0.0          # s since the last update
var _muffled := 20000.0
var _water := 0.0

func _muffle(delta: float) -> void:
	_water = move_toward(_water, 1.0 if under_water else 0.0, delta * 6.0)
	# Walls keep the high tones out first; under water nearly all of them stay above.
	var outside := 20000.0 * pow(520.0 / 20000.0, shut_in)
	_muffled = lerpf(_muffled, outside, 1.0 - exp(-delta * 6.0))
	Sounds.set_muffled(&"Outside", minf(_muffled, 20000.0 * pow(300.0 / 20000.0, _water)))
	for bus: StringName in [&"Vehicles", &"SFX"]:
		Sounds.set_muffled(bus, 20000.0 * pow(850.0 / 20000.0, _water))
	Sounds.set_room(shut_in * (1.0 - _water), smoothstep(1.5, 14.0, walls_at))


## The scene's origin moved.
func shift(move: Transform3D) -> void:
	for shot in _shots:
		shot.at = move * (shot.at as Vector3)
	bodies.shift(move)
	machines.shift(move)
