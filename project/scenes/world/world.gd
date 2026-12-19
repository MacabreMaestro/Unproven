extends Node3D
## The playable world, built from a save slot's world map: the player, building, the weather,
## day and night, photo mode, HUD, pause menu and saving. Opened through Game.play_slot(); run
## directly (F6, --goto=play) it makes a throwaway default world that is only kept if you save it.
##
## The world lies around a planet the size of the Earth. The ground is one endless surface that
## follows from the map (C++ UnpWorldSurface): keep going and you come round again. WorldView shows
## what is around the camera, the physics world makes what is near moving things solid. Positions
## in the scene are around a movable origin, where +y is up; elsewhere use UnpPhysicsWorld's
## get_upright(), get_altitude() and so on. Anything saved is in world metres: x, altitude, z.
##
## Automated check:
##   godot --headless --path project res://scenes/world/world.tscn -- --smoke-test --default-settings
## walks the player, builds, runs a storm, saves + reloads, pauses; prints "WORLD SMOKE TEST PASS".
## Dev flags: `--storm-now` starts the world mid-storm; `--pause-now` opens the pause menu.

const STORMY := {"storms": 1.0, "intensity": 1.0, "clouds": 1.0, "wind": 0.8}   # weather settings
const MORNING := 0.36   # time of day a new world starts at (0 = midnight, 0.5 = noon)

@onready var physics_world: UnpPhysicsWorld = $UnpPhysicsWorld
@onready var lighting: LightingRig = $LightingRig
@onready var view: WorldView = $View
@onready var icebergs: IcebergField = $Icebergs
@onready var volcanoes: Volcanoes = $Volcanoes
@onready var forests: Forests = $Forests
@onready var player: Player = $Player
@onready var blocks: BlockStore = $Blocks
@onready var build_tool: BuildTool = $BuildTool
@onready var weather: Weather = $Weather
@onready var weather_effects: WeatherEffects = $WeatherEffects
@onready var game_settings: GameSettings = $GameSettings
@onready var hud: Hud = $HUD/Hud
@onready var pause_menu: PauseMenu = $PauseMenu
@onready var photo_mode: PhotoMode = $PhotoMode
@onready var collider_view: ColliderView = $ColliderView
@onready var shared: SharedWorld = $Shared
@onready var inland_waters: InlandWaters = $InlandWaters
@onready var waterfalls: Waterfalls = $Waterfalls
@onready var sea_caves: SeaCaves = $SeaCaves

var config := {}          # WorldConfig dictionary
var world_map: UnpWorldMap
var surface: UnpWorldSurface
var slot := ""            # save slot; "" = not saved yet
var play_time := 0.0
var time_of_day := MORNING
var day := 1

var _autosave := AutosavePolicy.new()
var _foreign := false     # it came from a host: if it is saved here, it gets a name of its own
var _clock_error := 0.0   # days the host's clock is ahead of ours
var _built := false
var _most_missing := {}   # see report_loading()
var _failed := false      # it couldn't be opened: on the way back to the menu
var _closing := false     # the window was closed once; closing it again quits


func _ready() -> void:
	Game.set_state(Game.State.IN_GAME)
	var made: WorldLoading = Game.take_prepared()
	if made == null:   # started directly
		made = WorldLoading.new(Game.take_session())
		made.work()
	shared.world = self
	pause_menu.set_shared(shared)
	if not made.error.is_empty():
		_back_to_menu(made.error)
		return
	slot = made.slot
	config = made.config
	world_map = made.map
	surface = made.surface
	if made.shared:
		_foreign = true
		shared.is_ready = false
		Net.lost_before_start.connect(_back_to_menu)
	var state := made.state

	process_mode = Node.PROCESS_MODE_DISABLED   # nothing runs on half a world
	await _build_world(made.pictures)
	if not is_inside_tree():
		return
	process_mode = Node.PROCESS_MODE_INHERIT
	if made.format < SaveSystem.FORMAT_VERSION and not state.is_empty():
		upgrade_state(state, made.format)
	weather.setup(world_map)
	hud.bind(build_tool)
	game_settings.player = player
	game_settings.build_tool = build_tool
	game_settings.world_facts = _facts
	game_settings.get_time = func() -> float: return time_of_day
	game_settings.set_time = set_time_of_day
	view.origin_shifted.connect(_on_origin_shifted)

	if state.is_empty():
		_spawn_new()
		if not bool(WorldConfig.preset_flag(config, "storms")):
			weather.start_calm()
	else:
		restore(state)
	_set_clock()
	_built = true

	pause_menu.save_requested.connect(func() -> void: save_game())
	pause_menu.leave_requested.connect(leave)
	weather.storm_passed.connect(func(_count: int) -> void: autosave("After a storm"))
	blocks.blocks_changed.connect(func(_count: int) -> void: _autosave.block_changed())
	Net.became_host.connect(_on_became_host)
	if not shared.is_ready:
		Net.enter()   # now the state of the world comes
	get_tree().auto_accept_quit = false   # closing the window asks first (_notification)

	if "--storm-now" in OS.get_cmdline_user_args():   # dev: skip straight to a storm
		weather.choose(false, STORMY, true)
	if "--pause-now" in OS.get_cmdline_user_args():   # dev: open the pause menu (screenshots)
		get_tree().create_timer(1.0).timeout.connect(Game.toggle_pause)
	if "--smoke-test" in OS.get_cmdline_user_args():
		_run_smoke_test.call_deferred()


func _back_to_menu(why: String) -> void:
	_failed = true
	while Game.is_transitioning():
		await get_tree().process_frame
	Game.goto_main_menu(why)


## This machine took over from the host: from now on the world is saved here.
func _on_became_host() -> void:
	if slot.is_empty():
		save_game("You are now the host. The world is saved on your computer from now on.")


func spawn_km() -> Vector2:
	return Vector2(float(config.spawn_km[0]), float(config.spawn_km[1]))


## False while the surroundings are still being built; Game keeps the screen covered until then.
func is_loaded() -> bool:
	return _failed or (_built and shared.is_ready and view.is_loaded() and forests.is_loaded() and inland_waters.is_loaded())


## Tells the loading screen how far the surroundings are.
func report_loading(screen: LoadingScreen) -> void:
	if not _built:
		return
	var parts := {&"terrain": view, &"woods": forests, &"water": inland_waters}
	if shared.is_ready:
		screen.end(&"joining")
	else:
		screen.begin(&"joining")
	for id: StringName in parts:
		screen.begin(id)
		var missing: int = parts[id].get_missing()
		_most_missing[id] = maxi(_most_missing.get(id, 1), missing)
		if parts[id].is_loaded():
			screen.end(id)
		else:
			screen.set_part(id, 1.0 - float(missing) / _most_missing[id])


## Step by step, so the loading screen keeps moving.
func _build_world(pictures: Dictionary) -> void:
	var drawn := not pictures.is_empty()
	physics_world.set_ground(surface, true)
	_place_origin(spawn_km() * 1000.0)
	if drawn:
		await get_tree().process_frame
	view.setup(surface, world_map, pictures)
	if drawn:
		await get_tree().process_frame
	icebergs.setup(surface, world_map)
	volcanoes.setup(surface)
	if drawn:
		Game.loading_step(&"plants")
		await get_tree().process_frame
	await forests.setup(surface, world_map)   # at once, if nothing is drawn
	Game.loading_step(&"")
	inland_waters.setup(surface, world_map)
	waterfalls.setup(surface)
	sea_caves.setup(surface)


## Puts the scene's origin near a place (in world metres) about to be shown.
func _place_origin(near: Vector2) -> void:
	physics_world.set_origin(roundi(near.x / WorldView.ORIGIN_STEP) * WorldView.ORIGIN_STEP,
		roundi(near.y / WorldView.ORIGIN_STEP) * WorldView.ORIGIN_STEP)


func _on_origin_shifted(move: Transform3D) -> void:
	player.shift(move)
	build_tool.shift(move)
	weather_effects.shift(move)
	photo_mode.shift(move)   # after the player, which it may follow


## Scene position of the start point, on the ground: beside a river or lake, if it lies in one (the
## map it was chosen on doesn't show them).
func start_position() -> Vector3:
	var start := spawn_km() * 1000.0
	for i in 300:
		var at := start + Vector2.from_angle(i * 2.4) * 25.0 * sqrt(i)   # ever further out, up to 430 m
		var here := surface.get_wetness(at.x, at.y)
		if here.x < 0.05 and here.y < -1.0e4 and here.w <= 0.0:
			if surface.get_height(at.x, at.y) > 0.5 or i == 0:
				start = at
				break
	return physics_world.put_on_ground(physics_world.from_world(start.x, 0.0, start.y), 0.05)


func _spawn_new() -> void:
	player.spawn(start_position(), 0.0, deg_to_rad(-8.0))


func _process(delta: float) -> void:
	if surface == null or not Game.state in [Game.State.IN_GAME, Game.State.PAUSED]:   # paused, a shared world goes on
		return
	play_time += delta
	if not photo_mode.frozen:
		var step := delta / (float(config.cycle_minutes) * 60.0)
		var put_right := clampf(_clock_error, -0.5 * step, 0.5 * step)   # unseen, over a few seconds
		_clock_error -= put_right
		time_of_day += step + put_right
		if time_of_day >= 1.0:
			time_of_day -= 1.0
			day += 1
	_set_clock()
	var reason := _autosave.advance(delta)
	if not reason.is_empty():
		autosave(reason)


## Moves the clock on to the next time it is `time` (0..1, 0 = midnight): later today or tomorrow.
func set_time_of_day(time: float) -> void:
	time = fposmod(time, 1.0)
	if absf(time - time_of_day) < 0.0005:
		return
	if time < time_of_day:
		day += 1
	time_of_day = time
	_set_clock()
	shared.tell_clock()


## Keeps to the host's clock.
func follow_clock(host_day: int, host_time: float, at_once: bool) -> void:
	_clock_error = (host_day - day) + (host_time - time_of_day)
	if at_once or absf(_clock_error) * float(config.cycle_minutes) * 60.0 > 2.0:
		_clock_error = 0.0
		day = host_day
		time_of_day = host_time
		_set_clock()


## Tells the weather, the sea and the sun what time it is. The sun goes by where the camera is.
func _set_clock() -> void:
	weather.clock = (day + time_of_day) * float(config.cycle_minutes) * 60.0
	var time := photo_mode.time_override if photo_mode.time_override >= 0.0 else time_of_day
	var camera := get_viewport().get_camera_3d()
	var at := camera.global_position if camera else player.global_position
	var place := physics_world.to_world(at)
	var km := Vector2(place[0], place[2]) / 1000.0
	var year := SunPath.year_fraction(day, time_of_day, WorldConfig.days_per_year(config))
	icebergs.year = year
	forests.year = year
	inland_waters.year = year
	var phase := SunPath.moon_phase(day, time_of_day, int(config.days_per_month))
	var up := world_map.direction_at(km)
	var right := world_map.right_at(km)
	var upright := physics_world.get_upright(at)
	lighting.set_sun(time, upright * SunPath.direction(up, right, time, year),
		upright * SunPath.moon_direction(up, right, time, year, phase), SunPath.moon_lit(phase))
	lighting.set_star_turn(upright * SunPath.sky_turn(up, right, time, year))


## What the general tab of the game settings says.
func _facts() -> Array:
	var place := physics_world.to_world(player.feet_position())
	var up := world_map.direction_at(Vector2(place[0], place[2]) / 1000.0)
	var latitude := rad_to_deg(asin(clampf(up.y, -1.0, 1.0)))
	var per_month := int(config.days_per_month)
	var year := SunPath.year_fraction(day, time_of_day, WorldConfig.days_per_year(config))
	return [
		["World", str(config.name)],
		["Game mode", str(WorldConfig.PRESETS[config.preset].label)],
		["Date", "Day %d, month %d, year %d" % [(day - 1) % per_month + 1, (day - 1) / per_month % WorldConfig.MONTHS_PER_YEAR + 1,
			(day - 1) / WorldConfig.days_per_year(config) + 1]],
		["Time", "%02d:%02d" % [int(time_of_day * 24.0), int(fmod(time_of_day * 1440.0, 60.0))]],
		["Season here", SunPath.season(up, year)],
		["Moon", SunPath.phase_name(SunPath.moon_phase(day, time_of_day, per_month))],
		["Latitude", "%d° %s" % [roundi(absf(latitude)), "north" if latitude >= 0.0 else "south"]],
		["Altitude", "%d m" % roundi(place[1])],
		["Time played", "%d h %02d min" % [int(play_time) / 3600, int(play_time) / 60 % 60]],
		["Blocks placed", str(blocks.count())],
		["Storms weathered", str(weather.storms_weathered)],
	]


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if Game.state == Game.State.IN_GAME and not Game.is_transitioning() \
				and bool(Settings.get_value("gameplay", "pause_on_focus_loss")):
			Game.toggle_pause()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		_on_window_close()


func _exit_tree() -> void:
	get_tree().auto_accept_quit = true


## The first time, asks whether to save (after an autosave, just in case). The second time, quits.
func _on_window_close() -> void:
	if _closing or Game.is_transitioning() or not Game.state in [Game.State.IN_GAME, Game.State.PAUSED]:
		Game.quit_game()
		return
	_closing = true
	autosave("Window closed")
	if Game.state == Game.State.IN_GAME:
		Game.toggle_pause()
	pause_menu.close_settings()
	pause_menu.ask_to_leave(PauseMenu.Destination.DESKTOP).closed.connect(func() -> void: _closing = false)


## Leaves the world. If it should be saved but can't be, stays: the HUD says why, nothing is lost.
func leave(destination: PauseMenu.Destination, save: bool) -> void:
	if save and not save_game():
		Game.toggle_pause()
		return
	if Net.is_online():
		hud.show_toast("Leaving…")
		await Net.leave()
	match destination:
		PauseMenu.Destination.LOAD_PAGE: Game.open_load_game()
		PauseMenu.Destination.MAIN_MENU: Game.goto_main_menu()
		PauseMenu.Destination.DESKTOP: Game.quit_game()


func _unhandled_input(event: InputEvent) -> void:
	if Game.state != Game.State.IN_GAME:
		return
	if InputActions.triggered(event, &"quick_save"):
		save_game("Quick save complete")
		get_viewport().set_input_as_handled()
	elif InputActions.triggered(event, &"toggle_collider_view"):
		collider_view.toggle()
		get_viewport().set_input_as_handled()
	elif InputActions.triggered(event, &"toggle_controls_hint") and not photo_mode.active:
		Settings.set_value("interface", "show_controls_hint",
			not bool(Settings.get_value("interface", "show_controls_hint")))
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ save / load

func collect_state() -> Dictionary:
	return {
		"play_time": play_time,
		"day": day,
		"time_of_day": time_of_day,
		"player": {
			"position": Array(physics_world.to_world(player.feet_position())),
			"yaw": player.yaw,
			"pitch": player.pitch,
		},
		"selected_block": build_tool.selected,
		"weather": weather.serialize(),
		"blocks": blocks.serialize(),
		"players": shared.all_places(),
	}


## Saves into this world's slot (a throwaway world gets its own slot on its first save).
func save_game(message := "Game saved") -> bool:
	_autosave.saved()
	if not Net.is_authority():
		hud.show_toast("The host saves this world.")
		return false
	var err := OK
	if slot.is_empty():
		if _foreign:
			config.name = SaveSystem.free_name(str(config.name))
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


## Keeps the world as it is now next to its save, without touching the save itself. A world that
## was never saved (started from the editor) has nowhere to keep it.
func autosave(reason: String) -> void:
	_autosave.saved()
	if slot.is_empty() or not Net.is_authority():
		return
	var err := SaveSystem.write_autosave(slot, config, collect_state(), reason, int(Settings.get_value("gameplay", "autosave_keep")))
	if err != OK:
		push_error("Autosaving world '%s' failed: %s" % [slot, error_string(err)])
	hud.show_toast("Autosaved" if err == OK else "Autosave failed (%s)" % error_string(err), 1.2)


func restore(state: Dictionary) -> void:
	play_time = float(state.get("play_time", 0.0))
	var p: Dictionary = state.get("player", {})
	day = int(state.get("day", 1))
	time_of_day = clampf(float(state.get("time_of_day", MORNING)), 0.0, 1.0)
	var position: Variant = p.get("position")
	var feet := start_position()
	if position is Array and position.size() == 3:
		_place_origin(Vector2(position[0], position[2]))
		feet = physics_world.from_world(position[0], position[1] + 0.05, position[2])
	player.spawn(feet, float(p.get("yaw", 0.0)), float(p.get("pitch", 0.0)))
	build_tool.select(int(state.get("selected_block", 0)))
	weather.clock = (day + time_of_day) * float(config.cycle_minutes) * 60.0
	if state.has("weather"):
		weather.deserialize(state.weather)
	elif not bool(WorldConfig.preset_flag(config, "storms")):
		weather.start_calm()
	blocks.deserialize(state.get("blocks", []))
	if state.get("players") is Dictionary:
		shared.places = state.players
	build_tool.clear_history()


## Saves from before 0.1.20 (format 5) were made on ground with other cliffs, those from before 0.1.19
## (format 4) on ground that was shaped a little differently everywhere; those from before 0.1.17 (format 3) also count from the start point. Moves everything to its
## place in the world, lifted together so that builds stay in one piece and nothing is buried.
func upgrade_state(state: Dictionary, format: int) -> void:
	var start := spawn_km() * 1000.0
	var from := start if format < 4 else Vector2.ZERO
	var ground := func(position: Array) -> float: return surface.get_height(position[0], position[2])
	var move := func(position: Variant) -> Array:
		if not (position is Array and position.size() == 3):
			return [start.x, surface.get_height(start.x, start.y), start.y]
		return [float(position[0]) + from.x, float(position[1]), float(position[2]) + from.y]
	var blocks_state: Array = state.get("blocks", []).filter(func(b: Variant) -> bool: return b is Dictionary)
	var lift := -INF
	for block: Dictionary in blocks_state:
		block["position"] = move.call(block.get("position"))
		lift = maxf(lift, ground.call(block.position) + BlockCatalog.SIZE * 0.5 - float(block.position[1]))
	if format == 5 and absf(lift) < 0.3:   # away from cliffs nothing has changed
		lift = 0.0
	for block: Dictionary in blocks_state:
		block.position[1] += lift
	if format < 6:   # there was one storm for the whole world
		state["weather"] = {"weathered": int((state.get("storm", {}) as Dictionary).get("survived", 0))}
		state.erase("storm")
		if not bool(WorldConfig.preset_flag(config, "storms")):
			state.erase("weather")
	state["blocks"] = blocks_state
	var player_state: Dictionary = state.get_or_add("player", {})
	var feet: Array = move.call(player_state.get("position"))
	feet[1] = maxf(ground.call(feet), float(feet[1]) + maxf(lift, 0.0))
	player_state["position"] = feet


# ------------------------------------------------------------------ automated smoke test

func _check_teleports(failures: PackedStringArray) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var start := physics_world.to_world(player.feet_position())
	var problems := 0
	var repairs := physics_world.get_character_ground_repairs(player.character_handle())
	for k in 24:
		var reach := 300.0 if k % 3 == 0 else (6000.0 if k % 3 == 1 else 90000.0)
		var angle := rng.randf() * TAU
		var x := float(start[0]) + cos(angle) * reach * rng.randf_range(0.5, 1.0)
		var z := float(start[2]) + sin(angle) * reach * rng.randf_range(0.5, 1.0)
		var ground := surface.get_height(x, z)
		if ground < -1.0 or (k % 2 == 0 and ground > 6.0):
			continue   # under the sea: swimming is checked elsewhere. Half of them by the coast.
		if k % 4 == 1:   # the way photo mode does it: fly the camera there, bring the character
			photo_mode.enter()
			await get_tree().process_frame
			var here := physics_world.to_world(photo_mode.camera.global_position)
			var steps := 12
			for s in steps:
				var cam := physics_world.to_world(photo_mode.camera.global_position)
				var target := Vector3(x - float(cam[0]), 0.0, z - float(cam[2])) / float(steps - s)
				photo_mode.fly(target + Vector3.UP * ((ground + 1.7 - float(cam[1])) / float(steps - s)))
				await get_tree().process_frame
			photo_mode.bring_character()
			photo_mode.leave()
		else:
			player.spawn(physics_world.put_on_ground(physics_world.from_world(x, 0.0, z), 0.05))
		await _physics_frames(40)
		var off := physics_world.get_height_above_ground(player.feet_position())
		Input.action_press(&"jump")
		await _physics_frames(2)
		Input.action_release(&"jump")
		await _physics_frames(90)
		var after := physics_world.get_height_above_ground(player.feet_position())
		# On a slope the edge of the feet rests on it, not their middle.
		var slope := Vector2(surface.get_height(x + 0.5, z) - surface.get_height(x - 0.5, z), surface.get_height(x, z + 0.5) - surface.get_height(x, z - 0.5)).length()
		var allowed := 0.3 + slope * Player.RADIUS
		if absf(off) > allowed or absf(after) > allowed:
			problems += 1
			if problems <= 3:
				failures.append("teleport to (%.0f, %.0f), ground %.1f m: feet %.2f m off the ground, %.2f m after a jump" % [x, z, ground, off, after])
	# The ground the character stands on never had to be put right (CharacterController::check_ground).
	if physics_world.get_character_ground_repairs(player.character_handle()) != repairs:
		failures.append("the character's ground had to be repaired %d times while teleporting"
			% (physics_world.get_character_ground_repairs(player.character_handle()) - repairs))
	player.spawn(physics_world.put_on_ground(physics_world.from_world(float(start[0]), 0.0, float(start[2])), 0.05))
	await _physics_frames(30)


## Lakes carry a swimmer at their own level, rivers carry one along.
func _check_waters(failures: PackedStringArray) -> void:
	for lake: Dictionary in surface.get_lakes():
		if lake.kind != "clear" or float(lake.depth) < 5.0:
			continue
		player.spawn(physics_world.from_world(lake.x, float(lake.level) - 1.0, lake.z))
		await _physics_frames(60)
		var level := physics_world.get_water_level(player.feet_position())
		if not player.is_swimming() or absf(level - float(lake.level)) > 0.1:
			failures.append("in a lake at %.1f m: swimming %s, water at %.1f m" % [lake.level, player.is_swimming(), level])
		break
	var rivers := surface.get_rivers()
	var widest := -1
	for i in range(0, rivers.size(), 6):   # x, z, level, half the width, slope, arctic
		if rivers[i + 2] > 3.0 and rivers[i + 5] < 0.5 and (widest < 0 or rivers[i + 3] > rivers[widest + 3]):
			widest = i
	if widest >= 0:
		var course := surface.get_river_course(widest / 6)   # it may start and end in a lake
		var middle := course.size() / 8 * 4
		player.spawn(physics_world.from_world(course[middle], course[middle + 2] - 0.8, course[middle + 1]))
		await _physics_frames(20)
		var before := physics_world.to_world(player.feet_position())
		await _physics_frames(180)
		var after := physics_world.to_world(player.feet_position())
		if Vector2(after[0] - before[0], after[2] - before[2]).length() < 0.15:
			failures.append("a river %.0f m wide didn't carry the character along" % (rivers[widest + 3] * 2.0))


## Trees stop the character, only those near it are solid, and one never appears where something stands.
func _check_trees(failures: PackedStringArray) -> void:
	var start := physics_world.to_world(player.feet_position())
	var tree := PackedFloat64Array()
	for ring in range(1, 400):
		for side in 8:
			var at := Vector2.from_angle(TAU * side / 8.0) * ring * 150.0
			for i in range(0, surface.get_trees(start[0] + at.x, start[2] + at.y, 20.0).size(), 5):
				var one := surface.get_trees(start[0] + at.x, start[2] + at.y, 20.0).slice(i, i + 5)
				if surface.get_trees(one[0], one[2] + 2.0, 3.0).size() == 5:   # room to walk up to it
					tree = one
					break
			if not tree.is_empty():
				break
		if not tree.is_empty():
			break
	if tree.is_empty():
		failures.append("no tree within 60 km of the start")
		return
	# From 4 m south of it, straight north.
	player.spawn(physics_world.put_on_ground(physics_world.from_world(tree[0], 0.0, tree[2] + 4.0), 0.05))
	await _physics_frames(30)
	Input.action_press(&"move_forward")
	await _physics_frames(150)
	Input.action_release(&"move_forward")
	var here := physics_world.to_world(player.feet_position())
	var gap := here[2] - tree[2]
	if gap < tree[3] + Player.RADIUS - 0.05 or gap > tree[3] + Player.RADIUS + 0.4 or absf(here[0] - tree[0]) > 0.3:
		failures.append("walking into a tree (radius %.2f m) ended %.2f m from it, %.2f m aside" % [tree[3], gap, here[0] - tree[0]])
	if forests.solid_count() == 0 or forests.solid_count() > 80:
		failures.append("%d trees are solid around one character" % forests.solid_count())
	# Put down where the tree stands: it makes room.
	player.spawn(physics_world.put_on_ground(physics_world.from_world(tree[0], 0.0, tree[2] + 60.0), 0.05))
	await _physics_frames(30)
	player.spawn(physics_world.put_on_ground(physics_world.from_world(tree[0], 0.0, tree[2]), 0.05))
	await _physics_frames(60)
	here = physics_world.to_world(player.feet_position())
	if Vector2(here[0] - tree[0], here[2] - tree[2]).length() > 0.5 or absf(physics_world.get_height_above_ground(player.feet_position())) > 0.3:
		failures.append("a tree threw out the character put down in its place")
	player.spawn(start_position())
	await _physics_frames(30)


func _physics_frames(count: int) -> void:
	for i in count:
		await get_tree().physics_frame
	for i in 2:   # several ticks can fall into one frame: let everything that is drawn catch up
		await get_tree().process_frame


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
	if absf(physics_world.get_height_above_ground(feet)) > 0.15:
		failures.append("player feet %.2f m off the terrain" % physics_world.get_height_above_ground(feet))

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
	if not build_tool.redo() or not build_tool.redo() or blocks.count() != 2 or not build_tool.undo() or not build_tool.undo():
		failures.append("redo didn't put the blocks back (%d blocks)" % blocks.count())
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
		var at := physics_world.put_on_ground(feet + Vector3(4, 0, -4), 0.6 + i)
		blocks.place(0, at, Quaternion.IDENTITY)
	weather.choose(false, STORMY, true)
	await _physics_frames(180)
	if player.wind.length() < 1.0 or weather.here.rain < 0.3:
		failures.append("the storm brought no wind or rain (%s)" % weather.here.values())
	if Vector2(player.velocity().x, player.velocity().z).length() > 0.05:
		failures.append("the wind pushes a standing character")
	weather.strike()
	game_settings.open()
	await _physics_frames(2)
	if player.active or not game_settings.is_open() or weather.automatic:
		failures.append("the game settings panel didn't open")
	game_settings.close()
	if not player.active:
		failures.append("closing the game settings didn't give the controls back")

	# 5. Save (creates a slot for this throwaway world), wipe, reload: same world comes back.
	var count_before := blocks.count()
	var storm_before := weather.serialize()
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
		if weather.automatic or weather.choices != storm_before.choices:
			failures.append("reload changed the weather settings")
	# Autosaves sit beside the save, and only the newest are kept.
	for i in 4:
		play_time = 100.0 + i
		SaveSystem.write_autosave(slot, config, collect_state(), "Test", 3)
	var autosaves := SaveSystem.list_autosaves(slot)
	if autosaves.size() != 3 or float(SaveSystem.load_world(slot, autosaves[0].id).state.play_time) != 103.0:
		failures.append("autosaves: kept %d of 3, or the newest isn't first" % autosaves.size())
	if float(SaveSystem.load_world(slot).state.play_time) >= 100.0:
		failures.append("an autosave replaced the real save")
	if SaveSystem.list_slots().size() != 1:
		failures.append("expected exactly one test save, found %d" % SaveSystem.list_slots().size())
	for entry in SaveSystem.list_slots():
		SaveSystem.delete_slot(entry.slot)
	DirAccess.remove_absolute(SaveSystem.root)

	# 6. Old saves: positions from the start point become world positions, above the ground.
	var old := {"player": {"position": [1.0, 5.0, 2.0]}, "blocks": [{"type": "timber", "position": [3.0, -50.0, 0.0]}, {"type": "stone", "position": [3.0, -49.0, 0.0]}]}
	upgrade_state(old, 3)
	var low: Array = old.blocks[0].position
	var high: Array = old.blocks[1].position
	if absf(low[0] - spawn_km().x * 1000.0 - 3.0) > 0.01 or absf(high[1] - low[1] - 1.0) > 0.01 \
			or absf(low[1] - surface.get_height(low[0], low[2]) - 0.5) > 0.01:
		failures.append("upgrading an old save misplaced its blocks (%s)" % [old.blocks])

	# Nothing stays under the ground. (No wind from here on: it would move the block.)
	weather.start_calm()
	blocks.clear()
	var stray := blocks.place(0, feet + Vector3(6, -8, 0), Quaternion.IDENTITY)
	await _physics_frames(150)
	var up := blocks.get_transform_of(stray).origin
	if physics_world.get_height_above_ground(up) < 0.2:
		failures.append("a buried block didn't come back up")

	# Far away the scene's origin follows; nothing moves in the world.
	var stray_world := physics_world.to_world(up)
	var away := physics_world.put_on_ground(physics_world.move_over_ground(feet, Vector3(9000, 0, -7000)), 0.1)
	if physics_world.get_altitude(away) < 0.1:   # in the sea
		away = physics_world.move_over_ground(away, Vector3.UP * (0.1 - physics_world.get_altitude(away)))
	var away_world := physics_world.to_world(away)
	player.spawn(away)
	await _physics_frames(3)
	var here := physics_world.to_world(player.feet_position())
	var stray_now := physics_world.to_world(blocks.get_transform_of(stray).origin)
	if player.feet_position().length() > WorldView.SHIFT_BEYOND * 1.5 or Vector2(here[0] - away_world[0], here[2] - away_world[2]).length() > 0.5:
		failures.append("moving far away: player at %s, expected %s" % [here, away_world])
	if Vector3(stray_now[0] - stray_world[0], stray_now[1] - stray_world[1], stray_now[2] - stray_world[2]).length() > 0.05:
		failures.append("moving the origin moved a block")
	# Once around the world: the same ground, with the same block on it.
	var side := world_map.get_side_m()
	player.spawn(physics_world.from_world(stray_world[0] + side, stray_world[1] + 2.0, stray_world[2] + side))
	await _physics_frames(5)
	var met := physics_world.to_world(blocks.get_transform_of(stray).origin)
	if Vector3(met[0] - stray_world[0] - side, met[1] - stray_world[1], met[2] - stray_world[2] - side).length() > 0.1:
		failures.append("once around the world the block is at %s, not %s" % [met, stray_world])
	player.spawn(start_position())
	await _physics_frames(3)

	# Photo mode: flies off without the character, changes only the look, puts it all back, and
	# remembers the panel.
	var clock := time_of_day
	photo_mode.enter()
	if not photo_mode.frozen or physics_world.simulating:
		failures.append("photo mode didn't pause the world")
	photo_mode.set_frozen(false)
	photo_mode.set_options({"follow_time": false, "time": 0.0, "weather": "Storm", "panel": false, "follow": false})
	photo_mode.fly(Vector3(500, 200, -300))
	await _physics_frames(3)
	if get_viewport().get_camera_3d() != photo_mode.camera or hud.visible \
			or photo_mode.camera.global_position.distance_to(player.feet_position()) < 400.0 or lighting.time_of_day > 0.01:
		failures.append("photo mode: the camera didn't fly, the HUD stayed, or the time didn't change")
	photo_mode.leave()
	await _physics_frames(3)
	if get_viewport().get_camera_3d() != player.camera or not hud.visible or not player.active \
			or absf(lighting.time_of_day - clock) > 0.05 or weather.look_override:
		failures.append("leaving photo mode didn't restore everything")
	photo_mode.enter()
	await _physics_frames(2)
	var kept := photo_mode.get_options()
	if lighting.time_of_day > 0.01 or weather.look.rain < 0.99 or kept.panel or kept.follow or kept.weather != "Storm":
		failures.append("photo mode forgot its panel (%s)" % kept)
	photo_mode.set_options({})
	photo_mode.fly(Vector3(30, 20, 0))
	photo_mode.bring_character()
	await _physics_frames(3)
	if player.feet_position().distance_to(photo_mode.camera.global_position) > 6.0:
		failures.append("photo mode didn't bring the character to the camera")
	photo_mode.leave()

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
	var dialog := pause_menu.ask_to_leave(PauseMenu.Destination.MAIN_MENU)
	await get_tree().process_frame
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	Input.parse_input_event(escape)
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(dialog) or Game.state != Game.State.PAUSED:
		failures.append("Esc in the save question didn't just go back to the pause menu")
	Game.toggle_pause()
	await get_tree().process_frame
	if get_tree().paused or pause_menu.is_open() or Game.state != Game.State.IN_GAME:
		failures.append("resume didn't unpause")

	await _check_trees(failures)
	await _check_waters(failures)

	# 8. Teleports near and far (across origin shifts), to coasts and hollows too: the character
	# lands on the ground and stays there after a jump, never on something unseen above it.
	await _check_teleports(failures)

	print("WORLD SMOKE TEST %s (seed %d, start %s km, ground %.0f m, blocks %d, bodies %d)" % [
		"PASS" if failures.is_empty() else "FAIL\n  - " + "\n  - ".join(failures),
		int(config.seed), spawn_km().round(), surface.get_height(spawn_km().x * 1000.0, spawn_km().y * 1000.0), blocks.count(), physics_world.get_body_count()])
	get_tree().quit(0 if failures.is_empty() else 1)
