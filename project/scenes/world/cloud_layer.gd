extends Node3D
## The clouds: one layer around the planet, between BOTTOM and TOP metres above the sea, drawn as
## real shapes (assets/shaders/clouds.gdshader) into a small picture that is laid over the view.
## Used by WorldView, which calls update() each frame with the camera it draws for.
##
## Multiplayer: what the clouds look like follows from the world's seed, its clock and the weather.

const BOTTOM := 1500.0
const TOP := 3300.0
const COVER_SIZE := 512          # pixels
const BILLOW_SIZE := 64
const DRIFT := 9.0               # m/s
const FADE_FROM := 60000.0       # altitudes between which the globe's own flat clouds take over
const FADE_TO := 200000.0
## Per graphics quality: how much smaller than the screen, steps along the view.
const _QUALITY: Array[Array] = [[6, 14], [5, 20], [4, 28], [3, 40]]

var cover_texture: ImageTexture

var _viewport: SubViewport
var _material: ShaderMaterial
var _screen_material: ShaderMaterial
var _screen: MeshInstance3D
var _side := 1.0
var _period := 65536.0
var _shrink := 4


func _init(world_seed: int, side_m: float) -> void:
	_side = side_m
	_period = side_m / maxf(1.0, roundf(side_m / 65536.0))   # fits the world a whole number of times
	var cover := UnpWorldSurface.make_cloud_cover(world_seed, COVER_SIZE)
	cover.generate_mipmaps()
	cover_texture = ImageTexture.create_from_image(cover)
	var layers := UnpWorldSurface.make_cloud_billows(world_seed, BILLOW_SIZE)
	var billows := ImageTexture3D.new()
	billows.create(Image.FORMAT_L8, BILLOW_SIZE, BILLOW_SIZE, BILLOW_SIZE, false, layers)

	_material = ShaderMaterial.new()
	_material.shader = preload("res://assets/shaders/clouds.gdshader")
	_material.set_shader_parameter(&"cover_map", cover_texture)
	_material.set_shader_parameter(&"billows", billows)
	_material.set_shader_parameter(&"period", _period)
	_material.set_shader_parameter(&"side", _side)
	_material.set_shader_parameter(&"bottom", BOTTOM)
	_material.set_shader_parameter(&"top", TOP)
	_viewport = SubViewport.new()
	_viewport.disable_3d = true
	_viewport.transparent_bg = true
	_viewport.use_hdr_2d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)
	var canvas := ColorRect.new()
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.material = _material
	_viewport.add_child(canvas)

	_screen_material = ShaderMaterial.new()
	_screen_material.shader = preload("res://assets/shaders/clouds_on_screen.gdshader")
	_screen_material.render_priority = 100   # after the sea
	_screen_material.set_shader_parameter(&"clouds", _viewport.get_texture())
	_screen = MeshInstance3D.new()
	_screen.mesh = QuadMesh.new()
	_screen.material_override = _screen_material
	_screen.custom_aabb = AABB(Vector3.ONE * -1e8, Vector3.ONE * 2e8)
	_screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_screen.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_screen)


func set_quality(tier: int) -> void:
	_shrink = _QUALITY[tier][0]
	_material.set_shader_parameter(&"steps", _QUALITY[tier][1])


## How far the clouds have moved after `seconds` of the world's clock, in periods (0..1).
func drift_at(seconds: float) -> float:
	return fposmod(seconds * DRIFT / _period, 1.0)


## `place`: x, altitude, z in world metres (UnpPhysicsWorld.to_world). `share`: of the sky covered.
func update(camera: Camera3D, place: PackedFloat64Array, upright: Basis, seconds: float, share: float,
		sun_direction: Vector3, sun_color: Vector3, sky_color: Vector3, underwater: bool) -> void:
	var altitude: float = place[1]
	var strength := 1.0 - smoothstep(FADE_FROM, FADE_TO, altitude)
	var shown := strength > 0.0 and share > 0.01 and not underwater
	if _screen.visible != shown:
		_screen.visible = shown
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if shown else SubViewport.UPDATE_DISABLED
	if not shown:
		return
	var screen := get_viewport().get_visible_rect().size
	var size := Vector2i(maxi(64, ceili(screen.x / _shrink)), maxi(36, ceili(screen.y / _shrink)))
	if _viewport.size != size:
		_viewport.size = size
	var slope := tan(deg_to_rad(camera.fov) * 0.5)
	var to_local := upright.inverse()
	_material.set_shader_parameter(&"view_to_local", to_local * camera.global_basis.orthonormalized())
	_material.set_shader_parameter(&"view_slope", Vector2(slope * screen.x / maxf(screen.y, 1.0), slope))
	_material.set_shader_parameter(&"pixel_angle", slope * 2.0 / size.y)
	_material.set_shader_parameter(&"eye", altitude)
	_material.set_shader_parameter(&"sun", to_local * sun_direction)
	_material.set_shader_parameter(&"at_period", Vector2(fposmod(place[0] / _period, 1.0), fposmod(place[2] / _period, 1.0)))
	_material.set_shader_parameter(&"at_side", Vector2(fposmod(place[0] / _side, 1.0), fposmod(place[2] / _side, 1.0)))
	var moved := drift_at(seconds)
	_material.set_shader_parameter(&"drift", Vector2(moved, moved * 2.0))
	_material.set_shader_parameter(&"share", share)
	_screen_material.set_shader_parameter(&"sun_color", sun_color)
	_screen_material.set_shader_parameter(&"sky_color", sky_color)
	_screen_material.set_shader_parameter(&"strength", strength)
