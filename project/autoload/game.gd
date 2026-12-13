extends Node
## Global game flow: which screen is active, scene transitions (fade), pause, debug overlay.
## Never simulation: that lives in C++ (src/core).

signal state_changed(old_state: State, new_state: State)

enum State { BOOT, MAIN_MENU, LOADING, IN_GAME, PAUSED }

# Autoloads preload helpers instead of relying on class_name (robust before the editor's class cache exists).
const _GameInfo := preload("res://scripts/core/game_info.gd")

const SCENE_MAIN_MENU := "res://scenes/menus/main_menu.tscn"
const SCENE_WORLD := "res://scenes/world/world.tscn"   # arrives with the world-gen milestone
const SCENE_PHYSICS_TEST := "res://scenes/tests/physics_smoke_test.tscn"
const FADE_SECONDS := 0.25

var state: State = State.BOOT

var _fade: ColorRect
var _debug_label: Label
var _transitioning: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # keeps fades/overlay alive while the tree is paused
	_build_overlay()
	_handle_screenshot_arg()


## Dev tool: `godot --path project -- --screenshot=C:/path/shot.png` saves a PNG after ~3 s, then quits.
func _handle_screenshot_arg() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshot="):
			var path := arg.trim_prefix("--screenshot=")
			await get_tree().create_timer(3.0).timeout
			await RenderingServer.frame_post_draw
			var err := get_viewport().get_texture().get_image().save_png(path)
			print("[screenshot] %s -> %s" % [path, error_string(err)])
			get_tree().quit(0 if err == OK else 1)
			return


# --------------------------------------------------------------- state

func set_state(new_state: State) -> void:
	if new_state == state:
		return
	var old_state := state
	state = new_state
	state_changed.emit(old_state, new_state)


func has_world_scene() -> bool:
	return ResourceLoader.exists(SCENE_WORLD)


# --------------------------------------------------------------- navigation

func goto_main_menu() -> void:
	get_tree().paused = false
	change_scene(SCENE_MAIN_MENU)


func start_new_game() -> void:
	if not has_world_scene():
		push_warning("world.tscn doesn't exist yet (comes with the world-gen milestone).")
		return
	set_state(State.LOADING)
	change_scene(SCENE_WORLD)


func open_physics_test() -> void:
	set_state(State.IN_GAME)
	change_scene(SCENE_PHYSICS_TEST)


func quit_game() -> void:
	Settings.save()
	get_tree().quit()


## Fade out → swap scene → fade in. Safe to call from anywhere; ignored mid-transition.
func change_scene(path: String) -> void:
	if _transitioning:
		return
	_transitioning = true
	await _fade_to(1.0)
	var err := get_tree().change_scene_to_file(path)
	if err != OK:
		push_error("change_scene failed for %s (error %d)" % [path, err])
	await get_tree().process_frame
	await get_tree().process_frame
	await _fade_to(0.0)
	_transitioning = false


func _fade_to(alpha: float) -> void:
	var tween := create_tween()
	tween.tween_property(_fade, "color:a", alpha, FADE_SECONDS)
	await tween.finished


# --------------------------------------------------------------- pause / input

func toggle_pause() -> void:
	match state:
		State.IN_GAME:
			set_state(State.PAUSED)
			get_tree().paused = true
		State.PAUSED:
			set_state(State.IN_GAME)
			get_tree().paused = false
	# A pause-menu overlay scene listens to state_changed (later milestone).


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_debug_overlay"):
		_debug_label.visible = not _debug_label.visible
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"pause"):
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
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)

	_debug_label = Label.new()
	_debug_label.name = "DebugOverlay"
	_debug_label.position = Vector2(12, 8)
	_debug_label.add_theme_font_size_override(&"font_size", 14)
	_debug_label.add_theme_color_override(&"font_outline_color", Color.BLACK)
	_debug_label.add_theme_constant_override(&"outline_size", 4)
	_debug_label.visible = false   # F3 toggles
	layer.add_child(_debug_label)


func _process(_delta: float) -> void:
	if _debug_label.visible:
		_debug_label.text = "FPS %d  |  state %s  |  %s" % [
			Engine.get_frames_per_second(), State.keys()[state], _GameInfo.version_string()]
