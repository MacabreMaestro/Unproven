class_name Structures
extends Node3D
## Towns, roads, works and defenses. Where they stand follows from the seed and the map's nations
## (src/core/structures) and UnpStructureView draws them; this node gives it its materials, knows what became
## of each of them, and lets physics know about the few that matter.
##
## What became of them: every structure has a number that is the same on every machine and in every session.
## Only those that are not as the plan has them are kept, by that number, so a whole war takes little room, and
## what falls far away, where nothing is drawn or solid, costs nothing and is found as it was left.
## fall() and raise() are all that anything needs (a vehicle now, guns and people later).
##
## Physics: like a tree (Forests) a structure is solid only while something that moves is near. What a vehicle
## runs over (lamps, fences) falls just before it is touched. What is put together is solid once it stands.
##
## Multiplayer: everybody notices what is run over near them and says so; the host passes it on and keeps it
## (SharedWorld, STRUCTURES). Only the host may have anything else fall or rise.

const LOADED_WITHIN := 900.0    # metres that must be there before the world is shown
const REACH: Array[float] = [0.55, 0.8, 1.0, 1.25]   # how far all of it is drawn, per Settings.QUALITY_TIERS
const MOST_ZOOM := 2.2          # everything reaches this much further in a zoomed view
const MATERIALS := {
	"near": &"structure", "middle": &"structure_middle", "block": &"structure_block",
	"way": &"structure_way", "way_far": &"structure_way_far", "wire": &"structure_wire",
}
## What signs say, two in each row of the picture (structure.gdshader). Every kind named here picks one of
## its words by its own number.
const WORDS := {
	"Shop House": ["BAKERY", "GROCER", "TAILOR", "CAFE", "BOOKS", "PHARMACY", "HARDWARE", "BARBER"],
	"Desert Shop": ["BAZAAR", "SPICES", "TEA HOUSE", "CARPETS"],
	"Corner Building": ["GRAND HOTEL", "CITY BANK"],
	"Public Hall": ["THEATER", "ASSEMBLY HALL"],
	"Town Hall": ["TOWN HALL"], "Hospital": ["HOSPITAL"], "Fire Station": ["FIRE STATION"],
	"Filling Station": ["GASOLINE"], "Market Hall": ["MARKET"], "Exchange": ["TELEPHONES"],
	"Workshop": ["REPAIRS"], "Warehouse": ["STORES"], "Works Hall": ["WORKS"],
	"Road Sign": ["TO THE TOWN", "MAIN ROAD"], "Town Sign": ["WELCOME"],
}
const WORD_ROWS := 16
const WORD_SIZE := Vector2i(512, 64)

const SOLID_WITHIN := 10.0      # metres from where something moving is or is about to be
const AHEAD := 0.5              # seconds it looks ahead
const KNOWN_WITHIN := 2500.0    # metres around everything that moves where the layouts are made ready in time
const KNOWN_TICKS := 64
const CHECK_TICKS := 8          # physics ticks between looks at what is near
const MOST_MOVERS := 24
const MOST_AT_ONCE := 4000      # changes in one message (SharedWorld)
const MOST_KEPT := 200000
## What became of one (structure_state.h: Condition). Only WHOLE and FALLEN are kept; the others follow.
enum { WHOLE, FALLEN, RISING, FALLING, GONE, AS_PLANNED }
## structure_book.h: Trait
enum { OPEN = 1, KNOCKED_OVER = 2, VANISHES = 4, SPARKS = 8, LIT = 16, LIES = 32, DUG = 64 }

static var _words: Texture2D    # the same for every world

@export var physics_world: UnpPhysicsWorld
@export var view: WorldView
@export var forests: Forests
@export var lighting: LightingRig
@export var effects: StructureEffects

## Something here fell (or was put up), not because another player's machine said so: {ids, whether they stand}.
signal changed_here(ids: PackedInt64Array, stand: bool)

var _structures: UnpStructureView
var _scale := 1.0
var _shown_scale := -1.0
var _drawn := false
var _surface: UnpWorldSurface
var _kinds := []                # UnpStructureView.get_kinds()
var _changed := {}              # id -> WHOLE or FALLEN
var _gone := {}                 # ids of those where the ground was cleared
var _busy := {}                 # id -> seconds since the engine started until which it goes up or down
var _solid := {}                # id -> {body (-1: something is in its place), ruin, kind, frame}
var _in_the_way := {}           # id -> {kind, frame}: near ones that a vehicle runs over
var _pieces := {}               # kind * 2 + ruin -> its solids (get_structure_solids)
var _tick := 0
var _clearing := -1             # the task that looks what stands on cleared ground
var _laying_out := -1           # the task that lays out places ahead
var _collider_view := false
var _shown := {}                # collider view: id -> MeshInstance3D
var _flat: ShaderMaterial


func _ready() -> void:
	process_priority = 105   # after WorldView: the scene's origin may have moved
	_structures = UnpStructureView.new()
	_structures.name = "StructureView"
	add_child(_structures)
	_kinds = UnpStructureView.get_kinds()
	forests.area_cleared.connect(func(area: PackedFloat64Array) -> void: _clear(_surface.get_structures_in(area)))
	_read_settings()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "graphics":
			_read_settings())


func _exit_tree() -> void:
	if _clearing >= 0:
		WorkerThreadPool.wait_for_task_completion(_clearing)
	if _laying_out >= 0:
		WorkerThreadPool.wait_for_task_completion(_laying_out)


func setup(surface: UnpWorldSurface) -> void:
	_surface = surface
	if DisplayServer.get_name() == "headless":   # nothing is drawn there
		return
	if _words == null:
		_words = await _write_words()
	var first := PackedVector2Array()
	first.resize(64)
	var at := 0
	var start := {}
	for kind: String in WORDS:
		start[kind] = Vector2(at, WORDS[kind].size())
		at += WORDS[kind].size()
	for i in _kinds.size():
		first[i] = start.get(_kinds[i].name, Vector2.ZERO)
	var near: ShaderMaterial = MaterialLibrary.get_material(&"structure")
	near.set_shader_parameter(&"words", _words)
	near.set_shader_parameter(&"words_of", first)
	for layer: String in MATERIALS:
		_structures.set_material(layer, MaterialLibrary.get_material(MATERIALS[layer]))
	if is_inside_tree():
		_structures.set_surface(surface)
		_drawn = true
		_show_states(_changed.keys() + _gone.keys())


## How many squares around the camera are still missing.
func get_missing() -> int:
	return _structures.get_missing_count(LOADED_WITHIN) if _drawn else 1


func is_loaded() -> bool:
	return _clearing < 0 and (DisplayServer.get_name() == "headless" or (_drawn and get_missing() == 0))


func _read_settings() -> void:
	_scale = REACH[maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))]


func _process(delta: float) -> void:
	if _clearing >= 0 and WorkerThreadPool.is_task_completed(_clearing):
		WorkerThreadPool.wait_for_task_completion(_clearing)
		_clearing = -1
	var camera := get_viewport().get_camera_3d()
	if camera == null or not _drawn or not _structures.visible:
		return
	var started := PerfStats.begin()
	var reach := _scale * minf(view.zoom, MOST_ZOOM)
	_structures.update_view(camera.global_position, physics_world.get_origin_x(), physics_world.get_origin_z(),
		view.altitude_above_ground, reach, view.work_ms * 0.5)
	if reach != _shown_scale:   # only then: every change sends the materials anew
		_shown_scale = reach
		for material in MaterialLibrary.structures():
			material.set_shader_parameter(&"view_scale", reach)
	_light_lamps(camera.global_position, delta)
	PerfStats.end(&"Structures", started)
	var counts := _structures.get_counts()
	PerfStats.count(&"Structures", &"buildings close", counts.near)
	PerfStats.count(&"Structures", &"buildings", counts.middle)
	PerfStats.count(&"Structures", &"buildings far", counts.blocks)


## The street lamps near the camera throw light at night.
func _light_lamps(camera: Vector3, delta: float) -> void:
	var night := lighting.night()
	if effects.wants_lamps(night):
		var place := physics_world.to_world(camera)
		var found := _surface.get_structures(place[0], place[2], StructureEffects.LIGHT_REACH, false)
		var frames: Array[Transform3D] = []
		for i in (found.ids as PackedInt64Array).size():
			if _kinds[found.kinds[i]].name == "Street Lamp" and condition(found.ids[i], found.prepared[i] != 0) == WHOLE:
				frames.append(_frame_of(found.spots, i, false))
		effects.set_lamps(frames)
	effects.show_lamps(camera, night, delta)


# ------------------------------------------------------------------ what becomes of them

## `prepared`: the plan has only the ground ready for it.
func condition(id: int, prepared: bool) -> int:
	if _gone.has(id):
		return GONE
	return _changed.get(id, FALLEN if prepared else WHOLE)


## They fall, whatever was the reason, wherever they are. Returns those that stood.
func fall(ids: PackedInt64Array, tell := true) -> PackedInt64Array:
	return _change(ids, false, tell)


## They are put together (again).
func raise(ids: PackedInt64Array, tell := true) -> PackedInt64Array:
	return _change(ids, true, tell)


func _change(ids: PackedInt64Array, stand: bool, tell: bool) -> PackedInt64Array:
	var done := PackedInt64Array()
	var conditions := PackedByteArray()
	var since := PackedFloat64Array()
	var now := Time.get_ticks_usec() * 1e-6
	var place := physics_world.to_world(Vector3.ZERO)
	for id in ids:
		if _gone.has(id) or _changed.get(id, -1) == (WHOLE if stand else FALLEN) or _changed.size() >= MOST_KEPT:
			continue
		if not _surface.is_structure_known(id):   # nobody has been near it yet: it will be found like that
			_changed[id] = WHOLE if stand else FALLEN
			done.append(id)
			conditions.append(WHOLE if stand else FALLEN)
			since.append(0.0)
			continue
		var one := _surface.get_structure(id, place[0], place[2])
		if one.is_empty() or condition(id, one.prepared[0] != 0) == (WHOLE if stand else FALLEN):
			continue
		var kind: int = one.kinds[0]
		var times := UnpStructureView.get_times(kind)
		_changed[id] = WHOLE if stand else FALLEN
		_busy[id] = now + (times.x if stand else times.y)
		_let_go(id)
		done.append(id)
		conditions.append(RISING if stand else FALLING)
		since.append(now)
		var frame := _frame_of(one.spots, 0, false)
		var box: AABB = _kinds[kind].box
		var wide := maxf(box.size.x, box.size.z)
		if stand:
			effects.rise(frame, wide, box.size.y, times.x)
		else:
			effects.fall(frame, wide, box.size.y, int(_kinds[kind].traits) & SPARKS != 0, _is_wooden(kind))
	if done.is_empty():
		return done
	_structures.set_states(done, conditions, since)
	if tell:
		changed_here.emit(done, stand)
	return done


func _is_wooden(kind: int) -> bool:
	return _kinds[kind].name in ["Fence", "Power Pole", "Road Sign", "Town Sign", "Tent", "Jetty", "Beach Stakes", "Lookout", "Shack"]


## They stood where a vehicle was made.
func _clear(ids: PackedInt64Array) -> void:
	for id in ids:
		_gone[id] = true
		_let_go(id)
	_show_states(ids)


## What stands on ground that was cleared (x, z, half its sides, yaw of each) is gone. All at once, when a
## world is opened; what is cleared later comes by itself.
func set_clearings(areas: PackedFloat64Array) -> void:
	if _clearing >= 0:
		WorkerThreadPool.wait_for_task_completion(_clearing)
	_clearing = WorkerThreadPool.add_task(func() -> void:
		var ids := _surface.get_structures_in(areas)
		_take_clearings.call_deferred(ids))


func _take_clearings(ids: PackedInt64Array) -> void:
	var before := _gone.keys()
	_gone.clear()
	_clear(ids)
	_show_states(before)


## Tells the drawing how they are, as if they had always been so.
func _show_states(ids: Array) -> void:
	var said := PackedInt64Array()
	var conditions := PackedByteArray()
	var since := PackedFloat64Array()
	for id: int in ids:
		said.append(id)
		conditions.append(GONE if _gone.has(id) else int(_changed.get(id, AS_PLANNED)))
		since.append(0.0)
	_structures.set_states(said, conditions, since)


## {version, fallen, standing}: those that are not as the plan has them.
func serialize() -> Dictionary:
	var fallen := []
	var standing := []
	for id: int in _changed:
		(standing if _changed[id] == WHOLE else fallen).append(id)
	return {"version": UnpWorldSurface.get_plan_version(), "fallen": fallen, "standing": standing}


func deserialize(saved: Variant) -> void:
	var before := _changed.keys()
	_changed = {}
	_busy.clear()
	# The numbers mean something else in a world laid out by other rules: there everything is as new.
	var version: Variant = saved.get("version") if saved is Dictionary else null
	if (version is int or version is float) and int(version) == UnpWorldSurface.get_plan_version():
		for part: Array in [["fallen", FALLEN], ["standing", WHOLE]]:
			var ids: Variant = saved.get(part[0])
			for id: Variant in ids if ids is Array else []:
				if (id is int or id is float) and is_finite(id) and id >= 0 and _changed.size() < MOST_KEPT:
					_changed[int(id)] = part[1]
	for id: int in _solid.keys():
		_let_go(id)
	_show_states(before + _changed.keys())


## From another player's machine. On the host: whether the others should have it too.
func take(ids: PackedInt64Array, stand: bool, from_host: bool) -> bool:
	if not from_host:   # a guest says what was run over, nothing else
		if stand:
			return false
		if not Array(ids).all(_surface.is_structure_known):   # far from the host: looked at without holding up the game
			_look_up(ids)
			return false
		for id in ids:
			var one := _surface.get_structure(id, 0.0, 0.0)
			if one.is_empty() or int(_kinds[one.kinds[0]].traits) & KNOCKED_OVER == 0:
				return false
	_change(ids, stand, false)
	return true


## Lays out where they stand on another thread, then has them fall here and for everyone.
func _look_up(ids: PackedInt64Array) -> void:
	var task := WorkerThreadPool.add_task(func() -> void:
		for id in ids:
			_surface.get_structure(id, 0.0, 0.0))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	if take(ids, false, false):
		changed_here.emit(ids, false)


## What the player looks at, up to `metres` away, whole or fallen: its id, or -1.
func look_at_one(from: Vector3, way: Vector3, metres: float) -> int:
	var place := physics_world.to_world(from)
	var to := physics_world.to_world(from + way * metres)
	var found := _surface.get_structures_near(PackedFloat64Array([place[0], -1e5, place[2], to[0], to[2], 0.5]), 2.0)
	var best := -1
	var nearest := INF
	for i in (found.ids as PackedInt64Array).size():
		if _gone.has(found.ids[i]):
			continue
		var into := _frame_of(found.spots, i, int(_kinds[found.kinds[i]].traits) & LIES != 0).affine_inverse()
		var hit: Variant = (_kinds[found.kinds[i]].box as AABB).grow(0.3).intersects_segment(into * from, into * (from + way * metres))
		if hit is Vector3 and (hit as Vector3).distance_to(into * from) < nearest:
			nearest = (hit as Vector3).distance_to(into * from)
			best = found.ids[i]
	return best


## All within `radius` metres of a place in the scene that stand (or don't).
func find_around(at: Vector3, radius: float, standing: bool) -> PackedInt64Array:
	var place := physics_world.to_world(at)
	var found := _surface.get_structures_near(PackedFloat64Array([place[0], -1e5, place[2], place[0], place[2], radius]), 0.0)
	var out := PackedInt64Array()
	for i in (found.ids as PackedInt64Array).size():
		var how := condition(found.ids[i], found.prepared[i] != 0)
		if how != GONE and (how == WHOLE) == standing and out.size() < MOST_AT_ONCE:
			out.append(found.ids[i])
	return out


## The first of such a kind (names in structure_book.h) in the towns closest to a place in the world, as
## get_structures() gives it, or nothing.
func find_kind(names: Array, x: float, z: float) -> Dictionary:
	var towns: Array = _surface.get_places().filter(func(place: Dictionary) -> bool: return place.kind == "town")
	var away := func(place: Dictionary) -> float: return Vector2(place.x - x, place.z - z).length()
	towns.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return away.call(a) < away.call(b))
	for town: Dictionary in towns.slice(0, 12):
		var found := _surface.get_structures(town.x, town.z, 300.0, true)
		for i in (found.ids as PackedInt64Array).size():
			if _kinds[found.kinds[i]].name in names:
				return _surface.get_structure(found.ids[i], town.x, town.z)
	return {}


# ------------------------------------------------------------------ physics

## Where the i-th of `spots` (get_structures()) stands in the scene.
func _frame_of(spots: PackedFloat64Array, i: int, lies: bool) -> Transform3D:
	var at := physics_world.from_world(spots[i * 7], spots[i * 7 + 1], spots[i * 7 + 2])
	var basis := physics_world.get_upright(at) * Basis(Vector3.UP, atan2(spots[i * 7 + 3], spots[i * 7 + 4]))
	if lies:
		var side := Vector3(1.0, spots[i * 7 + 5], 0.0).normalized()
		var front := Vector3(0.0, spots[i * 7 + 6], 1.0).normalized()
		basis = basis * Basis(side, front.cross(side), front).orthonormalized()
	return Transform3D(basis, at)


func _physics_process(delta: float) -> void:
	_tick += 1
	if _surface == null:
		return
	if _tick % 2 == 0 and not _in_the_way.is_empty():
		_run_over(delta * 2.0)
	if _tick % CHECK_TICKS != 0:
		return
	var now := Time.get_ticks_usec() * 1e-6
	for id: int in _busy.keys():
		if now > _busy[id]:
			_busy.erase(id)
	var paths := physics_world.get_paths(AHEAD, MOST_MOVERS)
	if _tick % KNOWN_TICKS == 0:
		_lay_out_ahead(paths)
	var ways := PackedFloat64Array()
	for i in range(0, paths.size(), 2):
		var from := Vector3(paths[i].x, paths[i].y, paths[i].z)
		var here := physics_world.to_world(from)
		var there := physics_world.to_world(from + Vector3(paths[i + 1].x, paths[i + 1].y, paths[i + 1].z))
		ways.append_array([here[0], here[1], here[2], there[0], there[2], paths[i].w])
	var near := _surface.get_structures_near(ways, SOLID_WITHIN)
	var wanted := {}
	_in_the_way.clear()
	for i in (near.ids as PackedInt64Array).size():
		var id: int = near.ids[i]
		var how := condition(id, near.prepared[i] != 0)
		if how == GONE or _busy.has(id):   # nothing is there, or it is on its way up or down
			continue
		wanted[id] = true
		var kind: int = near.kinds[i]
		var traits: int = _kinds[kind].traits
		var old: Dictionary = _solid.get(id, {})
		if old.is_empty() or old.body < 0:
			_make_solid(id, kind, how == FALLEN, _frame_of(near.spots, i, traits & (LIES | DUG) != 0))
		if traits & KNOCKED_OVER and how == WHOLE:
			_in_the_way[id] = _solid[id]
	for id: int in _solid.keys():
		if not wanted.has(id):
			_let_go(id)
	if _collider_view:
		_show_solid()


## The ground near a town needs its layout. Whoever goes there, wherever the camera is (another player, as the
## host sees it), the game must not wait for it then.
func _lay_out_ahead(paths: PackedVector4Array) -> void:
	if _laying_out >= 0:
		if not WorkerThreadPool.is_task_completed(_laying_out):
			return
		WorkerThreadPool.wait_for_task_completion(_laying_out)
		_laying_out = -1
	var places := PackedInt32Array()
	for i in range(0, paths.size(), 2):
		var here := physics_world.to_world(Vector3(paths[i].x, paths[i].y, paths[i].z))
		places.append_array(_surface.get_places_to_lay_out(here[0], here[2], KNOWN_WITHIN))
	if not places.is_empty():
		_laying_out = WorkerThreadPool.add_task(func() -> void:
			for place in places:
				_surface.lay_out(place))


## Not where something already is: nobody is thrown out of a wall. It is tried again until they have gone.
func _make_solid(id: int, kind: int, ruin: bool, frame: Transform3D) -> void:
	_solid[id] = {"body": -1, "ruin": ruin, "kind": kind, "frame": frame}
	var key := kind * 2 + int(ruin)
	if not _pieces.has(key):
		_pieces[key] = UnpWorldSurface.get_structure_solids(kind, ruin)
	var pieces: PackedVector3Array = _pieces[key]
	var i := 0
	while i < pieces.size():
		var corners := int(pieces[i].x)
		var box := AABB(pieces[i + 1], Vector3.ZERO)
		for k in range(2, corners + 1):
			box = box.expand(pieces[i + k])
		if not physics_world.is_box_free(frame * Transform3D(Basis(), box.get_center()), box.size * 0.5):
			return
		i += corners + 1
	if pieces.size() > 0:
		_solid[id].body = physics_world.add_static_pieces(frame, pieces, key)


func _let_go(id: int) -> void:
	var one: Dictionary = _solid.get(id, {})
	if one.get("body", -1) >= 0:
		physics_world.remove_body(one.body)
	_solid.erase(id)
	_in_the_way.erase(id)


## A vehicle that is about to touch one runs it over.
func _run_over(seconds: float) -> void:
	var fastest := 0.0
	var paths := physics_world.get_paths(1.0, MOST_MOVERS)
	for i in range(1, paths.size(), 2):
		fastest = maxf(fastest, Vector3(paths[i].x, paths[i].y, paths[i].z).length())
	var ahead := 0.12 + minf(fastest, 80.0) * seconds * 1.5
	var hit := PackedInt64Array()
	for id: int in _in_the_way:
		var one: Dictionary = _in_the_way[id]
		var box: AABB = _kinds[one.kind].box
		if physics_world.is_box_touched(one.frame * Transform3D(Basis(), box.get_center()), box.size * 0.5 + Vector3(ahead, 0.0, ahead)):
			hit.append(id)
	if not hit.is_empty():
		fall(hit)


## Structures that are solid right now.
func get_solid_count() -> int:
	return _solid.values().reduce(func(sum: int, one: Dictionary) -> int: return sum + int(one.body >= 0), 0)


## F3: only the shapes that are solid right now.
func set_collider_view(on: bool) -> void:
	_collider_view = on
	_structures.visible = not on
	_show_solid()


func _show_solid() -> void:
	for id: int in _shown.keys():
		if not _collider_view or _solid.get(id, {}).get("body", -1) < 0:
			(_shown[id] as Node).queue_free()
			_shown.erase(id)
	if not _collider_view:
		return
	if _flat == null:
		_flat = ShaderMaterial.new()
		_flat.shader = preload("res://assets/shaders/collider.gdshader")
		_flat.set_shader_parameter(&"color", Color(0.55, 0.5, 0.44))
	for id: int in _solid:
		if _solid[id].body >= 0:
			if not _shown.has(id):
				var node := MeshInstance3D.new()
				node.mesh = UnpStructureView.make_solids_mesh(_solid[id].kind, _solid[id].ruin)
				node.material_override = _flat
				add_child(node)
				_shown[id] = node
			(_shown[id] as Node3D).global_transform = _solid[id].frame


## The scene's origin has moved: bodies stay where they are, only places in the scene change.
func shift(move: Transform3D) -> void:
	for id: int in _solid:
		_solid[id].frame = move * (_solid[id].frame as Transform3D)
	effects.shift(move)


## All words that stand on signs, in one picture, in the game's own lettering.
func _write_words() -> Texture2D:
	var stage := SubViewport.new()
	stage.size = Vector2i(WORD_SIZE.x * 2, WORD_SIZE.y * WORD_ROWS)
	stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	var back := ColorRect.new()
	back.color = Color.BLACK
	back.size = stage.size
	stage.add_child(back)
	var i := 0
	for kind: String in WORDS:
		for word: String in WORDS[kind]:
			var label := Label.new()
			label.text = word
			label.add_theme_font_size_override(&"font_size", 46)
			label.add_theme_color_override(&"font_color", Color.WHITE)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			label.size = WORD_SIZE
			label.position = Vector2((i % 2) * WORD_SIZE.x, (i / 2) * WORD_SIZE.y)
			stage.add_child(label)
			i += 1
	add_child(stage)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := stage.get_texture().get_image()
	stage.queue_free()
	image.convert(Image.FORMAT_R8)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
