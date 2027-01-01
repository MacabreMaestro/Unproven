class_name DriveSounds
extends RefCounted
## What the drivetrain of one vehicle sounds like (VehicleSounds): each engine at the pitch of its
## strokes, louder the more cylinders it has and the harder it works; the gears and shafts behind it;
## and shift; and the wheels, that roll over the ground or slide on it, each kind of ground its own way.

const RUNS := 0.2                # of its idle speed: slower than this it is off
const MUFFLED := 0.35            # how much quieter an engine is with exhaust manifolds on all its cylinders
const LOW_FIRES := 20.0          # strokes a second in "engine_low" ...
const HIGH_FIRES := 90.0         # ... and in "engine_high" and "engine_roar"
const MOST_ENGINES := 6          # of one vehicle that are heard, the first
const SLIDES := 0.7              # m/s: less is what tires always do
const FOLLOWS := 12.0            # 1/s

var rolls := false               # on its wheels: nothing of it drags over the ground

var _sounds: WorldSounds
var _vehicle: Vehicle
var _drive: VehicleDrive
var _on: Array[bool] = []        # each engine
var _gears: PackedInt32Array     # each gearbox
var _low := false                # a transfer case in its low range
var _loops := {}                 # name, or name and engine -> SoundLoop


func _init(sounds: WorldSounds, vehicle: Vehicle) -> void:
	_sounds = sounds
	_vehicle = vehicle
	_drive = vehicle.machines
	for i in mini(_drive.engine_count(), MOST_ENGINES):
		_on.append(_runs(i))   # it ran before one came near
	_gears = _gears_now()
	_low = _drive.is_low()


func hush() -> void:
	for loop: SoundLoop in _loops.values():
		loop.queue_free()
	_loops.clear()
	for i in _on.size():
		_on[i] = _runs(i)
	_gears = _gears_now()
	_low = _drive.is_low()


func update(delta: float) -> void:
	for i in _on.size():
		_engine(i, delta)
	var ground := _drive.on_ground()
	rolls = ground.on > 0
	var speed: float = ground.speed
	var slip: float = ground.slip
	var loud := smoothstep(0.3, 16.0, speed) * 1.1
	var pitch := lerpf(0.6, 1.25, smoothstep(0.0, 25.0, speed))
	_run("wheels_roll", ground.at, loud * sqrt(clampf(1.0 - ground.hard - ground.loose, 0.0, 1.0)), delta, pitch)
	_run("wheels_rock", ground.at, loud * sqrt(clampf(ground.hard, 0.0, 1.0)), delta, pitch)
	_run("wheels_loose", ground.at, loud * sqrt(clampf(ground.loose, 0.0, 1.0)), delta, pitch)
	var slides := smoothstep(SLIDES, 7.0, slip)
	var tears := lerpf(0.8, 1.15, smoothstep(SLIDES, 12.0, slip))
	_run("wheels_slip", ground.slip_at, slides * sqrt(clampf(1.0 - ground.slip_hard, 0.0, 1.0)), delta, tears)
	_run("wheels_squeal", ground.slip_at, slides * sqrt(clampf(ground.slip_hard, 0.0, 1.0)), delta, tears)
	_shifts()
	if not _on.is_empty():
		var works := 0.0
		for i in _on.size():
			works = maxf(works, _drive.load_of(i) if _on[i] else 0.0)
		var boxes: Array = _drive.info.gearboxes
		var from: Vector3i = boxes[0].at if not boxes.is_empty() else _drive.info.engines[0].sections[0]
		var at := _vehicle.body_frame(_drive.info.engines[0].body) * ((Vector3(from) + Vector3(0.5, 0.5, 0.5)) * VehicleDesign.GRID)
		var pace := absf(_drive.speed())
		_run("driveline", at, smoothstep(0.4, 14.0, pace) * lerpf(0.45, 1.0, works), delta, clampf(pace / 16.0, 0.12, 2.0))


## The gears as they go in, of gearboxes that turn: those without steps only as they turn round.
func _shifts() -> void:
	var now := _gears_now()
	var low := _drive.is_low()
	var turns := _on.has(true)
	for i in now.size():
		if turns and now[i] != _gears[i]:
			_shift(_drive.info.gearboxes[i].at, float(_drive.info.gearboxes[i].takes))
	if turns and low != _low:
		_shift(_drive.info.transfers[0].at, 6000.0)
	_gears = now
	_low = low


func _shift(at: Vector3i, takes: float) -> void:
	var size := clampf(log(maxf(takes, 600.0) / 600.0) / log(50.0), 0.0, 1.0)   # 600 N m small, 30,000 large
	_sounds.play_at("gear_change", _vehicle.body_frame(_drive.info.engines[0].body) * ((Vector3(at) + Vector3(0.5, 0.5, 0.5)) * VehicleDesign.GRID),
		lerpf(-3.0, 4.0, size), lerpf(1.1, 0.7, size))


func _gears_now() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in (_drive.info.gearboxes as Array).size():
		out.append(_drive.gear(i))
	return out


func _runs(i: int) -> bool:
	return _drive.rpm(i) > RUNS * float(_drive.info.engines[i].idle)


func _engine(i: int, delta: float) -> void:
	var engine: Dictionary = _drive.info.engines[i]
	var at := _vehicle.body_frame(engine.body) * (engine.middle as Vector3)
	var rpm := _drive.rpm(i)
	var size := clampf(sqrt(float(engine.litres) / 4.5), 0.45, 1.7)
	var idle := float(engine.idle)
	if _runs(i) != _on[i]:
		_on[i] = not _on[i]
		_sounds.play_at("engine_start" if _on[i] else "engine_stop", at, linear_to_db(size), clampf(1.25 - 0.2 * size, 0.85, 1.15))
	var works := _drive.load_of(i)
	var fires := rpm / 60.0 * float(engine.cylinders) * 0.5   # each cylinder every second turn
	var loud := smoothstep(RUNS * idle, 0.75 * idle, rpm) * size * (1.0 - MUFFLED * float(engine.served[3]) / float(engine.cylinders)) * lerpf(0.4, 1.0, clampf(rpm / float(engine.limit), 0.0, 1.0)) * lerpf(0.6, 1.0, works) if _on[i] else 0.0
	var high := smoothstep(28.0, 60.0, fires)
	_run("engine_low", at, loud * sqrt(1.0 - high), delta, fires / LOW_FIRES, i)
	_run("engine_high", at, loud * sqrt(high), delta, fires / HIGH_FIRES, i)
	_run("engine_roar", at, loud * works * works, delta, clampf(fires / HIGH_FIRES, 0.35, 3.0), i)


## Drives a loop, made when it is first heard and put away once it is silent.
func _run(name: String, at: Vector3, strength: float, delta: float, pitch: float, engine := 0) -> void:
	var key := "%s %d" % [name, engine]
	var loop: SoundLoop = _loops.get(key)
	if loop == null:
		if strength <= 0.0:
			return
		loop = SoundLoop.make(_sounds, name, FOLLOWS)
		_loops[key] = loop
	loop.drive(at, strength, delta, pitch)
	if strength <= 0.0 and not loop.playing:
		loop.queue_free()
		_loops.erase(key)
