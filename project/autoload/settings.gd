extends Node
## Persistent user settings (user://settings.cfg), key bindings included ("controls" section:
## action -> bindings, see InputActions).
## Add a setting: put its default in DEFAULTS and handle it in _apply().
## Autoload order matters: UI → Settings → Net → Game (Settings applies the saved palette via UI).

signal changed(section: String, key: String, value: Variant)

# Autoloads preload helpers instead of relying on class_name (robust before the editor's class cache exists).
const _InputActions := preload("res://scripts/core/input_actions.gd")

const PATH := "user://settings.cfg"
const QUALITY_TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const UI_SCALES: Array[float] = [0.85, 1.0, 1.15, 1.3]

const DEFAULTS := {
	"display": {"fullscreen": false, "vsync": true, "max_fps": 0},
	"graphics": {"quality": "ultra", "view_distance": 120.0, "ground_detail": 2, "object_distance": 250.0, "tree_distance": 3.0, "shadows": "high", "photo_height": 0,
		"effects": true, "falling_leaves": 2},   # particle effects: blowing dust and snow, spray, puffs, smoke   # km, m, km: read by WorldView and Forests
	"audio": {"Master": 1.0, "Music": 0.8, "Environment": 1.0, "Vehicles": 1.0, "SFX": 1.0, "UI": 1.0, "Voice": 1.0},   # keys = audio bus names
	# color_vision: ColorVision.CHOICES. The hints of the keys stay until F4 hides them.
	"interface": {"palette": "storm", "ui_scale": 1.0, "show_debug_overlay": false, "show_waypoints": true,
		"show_controls_hint": true, "show_editor_hint": true, "show_vehicles_on_map": true, "color_vision": "standard",
		"vehicle_tip_shown": false,
		# tips: "all" (names, what "use" does and hover tips in menus), "names" (what is looked at and
		# its state only) or "off". hud_*: parts of the HUD in the world.
		"tips": "all", "hud_crosshair": true, "hud_chat": true},
	# The vehicle editor. background: "light", "dark" or "world"; hotbar: part ids (PartCatalog), "" = empty;
	# colors: the player's own paints (0xRRGGBB), -1 = an empty place; paint: what new parts are painted.
	"editor": {"background": "light", "auto_centre": true, "undo_steps": 100, "gallery": true, "grid": true, "placement_indicators": true, "front_and_back": true, "orbit": false,
		"hotbar": ["block", "wedge", "corner", "inner_corner", "pyramid", "inverse_pyramid", "pipe_small", "pipe_large", "servo", "hinge"],
		"colors": [-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1], "paint": 0xFFFFFF,
		# The hotbar of the Logic tab of a processor's page: command ids (LogicWords), "" = empty.
		"logic_hotbar": ["+", "-", "*", "/", ">", "<", "choose", "clamp", "memory", "output"]},
	# The chat in the world (Chat, its /settings window). text_size: pixels.
	"chat": {"always_show": false, "hide_system": false, "timestamps": false, "text_size": 16},
	# Read directly by gameplay code (player, world); live changes arrive through `changed`.
	# fov: in first person (seated or not); fov_third: in third person on foot; fov_vehicle: in third
	# person in a vehicle's seat (degrees, vertical).
	"gameplay": {"mouse_sensitivity": 1.0, "invert_y": false, "fov": 75.0, "fov_third": 75.0, "fov_vehicle": 75.0,
		"autosave_minutes": 5, "autosave_keep": 10, "pause_on_focus_loss": true},
	# Controls that switch on and off instead of being held (InputActions.CAN_TOGGLE).
	"toggles": {"move_forward": false, "sprint": false, "crouch": false, "zoom": false, "fly_forward": false, "fly_fast": false, "fly_faster": false, "photo_look": false},
	"multiplayer": {"friends_can_join": true, "most_players": 8, "persistent": false, "moves": true,   # last chosen when hosting
		"voice_chat": true,
		"last_joined_lobby": 0, "last_joined_name": "", "last_joined_time": 0.0},   # the server joined last (Continue)
	# The last result of the performance benchmark (PerformanceBenchmark); score 0: never run.
	"benchmark": {"score": 0, "physics": 0, "graphics": 0, "version": 0, "when": 0.0},
}
const MENU_FPS := 60
const PAUSED_FPS := 30          # behind the pause menu the world is a still picture, or (shared) goes on
const BACKGROUND_FPS := 20      # another window in front, and the world goes on (shared, or not paused)
const ASLEEP_FPS := 5           # another window in front, and nothing goes on: nothing is drawn either
const SHADOW_LEVELS: Array[String] = ["off", "low", "high", "ultra"]
const AUTOSAVE_CHOICES: Array[int] = [0, 2, 5, 10, 20]   # minutes; 0 = not by the clock
const MAX_AUTOSAVES := 50   # most autosaves kept per world
const GROUND_DETAILS: Array[int] = [16, 24, 32, 48, 64]   # triangles along a tile's side
const PHOTO_HEIGHTS: Array[int] = [0, 1080, 1440, 2160, 4320]   # pixels; 0 = as on screen
const MAX_FPS_CHOICES: Array[int] = [0, 30, 60, 120, 144, 240]

var _cfg := ConfigFile.new()
## `-- --default-settings`: ignore user://settings.cfg and never write it (screenshots, tests).
var _ephemeral := false
var _in_menu := false
var _paused := false
var _focused := true


func _ready() -> void:
	_ephemeral = "--default-settings" in OS.get_cmdline_user_args()
	load_settings()
	apply_all()
	(func() -> void: Net.changed.connect(_apply_frame_limit)).call_deferred()   # Net comes after


func load_settings() -> void:
	if _ephemeral:
		return
	var err := _cfg.load(PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("Couldn't read %s (error %d); using defaults." % [PATH, err])
	_forget_old()


## Settings of earlier versions that nothing reads any more are dropped (saved with the next change).
func _forget_old() -> void:
	# Before 0.3.13 one field of view was for every view: they all keep it.
	if _cfg.has_section_key("gameplay", "fov"):
		for key: String in ["fov_third", "fov_vehicle"]:
			if not _cfg.has_section_key("gameplay", key):
				_cfg.set_value("gameplay", key, _cfg.get_value("gameplay", "fov"))
	var actions := _InputActions.action_ids()
	for section in _cfg.get_sections():
		for key in _cfg.get_section_keys(section):
			var known: bool = StringName(key) in actions if section == "controls" else (DEFAULTS.get(section, {}) as Dictionary).has(key)
			if not known:
				_cfg.erase_section_key(section, key)


func save() -> void:
	if _ephemeral:
		return
	var err := _cfg.save(PATH)
	if err != OK:
		push_warning("Couldn't save %s (error %d)." % [PATH, err])


func get_value(section: String, key: String) -> Variant:
	return _cfg.get_value(section, key, default_value(section, key))


func default_value(section: String, key: String) -> Variant:
	if section == "controls":
		return _InputActions.defaults_for(key)
	return (DEFAULTS.get(section, {}) as Dictionary).get(key)


## Changes a setting, applies it immediately and (by default) saves to disk.
func set_value(section: String, key: String, value: Variant, persist: bool = true) -> void:
	_cfg.set_value(section, key, value)
	_apply(section, key)
	changed.emit(section, key, value)
	if persist:
		save()


## Applies a setting again, after something changed what it set (the benchmark's own shadows).
func reapply(section: String, key: String) -> void:
	_apply(section, key)


func apply_all() -> void:
	for section: String in DEFAULTS:
		var keys: Dictionary = DEFAULTS[section]
		for key: String in keys:
			_apply(section, key)
	for action in _InputActions.action_ids():
		_apply("controls", action)


func _apply(section: String, key: String) -> void:
	var value: Variant = get_value(section, key)
	var headless := DisplayServer.get_name() == "headless"
	match section:
		"display":
			if headless:
				return
			match key:
				"fullscreen":
					DisplayServer.window_set_mode(
						DisplayServer.WINDOW_MODE_FULLSCREEN if value else DisplayServer.WINDOW_MODE_WINDOWED)
				"vsync":
					DisplayServer.window_set_vsync_mode(
						DisplayServer.VSYNC_ENABLED if value else DisplayServer.VSYNC_DISABLED)
				"max_fps":
					_apply_frame_limit()
		"graphics":
			if key == "quality":
				_apply_render_quality(str(value))
			elif key == "shadows":
				_apply_shadow_quality(maxi(0, SHADOW_LEVELS.find(str(value))))
		"audio":
			var bus := AudioServer.get_bus_index(key)
			if bus >= 0:
				AudioServer.set_bus_volume_db(bus, linear_to_db(clampf(float(value), 0.0, 1.0)))
		"controls":
			if value is Array:
				_InputActions.apply(key, value)
		"toggles":
			_InputActions.toggles[StringName(key)] = bool(value)
			_InputActions.let_go([StringName(key)])
		"interface":
			match key:
				"palette":
					UI.set_palette_by_name(str(value))
				"color_vision":   # the palette's good and bad colours follow it
					UI.set_palette_by_name(str(get_value("interface", "palette")))
				"ui_scale":
					get_tree().root.content_scale_factor = clampf(float(value), 0.5, 2.0)
				"tips":
					UI.set_tooltips(str(value) == "all")


## Menus have nothing that moves fast: they are drawn at most MENU_FPS times a second.
func set_in_menu(on: bool) -> void:
	_in_menu = on
	_apply_frame_limit()


## The pause menu is open. The world is still or, shared, goes on behind it: either way it needs
## far fewer frames.
func set_paused(on: bool) -> void:
	_paused = on
	_apply_frame_limit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_focused = what == NOTIFICATION_APPLICATION_FOCUS_IN
		_apply_frame_limit.call_deferred()   # after the world has paused itself (World._notification)


## Loading, fading or another change of scene began or ended.
func refresh_frame_limit() -> void:
	_apply_frame_limit()


## Frames drawn and worked through each second. In another window's shadow nothing is drawn when
## nothing goes on (the world is paused, or there is none); the main loop then only listens.
func _apply_frame_limit() -> void:
	var limit := int(get_value("display", "max_fps"))
	var capped := func(most: int) -> int: return mini(limit if limit > 0 else most, most)
	# Nothing goes on: never while loading or changing scenes, which must not slow down.
	var asleep := not _focused and (get_tree().paused or _in_menu) and not Net.has_company() and not Game.is_transitioning()
	RenderingServer.render_loop_enabled = not asleep
	if asleep:
		Engine.max_fps = ASLEEP_FPS
	elif not _focused:
		Engine.max_fps = capped.call(BACKGROUND_FPS)
	elif _in_menu:
		Engine.max_fps = capped.call(MENU_FPS)
	elif _paused:
		Engine.max_fps = capped.call(PAUSED_FPS)
	else:
		Engine.max_fps = limit


## Sharpness and softness of shadows. How far they reach: LightingRig and WorldView.
func _apply_shadow_quality(level: int) -> void:
	var softness: Array[RenderingServer.ShadowQuality] = [
		RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW,
		RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, RenderingServer.SHADOW_QUALITY_SOFT_HIGH]
	RenderingServer.directional_soft_shadow_filter_set_quality(softness[level])
	RenderingServer.positional_soft_shadow_filter_set_quality(softness[level])
	RenderingServer.directional_shadow_atlas_set_size([256, 2048, 4096, 8192][level], true)


## Global (per-viewport / RenderingServer) quality knobs. Per-scene effects live in LightingRig.
func _apply_render_quality(quality: String) -> void:
	var tier := maxi(0, QUALITY_TIERS.find(quality))
	# Shaders read it themselves (world_common.gdshaderinc: world_quality).
	RenderingServer.global_shader_parameter_set(&"world_quality", float(tier))
	var ssao_quality: Array[RenderingServer.EnvironmentSSAOQuality] = [
		RenderingServer.ENV_SSAO_QUALITY_VERY_LOW, RenderingServer.ENV_SSAO_QUALITY_LOW,
		RenderingServer.ENV_SSAO_QUALITY_MEDIUM, RenderingServer.ENV_SSAO_QUALITY_HIGH]
	RenderingServer.environment_set_ssao_quality(ssao_quality[tier], true, 0.5, 2, 50.0, 300.0)

	var ssil_quality: Array[RenderingServer.EnvironmentSSILQuality] = [
		RenderingServer.ENV_SSIL_QUALITY_VERY_LOW, RenderingServer.ENV_SSIL_QUALITY_LOW,
		RenderingServer.ENV_SSIL_QUALITY_MEDIUM, RenderingServer.ENV_SSIL_QUALITY_HIGH]
	RenderingServer.environment_set_ssil_quality(ssil_quality[tier], tier < 2, 0.5, 4, 50.0, 300.0)
	RenderingServer.environment_glow_set_use_bicubic_upscale(tier >= 2)
	RenderingServer.environment_set_volumetric_fog_volume_size([64, 64, 64, 96][tier], [32, 48, 64, 64][tier])
	RenderingServer.environment_set_volumetric_fog_filter_active(tier >= 1)
	RenderingServer.sub_surface_scattering_set_quality(
		RenderingServer.SUB_SURFACE_SCATTERING_QUALITY_HIGH if tier >= 3 else RenderingServer.SUB_SURFACE_SCATTERING_QUALITY_LOW)
	RenderingServer.screen_space_roughness_limiter_set_active(true, 0.25, 0.18)

	var viewport := get_viewport()
	var msaa: Array[Viewport.MSAA] = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_4X]
	viewport.msaa_3d = msaa[tier]
	viewport.screen_space_aa = _screen_space_aa(tier)
	viewport.use_debanding = tier >= 1
	viewport.mesh_lod_threshold = [4.0, 2.0, 1.0, 0.5][tier]


## FXAA on Low; SMAA (sharper, Godot 4.5+) on High/Ultra when the engine has it.
static func _screen_space_aa(tier: int) -> Viewport.ScreenSpaceAA:
	if tier == 0:
		return Viewport.SCREEN_SPACE_AA_FXAA
	if tier >= 2 and ClassDB.class_has_integer_constant(&"Viewport", &"SCREEN_SPACE_AA_SMAA"):
		return ClassDB.class_get_integer_constant(&"Viewport", &"SCREEN_SPACE_AA_SMAA") as Viewport.ScreenSpaceAA
	return Viewport.SCREEN_SPACE_AA_DISABLED
