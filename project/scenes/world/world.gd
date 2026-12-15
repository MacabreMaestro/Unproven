extends Node3D
## The playable world, built from a save slot's world map: the area around the start point
## (terrain with physics), scenery out to the horizon, the sea, the player, building, the
## storm cycle, HUD, pause menu and saving. Opened through Game.play_slot(); run directly
## (F6, --goto=play) it makes a throwaway default world that is only kept if you save it.
##
## Until the world streams in chunks, the playable area is a square of PLAYABLE_SAMPLES metres
## around the start point, walled in by invisible boundaries.
##
## Automated check:
##   godot --headless --path project res://scenes/world/world.tscn -- --smoke-test --default-settings
## walks the player, builds, runs a storm, saves + reloads, pauses; prints "WORLD SMOKE TEST PASS".
## Dev flags: `--storm-now` starts the world mid-storm; `--pause-now` opens the pause menu.

const SEA_LEVEL := 0.0
const PLAYABLE_SAMPLES := 256        # 255 m square, 1 m cells
const SCENERY_SAMPLES := 161         # 5.1 km square, 32 m cells (lines up with the playable edge)
const SCENERY_CELL := 32.0
const AUTOSAVE_AFTER_STORM := true

@onready var physics_world: UnpPhysicsWorld = $UnpPhysicsWorld
@onready var lighting: LightingRig = $LightingRig
@onready var terrain_instance: MeshInstance3D = $Terrain
@onready var scenery_instance: MeshInstance3D = $Scenery
@onready var water: MeshInstance3D = $Water
@onready var player: Player = $Player
@onready var blocks: BlockStore = $Blocks
@onready var build_tool: BuildTool = $BuildTool
@onready var storm: Storm = $Storm
@onready var weather: WeatherEffects = $Weather
@onready var hud: Hud = $HUD/Hud
@onready var pause_menu: PauseMenu = $PauseMenu

var config := {}          # WorldConfig dictionary
var world_map: UnpWorldMap
var terrain: UnpTerrain
var slot := ""            # save slot; "" = not saved yet
var play_time := 0.0

var _since_save := 0.0    # seconds played since the last save


func _ready() -> void:
	Game.set_state(Game.State.IN_GAME)
	var session := Game.take_session()
	var state := {}
	slot = str(session.get("slot", ""))
	if slot.is_empty():
		_make_throwaway_world()
	else:
		var data := SaveSystem.load_world(slot)
		world_map = MapFile.load_from(SaveSystem.slot_dir(slot))
		if data.is_empty() or world_map == null:
			push_error("World save '%s' is missing or damaged." % slot)
			Game.goto_main_menu.call_deferred()
			return
		config = WorldConfig.sanitize(data.config)
		state = data.state

	_build_world()
	build_tool.terrain = terrain
	storm.ground_height = terrain.get_height(0.0, 0.0)
	storm.set_enabled(bool(WorldConfig.preset_flag(config, "storms")))
	hud.bind(storm, build_tool, blocks)
	weather.terrain_material = terrain_instance.material_override as ShaderMaterial
	weather.water_material = water.material_override as ShaderMaterial

	if state.is_empty():
		_spawn_new()
	else:
		restore(state)

	pause_menu.save_requested.connect(func() -> void: save_game())
	# If saving fails, stay in the world: the HUD says why, and nothing is lost.
	pause_menu.quit_to_menu_requested.connect(func() -> void:
		if save_game():
			Game.goto_main_menu()
		else:
			Game.toggle_pause())
	pause_menu.quit_to_desktop_requested.connect(func() -> void:
		if save_game():
			Game.quit_game()
		else:
			Game.toggle_pause())
	storm.storm_survived.connect(func(_count: int) -> void:
		if AUTOSAVE_AFTER_STORM:
			save_game("Autosaved"))

	if "--storm-now" in OS.get_cmdline_user_args():   # dev: skip straight to a storm
		storm.skip_to(Storm.Phase.STORM)
	if "--pause-now" in OS.get_cmdline_user_args():   # dev: open the pause menu (screenshots)
		get_tree().create_timer(1.0).timeout.connect(Game.toggle_pause)
	if "--smoke-test" in OS.get_cmdline_user_args():
		_run_smoke_test.call_deferred()


## Default world with a random seed, starting at the nearest good spot to the map centre.
func _make_throwaway_world() -> void:
	config = WorldConfig.create("default")
	config.name = SaveSystem.unused_name()
	world_map = UnpWorldMap.new()
	world_map.generate(WorldConfig.map_settings(config))
	var spawn := world_map.find_spawn(Vector2.ZERO)
	config.spawn_km = [spawn.x, spawn.y]


func spawn_km() -> Vector2:
	return Vector2(float(config.spawn_km[0]), float(config.spawn_km[1]))


func _build_world() -> void:
	var local_seed := int(config.seed)
	terrain = UnpTerrain.new()
	terrain.generate_local(world_map, spawn_km(), local_seed, PLAYABLE_SAMPLES, 1.0)
	terrain_instance.mesh = terrain.build_mesh(SEA_LEVEL)
	terrain_instance.material_override = MaterialLibrary.terrain()
	physics_world.add_terrain(terrain)

	# Scenery to the horizon (no physics): same heights, meets the playable edge exactly.
	var scenery := UnpTerrain.new()
	scenery.generate_surroundings(world_map, spawn_km(), local_seed, PLAYABLE_SAMPLES, 1.0, SCENERY_SAMPLES, SCENERY_CELL)
	scenery_instance.mesh = scenery.build_mesh(SEA_LEVEL)
	scenery_instance.material_override = terrain_instance.material_override

	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * scenery.get_extent()
	plane.subdivide_width = 16
	plane.subdivide_depth = 16
	water.mesh = plane
	water.position.y = SEA_LEVEL
	water.material_override = MaterialLibrary.water()
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_add_boundary()


## Invisible walls around the playable square keep the player and blocks inside it.
func _add_boundary() -> void:
	var half := terrain.get_extent() * 0.5
	var ground := terrain.get_height(0.0, 0.0)
	var wall_half_height := 600.0
	for side: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		var center := Vector3(side.x * (half + 0.5), ground, side.y * (half + 0.5))
		var extents := Vector3(0.5 if side.x != 0.0 else half + 1.0, wall_half_height, 0.5 if side.y != 0.0 else half + 1.0)
		physics_world.add_static_box(center, extents)


func _spawn_new() -> void:
	var feet := Vector3(0.0, terrain.get_height(0.0, 0.0) + 0.05, 0.0)
	player.spawn(feet, 0.0, deg_to_rad(-8.0))


func _process(delta: float) -> void:
	if Game.state != Game.State.IN_GAME:
		return
	play_time += delta
	_since_save += delta
	# A world that was never saved (started from the editor) stays a throwaway.
	var minutes := int(Settings.get_value("gameplay", "autosave_minutes"))
	if minutes > 0 and _since_save >= minutes * 60.0 and not slot.is_empty():
		save_game("Autosaved")


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if Game.state == Game.State.IN_GAME and not Game.is_transitioning() \
				and bool(Settings.get_value("gameplay", "pause_on_focus_loss")):
			Game.toggle_pause()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		if is_node_ready() and not slot.is_empty() and Game.state in [Game.State.IN_GAME, Game.State.PAUSED]:
			save_game()


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME:
		return
	if event.is_action_pressed(&"quick_save"):
		save_game("Quick saved")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"toggle_controls_hint"):
		Settings.set_value("interface", "show_controls_hint",
			not bool(Settings.get_value("interface", "show_controls_hint")))
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ save / load

func collect_state() -> Dictionary:
	return {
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


## Saves into this world's slot (a throwaway world gets its own slot on its first save).
func save_game(message := "Game saved") -> bool:
	_since_save = 0.0   # also after a failure, so autosave doesn't retry every frame
	var err := OK
	if slot.is_empty():
		slot = SaveSystem.create_slot(str(config.name))
		err = ERR_CANT_CREATE if slot.is_empty() else MapFile.save(SaveSystem.slot_dir(slot), world_map)
	if err == OK:
		err = SaveSystem.save_world(slot, config, collect_state())
	if err != OK:
		hud.show_toast("Save failed (%s)" % error_string(err))
		push_error("Saving world '%s' failed: %s" % [slot, error_string(err)])
		return false
	hud.show_toast(message)
	return true


func restore(state: Dictionary) -> void:
	play_time = float(state.get("play_time", 0.0))
	var p: Dictionary = state.get("player", {})
	var fallback := Vector3(0.0, terrain.get_height(0.0, 0.0) + 0.05, 0.0)
	var feet := SaveSystem.array_to_vec3(p.get("position"), fallback)
	player.spawn(feet + Vector3.UP * 0.05, float(p.get("yaw", 0.0)), float(p.get("pitch", 0.0)))
	build_tool.select(int(state.get("selected_block", 0)))
	if storm.enabled:
		storm.deserialize(state.get("storm", {}))
	blocks.deserialize(state.get("blocks", []))
	build_tool.clear_history()


# ------------------------------------------------------------------ automated smoke test

func _physics_frames(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _run_smoke_test() -> void:
	var failures: PackedStringArray = []
	SaveSystem.root = "user://test_saves"   # never touch real saves
	Storage.use_trash = false
	if not world_map.is_land(spawn_km()):
		failures.append("start point %s is not on land" % spawn_km())

	# 1. The player lands on the ground.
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

	# Undo brings the removed block back, then takes back both placements.
	if not build_tool.undo() or blocks.count() != 2:
		failures.append("undo didn't restore the removed block")
	if not build_tool.undo() or not build_tool.undo() or blocks.count() != 0 or build_tool.undo():
		failures.append("undo didn't take back the placed blocks (%d left)" % blocks.count())
	# Holding the button repeats; picking selects the block type you look at.
	build_tool.select(2)
	build_tool.update_target(eye, Vector3(0, -0.45, -1))
	var stone := build_tool.place_at_target()
	await _physics_frames(30)
	build_tool.select(0)
	if stone >= 0:
		build_tool.update_target(eye, blocks.get_transform_of(stone).origin - eye)
	build_tool.pick_at_target()
	if build_tool.selected != 2:
		failures.append("picking the aimed-at block chose type %d, not 2" % build_tool.selected)
	var held_before := blocks.count()
	Input.action_press(&"build_place")
	build_tool._hold(&"build_place")
	player.pitch = deg_to_rad(-35.0)
	await _physics_frames(90)
	Input.action_release(&"build_place")
	if blocks.count() <= held_before:
		failures.append("holding the place button didn't place blocks")

	# 4. A tower of timber, then a storm.
	for i in 4:
		blocks.place(0, Vector3(4, terrain.get_height(4.0, -4.0) + 0.6 + i, -4), Quaternion.IDENTITY)
	storm.skip_to(Storm.Phase.STORM)
	await _physics_frames(180)
	if storm.wind_velocity.length() < 1.0:
		failures.append("storm produced no wind")
	storm.strike()

	# 5. Save (creates a slot for this throwaway world), wipe, reload: same world comes back.
	var count_before := blocks.count()
	var storm_phase := storm.phase
	if not save_game():
		failures.append("save failed")
	var data := SaveSystem.load_world(slot)
	var reloaded_map := MapFile.load_from(SaveSystem.slot_dir(slot))
	if data.is_empty() or reloaded_map == null:
		failures.append("saved world didn't load back")
	else:
		if reloaded_map.pack() != world_map.pack():
			failures.append("reloaded map differs from the saved one")
		if WorldConfig.sanitize(data.config) != WorldConfig.sanitize(config):
			failures.append("reloaded config differs")
		blocks.clear()
		restore(data.state)
		if blocks.count() != count_before:
			failures.append("reload restored %d blocks, expected %d" % [blocks.count(), count_before])
		if storm.phase != storm_phase:
			failures.append("reload changed the storm phase")
	if SaveSystem.list_slots().size() != 1:
		failures.append("expected exactly one test save, found %d" % SaveSystem.list_slots().size())
	for entry in SaveSystem.list_slots():
		SaveSystem.delete_slot(entry.slot)
	DirAccess.remove_absolute(SaveSystem.root)

	# 6. Boundary: blocks can't leave the playable area.
	var half := terrain.get_extent() * 0.5
	var stray := blocks.place(0, Vector3(half - 3.0, terrain.get_height(half - 3.0, 0.0) + 1.0, 0.0), Quaternion.IDENTITY)
	physics_world.apply_impulse(stray, Vector3(4000.0, 0.0, 0.0))
	await _physics_frames(90)
	if blocks.has_block(stray) and blocks.get_transform_of(stray).origin.x > half:
		failures.append("a block got through the boundary")

	# 7. Pause → Settings overlay → back to the pause menu → resume.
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

	print("WORLD SMOKE TEST %s (seed %d, start %s km, ground %.0f m, blocks %d, bodies %d)" % [
		"PASS" if failures.is_empty() else "FAIL\n  - " + "\n  - ".join(failures),
		int(config.seed), spawn_km().round(), terrain.get_height(0.0, 0.0), blocks.count(), physics_world.get_body_count()])
	get_tree().quit(0 if failures.is_empty() else 1)
