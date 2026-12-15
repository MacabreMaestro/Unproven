extends Node3D
## Performance Benchmark: ~1000 rigid cubes simulated by the C++ Jolt core (UnpPhysicsWorld),
## rendered with MultiMeshes whose transform buffers are filled by C++ in one call per frame.
##
## Keys: Esc → main menu.
## Automated: `godot --path project res://scenes/benchmark/performance_benchmark.tscn -- --smoke-test`
## runs SMOKE_FRAMES physics frames, checks no cube fell through the ground, prints
## "SMOKE TEST PASS ..." with timing stats and exits 0 (1 on failure).

const GRID := Vector3i(10, 10, 10)        # 1000 cubes
const SPACING := 1.35
const DROP_HEIGHT := 2.5
const HALF_EXTENT := 0.5
const SMOKE_FRAMES := 600
const ORBIT_SPEED := 0.06                 # radians / second
const MATERIAL_COLORS := [Color(0.55, 0.6, 0.68), Color(0.72, 0.5, 0.32), Color(0.32, 0.4, 0.5)]

@onready var world: UnpPhysicsWorld = $UnpPhysicsWorld
@onready var camera: Camera3D = $Camera3D
@onready var hud: Label = %Hud

var _groups: Array[Dictionary] = []      # { "multimesh": MultiMesh, "ids": PackedInt64Array }
var _frames := 0
var _elapsed := 0.0
var _orbit := 0.6
var _step_ms_sum := 0.0
var _step_ms_max := 0.0
var _smoke_test := false


func _ready() -> void:
	Game.set_state(Game.State.IN_GAME)
	_smoke_test = "--smoke-test" in OS.get_cmdline_user_args()
	world.create_ground(Vector3(80, 1, 80))
	_make_groups()
	_spawn_cubes()
	_place_camera()


func _make_groups() -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE * HALF_EXTENT * 2.0
	for color: Color in MATERIAL_COLORS:
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.roughness = 0.55
		material.metallic = 0.35
		var mesh := box.duplicate() as BoxMesh
		mesh.material = material
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = mesh
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = multimesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(instance)
		_groups.append({"multimesh": multimesh, "ids": PackedInt64Array()})


func _spawn_cubes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337   # deterministic: runs are comparable
	var offset := Vector3(GRID.x - 1, 0, GRID.z - 1) * SPACING * 0.5
	# Packed arrays are value types in GDScript: collect in Arrays, then convert and store.
	var id_lists: Array[Array] = []
	for group in _groups:
		id_lists.append([])
	var index := 0
	for y in GRID.y:
		for z in GRID.z:
			for x in GRID.x:
				var jitter := Vector3(rng.randf_range(-0.2, 0.2), 0, rng.randf_range(-0.2, 0.2))
				var pos := Vector3(x, 0, z) * SPACING - offset + jitter + Vector3(0, DROP_HEIGHT + y * SPACING, 0)
				var axis := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
				var rot := Quaternion(axis.normalized() if axis.length() > 0.01 else Vector3.UP, rng.randf_range(0, TAU))
				var id := world.spawn_box(pos, Vector3.ONE * HALF_EXTENT, rot)
				id_lists[index % id_lists.size()].append(id)
				index += 1
	for i in _groups.size():
		_groups[i].ids = PackedInt64Array(id_lists[i])
	_sync()


func _place_camera() -> void:
	var radius := 26.0
	camera.look_at_from_position(Vector3(sin(_orbit) * radius, 13.0, cos(_orbit) * radius), Vector3(0, 3.0, 0))


func _sync() -> void:
	for group in _groups:
		world.sync_multimesh(group.multimesh, group.ids)


func _process(delta: float) -> void:
	_elapsed += delta
	_orbit += ORBIT_SPEED * delta
	_place_camera()
	_sync()
	var frames := maxi(_frames, 1)
	hud.text = "PERFORMANCE BENCHMARK\n%d FPS   ·   Frame %.1f ms\nPhysics step %.2f ms  (avg %.2f, max %.2f)\nBodies %d   ·   Active %d\nQuality %s   ·   Esc: Back to menu" % [
		Engine.get_frames_per_second(), delta * 1000.0,
		world.get_last_step_ms(), _step_ms_sum / frames, _step_ms_max,
		world.get_body_count(), world.get_active_body_count(),
		str(Settings.get_value("graphics", "quality")).capitalize()]


func _physics_process(_delta: float) -> void:
	# Runs after UnpPhysicsWorld's own _physics_process (child first), so this frame's step is timed.
	_frames += 1
	var step_ms := world.get_last_step_ms()
	_step_ms_sum += step_ms
	_step_ms_max = maxf(_step_ms_max, step_ms)
	if _smoke_test and _frames == SMOKE_FRAMES:
		_finish_smoke_test()


func _finish_smoke_test() -> void:
	var lowest := INF
	var tracked := 0
	for group in _groups:
		var ids: PackedInt64Array = group.ids
		tracked += ids.size()
		for id in ids:
			lowest = minf(lowest, world.get_body_transform(id).origin.y)
	var cubes := GRID.x * GRID.y * GRID.z
	var ok := tracked == cubes and lowest > -0.1 and world.get_body_count() == cubes + 1
	print("SMOKE TEST %s (bodies=%d, active=%d, lowest y=%.3f, step avg %.2f ms max %.2f ms)" % [
		"PASS" if ok else "FAIL", world.get_body_count(), world.get_active_body_count(), lowest,
		_step_ms_sum / _frames, _step_ms_max])
	get_tree().quit(0 if ok else 1)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause"):
		get_viewport().set_input_as_handled()
		Game.goto_main_menu()
