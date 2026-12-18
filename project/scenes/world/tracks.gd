class_name Tracks
extends Node
## Footprints and scrapes in sand and snow. They are drawn as dents into a picture of the ground
## around the player (the track map: a float texture covering SIZE metres, wrapping around), and
## the ground's shader (terrain.gdshader) lights the dents as if they were real: their sides catch
## the light, the side nearer the sun throws a shadow into them. The ground itself and what
## collides with it don't change.
##
## Prints merge where they overlap, follow the way the player walks, and fill in again over time:
## minutes in still air, seconds in a strong wind (blown sand and snow). Blocks that slide or
## tumble over the ground leave scrapes. Only near the player; far away nothing is kept.
##
## Multiplayer: purely local. Every machine stamps the prints of the players and blocks it sees.

const SIZE := 32.0             # metres the map covers; ORIGIN_STEP (4096) is a multiple of it
const PIXELS := 2048           # 1.6 cm each: enough for the shape of a boot
const STRIDE := 0.72           # metres between two footprints
const FOOT_APART := 0.13       # metres from the middle of the walk to each foot
const FOOT_SIZE := Vector2(0.13, 0.3)
const LONGEST := 300.0         # seconds a print lasts in still air
const SHORTEST := 4.0          # and in a gale
const BLOCKS_EVERY := 0.05     # seconds between looks at the blocks

@export var physics_world: UnpPhysicsWorld
@export var player: Player
@export var blocks: BlockStore
@export var weather: Weather

var texture: ViewportTexture

var _viewport: SubViewport
var _fade: ColorRect           # takes a little depth off everything each frame
var _clear: Node2D             # empties strips that come into the map from the far side
var _stamps: Node2D            # draws new prints
var _foot := ImageTexture.new()
var _dab := ImageTexture.new()
var _walked := 0.0
var _left := false
var _last_feet := Vector3.INF
var _centre := Vector2.INF     # flat place the map is around, metres
var _pending: Array = []       # [texture, flat place, angle, size, depth]
var _strips: Array[Rect2] = []
var _block_last := {}          # body id -> its last place
var _blocks_in := 0.0


func _ready() -> void:
	_foot = ImageTexture.create_from_image(_make_foot(32, 64))
	_dab = ImageTexture.create_from_image(_make_dab(32))
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(PIXELS, PIXELS)
	_viewport.disable_3d = true
	_viewport.transparent_bg = true
	_viewport.use_hdr_2d = true           # depths as floats, so they can fade by tiny amounts
	_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)
	_fade = ColorRect.new()
	_fade.size = Vector2(PIXELS, PIXELS)
	var multiply := CanvasItemMaterial.new()   # depths shrink by a share each frame: never below 0
	multiply.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
	_fade.material = multiply
	_fade.color = Color.WHITE
	_viewport.add_child(_fade)
	_clear = Node2D.new()
	var replace := ShaderMaterial.new()   # writes what it draws, whatever was there
	replace.shader = Shader.new()
	replace.shader.code = "shader_type canvas_item;\nrender_mode blend_disabled, unshaded;\n"
	_clear.material = replace
	_clear.draw.connect(_draw_clear)
	_viewport.add_child(_clear)
	_stamps = Node2D.new()
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_stamps.material = add
	_stamps.draw.connect(_draw_stamps)
	_viewport.add_child(_stamps)
	texture = _viewport.get_texture()
	var terrain := MaterialLibrary.terrain()
	terrain.set_shader_parameter(&"track_map", texture)
	terrain.set_shader_parameter(&"track_size", SIZE)


func _process(delta: float) -> void:
	if player == null or not player.is_inside_tree():
		return
	var feet := player.feet_position()
	var place := physics_world.to_world(feet)
	var flat := Vector2(fposmod(place[0], 4096.0), fposmod(place[2], 4096.0))
	_follow(flat)
	_fade_out(delta)
	_footsteps(feet, flat)
	_blocks_in -= delta
	if _blocks_in <= 0.0:
		_blocks_in = BLOCKS_EVERY
		_scrapes()
	# What a canvas item drew stays and is drawn again every frame: so both are drawn anew each
	# frame, empty when there is nothing new.
	_stamps.queue_redraw()
	_clear.queue_redraw()
	MaterialLibrary.terrain().set_shader_parameter(&"track_centre", _centre)


## Keeps the map around the player: what comes in on one side is cleared first, so prints from
## SIZE metres away don't show up again.
func _follow(flat: Vector2) -> void:
	if _centre == Vector2.INF or flat.distance_to(_centre) > SIZE:
		_centre = flat
		_strips = [Rect2(0, 0, PIXELS, PIXELS)]
		_clear.queue_redraw()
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
		var start := fposmod(a, SIZE) / SIZE * PIXELS
		var pixels := length / SIZE * PIXELS + 2.0
		for part in [[start, minf(pixels, PIXELS - start)], [0.0, maxf(0.0, start + pixels - PIXELS)]]:
			if part[1] > 0.0:
				_strips.append(Rect2(part[0], 0, part[1], PIXELS) if axis == 0 else Rect2(0, part[0], PIXELS, part[1]))
		_centre[axis] += move[axis]
	_clear.queue_redraw()


func _draw_clear() -> void:
	for strip in _strips:
		_clear.draw_rect(strip, Color(0, 0, 0, 0))
	_strips.clear()


## Wind fills prints in: the stronger, the quicker.
func _fade_out(delta: float) -> void:
	var speed := weather.here.wind.length() if weather else 0.0
	var lasts := lerpf(LONGEST, SHORTEST, smoothstep(2.0, 16.0, speed))
	var keep := exp(-3.0 * delta / lasts)   # down to a twentieth in `lasts` seconds
	_fade.color = Color(keep, keep, keep, 1.0)


func _footsteps(feet: Vector3, flat: Vector2) -> void:
	if _last_feet == Vector3.INF or feet.distance_to(_last_feet) > 3.0:
		_last_feet = feet
		_walked = 0.0
		return
	var step := feet - _last_feet
	_last_feet = feet
	if not player.is_on_ground():
		return
	var upright := physics_world.get_upright(feet)
	var along := Vector2(step.dot(upright.x), step.dot(upright.z))
	_walked += along.length()
	if _walked < STRIDE or along.length() < 0.0001:
		return
	_walked = fmod(_walked, STRIDE)
	_left = not _left
	var heading := along.normalized()
	var side := Vector2(-heading.y, heading.x) * (FOOT_APART if _left else -FOOT_APART)
	_pending.append([_foot, flat + side, heading.angle() + PI * 0.5, FOOT_SIZE * Vector2(-1.0 if _left else 1.0, 1.0), 0.9])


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
		_pending.append([_dab, flat, angle + PI * 0.5, Vector2(BlockCatalog.SIZE * 0.9, length), 0.5])
	for id: int in _block_last.keys():
		if not seen.has(id):
			_block_last.erase(id)


func _draw_stamps() -> void:
	for stamp: Array in _pending:
		var flat: Vector2 = stamp[1]
		var size: Vector2 = stamp[3]
		var depth: float = stamp[4]
		var at := Vector2(fposmod(flat.x, SIZE), fposmod(flat.y, SIZE)) / SIZE * PIXELS
		var pixels := size / SIZE * PIXELS
		# Drawn up to four times so that prints on the picture's edge go on at the other side.
		for dx in [0.0, -PIXELS, PIXELS]:
			for dy in [0.0, -PIXELS, PIXELS]:
				var p: Vector2 = at + Vector2(dx, dy)
				if p.x < -pixels.length() or p.y < -pixels.length() or p.x > PIXELS + pixels.length() or p.y > PIXELS + pixels.length():
					continue
				_stamps.draw_set_transform(p, stamp[2], Vector2.ONE)
				_stamps.draw_texture_rect(stamp[0], Rect2(-pixels * 0.5, pixels), false, Color(depth, depth, depth, 1.0))
	_stamps.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_pending.clear()


## A boot's sole: heel and ball deeper, the arch shallow, ridges of tread across. Red = depth.
static func _make_foot(width: int, height: int) -> Image:
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	for y in height:
		for x in width:
			var u := (x + 0.5) / width * 2.0 - 1.0     # across, -1..1
			var v := (y + 0.5) / height                 # 0 toe .. 1 heel
			var half := lerpf(0.95, 0.72, smoothstep(0.35, 0.6, v)) * (1.0 - 0.25 * smoothstep(0.85, 1.0, v))
			half *= 1.0 - 0.6 * smoothstep(0.12, 0.0, v)
			var inside := 1.0 - smoothstep(half - 0.15, half, absf(u + 0.12 * (1.0 - v)))
			inside *= smoothstep(0.0, 0.04, v) * smoothstep(1.0, 0.95, v)
			var press := lerpf(1.0, 0.55, smoothstep(0.38, 0.5, v) * smoothstep(0.7, 0.58, v))   # the arch
			var tread := 0.82 + 0.18 * signf(sin(v * 46.0))
			var depth := inside * press * tread
			image.set_pixel(x, y, Color(depth, depth, depth, 1.0))
	return image


## A soft-edged dab for scrapes.
static func _make_dab(size: int) -> Image:
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := (Vector2(x + 0.5, y + 0.5) / size * 2.0 - Vector2.ONE).abs()
			var depth := (1.0 - smoothstep(0.6, 1.0, d.x)) * (1.0 - smoothstep(0.75, 1.0, d.y))
			image.set_pixel(x, y, Color(depth, depth, depth, 1.0))
	return image
