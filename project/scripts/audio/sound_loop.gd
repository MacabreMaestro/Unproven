class_name SoundLoop
extends AudioStreamPlayer3D
## A sound of the world that goes on: wind, a river, a motor. Told every frame where it is and how
## strong (drive()), it swells and fades by itself and costs nothing while it can't be heard.

const SILENT := 0.0006     # less than this is not played
const SWELLS := 5.0        # 1/s: how quickly it follows

var sound := ""
var level := 0.0           # as it is now, 0..1
var swells := SWELLS

var _ear: WorldSounds
var _how: Array            # its line in SoundBook


## `follows`: how quickly it follows drive(), 1/s.
static func make(ear: WorldSounds, name: String, follows := SWELLS) -> SoundLoop:
	var out := SoundLoop.new()
	out.sound = name
	out.swells = follows
	out._ear = ear
	out._how = SoundBook.of(name)
	out.bus = out._how[SoundBook.BUS]
	WorldSounds.prepare(out)
	ear.add_child(out)
	return out


## `at`: in the scene; `strength`: 0 (silent) to 1 (as in SoundBook), more for louder.
func drive(at: Vector3, strength: float, delta: float, pitch := 1.0) -> void:
	level += (strength - level) * (1.0 - exp(-delta * swells))
	if strength <= 0.0 and level < SILENT:
		level = 0.0
	var heard := level > SILENT and _ear.reaches(_how, at)
	if not heard:
		if playing:
			stop()
		return
	if stream == null:
		stream = Sounds.stream(sound)
		if stream == null:
			return   # not computed yet
	pitch_scale = clampf(pitch, 0.05, 4.0)
	_ear.aim(self, _how, at, linear_to_db(level))
	if not playing:
		play(randf() * stream.get_length())
