extends Node3D
## The clouds, storm towers and distant rain around the planet, drawn as real shapes
## (assets/shaders/clouds.gdshader) into a small picture that is laid over the view together with
## their shadows on the ground. Used by WorldView, which calls update() each frame.
##
## Where they are comes from pictures of the weather (UnpWeather) around the camera, drawn on
## another thread for moments PICTURE_EVERY seconds apart. The shaders blend from one to the next as
## the clock goes on, so storms grow, shrink and travel smoothly instead of in jumps. Everything moves along with the weather's drift.
## From high up they are drawn flat, the same patterns in the same places, from a picture of the whole
## world's weather.
##
## Each frame the rays start a little differently and are mixed with what the frame before saw
## there, moved to where the camera is now. So the small picture comes out smooth, and the steps
## along the rays don't crawl over the clouds while one flies (two pictures, drawn in turn).
##
## A second picture holds the fog near the ground and the wind (UnpWeather.air_picture):
## clouds_on_screen.gdshader draws the fog and the rain's haze into the view, and high thin clouds
## are drawn out along the wind where it is strong.
##
## Multiplayer: everything follows from the world's seed, its clock and the players' patches.

const COVER_SIZE := 512          # pixels
const BILLOW_SIZE := 64
const BROAD := 65536.0           # metres after which the two cloud patterns repeat, about
const SMALL := 37000.0
const SMALL_TURN := 0.6          # radians between them
const FADE_FROM := 60000.0       # altitudes between which flat clouds take over
const FADE_TO := 200000.0
const PICTURE_SIZE := 224        # pixels, of the weather around the camera
const AIR_SIZE := 128            # pixels, of the fog and the wind
const PICTURE_EXTENT := 384000.0 # metres; more from higher up
const PICTURE_EVERY := 2.0       # seconds of the clock between two pictures
const WHOLE_SIZE := 256
const WHOLE_EVERY := 6.0
const BLOW_REPEAT := 240.0       # seconds (cloud_cover.gdshaderinc)
const RAIN_FROM := 1500.0        # altitude of the clouds' undersides
const CLOUD_BOTTOM := 1500.0     # the clouds' layer, as in cloud_cover.gdshaderinc
const CLOUD_TOP := 3300.0
const SHADE := 0.75              # share of the daylight a cloud keeps off the ground
const FOG_THICK := 0.025         # 1/m: what the thickest fog takes of the light (clouds_on_screen.gdshader)
const COVER_RATE := 0.8          # 1/s: how quickly the sunlight follows a cloud's edge going over
## Per graphics quality: how much smaller than the screen, steps along the view.
const _QUALITY: Array[Array] = [[6, 14], [5, 20], [4, 28], [3, 36]]
const KEEP := 0.85               # share of what the frame before saw that is kept
const LOST_AFTER := 500.0        # m the camera may move in a frame and still use it

var cover_texture: ImageTexture
## The whole world's weather, like the map's square picture.
var whole_texture := ImageTexture.new()
## And as a world map, for the globe (world_globe).
var whole_globe_texture := ImageTexture.new()

var _viewports: Array[SubViewport] = []
var _frame := 0
var _seen_before := false        # the picture of the frame before can be used
var _last_view := Basis.IDENTITY # how it was drawn: the view's turn (local), its slopes, the camera's place
var _last_slope := Vector2.ONE
var _last_place := PackedFloat64Array([0.0, 0.0, 0.0])
var _material: ShaderMaterial
var _screen_material: ShaderMaterial
var _screen: MeshInstance3D
var _side := 1.0
var _broad := 1             # how many times the broad pattern fits along the map's side
var _group := 1             # and the pattern that groups clouds (cloud_cover.gdshaderinc)
var _small := Vector2i(1, 0)
var _shrink := 4

# Two pictures of the weather near the camera: of the moments `_times[0]` and `_times[1]`.
var _weather_textures: Array[ImageTexture] = [ImageTexture.new(), ImageTexture.new()]
var _air_textures: Array[ImageTexture] = [ImageTexture.new(), ImageTexture.new()]
var _foggy: Array[bool] = [false, false]   # is there any fog in them
var _centres: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]   # metres
var _extents: Array[float] = [PICTURE_EXTENT, PICTURE_EXTENT]
var _times: Array[float] = [-INF, -INF]
var _job := -1               # WorkerThreadPool task
var _result := {}            # written by that task
var _restart := false        # it replaces both pictures instead of following them
var _whole_age := INF
var _drift := Vector2.ZERO   # m/s
var _jumps := 0              # Weather.jumps the pictures know of
var _blown := 0.0            # how much clouds go by the wind players have set (cloud_cover.gdshaderinc)
# The same pictures the shaders read, to work out here whether a cloud is in front of the sun.
var _cover_image: Image          # the cloud pattern, a little blurred (as the shadow's is)
var _weather_images: Array[Image] = [null, null]
var _air_images: Array[Image] = [null, null]
var _covered := 0.0
var _fogged := 0.0


## The shapes of the clouds of a world. Takes a while; made on a worker.
static func make_pictures(world_seed: int) -> Dictionary:
	var cover := UnpWorldSurface.make_cloud_cover(world_seed, COVER_SIZE)
	cover.generate_mipmaps()
	var billows := ImageTexture3D.new()
	billows.create(Image.FORMAT_L8, BILLOW_SIZE, BILLOW_SIZE, BILLOW_SIZE, false, UnpWorldSurface.make_cloud_billows(world_seed, BILLOW_SIZE))
	return {"cover": ImageTexture.create_from_image(cover), "cover_image": cover, "billows": billows}


func _init(pictures: Dictionary, side_m: float) -> void:
	_side = side_m
	_broad = maxi(1, roundi(side_m / BROAD))
	_group = maxi(1, roundi(_broad / 3.0))
	_small = Vector2i(roundi(side_m / SMALL * cos(SMALL_TURN)), roundi(side_m / SMALL * sin(SMALL_TURN)))
	if _small == Vector2i.ZERO:
		_small.x = 1
	cover_texture = pictures.cover
	_cover_image = (pictures.cover_image as Image).duplicate()
	_cover_image.clear_mipmaps()
	_cover_image.resize(COVER_SIZE / 2, COVER_SIZE / 2, Image.INTERPOLATE_BILINEAR)
	for texture: ImageTexture in [_weather_textures[0], _weather_textures[1], whole_texture, whole_globe_texture]:
		texture.set_image(Image.create_empty(4, 4, true, Image.FORMAT_RGBA8))
	for texture in _air_textures:
		texture.set_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBAH))

	_material = ShaderMaterial.new()
	_material.shader = preload("res://assets/shaders/clouds.gdshader")
	_material.set_shader_parameter(&"billows", pictures.billows)
	for k in 2:
		var viewport := SubViewport.new()
		viewport.disable_3d = true
		viewport.transparent_bg = true
		viewport.use_hdr_2d = true
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		add_child(viewport)
		var canvas := ColorRect.new()
		canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
		canvas.material = _material
		viewport.add_child(canvas)
		_viewports.append(viewport)

	_screen_material = ShaderMaterial.new()
	_screen_material.shader = preload("res://assets/shaders/clouds_on_screen.gdshader")
	_screen_material.render_priority = 100   # after the sea
	_screen_material.set_shader_parameter(&"clouds", _viewports[0].get_texture())
	_screen = MeshInstance3D.new()
	_screen.mesh = QuadMesh.new()
	_screen.material_override = _screen_material
	_screen.custom_aabb = AABB(Vector3.ONE * -1e8, Vector3.ONE * 2e8)
	_screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_screen.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_screen)
	for material: ShaderMaterial in [_material, _screen_material]:
		material.set_shader_parameter(&"cover_map", cover_texture)
		material.set_shader_parameter(&"weather_map", _weather_textures[0])
		material.set_shader_parameter(&"weather_next", _weather_textures[1])
		material.set_shader_parameter(&"air_map", _air_textures[0])
		material.set_shader_parameter(&"air_next", _air_textures[1])
		material.set_shader_parameter(&"broad_turns", _broad / _side)
		material.set_shader_parameter(&"group_turns", _group / _side)
		material.set_shader_parameter(&"small_turns", Vector2(_small) / _side)
	MaterialLibrary.set_sea_air(_air_textures[0])   # the older one, as world_air_place


func _exit_tree() -> void:
	if _job >= 0:
		WorkerThreadPool.wait_for_task_completion(_job)
		_job = -1
	RenderingServer.global_shader_parameter_set(&"world_air_place", Vector4(0.5, 0.5, 192000.0, 0.0))


func set_quality(tier: int) -> void:
	_shrink = _QUALITY[tier][0]
	_material.set_shader_parameter(&"steps", _QUALITY[tier][1])


## Draws into one picture, with the other as what was seen the frame before.
func _draw_in_turn(solid: bool, size: Vector2i, view: Basis, slopes: Vector2, place: PackedFloat64Array) -> void:
	if not solid:
		_seen_before = false
		return
	var target := _viewports[_frame % 2]
	var before := _viewports[1 - _frame % 2]
	if target.size != size or before.size != size:
		target.size = size
		before.size = size
		_seen_before = false
	# Where the camera was, seen from where it is now (metres along the map, up, down the map).
	var moved := Vector3(_last_place[0] - place[0], _last_place[1] - place[1], _last_place[2] - place[2])
	if moved.length() > LOST_AFTER:
		_seen_before = false
	target.render_target_update_mode = SubViewport.UPDATE_ONCE
	_material.set_shader_parameter(&"history", before.get_texture())
	_material.set_shader_parameter(&"history_share", KEEP if _seen_before else 0.0)
	_material.set_shader_parameter(&"last_view_to_local", _last_view)
	_material.set_shader_parameter(&"last_slope", _last_slope)
	_material.set_shader_parameter(&"last_offset", moved)
	# The rays go through another point of each pixel each time, and start at another step.
	var k := _frame % 16
	_material.set_shader_parameter(&"jitter", Vector2(_halton(k + 1, 2), _halton(k + 1, 3)) - Vector2(0.5, 0.5))
	_material.set_shader_parameter(&"frame_offset", fposmod(_frame * 0.618034, 1.0))
	_screen_material.set_shader_parameter(&"clouds", target.get_texture())
	RenderingServer.global_shader_parameter_set(&"world_clouds", target.get_texture())
	_last_view = view
	_last_slope = slopes
	_last_place = place.duplicate()
	_seen_before = true
	_frame += 1


static func _halton(index: int, base: int) -> float:
	var f := 1.0
	var r := 0.0
	var i := index
	while i > 0:
		f /= base
		r += f * (i % base)
		i /= base
	return r


## How far a pattern that repeats `turns` times along the map has moved with the weather, 0..1.
func _moved(turns: Vector2, metres: Vector2) -> Vector2:
	return Vector2(fposmod(metres.x * turns.x / _side, 1.0), fposmod(metres.y * turns.y / _side, 1.0))


## How much of a cloud is between the camera and the sun, 0..1: what clouds_on_screen.gdshader's
## cloud_shadow() works out for each place on the screen, here for the camera's own (the patterns
## not carried by players' winds). `sun`: toward it, with +y up where the camera is.
func _sun_covered(sun: Vector3, altitude: float, back: Vector2, slower: Vector2, blend: float, place: PackedFloat64Array) -> float:
	if _weather_images[0] == null or _weather_images[1] == null or altitude > CLOUD_TOP:
		return 0.0
	var at := Vector2(sun.x, sun.z) * maxf(CLOUD_BOTTOM + 500.0 - altitude, 0.0) / maxf(sun.y, 0.12)
	var here := Vector2(place[0], place[2]) + at
	var weather := _sample(_weather_images[0], (here - _centres[0]) / _extents[0] + Vector2(0.5, 0.5), false).lerp(
			_sample(_weather_images[1], (here - _centres[1]) / _extents[1] + Vector2(0.5, 0.5), false), blend)
	var turns := _broad / _side
	var broad := _moved(Vector2.ONE * _broad, back) + at * turns
	var lag := _moved(Vector2.ONE * _broad, slower) + at * turns
	var small_turns := Vector2(_small) / _side
	var small := Vector2(fposmod((back.x * _small.x - back.y * _small.y) / _side, 1.0), fposmod((back.x * _small.y + back.y * _small.x) / _side, 1.0)) \
			+ Vector2(at.x * small_turns.x - at.y * small_turns.y, at.x * small_turns.y + at.y * small_turns.x)
	var pattern := (_sample(_cover_image, broad, true).r + _sample(_cover_image, lag + Vector2(0.37, 0.61), true).r
			+ _sample(_cover_image, small, true).r) / 3.0
	var group := _moved(Vector2.ONE * _group, back) + at * (_group / _side)
	var grouping := (_sample(_cover_image, Vector2(group.y, group.x) + Vector2(0.71, 0.19), true).r - 0.5) * 0.32
	var share := clampf(weather.r, 0.004, 0.996)
	var edge := 0.5 + 0.1 * log((1.0 - share) / share) - grouping
	var body := smoothstep(edge - 0.02, edge + 0.16, pattern) * smoothstep(0.0, 0.03, weather.r)
	return maxf(body, 0.9 * smoothstep(0.1, 0.4, weather.b)) * (1.0 - smoothstep(CLOUD_BOTTOM, CLOUD_TOP, altitude))


## How much of the sun is hidden by fog the camera is in, 0..1: through_fog() of
## clouds_on_screen.gdshader from the camera toward it, in one step.
func _fog_before_sun(sun: Vector3, altitude: float, back: Vector2, blend: float, place: PackedFloat64Array) -> float:
	if _air_images[0] == null or _air_images[1] == null or not (_foggy[0] or _foggy[1]):
		return 0.0
	var here := Vector2(place[0], place[2])
	var air := _sample(_air_images[0], (here - _centres[0]) / _extents[0] + Vector2(0.5, 0.5), false).lerp(
			_sample(_air_images[1], (here - _centres[1]) / _extents[1] + Vector2(0.5, 0.5), false), blend)
	if air.r < 0.005 or altitude > air.g + 22.0:
		return 0.0
	var lumps := _sample(_cover_image, _moved(Vector2.ONE * _broad, back) * 5.0, true).r
	var thick := air.r * smoothstep(0.62 - 0.9 * air.r, 0.78 - 0.5 * air.r, lumps)
	var lid := air.g + (lumps - 0.5) * 44.0
	var way := minf(maxf(lid - 22.0 - altitude, 0.0) / maxf(sun.y, 0.05), 1500.0)
	return (1.0 - exp(-thick * way * FOG_THICK)) * lerpf(0.35, 0.99, smoothstep(0.05, 0.45, air.r))


# A picture at `uv` (0..1 across it), blended between its pixels; repeating or held at the edges.
static func _sample(image: Image, uv: Vector2, repeat: bool) -> Color:
	var size := image.get_size()
	var p := uv * Vector2(size) - Vector2(0.5, 0.5)
	var x0 := floori(p.x)
	var y0 := floori(p.y)
	var f := p - Vector2(x0, y0)
	var pick := func(x: int, y: int) -> Color:
		return image.get_pixel(posmod(x, size.x) if repeat else clampi(x, 0, size.x - 1), posmod(y, size.y) if repeat else clampi(y, 0, size.y - 1))
	var top: Color = (pick.call(x0, y0) as Color).lerp(pick.call(x0 + 1, y0), f.x)
	var bottom: Color = (pick.call(x0, y0 + 1) as Color).lerp(pick.call(x0 + 1, y0 + 1), f.x)
	return top.lerp(bottom, f.y)


## `place`: x, altitude, z in world metres (UnpPhysicsWorld.to_world).
func update(camera: Camera3D, place: PackedFloat64Array, upright: Basis, weather: Weather, lighting: LightingRig, underwater: bool, delta: float) -> void:
	var altitude: float = place[1]
	_update_pictures(place, altitude, weather, delta)
	var strength := 1.0 - smoothstep(FADE_FROM, FADE_TO, altitude)
	_screen.visible = not underwater
	var solid := strength > 0.0 and not underwater
	# For what is drawn after the clouds and may be behind them (smoke_puff.gdshader).
	RenderingServer.global_shader_parameter_set(&"world_cloud_strength", strength if solid else 0.0)
	# What shows the light of lamps in the air (lamp_beam.gdshader).
	RenderingServer.global_shader_parameter_set(&"world_murk", maxf(_fogged, 0.5 * smoothstep(0.2, 1.0, weather.look.rain)) if solid else 0.0)
	var sun := lighting.light_direction()
	if _drift == Vector2.ZERO:
		_drift = weather.core.drift()
	# The patterns are drawn where they were before the weather carried them along: the camera's
	# place minus how far it went. Each part is wrapped on its own so no digits are lost.
	var gone := _drift * fposmod(weather.clock, 86400.0 * 64.0)
	var back := Vector2(place[0], place[2]) - gone
	var slower := Vector2(place[0], place[2]) - gone * 0.8   # a second layer that lags, so shapes change
	var blend := clampf((weather.clock - _times[0]) / maxf(_times[1] - _times[0], 0.001), 0.0, 1.0)
	# Clouds before the sun dim it under water too, where nothing of them is drawn.
	var covered := _sun_covered(upright.inverse() * sun, altitude, back, slower, blend, place) if strength > 0.0 and sun.dot(upright.y) > -0.05 else 0.0
	_covered = move_toward(_covered, covered, COVER_RATE * delta)
	lighting.sun_covered = _covered * strength
	if underwater:
		_seen_before = false
		return
	var screen := get_viewport().get_visible_rect().size
	var size := Vector2i(maxi(64, ceili(screen.x / _shrink)), maxi(36, ceili(screen.y / _shrink)))
	var slope := tan(deg_to_rad(camera.fov) * 0.5)
	var to_local := upright.inverse()
	_draw_in_turn(solid, size, to_local * camera.global_basis.orthonormalized(), Vector2(slope * screen.x / maxf(screen.y, 1.0), slope), place)
	# Where players have set the wind, clouds go with it instead of with the weather as a whole.
	_blown = move_toward(_blown, 1.0 if weather.sets_wind() else 0.0, delta / 10.0)
	# The wind for everything else that goes by it (the whitecaps far out at sea): the older picture.
	RenderingServer.global_shader_parameter_set(&"world_air_place", Vector4(
		(place[0] - _centres[0].x) / _extents[0] + 0.5, (place[2] - _centres[0].y) / _extents[0] + 0.5, _extents[0], 1.0))
	var waters := MaterialLibrary.waters()
	var drawn: Array[ShaderMaterial] = [_material, _screen_material]
	for material in drawn + waters:
		material.set_shader_parameter(&"weather_at", (Vector2(place[0], place[2]) - _centres[0]) / _extents[0] + Vector2(0.5, 0.5))
		material.set_shader_parameter(&"weather_extent", _extents[0])
		material.set_shader_parameter(&"next_at", (Vector2(place[0], place[2]) - _centres[1]) / _extents[1] + Vector2(0.5, 0.5))
		material.set_shader_parameter(&"next_extent", _extents[1])
		material.set_shader_parameter(&"weather_blend", blend)
		material.set_shader_parameter(&"broad_at", _moved(Vector2.ONE * _broad, back))
		material.set_shader_parameter(&"lag_at", _moved(Vector2.ONE * _broad, slower))
		material.set_shader_parameter(&"group_at", _moved(Vector2.ONE * _group, back))
		material.set_shader_parameter(&"small_at", Vector2(
			fposmod((back.x * _small.x - back.y * _small.y) / _side, 1.0), fposmod((back.x * _small.y + back.y * _small.x) / _side, 1.0)))
		material.set_shader_parameter(&"eye", altitude)
		material.set_shader_parameter(&"weather_drift", _drift)
		material.set_shader_parameter(&"blown", _blown)
		material.set_shader_parameter(&"blow_time", fposmod(weather.clock, BLOW_REPEAT))
	var fogged := _fog_before_sun(to_local * sun, altitude, back, blend, place) if solid else 0.0
	_fogged = move_toward(_fogged, fogged, COVER_RATE * delta)
	lighting.sun_fogged = _fogged * strength
	_material.set_shader_parameter(&"view_to_local", to_local * camera.global_basis.orthonormalized())
	_material.set_shader_parameter(&"view_slope", Vector2(slope * screen.x / maxf(screen.y, 1.0), slope))
	_material.set_shader_parameter(&"pixel_angle", slope * 2.0 / size.y)
	_material.set_shader_parameter(&"sun", to_local * sun)
	_material.set_shader_parameter(&"time", fposmod(weather.clock, 1200.0))
	_screen_material.set_shader_parameter(&"to_local", to_local)
	_screen_material.set_shader_parameter(&"sun_color", lighting.light_color())
	_screen_material.set_shader_parameter(&"sky_color", lighting.cloud_color)
	_screen_material.set_shader_parameter(&"strength", strength)
	_screen_material.set_shader_parameter(&"flat_clouds", 1.0 - strength)
	_screen_material.set_shader_parameter(&"pixel_angle", slope * 2.0 / maxf(screen.y, 1.0))
	_screen_material.set_shader_parameter(&"net_weather", whole_texture)
	_screen_material.set_shader_parameter(&"globe_weather", whole_globe_texture)
	_screen_material.set_shader_parameter(&"net_side", _side)
	_screen_material.set_shader_parameter(&"net_at", Vector2(fposmod(place[0] / _side + 0.5, 2.0), fposmod(place[2] / _side + 0.5, 2.0)))
	_screen_material.set_shader_parameter(&"foggy", 1.0 if _foggy[0] or _foggy[1] else 0.0)
	_screen_material.set_shader_parameter(&"raining", weather.look.rain)
	# How strong the sun would be with no cloud in front of it: the shadows elsewhere are of that.
	var unclouded := minf(lighting.shadow_strength() / maxf(1.0 - LightingRig.CLOUD_DIMS * lighting.sun_covered, 0.1), 1.0)
	_screen_material.set_shader_parameter(&"shade", SHADE * unclouded * strength)
	_screen_material.set_shader_parameter(&"in_fog", lighting.sun_fogged)
	_screen_material.set_shader_parameter(&"fog_sun", lighting.light_color() / (1.0 - LightingRig.FOG_DIMS * lighting.sun_fogged))
	# The sun's glitter goes by the clouds over the water, not over the camera.
	var is_sun := lighting.direct_light() == lighting.shadow_strength()
	for material in waters:
		material.set_shader_parameter(&"glitter_sun", to_local * sun)
		material.set_shader_parameter(&"glitter", (unclouded if is_sun else unclouded * unclouded) * (1.0 - lighting.storm_level) * pow(1.0 - lighting.sun_fogged, 3.0))
		material.set_shader_parameter(&"glitter_clouds", strength)
	_screen_material.set_shader_parameter(&"shade_here", maxf(lighting.storm_level, lighting.sun_covered))
	var far_sun := camera.global_position + sun * camera.far * 0.5
	var in_front := not camera.is_position_behind(far_sun)
	_screen_material.set_shader_parameter(&"rays", smoothstep(0.0, 0.3, -camera.global_basis.z.dot(sun)) * lighting.sun_rays() if in_front else 0.0)
	_screen_material.set_shader_parameter(&"near_rays", smoothstep(-0.2, 0.3, -camera.global_basis.z.dot(sun)) * lighting.sun_rays() * lighting.beam_strength() if in_front else 0.0)
	if in_front:
		_screen_material.set_shader_parameter(&"sun_at", camera.unproject_position(far_sun) / screen)


# ------------------------------------------------------------------ pictures of the weather

func _update_pictures(place: PackedFloat64Array, altitude: float, weather: Weather, delta: float) -> void:
	# A new picture takes over exactly when the clock reaches the one it follows, so the blend
	# never jumps: it is drawn from the moment the one before took over, two seconds ahead.
	var extent := PICTURE_EXTENT
	while extent < altitude * 6.0 and extent < PICTURE_EXTENT * 32.0:
		extent *= 2.0
	var here := Vector2(place[0], place[2])
	var clock := weather.clock
	# Far from both pictures (a jump, a teleport, another height, the clock set): starts again from now.
	var lost := _times[1] == -INF or here.distance_to(_centres[1]) > _extents[1] * 0.3 \
			or extent != _extents[1] or clock < _times[0] - 1.0 or clock > _times[1] + PICTURE_EVERY * 2.0
	if weather.jumps != _jumps:
		lost = true
	if _job >= 0 and WorkerThreadPool.is_task_completed(_job) and (_restart or lost or clock >= _times[1]):
		_take_pictures()
		return
	_whole_age += delta
	if _job >= 0:
		return   # never wait for it: a frame that comes late is worse than clouds that do
	_restart = lost
	_jumps = weather.jumps
	# If not, the next moment is drawn while the shaders blend towards the one before it.
	var whole := altitude > FADE_FROM and _whole_age > WHOLE_EVERY
	_job = WorkerThreadPool.add_task(_draw_pictures.bind(weather.core, place, extent, weather.moment(clock if _restart else _times[1] + PICTURE_EVERY), whole),
			false, "Draw the weather")
	if whole:
		_whole_age = 0.0


## Runs on another thread.
func _draw_pictures(core: UnpWeather, place: PackedFloat64Array, extent: float, moment: PackedFloat64Array, whole: bool) -> void:
	# On whole pixels, or the weather would shimmer while the camera moves.
	var pixel := extent / PICTURE_SIZE
	var x := snappedf(place[0], pixel)
	var z := snappedf(place[2], pixel)
	var out := {"centre": Vector2(x, z), "extent": extent, "time": moment[0], "near": core.picture(x, z, extent, PICTURE_SIZE, moment),
		"air": core.air_picture(x, z, extent, AIR_SIZE, moment)}
	out.foggy = _any_fog(out.air)
	(out.near as Image).generate_mipmaps()
	if whole:
		out.whole = core.whole_picture(WHOLE_SIZE, moment)
		out.whole_globe = UnpWorldMap.unroll(out.whole, WHOLE_SIZE * 2)
		(out.whole as Image).generate_mipmaps()
		(out.whole_globe as Image).generate_mipmaps()
	_result = out


static func _any_fog(air: Image) -> bool:
	for j in range(0, AIR_SIZE, 2):
		for i in range(0, AIR_SIZE, 2):
			if air.get_pixel(i, j).r > 0.01:
				return true
	return false


## The newest picture becomes the second, the second the first.
func _take_pictures() -> void:
	if _job >= 0:
		WorkerThreadPool.wait_for_task_completion(_job)
		_job = -1
	if _result.is_empty():
		return
	var older: ImageTexture = _weather_textures[0]
	var near: Image = _result.near
	older.set_image(near)
	_weather_textures = [_weather_textures[1], older]
	_weather_images = [_weather_images[1], near]
	_air_images = [_air_images[1], _result.air]
	var older_air: ImageTexture = _air_textures[0]
	older_air.set_image(_result.air)
	_air_textures = [_air_textures[1], older_air]
	_foggy = [_foggy[1], _result.foggy]
	_centres = [_centres[1], _result.centre]
	_extents = [_extents[1], _result.extent]
	_times = [_times[1], _result.time]
	var drawn: Array[ShaderMaterial] = [_material, _screen_material]
	for material in drawn + MaterialLibrary.waters():
		material.set_shader_parameter(&"weather_map", _weather_textures[0])
		material.set_shader_parameter(&"weather_next", _weather_textures[1])
		material.set_shader_parameter(&"air_map", _air_textures[0])
		material.set_shader_parameter(&"air_next", _air_textures[1])
	MaterialLibrary.set_sea_air(_air_textures[0])
	var air: Image = _result.air
	if _result.has("whole"):
		whole_texture.set_image(_result.whole)
		whole_globe_texture.set_image(_result.whole_globe)
	_result = {}
	if _restart:   # both the same, until the next
		_restart = false
		_weather_textures[0].set_image(near)
		_weather_images[0] = near
		_air_textures[0].set_image(air)
		_air_images[0] = air
		_foggy[0] = _foggy[1]
		_centres[0] = _centres[1]
		_extents[0] = _extents[1]
		_times[0] = _times[1]
