class_name PerformanceBenchmark
extends Node3D
## Performance Benchmark: how well this computer runs Unproven, as one number. Multiplayer uses it
## to choose which computer hosts a world (Net.host_score).
##
## Two parts, each timed in a way that doesn't depend on the window, the frame rate limit or V-Sync:
##   Physics   1,000 cubes dropped in a pile by the C++ Jolt core (UnpPhysicsWorld), always the same
##             600 steps: the average time of a step.
##   Graphics  a hilly forest of 12,000 trees with shadows, ambient occlusion and glow, drawn at
##             1920 x 1080 into a picture of its own with fixed settings (not the player's): the
##             typical time the graphics card needs for a frame (the median, so a hiccup from
##             another program counts for little).
## Scores work as in SPEC or Geekbench: the reference machine's time divided by this one's, times
## 1000, so 2000 is twice as fast as the reference; the overall score is the geometric mean of the
## two. The reference machine is an AMD Ryzen 9 270 with an NVIDIA GeForce RTX 5070 Laptop GPU.
##
## The first time (no score saved, or one from an earlier version of the benchmark) it can't be
## left before it is done (the main menu asks for it); later Esc leaves.
## Automated: `godot --path project res://scenes/benchmark/performance_benchmark.tscn -- --smoke-test`
## runs the physics part, checks no cube fell through the ground, prints "SMOKE TEST PASS ..." with
## timing stats and exits 0 (1 on failure). Headless, there are no graphics to time.

const VERSION := 1                        # results of other versions are run again
const REFERENCE_STEP_MS := 2.17           # physics: the reference machine's average step
const REFERENCE_GPU_MS := 3.45            # graphics: its median frame
const GRID := Vector3i(10, 10, 10)        # 1000 cubes
const SPACING := 1.35
const DROP_HEIGHT := 2.5
const HALF_EXTENT := 0.5
const PHYSICS_STEPS := 600
const GRAPHICS_WARMUP := 1.5              # seconds before frames are timed: shaders are made then
const GRAPHICS_SECONDS := 10.0
const PICTURE := Vector2i(1920, 1080)
const TREES := 12000
const LAND := 440.0                       # metres across the forest
const MATERIAL_COLORS := [Color(0.55, 0.6, 0.68), Color(0.72, 0.5, 0.32), Color(0.32, 0.4, 0.5)]
enum Part { PHYSICS, GRAPHICS, DONE }
## Graphics settings for a graphics score: the first whose score is reached. The reference computer
## (1000) gets Medium. There are no physics settings: the physics score only chooses the host.
const PRESETS := [
	{"name": "Ultra", "from": 3000, "values": {"quality": "ultra", "shadows": "high", "view_distance": 200.0, "ground_detail": 3,
		"object_distance": 400.0, "tree_distance": 4.0, "effects": true, "falling_leaves": 2}},
	{"name": "High", "from": 1600, "values": {"quality": "high", "shadows": "high", "view_distance": 140.0, "ground_detail": 2,
		"object_distance": 300.0, "tree_distance": 3.0, "effects": true, "falling_leaves": 2}},
	{"name": "Medium", "from": 600, "values": {"quality": "medium", "shadows": "low", "view_distance": 100.0, "ground_detail": 2,
		"object_distance": 200.0, "tree_distance": 2.5, "effects": true, "falling_leaves": 1}},
	{"name": "Low", "from": 0, "values": {"quality": "low", "shadows": "low", "view_distance": 60.0, "ground_detail": 1,
		"object_distance": 150.0, "tree_distance": 1.5, "effects": false, "falling_leaves": 0}},
]

@onready var world: UnpPhysicsWorld = $UnpPhysicsWorld

var _part := Part.PHYSICS
var _view: SubViewport
var _camera: Camera3D
var _forest: Node3D
var _groups: Array[Dictionary] = []      # { "multimesh": MultiMesh, "ids": PackedInt64Array }
var _steps := 0
var _step_ms_sum := 0.0
var _step_ms_max := 0.0
var _graphics_time := 0.0
var _gpu_ms := PackedFloat32Array()
var _result := {}
var _required := false
var _smoke_test := false
var _headless := false
# The panel.
var _title: Label
var _status: Label
var _bar: ProgressBar
var _results: VBoxContainer
var _hint: Label


## Whether the benchmark still has to be run on this computer: never, or by another version.
static func is_needed() -> bool:
	return int(Settings.get_value("benchmark", "score")) <= 0 or int(Settings.get_value("benchmark", "version")) != VERSION


## The graphics settings for a graphics score (PRESETS), {} if it wasn't measured.
static func recommended(graphics: int) -> Dictionary:
	if graphics <= 0:
		return {}
	for preset: Dictionary in PRESETS:
		if graphics >= int(preset.from):
			return preset
	return PRESETS[-1]


## The score that compares to `reference_ms` on the reference machine.
static func score_for(reference_ms: float, measured_ms: float) -> int:
	return roundi(1000.0 * reference_ms / maxf(measured_ms, 0.001))


static func overall(physics: int, graphics: int) -> int:
	return roundi(sqrt(maxf(float(physics), 0.0) * maxf(float(graphics), 0.0)))


func _ready() -> void:
	Game.set_state(Game.State.IN_GAME)
	_smoke_test = "--smoke-test" in OS.get_cmdline_user_args()
	_headless = DisplayServer.get_name() == "headless"
	_required = is_needed() and not _smoke_test
	_build_view()
	_build_panel()
	world.create_ground(Vector3(80, 1, 80))
	_make_groups()
	_spawn_cubes()
	_place_camera(0.0)
	_show_part()


func _exit_tree() -> void:
	# The forest's shadows were the benchmark's own.
	Settings.reapply("graphics", "shadows")


# ------------------------------------------------------------------ the scene

func _build_view() -> void:
	# The picture is always 1920 x 1080, whatever the window, and shown scaled to it. The window's
	# own viewport has no camera, so it draws nothing in 3D.
	_view = SubViewport.new()
	_view.size = PICTURE
	_view.msaa_3d = Viewport.MSAA_2X
	_view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_view)
	var shown := TextureRect.new()
	shown.texture = _view.get_texture()
	shown.set_anchors_preset(Control.PRESET_FULL_RECT)
	shown.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shown.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	shown.mouse_filter = Control.MOUSE_FILTER_IGNORE
	$UI.add_child(shown)
	RenderingServer.viewport_set_measure_render_time(_view.get_viewport_rid(), true)
	_camera = Camera3D.new()
	_camera.fov = 55.0
	_camera.far = 2000.0
	_view.add_child(_camera)
	_camera.current = true
	var environment := Environment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ssao_enabled = true
	environment.glow_enabled = true
	environment.fog_enabled = true
	environment.fog_density = 0.002
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 35.0, 0.0)
	sun.light_energy = 1.4
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 220.0
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.4
	add_child(sun)
	# Fixed shadows, whatever the player chose (put back in _exit_tree).
	RenderingServer.directional_shadow_atlas_set_size(4096, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)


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
		add_child(instance)
		_groups.append({"multimesh": multimesh, "ids": PackedInt64Array()})


func _spawn_cubes() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337   # always the same pile: runs are comparable
	var offset := Vector3(GRID.x - 1, 0, GRID.z - 1) * SPACING * 0.5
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
				id_lists[index % id_lists.size()].append(world.spawn_box(pos, Vector3.ONE * HALF_EXTENT, rot))
				index += 1
	for i in _groups.size():
		_groups[i].ids = PackedInt64Array(id_lists[i])
	_sync()


## Hills with a forest on them, around the pile (which stands on flat ground in the middle).
func _build_forest() -> void:
	_forest = Node3D.new()
	add_child(_forest)
	var noise := FastNoiseLite.new()
	noise.seed = 7
	noise.frequency = 0.012
	noise.fractal_octaves = 4
	var height := func(x: float, z: float) -> float:
		return noise.get_noise_2d(x, z) * 14.0 * smoothstep(40.0, 90.0, Vector2(x, z).length()) - 0.6
	var cells := 220
	var step := LAND / cells
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in cells:
		for j in cells:
			var corners: Array[Vector3] = []
			for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var x := (i + c.x) * step - LAND * 0.5
				var z := (j + c.y) * step - LAND * 0.5
				corners.append(Vector3(x, height.call(x, z), z))
			for k: int in [0, 1, 2, 0, 2, 3]:
				tool.add_vertex(corners[k])
	tool.generate_normals()
	var ground := MeshInstance3D.new()
	ground.mesh = tool.commit()
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color(0.33, 0.45, 0.22)
	grass.roughness = 0.9
	ground.material_override = grass
	_forest.add_child(ground)

	var tree := ArrayMesh.new()
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.18
	trunk.bottom_radius = 0.28
	trunk.height = 3.0
	trunk.radial_segments = 6
	trunk.rings = 1
	var bark := StandardMaterial3D.new()
	bark.albedo_color = Color(0.36, 0.26, 0.18)
	var leaves := StandardMaterial3D.new()
	leaves.albedo_color = Color(0.17, 0.36, 0.2)
	leaves.roughness = 0.8
	var crown := SurfaceTool.new()
	crown.begin(Mesh.PRIMITIVE_TRIANGLES)
	for layer in 3:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 2.2 - layer * 0.55
		cone.height = 3.2
		cone.radial_segments = 9
		cone.rings = 2
		crown.append_from(cone, 0, Transform3D(Basis(), Vector3(0, 3.4 + layer * 1.6, 0)))
	crown.generate_normals()
	var trunk_tool := SurfaceTool.new()
	trunk_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	trunk_tool.append_from(trunk, 0, Transform3D(Basis(), Vector3(0, 1.5, 0)))
	trunk_tool.commit(tree)
	tree.surface_set_material(0, bark)
	crown.commit(tree)
	tree.surface_set_material(1, leaves)

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = tree
	multimesh.instance_count = TREES
	var placed := 0
	while placed < TREES:
		var x := rng.randf_range(-LAND * 0.48, LAND * 0.48)
		var z := rng.randf_range(-LAND * 0.48, LAND * 0.48)
		if Vector2(x, z).length() < 30.0:
			continue
		var size := rng.randf_range(0.7, 1.4)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3.ONE * size)
		multimesh.set_instance_transform(placed, Transform3D(basis, Vector3(x, height.call(x, z) - 0.2, z)))
		placed += 1
	var trees := MultiMeshInstance3D.new()
	trees.multimesh = multimesh
	_forest.add_child(trees)


## Slowly around the pile; in the graphics part lower and further out, over the trees.
func _place_camera(time: float) -> void:
	var turn := 0.6 + time * 0.08
	if _part == Part.GRAPHICS:
		var radius := 70.0 + 25.0 * sin(time * 0.3)
		_camera.look_at_from_position(Vector3(sin(turn) * radius, 16.0, cos(turn) * radius), Vector3(sin(turn + 0.9) * 40.0, 4.0, cos(turn + 0.9) * 40.0))
	else:
		_camera.look_at_from_position(Vector3(sin(turn) * 26.0, 13.0, cos(turn) * 26.0), Vector3(0, 3.0, 0))


func _sync() -> void:
	for group in _groups:
		world.sync_multimesh(group.multimesh, group.ids)


# ------------------------------------------------------------------ running it

func _process(delta: float) -> void:
	_sync()
	match _part:
		Part.PHYSICS:
			_place_camera(_steps / 60.0)
			_bar.value = float(_steps) / PHYSICS_STEPS
		Part.GRAPHICS:
			_graphics_time += delta
			_place_camera(_graphics_time)
			var gpu := RenderingServer.viewport_get_measured_render_time_gpu(_view.get_viewport_rid())
			if _graphics_time > GRAPHICS_WARMUP and gpu > 0.0:
				_gpu_ms.append(gpu)
			_bar.value = _graphics_time / (GRAPHICS_WARMUP + GRAPHICS_SECONDS)
			if _graphics_time >= GRAPHICS_WARMUP + GRAPHICS_SECONDS:
				_finish()


func _physics_process(_delta: float) -> void:
	if _part != Part.PHYSICS:
		return
	# After UnpPhysicsWorld's own _physics_process (children first), so this step is timed.
	_steps += 1
	var step_ms := world.get_last_step_ms()
	_step_ms_sum += step_ms
	_step_ms_max = maxf(_step_ms_max, step_ms)
	if _steps < PHYSICS_STEPS:
		return
	if _smoke_test:
		_finish_smoke_test()
	elif _headless:
		_finish()
	else:
		_part = Part.GRAPHICS
		world.set_physics_process(false)   # the pile stands still: the graphics card alone is timed
		$Ground.visible = false            # the forest has its own
		_build_forest()
		_show_part()


func _finish() -> void:
	var physics := score_for(REFERENCE_STEP_MS, _step_ms_sum / maxi(_steps, 1))
	var graphics := 0
	if not _gpu_ms.is_empty():
		var sorted := _gpu_ms.duplicate()
		sorted.sort()
		graphics = score_for(REFERENCE_GPU_MS, sorted[sorted.size() / 2])
	_result = {"physics": physics, "graphics": graphics, "score": overall(physics, graphics) if graphics > 0 else physics}
	if graphics > 0:
		for key: String in _result:
			Settings.set_value("benchmark", key, _result[key], false)
		Settings.set_value("benchmark", "version", VERSION, false)
		Settings.set_value("benchmark", "when", Storage.now())   # saves
	_part = Part.DONE
	_required = false
	_show_part()


func _finish_smoke_test() -> void:
	var lowest := INF
	var tracked := 0
	for group in _groups:
		var ids: PackedInt64Array = group.ids
		tracked += ids.size()
		for id in ids:
			lowest = minf(lowest, world.get_body_transform(id).origin.y)
	var cubes := GRID.x * GRID.y * GRID.z
	var ok := tracked == cubes and lowest > -0.1 and world.get_body_count() == cubes + 1 \
		and score_for(REFERENCE_STEP_MS, REFERENCE_STEP_MS) == 1000 and overall(4000, 1000) == 2000
	print("SMOKE TEST %s (bodies=%d, active=%d, lowest y=%.3f, step avg %.2f ms max %.2f ms, physics score %d)" % [
		"PASS" if ok else "FAIL", world.get_body_count(), world.get_active_body_count(), lowest,
		_step_ms_sum / _steps, _step_ms_max, score_for(REFERENCE_STEP_MS, _step_ms_sum / _steps)])
	get_tree().quit(0 if ok else 1)


func _unhandled_input(event: InputEvent) -> void:
	if InputActions.is_escape(event):
		get_viewport().set_input_as_handled()
		if not _required:
			Game.goto_main_menu()


# ------------------------------------------------------------------ the panel

func _build_panel() -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TextBlock"
	panel.position = Vector2(32, 32)
	$UI.add_child(panel)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(540, 0)
	column.add_theme_constant_override(&"separation", 10)
	panel.add_child(column)
	_title = Label.new()
	_title.theme_type_variation = &"Heading"
	_title.text = "Performance Benchmark"
	column.add_child(_title)
	_status = Label.new()
	_status.theme_type_variation = &"Body"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	_bar = ProgressBar.new()
	_bar.max_value = 1.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 8)
	column.add_child(_bar)
	_results = VBoxContainer.new()
	_results.add_theme_constant_override(&"separation", 6)
	column.add_child(_results)
	_hint = Label.new()
	_hint.theme_type_variation = &"Caption"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_hint)


func _show_part() -> void:
	match _part:
		Part.PHYSICS:
			_status.text = "Part 1 of 2: Physics. 1,000 cubes are simulated."
		Part.GRAPHICS:
			_status.text = "Part 2 of 2: Graphics. A forest is drawn at 1920 × 1080."
		Part.DONE:
			_status.text = "Done. The score is saved and used to choose the host in multiplayer."
	_bar.visible = _part != Part.DONE
	_hint.text = "Required on the first start; it can be run again at any time under Settings → General." if _required \
		else ("" if _part == Part.DONE else "Press Esc to cancel.")
	for child in _results.get_children():
		child.queue_free()
	if _part != Part.DONE:
		return
	var rows := [["Score", _result.score], ["Physics", _result.physics], ["Graphics", _result.graphics]]
	for row: Array in rows:
		var line := HBoxContainer.new()
		var name_label := Label.new()
		name_label.theme_type_variation = &"Body" if row[0] != "Score" else &"Heading"
		name_label.text = row[0]
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		var value := Label.new()
		value.theme_type_variation = name_label.theme_type_variation
		value.text = "%d" % row[1] if int(row[1]) > 0 else "Not measured"
		line.add_child(value)
		_results.add_child(line)
	var note := Label.new()
	note.theme_type_variation = &"Caption"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.text = "1000 is the reference computer (Ryzen 9 270, GeForce RTX 5070 Laptop GPU); 2000 is twice as fast."
	_results.add_child(note)
	var preset := recommended(int(_result.graphics))
	if not preset.is_empty():
		var line := HBoxContainer.new()
		line.add_theme_constant_override(&"separation", 12)
		var advice := Label.new()
		advice.theme_type_variation = &"Body"
		advice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		advice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		advice.text = "Recommended graphics settings: %s. Applying them sets quality, shadows, distances, detail and effects; each can still be changed under Settings → Graphics." % preset.name
		line.add_child(advice)
		var apply := UiButton.new()
		apply.text = "Apply"
		apply.activated.connect(func() -> void:
			for key: String in preset.values:
				Settings.set_value("graphics", key, preset.values[key], false)
			Settings.save()
			apply.text = "Applied"
			apply.disabled = true)
		line.add_child(apply)
		_results.add_child(line)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 12)
	_results.add_child(buttons)
	var again := UiButton.new()
	again.text = "Run Again"
	again.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	again.activated.connect(Game.open_benchmark_again)
	buttons.add_child(again)
	var done := UiButton.new()
	done.text = "Done"
	done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	done.activated.connect(Game.goto_main_menu)
	buttons.add_child(done)
	done.grab_focus.call_deferred()
