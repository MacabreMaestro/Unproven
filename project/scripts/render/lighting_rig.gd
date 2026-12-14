class_name LightingRig
extends Node3D
## Shared, quality-aware lighting for every 3D scene: WorldEnvironment (sky/fog/tonemap/GI)
## + key "sun" light with soft PCSS shadows + cool fill light. Drop one into a scene and pick
## a preset; it follows Settings → Graphics → Quality and the UI palette automatically.
##
## Quality tiers (Settings.QUALITY_TIERS):
##   low     hard-ish shadows, 2 cascades, no SSAO/SSIL/SSR/volumetrics
##   medium  soft shadows, SSAO, glow (glare)
##   high    + SSIL, screen-space reflections, volumetric fog + light shafts, 4 cascades
##   ultra   + SDFGI global illumination, longest shadow distance, menu auto exposure (default)
## Refraction lives in materials: see MaterialLibrary (water, glass).
## Weather: set_storm_level(0..1) darkens sky and sun and thickens fog; flash() = lightning.

enum Preset { MENU, LOADING, OUTDOOR }

@export var preset: Preset = Preset.OUTDOOR
@export var sun_rotation_degrees := Vector3(-50.0, 32.0, 0.0)
@export var sun_energy := 1.6
## Angular size of the sun in degrees: larger = softer shadow penumbra (PCSS).
@export_range(0.0, 5.0, 0.1) var sun_angular_size := 1.2
## Occasional distant lightning flashes (menu ambience).
@export var lightning := false
@export var lightning_interval := Vector2(5.0, 13.0)

var environment: Environment
var camera_attributes: CameraAttributesPractical
var world_environment: WorldEnvironment
var sun: DirectionalLight3D
var fill: DirectionalLight3D

## 0 = clear, 1 = full storm (set by the Storm system via set_storm_level).
var storm_level := 0.0

var _sky_material: ProceduralSkyMaterial
var _lightning_light: DirectionalLight3D
var _flash_tween: Tween
var _rng := RandomNumberGenerator.new()
# Clear-weather values captured from palette/preset; storm_level blends away from them.
var _base := {}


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


func _build() -> void:
	environment = Environment.new()
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure = 1.0
	environment.adjustment_enabled = true
	environment.adjustment_contrast = 1.06
	environment.adjustment_saturation = 0.95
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
	environment.ssil_radius = 4.0
	environment.ssil_intensity = 0.8
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	if preset == Preset.LOADING:
		environment.background_mode = Environment.BG_COLOR
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_energy = 0.45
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
		environment.fog_density = 0.014 if preset == Preset.MENU else 0.0007   # world: haze toward the ~2.5 km horizon
		environment.volumetric_fog_density = 0.012 if preset == Preset.MENU else 0.003
		environment.volumetric_fog_anisotropy = 0.45
		environment.volumetric_fog_length = 80.0
		environment.volumetric_fog_gi_inject = 0.6

	# Physically-based camera: auto exposure in the menu backdrop (ultra);
	# the menu gets a gentle far depth-of-field so the 3D backdrop stays behind the UI.
	camera_attributes = CameraAttributesPractical.new()
	camera_attributes.auto_exposure_min_sensitivity = 60.0
	camera_attributes.auto_exposure_max_sensitivity = 400.0
	camera_attributes.auto_exposure_speed = 0.6
	camera_attributes.auto_exposure_scale = 0.45
	if preset == Preset.MENU:
		camera_attributes.dof_blur_far_distance = 16.0
		camera_attributes.dof_blur_far_transition = 12.0
		camera_attributes.dof_blur_amount = 0.06

	world_environment = WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = environment
	world_environment.camera_attributes = camera_attributes
	add_child(world_environment)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = sun_rotation_degrees
	sun.light_energy = sun_energy
	sun.light_color = Color(0.94, 0.95, 1.0)
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 1.0
	sun.directional_shadow_blend_splits = true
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
	var bg := p.background
	fill.light_color = p.accent.lerp(Color.WHITE, 0.4)
	if preset == Preset.LOADING:
		environment.background_color = bg
		environment.ambient_light_color = bg.lightened(0.45)
		return
	if preset == Preset.OUTDOOR:
		# Natural daylight; the palette only nudges the haze so schemes still feel distinct.
		_sky_material.sky_top_color = Color(0.22, 0.4, 0.68)
		_sky_material.sky_horizon_color = Color(0.66, 0.74, 0.82).lerp(p.accent, 0.06)
		_sky_material.ground_horizon_color = Color(0.5, 0.52, 0.5)
		_sky_material.ground_bottom_color = Color(0.16, 0.16, 0.15)
		environment.fog_light_color = Color(0.62, 0.7, 0.8)
		environment.volumetric_fog_albedo = Color(0.85, 0.88, 0.92)
	else:
		# Menu: moody sky derived from the palette background (darker zenith, hazy horizon).
		_sky_material.sky_top_color = bg.darkened(0.45)
		_sky_material.sky_horizon_color = bg.lightened(0.18)
		_sky_material.ground_horizon_color = bg.lightened(0.1)
		_sky_material.ground_bottom_color = bg.darkened(0.7)
		environment.fog_light_color = bg.lightened(0.12)
		environment.volumetric_fog_albedo = bg.lightened(0.55)
	_base = {
		"sky_top": _sky_material.sky_top_color,
		"sky_horizon": _sky_material.sky_horizon_color,
		"ground_horizon": _sky_material.ground_horizon_color,
		"fog_color": environment.fog_light_color,
		"fog_albedo": environment.volumetric_fog_albedo,
		"fog_density": environment.fog_density,
		"volumetric_density": environment.volumetric_fog_density,
		"ambient": environment.ambient_light_energy,
		"sun_color": sun.light_color,
	}
	_apply_storm()


# ------------------------------------------------------------------ weather

func set_storm_level(level: float) -> void:
	level = clampf(level, 0.0, 1.0)
	if is_equal_approx(level, storm_level):
		return
	storm_level = level
	_apply_storm()


func _apply_storm() -> void:
	if preset == Preset.LOADING or _base.is_empty():
		return
	var t := storm_level
	var slate := Color(0.2, 0.23, 0.27)   # heavy storm cloud
	sun.light_energy = sun_energy * lerpf(1.0, 0.22, t)
	sun.light_color = (_base.sun_color as Color).lerp(Color(0.62, 0.68, 0.76), t)
	_sky_material.sky_top_color = (_base.sky_top as Color).lerp(slate.darkened(0.45), t)
	_sky_material.sky_horizon_color = (_base.sky_horizon as Color).lerp(slate, t)
	_sky_material.ground_horizon_color = (_base.ground_horizon as Color).lerp(slate.darkened(0.2), t)
	environment.fog_light_color = (_base.fog_color as Color).lerp(slate.lightened(0.05), t)
	environment.volumetric_fog_albedo = (_base.fog_albedo as Color).lerp(Color(0.32, 0.35, 0.39), t)
	environment.fog_density = float(_base.fog_density) * lerpf(1.0, 6.0, t)
	environment.volumetric_fog_density = float(_base.volumetric_density) * lerpf(1.0, 4.0, t)
	environment.ambient_light_energy = float(_base.ambient) * lerpf(1.0, 0.5, t)


func apply_quality(quality: String) -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(quality))
	var outdoor := preset == Preset.OUTDOOR
	var has_sky := preset != Preset.LOADING

	environment.glow_enabled = tier >= 1
	environment.ssao_enabled = tier >= 1
	environment.ssil_enabled = tier >= 2
	environment.ssr_enabled = tier >= 2 and has_sky
	environment.ssr_max_steps = 96 if tier >= 3 else 56
	environment.volumetric_fog_enabled = tier >= 2 and has_sky
	environment.sdfgi_enabled = tier >= 3 and has_sky
	if environment.sdfgi_enabled:
		environment.sdfgi_use_occlusion = true
		environment.sdfgi_read_sky_light = true
		environment.sdfgi_cascades = 6 if outdoor else 4
		environment.sdfgi_min_cell_size = 0.2
		environment.sdfgi_energy = 0.9
	# Outdoors the storm's darkness is the point, so exposure stays fixed there.
	camera_attributes.auto_exposure_enabled = tier >= 3 and preset == Preset.MENU
	camera_attributes.dof_blur_far_enabled = tier >= 2 and preset == Preset.MENU

	sun.light_angular_distance = 0.0 if tier == 0 else sun_angular_size
	sun.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if tier == 0
		else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	sun.directional_shadow_max_distance = [60.0, 100.0, 160.0, 250.0][tier] if outdoor else 40.0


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


## One lightning strike's light: 1-3 quick flickers of sky light and exposure.
func flash(strength := 1.0) -> void:
	_ensure_lightning_light()
	if _flash_tween and _flash_tween.is_valid():
		_flash_tween.kill()
	environment.tonemap_exposure = 1.0
	_flash_tween = create_tween()
	for i in _rng.randi_range(1, 3):
		var peak := _rng.randf_range(2.5, 5.0) * strength
		_flash_tween.tween_property(_lightning_light, "light_energy", peak, 0.03)
		_flash_tween.parallel().tween_property(environment, "tonemap_exposure", 1.0 + 0.25 * strength, 0.03)
		_flash_tween.tween_property(_lightning_light, "light_energy", 0.0, _rng.randf_range(0.08, 0.18))
		_flash_tween.parallel().tween_property(environment, "tonemap_exposure", 1.0, 0.15)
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
