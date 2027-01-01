class_name LightingRig
extends Node3D
## Shared, quality-aware lighting for every 3D scene: WorldEnvironment (sky/fog/tonemap/GI)
## + key "sun" light with soft PCSS shadows + cool fill light. Drop one into a scene and pick
## a preset; it follows Settings → Graphics → Quality and the UI palette automatically.
##
## Quality tiers (Settings.QUALITY_TIERS):
##   low     no SSAO/SSIL/SSR/volumetrics
##   medium  soft shadows, SSAO, glow (glare)
##   high    + SSIL, screen-space reflections, volumetric fog + light shafts
##   ultra   the same, finer (default)
## No global illumination outdoors: it can't see ground and trees that are bent by shaders, and left
## them black in the shade. The menu has only shadows and a glow.
## Shadows have a setting of their own (Settings.SHADOW_LEVELS).
## Refraction lives in materials: see MaterialLibrary (glass).
## Outdoors, set_sun() moves the sun and moon (SunPath) and colours the sky, the haze and the light;
## set_storm_level(0..1) darkens them. Distance haze itself is WorldView's job.
## flash() = lightning.

enum Preset { MENU, OUTDOOR }

const FOG_DIMS := 0.85           # and thick fog, which scatters it into light from everywhere
const CLOUD_DIMS := 0.7          # share of the sun's light a cloud in front of it takes away
const SHADOW_STEP := 0.0015      # radians (0.09°) the sun or moon moves before its light turns with it
const SHADOW_DISTANCES: Array[float] = [1.0, 60.0, 160.0, 280.0]   # m, per Settings.SHADOW_LEVELS

const CONTRAST := 1.1              # by day
const NIGHT_BRIGHTNESS := 0.75     # and at night none: it would press the darkest colours to pure black, and whatever is a little paler would seem to glow
const SKY_SHADER := preload("res://assets/shaders/sky.gdshader")
const SPACE_FROM := 40000.0        # altitudes between which the camera leaves the air (world_common: in_space)
const SPACE_TO := 200000.0
const SPACE_DAY := 0.6             # the air seen from space is coloured as with the sun this high
const PLANET_RADIUS := 40.0e6 / TAU
const SPACE_AMBIENT := 0.12        # share of the sky's light left there: the night side is dark
const WATER_TAKES := 0.04           # share of the light each metre of water above the camera takes away
const DEEPEST_LIGHT := 0.012        # and what is left of it however deep
const IN_WATER := Color(0.45, 0.95, 1.0)   # the colour of the light deep down (red goes first)
const MOON_LIGHT := 0.13           # share of the sun's energy the full moon gives

## Outdoor colours by the sun's height (sine of its angle above the horizon): sky, light, ambient.
const _SKY_KEYS: Array[Dictionary] = [
	{"at": -0.22, "zenith": Color(0.03, 0.043, 0.09), "horizon": Color(0.045, 0.062, 0.11), "glow": Color(0, 0, 0), "cloud": Color(0.07, 0.09, 0.14), "ambient": 14.0},   # only a little lighter low down: no glow. The sky gives far less than a full moon does, so the moon's light and shadows show
	{"at": -0.08, "zenith": Color(0.1, 0.14, 0.31), "horizon": Color(0.4, 0.31, 0.39), "glow": Color(0.55, 0.2, 0.1), "cloud": Color(0.3, 0.24, 0.32), "ambient": 5.0},
	{"at": 0.02, "zenith": Color(0.17, 0.25, 0.46), "horizon": Color(0.82, 0.5, 0.34), "glow": Color(0.98, 0.42, 0.13), "cloud": Color(0.72, 0.45, 0.4), "ambient": 3.6},
	{"at": 0.14, "zenith": Color(0.2, 0.33, 0.58), "horizon": Color(0.84, 0.66, 0.5), "glow": Color(0.85, 0.46, 0.2), "cloud": Color(0.85, 0.7, 0.62), "ambient": 3.7},
	{"at": 0.35, "zenith": Color(0.19, 0.37, 0.68), "horizon": Color(0.7, 0.76, 0.81), "glow": Color(0.4, 0.32, 0.2), "cloud": Color(0.92, 0.92, 0.92), "ambient": 3.9},
	{"at": 1.0, "zenith": Color(0.14, 0.33, 0.7), "horizon": Color(0.62, 0.75, 0.87), "glow": Color(0.25, 0.24, 0.2), "cloud": Color(0.97, 0.98, 1.0), "ambient": 3.9},
]
## Share of red, green and blue the air takes out of sunlight that comes from straight above. Near
## the horizon the way through the air is up to LONGEST_WAY times longer.
const _AIR_TAKES := Vector3(0.035, 0.085, 0.2)
const LONGEST_WAY := 11.0

@export var preset: Preset = Preset.OUTDOOR
@export var sun_rotation_degrees := Vector3(-50.0, 32.0, 0.0)
@export var sun_energy := 1.6
## Angular size of the sun in degrees: larger = softer shadow penumbra (PCSS).
@export_range(0.0, 5.0, 0.1) var sun_angular_size := 1.2
## Occasional distant lightning flashes (menu ambience).
@export var lightning := false
@export var lightning_interval := Vector2(5.0, 13.0)

var environment: Environment
var world_environment: WorldEnvironment
var sun: DirectionalLight3D
var fill: DirectionalLight3D

## 0 = clear, 1 = full storm (set by WorldView from the weather).
var storm_level := 0.0
## 0..1: how much a cloud is in front of the sun, seen from the camera (CloudLayer sets it): the
## sunlight dims, shadows fade and the sun's rays go.
var sun_covered := 0.0
## How much of the way to the sun (or moon) is hidden by fog the camera is in, 0..1 (CloudLayer).
var sun_fogged := 0.0

## 0 = midnight, 0.5 = noon. Set with set_sun().
var time_of_day := 0.5
## Linear colours of the sky right now; WorldView hands them to the haze.
var horizon_color := Vector3.ONE
var zenith_color := Vector3.ONE
var sun_glow := Vector3.ZERO
## How the sky lights the clouds.
var cloud_color := Vector3.ONE
## The colours of the sky by day: what the air looks like from space where the sun is up.
var day_horizon_color := Vector3.ONE
var day_zenith_color := Vector3.ONE

var _sky_material: ProceduralSkyMaterial   # menu
var _outdoor_sky: ShaderMaterial           # outdoors
var _light_energy := 1.0                   # of the sun or moon before the storm dims it
var _ambient := 0.75
var _exposure := 1.0
var _shadow_height := 0.0         # see set_shadow_reach_above()
var _aimed := Vector3.ZERO        # the way the shadowed light was last turned to (see SHADOW_STEP)
var _space := 0.0             # 0..1: how far the camera is out of the air
var _altitude := 0.0
var _water_light := 1.0            # share of the light that reaches the camera through the water (set_depth)
var _humidity := 0.0               # 0..1: how close and damp the air is where the camera is (set_humidity)
var _screen_effects := true
var _simple := false              # see set_simple()
var _sky_age := 0.0               # seconds since the sky was last updated, 0 = never
# The stars (_update_stars)
const STARE_SECONDS := 12.0
var _star_turn := Basis.IDENTITY
var _up_hint := Vector3.UP
var _last_look := Vector3.FORWARD
var _stared := 0.0
var _lines := 0.0
var _sky_horizon := Vector3.ZERO   # as it was then
var _sky_sun := Vector3.ZERO
var _sky_seen := 1.0
var _lightning_light: DirectionalLight3D
var _flash_tween: Tween
var _rng := RandomNumberGenerator.new()
# Clear-weather values captured from palette/preset; storm_level blends away from them.
var _base := {}
var _bias := Vector2(0.03, 1.2)           # shadow bias and normal bias for the shadow setting (_apply_bias)
var _light_height := 1.0                   # sine of the light above the horizon


func _ready() -> void:
	_build()
	_apply_palette(UI.palette)
	apply_quality(str(Settings.get_value("graphics", "quality")))
	UI.palette_changed.connect(_apply_palette)
	Settings.changed.connect(_on_setting_changed)
	if lightning:
		_ensure_lightning_light()
		_schedule_flash()


func _on_setting_changed(section: String, key: String, value: Variant) -> void:
	if section == "graphics" and key == "quality":
		apply_quality(str(value))
	elif section == "graphics" and key == "shadows":
		_apply_shadows()


func _build() -> void:
	environment = Environment.new()
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure = 1.0
	environment.adjustment_enabled = true
	# AgX pales colours on its own: a little more contrast and colour back, for daylight that
	# doesn't look flat. Costs nothing (part of the tonemap pass).
	environment.adjustment_contrast = CONTRAST
	environment.adjustment_saturation = 1.08
	# Glare: wide multi-level glow on HDR highlights (sun glints, lightning, emissives).
	environment.glow_intensity = 0.6
	environment.glow_strength = 1.05
	environment.glow_bloom = 0.03
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	environment.glow_hdr_threshold = 1.0
	environment.glow_hdr_scale = 2.2
	for level in 7:
		environment.set_glow_level(level, [0.0, 0.6, 1.0, 0.8, 0.6, 0.4, 0.2][level])
	environment.ssr_fade_in = 0.15
	environment.ssr_fade_out = 2.0
	environment.ssr_depth_tolerance = 0.2
	environment.ssao_radius = 1.4
	environment.ssao_intensity = 1.6
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	if preset == Preset.OUTDOOR:
		_outdoor_sky = ShaderMaterial.new()
		_outdoor_sky.shader = SKY_SHADER
		_outdoor_sky.set_shader_parameter(&"moon_surface", MoonSurface.texture())
		_outdoor_sky.set_shader_parameter(&"star_map", StarCatalog.star_map())
		_outdoor_sky.set_shader_parameter(&"line_map", StarCatalog.line_map())
		var polar := StarCatalog.polar_stars()
		var polar_colors := StarCatalog.polar_colors()
		polar.resize(8)
		polar_colors.resize(8)
		_outdoor_sky.set_shader_parameter(&"polar_stars", polar)
		_outdoor_sky.set_shader_parameter(&"polar_colors", polar_colors)
		_outdoor_sky.set_shader_parameter(&"polar_count", StarCatalog.polar_stars().size())
		var sky := Sky.new()
		sky.sky_material = _outdoor_sky
		sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
		environment.background_mode = Environment.BG_SKY
		environment.sky = sky
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR   # the sky's, set in _apply_outdoor()
		# Objects without a shader of their own fade like the ground does (see WorldView).
		environment.fog_enabled = true
		environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
		environment.fog_density = 0.00001
		environment.fog_sky_affect = 0.0
		environment.volumetric_fog_density = 0.0015
		environment.volumetric_fog_anisotropy = 0.45
		environment.volumetric_fog_length = 80.0
		environment.volumetric_fog_sky_affect = 0.0
	else:
		_sky_material = ProceduralSkyMaterial.new()
		_sky_material.sun_angle_max = 25.0
		_sky_material.sun_curve = 0.08   # tight, bright disk + halo = visible sun glare
		var sky := Sky.new()
		sky.sky_material = _sky_material
		environment.background_mode = Environment.BG_SKY
		environment.sky = sky
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		environment.ambient_light_energy = 0.75
		environment.fog_enabled = true
		environment.fog_aerial_perspective = 0.2
		environment.fog_sky_affect = 0.55
		environment.fog_density = 0.014

	world_environment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	add_child(world_environment)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = sun_rotation_degrees
	sun.light_energy = sun_energy
	sun.light_color = Color(0.94, 0.95, 1.0)
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 0.6
	sun.directional_shadow_blend_splits = true
	# The nearest of the shadow's pictures covers less ground, so what is close by (people,
	# vehicles, what is being built) has sharp shadows; the farther ones cover the rest.
	# (The first is set in _apply_shadows().)
	sun.directional_shadow_split_2 = 0.15
	sun.directional_shadow_split_3 = 0.4
	sun.light_volumetric_fog_energy = 1.6   # god rays through the storm fog
	add_child(sun)

	fill = DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-20.0, sun_rotation_degrees.y + 165.0, 0.0)
	fill.light_energy = 0.28
	fill.shadow_enabled = false
	fill.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(fill)


func _apply_palette(p: UiPalette) -> void:
	fill.light_color = p.accent.lerp(Color.WHITE, 0.4)
	if preset == Preset.OUTDOOR:
		fill.light_energy = 0.0   # the sky lights the shade
		_apply_storm()
		return
	# Menu: moody sky derived from the palette background (darker zenith, hazy horizon).
	var bg := p.background
	_sky_material.sky_top_color = bg.darkened(0.45)
	_sky_material.sky_horizon_color = bg.lightened(0.18)
	_sky_material.ground_horizon_color = bg.lightened(0.1)
	_sky_material.ground_bottom_color = bg.darkened(0.7)
	environment.fog_light_color = bg.lightened(0.12)
	_base = {
		"sky_top": _sky_material.sky_top_color,
		"sky_horizon": _sky_material.sky_horizon_color,
		"ground_horizon": _sky_material.ground_horizon_color,
		"fog_color": environment.fog_light_color,
		"fog_density": environment.fog_density,
		"ambient": environment.ambient_light_energy,
		"sun_color": sun.light_color,
	}
	_apply_storm()


# ------------------------------------------------------------------ time and weather

## Moves the sun and the moon: their directions in the scene, and how much of the moon is lit
## (0 new .. 1 full). From space (`altitude`) the sun lights the planet whatever time it is below.
## Cheap enough to call every frame.
func set_sun(time: float, toward_sun: Vector3, toward_moon := Vector3.ZERO, moon_lit := 1.0, altitude := 0.0) -> void:
	_space = smoothstep(SPACE_FROM, SPACE_TO, altitude)
	_altitude = maxf(altitude, 0.0)
	time_of_day = fposmod(time, 1.0)
	_base["toward_moon"] = toward_moon if toward_moon != Vector3.ZERO else -toward_sun
	_base["moon_lit"] = moon_lit
	_point_sun(toward_sun)


## Direction to the sun from its light's rotation, for scenes that don't have a time of day.
func _sun_from_rotation() -> Vector3:
	return Basis.from_euler(sun_rotation_degrees * (PI / 180.0)).z


## How high the sun stands above the horizon one sees (sine): the higher up, the lower the horizon,
## so the sun rises earlier and sets later up there.
func _sun_height(toward_sun: Vector3) -> float:
	var below := PLANET_RADIUS / (PLANET_RADIUS + _altitude)
	return toward_sun.y + sqrt(maxf(1.0 - below * below, 0.0))


## One shadowed light does both: the sun by day, the moon by night (as bright as its phase, and
## only while it is up). It is dark for a moment in between, so the change doesn't show.
## From space the sun always shines: the planet's day side is lit whatever is below the camera.
## 0 while the sun is up, 1 once it is well below the horizon.
func night() -> float:
	return 1.0 - smoothstep(-0.12, 0.12, _sun_height(_base.toward_sun))


func _point_sun(toward_sun: Vector3) -> void:
	var height := _sun_height(toward_sun)
	var day := height > -0.07 or _space > 0.5
	var toward_moon: Vector3 = _base.get("toward_moon", -toward_sun)
	var toward_light := toward_sun if day else toward_moon
	_light_height = height if day else toward_moon.y
	_apply_bias()
	# The light turns only in small steps: turned a little every frame (the sun moving, the way up
	# changing as the camera goes over the globe), every shadow's edge would shimmer, the shadow
	# drawn afresh at a slightly different angle each time.
	if _aimed == Vector3.ZERO or toward_light.angle_to(_aimed) > SHADOW_STEP:
		_aimed = toward_light
		var up := Vector3.UP if absf(toward_light.y) < 0.99 else Vector3.RIGHT
		sun.basis = Basis.looking_at(-toward_light, up)
	if day:
		# Through more and more air the lower it is: dimmer, then yellow, orange and red.
		var way := lerpf(minf(1.0 / maxf(height + 0.05, 0.01), LONGEST_WAY), 1.0, _space)
		var left := Vector3(exp(-_AIR_TAKES.x * way), exp(-_AIR_TAKES.y * way), exp(-_AIR_TAKES.z * way))
		var strongest := maxf(left.x, maxf(left.y, left.z))
		_light_energy = sun_energy * strongest * maxf(smoothstep(-0.07, 0.08, height), smoothstep(0.5, 1.0, _space))
		_base["sun_color"] = Color(left.x / strongest, left.y / strongest, left.z / strongest).linear_to_srgb()
	else:
		var lit := float(_base.get("moon_lit", 1.0))
		_light_energy = sun_energy * MOON_LIGHT * pow(lit, 0.7) * smoothstep(0.07, 0.2, -toward_sun.y) * smoothstep(-0.02, 0.15, toward_moon.y) * (1.0 - 2.0 * _space)
		_base["sun_color"] = Color(0.66, 0.75, 1.0)
	_base["toward_sun"] = toward_sun
	_base["toward_light"] = toward_light
	# Rays through the air near the camera: the sun's only (the moon's looked like a lamp in the
	# night), and only where there is air.
	sun.light_volumetric_fog_energy = 1.6 if day else 0.0
	_apply_outdoor()


## Damp air (in rainforest, 1) is hazier near the ground: the sun's light shows in it as beams
## between the leaves. Only where there is volumetric fog (High and Ultra quality).
func set_humidity(level: float) -> void:
	level = clampf(level, 0.0, 1.0)
	if absf(level - _humidity) < 0.01 and not (level == 0.0 and _humidity > 0.0):
		return
	_humidity = level
	if preset == Preset.OUTDOOR and _base.has("toward_sun"):
		_apply_outdoor()


## The camera is `metres` under water: the deeper, the less light of the sun and the sky gets to what
## is around it (lamps keep theirs). Water is too hazy to see anything lying much higher or lower.
func set_depth(metres: float) -> void:
	var left := light_under_water(metres)
	if absf(left - _water_light) < 0.004 * maxf(_water_light, 0.05) and not (left == 1.0 and _water_light < 1.0):
		return
	_water_light = left
	if preset == Preset.OUTDOOR and _base.has("toward_sun"):
		_apply_outdoor()


## Share of the light that gets through that much water.
static func light_under_water(metres: float) -> float:
	return maxf(exp(-maxf(metres, 0.0) * WATER_TAKES), DEEPEST_LIGHT)


func set_storm_level(level: float) -> void:
	level = clampf(level, 0.0, 1.0)
	if is_equal_approx(level, storm_level):
		return
	storm_level = level
	_apply_storm()


func _apply_storm() -> void:
	if preset == Preset.OUTDOOR:
		if not _base.has("toward_sun"):
			_point_sun(_sun_from_rotation())
		_apply_outdoor()
		return
	if _base.is_empty():
		return
	var t := storm_level
	var slate := Color(0.2, 0.23, 0.27)   # heavy storm cloud
	sun.light_energy = sun_energy * lerpf(1.0, 0.22, t)
	sun.light_color = (_base.sun_color as Color).lerp(Color(0.62, 0.68, 0.76), t)
	_sky_material.sky_top_color = (_base.sky_top as Color).lerp(slate.darkened(0.45), t)
	_sky_material.sky_horizon_color = (_base.sky_horizon as Color).lerp(slate, t)
	_sky_material.ground_horizon_color = (_base.ground_horizon as Color).lerp(slate.darkened(0.2), t)
	environment.fog_light_color = (_base.fog_color as Color).lerp(slate.lightened(0.05), t)
	environment.fog_density = float(_base.fog_density) * lerpf(1.0, 6.0, t)
	environment.ambient_light_energy = float(_base.ambient) * lerpf(1.0, 0.5, t)


## Light and sky colours for the sun's height and the storm. The sky's own material follows later
## (_process).
func _apply_outdoor() -> void:
	# The sky's colours are always those of the time of day where the camera is, high up too, where
	# the air fades away (sky.gdshader). Seen from space the air is lit by day wherever the sun is up.
	var height := _sun_height(_base.toward_sun)
	var day := _sky_key(SPACE_DAY)
	day_horizon_color = _linear((_SKY_KEYS[day].horizon as Color).lerp(_SKY_KEYS[day + 1].horizon, _key_share(day, SPACE_DAY)))
	day_zenith_color = _linear((_SKY_KEYS[day].zenith as Color).lerp(_SKY_KEYS[day + 1].zenith, _key_share(day, SPACE_DAY)))
	var key := _sky_key(height)
	var a := _SKY_KEYS[key]
	var b := _SKY_KEYS[key + 1]
	var t := _key_share(key, height)
	# Storm clouds: grey, and as bright as the daylight they let through.
	var daylight := smoothstep(-0.2, 0.2, height)
	var slate := Color(0.05, 0.057, 0.075).lerp(Color(0.55, 0.59, 0.63), daylight)
	var s := storm_level
	var horizon := (a.horizon as Color).lerp(b.horizon, t).lerp(slate, s)
	var zenith := (a.zenith as Color).lerp(b.zenith, t).lerp(slate.darkened(0.35), s)
	horizon_color = _linear(horizon)
	zenith_color = _linear(zenith)
	sun_glow = _linear((a.glow as Color).lerp(b.glow, t)) * (1.0 - s) * (1.0 - 0.7 * sun_covered) * (1.0 - sun_fogged)
	cloud_color = _linear((a.cloud as Color).lerp(b.cloud, t).lerp(slate.lightened(0.12 * (1.0 - daylight)), s)) * 0.62
	_base["stars"] = smoothstep(0.02, -0.2, height) * (1.0 - s)
	_ambient = lerpf(float(a.ambient), float(b.ambient), t)
	_ambient *= lerpf(1.0, SPACE_AMBIENT, _space)
	sun.light_energy = _light_energy * lerpf(1.0, 0.2, s) * (1.0 - CLOUD_DIMS * sun_covered) * (1.0 - FOG_DIMS * sun_fogged) * _water_light
	# Behind a cloud or in fog the light comes from a whole patch of sky: nothing mirrors a sun that
	# isn't seen, and shadows are faint.
	var seen := sun_seen()
	sun.light_specular = seen * seen
	sun.shadow_opacity = lerpf(0.5, 1.0, seen)
	sun.visible = sun.light_energy > 0.0005
	sun.light_color = (_base.sun_color as Color).lerp(Color(0.62, 0.68, 0.76), s)
	# Half of what reaches the shade has come off the ground: not as blue as the sky, or stone and cloth
	# in the shade would look dyed. At night it is nearly grey.
	var sky_light := zenith.lerp(horizon, 0.4)
	var grey := sky_light.srgb_to_linear().get_luminance()
	sky_light = sky_light.lerp(Color(grey, grey, grey).linear_to_srgb(), lerpf(0.6, 0.5, daylight))
	environment.ambient_light_color = (IN_WATER * Color(grey, grey, grey).linear_to_srgb()).lerp(sky_light, _water_light)
	environment.ambient_light_energy = _ambient * lerpf(1.0, lerpf(1.0, 1.7, daylight), s) * lerpf(1.0, 1.25, sun_fogged * daylight) * _water_light   # the grey sky or the fog is all the light there is
	var bright := smoothstep(-0.16, 0.06, height)
	environment.adjustment_contrast = lerpf(1.0, CONTRAST, bright)
	environment.adjustment_brightness = lerpf(NIGHT_BRIGHTNESS, 1.0, bright)
	environment.fog_light_color = horizon
	environment.volumetric_fog_albedo = horizon.lerp(Color.WHITE, 0.4)
	# Thin air high up, none in space. A little haze in the low morning and evening sun everywhere,
	# and damp air in rainforest: there the light falls through it in beams.
	var haze := lerpf(1.0, 5.0, _humidity) * (1.0 + 0.8 * daylight * (1.0 - smoothstep(0.1, 0.45, height)))
	environment.volumetric_fog_density = 0.0015 * haze * lerpf(1.0, 1.6, s) * exp(-_altitude / 4000.0)
	if not is_inside_tree() or _sky_age == 0.0:
		_update_sky()


## The first of the two _SKY_KEYS the sun's height lies between, and how far it is from it to the next.
static func _sky_key(height: float) -> int:
	var key := 0
	while key < _SKY_KEYS.size() - 2 and height > float(_SKY_KEYS[key + 1].at):
		key += 1
	return key


static func _key_share(key: int, height: float) -> float:
	return smoothstep(float(_SKY_KEYS[key].at), float(_SKY_KEYS[key + 1].at), height)


## How much of the sun (or moon) itself is seen from the camera, 0..1: not through clouds, fog or a storm.
func sun_seen() -> float:
	return (1.0 - sun_covered) * (1.0 - sun_fogged) * (1.0 - storm_level)


## How strongly the sun's rays may show between the clouds: by day, in the air.
func sun_rays() -> float:
	if preset != Preset.OUTDOOR or not _base.has("toward_sun") or light_direction() != _base.toward_sun:
		return 0.0
	return (1.0 - smoothstep(8000.0, 30000.0, _altitude)) * (1.0 - sun_covered) * (1.0 - sun_fogged)


## How strongly the sun shines in beams through gaps near the camera (clouds_on_screen.gdshader):
## a little everywhere, more in a low sun, the most in the damp air of rainforest.
func beam_strength() -> float:
	if not _base.has("toward_sun"):
		return 0.0
	var height := _sun_height(_base.toward_sun)
	return lerpf(0.3, 1.0, _humidity) * (1.0 + 0.6 * (1.0 - smoothstep(0.1, 0.45, height))) * smoothstep(-0.02, 0.08, height) * (1.0 - storm_level) * (1.0 - sun_covered)


static func _linear(color: Color) -> Vector3:
	var c := color.srgb_to_linear()
	return Vector3(c.r, c.g, c.b)


func _update_sky() -> void:
	_sky_age = 0.001
	_sky_horizon = horizon_color
	_sky_sun = _base.toward_sun
	_sky_seen = sun_seen()
	_outdoor_sky.set_shader_parameter(&"horizon_color", horizon_color)
	_outdoor_sky.set_shader_parameter(&"zenith_color", zenith_color)
	_outdoor_sky.set_shader_parameter(&"glow", sun_glow)
	_outdoor_sky.set_shader_parameter(&"sun_direction", _base.toward_sun)
	var disc := _linear(_base.sun_color) * 14.0 * (1.0 - storm_level)
	_outdoor_sky.set_shader_parameter(&"disc_color", disc)
	_outdoor_sky.set_shader_parameter(&"stars", _base.stars)


func _process(delta: float) -> void:
	if preset != Preset.OUTDOOR:
		return
	_update_stars(delta)
	_sky_age += delta
	# The light that comes from the sky takes Godot several frames to work out, and every change
	# makes it start over. So changes wait until there is something to see.
	var changed := _sky_horizon.distance_to(horizon_color) > 0.02 or _sky_sun.distance_to(_base.toward_sun) > 0.03 or absf(_sky_seen - sun_seen()) > 0.15
	if _sky_age > 5.0 or (changed and _sky_age > 0.4):
		_update_sky()


## How the stars stand at the camera (SunPath.sky_turn, in the scene's directions).
func set_star_turn(turn: Basis) -> void:
	_star_turn = turn


## The stars' and the sky's colours' globals for sky.gdshader, every frame (changing the sky's own
## uniforms would make Godot work out the sky's light again). And the constellation lines: they come out, very faint,
## when the camera has looked at the starry sky without moving for STARE_SECONDS.
func _update_stars(delta: float) -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return
	var rs := RenderingServer
	var axes := camera.global_basis
	var high := float(get_viewport().get_visible_rect().size.y)
	var pixel := 2.0 * tan(deg_to_rad(camera.fov) * 0.5) / maxf(high, 1.0)
	var look := -axes.z
	var turning := look.angle_to(_last_look) / maxf(delta, 0.0001)   # radians a second
	_last_look = look
	var night := float(_base.get("stars", 0.0)) > 0.8
	var skyward := look.dot(_up_hint) > 0.17   # about 10 degrees above the horizon, or higher
	# Attention builds while one looks at the night sky without swinging round, and drains three
	# times as fast otherwise: a quick look away costs a little of it, not all.
	if night and skyward and turning < 0.15:
		_stared = minf(_stared + delta, STARE_SECONDS)
	else:
		_stared = maxf(_stared - delta * 3.0, 0.0)
	_lines = smoothstep(STARE_SECONDS * 0.4, STARE_SECONDS, _stared)   # slowly into focus
	rs.global_shader_parameter_set(&"world_moon_direction", _base.get("toward_moon", -(_base.get("toward_sun", Vector3.UP) as Vector3)))
	rs.global_shader_parameter_set(&"world_sun", _base.get("toward_sun", Vector3.UP))
	rs.global_shader_parameter_set(&"world_horizon_color", horizon_color)
	rs.global_shader_parameter_set(&"world_zenith_color", zenith_color)
	rs.global_shader_parameter_set(&"world_sun_glow", sun_glow)
	rs.global_shader_parameter_set(&"world_sun_seen", sun_seen())
	rs.global_shader_parameter_set(&"world_day_horizon", day_horizon_color)
	rs.global_shader_parameter_set(&"world_day_zenith", day_zenith_color)
	rs.global_shader_parameter_set(&"world_star_turn", _star_turn)
	rs.global_shader_parameter_set(&"world_view_axes", axes)
	rs.global_shader_parameter_set(&"world_stars", Vector4(pixel, fposmod(Time.get_ticks_msec() * 0.001, 3600.0), _lines, 0.0))


## Which way is up where the camera is (WorldView), for telling whether it looks at the sky.
func set_up_hint(up: Vector3) -> void:
	_up_hint = up


## Where the light that casts the shadows comes from (sun or moon).
func light_direction() -> Vector3:
	return _base.get("toward_light", Vector3.UP)


## How strongly it casts shadows: 1 in full sunlight, 0 in the dark or under thick clouds.
func shadow_strength() -> float:
	return clampf(sun.light_energy / _water_light / sun_energy, 0.0, 1.0) * (1.0 - 0.7 * storm_level) if sun.visible else 0.0


## How bright the direct light is next to the light of the sky, 0..1: for effects that only
## show in direct light (light on the sea floor, beams in the water). Moonlight hardly makes any.
func direct_light() -> float:
	var share := shadow_strength()
	return share if light_direction().dot(_base.get("toward_sun", Vector3.UP)) > 0.999 else share * share


## Colour and strength of that light where it falls on the clouds, linear.
func light_color() -> Vector3:
	return _linear(sun.light_color) * sun.light_energy * 0.6


func apply_quality(quality: String) -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(quality))
	var outdoor := preset == Preset.OUTDOOR

	# The menu's one cube gets soft shadows and a glow; everything else would cost as much as a
	# whole world and not be seen.
	environment.glow_enabled = tier >= 1
	environment.ssao_enabled = outdoor and tier >= 1 and _screen_effects
	environment.ssil_enabled = false   # a quarter of the graphics time in woods, for hardly any difference
	environment.ssr_enabled = outdoor and tier >= 2 and _screen_effects
	environment.ssr_max_steps = 96 if tier >= 3 else 56
	environment.volumetric_fog_enabled = outdoor and tier >= 2 and _screen_effects

	_apply_shadows()
	if _simple:
		set_simple(true)


## Contact shadows, reflections and shafts of light in the air work on the whole screen, whatever is on
## it. High above the ground they cost as much as ever and show nothing: off.
func set_screen_effects(on: bool) -> void:
	if on != _screen_effects:
		_screen_effects = on
		apply_quality(str(Settings.get_value("graphics", "quality")))


func _apply_shadows() -> void:
	var level := maxi(0, Settings.SHADOW_LEVELS.find(str(Settings.get_value("graphics", "shadows"))))
	sun.shadow_enabled = level > 0 and not _simple
	_bias = Vector2(0.08 if level <= 1 else 0.03, [4.0, 3.0, 1.4, 1.2][level])   # coarser shadows need more to stay off flat ground
	_apply_bias()
	sun.light_angular_distance = 0.0 if level <= 1 else sun_angular_size
	sun.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if level <= 1 or preset == Preset.MENU
		else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	# Two pictures instead of four: the nearest has to hold all of a long shadow near the camera, or the
	# thin parts of it (one's own head) fade away in the coarse one beyond.
	sun.directional_shadow_split_1 = 0.2 if level <= 1 and preset == Preset.OUTDOOR else 0.05
	sun.directional_shadow_max_distance = SHADOW_DISTANCES[level] + _shadow_height * 1.3 if preset == Preset.OUTDOOR else 40.0


## Light low over the horizon skims the ground: it would shade itself in stripes that crawl as the
## sun goes down. The lower it is, the more the shadows are kept off the ground.
func _apply_bias() -> void:
	var low := 1.0 - smoothstep(0.03, 0.25, _light_height)
	sun.shadow_bias = _bias.x * (1.0 + 1.5 * low)
	sun.shadow_normal_bias = _bias.y * (1.0 + 1.5 * low)


## The camera is this high above the ground: the shadows reach that much further, so the ground
## under something flying still shows its shadow (WorldView._reach_shadows).
func set_shadow_reach_above(height: float) -> void:
	_shadow_height = maxf(height, 0.0)
	_apply_shadows()


## The collider view (F3): no shadows, fog, reflections or other screen effects, for speed.
func set_simple(on: bool) -> void:
	_simple = on
	if on:
		for flag in [&"glow_enabled", &"ssao_enabled", &"ssil_enabled", &"ssr_enabled", &"volumetric_fog_enabled", &"fog_enabled"]:
			environment.set(flag, false)
		sun.shadow_enabled = false
	else:
		environment.fog_enabled = true
		apply_quality(str(Settings.get_value("graphics", "quality")))


# ------------------------------------------------------------------ lightning

func _ensure_lightning_light() -> void:
	if _lightning_light:
		return
	_rng.randomize()
	_lightning_light = DirectionalLight3D.new()
	_lightning_light.name = "Lightning"
	_lightning_light.rotation_degrees = Vector3(-30.0, sun_rotation_degrees.y + 120.0, 0.0)
	_lightning_light.light_color = Color(0.78, 0.85, 1.0)
	_lightning_light.light_energy = 0.0
	_lightning_light.shadow_enabled = false
	add_child(_lightning_light)


## Brightness of the picture, 1 = normal.
func set_exposure(value: float) -> void:
	_exposure = value
	environment.tonemap_exposure = value


## One lightning strike's light: 1-3 quick flickers of sky light and exposure.
func flash(strength := 1.0) -> void:
	_ensure_lightning_light()
	if _flash_tween and _flash_tween.is_valid():
		_flash_tween.kill()
	environment.tonemap_exposure = _exposure
	_flash_tween = create_tween()
	var flickers := _rng.randi_range(1, 3)
	for i in flickers:
		var peak := _rng.randf_range(2.5, 5.0) * strength
		var last := i == flickers - 1
		_flash_tween.tween_property(_lightning_light, "light_energy", peak, 0.03)
		_flash_tween.parallel().tween_property(environment, "tonemap_exposure", _exposure * (1.0 + 0.25 * strength), 0.03)
		_flash_tween.tween_property(_lightning_light, "light_energy", 0.0, _rng.randf_range(0.08, 0.18))
		# After the last, the eye takes a moment to settle: a slow, faint return.
		_flash_tween.parallel().tween_property(environment, "tonemap_exposure", _exposure, 0.9 if last else 0.15) \
				.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		_flash_tween.tween_interval(_rng.randf_range(0.04, 0.12))


## Menu ambience: random distant flashes for as long as the rig exists.
## (A child Timer rather than an awaited create_timer(): a coroutine suspended on a
## SceneTreeTimer at quit keeps that timer alive and Godot reports it as leaked.)
func _schedule_flash() -> void:
	var timer := Timer.new()
	timer.name = "LightningTimer"
	timer.one_shot = true
	add_child(timer)
	timer.timeout.connect(func() -> void:
		flash()
		timer.start(_rng.randf_range(lightning_interval.x, lightning_interval.y)))
	timer.start(_rng.randf_range(lightning_interval.x, lightning_interval.y))
