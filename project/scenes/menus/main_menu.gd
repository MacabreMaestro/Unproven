extends Control
## Stub main menu. Real menus (settings, load, credits) come later.


func _on_new_game_pressed() -> void:
	Game.start_new_game()


func _on_physics_test_pressed() -> void:
	Game.open_physics_test()


func _on_quit_pressed() -> void:
	get_tree().quit()
