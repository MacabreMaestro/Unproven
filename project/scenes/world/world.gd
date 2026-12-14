extends Node3D
## The playable world: generated terrain + lake, first-person player, building, the storm cycle,
## HUD, pause menu, save/load. Started through Game (New Game / Continue → loading screen);
## run directly (F6) it makes a fresh random world.
##
## Automated check:
##   godot --headless --path project res://scenes/world/world.tscn -- --smoke-test --default-settings
## walks the player, builds, runs a storm, saves + reloads, prints "WORLD SMOKE TEST PASS".
## Dev flags: `--storm-now` starts the world mid-storm; `--pause-now` opens the pause menu.

const WATER_LEVEL := 0.0
const TERRAIN_SAMPLES := 256
const AUTOSAVE_AFTER_STORM := true

@onready var physics_world: SWPhysicsWorld = $SWPhysicsWorld
@onready var lighting: LightingRig = $LightingRig
@onready var terrain_instance: MeshInstance3D = $Terrain
@onready var water: MeshInstance3D = $Water
@onready var player: Player = $Player
@onready var blocks: BlockStore = $Blocks
@onready var build_tool: BuildTool = $BuildTool
@onready var storm: Storm = $Storm
@onready var weather: WeatherEffects = $Weather
@onready var hud: Hud = $HUD/Hud
@onready var pause_menu: PauseMenu = $PauseMenu

var terrain: SWTerrain
var world_seed := 0
var play_time := 0.0
var save_path := SaveSystem.DEFAULT_PATH


func _ready() -> void:
	Game.set_state(Game.State.IN_GAME)
	var session := Game.take_session()
	var save: Dictionary = session.get("save", {})
	world_seed = int(session.get("seed", save.get("seed", randi())))

	_build_world()
	storm.ground_height = terrain.get_plateau_height()
	build_tool.terrain = terrain
	hud.bind(storm, build_tool, blocks)
	weather.terrain_material = terrain_instance.material_override as ShaderMaterial
	weather.water_material = water.material_override as ShaderMaterial

	if save.is_empty():
		_spawn_new()
	else:
		restore(save)

	pause_menu.save_requested.connect(func() -> void: save_game())
	pause_menu.quit_to_menu_requested.connect(func() -> void:
		save_game()
		Game.goto_main_menu())
	storm.storm_survived.connect(func(_count: int) -> void:
		if AUTOSAVE_AFTER_STORM:
			save_game("Autosaved"))

	if "--storm-now" in OS.get_cmdline_user_args():   # dev: skip straight to a storm
		storm.skip_to(Storm.Phase.STORM)
	if "--pause-now" in OS.get_cmdline_user_args():   # dev: open the pause menu (screenshots)
		get_tree().create_timer(1.0).timeout.connect(Game.toggle_pause)
	if "--smoke-test" in OS.get_cmdline_user_args():
		_run_smoke_test.call_deferred()


func _build_world() -> void:
	terrain = SWTerrain.new()
	terrain.generate(world_seed, TERRAIN_SAMPLES, 1.0)
	terrain_instance.mesh = terrain.build_mesh(WATER_LEVEL)
	terrain_instance.material_override = MaterialLibrary.terrain()
	physics_world.add_terrain(terrain)

	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * terrain.get_extent()
	plane.subdivide_width = 8
	plane.subdivide_depth = 8
	water.mesh = plane
	water.position.y = WATER_LEVEL
	water.material_override = MaterialLibrary.water()
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _spawn_new() -> void:
	var spawn := Vector3(0.0, terrain.get_height(0.0, 6.0) + 0.05, 6.0)
	player.spawn(spawn, 0.0, deg_to_rad(-8.0))


func _process(delta: float) -> void:
	if Game.state == Game.State.IN_GAME:
		play_time += delta


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"quick_save") and Game.state == Game.State.IN_GAME:
		save_game("Quick saved")
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ save / load

func collect_save_data() -> Dictionary:
	return {
		"seed": world_seed,
		"play_time": play_time,
		"player": {
			"position": SaveSystem.vec3_to_array(player.feet_position()),
			"yaw": player.yaw,
			"pitch": player.pitch,
		},
		"selected_block": build_tool.selected,
		"storm": storm.serialize(),
		"blocks": blocks.serialize(),
	}


func save_game(message := "Game saved") -> bool:
	var err := SaveSystem.save_game(collect_save_data(), save_path)
	if err != OK:
		hud.show_toast("Save failed (%s)" % error_string(err))
		push_error("Saving to %s failed: %s" % [save_path, error_string(err)])
		return false
	hud.show_toast(message)
	return true


func restore(data: Dictionary) -> void:
	play_time = float(data.get("play_time", 0.0))
	var p: Dictionary = data.get("player", {})
	var feet := SaveSystem.array_to_vec3(p.get("position"), Vector3(0, terrain.get_height(0, 6) + 0.05, 6))
	player.spawn(feet + Vector3.UP * 0.05, float(p.get("yaw", 0.0)), float(p.get("pitch", 0.0)))
	build_tool.select(int(data.get("selected_block", 0)))
	storm.deserialize(data.get("storm", {}))
	blocks.deserialize(data.get("blocks", []))


# ------------------------------------------------------------------ automated smoke test

func _physics_frames(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _run_smoke_test() -> void:
	var failures: PackedStringArray = []
	save_path = "user://saves/smoke_test.json"

	# 1. The player lands on the plateau.
	await _physics_frames(120)
	var feet := player.feet_position()
	if not player.is_on_ground():
		failures.append("player isn't standing on the ground (feet %s)" % feet)
	if absf(feet.y - terrain.get_height(feet.x, feet.z)) > 0.15:
		failures.append("player feet %.2f m off the terrain" % (feet.y - terrain.get_height(feet.x, feet.z)))

	# 2. Building: aim at the ground in front and place; then stack on top of it.
	var eye := feet + Vector3(0, Player.EYE_HEIGHT, 0)
	build_tool.update_target(eye, Vector3(0, -0.45, -1))
	var first := build_tool.place_at_target()
	if first < 0:
		failures.append("couldn't place a block on the ground (target %s)" % build_tool.target)
	await _physics_frames(60)
	if first >= 0:
		var top := blocks.get_transform_of(first).origin
		build_tool.select(1)
		build_tool.update_target(top + Vector3(0, 3, 0), Vector3.DOWN)
		if build_tool.place_at_target() < 0:
			failures.append("couldn't stack a block on another block")
	await _physics_frames(90)
	if blocks.count() != 2:
		failures.append("expected 2 blocks, have %d" % blocks.count())

	# 3. Removing what you look at (aim at the bottom block's centre).
	if first >= 0:
		build_tool.update_target(eye, blocks.get_transform_of(first).origin - eye)
	var hovered: int = build_tool.target.get("hovered_block", -1)
	if hovered < 0 or build_tool.remove_at_target() != hovered or blocks.count() != 1:
		failures.append("removing the aimed-at block failed (target %s)" % build_tool.target)

	# 4. A tower of timber, then a storm.
	for i in 4:
		blocks.place(0, Vector3(4, terrain.get_plateau_height() + 0.5 + i, -4), Quaternion.IDENTITY)
	storm.skip_to(Storm.Phase.STORM)
	await _physics_frames(180)
	if storm.wind_velocity.length() < 1.0:
		failures.append("storm produced no wind")
	storm.strike()

	# 5. Save, wipe, reload: same blocks and storm state come back.
	var count_before := blocks.count()
	var storm_phase := storm.phase
	if not save_game():
		failures.append("save failed")
	var data := SaveSystem.load_game(save_path)
	blocks.clear()
	restore(data)
	if blocks.count() != count_before:
		failures.append("reload restored %d blocks, expected %d" % [blocks.count(), count_before])
	if storm.phase != storm_phase:
		failures.append("reload changed the storm phase")
	SaveSystem.delete_save(save_path)

	# 6. Pause → Settings overlay → back to the pause menu → resume.
	Game.toggle_pause()
	await get_tree().process_frame
	if not (get_tree().paused and pause_menu.is_showing_buttons()):
		failures.append("pausing didn't pause the tree / show the pause menu")
	var page := pause_menu.open_settings()
	await get_tree().process_frame
	if pause_menu.is_showing_buttons() or not page.is_inside_tree():
		failures.append("settings overlay didn't open over the pause menu")
	page.go_back()
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(page) or not pause_menu.is_showing_buttons() or Game.state != Game.State.PAUSED:
		failures.append("closing the settings overlay didn't return to the pause menu")
	Game.toggle_pause()
	await get_tree().process_frame
	if get_tree().paused or pause_menu.is_open() or Game.state != Game.State.IN_GAME:
		failures.append("resume didn't unpause")

	print("WORLD SMOKE TEST %s (seed %d, blocks %d, wind %.1f m/s, bodies %d)" % [
		"PASS" if failures.is_empty() else "FAIL\n  - " + "\n  - ".join(failures),
		world_seed, blocks.count(), storm.wind_velocity.length(), physics_world.get_body_count()])
	get_tree().quit(0 if failures.is_empty() else 1)
