extends Node
## First scene. Verifies the C++ extension loaded, then hands off to the menu.


func _ready() -> void:
	if not ClassDB.class_exists("BGPhysicsWorld"):
		push_error("buildgame GDExtension not loaded. Build the C++ first (tools/build.ps1).")
		get_tree().quit(1)
		return
	Game.goto_main_menu()
