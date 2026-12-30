extends Node
## Global game flow: which screen is active, scene transitions (fade), loading screen,
## pause, debug overlay. Never simulation: that lives in C++ (src/core).

signal state_changed(old_state: State, new_state: State)
## An invitation was accepted while a world is open: it should ask before it is left for Game.next.
signal wanted_elsewhere

enum State { BOOT, MAIN_MENU, LOADING, IN_GAME, PAUSED }

# Autoloads preload helpers instead of relying on class_name (robust before the editor's class cache exists).
const _InputActions := preload("res://scripts/core/input_actions.gd")
const _PerformanceOverlay := preload("res://scripts/ui/performance_overlay.gd")
# These use class_name scripts themselves, so they are loaded on first use.
const _SAVE_SYSTEM := "res://scripts/game/save_system.gd"
const _WORLD_DRAFT := "res://scripts/game/world_draft.gd"
const _WORLD_LOADING := "res://scripts/game/world_loading.gd"
const _LOADING_SCREEN := "res://scenes/loading/loading_screen.gd"
const _NATION_PAGE := "res://scenes/loading/nation_page.gd"

const PICTURES := "user://pictures"   # shared with photo mode
const SCENE_MAIN_MENU := "res://scenes/menus/main_menu.tscn"
const SCENE_SETTINGS := "res://scenes/menus/settings_menu.tscn"
const SCENE_ABOUT := "res://scenes/menus/about_page.tscn"
const SCENE_NEW_WORLD := "res://scenes/menus/new_world_page.tscn"
const SCENE_MAP_EDITOR := "res://scenes/menus/map_editor_page.tscn"
const SCENE_LOAD_GAME := "res://scenes/menus/load_game_page.tscn"
const SCENE_MULTIPLAYER := "res://scenes/menus/multiplayer_page.tscn"
const SCENE_PLAY := "res://scenes/menus/play_page.tscn"
const SCENE_JOIN := "res://scenes/menus/join_page.tscn"
const SCENE_BENCHMARK := "res://scenes/benchmark/performance_benchmark.tscn"
const SCENE_WORLD := "res://scenes/world/world.tscn"
const FADE_SECONDS := 0.25
const MAX_LOADING_MS := 90000
const MIN_LOADING_MS := 900     # so the loading screen never just flickers
const SMOOTH_FRAMES := 8        # in a row, before a scene counts as ready to be seen

var state: State = State.BOOT
## Shown once by the main menu.
var menu_message := ""
## Where to go once the running world is left: {"lobby": id} to join, or {"slot", "host": options} to
## host a saved world. See go_next().
var next := {}
## The saved world the Load page asked to host: the Multiplayer page opens its Host tab with it.
var host_slot := ""

## The New World page's settings and map. Kept for the whole session, so leaving the page (or
## opening the map editor) never loses them. A WorldDraft, made on first use.
var world_draft: RefCounted:
	get:
		if world_draft == null:
			world_draft = load(_WORLD_DRAFT).new()
		return world_draft

# What the world scene should open: { "slot": String, "autosave": String ("" = the save itself),
# "host": Net options, to open it to others at once, "new": true right after it was made }, or
# { "shared": true } for the world of a host. Empty = a throwaway world (dev runs).
var _session := {}
var _fade: ColorRect
var _overlay: CanvasLayer
var _notice: Label
var _notice_tween: Tween
var _screenshot_task := -1   # -2 while the picture is being read back
var _loading: Control         # LoadingScreen, while something loads
var _loading_step := &""      # what the main thread is doing for it
var _work_step := &""         # ... and what the worker is doing
var _prepared: RefCounted     # WorldLoading, for the world scene
var _choosing := false        # until the player has a nation in the world that is loading (_ask_for_nation)
var _nation := 0              # ... the one chosen just now
var _page: Control            # NationPage, while it is on show
var _performance: Control   # PerformanceOverlay: F1 numbers, F2 graphs
var _transitioning: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps fades/overlay alive while the tree is paused
	_build_overlay()
	_show_performance(bool(Settings.get_value("interface", "show_debug_overlay")), false)
	Settings.changed.connect(_on_setting_changed)
	Net.changed.connect(func() -> void:
		if state == State.PAUSED:
			get_tree().paused = not Net.has_company())
	SteamService.join_asked.connect(_on_join_asked)
	_handle_screenshot_arg()
	if not "--default-settings" in OS.get_cmdline_user_args() and not DedicatedServer.is_one():   # not in tests
		SaveSystem.tidy()
		Storage.tidy(VehicleLibrary.root)
		Storage.tidy(MapLibrary.root)
		DedicatedServer.tidy()


func _on_setting_changed(section: String, key: String, value: Variant) -> void:
	if section == "interface" and key == "show_debug_overlay":
		_show_performance(bool(value), false)


## F1 (saved, "show_debug_overlay"): the numbers; F2: graphs and breakdown as well.
func _show_performance(numbers: bool, graphs: bool) -> void:
	_performance.set(&"level", 2 if graphs else (1 if numbers else 0))


# --------------------------------------------------------------- state

func set_state(new_state: State) -> void:
	if new_state == state:
		return
	var old_state := state
	state = new_state
	Settings.set_in_menu(state == State.MAIN_MENU)
	Settings.set_paused(state == State.PAUSED)
	state_changed.emit(old_state, new_state)


func is_transitioning() -> bool:
	return _transitioning


# --------------------------------------------------------------- navigation

## `why`: what the menu says when it opens, if something went wrong.
func goto_main_menu(why := "") -> void:
	menu_message = why
	get_tree().paused = false
	change_scene(SCENE_MAIN_MENU)


func open_settings() -> void:
	change_scene(SCENE_SETTINGS)


func open_about() -> void:
	change_scene(SCENE_ABOUT)


## Only from the main menu: it replaces the current scene, which would end a running world.
func open_benchmark() -> void:
	if state != State.MAIN_MENU:
		push_warning("The benchmark only runs from the main menu.")
		return
	load_with_loading_screen(SCENE_BENCHMARK, State.IN_GAME)


## From the benchmark's results: once more.
func open_benchmark_again() -> void:
	load_with_loading_screen(SCENE_BENCHMARK, State.IN_GAME)


## The page that starts a world: Quick Start, New World or Join.
func open_play() -> void:
	get_tree().paused = false
	change_scene(SCENE_PLAY)


func open_new_world() -> void:
	change_scene(SCENE_NEW_WORLD)


## Browse the servers of friends and public ones; with Game.next = {"lobby": id} it joins that one.
func open_join() -> void:
	get_tree().paused = false
	change_scene(SCENE_JOIN)


## The Multiplayer page's Host tab, with this saved world chosen.
func open_host(slot: String) -> void:
	host_slot = slot
	open_multiplayer()


func open_map_editor() -> void:
	change_scene(SCENE_MAP_EDITOR)


func open_multiplayer() -> void:
	get_tree().paused = false
	change_scene(SCENE_MULTIPLAYER)


## Does what `next` says. The running world, if any, has been dealt with.
func go_next() -> void:
	if next.has("slot"):
		var then := next
		next = {}
		get_tree().paused = false
		play_slot(then.slot, "", then.host)
	else:
		open_join()   # the page joins


## The player accepted an invitation, or chose "Join Game" on a friend.
func _on_join_asked(lobby: int) -> void:
	while _transitioning or state in [State.BOOT, State.LOADING]:
		await get_tree().process_frame
	if lobby == SteamService.lobby or Net.is_joining():
		return
	next = {"lobby": lobby}
	if state in [State.IN_GAME, State.PAUSED]:
		wanted_elsewhere.emit()
	else:
		open_join()


func open_load_game() -> void:
	get_tree().paused = false
	change_scene(SCENE_LOAD_GAME)


## Plays a saved world (a new world is saved before it's played, so this is the only way in),
## optionally from one of its autosaves. `host`: opens it to others as soon as it runs (Net options).
func play_slot(slot: String, autosave := "", host := {}) -> void:
	if slot.is_empty():
		push_error("play_slot: no slot given.")
		return
	load(_SAVE_SYSTEM).touch(slot)
	_session = {"slot": slot, "autosave": autosave, "host": host}
	load_with_loading_screen(SCENE_WORLD, State.IN_GAME)


## Plays a world made on the New World page. If the player goes back instead of choosing a nation,
## it is deleted again and the page is as they left it.
func play_new(slot: String) -> void:
	_session = {"slot": slot, "new": true}
	load_with_loading_screen(SCENE_WORLD, State.IN_GAME)


## Plays the world another player hosts, once Net.join() has fetched it.
func play_shared() -> void:
	if not Net.beside_server and SteamService.lobby != 0:   # Continue can join it again
		var about := SteamService.lobby_details(SteamService.lobby)
		Settings.set_value("multiplayer", "last_joined_lobby", SteamService.lobby)
		Settings.set_value("multiplayer", "last_joined_name", str(about.get("name", "")) if not str(about.get("name", "")).is_empty() else str(about.get("world", "")))
		Settings.set_value("multiplayer", "last_joined_time", Storage.now())
	_session = {"shared": true}
	load_with_loading_screen(SCENE_WORLD, State.IN_GAME)


## Plays the most recently played world. Returns false (and stays put) if there is none.
func continue_game() -> bool:
	var slot: String = load(_SAVE_SYSTEM).latest_slot()
	if slot.is_empty():
		push_warning("No save to continue.")
		return false
	play_slot(slot)
	return true


## Called once by the world scene; returns the session and clears it.
## Empty when the world scene was started directly (editor F6, --goto=play): the world then
## makes a throwaway default world, which is saved to a new slot only if you save it.
func take_session() -> Dictionary:
	var session := _session
	_session = {}
	return session


## The WorldLoading made behind the loading screen, or null if the world scene was started directly.
func take_prepared() -> RefCounted:
	var prepared := _prepared
	_prepared = null
	return prepared


func _exit_tree() -> void:
	MapDetails.clear()   # its worker and mesh must be gone before the engine is


func quit_game() -> void:
	Settings.save()
	get_tree().quit()


## Opens a scene that takes a while behind the loading screen. It covers everything until the scene
## is ready to be used: loaded, set up (is_loaded(), if it has that) and running smoothly. A scene
## can tell the screen how far it is with loading_step() and report_loading(screen).
## A player who has no nation yet in the world that opens is asked for one meanwhile (NationPage):
## then this is over once both are done.
func load_with_loading_screen(path: String, state_after: State = State.IN_GAME) -> void:
	if _transitioning:
		return
	_transitioning = true
	Settings.refresh_frame_limit()
	set_state(State.LOADING)
	var began := Time.get_ticks_msec()
	_loading = load(_LOADING_SCREEN).new()
	_overlay.add_child(_loading)
	_overlay.move_child(_loading, 0)   # the performance numbers stay on top
	var work: RefCounted = null
	var task := -1
	if path == SCENE_WORLD:
		work = load(_WORLD_LOADING).new(take_session(), _begin_work)
		_loading.plan("world %d" % (0 if work.slot.is_empty() and not work.shared else 1), work.STEPS)
		task = WorkerThreadPool.add_task(work.work, true, "Prepare world")
		_ask_for_nation(work)
	else:
		_loading.plan(path.get_file(), [[&"scene", "Loading models and materials", 1.0], [&"opening", "Setting up", 0.5]])
	_loading.begin(&"scene")
	ResourceLoader.load_threaded_request(path, "PackedScene", true)
	await _loading.fade(1.0)
	get_tree().unload_current_scene()

	var progress := []
	while ResourceLoader.load_threaded_get_status(path, progress) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_loading.set_part(&"scene", progress[0])
		await get_tree().process_frame
	var scene := ResourceLoader.load_threaded_get(path) as PackedScene
	_loading.end(&"scene")
	while task >= 0 and not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	if task >= 0:
		WorkerThreadPool.wait_for_task_completion(task)
	var problem := "" if scene else "%s could not be loaded." % path.get_file()
	if work and problem.is_empty():
		problem = work.error
	if not problem.is_empty():
		_choosing = false
		await _give_up_loading(problem)
		return
	if _page and _page.has_meta(&"left"):
		await _leave_loading(work, null)
		return

	_prepared = work
	loading_step(&"opening")
	await get_tree().process_frame
	if not _choosing:
		set_state(state_after)
	get_tree().change_scene_to_packed(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	var opened := get_tree().current_scene
	var give_up := began + MAX_LOADING_MS
	while is_instance_valid(opened) and opened.has_method(&"is_loaded") and not opened.is_loaded() and Time.get_ticks_msec() < give_up:
		if opened.has_method(&"report_loading"):
			opened.report_loading(_loading)
		await get_tree().process_frame
	loading_step(&"character")
	await _until_smooth()
	while Time.get_ticks_msec() < began + MIN_LOADING_MS:
		await get_tree().process_frame
	loading_step(&"")
	await _loading.complete()
	while _choosing and not (is_instance_valid(opened) and opened.has_method(&"has_failed") and opened.has_failed()):
		await get_tree().process_frame
	_choosing = false
	if _page and _page.has_meta(&"left"):
		await _leave_loading(work, opened)
		return
	if work and is_instance_valid(opened) and not opened.has_failed():
		if _nation > 0:
			opened.join_nation(_nation)
		if work.is_new:
			world_draft.start_next_world()
			world_draft.map_shown = false
	set_state(state_after)
	await _close_loading()


## Whether the player is still choosing a nation for the world that is loading.
func is_choosing() -> bool:
	return _choosing


## Shows the NationPage over the loading screen as soon as the nations of the world are known, if
## the player has none there yet. The world goes on loading behind it.
func _ask_for_nation(work: RefCounted) -> void:
	_choosing = true
	_nation = 0
	while _choosing and not work.choice_known and work.error.is_empty():
		await get_tree().process_frame
	if not _choosing or work.nations.is_empty():
		_choosing = false
		return
	var page: Control = load(_NATION_PAGE).new(work.nations, work.with_start)
	_page = page
	page.modulate.a = 0.0
	_overlay.add_child(page)
	_overlay.move_child(page, 1)   # over the loading screen
	page.chosen.connect(func(nation: int) -> void:
		_nation = nation
		page.set_busy("")
		_choosing = false
		_drop_page())
	page.left.connect(func() -> void:   # as soon as what is running allows it
		page.set_busy("Leaving…")
		page.set_meta(&"left", true)
		_choosing = false)
	page.create_tween().tween_property(page, "modulate:a", 1.0, FADE_SECONDS)
	while _choosing and is_instance_valid(page) and _loading:
		page.set_progress("The world is ready" if _loading.is_complete() else "Loading the world: %d%%" % _loading.percent())
		await get_tree().process_frame


## Uncovers the loading screen or, if that is gone, the world.
func _drop_page() -> void:
	if _page == null:
		return
	var page := _page
	_page = null
	var tween := page.create_tween()
	tween.tween_property(page, "modulate:a", 0.0, FADE_SECONDS)
	tween.tween_callback(page.queue_free)


## Back on the first of the nation pages: out of the world, to where the player came from.
func _leave_loading(work: RefCounted, opened: Node) -> void:
	var slot: String = work.slot
	if work.shared:
		slot = str(opened.slot) if is_instance_valid(opened) else ""
		await Net.leave()
		load(_SAVE_SYSTEM).drop_spare(slot)
	elif work.is_new:
		load(_SAVE_SYSTEM).discard_new(slot)
	_prepared = null
	get_tree().change_scene_to_file(SCENE_JOIN if work.shared else SCENE_NEW_WORLD if work.is_new else SCENE_LOAD_GAME)
	await get_tree().process_frame
	await get_tree().process_frame
	_drop_page()
	await _close_loading()


## The scene that is opening has got to this step (see LoadingScreen.plan); "" = the last is over.
func loading_step(id: StringName) -> void:
	if _loading == null:
		return
	if not _loading_step.is_empty():
		_loading.end(_loading_step)
	_loading_step = id
	if not id.is_empty():
		_loading.begin(id)


func _begin_work(id: StringName) -> void:
	if not _work_step.is_empty():
		_loading.end(_work_step)
	_work_step = id
	if not id.is_empty():
		_loading.begin(id)


## The first pictures of a new scene take longer, as the graphics card gets to know it.
func _until_smooth() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var give_up := Time.get_ticks_msec() + 3000
	var smooth := 0
	var last := Time.get_ticks_msec()
	while smooth < SMOOTH_FRAMES and Time.get_ticks_msec() < give_up:
		await RenderingServer.frame_post_draw
		smooth = smooth + 1 if Time.get_ticks_msec() - last < 50 else 0
		last = Time.get_ticks_msec()


func _give_up_loading(why: String) -> void:
	push_error(why)
	menu_message = why
	get_tree().change_scene_to_file(SCENE_MAIN_MENU)
	await get_tree().process_frame
	await _close_loading()


func _close_loading() -> void:
	_drop_page()   # if something went wrong meanwhile
	await _loading.fade(0.0)
	_loading.queue_free()
	_loading = null
	_loading_step = &""
	_work_step = &""
	_transitioning = false
	Settings.refresh_frame_limit()


## Fade out → swap scene → fade in. `target` is a path or a PackedScene.
## Safe to call from anywhere; ignored while another transition runs.
func change_scene(target: Variant) -> void:
	if _transitioning:
		return
	_transitioning = true
	Settings.refresh_frame_limit()
	await _fade_to(1.0)
	var err: Error
	if target is PackedScene:
		err = get_tree().change_scene_to_packed(target)
	else:
		err = get_tree().change_scene_to_file(str(target))
	if err != OK:
		push_error("change_scene failed for %s (error %d)" % [target, err])
	await get_tree().process_frame
	await get_tree().process_frame
	await _fade_to(0.0)
	_transitioning = false
	Settings.refresh_frame_limit()


func _fade_to(alpha: float) -> void:
	_fade.mouse_filter = Control.MOUSE_FILTER_STOP if alpha > 0.0 else Control.MOUSE_FILTER_IGNORE
	var tween := create_tween()
	tween.tween_property(_fade, "color:a", alpha, FADE_SECONDS)
	await tween.finished


# --------------------------------------------------------------- pause / input

func toggle_pause() -> void:
	match state:
		State.IN_GAME:
			set_state(State.PAUSED)
			get_tree().paused = not Net.has_company()   # a shared world goes on
		State.PAUSED:
			set_state(State.IN_GAME)
			get_tree().paused = false
	# The world's PauseMenu listens to state_changed and shows itself.


## F12 anywhere (photo mode takes its own pictures, without its panel): the whole window as it is.
func _input(event: InputEvent) -> void:
	if _InputActions.triggered(event, &"photo_capture") and not _in_photo_mode():
		get_viewport().set_input_as_handled()
		_take_screenshot()


func _in_photo_mode() -> bool:
	var world := get_tree().current_scene
	var photo: Node = world.get_node_or_null(^"PhotoMode") if world else null
	return photo != null and bool(photo.get(&"active"))


func _take_screenshot() -> void:
	if _screenshot_task >= 0:
		return
	_screenshot_task = -2   # taking it
	Sounds.interface("ui_shutter")
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		_screenshot_task = -1
		_show_notice("The screenshot could not be taken")
		return
	DirAccess.make_dir_recursive_absolute(PICTURES)
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-")
	var path := PICTURES.path_join("%s.png" % stamp)
	var n := 2
	while FileAccess.file_exists(path):
		path = PICTURES.path_join("%s (%d).png" % [stamp, n])
		n += 1
	var result := [OK]
	_screenshot_task = WorkerThreadPool.add_task(func() -> void:   # compressing takes a moment
		image.convert(Image.FORMAT_RGB8)
		result[0] = image.save_png(path), false, "Save screenshot")
	while not WorkerThreadPool.is_task_completed(_screenshot_task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(_screenshot_task)
	_screenshot_task = -1
	_show_notice("Screenshot saved" if result[0] == OK else "The screenshot could not be saved (%s)" % error_string(result[0]))


## A short line at the bottom of the screen, over everything.
func _show_notice(text: String) -> void:
	if _notice == null:
		_notice = Label.new()
		_notice.theme_type_variation = &"Body"
		_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_notice.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
		_notice.add_theme_constant_override(&"shadow_offset_y", 2)
		_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
		_notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_notice.position.y -= 64.0
		_overlay.add_child(_notice)
	_notice.text = text
	_notice.modulate.a = 1.0
	if _notice_tween:
		_notice_tween.kill()
	_notice_tween = create_tween()
	_notice_tween.tween_interval(1.6)
	_notice_tween.tween_property(_notice, ^"modulate:a", 0.0, 0.5)


func _unhandled_input(event: InputEvent) -> void:
	if _transitioning:
		return
	if _InputActions.triggered(event, &"toggle_performance"):
		Settings.set_value("interface", "show_debug_overlay", int(_performance.get(&"level")) == 0)
		get_viewport().set_input_as_handled()
	elif _InputActions.triggered(event, &"toggle_performance_graphs"):
		_show_performance(bool(Settings.get_value("interface", "show_debug_overlay")), int(_performance.get(&"level")) != 2)
		get_viewport().set_input_as_handled()
	elif state in [State.IN_GAME, State.PAUSED] and (_InputActions.triggered(event, &"pause") or _InputActions.is_escape(event)):
		toggle_pause()
		get_viewport().set_input_as_handled()


# --------------------------------------------------------------- overlay (fade + debug)

func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	_overlay = layer
	layer.name = "GameOverlay"
	layer.layer = 100
	add_child(layer)

	_fade = ColorRect.new()
	_fade.name = "Fade"
	_fade.color = Color(UI.palette.background.darkened(0.6), 0.0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)

	_performance = _PerformanceOverlay.new()
	layer.add_child(_performance)


# --------------------------------------------------------------- dev tools

## `godot --path project -- --screenshot=C:/path/shot.png [--goto=settings|about|benchmark|new_world|map_editor|load|multiplayer|play]`
## saves a PNG after ~3 s (after navigating, if --goto is given), then quits. --goto alone only navigates:
## `unproven --headless -- --goto=play --smoke-test --default-settings` runs the world test in a built game.
func _handle_screenshot_arg() -> void:
	var shot_path := ""
	var goto := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshot="):
			shot_path = arg.trim_prefix("--screenshot=")
		elif arg.begins_with("--goto="):
			goto = arg.trim_prefix("--goto=")
	if shot_path.is_empty() and goto.is_empty():
		return
	if not goto.is_empty():
		await get_tree().create_timer(1.5).timeout
		match goto:
			"settings": open_settings()
			"about": open_about()
			"benchmark": open_benchmark()
			"new_world": open_new_world()
			"map_editor": open_map_editor()
			"load": open_load_game()
			"multiplayer": open_multiplayer()
			"play": load_with_loading_screen(SCENE_WORLD, State.IN_GAME)
		if shot_path.is_empty():
			return
		await get_tree().create_timer(4.0 if goto in ["benchmark", "play"] else 1.0).timeout
	await get_tree().create_timer(3.0).timeout
	await RenderingServer.frame_post_draw
	var err := get_viewport().get_texture().get_image().save_png(shot_path)
	print("[screenshot] %s -> %s" % [shot_path, error_string(err)])
	get_tree().quit(0 if err == OK else 1)
