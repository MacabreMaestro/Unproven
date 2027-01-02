extends Node3D
## The playable world, built from a save slot's world map: the player, vehicle editors, the
## weather, day and night, photo mode, HUD, pause menu and saving. Opened through Game.play_slot(); run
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
## walks the player, uses the vehicle editor, runs a storm, saves + reloads, pauses; prints "WORLD SMOKE TEST PASS".
## Dev flags: `--storm-now` starts the world mid-storm; `--pause-now` opens the pause menu.

const STORMY := {"cloud": 1.0, "rain": 1.0, "wind": 0.8}   # Weather.choices
const MORNING := 0.36   # time of day a new world starts at (0 = midnight, 0.5 = noon)

@onready var physics_world: UnpPhysicsWorld = $UnpPhysicsWorld
@onready var lighting: LightingRig = $LightingRig
@onready var view: WorldView = $View
@onready var icebergs: IcebergField = $Icebergs
@onready var volcanoes: Volcanoes = $Volcanoes
@onready var forests: Forests = $Forests
@onready var structures: Structures = $Structures
@onready var player: Player = $Player
@onready var reach: Reach = $Reach
@onready var climb: Climb = $Climb
@onready var seating: Seating = $Seating
@onready var editor_stations: EditorStations = $EditorStations
@onready var vehicles: Vehicles = $Vehicles
@onready var vehicle_editor: VehicleEditor = $VehicleEditor
@onready var weather: Weather = $Weather
@onready var weather_effects: WeatherEffects = $WeatherEffects
@onready var game_settings: GameSettings = $GameSettings
@onready var map_screen: WorldMapScreen = $WorldMap
@onready var hud: Hud = $HUD/Hud
var waypoints := Waypoints.new()
@onready var pause_menu: PauseMenu = $PauseMenu
@onready var photo_mode: PhotoMode = $PhotoMode
@onready var collider_view: ColliderView = $ColliderView
@onready var shared: SharedWorld = $Shared
@onready var inland_waters: InlandWaters = $InlandWaters
@onready var sea_caves: SeaCaves = $SeaCaves
@onready var sounds: WorldSounds = $Sounds

var config := {}          # WorldConfig dictionary
var world_map: UnpWorldMap
var surface: UnpWorldSurface
var slot := ""            # save slot; "" = not saved yet
var nation := 0           # the player's here: its number in UnpWorldMap.get_politics(), 0 = none
var play_time := 0.0
var time_of_day := MORNING
var day := 1
var time_held := false     # the sun stands still (set in the game settings)
var clock := 0.0          # seconds the world has run: weather, waves and traces go by it, whatever the time of day

var _autosave := AutosavePolicy.new()
var _foreign := false     # it came from a host: if it is saved here, it gets a name of its own
var _clock_error := 0.0   # seconds the host's clock is ahead of ours
var _built := false
var _most_missing := {}   # see report_loading()
var _failed := false      # it couldn't be opened: on the way back to the menu
var _closing := false     # the window was closed once; closing it again quits


func _ready() -> void:
	if not Game.is_choosing():   # else Game does, once the player has chosen a nation
		Game.set_state(Game.State.IN_GAME)
	var marks := CanvasLayer.new()   # its own layer: also seen in photo mode, which hides the HUD
	marks.name = "Waypoints"
	marks.layer = (hud.get_parent() as CanvasLayer).layer - 1
	add_child(marks)
	marks.add_child(waypoints)
	waypoints.set_seen(func() -> bool: return hud.is_visible_in_tree() or photo_mode.interface_shown())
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
	map_screen.map = world_map
	surface = made.surface
	shared.share = made.share
	if made.shared:
		_foreign = true
		shared.is_ready = false
		shared.take_share(made.share)   # whether the player here is an admin
		slot = shared.find_copy() if not Net.beside_server else ""   # the server has it on this computer already
		if Net.role != Net.Role.GUEST:   # lost while this was loading
			_back_to_menu("The connection to the host was lost.")
			return
	Net.put_out.connect(_back_to_menu)
	var state := made.state

	process_mode = Node.PROCESS_MODE_DISABLED   # nothing runs on half a world
	await _build_world(made.pictures)
	if not is_inside_tree():
		return
	process_mode = Node.PROCESS_MODE_INHERIT
	weather.setup(world_map, bool(config.storms))
	weather.surface = surface
	game_settings.player = player
	map_screen.player = player
	map_screen.shared = shared
	waypoints.physics_world = physics_world
	waypoints.surface = surface
	map_screen.waypoints = waypoints
	map_screen.vehicles = vehicles
	game_settings.world_facts = _facts
	game_settings.get_time = func() -> float: return time_of_day
	game_settings.set_time = set_time_of_day
	game_settings.is_time_held = func() -> bool: return time_held
	game_settings.hold_time = hold_time
	view.origin_shifted.connect(_on_origin_shifted)

	if state.is_empty():
		clock = (day + time_of_day) * _day_seconds()
		_spawn_new()
	else:
		restore(state)
	_set_clock()
	_built = true
	# Shaders that would otherwise compile in the middle of play, while the loading screen is up.
	if DisplayServer.get_name() != "headless" and player.camera:
		ShaderWarmup.start(self, player.camera, weather_effects.all_particles())

	game_settings.multiplayer_requested.connect(func() -> void:
		Game.toggle_pause()
		pause_menu.open_multiplayer())
	Game.wanted_elsewhere.connect(_on_wanted_elsewhere)
	pause_menu.save_requested.connect(func() -> void: save_game())
	pause_menu.leave_requested.connect(leave)
	editor_stations.opened.connect(_open_editor)
	editor_stations.resized.connect(func(index: int) -> void:
		if vehicle_editor.station == index:
			vehicle_editor.set_area(editor_stations.size_of(index))
		shared.tell_editor_sizes())
	vehicle_editor.area_wanted.connect(func(cells: Vector3i) -> void:
		if Net.role != Net.Role.GUEST and vehicle_editor.station >= 0 and vehicle_editor.station < editor_stations.count():
			editor_stations.set_size(vehicle_editor.station, cells))
	vehicles.return_asked.connect(_return_vehicle)
	reach.cast = vehicles.raycast
	reach.also = climb.aim
	map_screen.return_asked.connect(_return_from_map)
	vehicle_editor.closed.connect(_hold_still.bind(false))
	if not shared.is_ready:
		Net.enter()   # now the state of the world comes
	if not made.host.is_empty():
		_host(made.host)
	get_tree().auto_accept_quit = false   # closing the window asks first (_notification)

	if "--storm-now" in OS.get_cmdline_user_args():   # dev: skip straight to a storm
		weather.choose(STORMY, true)
	if "--pause-now" in OS.get_cmdline_user_args():   # dev: open the pause menu (screenshots)
		get_tree().create_timer(1.0).timeout.connect(Game.toggle_pause)
	if "--smoke-test" in OS.get_cmdline_user_args():
		_run_smoke_test.call_deferred()


## Opens this world to others once it is on the screen.
func _host(options: Dictionary) -> void:
	while Game.is_transitioning():
		await get_tree().process_frame
	var problem: String = await Net.host(options)
	var done := "“%s” is open. Your friends can join now" if bool(options.get("friends", true)) else "“%s” is open. Invite friends from Esc → Multiplayer"
	hud.show_toast(done % shared.share.name if problem.is_empty() else "This world isn't shared. " + problem, 6.0)


## An invitation was accepted: asks before leaving this world for it.
func _on_wanted_elsewhere() -> void:
	if Game.state == Game.State.IN_GAME:
		Game.toggle_pause()
	pause_menu.close_page()
	pause_menu.ask_to_leave(PauseMenu.Destination.NEXT)


func _back_to_menu(why: String) -> void:
	_failed = true
	while Game.is_transitioning():
		await get_tree().process_frame
	if not Net.is_online():
		SaveSystem.drop_spare(slot)
	Game.goto_main_menu(why)


func spawn_km() -> Vector2:
	return Vector2(float(config.spawn_km[0]), float(config.spawn_km[1]))


## False while the surroundings are still being built; Game keeps the screen covered until then.
func is_loaded() -> bool:
	return _failed or (_built and shared.is_ready and vehicles.is_loaded() and view.is_loaded() and forests.is_loaded() and structures.is_loaded() and inland_waters.is_loaded())


## Whether it couldn't be opened, or was closed before it was shown.
func has_failed() -> bool:
	return _failed


## The nation the player here has chosen (NationPage).
func join_nation(id: int) -> void:
	nation = id
	shared.tell_nation()
	if not slot.is_empty() and Net.is_authority():
		save_copy()


## Tells the loading screen how far the surroundings are.
func report_loading(screen: LoadingScreen) -> void:
	if not _built:
		return
	var parts := {&"terrain": view, &"woods": forests, &"towns": structures, &"water": inland_waters}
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
	CharacterRig.scatter = view.get_terrain()   # feet step on the stones lying about
	CharacterRig.vehicles = vehicles            # and on vehicles
	weather_effects.set_ground_cover(forests, view.get_terrain())
	if drawn:
		await get_tree().process_frame
	icebergs.setup(surface, world_map)
	volcanoes.setup(surface)
	if drawn:
		Game.loading_step(&"plants")
		await get_tree().process_frame
	await forests.setup(surface, world_map)   # at once, if nothing is drawn
	await structures.setup(surface)
	Game.loading_step(&"")
	inland_waters.setup(surface, world_map)
	sea_caves.setup(surface)


## Puts the scene's origin near a place (in world metres) about to be shown.
func _place_origin(near: Vector2) -> void:
	physics_world.set_origin(roundi(near.x / WorldView.ORIGIN_STEP) * WorldView.ORIGIN_STEP,
		roundi(near.y / WorldView.ORIGIN_STEP) * WorldView.ORIGIN_STEP)


func _on_origin_shifted(move: Transform3D) -> void:
	icebergs.shift(move)
	structures.shift(move)
	vehicles.shift(move)
	player.shift(move)
	climb.shift(move)
	weather_effects.shift(move)
	($WaterMotion as WaterMotion).shift(move)
	photo_mode.shift(move)   # after the player, which it may follow
	sounds.shift(move)


## Scene position of the start point, on the ground: beside a river or lake, if it lies in one (the
## map it was chosen on doesn't show them), and outside what is built.
func start_position() -> Vector3:
	var start := spawn_km() * 1000.0
	for i in 3000:
		var at := start + Vector2.from_angle(i * 2.4) * 25.0 * sqrt(i) * (1.0 + maxf(i - 300, 0.0) / 1000.0)   # ever further out: 430 m, then up to 5 km, over the largest lakes
		var here := surface.get_wetness(at.x, at.y)
		if here.x < 0.05 and here.y < -1.0e4 and here.w <= 0.0 and _is_open(at):
			if surface.get_height(at.x, at.y) > 0.5 or i == 0:
				start = at
				break
	return physics_world.put_on_ground(physics_world.from_world(start.x, 0.0, start.y), 0.05)


## Nothing is built there, nor where the first vehicle editor and its vehicles will be.
func _is_open(at: Vector2) -> bool:
	for off: Vector2 in [Vector2.ZERO, Vector2(0, -12), Vector2(12, -4), Vector2(-12, -4), Vector2(0, 12), Vector2(0, -24)]:
		if surface.get_built(at.x + off.x, at.y + off.y) > 0.05:
			return false
	return true


func _spawn_new() -> void:
	player.spawn(start_position(), 0.0, deg_to_rad(-8.0))
	editor_stations.add_before(player.feet_position(), Vector3.FORWARD * 3.0)
	_stand_at_editor(0)   # at its screen, out of the area where vehicles are made


## While the vehicle editor is open nothing in the world moves by itself where it can be seen.
func _open_editor(index: int) -> void:
	vehicle_editor.station = index
	vehicle_editor.set_area(editor_stations.size_of(index))
	vehicle_editor.open(player, hud, editor_stations.area_of.bind(index), vehicles, shared.building)
	_hold_still(vehicle_editor.is_open())


## R on a vehicle in the building area of a vehicle editor: it goes back into that editor (the nearest),
## and the player stands in front of it.
func _return_vehicle(vehicle: Vehicle) -> void:
	if not vehicle.is_made() or vehicle_editor.is_open():
		return
	var index := editor_stations.area_holding(vehicle.frame() * vehicle.bounds().get_center())
	if index < 0:
		hud.show_toast("Vehicles go back to a vehicle editor only from within %d m of its building area" % roundi(EditorStations.RETURN_FROM), 3.0)
		return
	_bring_back(vehicle, index)


## From the map: a vehicle goes back into the vehicle editor it was spawned from, however far away
## (or the nearest, if that isn't known), and the player goes there, in front of its screen.
func _return_from_map(vehicle: Vehicle) -> void:
	if not vehicle.is_made() or vehicle_editor.is_open() or editor_stations.count() == 0:
		return
	if not vehicles.may_remove(vehicle):
		hud.show_toast("This vehicle is locked: only who made it, or the host, can take it back", 3.0)
		return
	var index := vehicle.editor
	if index < 0 or index >= editor_stations.count():
		var middle := vehicle.frame() * vehicle.bounds().get_center()
		index = 0
		for i in editor_stations.count():
			if editor_stations.position_of(i).distance_to(middle) < editor_stations.position_of(index).distance_to(middle):
				index = i
	map_screen.close()
	_stand_at_editor(index)
	for i in 180:   # a few seconds at most, for the ground there
		if is_loaded():
			break
		await get_tree().process_frame
	if is_instance_valid(vehicle) and vehicle.is_made() and not vehicle_editor.is_open():
		_bring_back(vehicle, index)


func _bring_back(vehicle: Vehicle, index: int) -> void:
	var id := vehicle.id
	_open_editor(index)
	vehicle_editor.take_back(vehicle.title, Vehicle.unpack(vehicle.parts), {"settings": vehicle.settings, "links": vehicle.links},
		vehicle.owner_key == Net.own_key(), func() -> void:
			vehicles.remove(id)
			_stand_at_editor(index))


## Puts the player in front of the screen of a vehicle editor, looking at it (so that it can be
## used at once).
func _stand_at_editor(index: int) -> void:
	var at := place_at_editor(index)
	player.spawn(at.feet, at.yaw, at.pitch)


## Where one stands in front of the screen of a vehicle editor, looking at it: {feet, yaw, pitch}.
## `aside`: metres to the right of its middle.
func place_at_editor(index: int, aside := 0.0) -> Dictionary:
	var front := editor_stations.front_of(index)
	var feet: Vector3 = physics_world.put_on_ground(front.feet, 0.05)
	if aside != 0.0:
		var right := (front.look as Vector3).cross(physics_world.get_upright(feet).y).normalized()
		feet = physics_world.put_on_ground(feet + right * aside, 0.05)
	var up := Basis(physics_world.get_upright(feet))
	var screen := editor_stations.position_of(index) + up.y * 0.1
	var to := up.inverse() * (screen - (feet + up.y * Player.EYE_HEIGHT))
	return {"feet": feet, "yaw": player.yaw_toward(front.look, feet), "pitch": atan2(to.y, Vector2(to.x, to.z).length())}


func _hold_still(on: bool) -> void:
	view.set_still(on)
	weather_effects.set_still(on)
	SmokePlume.frozen = on


func _process(delta: float) -> void:
	if surface == null or not Game.state in [Game.State.IN_GAME, Game.State.PAUSED]:   # paused, a shared world goes on
		if not (_built and Game.is_choosing() and Net.is_online()):   # ... and while its guest chooses a nation
			return
	play_time += delta
	if PerfStats.enabled:
		PerfStats.count(&"Physics", &"step ms", physics_world.get_last_step_ms())
		PerfStats.count(&"Physics", &"bodies", physics_world.get_body_count())
		PerfStats.count(&"Physics", &"moving", physics_world.get_active_body_count())
		PerfStats.count(&"Physics", &"ground tiles", physics_world.get_ground_tile_count())
		PerfStats.count(&"Physics", &"solid trees", forests.get_solid_count())
		PerfStats.count(&"Physics", &"solid structures", structures.get_solid_count())
		if Net.is_online():
			PerfStats.count(&"Network", &"players", Net.roster.size())
			var pings := Net.stats.values().map(func(of: Dictionary) -> int: return of.ping) if Net.is_authority() else [Net.stats.get(Net.member, {}).get("ping", 0)]
			PerfStats.count(&"Network", &"ping ms", 0 if pings.is_empty() else pings.max())   # the host: of the slowest guest
	if not photo_mode.frozen:
		var put_right := clampf(_clock_error, -0.5 * delta, 0.5 * delta)   # unseen, over a few seconds
		_clock_error -= put_right
		clock += delta + put_right
		if not time_held:
			time_of_day += delta / _day_seconds()
		if time_of_day >= 1.0:
			time_of_day -= 1.0
			day += 1
	_set_clock()
	var reason := _autosave.advance(delta)
	if not reason.is_empty():
		autosave(reason)


func _day_seconds() -> float:
	return float(config.cycle_minutes) * 60.0


## Another time of the same day (0..1, 0 = midnight). The world's clock (weather, waves, traces)
## isn't touched by it and goes on.
func set_time_of_day(time: float) -> void:
	time_of_day = fposmod(time, 1.0)
	_set_clock()
	shared.tell_clock()


## Keeps the sun where it is, or lets the day go on.
func hold_time(on: bool) -> void:
	time_held = on
	shared.tell_clock()


## Keeps to the host's clock.
func follow_clock(host_day: int, host_time: float, held: bool, host_clock: float, at_once: bool) -> void:
	day = host_day
	time_of_day = host_time
	time_held = held
	_clock_error = host_clock - clock
	if at_once or absf(_clock_error) > 2.0:
		_clock_error = 0.0
		clock = host_clock
	_set_clock()


## Tells the weather, the sea and the sun what time it is. The sun goes by where the camera is, at
## any height: from space it lights the globe as it is drawn there (WorldView), round the place below.
func _set_clock() -> void:
	weather.clock = clock
	weather.time_of_day = time_of_day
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
	# Where the camera is over the globe: the map's place near the ground, carried along by its
	# flight in space (WorldView._carry_globe), so that the sky turns as fast as the planet below.
	var carried := view.globe_carried()
	var up := view.globe_up if carried else world_map.direction_at(km)
	var right := view.globe_right if carried else world_map.right_at(km)
	var frame := physics_world.get_upright(at)
	lighting.set_sun(time, frame * SunPath.direction(up, right, time, year),
		frame * SunPath.moon_direction(up, right, time, year, phase), SunPath.moon_lit(phase), place[1])
	lighting.set_star_turn(frame * SunPath.sky_turn(up, right, time, year))


## What the general tab of the game settings says.
func _facts() -> Array:
	var place := physics_world.to_world(player.feet_position())
	var up := world_map.direction_at(Vector2(place[0], place[2]) / 1000.0)
	var latitude := rad_to_deg(asin(clampf(up.y, -1.0, 1.0)))
	var longitude := rad_to_deg(atan2(-up.z, up.x))
	var per_month := int(config.days_per_month)
	var year := SunPath.year_fraction(day, time_of_day, WorldConfig.days_per_year(config))
	var mine := "None"
	for of: Dictionary in world_map.get_politics().nations:
		if int(of.id) == nation:
			mine = of.name
	return [
		["World", str(config.name)],
		["Your nation", mine],
		["Kind of world", WorldConfig.kind_label(config)],
		["Date", "Day %d, month %d, year %d" % [(day - 1) % per_month + 1, (day - 1) / per_month % WorldConfig.MONTHS_PER_YEAR + 1,
			(day - 1) / WorldConfig.days_per_year(config) + 1]],
		["Time", "%02d:%02d" % [int(time_of_day * 24.0), int(fmod(time_of_day * 1440.0, 60.0))]],
		["Season here", SunPath.season(up, year)],
		["Moon", SunPath.phase_name(SunPath.moon_phase(day, time_of_day, per_month))],
		["Latitude", "%.3f° %s" % [absf(latitude), "north" if latitude >= 0.0 else "south"]],
		["Longitude", "%.3f° %s" % [absf(longitude), "east" if longitude >= 0.0 else "west"]],
		["Altitude", "%d m" % roundi(place[1])],
		["Time played", "%d h %02d min" % [int(play_time) / 3600, int(play_time) / 60 % 60]],
	]


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_pause_if_gone.call_deferred()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		_on_window_close()


## Pauses when the player has left the window (Settings "pause_on_focus_loss"): only if it still
## hasn't the focus a moment later, and not when moving a file to the trash took it for a moment.
func _pause_if_gone() -> void:
	await get_tree().create_timer(0.4, true).timeout
	if not is_inside_tree() or get_window().has_focus() or Time.get_ticks_msec() - Storage.trashed_at < 2000:
		return
	if Game.state == Game.State.IN_GAME and not Game.is_transitioning() and not Net.has_company() \
			and bool(Settings.get_value("gameplay", "pause_on_focus_loss")):
		Game.toggle_pause()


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
	pause_menu.close_page()
	pause_menu.ask_to_leave(PauseMenu.Destination.DESKTOP).closed.connect(func() -> void: _closing = false)


## Leaves the world. If it should be saved but can't be, stays: the HUD says why, nothing is lost.
func leave(destination: PauseMenu.Destination, save: bool) -> void:
	if save and not save_game():
		Game.next = {}
		Game.toggle_pause()
		return
	if Net.is_online():
		hud.show_toast("Leaving…")
		await Net.leave()
		SaveSystem.drop_spare(slot)
	match destination:
		PauseMenu.Destination.LOAD_PAGE: Game.open_load_game()
		PauseMenu.Destination.MAIN_MENU: Game.goto_main_menu()
		PauseMenu.Destination.DESKTOP: Game.quit_game()
		PauseMenu.Destination.NEXT: Game.go_next()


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
		hud.toggle_hint()
		get_viewport().set_input_as_handled()


# ------------------------------------------------------------------ save / load

func collect_state() -> Dictionary:
	var state := {
		"play_time": play_time,
		"day": day,
		"time_of_day": time_of_day,
		"time_held": time_held,
		"clock": clock,
		"player": {
			"position": Array(physics_world.to_world(player.feet_position())),
			"yaw": player.yaw,
			"pitch": player.pitch,
			"seat": seating.describe(),
			"nation": nation,
			"waypoints": waypoints.serialize(),
		},
		"weather": weather.serialize(),
		"editors": editor_stations.serialize(),
		"vehicles": vehicles.serialize(),
		"cleared": forests.serialize(),
		"structures": structures.serialize(),
		"players": shared.all_places(),
		"nations": shared.all_nations(),
	}
	state["ground"] = _places_in(state).map(func(place: Array) -> float: return surface.get_height(place[0], place[2]))
	return state


## Every place [x, altitude, z, ...] in a saved state, always in the same order: those of players,
## editors and vehicles.
static func _places_in(state: Dictionary) -> Array:
	var out := []
	var players: Variant = state.get("players")
	for one: Variant in [state.get("player")] + (players.values() if players is Dictionary else []):
		out.append(one.get("position") if one is Dictionary else null)
	var editors: Variant = state.get("editors", state.get("vehicle editors"))
	out.append_array(editors if editors is Array else [])
	var saved: Variant = state.get("vehicles")
	for one: Variant in saved if saved is Array else []:
		out.append(one.get("place") if one is Dictionary else null)
	return out.filter(func(place: Variant) -> bool:
		return place is Array and place.size() >= 3 and place.slice(0, 3).all(func(v: Variant) -> bool: return (v is float or v is int) and is_finite(v)))


## A later version may make the ground of the same map higher or lower. What stood on it is put as
## far above the new ground as it was above the old, so that nothing is buried or falls. The heights
## of the ground are saved for that ("ground"); without them only what would be buried is lifted out.
func _follow_ground(state: Dictionary) -> Dictionary:
	state = state.duplicate(true)
	var places := _places_in(state)
	var ground: Variant = state.get("ground")
	var known: bool = ground is Array and ground.size() == places.size()
	var first_vehicle := _places_in({"player": state.get("player"), "players": state.get("players"), "editors": state.get("editors", state.get("vehicle editors"))}).size()
	for i in places.size():
		var place: Array = places[i]
		var now := surface.get_height(place[0], place[2])
		if known and (ground[i] is float or ground[i] is int) and ground[i] > 0.0 and now > 0.0:
			if absf(now - ground[i]) > 0.05:   # else it is as it was
				place[1] += now - ground[i]
		elif i < first_vehicle:
			place[1] = maxf(place[1], now)
		elif place[1] < now - 1.5:   # (the middle of a vehicle may well be a little lower than the ground)
			place[1] = now + 1.0
	return state


## Saves into this world's slot (a throwaway world gets its own slot on its first save).
func save_game(message := "Game saved") -> bool:
	_autosave.saved()
	if not Net.is_authority():
		hud.show_toast("%s hosts and saves this world. You have a local copy." % Net.member_name(Net.host_member))
		return false
	if not save_copy():
		return false
	hud.show_toast(message)
	return true


## Writes what this computer has of the world, the world itself or a guest's copy of it.
func save_copy() -> bool:
	_autosave.saved()
	if Net.beside_server:
		return true
	var err := OK
	if slot.is_empty():
		if _foreign:
			config.name = SaveSystem.free_name(str(config.name))
		slot = SaveSystem.create_slot(str(config.name))
		err = ERR_CANT_CREATE if slot.is_empty() else MapFile.save(SaveSystem.slot_dir(slot), world_map)
	if err == OK:
		err = SaveSystem.save_world(slot, config, collect_state(), shared.share)
	if err != OK:
		hud.show_toast("Save failed (%s)" % error_string(err))
		push_error("Saving world '%s' failed: %s" % [slot, error_string(err)])
	return err == OK


## Keeps the world as it is now next to its save, without touching the save itself. A world that
## was never saved (started from the editor) has nowhere to keep it.
func autosave(reason: String) -> void:
	_autosave.saved()
	if Net.is_online() and shared.is_ready:   # a shared world is always saved as it is, on every computer
		save_copy()
	if slot.is_empty() or not Net.is_authority():
		return
	var err := SaveSystem.write_autosave(slot, config, collect_state(), reason, int(Settings.get_value("gameplay", "autosave_keep")))
	if err != OK:
		push_error("Autosaving world '%s' failed: %s" % [slot, error_string(err)])
	hud.show_toast("Autosaved" if err == OK else "Autosave failed (%s)" % error_string(err), 1.2)


func restore(state: Dictionary) -> void:
	state = _follow_ground(state)
	play_time = float(state.get("play_time", 0.0))
	var p: Dictionary = state.get("player", {})
	nation = int(p.get("nation", 0))
	if state.get("nations") is Dictionary:
		shared.nations = state.nations
	day = int(state.get("day", 1))
	time_of_day = clampf(float(state.get("time_of_day", MORNING)), 0.0, 1.0)
	var position: Variant = p.get("position")
	var feet := start_position()
	if position is Array and position.size() == 3:
		_place_origin(Vector2(position[0], position[2]))
		feet = physics_world.from_world(position[0], position[1] + 0.05, position[2])
	player.spawn(feet, float(p.get("yaw", 0.0)), float(p.get("pitch", 0.0)))
	seating.resume(p.get("seat"))
	if Net.role != Net.Role.GUEST:   # a guest's own stay with them
		waypoints.deserialize(p.get("waypoints"))
	time_held = bool(state.get("time_held", false))
	clock = float(state.get("clock", (day + time_of_day) * _day_seconds()))
	weather.clock = clock
	weather.time_of_day = time_of_day
	if state.get("weather") is Dictionary:
		weather.deserialize(state.weather, Net.role != Net.Role.GUEST)
	editor_stations.deserialize(state.get("editors", state.get("vehicle editors")))
	forests.deserialize(state.get("cleared"))
	_restore_structures(state)
	vehicles.deserialize(state.get("vehicles"))
	if state.get("players") is Dictionary:
		shared.places = state.players


## Buildings as they were saved. None stands where a vehicle or a vehicle editor was put, also not in a world
## from before there were any.
func _restore_structures(state: Dictionary) -> void:
	structures.deserialize(state.get("structures"))
	structures.set_clearings(PackedFloat64Array(forests.serialize()) + editor_stations.get_areas())


## The world as it was in `state`, with everyone staying where they are.
func go_back_to(state: Dictionary) -> void:
	state = _follow_ground(state)
	play_time = float(state.get("play_time", play_time))
	follow_clock(int(state.get("day", day)), clampf(float(state.get("time_of_day", time_of_day)), 0.0, 1.0),
		state.get("time_held") == true, float(state.get("clock", clock)), true)
	editor_stations.deserialize(state.get("editors", state.get("vehicle editors")))
	forests.deserialize(state.get("cleared"))
	_restore_structures(state)
	vehicles.deserialize(state.get("vehicles"))
	if state.get("players") is Dictionary:
		shared.places = state.players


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
		if physics_world.get_water_level(physics_world.from_world(x, ground, z)) > ground + 0.5:
			continue   # the same in a river or lake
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
		var cliff := slope > 1.5   # too steep to stand on: they fall or slide down it, but never into it
		if minf(off, after) < -allowed or (not cliff and maxf(off, after) > allowed):
			problems += 1
			if problems <= 3:
				failures.append("teleport to (%.0f, %.0f), ground %.1f m: feet %.2f m off the ground, %.2f m after a jump" % [x, z, ground, off, after])
	# The ground the character stands on never had to be put right (CharacterController::check_ground).
	if physics_world.get_character_ground_repairs(player.character_handle()) != repairs:
		failures.append("the character's ground had to be repaired %d times while teleporting"
			% (physics_world.get_character_ground_repairs(player.character_handle()) - repairs))
	player.spawn(physics_world.put_on_ground(physics_world.from_world(float(start[0]), 0.0, float(start[2])), 0.05))
	await _physics_frames(30)


## Lakes carry a swimmer at their own level and let them climb out, rivers carry one along.
func _check_waters(failures: PackedStringArray) -> void:
	for lake: Dictionary in surface.get_lakes():
		if lake.kind != "clear" or float(lake.depth) < 5.0:
			continue
		player.spawn(physics_world.from_world(lake.x, float(lake.level) - 1.0, lake.z))
		await _physics_frames(60)
		var level := physics_world.get_water_level(player.feet_position())
		if not player.is_swimming() or absf(level - float(lake.level)) > 0.1:
			failures.append("in a lake at %.1f m: swimming %s, water at %.1f m" % [lake.level, player.is_swimming(), level])
		else:
			await _check_climbing_out(failures, level)
		break
	var rivers := surface.get_rivers()
	var widest := -1
	for i in range(0, rivers.size(), 6):   # x, z, level, half the width, slope, arctic
		if rivers[i + 2] > 3.0 and rivers[i + 5] < 0.5 and (widest < 0 or rivers[i + 3] > rivers[widest + 3]):
			widest = i
	if widest >= 0:
		var course := surface.get_river_course(widest / 6)   # it may start and end in a lake
		var middle := course.size() / 8 * 4
		for share: int in [4, 5, 3, 6, 2, 7, 1]:   # where no lake lies over it, whose water stands still
			middle = course.size() / 4 * share / 8 * 4
			player.spawn(physics_world.from_world(course[middle], course[middle + 2] - 0.8, course[middle + 1]))
			await _physics_frames(20)
			if physics_world.get_water(player.feet_position()).get("kind", &"") != &"lake":
				break
		var before := physics_world.to_world(player.feet_position())
		await _physics_frames(180)
		var after := physics_world.to_world(player.feet_position())
		# One that is too shallow to swim in only tugs at the legs.
		var deep := float(course[middle + 2]) - surface.get_height(course[middle], course[middle + 1]) > 1.4
		var lake: bool = physics_world.get_water(player.feet_position()).get("kind", &"") == &"lake"
		if deep and not lake and Vector2(after[0] - before[0], after[2] - before[2]).length() < 0.15:
			failures.append("a river %.0f m wide didn't carry the character along" % (rivers[widest + 3] * 2.0))


## Swimming: Crouch goes down and Jump up again; at the surface Jump climbs onto a deck within reach, and
## not onto one that is too high.
func _check_climbing_out(failures: PackedStringArray, level: float) -> void:
	var from := player.feet_position()
	var before := physics_world.get_altitude(from)
	Input.action_press(&"crouch")
	await _physics_frames(40)
	Input.action_release(&"crouch")
	InputActions.let_go(Player.HELD)
	var down := before - physics_world.get_altitude(player.feet_position())
	await _physics_frames(200)
	if down < 0.8 or absf(physics_world.get_altitude(player.feet_position()) - before) > 0.15:
		failures.append("swimming down went %.1f m" % down)
	for high: float in [1.1, 0.5]:
		player.spawn(from)
		player.yaw = 0.0
		player.pitch = 0.0
		var up := player.global_basis.y
		var ahead := player.global_basis * (Basis(Vector3.UP, player.yaw) * Vector3.FORWARD)
		var top := level + high - physics_world.get_altitude(from)
		var deck := physics_world.add_static_box(from + ahead * 2.6 + up * (top - 0.5), Vector3(1.8, 0.5, 1.8))
		await _physics_frames(30)
		Input.action_press(&"move_forward")
		Input.action_press(&"jump")
		var climbed := false
		for i in 150:
			await _physics_frames(1)
			climbed = climbed or climb.mode == Climb.MANTLE
			if climbed and not climb.is_climbing():
				break
		Input.action_release(&"move_forward")
		Input.action_release(&"jump")
		InputActions.let_go(Player.HELD)
		await _physics_frames(10)
		var stands := player.is_on_ground() and physics_world.get_altitude(player.feet_position()) > level + high - 0.1
		if climbed != (high < 1.0) or stands != climbed:
			failures.append("out of the water onto a deck %.1f m over it: climbed %s, stands on it %s" % [high, climbed, stands])
		physics_world.remove_body(deck)
		await _physics_frames(5)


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


func _check_editor_station(failures: PackedStringArray) -> void:
	if editor_stations.count() != 1:
		failures.append("a new world has %d vehicle editors" % editor_stations.count())
		return
	var bench := editor_stations.position_of(0)
	var far := player.feet_position().distance_to(bench)
	# A new world starts at its screen, out of its building area.
	if far < 0.6 or far > 2.0 or absf(physics_world.get_height_above_ground(bench) - EditorStations.SIZE * 0.5) > 0.6:
		failures.append("the vehicle editor is %.1f m away, %.2f m over the ground" % [far, physics_world.get_height_above_ground(bench)])
	if editor_stations.area_holding(player.feet_position(), 0.0) >= 0:
		failures.append("a new world starts in the building area of the vehicle editor")
	var area := editor_stations.area_of(0)
	var half := editor_stations.size_of(0).x * VehicleDesign.GRID * 0.5
	if editor_stations.area_holding(area * Vector3(half + 48.0, 5.0, -5.0)) != 0 or editor_stations.area_holding(area * Vector3(0.0, 5.0, 48.0)) != 0 \
			or editor_stations.area_holding(area * Vector3(half + 52.0, 5.0, -5.0)) >= 0:
		failures.append("vehicles don't go back to the vehicle editor from within 50 m of its area, or from further")
	var start := player.feet_position()
	player.spawn(physics_world.put_on_ground(bench + (start - bench).normalized() * 4.0, 0.05))
	if reach.find(player.eye_position(), bench - player.eye_position()) >= 0:
		failures.append("the vehicle editor can be used from 4 m away")
	player.spawn(start)
	var found := reach.find(player.eye_position(), bench - player.eye_position())
	if found < 0:
		failures.append("the vehicle editor can't be used from in front of its screen")
	else:
		reach.use(found)
		if not vehicle_editor.is_open() or player.active:
			failures.append("using the vehicle editor didn't open the vehicle editor")
		vehicle_editor.close()
		if vehicle_editor.is_open() or not player.active or not hud.visible:
			failures.append("closing the vehicle editor didn't give the controls back")
	player.spawn(start)


## Logic on a spawned vehicle: a knob and a slider multiplied by a processor, shown on a dial and
## turning a servo; a push button lights a light through it. Standing still, it sleeps.
func _check_logic(failures: PackedStringArray) -> void:
	var design := VehicleDesign.new()
	var knob := Vector3i(0, 1, 0)
	var slider := Vector3i(1, 1, 0)
	var chip := Vector3i(2, 1, 0)
	var dial := Vector3i(3, 1, 0)
	var button := Vector3i(4, 1, 0)
	var light := Vector3i(5, 1, 0)    # painted, only switched on
	var bulb := Vector3i(6, 1, 0)     # given a color, and switched off all the while
	var servo := Vector3i(2, 1, 4)
	design.edit(func(build: UnpBuild) -> void:
		for x in 7:
			for z in 7:
				build.place(Vector3i(x, 0, z), PartCatalog.number_of(&"block"), 0, 0, 0, 0x7C828C)
		for entry: Array in [[knob, &"knob"], [slider, &"slider"], [chip, &"processor"], [dial, &"dial"], [button, &"button"], [light, &"light"], [bulb, &"bulb"]]:
			build.place(entry[0], PartCatalog.number_of(entry[1]), 0, 0, 0, 0xFFFFFF)
		build.set_paint(light, int(UnpBuild.get_shape_info(PartCatalog.number_of(&"light")).decor_from), 0xFF0000)
		build.place(servo, PartCatalog.number_of(&"servo"), 0, 0, 0, 0xF0C23C)
		build.place(servo + Vector3i.UP, PartCatalog.number_of(&"block"), 0, build.get_part(servo).head, 0, 0x2F5FA8))
	design.set_setting(chip, &"inputs", [["A", ""], ["B", ""], ["Press", ""]])
	design.set_setting(chip, &"code", "output(\"Product\", input(\"A\") * input(\"B\"))\noutput(\"Colour\", input(\"Press\") * 255000)\noutput(\"Lit\", input(\"Press\"))\n")
	var key := VehicleDesign.key_of
	for link: Array in [[LogicKeys.input(chip, 1), key.call(knob)], [LogicKeys.input(chip, 2), key.call(slider)], [LogicKeys.input(chip, 3), key.call(button)],
			[key.call(dial), LogicKeys.output(chip, "Product")], [key.call(servo), LogicKeys.output(chip, "Product")],
			[key.call(bulb), LogicKeys.output(chip, "Colour")], [LogicKeys.named_input(light, "On"), LogicKeys.output(chip, "Lit")]]:
		if not design.apply_extra(["link", link[0], link[1]]):
			failures.append("logic: %s couldn't be linked to %s" % link)
	var area := editor_stations.area_of(0)
	var problem: String = await vehicles.spawn("Logic", design.build.to_bytes(), func() -> Transform3D: return area * Transform3D(Basis(), Vector3(-0.7, 0.2, -3.0)),
		func() -> Dictionary: return EditorStations.stand_at(area), design.extras())
	if not problem.is_empty():
		failures.append("logic: the vehicle wasn't made: %s" % problem)
		return
	var made: Vehicle = null
	for one: Vehicle in vehicles.all():
		if one.title == "Logic":
			made = one
	made.set_knob(key.call(knob), 6.0)
	made.set_knob(key.call(slider), 7.0)
	await _physics_frames(150)
	if not is_equal_approx(made.value_of(made.links[key.call(dial)]), 42.0) or absf(made.angle_of(1) - 42.0) > 3.0:
		failures.append("logic: 6 times 7 gave the dial %s and turned the servo to %.1f degrees" % [made.value_of(made.links[key.call(dial)]), made.angle_of(1)])
	made.press_button(key.call(button), true)
	await _physics_frames(5)
	var lit := made._is_lit(key.call(light))
	var shines := [made.tip_of(key.call(light)), made.tip_of(key.call(bulb))]
	if shines != ["Light: Lit (255000000)", "Bulb: Lit (255000)"]:
		failures.append("logic: a red light switched on and a bulb given green shine %s" % [shines])
	made.press_button(key.call(button), false)
	await _physics_frames(5)
	if not lit or made._is_lit(key.call(light)):
		failures.append("logic: holding the button lit the light: %s, letting go put it out: %s" % [lit, not made._is_lit(key.call(light))])
	# Held by another player too: it stays down until both let go, or that player leaves.
	made.press_button(key.call(button), true)
	made.set_knob(key.call(button), 1.0, 7)
	made.press_button(key.call(button), false)
	var held: bool = float(made.knobs.get(key.call(button), 0.0)) > 0.5
	vehicles.player_left(7)
	if not held or float(made.knobs.get(key.call(button), 0.0)) > 0.5:
		failures.append("logic: a button held by two players (down after one let go: %s) stayed down after the other left" % held)
	# Standing still, nothing of it is awake (it costs nothing to the physics).
	await _physics_frames(240)
	var awake: Array = physics_world.get_awake_bodies()
	if Array(made.bodies).any(func(body: int) -> bool: return awake.has(body)):
		failures.append("logic: a vehicle standing still is still awake")
	vehicles.remove(made.id)


## Somewhere to drive: takes the player to the nearest place where nothing stands for 60 m ahead and it is
## nearly level, without ditches, or to the most level one where there is none within 7 km. Where a vehicle can
## stand there, looking that way.
func _open_ground() -> Transform3D:
	var from: PackedFloat64Array = physics_world.to_world(player.feet_position())
	var best := Vector3.ZERO   # x and z in the world, and the altitude
	var best_uneven := INF     # how much more uneven than it may be (0: nearly level)
	for i in 4000:
		var by := Vector2.from_angle(i * 2.4) * 25.0 * sqrt(i) * (1.0 + maxf(i - 300, 0.0) / 1000.0)
		var x := from[0] + by.x
		var z := from[2] + by.y
		var here := surface.get_height(x, z)
		if here <= 2.0:
			continue
		var uneven := 0.0
		for ahead: float in [15.0, 30.0, 45.0, 60.0]:
			for side: float in [-15.0, 0.0, 15.0]:
				uneven = maxf(uneven, absf(surface.get_height(x + side, z - ahead) - here) - 0.06 * ahead)
		for step in 16:   # no ditch where it stands and starts: with its weight on two wheels it can't pull away
			for side: float in [-1.0, 1.0, 3.0]:
				uneven = maxf(uneven, 4.0 * (absf(surface.get_height(x + side, z + 6.0 - 2.0 * step) - here) - 0.15 - 0.03 * absf(6.0 - 2.0 * step)))
		if uneven >= best_uneven or not surface.get_trees(x, z - 30.0, 45.0).is_empty() or editor_stations.get_children().any(func(station: Node) -> bool: return station is Node3D and (station as Node3D).global_position.distance_to(physics_world.from_world(x, here, z)) < 80.0):
			continue
		if physics_world.get_water_level(physics_world.from_world(x, here, z)) > here or not surface.get_structures_in([x, z - 35.0, 25.0, 55.0, 0.0]).is_empty():
			continue
		best = Vector3(x, here, z)
		best_uneven = uneven
		if uneven <= 0.0:
			break
	var x := best.x
	var z := best.z
	player.spawn(physics_world.put_on_ground(physics_world.from_world(x, best.y, z) + Vector3(4.0, 0.0, 0.0), 0.05))
	await _physics_frames(10)
	while not is_loaded():
		await get_tree().process_frame
	var at := physics_world.put_on_ground(physics_world.from_world(x, best.y, z), 0.3)
	return Transform3D(physics_world.get_upright(at), at)


## Takes the player back to a place in world metres (the scene's origin may have moved since).
func _go_back(to: PackedFloat64Array) -> void:
	player.spawn(physics_world.from_world(to[0], to[1], to[2]))
	await _physics_frames(10)
	while not is_loaded():
		await get_tree().process_frame


## Walls: two blocks are stepped over sprinting only (jogging, the legs go on on the spot), Jump goes
## over up to four and climbs up to nine.
func _check_walls(failures: PackedStringArray) -> void:
	var start: PackedFloat64Array = physics_world.to_world(player.feet_position())
	var floor_at := player.feet_position() + player.global_basis.y * 12.0
	var made: Array[int] = [physics_world.add_static_box(floor_at - player.global_basis.y * 0.5, Vector3(20.0, 0.5, 12.0))]
	var n := 0
	for one: Array in [[2, &"", false, false], [2, &"sprint", false, false], [4, &"", true, false], [9, &"", true, true]]:   # blocks high, held, jump, climbs
		var high := float(one[0]) * 0.2
		var at := floor_at + Vector3(n * 8.0 - 12.0, 0.0, 0.0)
		n += 1
		made.append(physics_world.add_static_box(at + Vector3(0.0, high * 0.5, -2.0), Vector3(2.0, high * 0.5, 1.0)))
		player.spawn(at + Vector3(0.0, 0.05, -0.6 if one[2] else 1.0))
		player.yaw = 0.0
		player.pitch = 0.0
		await _physics_frames(20)
		var keys: Array[StringName] = [&"move_forward"]
		if one[1] != &"":
			keys.append(one[1])
		if one[2]:
			keys.append(&"jump")
		for key in keys:
			Input.action_press(key)
		var climbed := false
		var highest := 0.0
		for i in 110:
			await get_tree().physics_frame
			climbed = climbed or climb.mode == Climb.MANTLE
			highest = maxf(highest, (player.feet_position() - at).y)
			if i == 25:
				Input.action_release(&"jump")
			if highest > high - 0.05 and player.is_on_ground():
				break
		var on_it := highest > high - 0.05
		if on_it == (n == 1) or climbed != one[3]:
			failures.append("a wall %d blocks high, %s: the feet went up %.2f m%s" % [one[0], keys, highest, ", climbing" if climbed else ""])
		if n == 1 and (player.rig().held_back < 0.8 or player.rig()._speed < 3.0):
			failures.append("jogging against a wall, held back %.2f, the legs go at %.1f m/s" % [player.rig().held_back, player.rig()._speed])
		for key in keys:
			Input.action_release(key)
		InputActions.let_go(Player.HELD)
		await _physics_frames(5)
	for body in made:
		physics_world.remove_body(body)
	await _go_back(start)


## A truck: one sits down in it by looking at its seat, drives, steers, stops and gets out; it stands
## still and asleep; saved with its driver in it, they sit in it again.
## Raindrops end on what is really there: a roof, a thing that moves (with how fast it does), the
## leaves of a tree; and where there is nothing within reach, on nothing.
func _check_rain(failures: PackedStringArray) -> void:
	var up := player.global_basis.y
	var feet := player.feet_position()
	var roof := physics_world.add_static_box(feet + up * 6.0, Vector3(2.0, 0.25, 2.0))
	await _physics_frames(2)
	var hits := physics_world.cast_rays(PackedVector3Array([feet + up * 16.0, feet + up * 5.0, feet + up * 400.0]), -up * 20.0)
	if absf(hits[0] * 20.0 - 9.75) > 0.1 or hits[2] < 0.99 or hits[7] != 0.0:
		failures.append("rain on a roof: %s" % [hits.slice(0, 8)])
	if hits[8] < 0.0 or absf(hits[8] * 20.0 - 5.0) > 1.0:
		failures.append("under the roof the ground is %.2f m down, not 5" % (hits[8] * 20.0))
	if hits[16] >= 0.0:
		failures.append("rain lands on nothing, high in the air")
	physics_world.remove_body(roof)
	if DisplayServer.get_name() == "headless":   # no trees are drawn there
		return
	var here := physics_world.to_world(feet)
	var trees: PackedFloat64Array = surface.get_trees(here[0], here[2], 190.0)
	var above := PackedVector3Array()
	var heights := PackedFloat32Array()
	for i in range(0, trees.size(), 5):
		above.append(physics_world.from_world(trees[i], trees[i + 1] + 60.0, trees[i + 2]))
		heights.append(trees[i + 4])
	var tops := forests.find_tops(above)
	var met := 0
	for i in tops.size():
		if tops[i].w >= 0.0:
			met += 1
			if tops[i].w > 60.0 or tops[i].w < 60.0 - heights[i] * 1.6 - 20.0:
				failures.append("rain meets a tree %.1f m high %.1f m above its foot" % [heights[i], 60.0 - tops[i].w])
				break
	if tops.size() > 5 and met < tops.size() * 0.5:
		failures.append("rain meets only %d of %d trees" % [met, tops.size()])
	print("[world] rain: roof, ground and air told apart, %d of %d trees met" % [met, tops.size()])


## Each view must have the field of view set for it, on foot and in a seat.
func _check_fields_of_view(failures: PackedStringArray) -> void:
	var set_to := {"fov": 81.0, "fov_third": 72.0, "fov_vehicle": 93.0}
	var were := {}
	for key: String in set_to:
		were[key] = Settings.get_value("gameplay", key)
		Settings.set_value("gameplay", key, set_to[key], false)
	await get_tree().process_frame
	var seen := PackedFloat32Array([player.camera.fov])
	player.set_third_person(true)
	await get_tree().process_frame
	await get_tree().process_frame
	seen.append(player.camera.fov)
	player.set_third_person(false)
	var behind := 93.0 if player.is_seated() else 72.0
	if not is_equal_approx(seen[0], 81.0) or not is_equal_approx(seen[1], behind):
		failures.append("the fields of view %s are %s, not 81 and %d" % ["in a seat" if player.is_seated() else "on foot", seen, behind])
	for key: String in were:
		Settings.set_value("gameplay", key, were[key], false)


func _check_truck(failures: PackedStringArray) -> void:
	var start: PackedFloat64Array = physics_world.to_world(player.feet_position())
	var build := UnpBuild.new()
	build.begin()
	TestTruck.build_in(build)
	build.end(1)
	var place := await _open_ground()
	var beside := player.feet_position()
	var sunk := place.translated(physics_world.get_upright(place.origin).y * -0.7)   # 0.4 m in the ground: it is lifted out
	var problem: String = await vehicles.spawn("Truck", build.to_bytes(), func() -> Transform3D: return sunk,
		func() -> Dictionary: return {"feet": beside, "look": Vector3.FORWARD})
	if not problem.is_empty():
		failures.append("the truck wasn't made: %s" % problem)
		await _go_back(start)
		return
	var truck: Vehicle = vehicles.all().back()
	if physics_world.get_height_above_ground(truck.frame().origin) < -0.1:
		failures.append("the truck was made %.2f m in the ground" % -physics_world.get_height_above_ground(truck.frame().origin))
	await _physics_frames(120)
	var machines := truck.machines
	if machines == null or truck.seat_count() != 1 or int(machines.info.driven) != 2 or int(machines.info.steered) != 2 or not (machines.info.problems as Array).is_empty():
		failures.append("the truck isn't what it should be: %s" % [machines.info if machines != null else {}])
		vehicles.remove(truck.id)
		await _go_back(start)
		return
	var seat := truck.body_frame(0) * (truck.seat_place(0).frame as Transform3D)
	player.spawn(seat * Vector3(0.0, 0.05, -0.75))
	await _physics_frames(5)
	var aim := reach.find(player.eye_position(), seat * Vector3(0.0, 0.3, 0.1) - player.eye_position())
	if aim != truck.bodies[0]:
		failures.append("the truck's seat can't be used")
	else:
		vehicles._use(seat * Vector3(0.0, 0.39, 0.0), truck, 0)
	if not seating.is_driving():
		seating.sit(truck, 0)
		failures.append("using the truck's seat didn't sit down in it")
	Input.action_press(&"move_forward")
	await _physics_frames(200)
	var fast := machines.speed()
	var revs := machines.rpm(0)
	var turned := truck.frame().basis
	Input.action_press(&"move_right")
	await _physics_frames(60)
	Input.action_release(&"move_forward")
	Input.action_release(&"move_right")
	var by := (turned.inverse() * truck.frame().basis).get_euler().y
	if fast < 3.0 or revs < 500.0 or by > -0.05:
		failures.append("driving the truck: %.1f m/s, %d rpm, steering right turned it by %.2f" % [fast, revs, by])
	await _check_fields_of_view(failures)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(collect_state()))
	Input.action_press(&"handbrake")
	await _physics_frames(200)
	Input.action_release(&"handbrake")
	if absf(machines.speed()) > 0.1:
		failures.append("the truck didn't stop (%.1f m/s)" % machines.speed())
	seating.leave()
	await _physics_frames(5)
	player.spawn(physics_world.put_on_ground(truck.frame() * Vector3(5.0, 0.0, 0.0), 0.05))   # off its deck: whoever stands on it keeps it awake
	await _physics_frames(295)
	await _check_fields_of_view(failures)
	if player.is_seated() or truck.driver() != Vehicle.FREE or not machines.is_handbrake_on():
		failures.append("getting out of the truck didn't leave it parked")
	if physics_world.get_awake_bodies().has(truck.bodies[0]):
		failures.append("the parked truck is still awake")
	vehicles.deserialize(saved.vehicles)
	seating.resume(saved.player.seat)
	while not vehicles.is_loaded():
		await get_tree().process_frame
	await _physics_frames(3)
	if not seating.is_driving():
		failures.append("whoever was driving when the world was saved isn't in the seat")
	for vehicle: Vehicle in vehicles.all():   # from under them
		vehicles.remove(vehicle.id)
	await _physics_frames(5)
	if player.is_seated() or physics_world.is_character_held(player.character_handle()):
		failures.append("the player still sits in a vehicle that is gone")
	await _go_back(start)


## A truck on all wheels whose driver shifts: it goes on in the gear they pick, backward in reverse, and
## not at all in neutral.
func _check_shifting(failures: PackedStringArray) -> void:
	var start: PackedFloat64Array = physics_world.to_world(player.feet_position())
	var build := UnpBuild.new()
	build.begin()
	TestTruck.build_all_in(build)
	build.end(1)
	var place := await _open_ground()
	var beside := player.feet_position()
	var problem: String = await vehicles.spawn("Truck", build.to_bytes(), func() -> Transform3D: return place,
		func() -> Dictionary: return {"feet": beside, "look": Vector3.FORWARD}, {"links": TestTruck.ALL_LINKS})
	if not problem.is_empty():
		failures.append("the all-wheel truck wasn't made: %s" % problem)
		await _go_back(start)
		return
	await _physics_frames(90)
	var truck: Vehicle = vehicles.all().back()
	var machines := truck.machines
	seating.sit(truck, 0)
	var said := PackedStringArray()
	for pick: int in [1, 0, -1]:
		while machines.picked != pick:
			machines.pick(signi(pick - machines.picked))
		Input.action_press(&"handbrake")
		await _physics_frames(100)
		Input.action_release(&"handbrake")
		var from := truck.frame()
		Input.action_press(&"move_forward")
		await _physics_frames(120)
		Input.action_release(&"move_forward")
		var went := -(from.affine_inverse() * truck.frame().origin).z
		said.append("%d: gear %d, %.1f m" % [pick, machines.gear(), went])
		if machines.gear() != pick or (went < 1.0 if pick > 0 else went > -1.0 if pick < 0 else absf(went) > 1.0):
			failures.append("the truck shifted by hand: %s" % ", ".join(said))
			break
	vehicles.remove(truck.id)
	await _physics_frames(5)
	await _go_back(start)


## A vehicle made at the vehicle editor: it stands, one walks in, its door opens, it is saved and removed.
func _check_vehicles(failures: PackedStringArray) -> void:
	var start := player.feet_position()
	var build := UnpBuild.new()
	build.begin()
	TestVan.build_in(build)
	build.end(1)
	var area := editor_stations.area_of(0)
	var problem: String = await vehicles.spawn("Van", build.to_bytes(), func() -> Transform3D: return area * Transform3D(Basis(), Vector3(-1.0, 0.2, -4.0)),
		func() -> Dictionary: return EditorStations.stand_at(area))
	if not problem.is_empty() or vehicles.count() != 1:
		failures.append("the van wasn't made: %s" % problem)
		return
	await _physics_frames(150)
	var van: Vehicle = vehicles.all()[0]
	for i in 30:   # on a slope it takes longer
		if physics_world.get_body_motion(van.bodies[0])[0].length() < 0.02:
			break
		await _physics_frames(10)
	var low := INF
	for corner in 8:
		low = minf(low, physics_world.get_height_above_ground(van.frame() * van.bounds().get_endpoint(corner)))
	if low < -1.0 or low > 0.3 or physics_world.get_body_motion(van.bodies[0])[0].length() > 0.05:
		failures.append("the van isn't at rest on the ground (%.2f m, %s)" % [low, physics_world.get_body_motion(van.bodies[0])[0]])
	if van.bodies.size() != 3 or van.bodies.count(-1) != 0:
		failures.append("the van has the bodies %s" % van.bodies)
	var door := 1 if van.info(1).joint == TestVan.DOOR_PIVOT else 2
	player.spawn(van.frame() * Vector3(1.0, 0.25, 2.5))
	await _physics_frames(30)
	var inside := van.frame().affine_inverse() * player.feet_position()
	if not player.is_on_ground() or inside.distance_to(Vector3(1.0, 0.2, 2.5)) > 0.4:
		failures.append("standing in the van: they are at %s of it" % inside)
	player.spawn(van.frame() * Vector3(1.0, 0.25, 3.2))   # within reach of the door, also where the van stands on a slope
	await _physics_frames(20)
	var seen := reach.find(player.eye_position(), van.frame().basis.z)
	if seen != van.bodies[door]:
		failures.append("the door can't be used from inside")
	else:
		reach.use(seen)
	await _physics_frames(260)   # it may first try the blocked way
	if absf(van.angle_of(door)) < 70.0:
		failures.append("the door only opened by %.0f degrees" % van.angle_of(door))
	var place := van.get_place()
	var used := van.used
	var again: Variant = JSON.parse_string(JSON.stringify(vehicles.serialize()))
	vehicles.deserialize(again)
	while not vehicles.is_loaded():
		await get_tree().process_frame
	if vehicles.count() != 1 or not (vehicles.all()[0] as Vehicle).is_made():
		failures.append("the saved van didn't come back")
	else:
		var back: Vehicle = vehicles.all()[0]
		var there := back.get_place()
		if Vector3(there[0] - place[0], there[1] - place[1], there[2] - place[2]).length() > 0.05 or back.used != used:
			failures.append("the saved van came back at %s with %s" % [there, back.used])
		map_screen.open()   # it is on the map
		await _physics_frames(2)
		if map_screen.vehicle_markers().is_empty():
			failures.append("the van isn't on the map")
		map_screen.close()
		# R: back into the vehicle editor it stands in front of, and the player with it.
		if editor_stations.area_holding(back.frame() * back.bounds().get_center()) != 0:
			failures.append("the van isn't in the vehicle editor's area")
		var parts := back.parts
		_return_vehicle(back)
		await _physics_frames(2)
		var sent := UnpBuild.new()
		if not vehicle_editor.is_open() or not sent.take_bytes(Vehicle.unpack(parts)) or vehicle_editor.design.build.get_fingerprint() != sent.get_fingerprint():
			failures.append("the van didn't go back into the vehicle editor")
		if vehicle_editor.design.name != "Van" or not vehicle_editor.design.unsaved:
			failures.append("the van in the editor is called “%s”, unsaved %s" % [vehicle_editor.design.name, vehicle_editor.design.unsaved])
		var front: Vector3 = editor_stations.front_of(0).feet
		if player.feet_position().distance_to(front) > 1.5:
			failures.append("the player isn't in front of the vehicle editor (%.1f m away)" % player.feet_position().distance_to(front))
		vehicle_editor.close()
		VehicleLibrary.current().reset()
	await _physics_frames(2)
	if vehicles.count() != 0:
		failures.append("the van wasn't removed")
	player.spawn(start)


## Smoke test: steps are heard, louder at a run; the sea ahead but hardly behind; nothing in the
## vehicle editor.
func _check_sounds(failures: PackedStringArray) -> void:
	for i in 1200:
		if Sounds.is_ready_to_play() and sounds.presence >= 1.0:
			break
		await get_tree().process_frame
	if not Sounds.is_ready_to_play():
		failures.append("the sounds weren't computed")
		return
	var spot := sounds.ear + sounds.ahead * 30.0
	var back := sounds.ear - sounds.ahead * 30.0
	var levels: Array[float] = []
	for at: Vector3 in [spot, back]:
		var node := AudioStreamPlayer3D.new()
		sounds.add_child(node)
		sounds.aim(node, SoundBook.of("wave_big"), at, 0.0)
		levels.append(node.volume_db)
		node.free()
	if levels[0] - levels[1] < 15.0:
		failures.append("the sea is as loud behind one's back (%s dB)" % [levels])
	if not sounds.play_at("step_rock_soft", player.feet_position()) or sounds.count().x < 1:
		failures.append("a step wasn't played")
	if sounds.play_at("step_rock_soft", sounds.ear + Vector3.RIGHT * 500.0):
		failures.append("a step was heard from half a kilometre away")
	_open_editor(0)
	for i in 90:
		await get_tree().process_frame
	if not Sounds.hushed or sounds.play_at("step_rock_soft", player.feet_position()) or sounds.count() != Vector2i.ZERO:
		failures.append("the vehicle editor isn't silent (%s playing)" % sounds.count())
	vehicle_editor.close()
	for i in 90:
		await get_tree().process_frame
	if Sounds.hushed or sounds.presence < 0.5:
		failures.append("the world stayed silent after the vehicle editor")


## A lamp is run over and a house falls, in the town closest to the start.
func _check_structures(failures: PackedStringArray) -> void:
	var here := physics_world.to_world(player.feet_position())
	var found := structures.find_kind(["House", "Row House", "Desert House", "Stilt House"], here[0], here[2])
	var lamp := structures.find_kind(["Street Lamp"], here[0], here[2])
	if found.is_empty() or lamp.is_empty():
		failures.append("no house or no street lamp in the nearest towns")
		return
	var place := PackedFloat64Array(lamp.spots)   # nothing moves where nobody is, so the player goes there
	player.spawn(physics_world.put_on_ground(physics_world.from_world(place[0] + place[3] * 6.0, 0.0, place[2] + place[4] * 6.0), 0.05))
	await _physics_frames(30)
	while not is_loaded():
		await get_tree().process_frame
	var at := physics_world.from_world(place[0], place[1] + 1.2, place[2])
	var way := Vector3(place[4], 0.0, -place[3])   # along the street: nothing else is in the way
	var box := physics_world.spawn_block(at - way * 7.0, Vector3.ONE, Quaternion(Vector3.UP, atan2(way.x, way.z)), 300.0, 0.05, 0.0)
	await _physics_frames(20)
	physics_world.apply_impulse(box, way * 12.0 * 2400.0)
	for i in 90:
		await _physics_frames(1)
		if structures.condition(lamp.ids[0], false) != Structures.WHOLE:
			break
	if structures.condition(lamp.ids[0], false) != Structures.FALLEN:
		failures.append("a heavy box didn't knock a street lamp over")
	physics_world.remove_body(box)
	player.spawn(physics_world.put_on_ground(physics_world.from_world(here[0], 0.0, here[2]), 0.05))
	await _physics_frames(30)
	while not is_loaded():
		await get_tree().process_frame
	var house := PackedInt64Array([found.ids[0]])
	if structures.fall(house) != house or structures.fall(house).size() > 0 or structures.condition(house[0], false) != Structures.FALLEN:
		failures.append("a house didn't fall, or fell twice")
	structures.raise(house)
	if structures.condition(house[0], false) != Structures.WHOLE:
		failures.append("a house wasn't put up again")
	structures.fall(house)


func _run_smoke_test() -> void:
	var failures: PackedStringArray = []
	SaveSystem.root = "user://test_saves_%d" % OS.get_process_id()   # never touch real saves
	Storage.use_trash = false
	VehicleLibrary.root = "user://test_world_vehicles_%d" % OS.get_process_id()
	if not world_map.is_land(spawn_km()):
		failures.append("start point %s is not on land" % spawn_km())

	# 1. The player lands on the ground.
	await _physics_frames(120)
	var feet := player.feet_position()
	if not player.is_on_ground():
		failures.append("player isn't standing on the ground (feet %s)" % feet)
	if absf(physics_world.get_height_above_ground(feet)) > 0.15:
		failures.append("player feet %.2f m off the terrain" % physics_world.get_height_above_ground(feet))

	# 2. The vehicle editor stands in front of them, can only be used from close by, and opens the editor.
	_check_editor_station(failures)

	await _check_walls(failures)
	await _check_rain(failures)
	await _check_vehicles(failures)
	await _check_logic(failures)
	await _check_truck(failures)
	await _check_shifting(failures)
	await _check_sounds(failures)
	await _check_structures(failures)

	# 3. A storm.
	weather.choose(STORMY, true)
	await _physics_frames(120)
	var stood := player.feet_position()
	await _physics_frames(60)
	if player.wind.length() < 1.0 or weather.here.rain < 0.3:
		failures.append("the storm brought no wind or rain (%s)" % weather.here.values())
	if player.feet_position().distance_to(stood) > 0.02:
		failures.append("the wind pushes a standing character")
	weather.strike()
	game_settings.open()
	await _physics_frames(2)
	if player.active or not game_settings.is_open() or weather.choices.is_empty():
		failures.append("the game settings panel didn't open")
	var chosen := weather.choices.duplicate()
	game_settings.reset_environment()
	if not weather.choices.is_empty() or time_held:
		failures.append("resetting the environment left something set by hand")
	weather.choose(chosen, true)
	game_settings.close()
	if not player.active:
		failures.append("closing the game settings didn't give the controls back")
	map_screen.open()
	await _physics_frames(2)
	if player.active or not map_screen.is_open():
		failures.append("the map didn't open")
	map_screen.close()
	if not player.active:
		failures.append("closing the map didn't give the controls back")

	# 4. Save (creates a slot for this throwaway world), wipe, reload: same world comes back.
	var benches_before := editor_stations.serialize()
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
		var ruins := JSON.stringify(structures.serialize())
		structures.deserialize({})
		editor_stations.clear()
		restore(data.state)
		if JSON.stringify(structures.serialize()) != ruins or ruins.count(",") < 2:
			failures.append("reload restored other ruins: %s, not %s" % [structures.serialize(), ruins])
		if editor_stations.count() != 1 or absf(editor_stations.serialize()[0][0] - benches_before[0][0]) + absf(editor_stations.serialize()[0][1] - benches_before[0][1]) > 0.001:
			failures.append("reload restored vehicle editors at %s, not %s" % [editor_stations.serialize(), benches_before])
		if weather.choices != storm_before.choices or weather.here.rain < 0.3:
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
	VehicleLibrary.forget_current()
	Storage.delete_folder(VehicleLibrary.root, true)

	# 5. Nothing stays under the ground. (No wind from here on: it would move the box.)
	weather.start_calm()
	var stray := physics_world.spawn_box(feet + Vector3(6, -8, 0), Vector3.ONE * 0.5, Quaternion.IDENTITY)
	await _physics_frames(150)
	var up := physics_world.get_body_transform(stray).origin
	if physics_world.get_height_above_ground(up) < 0.2:
		failures.append("a buried box didn't come back up")

	# Far away the scene's origin follows; nothing moves in the world.
	var stray_world := physics_world.to_world(up)
	var away := physics_world.put_on_ground(physics_world.move_over_ground(feet, Vector3(9000, 0, -7000)), 0.1)
	if physics_world.get_altitude(away) < 0.1:   # in the sea
		away = physics_world.move_over_ground(away, Vector3.UP * (0.1 - physics_world.get_altitude(away)))
	var away_world := physics_world.to_world(away)
	player.spawn(away)
	await _physics_frames(3)
	var here := physics_world.to_world(player.feet_position())
	var stray_now := physics_world.to_world(physics_world.get_body_transform(stray).origin)
	if player.feet_position().length() > WorldView.SHIFT_BEYOND * 1.5 or Vector2(here[0] - away_world[0], here[2] - away_world[2]).length() > 0.5:
		failures.append("moving far away: player at %s, expected %s" % [here, away_world])
	if Vector3(stray_now[0] - stray_world[0], stray_now[1] - stray_world[1], stray_now[2] - stray_world[2]).length() > 0.05:
		failures.append("moving the origin moved a box")
	# Once around the world: the same ground, with the same box on it.
	var side := world_map.get_side_m()
	player.spawn(physics_world.from_world(stray_world[0] + side, stray_world[1] + 2.0, stray_world[2] + side))
	await _physics_frames(5)
	var met := physics_world.to_world(physics_world.get_body_transform(stray).origin)
	if Vector3(met[0] - stray_world[0] - side, met[1] - stray_world[1], met[2] - stray_world[2] - side).length() > 0.1:
		failures.append("once around the world the box is at %s, not %s" % [met, stray_world])
	player.spawn(start_position())
	await _physics_frames(3)

	# Photo mode: flies off without the character, changes only the look, puts it all back, and
	# remembers the panel.
	var clock := time_of_day
	photo_mode.enter()
	if not photo_mode.frozen or physics_world.simulating:
		failures.append("photo mode didn't pause the world")
	photo_mode.set_frozen(false)
	photo_mode.set_options({"follow_time": false, "time": 0.0, "panel": false, "follow": false})
	photo_mode.fly(Vector3(500, 200, -300))
	await _physics_frames(3)
	if get_viewport().get_camera_3d() != photo_mode.camera or hud.visible \
			or photo_mode.camera.global_position.distance_to(player.feet_position()) < 400.0 or lighting.time_of_day > 0.01:
		failures.append("photo mode: the camera didn't fly, the HUD stayed, or the time didn't change")
	if not player.is_body_shown():
		failures.append("the character isn't in the picture")
	photo_mode.leave()
	await _physics_frames(3)
	if player.is_body_shown():
		failures.append("the head shows in first person")
	player.third_person = true
	photo_mode.enter()
	photo_mode.leave()
	await _physics_frames(2)
	if not player.is_body_shown():
		failures.append("after photo mode the body is gone in third person")
	player.third_person = false
	if get_viewport().get_camera_3d() != player.camera or not hud.visible or not player.active \
			or absf(lighting.time_of_day - clock) > 0.05:
		failures.append("leaving photo mode didn't restore everything")
	photo_mode.enter()
	await _physics_frames(2)
	var kept := photo_mode.get_options()
	if lighting.time_of_day > 0.01 or kept.panel or kept.follow:
		failures.append("photo mode forgot its panel (%s)" % kept)
	photo_mode.set_options({})
	photo_mode.fly(Vector3(30, 20, 0))
	photo_mode.bring_character()
	await _physics_frames(3)
	if player.feet_position().distance_to(photo_mode.camera.global_position) > 6.0:
		failures.append("photo mode didn't bring the character to the camera")
	photo_mode.fly(Vector3(5, -9000, 0))
	if absf(physics_world.get_height_above_ground(photo_mode.camera.global_position) - PhotoMode.OVER_GROUND) > 0.05:
		failures.append("photo mode: the camera flew into the ground")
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
	var sharing := pause_menu.open_multiplayer() as MultiplayerPage
	await get_tree().process_frame
	if pause_menu.is_showing_buttons() or sharing.shared != shared or (SteamService.is_on() and DisplayServer.get_name() == "headless"):
		failures.append("the multiplayer page didn't open over the pause menu")
	sharing.go_back()
	await get_tree().process_frame
	await get_tree().process_frame
	Game.next = {"lobby": 1}
	var dialog := pause_menu.ask_to_leave(PauseMenu.Destination.NEXT)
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

	print("WORLD SMOKE TEST %s (seed %d, start %s km, ground %.0f m, bodies %d)" % [
		"PASS" if failures.is_empty() else "FAIL\n  - " + "\n  - ".join(failures),
		int(config.seed), spawn_km().round(), surface.get_height(spawn_km().x * 1000.0, spawn_km().y * 1000.0), physics_world.get_body_count()])
	get_tree().quit(0 if failures.is_empty() else 1)
