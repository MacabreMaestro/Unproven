extends Node
## First scene. Verifies the C++ extension loaded and matches the project version,
## then hands off to the main menu.


func _ready() -> void:
	if not ClassDB.class_exists("SWPhysicsWorld"):
		push_error("stormwright GDExtension not loaded. Build the C++ first (tools/build.ps1).")
		get_tree().quit(1)
		return

	var native := GameInfo.native_info()
	if native.get("core_version", "") != GameInfo.version():
		push_warning("Version mismatch: project %s vs C++ core %s. Keep CMakeLists.txt project(VERSION) and Project Settings version in sync."
			% [GameInfo.version(), native.get("core_version", "?")])

	print("[boot] %s %s" % [GameInfo.title(), GameInfo.version_string()])
	Game.goto_main_menu()
