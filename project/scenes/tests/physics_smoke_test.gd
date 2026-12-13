extends Node3D
## Visual + automated smoke test for the C++ Jolt world.
## Per-frame syncing from GDScript is fine for a test. Real rendering sync moves to C++ later.

@onready var world: BGPhysicsWorld = $BGPhysicsWorld

var _ids: Array[int] = []
var _meshes: Array[MeshInstance3D] = []
var _frames := 0


func _ready() -> void:
	$Camera3D.look_at_from_position(Vector3(0, 6, 14), Vector3(0, 2, 0))
	$Sun.rotation_degrees = Vector3(-50, 30, 0)

	world.create_ground(Vector3(50, 1, 50))
	for i in 10:
		var id := world.spawn_box(Vector3(randf_range(-0.2, 0.2), 2.0 + i * 1.5, 0), Vector3(0.5, 0.5, 0.5))
		_ids.append(id)
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		mesh.mesh = box
		add_child(mesh)
		_meshes.append(mesh)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause"):   # Esc → back to the menu (test scene has no pause menu)
		get_viewport().set_input_as_handled()
		Game.goto_main_menu()


func _process(_delta: float) -> void:
	for i in _ids.size():
		_meshes[i].global_transform = world.get_body_transform(_ids[i])


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _frames == 300 and "--smoke-test" in OS.get_cmdline_user_args():
		var y := world.get_body_transform(_ids[0]).origin.y
		var ok := y > 0.3 and y < 0.7
		print("SMOKE TEST %s (bottom box y=%.3f, bodies=%d)" % ["PASS" if ok else "FAIL", y, world.get_body_count()])
		get_tree().quit(0 if ok else 1)
