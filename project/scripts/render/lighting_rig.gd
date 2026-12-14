class_name LightingRig
extends Node3D
## Shared, quality-aware lighting for every 3D scene: WorldEnvironment (sky/fog/tonemap/GI)
## + key "sun" light with soft PCSS shadows + cool fill light. Drop one into a scene and pick
## a preset; it follows Settings → Graphics → Quality and the UI palette automatically.
##
## Quality tiers (Settings.QUALITY_TIERS):
##   low     hard-ish shadows, 2 cascades, no SSAO/SSIL/volumetrics
##   medium  soft shadows, SSAO, glow
##   high    + SSIL, volumetric fog, 4 cascades, longer shadow distance       (default)
##   ultra   + SDFGI (outdoor), longest shadow distance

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
var world_environment: WorldEnvironment
var sun: DirectionalLight3D
var fill: DirectionalLight3D

var _sky_material: ProceduralSkyMaterial
var _lightning_light: DirectionalLight3D
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_build()
	_apply_palette(UI.palette)
	apply_quality(str(Settings.get_value("graphics", "quality")))
	UI.palette_changed.connect(_apply_palette)
	Settings.changed.connect(_on_setting_changed)
	if lightning:
		_start_lightning()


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
	environment.glow_intensity = 0.55
	environment.glow_bloom = 0.04
	environment.glow_hdr_threshold = 1.1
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
		var sky := Sky.new()
		sky.sky_material = _sky_material
		environment.background_mode = Environment.BG_SKY
		environment.sky = sky
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		environment.ambient_light_energy = 0.75
		environment.fog_enabled = true
		environment.fog_aerial_perspective = 0.35
		environment.fog_sky_affect = 0.55
		environment.fog_density = 0.014 if preset == Preset.MENU else 0.0035
		environment.volumetric_fog_density = 0.012 if preset == Preset.MENU else 0.006
		environment.volumetric_fog_anisotropy = 0.45
		environment.volumetric_fog_length = 80.0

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
	sun.shadow_blur = 1.0
	sun.directional_shadow_blend_splits = true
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
	# Storm sky derived from the palette background: darker zenith, lighter hazy horizon.
	_sky_material.sky_top_color = bg.darkened(0.45)
	_sky_material.sky_horizon_color = bg.lightened(0.18)
	_sky_material.ground_horizon_color = bg.lightened(0.1)
	_sky_material.ground_bottom_color = bg.darkened(0.7)
	_sky_material.sun_angle_max = 25.0
	environment.fog_light_color = bg.lightened(0.12)
	environment.volumetric_fog_albedo = bg.lightened(0.55)


func apply_quality(quality: String) -> void:
	var tier := maxi(0, Settings.QUALITY_TIERS.find(quality))
	var outdoor := preset == Preset.OUTDOOR
	var has_sky := preset != Preset.LOADING

	environment.glow_enabled = tier >= 1
	environment.ssao_enabled = tier >= 1
	environment.ssil_enabled = tier >= 2
	environment.volumetric_fog_enabled = tier >= 2 and has_sky
	environment.sdfgi_enabled = tier >= 3 and outdoor
	if environment.sdfgi_enabled:
		environment.sdfgi_use_occlusion = true
		environment.sdfgi_cascades = 4
		environment.sdfgi_min_cell_size = 0.2

	sun.light_angular_distance = 0.0 if tier == 0 else sun_angular_size
	sun.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if tier == 0
		else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	sun.directional_shadow_max_distance = [60.0, 100.0, 160.0, 240.0][tier] if outdoor else 40.0


# ------------------------------------------------------------------ lightning

func _start_lightning() -> void:
	_rng.randomize()
	_lightning_light = DirectionalLight3D.new()
	_lightning_light.name = "Lightning"
	_lightning_light.rotation_degrees = Vector3(-30.0, sun_rotation_degrees.y + 120.0, 0.0)
	_lightning_light.light_color = Color(0.78, 0.85, 1.0)
	_lightning_light.light_energy = 0.0
	_lightning_light.shadow_enabled = false
	add_child(_lightning_light)
	_schedule_flash()


func _schedule_flash() -> void:
	if not is_inside_tree():
		return
	await get_tree().create_timer(_rng.randf_range(lightning_interval.x, lightning_interval.y)).timeout
	if not is_inside_tree():
		return
	var base_exposure := environment.tonemap_exposure
	var tween := create_tween()
	for i in _rng.randi_range(1, 3):   # 1-3 flickers per strike
		var peak := _rng.randf_range(2.5, 5.0)
		tween.tween_property(_lightning_light, "light_energy", peak, 0.03)
		tween.parallel().tween_property(environment, "tonemap_exposure", base_exposure * 1.25, 0.03)
		tween.tween_property(_lightning_light, "light_energy", 0.0, _rng.randf_range(0.08, 0.18))
		tween.parallel().tween_property(environment, "tonemap_exposure", base_exposure, 0.15)
		tween.tween_interval(_rng.randf_range(0.04, 0.12))
	await tween.finished
	_schedule_flash()
