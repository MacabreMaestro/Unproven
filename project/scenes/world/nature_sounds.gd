class_name NatureSounds
extends Node
## What the weather, the water and the animals sound like, each from where it really is:
##
##   wind       from where it blows; keener in a gale. None behind walls on that side, none indoors.
##   rain       on the ground, on water, in the leaves, and on the roof one stands under.
##   thunder    from its strike, as late as sound takes to get here: near a crack, far off a roll.
##   the sea    waves break where and when the drawn ones reach the shore; beyond them the surf's
##              roar. Heard facing it; with one's back to it hardly at all.
##   rivers     from their nearest bank, a brook or white water by how steeply they fall; lakes lap.
##   woods      leaves in the wind, birds by day and an owl by night, in trees that are there: a chirp
##              now and then from lonely trees, songs in the woods, strange calls in rainforest.
##   and        crickets, frogs, gulls, volcanoes, ice under strain, the quiet under water.
##
## The water's edge is looked for on another thread (UnpWorldSurface.get_waterside()).

const SOUND_SPEED := 343.0       # m/s
const SHORE_REACH := 2200.0      # metres within which water's edges are looked for
const SHORE_WAYS := 32
const SHORE_AGAIN := 12.0        # s: at least this often while moving
const BREAKERS := 6              # places on the shore where waves break, the nearest
const BREAKS_WITHIN := 260.0     # metres
const WAVE_FROM := 11.0          # metres out from the edge where a coming wave is seen
const WOODS_AGAIN := 1.5         # s between two looks for trees
const WOODS_REACH := 70.0
const WOODS_FROM := 9            # trees within that: from here on birds sing and owls hoot; fewer are lonely trees
const RAINFOREST_TREE := 10      # forest.h: TreeKind Rainforest, Palm
const PALM := 9
const BUSH := 7                  # TreeKind::Bush
const GROUND_AGAIN := 0.25       # s between two looks at what is under the ear and the rain
const AIR_ENDS := [14000.0, 45000.0]   # metres: nothing carries sound up there

var sounds: WorldSounds

var _clock := 0.0
var _wind: Array[SoundLoop] = []
var _whistle: SoundLoop
var _rush: SoundLoop
var _leaves: Array[SoundLoop] = []
var _drift: SoundLoop
var _rain: Array[Dictionary] = []    # around one: {way, ground, water, leaves (SoundLoop)}
var _downpour: SoundLoop
var _roof: SoundLoop
var _surf: Array[SoundLoop] = []
var _sea_near: SoundLoop
var _rivers: Array[Dictionary] = []  # {stream, rapids}
var _deep: SoundLoop
var _crater: SoundLoop
var _crickets: Array[Dictionary] = []   # {loop, place (world), quiet}

var _thunder: Array[Dictionary] = []    # on its way: {in, place, size}
var _shore_job := -1
var _shore_found: Array = []            # what the job found
var _shore_at := Vector2.INF
var _shore_age := INF
var _edges: Array[Dictionary] = []      # {kind, x, z, level, out (Vector2), speed, away}
var _surf_edges: Array[Dictionary] = [{}, {}, {}]   # the nearest edge of the sea in each third around
var _breakers := {}                     # "x,z" -> {edge, was, before, wait}
var _lap_in := 1.0
var _trees := PackedFloat64Array()      # UnpWorldSurface.get_crowns(), without the bushes
var _crowns: Array[int] = [-1, -1, -1]  # the nearest of the trees in each third around
var _water := {}                        # UnpPhysicsWorld.get_water() at the ear
var _bottom := 0.0                      # the ground's height there
var _ground_in := 0.0
var _woods_in := 0.0
var _woods := 0.0                       # how much forest is around, 0..1
var _ground := Color()                  # UnpWorldSurface.get_materials() here
var _bird_in := 4.0
var _gull_in := 9.0
var _frog_in := 5.0
var _ice_in := 20.0
var _lava_in := 3.0
var _gust := 1.0


func _ready() -> void:
	for i in 2:
		_wind.append(SoundLoop.make(sounds, "wind_low", 2.0))
	_whistle = SoundLoop.make(sounds, "wind_high", 1.6)
	_rush = SoundLoop.make(sounds, "wind_rush", 4.0)
	for i in 3:
		_leaves.append(SoundLoop.make(sounds, "leaves", 1.5))
	_drift = SoundLoop.make(sounds, "drift", 1.5)
	for i in 3:
		_rain.append({"way": Vector2.from_angle(TAU * i / 3.0), "ground": SoundLoop.make(sounds, "rain_ground", 2.0),
			"on_water": 0.0, "cover": 0.0,
			"water": SoundLoop.make(sounds, "rain_water", 2.0), "leaves": SoundLoop.make(sounds, "rain_leaves", 2.0)})
	_downpour = SoundLoop.make(sounds, "rain_heavy", 1.5)
	_roof = SoundLoop.make(sounds, "rain_roof", 4.0)
	for i in 3:
		_surf.append(SoundLoop.make(sounds, "surf", 1.2))
	_sea_near = SoundLoop.make(sounds, "open_water", 1.5)
	for i in 2:
		_rivers.append({"stream": SoundLoop.make(sounds, "stream", 2.0), "rapids": SoundLoop.make(sounds, "rapids", 2.0)})
	_deep = SoundLoop.make(sounds, "underwater", 5.0)
	_crater = SoundLoop.make(sounds, "volcano", 1.0)
	for i in 3:
		_crickets.append({"loop": SoundLoop.make(sounds, "crickets", 1.5), "place": Vector2.INF, "pitch": [1.0, 0.93, 1.09][i]})
	sounds.weather.struck.connect(_on_struck)


func _exit_tree() -> void:
	if _shore_job >= 0:
		WorkerThreadPool.wait_for_task_completion(_shore_job)
		_shore_job = -1


func update(delta: float) -> void:
	var surface: UnpWorldSurface = sounds.view.surface()
	if surface == null:
		return
	_clock += delta
	var physics := sounds.physics_world
	var place := physics.to_world(sounds.ear)
	var upright := physics.get_upright(sounds.ear)
	var air := 1.0 - smoothstep(AIR_ENDS[0], AIR_ENDS[1], sounds.view.altitude)
	var above := maxf(sounds.view.altitude_above_ground, 0.0)
	_gust = lerpf(_gust, UnpWeather.gust(place[0], place[2], sounds.weather.clock), 1.0 - exp(-delta * 2.5))
	_look_around(surface, place, delta)
	_blow(upright, above, air, delta)
	_rain_down(upright, above, air, delta)
	_roll_thunder(delta)
	_find_shores(surface, place, delta)
	_break_waves(upright, air, delta)
	_run_rivers(place, above, air, delta)
	_animals(surface, place, upright, above, delta)
	_fire_and_ice(surface, place, air, delta)
	_deep.drive(sounds.ear + upright.y * 0.5, lerpf(0.55, 1.0, smoothstep(0.0, 25.0, sounds.view.under_by)) if sounds.under_water else 0.0, delta)


## Which third of the way around (0, 1, 2) something lies in, seen from the ear.
static func _third(x: float, z: float) -> int:
	return int(fposmod(atan2(z, x) / TAU, 1.0) * 2.999)


## Which ground, water and trees are around, now and then.
func _look_around(surface: UnpWorldSurface, place: PackedFloat64Array, delta: float) -> void:
	_ground_in -= delta
	if _ground_in <= 0.0:
		_ground_in = GROUND_AGAIN
		var physics := sounds.physics_world
		_water = physics.get_water(sounds.ear)
		_bottom = physics.get_ground_height(sounds.ear)
		var low := sounds.view.altitude_above_ground < 60.0
		for spot in _rain:
			var way: Vector2 = spot.way * 7.0
			var at := physics.from_world(place[0] + way.x, place[1], place[2] + way.y)
			spot.on_water = 1.0 if physics.get_water_level(at) > physics.get_ground_height(at) else 0.0
			spot.cover = surface.get_forest_cover(place[0] + way.x, place[2] + way.y) if low else 0.0
	_woods_in -= delta
	if _woods_in > 0.0:
		return
	_woods_in = WOODS_AGAIN
	_ground = surface.get_materials(place[0], place[2])
	if sounds.view.altitude_above_ground > 250.0:
		_trees = PackedFloat64Array()
	else:
		var found := surface.get_crowns(place[0], place[2], WOODS_REACH, 80)
		_trees = PackedFloat64Array()
		for i in range(0, found.size(), 7):
			if int(found[i + 4]) != BUSH and _trees.size() < 40 * 7:
				_trees.append_array(found.slice(i, i + 7))
	_woods = smoothstep(0.0, 24.0, _trees.size() / 7.0)
	_crowns = [-1, -1, -1]
	for i in _trees.size() / 7:   # nearest first
		var third := _third(_trees[i * 7] - place[0], _trees[i * 7 + 2] - place[2])
		if _crowns[third] < 0:
			_crowns[third] = i


## The middle of a tree's crown in the scene.
func _crown(index: int) -> Vector3:
	var k := index * 7
	return sounds.physics_world.from_world(_trees[k], _trees[k + 1] + _trees[k + 3] * 0.68, _trees[k + 2])


# ------------------------------------------------------------------ wind and rain

func _blow(upright: Basis, above: float, air: float, delta: float) -> void:
	var look := sounds.weather.look
	var wind := look.wind * _gust
	var speed := wind.length()
	var from := -wind / speed if speed > 0.1 else Vector2.UP
	var dry := 0.0 if sounds.under_water else 1.0
	# What a wall to windward keeps off, and nothing at all once shut in.
	var open := sounds.open_towards(from) * (1.0 - sounds.shut_in) * dry * air
	# Woods break the wind near the ground; up high it blows freely.
	open *= 1.0 - 0.35 * _woods * (1.0 - smoothstep(12.0, 40.0, above))
	var body := pow(smoothstep(0.0, 24.0, speed), 1.1)
	for i in 2:
		var way := from.rotated(0.6 if i == 0 else -0.6)
		_wind[i].drive(sounds.ear + upright * Vector3(way.x, 0.12, way.y) * 6.0, open * (0.02 + 0.95 * body), delta, lerpf(0.82, 1.22, smoothstep(2.0, 26.0, speed)) * (1.0 + 0.03 * i))
	_whistle.drive(sounds.ear + upright * Vector3(from.x, 0.35, from.y) * 6.0, open * smoothstep(7.0, 24.0, speed), delta, lerpf(0.8, 1.2, smoothstep(8.0, 28.0, speed)))
	# Past the ears: the air against one's own way, falling or riding.
	var motion := sounds.player.velocity() if sounds.player.active else Vector3.ZERO
	var against := upright * Vector3(wind.x, 0.0, wind.y) - motion
	var rush := smoothstep(9.0, 48.0, against.length()) * (1.0 - sounds.shut_in) * dry * air
	if sounds.player.is_swimming():
		rush = 0.0
	_rush.drive(sounds.ear - against.normalized() * 4.0, rush * 1.6, delta, lerpf(0.8, 1.35, smoothstep(10.0, 60.0, against.length())))
	# Leaves: in the nearest crown of each third around.
	var stir := pow(smoothstep(0.8, 17.0, speed), 0.7) * dry
	for i in 3:
		var loop := _leaves[i]
		if _crowns[i] < 0:
			loop.drive(loop.global_position, 0.0, delta)
		else:
			var bare := 1.0 - 0.6 * _trees[_crowns[i] * 7 + 6]   # arctic trees have needles
			loop.drive(_crown(_crowns[i]), stir * bare, delta, [1.0, 0.94, 1.07][i])
	# Snow and sand along the ground.
	var loose := maxf(_ground.g, _ground.b)
	_drift.drive(sounds.ear + upright * Vector3(from.x * 4.0, -minf(above, 30.0), from.y * 4.0), smoothstep(6.0, 19.0, speed) * loose * dry * (1.0 - sounds.shut_in) * (1.0 - smoothstep(0.1, 0.4, look.rain)), delta)


func _rain_down(upright: Basis, above: float, air: float, delta: float) -> void:
	var rain := sounds.weather.look.rain * air
	var falls := smoothstep(0.02, 0.75, rain) * (0.0 if sounds.under_water else 1.0)
	falls *= 1.0 - smoothstep(WeatherEffects.CLOUD_BASE, 5000.0, sounds.view.altitude)
	var arctic := smoothstep(0.4, 0.7, _ground.b)   # snow makes hardly a sound as it is rained on
	for spot in _rain:
		var way: Vector2 = spot.way
		var at := sounds.ear + upright * Vector3(way.x, 0.0, way.y) * 7.0
		var below := minf(above, 60.0)
		var ground: SoundLoop = spot.ground
		var water: SoundLoop = spot.water
		var leaves: SoundLoop = spot.leaves
		var wet: float = spot.on_water
		var cover: float = spot.cover
		var foot := at - upright.y * below
		ground.drive(foot, falls * (1.0 - wet) * (1.0 - 0.6 * cover) * (1.0 - 0.6 * arctic), delta, 0.97 + 0.03 * way.x)
		water.drive(foot, falls * wet, delta, 0.97 + 0.03 * way.x)
		leaves.drive(at + upright.y * maxf(4.0 - above, 0.0), falls * cover, delta)
	_downpour.drive(sounds.ear + upright.y * 6.0, smoothstep(0.35, 0.95, rain) * (0.0 if sounds.under_water else 1.0) * (1.0 - smoothstep(2000.0, 5000.0, sounds.view.altitude)), delta, lerpf(0.9, 1.05, rain))
	# On the roof overhead, if it is one of a vehicle's; a hill lets nothing through.
	var over := 0.0
	var at_roof := _roof.global_position
	if not sounds.roof.is_empty() and falls > 0.0 and not sounds.vehicles.vehicle_of_body(int(sounds.roof.body_id)).is_empty():
		over = falls
		at_roof = sounds.roof.position
	_roof.drive(at_roof, over, delta)


# ------------------------------------------------------------------ thunder

func _on_struck(record: Dictionary) -> void:
	var at := sounds.physics_world.from_world(record.x, record.y, record.z)
	var away := at.distance_to(sounds.ear)
	var after := away / SOUND_SPEED - (sounds.weather.clock - float(record.clock))
	if away < 24000.0 and after > -1.5:
		_thunder.append({"in": maxf(after, 0.0), "place": [record.x, record.y, record.z], "size": Lightning.strike_size(int(record.seed)), "away": away})


func _roll_thunder(delta: float) -> void:
	for i in range(_thunder.size() - 1, -1, -1):
		var one := _thunder[i]
		one["in"] -= delta
		if one["in"] > 0.0:
			continue
		_thunder.remove_at(i)
		# The crack comes from the ground, the roll from the whole channel up to the cloud.
		var place: Array = one.place
		var foot := sounds.physics_world.from_world(place[0], place[1], place[2])
		var high := sounds.physics_world.from_world(place[0], place[1] + Weather.BOLT_HEIGHT * 0.5, place[2])
		var loud := lerpf(-4.0, 3.0, one.size)
		var near := 1.0 - smoothstep(500.0, 2200.0, one.away)
		if near > 0.0:
			sounds.play_at("thunder_near", foot, loud + linear_to_db(near), lerpf(1.08, 0.88, one.size))
		sounds.play_at("thunder_far", high, loud - 7.0 * near, lerpf(1.1, 0.85, one.size) * randf_range(0.95, 1.05))


# ------------------------------------------------------------------ the sea, rivers, lakes

func _find_shores(surface: UnpWorldSurface, place: PackedFloat64Array, delta: float) -> void:
	var here := Vector2(place[0], place[2])
	_shore_age += delta
	if _shore_job >= 0:
		if not WorkerThreadPool.is_task_completed(_shore_job):
			return
		WorkerThreadPool.wait_for_task_completion(_shore_job)
		_shore_job = -1
		_take_shores(_shore_found.pop_back(), here)
		return
	var nearest := INF
	for edge in _edges:
		nearest = minf(nearest, edge.away)
	var moved := here.distance_to(_shore_at)
	if sounds.view.altitude_above_ground > 2500.0:
		_forget_shores()
		return
	if moved < clampf(nearest * 0.12, 5.0, 60.0) and (_shore_age < SHORE_AGAIN or moved < 2.0):
		return
	_shore_at = here
	_shore_age = 0.0
	var found := _shore_found
	_shore_job = WorkerThreadPool.add_task(func() -> void:
		found.append(surface.get_waterside(here.x, here.y, SHORE_REACH, SHORE_WAYS)), false, "Find the water's edge")


func _forget_shores() -> void:
	_edges.clear()
	_surf_edges = [{}, {}, {}]


func _take_shores(found: PackedFloat64Array, here: Vector2) -> void:
	_forget_shores()
	for i in found.size() / 8:
		var k := i * 8
		var kind: StringName = [&"sea", &"lake", &"river"][int(found[k])]
		if kind != &"sea" and sounds.view.ground_kind(found[k + 1], found[k + 2]).b > 0.55 and (kind == &"lake" or found[k + 7] < 0.5):
			continue   # frozen over
		_edges.append({"kind": kind, "x": found[k + 1], "z": found[k + 2], "level": found[k + 3], "out": Vector2(found[k + 4], found[k + 5]),
			"speed": found[k + 6], "summer": found[k + 7] > 0.5, "away": here.distance_to(Vector2(found[k + 1], found[k + 2]))})
	_edges.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.away < b.away)
	for edge in _edges:
		var third := _third(edge.x - here.x, edge.z - here.y)
		if edge.kind == &"sea" and _surf_edges[third].is_empty():
			_surf_edges[third] = edge
	# Waves break where they did, as long as those places are still among the nearest.
	var kept := {}
	for edge in _edges:
		if edge.kind != &"sea" or edge.away > BREAKS_WITHIN or kept.size() >= BREAKERS:
			continue
		var key := ""
		for old: String in _breakers:
			if not kept.has(old) and Vector2(_breakers[old].edge.x - edge.x, _breakers[old].edge.z - edge.z).length() < 14.0:
				key = old
				break
		if key.is_empty():
			if kept.values().any(func(one: Dictionary) -> bool: return Vector2(one.edge.x - edge.x, one.edge.z - edge.z).length() < 14.0):
				continue   # as good as the same place
			key = "%d,%d" % [edge.x, edge.z]
			kept[key] = {"edge": edge, "was": 0.0, "before": 0.0, "wait": randf_range(0.0, 2.0)}
		else:
			kept[key] = _breakers[key]
	_breakers = kept


func _place_of(edge: Dictionary) -> Vector3:
	return sounds.physics_world.from_world(edge.x, float(edge.level) + 0.3, edge.z)


func _break_waves(upright: Basis, air: float, delta: float) -> void:
	var physics := sounds.physics_world
	var rough := maxf(sounds.weather.sea_state, 0.0)
	if not sounds.under_water:
		for key: String in _breakers:
			var one: Dictionary = _breakers[key]
			var edge: Dictionary = one.edge
			one.wait -= delta
			# A wave on its way in: once its crest has passed there, it breaks here a moment later.
			var out: Vector2 = edge.out
			var level := physics.get_water_level(physics.from_world(edge.x + out.x * WAVE_FROM, 0.0, edge.z + out.y * WAVE_FROM))
			var rising: bool = one.was > one.before
			if rising and level < one.was and one.wait <= 0.0:
				var height := clampf(float(one.was) + 0.12, 0.0, 4.0)   # over the trough about
				if height > 0.03:
					var at := _place_of(edge)
					var big := smoothstep(0.35, 1.1, height)
					if randf() < big:
						sounds.play_at("wave_big", at, lerpf(-9.0, 3.0, smoothstep(0.4, 2.2, height)), randf_range(0.88, 1.08))
					else:
						sounds.play_at("wave_small", at, lerpf(-13.0, 1.0, smoothstep(0.03, 0.6, height)), randf_range(0.9, 1.15))
					one.wait = randf_range(3.2, 5.0)
			if absf(level - one.was) > 0.0005:
				one.before = one.was
				one.was = level
	# The whole shore together: from the nearest edge of each third around.
	for i in 3:
		var loop := _surf[i]
		var nearest := _surf_edges[i]
		if nearest.is_empty() or sounds.under_water:
			loop.drive(loop.global_position, 0.0, delta)
		else:   # in a calm there is next to none
			loop.drive(_place_of(nearest), air * lerpf(0.10, 1.4, smoothstep(0.03, 0.75, rough)), delta, lerpf(1.06, 0.86, rough) + 0.03 * i)
	# Over open water: around a swimmer or a ship.
	var over := 0.0
	var on_sea: bool = _water.get("kind", &"") == &"sea" and _bottom < -1.0
	var height := physics.get_altitude(sounds.ear) - float(_water.get("level", 0.0))
	if on_sea and not sounds.under_water:
		over = (1.0 - smoothstep(8.0, 60.0, height)) * lerpf(0.16, 1.3, smoothstep(0.02, 0.8, rough)) * air
	var from := -sounds.weather.look.wind.normalized() if sounds.weather.look.wind.length() > 0.1 else Vector2.UP
	_sea_near.drive(sounds.ear + upright * Vector3(from.x * 8.0, -clampf(height, 0.0, 60.0), from.y * 8.0), over, delta, lerpf(1.08, 0.85, rough))
	# Lapping: close to a calm shore, a lake's, or on the water.
	_lap_in -= delta
	if _lap_in > 0.0 or sounds.under_water:
		return
	_lap_in = randf_range(0.7, 2.4)
	var stirred := clampf(0.25 + sounds.weather.look.wind.length() / 9.0, 0.25, 1.0)
	if _water.size() > 0 and height < 6.0 and (on_sea or _water.kind == &"lake") and _bottom < float(_water.level) - 0.4:
		var way := Vector2.from_angle(randf() * TAU) * randf_range(2.0, 9.0)
		sounds.play_at("lap", sounds.ear + upright * Vector3(way.x, -maxf(height, 0.0), way.y), linear_to_db(stirred) - 2.0, randf_range(0.85, 1.15))
		return
	var near := _edges.filter(func(edge: Dictionary) -> bool: return edge.away < 60.0 and edge.kind != &"river")
	if not near.is_empty():
		var edge: Dictionary = near[randi() % near.size()]
		sounds.play_at("lap", _place_of(edge), linear_to_db(stirred), randf_range(0.85, 1.15))


## The nearest bank, and the nearest one a good way round from it.
func _run_rivers(place: PackedFloat64Array, above: float, air: float, delta: float) -> void:
	var chosen: Array[Dictionary] = []
	var here := Vector2(place[0], place[2])
	if _water.get("kind", &"") == &"river" and above < 80.0:   # in it, or on a boat
		chosen.append({"x": here.x, "z": here.y, "level": float(_water.level) - 0.3, "speed": (_water.flow as Vector2).length()})
	for edge in _edges:
		if edge.kind != &"river" or chosen.size() >= 2 or edge.summer and not _runs(edge):
			continue
		var way := Vector2(edge.x, edge.z) - here
		if chosen.is_empty() or (Vector2(chosen[0].x, chosen[0].z) - here).normalized().dot(way.normalized()) < 0.5:
			chosen.append(edge)
	for i in 2:
		var stream: SoundLoop = _rivers[i].stream
		var rapids: SoundLoop = _rivers[i].rapids
		if i >= chosen.size() or sounds.under_water:
			stream.drive(stream.global_position, 0.0, delta)
			rapids.drive(rapids.global_position, 0.0, delta)
			continue
		var at := _place_of(chosen[i])
		var speed := float(chosen[i].speed)
		var white := smoothstep(2.0, 4.2, speed)
		stream.drive(at, air * lerpf(0.30, 1.0, smoothstep(0.7, 2.2, speed)) * (1.0 - 0.7 * white), delta, lerpf(0.88, 1.1, smoothstep(1.0, 3.0, speed)) + 0.05 * i)
		rapids.drive(at, air * white, delta, lerpf(1.1, 0.9, white) + 0.04 * i)


## Whether an arctic river isn't frozen: then the physics has water in it.
func _runs(edge: Dictionary) -> bool:
	return sounds.physics_world.get_water(_place_of(edge)).get("kind", &"") == &"river"


# ------------------------------------------------------------------ animals

func _animals(surface: UnpWorldSurface, place: PackedFloat64Array, upright: Basis, above: float, delta: float) -> void:
	var weather := sounds.weather
	var sun := sin((weather.time_of_day - 0.25) * TAU)   # above 0 by day
	var calm := (1.0 - smoothstep(0.05, 0.35, weather.look.rain)) * (1.0 - smoothstep(9.0, 17.0, weather.look.wind.length()))
	var mild := 1.0 - smoothstep(0.35, 0.6, _ground.b)   # not on the ice
	# The harder it blows the fewer birds are up and about, and the less of them carries.
	var blows := weather.look.wind.length()
	var singing := 1.0 - smoothstep(3.0, 12.0, blows)
	var soaring := 1.0 - smoothstep(5.0, 15.0, blows)
	var near := 1.0 - smoothstep(60.0, 200.0, above)
	if sounds.under_water:
		near = 0.0
	# Birds: many at dawn, fewer at noon, none in a storm.
	_bird_in -= delta
	if _bird_in <= 0.0:
		var dawn := 1.0 - smoothstep(0.0, 0.35, absf(weather.time_of_day - 0.27) * 4.0)
		var trees := _trees.size() / 7
		var awake := smoothstep(-0.05, 0.15, sun) * calm * singing * mild * near
		var faint := 10.0 * (1.0 - singing)
		if trees < WOODS_FROM:   # out in the open
			_bird_in = randf_range(9.0, 28.0) * lerpf(1.2, 0.7, dawn)
			if trees > 0 and randf() < awake * (1.0 - 0.7 * smoothstep(0.4, 0.7, _ground.g)):
				sounds.play_at("chirp", _crown(randi() % trees), randf_range(-6.0, 0.0) - faint, randf_range(0.9, 1.1))
		else:
			var one := randi() % trees
			var kind := int(_trees[one * 7 + 4])
			var exotic := kind == RAINFOREST_TREE or kind == PALM and _ground.g < 0.3   # not the palms of an oasis
			var lively := awake * maxf(_woods, 0.35)
			_bird_in = (randf_range(1.8, 6.0) if exotic else randf_range(1.4, 5.0)) * lerpf(1.5, 0.6, dawn) / maxf(lively, 0.15)
			if lively > 0.06:
				sounds.play_at("jungle_bird" if exotic else "bird", _crown(one), randf_range(-7.0, 0.0) - faint, randf_range(0.92, 1.08))
			elif sun < -0.2 and calm * singing * mild * near * _woods > 0.2 and randf() < 0.22:
				sounds.play_at("owl", _crown(one), randf_range(-6.0, 0.0) - faint, randf_range(0.94, 1.05))
	# Crickets sit in the grass around one and fall silent when one comes too close.
	var grassy := clampf(1.0 - _ground.r * 1.6 - _ground.b * 2.0 - 0.6 * _ground.g, 0.0, 1.0)
	var dusk := (1.0 - smoothstep(-0.12, 0.05, sun)) * calm * mild * near * grassy * (1.0 - sounds.shut_in * 0.5)
	var here := Vector2(place[0], place[2])
	for one in _crickets:
		var spot: Vector2 = one.place
		if spot == Vector2.INF or spot.distance_to(here) > 34.0:
			spot = here + Vector2.from_angle(randf() * TAU) * randf_range(7.0, 24.0)
			one.place = spot
		var loop: SoundLoop = one.loop
		var ground := surface.get_height(spot.x, spot.y) if dusk > 0.0 else 0.0
		var there := dusk if ground > 1.5 else 0.0
		loop.drive(sounds.physics_world.from_world(spot.x, ground + 0.1, spot.y), there * smoothstep(2.5, 5.5, spot.distance_to(here)), delta, one.pitch)
	# Frogs at fresh water after dark, gulls over the shore by day.
	_frog_in -= delta
	if _frog_in <= 0.0:
		_frog_in = randf_range(0.8, 4.5)
		var banks := _edges.filter(func(edge: Dictionary) -> bool: return edge.kind != &"sea" and edge.away < 90.0 and edge.speed < 2.2)
		if sun < -0.05 and calm * mild * near > 0.4 and _ground.g < 0.5 and not banks.is_empty():
			sounds.play_at("frog", _place_of(banks[randi() % banks.size()]), randf_range(-7.0, 0.0), randf_range(0.9, 1.1))
	_gull_in -= delta
	if _gull_in <= 0.0:
		_gull_in = randf_range(7.0, 26.0) / maxf(soaring, 0.25)
		var shore := _edges.filter(func(edge: Dictionary) -> bool: return edge.kind == &"sea" and edge.away < 220.0)
		if sun > 0.0 and calm * soaring * near > 0.08 and not shore.is_empty():
			var edge: Dictionary = shore[randi() % shore.size()]
			sounds.play_at("gull", _place_of(edge) + upright.y * randf_range(12.0, 30.0), randf_range(-6.0, 0.0) - 12.0 * (1.0 - soaring), randf_range(0.92, 1.08))


# ------------------------------------------------------------------ volcanoes and ice

func _fire_and_ice(surface: UnpWorldSurface, place: PackedFloat64Array, air: float, delta: float) -> void:
	_lava_in -= delta
	_ice_in -= delta
	var crater := {}
	var best := 9000.0
	for one: Dictionary in _volcanoes(surface):
		var away := Vector2(float(one.x) - place[0], float(one.z) - place[2]).length()
		if away < best:
			best = away
			crater = one
	if crater.is_empty() or sounds.under_water:
		_crater.drive(_crater.global_position, 0.0, delta)
	else:
		_crater.drive(sounds.physics_world.from_world(crater.x, crater.rim, crater.z), air, delta)
		if _lava_in <= 0.0:
			_lava_in = randf_range(0.5, 2.6)
			var spot := Vector2.from_angle(randf() * TAU) * sqrt(randf()) * float(crater.crater) * 0.5
			sounds.play_at("lava", sounds.physics_world.from_world(float(crater.x) + spot.x, crater.floor, float(crater.z) + spot.y), randf_range(-8.0, 0.0), randf_range(0.8, 1.15))
	if _ice_in <= 0.0:
		_ice_in = randf_range(9.0, 40.0)
		var berg := sounds.icebergs.any_near(place[0], place[2], 1200.0)
		if berg != Vector2.INF:
			sounds.play_at("ice", sounds.physics_world.from_world(berg.x, 4.0, berg.y), randf_range(-8.0, 0.0), randf_range(0.7, 1.1))


var _craters: Variant = null

func _volcanoes(surface: UnpWorldSurface) -> Array:
	if _craters == null:
		_craters = surface.get_volcanoes()
	return _craters
