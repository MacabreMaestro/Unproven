class_name Tracks
extends Node
## Footprints and scrapes in sand, snow and (faintly) grass, and scratches on rock. They are drawn as dents into a picture of the ground
## around the player (the track map, covering SIZE metres and wrapping around), and the ground's
## shader (terrain.gdshader) lights them as if they were real: a dent (red) with a rim of pushed-
## aside sand or snow (green), the side nearer the sun throwing a shadow into it, and a touch of
## parallax. The ground itself and what collides with it don't change.
##
## Prints are where the feet of the body really come down (CharacterRig.foot_down), for the player
## and for the other players this machine shows: bare feet, pointing the way the body faces, a
## little toed out, and a pair where the walk stops. (The boot's sole, _make_boot(), is kept for
## when the character wears boots.) Prints
## fill in again over time: in about three minutes in still air, in under a minute in a strong wind
## (blown sand and snow). A print sinks in over a moment (SINKS_IN) as the foot comes down, and fills in slowly.
## Blocks that slide or tumble over the ground leave scrapes, and pale scratches on rock (blue),
## the harder the faster and steeper they hit. A foot that lands on a stone leaves nothing (it stood
## on the stone), and one that pushes off in a sprint kicks grains of the ground's own colour out
## behind it (GroundKick, WorldView.ground_color). Feet that slip on steep ground still leave prints;
## only sliding down ground too steep to stand on drags two grooves along and sprays what lies there.
## A print keeps its shape on a slope: it is drawn shorter on the map, by as much as the slope hides
## of it seen from above. Only near the player.
##
## The map comes in three sizes around the same middle (Layer): a fine one for what is around the
## feet, a coarser one, and one for the trail behind, which reaches as far as Settings' "Object
## distance" shows things (read_reach()). Every print is also kept as a note (_kept) until it has
## filled in, so one that leaves a nearer map is drawn again when the player comes back to it; once
## its ground is beyond the widest map it is forgotten (_forget_far). Cost: they are only drawn on frames when something
## changes (a print, a strip coming in, the wind filling everything in by one step), 8 bits a
## channel; their size follows the graphics quality.
##
## Multiplayer: purely local. Every machine stamps the prints of the players and blocks it sees.
## A foot is one kind of mark (press()): skis or wheels can leave theirs the same way, with a picture
## of their own, and they fill in and are forgotten as prints are.

const FAR_SIZES: Array[float] = [256.0, 512.0, 1024.0]   # metres the widest map covers; ORIGIN_STEP (4096) is a multiple of all of them
const MIDDLE_SIZE := 64.0
const NEAR_SIZE := 16.0
const KEPT_CELL := 16.0        # metres: kept prints are found by the square they lie in
const MOST_KEPT := 20000       # prints and bits of groove; the oldest go first
const EDGE := 0.3              # metres: nothing is drawn this close to a map's edge
const PIXELS: Array[int] = [0, 1024, 2048, 2048]   # of each map, per Settings.QUALITY_TIERS (low: no prints)
const FOOT_APART := 0.12       # metres from the line of the walk to each foot (sliding grooves)
const FOOT_SIZE := Vector2(0.14, 0.31)          # a bare foot, with the sand it pushes aside
const BOOT_SIZE := Vector2(0.17, 0.37)          # a man's boot (_make_boot)
const FOOT_PIXELS := Vector2i(64, 140)
const BRUSH_EVERY := 0.7       # metres swum from one cloud of sand to the next
const BRUSH_WITHIN := 0.5      # metres above the bottom
const SPRINTING := 6.0         # m/s: from here on a foot kicks up what it stands on
const TOE_OUT := 0.1           # radians each foot points outward
const LONGEST := 180.0         # seconds a print lasts in still air
const SHORTEST := 45.0         # and in a gale: long enough to see where one just walked
const UNDER_WATER := 25.0      # seconds on the bed of the sea, a lake or a river
const WASHED := 9.0            # and on a beach where waves run over them: gone with the second or so
const SINKS_IN := 0.3          # seconds a print takes to press in

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var weather: Weather
@export var view: WorldView   # what the ground is, and where stones lie

## One of the maps: a picture of the ground that wraps around every `size` metres.
class Layer extends RefCounted:
	var size := 64.0
	var viewport := SubViewport.new()
	var fade := ColorRect.new()        # takes one step of depth off everything, when one is due
	var clear := Node2D.new()          # empties strips that come into the map from the far side
	var stamps := Node2D.new()         # draws new prints
	var washes := Node2D.new()         # takes a little off those that water smooths over (_wash)
	var strips: Array[Rect2] = []
	var new_washes: Array = []
	var new_stamps: Array = []         # what to draw next time (see Tracks._pending)

var _pixels := -1
var _layers: Array[Layer] = []
var _kick := GroundKick.new()
var _held := false
var _feet: Array[ImageTexture] = []    # right, left
var _dab: ImageTexture
var _fade_due := 0.0           # steps of 1/255 the wind has filled in and that haven't been taken off yet
var _centre := Vector2.INF     # flat place the maps are around, metres
var _pending: Array = []       # [texture, flat place, angle, size, depth, scratch, slope]
var _sinking: Array = []       # prints still pressing in: [stamp, seconds so far]
var _kept := {}                # square -> Array of notes: [stamp, real place, _filled when it was made, square]
var _kept_order: Array[Array] = []   # every note, oldest first from _kept_from on
var _forgot_at := Vector2.INF  # real place around which _forget_far last looked
var _kept_from := 0
var _wet: Array[Array] = []    # notes of prints that water smooths over: [note, steps due]
var _filled := 0.0             # how much depth the wind has taken off everything so far
# The walk (see _footsteps)
var _last_feet := Vector3.INF
var _last_prints := {}         # [who, left] -> real place of that foot's last print
var _listening := false
var _unwrap := Vector2.ZERO    # world place minus the wrapped flat place, this frame
var _slid := 0.0               # metres slid since the last bit of groove
var _spray_in := 0.0
var _brushed := 0.0            # metres swum along the bottom since the last cloud of sand


func _ready() -> void:
	add_child(_kick)
	_feet = [_texture_of(_make_bare_foot(false)), _texture_of(_make_bare_foot(true))]
	_dab = _texture_of(_make_dab(32))
	var subtract := CanvasItemMaterial.new()
	subtract.blend_mode = CanvasItemMaterial.BLEND_MODE_SUB
	var replace := ShaderMaterial.new()   # writes what it draws, whatever was there
	replace.shader = Shader.new()
	replace.shader.code = "shader_type canvas_item;\nrender_mode blend_disabled, unshaded;\n"
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	var terrain := MaterialLibrary.terrain()
	for size: float in [FAR_SIZES[0], MIDDLE_SIZE, NEAR_SIZE]:
		var layer := Layer.new()
		layer.size = size
		layer.viewport.disable_3d = true
		layer.viewport.transparent_bg = true
		layer.viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
		layer.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		add_child(layer.viewport)
		layer.fade.material = subtract
		layer.fade.visible = false
		layer.viewport.add_child(layer.fade)
		layer.clear.material = replace
		layer.clear.draw.connect(_draw_clear.bind(layer))
		layer.viewport.add_child(layer.clear)
		layer.stamps.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		layer.stamps.material = add
		layer.stamps.draw.connect(_draw_stamps.bind(layer))
		layer.viewport.add_child(layer.stamps)
		layer.washes.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		layer.washes.material = subtract
		layer.washes.draw.connect(func() -> void:
			_draw_marks(layer.washes, layer, layer.new_washes)
			layer.new_washes = [])
		layer.viewport.add_child(layer.washes)
		terrain.set_shader_parameter([&"track_map_far", &"track_map", &"track_map_near"][_layers.size()], layer.viewport.get_texture())
		_layers.append(layer)
	terrain.set_shader_parameter(&"track_size", MIDDLE_SIZE)
	terrain.set_shader_parameter(&"track_size_near", NEAR_SIZE)
	_read_reach()
	_read_quality()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "graphics" and key == "quality":
			_read_quality()
		elif section == "graphics" and key == "object_distance":
			_read_reach())


## The widest map reaches about as far as small things are drawn.
func _read_reach() -> void:
	var reach := float(Settings.get_value("graphics", "object_distance"))
	var size: float = FAR_SIZES[0]
	for choice in FAR_SIZES:
		if choice * 0.4 <= reach:
			size = choice
	_layers[0].size = size
	_centre = Vector2.INF   # drawn anew
	MaterialLibrary.terrain().set_shader_parameter(&"track_size_far", size)


func _read_quality() -> void:
	var pixels := PIXELS[maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))]
	set_process(pixels > 0)   # the ground's shader draws none either (terrain.gdshader)
	if pixels == _pixels:
		return
	_pixels = pixels
	_pending.clear()
	_centre = Vector2.INF   # starts empty
	for layer in _layers:
		layer.viewport.size = Vector2i.ONE * maxi(pixels, 4)
		layer.fade.size = Vector2.ONE * pixels
		layer.viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
		if pixels == 0:
			layer.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


## The world stands still (photo mode's pause): no new prints, none fades or fills in, the dust hangs.
func set_held(on: bool) -> void:
	_held = on
	_kick.set_held(on)


func _process(delta: float) -> void:
	if _held or player == null or not player.is_inside_tree():
		return
	var started := PerfStats.begin()
	_update(delta)
	PerfStats.end(&"Footprints", started)


func _update(delta: float) -> void:
	if not _listening and player.rig() != null:
		player.rig().foot_down.connect(foot_down.bind(0))
		_listening = true
	var feet := player.feet_position()
	var place := physics_world.to_world(feet)
	var flat := Vector2(fposmod(place[0], 4096.0), fposmod(place[2], 4096.0))
	_unwrap = Vector2(place[0], place[2]) - flat
	_follow(flat)
	_kick.light = weather.lighting.cloud_color / 0.62 if weather and weather.lighting else Vector3.ONE
	_forget_far()
	_fill_in(delta)
	_footsteps(feet, flat, delta)
	_keep_pending()
	_sink(delta)
	_wash(delta)
	# A canvas item draws what it drew last time again: so both are drawn anew, empty if nothing
	# is new, and a map is only drawn when there is something to draw.
	for layer in _layers:
		for stamp: Array in _pending:
			if _is_on(layer, stamp[1]):
				layer.new_stamps.append(stamp)
		if not layer.new_washes.is_empty() or not layer.new_stamps.is_empty() or not layer.strips.is_empty() or layer.fade.visible:
			layer.stamps.queue_redraw()
			layer.washes.queue_redraw()
			layer.clear.queue_redraw()
			layer.viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_pending.clear()
	MaterialLibrary.terrain().set_shader_parameter(&"track_centre", _centre)


## Puts down one foot: a print at a flat place (wrapped every 4096 m) pointing at `angle` radians
## on the map. `depth` 0..1; a sprint presses deeper at the toe.
func put_foot(flat: Vector2, angle: float, left: bool, depth := 0.9, length := 1.0) -> void:
	press(_feet[1 if left else 0], flat, angle + PI * 0.5, FOOT_SIZE * Vector2(1.0, length), depth, 0.0, SINKS_IN)


## Presses a mark into the ground at a flat place: `picture` (red the dent, green the rim; see
## _make_bare_foot) `size` metres across, turned `angle` radians, `depth` and `scratch` (on rock) 0..1.
## It presses in over `sinking` seconds, or at once.
func press(picture: Texture2D, flat: Vector2, angle: float, size: Vector2, depth: float, scratch := 0.0, sinking := 0.0) -> void:
	var stamp := [picture, flat, angle, size, depth, scratch, _slope_at(flat)]
	if sinking <= 0.0:
		_pending.append(stamp)
		return
	_keep(stamp)   # as it will be: drawn again whole if it comes back onto a map
	_sinking.append([stamp, 0.0, sinking])


## Water smooths prints over far sooner than the wind fills them in: those on the bed of the sea, a
## lake or a river, and on a beach those the waves run over. The same print is taken off again, a step
## of 1/255 at a time, the finest the maps hold.
func _wash(delta: float) -> void:
	var left: Array[Array] = []
	for one in _wet:
		var note: Array = one[0]
		if _left_of(note) <= 0.0 or not _kept.has(note[3]):
			continue
		left.append(one)
		one[1] += delta * 255.0 / float(one[2])
		var steps := floorf(one[1])
		if steps < 1.0:
			continue
		one[1] -= steps
		var stamp: Array = note[0]
		var off := minf(steps / 255.0, stamp[4])
		stamp[4] -= off
		var piece := stamp.duplicate()
		piece[1] = note[1] - _unwrap
		piece[4] = off
		piece[5] = 0.0
		for layer in _layers:
			if _is_on(layer, piece[1]):
				layer.new_washes.append(piece)
	_wet = left


## Seconds a print lasts at a place on the ground for the water there, 0: it is dry.
func _washed_in(at: Vector3) -> float:
	var altitude := physics_world.get_altitude(at)
	var water := physics_world.get_water(at)
	if water.is_empty():
		return 0.0
	if float(water.level) > altitude + 0.25:
		return UNDER_WATER
	# Where the waves of the sea run up to (surf.gdshaderinc: surf_run_up).
	if water.get("kind", &"sea") == &"sea" and altitude < physics_world.get_surf_reach(at):
		return WASHED
	return UNDER_WATER if float(water.level) > altitude else 0.0


## Draws a little more of each print that is still pressing in (drawing adds up).
func _sink(delta: float) -> void:
	var still: Array = []
	for one: Array in _sinking:
		var before: float = one[1]
		var takes: float = one[2]
		var after := minf(before + delta, takes)
		var share := (after - before) / takes
		var piece: Array = one[0].duplicate()
		piece[4] *= share
		piece[5] *= share
		_pending.append(piece)
		one[1] = after
		if after < takes:
			still.append(one)
	_sinking = still


## A foot of a body came down (CharacterRig.foot_down): `at` the middle of its sole in the scene,
## `heading` the way the body faces. `who`: 0 for the player, else the member (other players).
func foot_down(left: bool, at: Vector3, heading: Vector3, speed: float, who: int) -> void:
	if _centre == Vector2.INF:
		return   # not yet started
	var place := physics_world.to_world(at)
	var real := Vector2(place[0], place[2])
	var flat := real - _unwrap
	if flat.distance_to(_centre) > _layers[0].size * 0.45 or (view != null and view.get_terrain().has_stone_at(real.x, real.y, 0.05)):
		return   # too far, or it stood on a stone
	if absf(physics_world.get_height_above_ground(at)) > 0.1:
		return   # on a deck or a block, not the ground
	var last: Vector2 = _last_prints.get([who, left], Vector2.INF)
	if last != Vector2.INF and last.distance_to(real) < 0.12:
		return   # the same print again: the walk stopped where the foot already was
	_last_prints[[who, left]] = real
	var upright := physics_world.get_upright(at)
	var angle := Vector2(heading.dot(upright.x), heading.dot(upright.z)).angle() + (-TOE_OUT if left else TOE_OUT)
	var running := smoothstep(5.0, 7.5, speed)
	put_foot(flat, angle, left, lerpf(0.85, 1.0, running), lerpf(1.0, 1.1, running))
	var lasts := _washed_in(at)
	if lasts > 0.0:
		_wet.append([_kept_order.back(), 0.0, lasts])
	if speed > SPRINTING and lasts != UNDER_WATER:
		_scuff(flat, angle, speed)


## Metres the ground rises per metre east and south at a flat place.
func _slope_at(flat: Vector2) -> Vector2:
	var at := _scene_place(flat)
	var upright := physics_world.get_upright(at)
	var reach := 0.25
	return Vector2(physics_world.get_ground_height(at + upright.x * reach) - physics_world.get_ground_height(at - upright.x * reach),
		physics_world.get_ground_height(at + upright.z * reach) - physics_world.get_ground_height(at - upright.z * reach)) / (2.0 * reach)


## A flat place near the player as a place on the ground in the scene.
func _scene_place(flat: Vector2) -> Vector3:
	var real := flat + _unwrap
	return physics_world.put_on_ground(physics_world.from_world(real.x, 0.0, real.y), 0.0)


## Keeps the maps around the player: what comes in on one side is cleared first, so prints from
## the other side of the map don't show up again.
func _follow(flat: Vector2) -> void:
	if _centre == Vector2.INF or flat.distance_to(_centre) > NEAR_SIZE * 0.5:
		_centre = flat
		_sinking.clear()   # drawn whole from what is kept
		for layer in _layers:
			layer.strips = [Rect2(0, 0, _pixels, _pixels)]
			layer.new_stamps.clear()
			layer.new_washes.clear()
			var half := Vector2.ONE * (layer.size * 0.5 - EDGE)
			_draw_kept(layer, Rect2(_centre - half, half * 2.0))
		return
	var move := flat - _centre
	for axis in 2:
		if absf(move[axis]) < 1.0:
			continue
		for layer in _layers:
			# The strip between the old and the new far edge, in the wrapped picture.
			var from := _centre[axis] + signf(move[axis]) * layer.size * 0.5
			var start := fposmod(minf(from, from + move[axis]), layer.size) / layer.size * _pixels
			var pixels := absf(move[axis]) / layer.size * _pixels + 2.0
			for part in [[start, minf(pixels, _pixels - start)], [0.0, maxf(0.0, start + pixels - _pixels)]]:
				if part[1] > 0.0:
					layer.strips.append(Rect2(part[0], 0, part[1], _pixels) if axis == 0 else Rect2(0, part[0], _pixels, part[1]))
		for layer in _layers:
			# What lies in the strip that has come in. Kept clear of the edge, so that no print is cut
			# in two by the next strip.
			var half := layer.size * 0.5 - EDGE
			var strip := Rect2(_centre - Vector2.ONE * half, Vector2.ONE * half * 2.0)
			strip.position[axis] = minf(_centre[axis] + signf(move[axis]) * half, _centre[axis] + signf(move[axis]) * half + move[axis])
			strip.size[axis] = absf(move[axis])
			_draw_kept(layer, strip)
		_centre[axis] += move[axis]


func _is_on(layer: Layer, flat: Vector2) -> bool:
	var from := (flat - _centre).abs()
	return maxf(from.x, from.y) < layer.size * 0.5 - EDGE


## Takes note of the prints and scrapes of this frame.
func _keep_pending() -> void:
	for stamp: Array in _pending:
		_keep(stamp)
	while _kept_order.size() - _kept_from > MOST_KEPT:
		_drop_oldest()
	# One at a time is enough to keep up: nothing lasts longer than what came after it, by much.
	if _kept_from < _kept_order.size() and _left_of(_kept_order[_kept_from]) <= 0.0:
		_drop_oldest()
	if _kept_from > 4096:
		_kept_order = _kept_order.slice(_kept_from)
		_kept_from = 0


func _keep(stamp: Array) -> void:
	var real: Vector2 = stamp[1] + _unwrap
	var square := Vector2i((real / KEPT_CELL).floor())
	if not _kept.has(square):
		_kept[square] = []
	var note := [stamp, real, _filled, square]
	_kept[square].append(note)
	_kept_order.append(note)


func _drop_oldest() -> void:
	var note := _kept_order[_kept_from]
	_kept_from += 1
	var square: Vector2i = note[3]
	if not _kept.has(square):
		return   # forgotten already
	var notes: Array = _kept[square]
	if not notes.is_empty() and is_same(notes[0], note):
		notes.pop_front()
	else:
		notes.erase(note)
	if notes.is_empty():
		_kept.erase(square)


## Forgets the prints on ground beyond the widest map: out there small things aren't shown, and
## coming back they are gone. Looks again each time the player has gone a square further.
func _forget_far() -> void:
	var real := _centre + _unwrap
	if real.distance_to(_forgot_at) < KEPT_CELL:
		return
	_forgot_at = real
	var reach := _layers[0].size * 0.5 + KEPT_CELL
	for square: Vector2i in _kept.keys():
		var middle := (Vector2(square) + Vector2(0.5, 0.5)) * KEPT_CELL
		if maxf(absf(middle.x - real.x), absf(middle.y - real.y)) > reach:
			_kept.erase(square)   # their notes stay in _kept_order until their turn, and are passed over


## Depth (or scratch) a kept print still has.
func _left_of(note: Array) -> float:
	return maxf(note[0][4], note[0][5]) - (_filled - float(note[2]))


## Draws what is kept of a piece of ground (flat, around _centre) on a map again.
func _draw_kept(layer: Layer, area: Rect2) -> void:
	var real := Rect2(area.position + _unwrap, area.size)
	var first := Vector2i((real.position / KEPT_CELL).floor())
	var last := Vector2i((real.end / KEPT_CELL).floor())
	for x in range(first.x, last.x + 1):
		for y in range(first.y, last.y + 1):
			for note: Array in _kept.get(Vector2i(x, y), []):
				if not real.has_point(note[1]) or _left_of(note) <= 0.0:
					continue
				var stamp: Array = note[0].duplicate()
				var gone := _filled - float(note[2])
				stamp[1] = note[1] - _unwrap
				stamp[4] = maxf(0.0, stamp[4] - gone)
				stamp[5] = maxf(0.0, stamp[5] - gone)
				layer.new_stamps.append(stamp)


func _draw_clear(layer: Layer) -> void:
	for strip in layer.strips:
		layer.clear.draw_rect(strip, Color(0, 0, 0, 0))
	layer.strips.clear()


## Wind fills prints in, evenly: all the way in `lasts` seconds, quicker the stronger it blows.
## Taken off in whole steps of 1/255, the finest the map holds.
func _fill_in(delta: float) -> void:
	var speed := weather.here.wind.length() if weather else 0.0
	var lasts := lerpf(LONGEST, SHORTEST, smoothstep(4.0, 24.0, speed))
	_fade_due += delta * 255.0 / lasts
	var steps := floorf(_fade_due)
	_fade_due -= steps
	var amount := steps / 255.0
	_filled += amount
	for layer in _layers:
		layer.fade.visible = steps >= 1.0
		layer.fade.color = Color(amount, amount, amount, 1.0)   # the alpha says how much of it is taken off


## What the body does to the ground besides its steps (those come from the rig: foot_down): grooves
## when sliding, the water stirred when wading or swimming.
func _footsteps(feet: Vector3, flat: Vector2, delta: float) -> void:
	if _last_feet == Vector3.INF or feet.distance_to(_last_feet) > 3.0:   # teleported
		_last_feet = feet
		return
	var moved := feet - _last_feet
	_last_feet = feet
	if player.is_sliding() and not player.is_on_ground():   # too steep to stand on: grooves, no steps
		_slide_along(flat, moved, delta)
		return
	var wading := physics_world.get_water_level(feet) - physics_world.get_altitude(feet) > 0.25
	if player.is_swimming() or wading:
		_brush(feet, moved, delta)


## Sliding down a steep slope: both feet drag a groove, and what lies there sprays ahead.
func _slide_along(flat: Vector2, moved: Vector3, delta: float) -> void:
	var upright := physics_world.get_upright(player.feet_position())
	var along := Vector2(moved.dot(upright.x), moved.dot(upright.z))
	_slid += along.length()
	_spray_in -= delta
	if _slid < 0.12 or along.length() < 0.001:
		return
	var angle := along.angle()
	var rise := _slope_at(flat)
	for left: bool in [false, true]:
		_pending.append([_dab, flat + _beside(angle, left), angle + PI * 0.5, Vector2(0.13, _slid * sqrt(1.0 + rise.length_squared()) + 0.12), 0.45, 0.0, rise])
	_slid = 0.0
	if _spray_in <= 0.0 and _may_kick():
		_spray_in = 0.1
		var speed := moved.length() / maxf(delta, 0.001)
		var kind := _kind_at(flat)
		var normal := (upright.y - upright.x * rise.x - upright.z * rise.y).normalized()
		_kick.burst(_scene_place(flat) + normal * 0.03, normal, moved.normalized() * minf(speed, 5.0) * 0.6 + normal * 1.2, _color_at(flat, kind),
			{"amount": 0.7 * _looseness(kind), "patch": Vector2(0.2, 0.1), "scatter": 0.6, "lasts": 0.7})


## Whoever swims close to the bottom or wades through water, of whatever kind, stirs it up: a cloud of sand that hangs behind, sinks and is gone.
func _brush(feet: Vector3, moved: Vector3, delta: float) -> void:
	_brushed += moved.length()
	if _brushed < BRUSH_EVERY or physics_world.get_height_above_ground(feet) > BRUSH_WITHIN or not _may_kick():
		return
	_brushed = 0.0
	var speed := moved.length() / maxf(delta, 0.001)
	var upright := physics_world.get_upright(feet)
	var place := physics_world.to_world(feet)
	var flat := Vector2(place[0], place[2]) - _unwrap
	var rise := _slope_at(flat)
	var normal := (upright.y - upright.x * rise.x - upright.z * rise.y).normalized()
	var deep := maxf(0.0, physics_world.get_water_level(feet) - place[1])
	_kick.light *= Vector3(1.4, 1.6, 1.7) * exp(-deep * 0.02)   # less light gets down there
	var flow: Vector2 = physics_world.get_water(feet).get("flow", Vector2.ZERO)
	_kick.burst(_scene_place(flat) + normal * 0.03, normal, -moved.normalized() * minf(speed, 4.0) * 0.55 + normal * 1.7,
		_color_at(flat, _kind_at(flat)).lerp(GroundKick.SAND, 0.5),
		{"width": 0.085, "lasts": 1.6, "weight": 0.9, "drag": 2.0, "scatter": 1.0, "patch": Vector2(0.35, 0.3), "drift": upright.x * flow.x + upright.z * flow.y})


## A foot that pushes off in a sprint scuffs the ground: grains fly backward from its heel.
func _scuff(at: Vector2, heading: float, speed: float) -> void:
	var real := at + _unwrap
	if not _may_kick() or view.get_terrain().has_stone_at(real.x, real.y, 0.05):
		return
	var place := _scene_place(at - Vector2.from_angle(heading) * FOOT_SIZE.y * 0.4)
	if physics_world.get_water_level(place) > physics_world.get_altitude(place):
		return   # wading
	var upright := physics_world.get_upright(place)
	var rise := _slope_at(at)
	var normal := (upright.y - upright.x * rise.x - upright.z * rise.y).normalized()
	var back := -(upright.x * cos(heading) + upright.z * sin(heading)).slide(normal).normalized()
	var kind := _kind_at(at)
	var drift := Vector3.ZERO
	if weather:
		drift = (upright.x * weather.here.wind.x + upright.z * weather.here.wind.y) * 0.25
	_kick.burst(place + normal * 0.02, normal, (back * 1.5 + normal * 1.1) * speed / 7.5 * 1.35, _color_at(at, kind),
		{"amount": _looseness(kind), "scatter": 0.35, "drift": drift})


func _may_kick() -> bool:
	return view != null and bool(Settings.get_value("graphics", "effects"))


func _kind_at(flat: Vector2) -> Color:
	var real := flat + _unwrap
	return view.ground_kind(real.x, real.y)


## What comes off the ground here: its own colour, thinner the less loose it is.
func _color_at(flat: Vector2, kind: Color) -> Color:
	var real := flat + _unwrap
	var color := view.ground_color(real.x, real.y)
	color.a = GroundKick.color_of(kind).a
	return color


## How much comes off this ground: plenty of sand and snow, a little soil, next to nothing of rock.
static func _looseness(kind: Color) -> float:
	return lerpf(0.22, 1.0, maxf(kind.g, kind.b)) * (1.0 - 0.8 * kind.r)


static func _texture_of(image: Image) -> ImageTexture:
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## Offset from the line of the walk to the given foot, on the map.
func _beside(heading: float, left: bool) -> Vector2:
	var forward := Vector2.from_angle(heading)
	return Vector2(forward.y, -forward.x) * (FOOT_APART if left else -FOOT_APART)


func _draw_stamps(layer: Layer) -> void:
	_draw_marks(layer.stamps, layer, layer.new_stamps)
	layer.new_stamps = []


func _draw_marks(on: Node2D, layer: Layer, marks: Array) -> void:
	var per_metre := _pixels / layer.size
	for stamp: Array in marks:
		var flat: Vector2 = stamp[1]
		var depth: float = stamp[4]
		var slope: Vector2 = stamp[6]
		var at := Vector2(fposmod(flat.x, layer.size), fposmod(flat.y, layer.size)) * per_metre
		var pixels: Vector2 = stamp[3] * per_metre
		# On the wide map a print is smaller than a pixel: fainter instead, or it would fall between them.
		var shown := pixels.max(Vector2.ONE * 1.3)
		var faint := minf(1.0, pixels.x * pixels.y / (shown.x * shown.y) * 1.6)
		pixels = shown
		depth *= faint
		var reach := pixels.length()
		# On a slope: shorter on the map along the way up, so that it has its true size on the ground.
		var turn := Transform2D(stamp[2], Vector2.ZERO)
		var steep := slope.length()
		if steep > 0.02:
			var up := slope.angle()
			turn = Transform2D(up, Vector2.ZERO) * Transform2D().scaled(Vector2(1.0 / sqrt(1.0 + steep * steep), 1.0)) * Transform2D(-up, Vector2.ZERO) * turn
		# Drawn up to four times so that prints on the picture's edge go on at the other side.
		for dx in [0.0, -_pixels, _pixels]:
			for dy in [0.0, -_pixels, _pixels]:
				var p: Vector2 = at + Vector2(dx, dy)
				if p.x < -reach or p.y < -reach or p.x > _pixels + reach or p.y > _pixels + reach:
					continue
				turn.origin = p
				on.draw_set_transform_matrix(turn)
				on.draw_texture_rect(stamp[0], Rect2(-pixels * 0.5, pixels), false, Color(depth, depth, stamp[5] * faint, 1.0))
	on.draw_set_transform_matrix(Transform2D.IDENTITY)


## A bare foot, toe up: five toes, the big one inside, and one flat sole from the ball to the heel,
## bowed a little to the outside where the arch stands off the ground; a rim of pushed-aside sand
## round it. Red = depth, green = rim.
static func _make_bare_foot(left: bool) -> Image:
	var width := FOOT_PIXELS.x
	var height := FOOT_PIXELS.y
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	# Toes: middle across (+ outside), middle along (0 toe .. 1 heel), half sizes, depth.
	var toes := [
		[-0.4, 0.1, 0.19, 0.075, 1.0],    # big toe
		[-0.08, 0.075, 0.12, 0.055, 0.85],
		[0.17, 0.095, 0.11, 0.05, 0.8],
		[0.38, 0.13, 0.1, 0.045, 0.75],
		[0.56, 0.175, 0.09, 0.04, 0.7],   # little toe
	]
	for y in height:
		for x in width:
			var u := (x + 0.5) / width * 2.0 - 1.0        # across, -1..1: + is the outside of the foot
			if left:
				u = -u
			var v := ((y + 0.5) / height - 0.07) / 0.86   # 0 toe .. 1 heel (with room for the rim)
			# The sole: one flat shape from the ball to the heel, its middle bowed a little to the
			# outside (the arch side curves in), narrower at the heel, round at both ends.
			var t := clampf((v - 0.3) / 0.6, 0.0, 1.0)
			var middle := 0.02 + 0.1 * sin(PI * t)
			var half := lerpf(0.6, 0.4, t) * (1.0 - 0.08 * sin(PI * t))
			var beyond := 0.0
			if v < 0.36:
				beyond = (0.36 - v) / 0.13
			elif v > 0.8:
				beyond = (v - 0.8) / 0.13
			var d := Vector2((u - middle) / half, beyond).length()
			var near := 1.0 - d                           # > 0 inside; toward -1 away from it all
			var depth := 0.9 * smoothstep(0.0, 0.2, near)
			for toe: Array in toes:
				var e := Vector2((u - float(toe[0])) / float(toe[2]), (v - float(toe[1])) / float(toe[3])).length()
				near = maxf(near, 1.0 - e)
				depth = maxf(depth, float(toe[4]) * smoothstep(0.0, 0.25, 1.0 - e))
			var rim := smoothstep(-0.6, -0.1, near) * (1.0 - smoothstep(-0.1, 0.05, near)) * 0.7
			image.set_pixel(x, y, Color(depth, rim, 0.0, 1.0))
	return image


## A boot's sole, toe up (BOOT_SIZE): a round toe and broad ball, a narrow waist, a separate heel,
## deep tread blocks in rows with grooves between them, and a rim of pushed-aside sand round the
## edge, highest behind the heel and outside the ball. Red = depth, green = rim. For when the
## character wears boots: not used yet.
static func _make_boot(left: bool) -> Image:
	var width := FOOT_PIXELS.x
	var height := FOOT_PIXELS.y
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	for y in height:
		for x in width:
			var u := (x + 0.5) / width * 2.0 - 1.0        # across, -1..1: + is the outside of the foot
			if left:
				u = -u
			var v := ((y + 0.5) / height - 0.07) / 0.86   # 0 toe .. 1 heel (with room for the rim)
			# Half the width of the sole along it, and how far its middle bends inward at the ball.
			var half := 0.74
			half = lerpf(half, 0.46, smoothstep(0.36, 0.56, v))
			half = lerpf(half, 0.56, smoothstep(0.68, 0.8, v))
			half *= sqrt(clampf(1.0 - pow(1.0 - clampf(v / 0.2, 0.0, 1.0), 2.0), 0.0, 1.0))
			half *= sqrt(clampf(1.0 - pow(clampf((v - 0.88) / 0.12, 0.0, 1.0), 2.0), 0.0, 1.0))
			var middle := -0.12 * smoothstep(0.6, 0.15, v) + 0.05 * smoothstep(0.35, 0.55, v) * smoothstep(0.8, 0.65, v)
			var aside := absf(u - middle)
			var edge := half - aside                      # > 0 inside the sole
			if v < 0.0 or v > 1.0:
				edge = -aside * 0.6 - maxf(-v, v - 1.0) * 4.0
			var inside := smoothstep(-0.03, 0.05, edge)
			# Tread: the waist stands off the ground, blocks in rows slanted away from the middle.
			var waist := smoothstep(0.46, 0.52, v) * smoothstep(0.73, 0.67, v)
			var row := fposmod(v * 9.5 + aside * 0.9, 1.0)
			var groove := smoothstep(0.0, 0.1, row) * smoothstep(0.42, 0.3, row)                        # between rows
			groove = maxf(groove, smoothstep(0.1, 0.05, aside) * (1.0 - smoothstep(0.7, 0.75, v)))      # down the middle
			groove *= smoothstep(0.06, 0.16, edge)                                                      # a plain edge around it
			var depth := inside * (1.0 - 0.45 * groove) * (1.0 - 0.6 * waist)
			depth *= lerpf(1.0, 0.88, smoothstep(0.1, 0.5, v))                                           # the toe digs in
			var rim := smoothstep(-0.3, -0.06, edge) * (1.0 - smoothstep(-0.05, 0.03, edge))
			rim *= 0.65 + 0.35 * maxf(smoothstep(0.85, 1.0, v), smoothstep(0.2, 0.7, u) * smoothstep(0.5, 0.2, v))
			image.set_pixel(x, y, Color(depth, rim, 0.0, 1.0))
	return image


## A soft-edged dab for scrapes, with a low ridge along its sides.
static func _make_dab(size: int) -> Image:
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := (Vector2(x + 0.5, y + 0.5) / size * 2.0 - Vector2.ONE).abs()
			var depth := (1.0 - smoothstep(0.55, 0.85, d.x)) * (1.0 - smoothstep(0.75, 1.0, d.y))
			var rim := smoothstep(0.7, 0.88, d.x) * (1.0 - smoothstep(0.9, 1.0, d.x)) * (1.0 - smoothstep(0.75, 1.0, d.y)) * 0.6
			# Blue: a few thin scratches along it, for rock (the draw colour scales it).
			var lines := smoothstep(0.55, 0.95, sin(float(x) * 2.3 + sin(float(y) * 0.4) * 1.5)) * (1.0 - smoothstep(0.6, 0.95, d.x)) * (1.0 - smoothstep(0.7, 1.0, d.y))
			image.set_pixel(x, y, Color(depth, rim, lines, 1.0))

	return image
