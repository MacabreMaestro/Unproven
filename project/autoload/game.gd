extends Node
## Global game flow. Owns *which screen is active*, never simulation.

enum State { BOOT, MAIN_MENU, LOADING, IN_GAME, PAUSED }

const SCENE_MAIN_MENU := "res://scenes/menus/main_menu.tscn"
const SCENE_WORLD := "res://scenes/world/world.tscn"   # created in a later project
const SCENE_PHYSICS_TEST := "res://scenes/tests/physics_smoke_test.tscn"

var state: State = State.BOOT


func goto_main_menu() -> void:
	state = State.MAIN_MENU
	get_tree().change_scene_to_file.call_deferred(SCENE_MAIN_MENU)


func start_new_game() -> void:
	if not ResourceLoader.exists(SCENE_WORLD):
		push_warning("world.tscn doesn't exist yet (comes with the world-gen project).")
		return
	state = State.LOADING
	get_tree().change_scene_to_file.call_deferred(SCENE_WORLD)


func open_physics_test() -> void:
	state = State.IN_GAME
	get_tree().change_scene_to_file.call_deferred(SCENE_PHYSICS_TEST)
