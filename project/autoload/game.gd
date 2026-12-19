extends Node
## Global game flow: which screen is active, scene transitions (fade), loading screen,
## pause, debug overlay. Never simulation: that lives in C++ (src/core).

signal state_changed(old_state: State, new_state: State)

enum State { BOOT, MAIN_MENU, LOADING, IN_GAME, PAUSED }

# Autoloads preload helpers instead of relying on class_name (robust before the editor's class cache exists).
const _InputActions := preload("res://scripts/core/input_actions.gd")
const _PerformanceOverlay := preload("res://scripts/ui/performance_overlay.gd")
# These use class_name scripts themselves, so they are loaded on first use.
const _SAVE_SYSTEM := "res://scripts/game/save_system.gd"
const _WORLD_DRAFT := "res://scripts/game/world_draft.gd"

const SCENE_MAIN_MENU := "res://scenes/menus/main_menu.tscn"
const SCENE_SETTINGS := "res://scenes/menus/settings_menu.tscn"
const SCENE_ABOUT := "res://scenes/menus/about_page.tscn"
const SCENE_NEW_WORLD := "res://scenes/menus/new_world_page.tscn"
const SCENE_MAP_EDITOR := "res://scenes/menus/map_editor_page.tscn"
const SCENE_LOAD_GAME := "res://scenes/menus/load_game_page.tscn"
const SCENE_JOIN := "res://scenes/menus/join_page.tscn"
const SCENE_LOADING := "res://scenes/loading/loading_screen.tscn"
const SCENE_BENCHMARK := "res://scenes/benchmark/performance_benchmark.tscn"
const SCENE_WORLD := "res://scenes/world/world.tscn"
const FADE_SECONDS := 0.25
const MAX_LOADING_MS := 60000

var state: State = State.BOOT
## Scene the loading screen is currently loading (read by loading_screen.gd).
var loading_target := ""

## Shown once by the main menu.
var menu_message := ""

## The New World page's settings and map. Kept for the whole session, so leaving the page (or
## opening the map editor) never loses them. A WorldDraft, made on first use.
var world_draft: RefCounted:
	get:
		if world_draft == null:
			world_draft = load(_WORLD_DRAFT).new()
		return world_draft

var _state_after_loading: State = State.IN_GAME
# What the world scene should open: { "slot": String, "autosave": String ("" = the save itself) }, or
# { "shared": true } for the world of a host. Empty = a throwaway world (dev runs).
var _session := {}
var _fade: ColorRect
var _fade_label: Label
var _performance: Control   # PerformanceOverlay: F1 numbers, F2 graphs
var _transitioning: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps fades/overlay alive while the tree is paused
	_build_overlay()
	_show_performance(bool(Settings.get_value("interface", "show_debug_overlay")), false)
	Settings.changed.connect(_on_setting_changed)
	Net.changed.connect(func() -> void:
		if state == State.PAUSED:
			get_tree().paused = not Net.is_online())
	_handle_screenshot_arg()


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


func open_new_world() -> void:
	change_scene(SCENE_NEW_WORLD)


func open_map_editor() -> void:
	change_scene(SCENE_MAP_EDITOR)


func open_join() -> void:
	change_scene(SCENE_JOIN)


func open_load_game() -> void:
	get_tree().paused = false
	change_scene(SCENE_LOAD_GAME)


## Plays a saved world (a new world is saved before it's played, so this is the only way in),
## optionally from one of its autosaves.
func play_slot(slot: String, autosave := "") -> void:
	if slot.is_empty():
		push_error("play_slot: no slot given.")
		return
	load(_SAVE_SYSTEM).touch(slot)
	_session = {"slot": slot, "autosave": autosave}
	load_with_loading_screen(SCENE_WORLD, State.IN_GAME)


## Plays the world another player hosts, once Net.join() has fetched it.
func play_shared() -> void:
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


func _exit_tree() -> void:
	MapDetails.clear()   # its worker and mesh must be gone before the engine is


func quit_game() -> void:
	Settings.save()
	get_tree().quit()


## Fade to the loading screen, which loads `path` on a background thread and calls finish_loading().
func load_with_loading_screen(path: String, state_after: State = State.IN_GAME) -> void:
	loading_target = path
	_state_after_loading = state_after
	set_state(State.LOADING)
	change_scene(SCENE_LOADING)


## Called by the loading screen once the target PackedScene is ready.
func finish_loading(scene: PackedScene) -> void:
	loading_target = ""
	set_state(_state_after_loading)
	change_scene(scene)


## Fade out → swap scene → fade in. `target` is a path or a PackedScene.
## Safe to call from anywhere; ignored while another transition runs.
func change_scene(target: Variant) -> void:
	if _transitioning:
		return
	_transitioning = true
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
	await _wait_until_loaded(get_tree().current_scene)
	await _fade_to(0.0)
	_transitioning = false


## A scene that goes on loading after it opened says so with is_loaded(). It stays covered until
## then (or until something is clearly wrong).
func _wait_until_loaded(scene: Node) -> void:
	if scene == null or not scene.has_method(&"is_loaded"):
		return
	var give_up := Time.get_ticks_msec() + MAX_LOADING_MS
	while is_instance_valid(scene) and not scene.is_loaded() and Time.get_ticks_msec() < give_up:
		_fade_label.visible = true
		await get_tree().process_frame
	_fade_label.visible = false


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
			get_tree().paused = not Net.is_online()   # a shared world goes on
		State.PAUSED:
			set_state(State.IN_GAME)
			get_tree().paused = false
	# The world's PauseMenu listens to state_changed and shows itself.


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
	layer.name = "GameOverlay"
	layer.layer = 100
	add_child(layer)

	_fade = ColorRect.new()
	_fade.name = "Fade"
	_fade.color = Color(UI.palette.background.darkened(0.6), 0.0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)
	_fade_label = Label.new()
	_fade_label.text = "Preparing the world"
	_fade_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_fade_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_fade_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade_label.visible = false
	_fade.add_child(_fade_label)

	_performance = _PerformanceOverlay.new()
	layer.add_child(_performance)


# --------------------------------------------------------------- dev tools

## `godot --path project -- --screenshot=C:/path/shot.png [--goto=settings|about|benchmark|new_world|map_editor|load|join|play]`
## saves a PNG after ~3 s (after navigating, if --goto is given), then quits.
func _handle_screenshot_arg() -> void:
	var shot_path := ""
	var goto := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshot="):
			shot_path = arg.trim_prefix("--screenshot=")
		elif arg.begins_with("--goto="):
			goto = arg.trim_prefix("--goto=")
	if shot_path.is_empty():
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
			"join": open_join()
			"play": load_with_loading_screen(SCENE_WORLD, State.IN_GAME)
		await get_tree().create_timer(4.0 if goto in ["benchmark", "play"] else 1.0).timeout
	await get_tree().create_timer(3.0).timeout
	await RenderingServer.frame_post_draw
	var err := get_viewport().get_texture().get_image().save_png(shot_path)
	print("[screenshot] %s -> %s" % [shot_path, error_string(err)])
	get_tree().quit(0 if err == OK else 1)
