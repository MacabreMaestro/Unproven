class_name BushSounds
extends Node
## Bushes, ferns and undergrowth that something goes through: people and vehicles, one's own and
## everyone else's, whatever pushes them aside (WorldView). Leaves crackle and branches bend for as long as
## it moves among them, louder the faster and the larger it is, and die away as soon as it is out of
## them or stands still. Now and then a branch gives. In water nothing is heard, whatever grows there.

const HEARD_WITHIN := 60.0       # metres from the ear
const MOST := 6                  # things at once, the nearest
const LOOK_EVERY := 0.12         # s between two looks at which bushes something is in
const REACHES := 0.42            # how far out a bush's branches reach, as a share of its height
const FOLLOWS := 9.0             # 1/s: how quickly the sound does (gone within a third of a second)
const SNAP_EVERY := 4.5          # metres through bushes between two snaps, about
const SAME := 3.0                # metres a thing may have moved between two frames and still be it, over its radius

class Mover:
	var at := Vector2.ZERO       # on the map
	var radius := 0.0
	var speed := 0.0             # m/s, smoothed
	var inside := 0.0            # how deep in bushes, 0..1
	var look_in := 0.0
	var to_snap := SNAP_EVERY
	var here := true             # seen this frame
	var loop: SoundLoop

var sounds: WorldSounds

var _movers: Array[Mover] = []


func update(delta: float) -> void:
	for mover in _movers:
		mover.here = false
	if not sounds.under_water and sounds.view.altitude_above_ground < HEARD_WITHIN:
		var found := sounds.physics_world.get_moving(sounds.ear, HEARD_WITHIN, MOST)
		for other in sounds.view.other_movers:
			if found.size() < MOST * 2 and Vector3(other.x, other.y, other.z).distance_to(sounds.ear) < HEARD_WITHIN:
				found.append(other)
		for sphere in found:
			_follow(Vector3(sphere.x, sphere.y, sphere.z), sphere.w, delta)
	for i in range(_movers.size() - 1, -1, -1):
		var mover := _movers[i]
		if mover.here:
			continue
		if mover.loop != null and mover.loop.level > 0.0:   # it fades, wherever it went
			mover.loop.drive(mover.loop.global_position, 0.0, delta, mover.loop.pitch_scale)
			continue
		if mover.loop != null:
			mover.loop.queue_free()
		_movers.remove_at(i)


func _follow(at: Vector3, radius: float, delta: float) -> void:
	var physics := sounds.physics_world
	var place := physics.to_world(at)
	var flat := Vector2(place[0], place[2])
	var mover: Mover = null
	for one in _movers:
		if not one.here and absf(one.radius - radius) < 0.5 and one.at.distance_to(flat) < SAME + radius and (mover == null or one.at.distance_to(flat) < mover.at.distance_to(flat)):
			mover = one
	if mover == null:
		mover = Mover.new()
		mover.at = flat
		_movers.append(mover)
	mover.here = true
	mover.radius = radius
	var moved := mover.at.distance_to(flat)
	mover.at = flat
	mover.speed = lerpf(mover.speed, moved / maxf(delta, 0.0001), 1.0 - exp(-delta * 14.0))
	mover.look_in -= delta
	if mover.look_in <= 0.0:
		mover.look_in = LOOK_EVERY
		var wet := physics.get_water_level(at) > place[1] - radius * 0.5
		mover.inside = _inside(place, radius) if mover.speed > 0.15 and not wet else 0.0
	var pace := smoothstep(0.2, 5.0, mover.speed)
	var strength := mover.inside * pow(pace, 0.6) * lerpf(0.75, 1.5, smoothstep(0.3, 3.0, radius))
	if mover.loop == null:
		if strength <= 0.0:
			return
		mover.loop = SoundLoop.make(sounds, "bush", FOLLOWS)
	mover.loop.drive(at, strength, delta, lerpf(0.85, 1.2, pace) * lerpf(1.0, 0.85, smoothstep(0.5, 3.0, radius)))
	if mover.inside > 0.2:
		mover.to_snap -= moved
		if mover.to_snap <= 0.0:
			mover.to_snap = SNAP_EVERY * randf_range(0.5, 2.0) * lerpf(1.0, 2.5, smoothstep(5.0, 25.0, mover.speed))
			sounds.play_at("twig", at, lerpf(-9.0, 2.0, pace) + 3.0 * smoothstep(0.5, 3.0, radius), randf_range(0.85, 1.2))


## How much of the bushes at a place something this wide is in, 0..1.
func _inside(place: PackedFloat64Array, radius: float) -> float:
	var surface := sounds.view.surface()
	if surface == null:
		return 0.0
	var found := surface.get_bushes(place[0], place[2], radius + 2.5)
	var most := 0.0
	for i in range(0, found.size(), 4):
		var tall := found[i + 3]
		if place[1] - radius > found[i + 1] + tall:
			continue   # over it
		var away := Vector2(found[i] - place[0], found[i + 2] - place[2]).length()
		var reach := radius + tall * REACHES
		most = maxf(most, (1.0 - smoothstep(reach * 0.7, reach, away)) * lerpf(0.55, 1.0, smoothstep(0.6, 1.8, tall)))
	return most
