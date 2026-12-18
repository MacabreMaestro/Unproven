class_name Tracks
extends Node
## Footprints and scrapes in sand, snow and (faintly) grass, and scratches on rock. They are drawn as dents into a picture of the ground
## around the player (the track map, covering SIZE metres and wrapping around), and the ground's
## shader (terrain.gdshader) lights them as if they were real: a dent (red) with a rim of pushed-
## aside sand or snow (green), the side nearer the sun throwing a shadow into it, and a touch of
## parallax. The ground itself and what collides with it don't change.
##
## Steps come from a simple model of two feet: a step is as long as the speed asks (walking to
## sprinting, smoothly in between), feet are put down alternately beside the line of the walk and
## point the way the body faces (so walking backwards or sideways looks like it), turn by at most
## STEP_TURN per step, and a closing step brings the feet together when the walk stops. Prints
## fill in again over time: minutes in still air, seconds in a strong wind (blown sand and snow).
## Blocks that slide or tumble over the ground leave scrapes, and pale scratches on rock (blue),
## the harder the faster and steeper they hit. On a slope each step also slides a little downhill.
## A foot that lands on a stone leaves nothing (it stood on the stone), and every step kicks up a
## small puff of whatever the ground is. Only near the player.
##
## Cost: the map is only drawn on frames when something changes (a print, a strip coming in, the
## wind filling everything in by one step), 8 bits a channel; its size follows the graphics quality.
##
## Multiplayer: purely local. Every machine stamps the prints of the players and blocks it sees.
## Later: the feet of the real character model, and other characters, call put_foot().

const SIZE := 64.0                              # metres the map covers; ORIGIN_STEP (4096) is a multiple of it
const PIXELS: Array[int] = [0, 2048, 3072, 3072]   # per Settings.QUALITY_TIERS (low: no prints): 2 cm each at the best
const FOOT_APART := 0.12       # metres from the line of the walk to each foot
const FOOT_SIZE := Vector2(0.17, 0.36)          # a man's boot, with the sand it pushes aside
const TOE_OUT := 0.1           # radians each foot points outward
const STEP_TURN := 0.6         # radians a foot can point away from the one before
const LONGEST := 300.0         # seconds a print lasts in still air
const SHORTEST := 25.0         # and in a gale: long enough to see where one just walked
const BLOCKS_EVERY := 0.05     # seconds between looks at the blocks

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var blocks: BlockStore
@export var weather: Weather
@export var view: WorldView   # what the ground is, and where stones lie

var texture: ViewportTexture

var _pixels := 2048
var _viewport: SubViewport
var _fade: ColorRect           # takes one step of depth off everything, when one is due
var _clear: Node2D             # empties strips that come into the map from the far side
var _stamps: Node2D            # draws new prints
var _foot := ImageTexture.new()
var _dab := ImageTexture.new()
var _fade_due := 0.0           # steps of 1/255 the wind has filled in and that haven't been taken off yet
var _centre := Vector2.INF     # flat place the map is around, metres
var _pending: Array = []       # [texture, flat place, angle, size, depth]
var _strips: Array[Rect2] = []
var _block_last := {}          # body id -> its last place
var _blocks_in := 0.0
# The walk (see _footsteps)
var _last_feet := Vector3.INF
var _travelled := 0.0          # metres since the last step
var _left := false             # the next foot is the left one
var _heading := INF            # radians on the map: where the body faces, eased
var _last_angle := INF         # of the last print
var _last_print := Vector2.INF
var _still_for := 0.0
var _since_step := 0.0
var _closed := true            # feet are together (no closing step needed)
var _unwrap := Vector2.ZERO    # world place minus the wrapped flat place, this frame
var _puffs: Array[GPUParticles3D] = []
var _next_puff := 0

const PUFFS := 6               # one-shot bursts in turn, so quick steps don't cut each other off
const SAND_PUFF := Color(0.8, 0.66, 0.48, 0.55)
const SNOW_PUFF := Color(0.95, 0.97, 1.0, 0.7)
const DUST_PUFF := Color(0.5, 0.45, 0.36, 0.25)


func _ready() -> void:
	_make_puffs()
	_viewport = SubViewport.new()
	_viewport.disable_3d = true
	_viewport.transparent_bg = true
	_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_viewport)
	_fade = ColorRect.new()
	var subtract := CanvasItemMaterial.new()
	subtract.blend_mode = CanvasItemMaterial.BLEND_MODE_SUB
	_fade.material = subtract
	_fade.visible = false
	_viewport.add_child(_fade)
	_clear = Node2D.new()
	var replace := ShaderMaterial.new()   # writes what it draws, whatever was there
	replace.shader = Shader.new()
	replace.shader.code = "shader_type canvas_item;\nrender_mode blend_disabled, unshaded;\n"
	_clear.material = replace
	_clear.draw.connect(_draw_clear)
	_viewport.add_child(_clear)
	_stamps = Node2D.new()
	_stamps.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_stamps.material = add
	_stamps.draw.connect(_draw_stamps)
	_viewport.add_child(_stamps)
	texture = _viewport.get_texture()
	var terrain := MaterialLibrary.terrain()
	terrain.set_shader_parameter(&"track_map", texture)
	terrain.set_shader_parameter(&"track_size", SIZE)
	_read_quality()
	Settings.changed.connect(func(section: String, key: String, _value: Variant) -> void:
		if section == "graphics" and key == "quality":
			_read_quality())


func _read_quality() -> void:
	_pixels = PIXELS[maxi(0, Settings.QUALITY_TIERS.find(str(Settings.get_value("graphics", "quality"))))]
	set_process(_pixels > 0)   # the ground's shader draws none either (terrain.gdshader)
	if _pixels == 0:
		_viewport.size = Vector2i(4, 4)
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_pending.clear()
		return
	if _viewport.size.x != _pixels:
		# The boot and the dab are made at twice the size they are drawn on the map: drawn much
		# smaller, their tread would flicker into stripes along the sides.
		var foot := FOOT_SIZE / SIZE * _pixels * 2.0
		_foot = ImageTexture.create_from_image(_make_foot(maxi(8, ceili(foot.x)), maxi(16, ceili(foot.y))))
		_dab = ImageTexture.create_from_image(_make_dab(maxi(8, ceili(foot.x))))
		_viewport.size = Vector2i(_pixels, _pixels)
		_fade.size = Vector2(_pixels, _pixels)
		_centre = Vector2.INF   # starts empty
		_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE


func _process(delta: float) -> void:
	if player == null or not player.is_inside_tree():
		return
	var started := PerfStats.begin()
	_update(delta)
	PerfStats.end(&"Footprints", started)


func _update(delta: float) -> void:
	var feet := player.feet_position()
	var place := physics_world.to_world(feet)
	var flat := Vector2(fposmod(place[0], 4096.0), fposmod(place[2], 4096.0))
	_unwrap = Vector2(place[0], place[2]) - flat
	_follow(flat)
	_fill_in(delta)
	_footsteps(feet, flat, delta)
	_blocks_in -= delta
	if _blocks_in <= 0.0:
		_blocks_in = BLOCKS_EVERY
		_scrapes()
	# A canvas item draws what it drew last time again: so both are drawn anew, empty if nothing
	# is new, and the map is only drawn when there is something to draw.
	if not _pending.is_empty() or not _strips.is_empty() or _fade.visible:
		_stamps.queue_redraw()
		_clear.queue_redraw()
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	MaterialLibrary.terrain().set_shader_parameter(&"track_centre", _centre)


## Puts down one foot: a print at a flat place (wrapped every 4096 m) pointing at `angle` radians
## on the map. `depth` 0..1; a sprint presses deeper at the toe.
func put_foot(flat: Vector2, angle: float, left: bool, depth := 0.9, length := 1.0) -> void:
	_pending.append([_foot, flat, angle + PI * 0.5, FOOT_SIZE * Vector2(-1.0 if left else 1.0, length), depth])


## A step of another player at a place in the world, heading `angle` on the map.
func step_of_other(place: PackedFloat64Array, angle: float, left: bool) -> void:
	var at := Vector2(place[0] - _unwrap.x, place[2] - _unwrap.y)
	if _centre == Vector2.INF or at.distance_to(_centre) > SIZE * 0.45 or (view != null and view.get_terrain().has_stone_at(place[0], place[2], 0.05)):
		return
	at += _beside(angle, left)
	put_foot(at, angle + (-TOE_OUT if left else TOE_OUT), left)
	_puff(at)


## Keeps the map around the player: what comes in on one side is cleared first, so prints from
## SIZE metres away don't show up again.
func _follow(flat: Vector2) -> void:
	if _centre == Vector2.INF or flat.distance_to(_centre) > SIZE:
		_centre = flat
		_strips = [Rect2(0, 0, _pixels, _pixels)]
		return
	var move := flat - _centre
	if absf(move.x) < 2.0 and absf(move.y) < 2.0:
		return
	# The strip between the old and the new far edge, in the wrapped picture.
	for axis in 2:
		if absf(move[axis]) < 2.0:
			continue
		var from := _centre[axis] + signf(move[axis]) * SIZE * 0.5
		var to := from + move[axis]
		var a := minf(from, to)
		var length := absf(move[axis])
		var start := fposmod(a, SIZE) / SIZE * _pixels
		var pixels := length / SIZE * _pixels + 2.0
		for part in [[start, minf(pixels, _pixels - start)], [0.0, maxf(0.0, start + pixels - _pixels)]]:
			if part[1] > 0.0:
				_strips.append(Rect2(part[0], 0, part[1], _pixels) if axis == 0 else Rect2(0, part[0], _pixels, part[1]))
		_centre[axis] += move[axis]


func _draw_clear() -> void:
	for strip in _strips:
		_clear.draw_rect(strip, Color(0, 0, 0, 0))
	_strips.clear()


## Wind fills prints in, evenly: all the way in `lasts` seconds, quicker the stronger it blows.
## Taken off in whole steps of 1/255, the finest the map holds.
func _fill_in(delta: float) -> void:
	var speed := weather.here.wind.length() if weather else 0.0
	var lasts := lerpf(LONGEST, SHORTEST, smoothstep(4.0, 24.0, speed))
	_fade_due += delta * 255.0 / lasts
	var steps := floorf(_fade_due)
	_fade.visible = steps >= 1.0
	if _fade.visible:
		_fade_due -= steps
		var amount := steps / 255.0
		_fade.color = Color(amount, amount, amount, 1.0)   # the alpha says how much of it is taken off


## The walk, as two feet (see the class description).
func _footsteps(feet: Vector3, flat: Vector2, delta: float) -> void:
	var facing := _facing(feet)
	if _last_feet == Vector3.INF or feet.distance_to(_last_feet) > 3.0:   # teleported
		_last_feet = feet
		_travelled = 0.0
		_heading = facing
		_last_angle = INF
		_closed = true
		return
	var moved := feet - _last_feet
	_last_feet = feet
	_since_step += delta
	_heading = rotate_toward(_heading, facing, delta * 4.0)   # the body turns at most this quickly
	if not player.is_on_ground() or player.is_swimming():
		return
	var upright := physics_world.get_upright(feet)
	var along := Vector2(moved.dot(upright.x), moved.dot(upright.z))
	var speed := along.length() / maxf(delta, 0.0001)
	_travelled += along.length()
	var turned := absf(angle_difference(_last_angle, _heading)) if _last_angle != INF else 0.0
	if speed < 0.25:
		_still_for += delta
		# Coming to a stop: the back foot is brought up beside the front one, once.
		if _still_for > 0.25 and not _closed and _last_print != Vector2.INF:
			_step(_last_print + _beside(_heading, _left) * 2.0, _heading, 0.75, 1.0)
			_closed = true
		# Turning on the spot: a small step now and then.
		if turned > 0.8 and _since_step > 0.35:
			_step(flat + _beside(_heading, _left), _heading, 0.6, 1.0)
		return
	_still_for = 0.0
	var stride := _stride(speed)
	if _travelled < stride and (turned < 0.9 or _since_step < 0.2):
		return
	_travelled = fmod(_travelled, stride) if _travelled >= stride else 0.0
	var running := smoothstep(5.0, 7.5, speed)
	_step(flat + _beside(_heading, _left), _heading, lerpf(0.85, 1.0, running), lerpf(1.0, 1.15, running))
	_closed = false


## Metres from one foot to the next at this speed: a walk, a run and a sprint, smoothly.
func _stride(speed: float) -> float:
	var length := clampf(0.45 + 0.155 * speed, 0.6, 1.65)
	return length * (0.7 if player.is_crouched() else 1.0)


func _step(at: Vector2, heading: float, depth: float, length: float) -> void:
	var angle := heading + (-TOE_OUT if _left else TOE_OUT)
	if _last_angle != INF:   # a foot doesn't turn further than this from the last one
		angle = _last_angle + clampf(angle_difference(_last_angle, angle), -STEP_TURN, STEP_TURN)
	var real := at + _unwrap
	var on_stone := view != null and view.get_terrain().has_stone_at(real.x, real.y, 0.05)
	if not on_stone:
		put_foot(at, angle, _left, depth, length)
		_slide(at, depth)
		if physics_world.get_water_level(player.feet_position()) < physics_world.get_altitude(player.feet_position()):
			_puff(at)   # not while wading
	_last_angle = angle
	_last_print = at
	_left = not _left
	_since_step = 0.0


## On a slope a foot slides a little downhill as it comes down: a shallow smear below the print,
## longer the steeper it is (none below about 8 degrees). The print itself stays flat.
func _slide(at: Vector2, depth: float) -> void:
	var feet := player.feet_position()
	var upright := physics_world.get_upright(feet)
	var reach := 0.5
	var east := physics_world.get_ground_height(feet + upright.x * reach) - physics_world.get_ground_height(feet - upright.x * reach)
	var south := physics_world.get_ground_height(feet + upright.z * reach) - physics_world.get_ground_height(feet - upright.z * reach)
	var rise := Vector2(east, south) / (2.0 * reach)   # metres up per metre across
	var steep := rise.length()
	if steep < 0.15:
		return
	var down := -rise / steep
	var length := clampf((steep - 0.15) * 0.6, 0.04, 0.3)
	var from := at + down * (FOOT_SIZE.y * 0.35 + length * 0.5)
	_pending.append([_dab, from, down.angle() + PI * 0.5, Vector2(FOOT_SIZE.x * 0.85, length + 0.08), depth * 0.35])


## A small puff of sand, snow or dust where a foot comes down.
func _puff(at: Vector2) -> void:
	if _puffs.is_empty() or view == null or not Settings.get_value("graphics", "effects"):
		return
	var real := at + _unwrap
	var kind := view.ground_kind(real.x, real.y)
	var color := DUST_PUFF.lerp(SAND_PUFF, kind.g).lerp(SNOW_PUFF, kind.b)
	var puff := _puffs[_next_puff]
	_next_puff = (_next_puff + 1) % PUFFS
	var feet := player.feet_position()
	var upright := physics_world.get_upright(feet)
	var offset := at - Vector2(fposmod(physics_world.to_world(feet)[0], 4096.0), fposmod(physics_world.to_world(feet)[2], 4096.0))
	var place := feet + upright.x * offset.x + upright.z * offset.y + upright.y * 0.03
	puff.global_transform = Transform3D(upright, place)
	(puff.process_material as ParticleProcessMaterial).color = color
	puff.amount_ratio = lerpf(0.5, 1.0, maxf(kind.g, kind.b)) * (1.0 - 0.7 * kind.r)
	puff.restart()


func _make_puffs() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(0.09, 0.09)
	var look := StandardMaterial3D.new()
	look.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.vertex_color_use_as_albedo = true
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.albedo_texture = _soft_dot(16)
	quad.material = look
	for i in PUFFS:
		var particles := GPUParticles3D.new()
		var motion := ParticleProcessMaterial.new()
		motion.direction = Vector3(0.0, 1.0, 0.0)
		motion.spread = 70.0
		motion.initial_velocity_min = 0.25
		motion.initial_velocity_max = 0.7
		motion.gravity = Vector3(0.0, -1.2, 0.0)
		motion.damping_min = 1.5
		motion.damping_max = 2.5
		motion.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		motion.emission_sphere_radius = 0.08
		motion.scale_min = 0.6
		motion.scale_max = 1.4
		var fade := Gradient.new()
		fade.set_color(0, Color(1, 1, 1, 1))
		fade.set_color(1, Color(1, 1, 1, 0))
		var ramp := GradientTexture1D.new()
		ramp.gradient = fade
		motion.color_ramp = ramp
		particles.process_material = motion
		particles.draw_pass_1 = quad
		particles.amount = 7
		particles.lifetime = 0.7
		particles.one_shot = true
		particles.explosiveness = 0.9
		particles.emitting = false
		particles.local_coords = false
		particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		particles.visibility_aabb = AABB(Vector3(-1, -0.5, -1), Vector3(2, 1.5, 2))
		add_child(particles)
		_puffs.append(particles)


static func _soft_dot(size: int) -> ImageTexture:
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := (Vector2(x + 0.5, y + 0.5) / size * 2.0 - Vector2.ONE).length()
			image.set_pixel(x, y, Color(1, 1, 1, pow(clampf(1.0 - d, 0.0, 1.0), 1.5)))
	return ImageTexture.create_from_image(image)


## Offset from the line of the walk to the given foot, on the map.
func _beside(heading: float, left: bool) -> Vector2:
	var forward := Vector2.from_angle(heading)
	return Vector2(forward.y, -forward.x) * (FOOT_APART if left else -FOOT_APART)


## Where the body faces, as an angle on the map (east = 0, south = PI / 2).
func _facing(feet: Vector3) -> float:
	var upright := physics_world.get_upright(feet)
	var forward := player.global_basis * (Basis(Vector3.UP, player.yaw) * Vector3.FORWARD)
	return Vector2(forward.dot(upright.x), forward.dot(upright.z)).angle()


## Blocks that move along the ground leave scrapes: dabs as wide as the block, close together.
func _scrapes() -> void:
	if blocks == null:
		return
	var feet := player.feet_position()
	var seen := {}
	for id: int in blocks.ids_near(feet, SIZE * 0.45):
		var at := blocks.get_transform_of(id).origin
		seen[id] = true
		var last: Variant = _block_last.get(id)
		_block_last[id] = at
		if last == null or at.distance_to(last) < 0.02 or at.distance_to(last) > 2.0:
			continue
		if physics_world.get_height_above_ground(at) > BlockCatalog.SIZE * 0.8:
			continue
		var place := physics_world.to_world(at)
		var flat := Vector2(fposmod(place[0], 4096.0), fposmod(place[2], 4096.0))
		var upright := physics_world.get_upright(at)
		var way := at - (last as Vector3)
		var angle := Vector2(way.dot(upright.x), way.dot(upright.z)).angle()
		var length := maxf(BlockCatalog.SIZE, Vector2(way.dot(upright.x), way.dot(upright.z)).length() + BlockCatalog.SIZE * 0.6)
		# On rock: pale scratches, harder the faster it goes and the steeper it comes down.
		var speed := way.length() / BLOCKS_EVERY
		var down := maxf(-way.dot(upright.y), 0.0) / BLOCKS_EVERY
		var scratch := clampf(smoothstep(0.5, 6.0, speed) * 0.6 + smoothstep(1.0, 8.0, down) * 0.5, 0.0, 1.0)
		_pending.append([_dab, flat, angle + PI * 0.5, Vector2(BlockCatalog.SIZE * 1.05, length), 0.55, scratch])
	for id: int in _block_last.keys():
		if not seen.has(id):
			_block_last.erase(id)


func _draw_stamps() -> void:
	for stamp: Array in _pending:
		var flat: Vector2 = stamp[1]
		var size: Vector2 = stamp[3]
		var depth: float = stamp[4]
		var at := Vector2(fposmod(flat.x, SIZE), fposmod(flat.y, SIZE)) / SIZE * _pixels
		var pixels := size / SIZE * _pixels
		# Drawn up to four times so that prints on the picture's edge go on at the other side.
		for dx in [0.0, -_pixels, _pixels]:
			for dy in [0.0, -_pixels, _pixels]:
				var p: Vector2 = at + Vector2(dx, dy)
				var reach := pixels.length()
				if p.x < -reach or p.y < -reach or p.x > _pixels + reach or p.y > _pixels + reach:
					continue
				_stamps.draw_set_transform(p, stamp[2], Vector2.ONE)
				var scratch: float = stamp[5] if stamp.size() > 5 else 0.0
				_stamps.draw_texture_rect(stamp[0], Rect2(-pixels * 0.5, pixels), false, Color(depth, depth, scratch, 1.0))
	_stamps.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_pending.clear()


## A boot's sole, toe up: heel and ball deepest, the arch shallower, lugs of tread across and a
## rim of pushed-aside sand round the edge. Red = depth, green = rim.
static func _make_foot(width: int, height: int) -> Image:
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	for y in height:
		for x in width:
			var u := (x + 0.5) / width * 2.0 - 1.0     # across, -1..1
			var v := (y + 0.5) / height                 # 0 toe .. 1 heel (with room for the rim)
			var sole_v := (v - 0.06) / 0.88
			# Half width of the sole along it: round toe, broad ball, narrow waist, round heel.
			var half := lerpf(0.78, 0.6, smoothstep(0.35, 0.58, sole_v)) * (1.0 - 0.22 * smoothstep(0.86, 1.0, sole_v))
			half = lerpf(half, 0.68, smoothstep(0.7, 0.82, sole_v))
			half *= sqrt(clampf(sole_v / 0.14, 0.0, 1.0)) * sqrt(clampf((1.0 - sole_v) / 0.08, 0.0, 1.0))
			var across := absf(u + 0.1 * (1.0 - sole_v))   # the big toe side leans in
			var edge := half - across                       # > 0 inside the sole
			var inside := smoothstep(-0.02, 0.06, edge)
			var press := lerpf(1.0, 0.6, smoothstep(0.4, 0.5, sole_v) * smoothstep(0.7, 0.6, sole_v))   # the arch
			# Lugs about 8 cm apart: finer would only flicker on a map of 2 cm pixels.
			var lugs := 0.8 + 0.2 * smoothstep(-0.5, 0.5, sin(sole_v * 28.0 + absf(u) * 2.0))
			var depth := inside * press * lugs
			var rim := smoothstep(-0.22, -0.04, edge) * (1.0 - smoothstep(-0.04, 0.04, edge)) * 0.9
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
