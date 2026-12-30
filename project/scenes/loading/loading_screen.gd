class_name LoadingScreen
extends Control
## Covers the screen from the moment something starts loading until it can be used: the spinning
## ring, a row of white blocks put down one by one, how much of everything is done, and what is
## being worked on.
##
## plan() says which steps there will be. Each counts for as long as it took on this computer last
## time (user://loading_times.json), so the percentage goes by time, not by how many steps are
## over. A step that can tell how far it is says so with set_part(); the others go by the clock.
## The number only ever goes up, one at a time, and 100 means ready.

const TIMES_PATH := "user://loading_times.json"
const BLOCKS := 20
const FADE := 0.25
const CATCH_UP := 90.0          # per cent per second at most; the last stretch is faster

var _steps := {}                # id -> {text, seconds, began (ms, -1 = not yet), part (-1 = unknown), took (s, -1 = not over)}
var _key := ""                  # what is being loaded, as remembered
var _mutex := Mutex.new()       # steps are begun and ended from workers too
var _shown := 0.0
var _complete := false
var _ring: Node3D
var _outer: Node3D
var _cube: Node3D
var _blocks: Array[MeshInstance3D] = []
var _placed: Array[float] = []  # seconds since each was put down; -1 = not yet
var _number: Label
var _text: Label
var _camera: Camera3D
var _viewport: SubViewport


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	modulate.a = 0.0
	process_mode = Node.PROCESS_MODE_ALWAYS
	var background := ColorRect.new()
	background.color = UI.palette.background.darkened(0.45)
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	_build_stage()
	_number = Label.new()
	_number.theme_type_variation = &"Heading"
	_number.text = "0%"
	_number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_number)
	_text = Label.new()
	_text.theme_type_variation = &"Body"
	_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_text.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_text.offset_top = -84.0
	_text.offset_bottom = -44.0
	add_child(_text)


func _build_stage() -> void:
	var holder := SubViewportContainer.new()
	holder.stretch = true
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	holder.add_child(_viewport)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_CLEAR_COLOR
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color(0.55, 0.62, 0.78)
	environment.environment.ambient_light_energy = 0.55
	_viewport.add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 34.0, 0.0)
	sun.light_energy = 0.95
	_viewport.add_child(sun)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = 6.0
	_camera.position = Vector3(0.0, 2.2, 9.0)
	_camera.rotation_degrees = Vector3(-13.0, 0.0, 0.0)
	_viewport.add_child(_camera)

	_ring = Node3D.new()
	_ring.position = Vector3(0.0, 0.75, 0.0)
	_viewport.add_child(_ring)
	var gold := UI.palette.highlight
	_ring.add_child(_shape(_torus(1.0, 0.2, 28, 7), gold, 0.12))
	_outer = Node3D.new()
	_ring.add_child(_outer)
	_outer.add_child(_shape(_torus(1.38, 0.045, 36, 5), UI.palette.accent, 0.12))
	_cube = Node3D.new()
	_ring.add_child(_cube)
	var cube := BoxMesh.new()
	cube.size = Vector3.ONE * 0.62
	_cube.add_child(_shape(cube, Color(0.95, 0.96, 1.0), 0.0))

	var block := BoxMesh.new()
	block.size = Vector3.ONE * 0.15
	for i in BLOCKS:
		var node := _shape(block, Color(0.95, 0.96, 1.0), 0.0)
		node.visible = false
		_viewport.add_child(node)
		_blocks.append(node)
		_placed.append(-1.0)


static func _shape(mesh: Mesh, color: Color, glow: float) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.55
	material.emission_enabled = glow > 0.0
	material.emission = color
	material.emission_energy_multiplier = glow
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	return node


## A ring with flat faces.
static func _torus(radius: float, thickness: float, around: int, sides: int) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(-1)
	var at := func(i: int, j: int) -> Vector3:
		var a := TAU * i / around
		var b := TAU * j / sides
		return Vector3(cos(a), 0.0, sin(a)) * (radius + cos(b) * thickness) + Vector3.UP * sin(b) * thickness
	for i in around:
		for j in sides:
			var corners := [at.call(i, j), at.call(i + 1, j), at.call(i + 1, j + 1), at.call(i, j + 1)]
			for k: int in [0, 1, 2, 0, 2, 3]:
				tool.add_vertex(corners[k])
	tool.generate_normals()
	return tool.commit()


# ------------------------------------------------------------------ progress

## `steps`: [id, text, usual seconds] each. `key`: what is loaded; its times are remembered.
func plan(key: String, steps: Array) -> void:
	_key = key
	var known: Dictionary = Storage.read_json(TIMES_PATH).get(key, {})
	for step: Array in steps:
		_steps[step[0]] = {"text": step[1], "seconds": clampf(float(known.get(str(step[0]), step[2])), 0.02, 60.0),
			"began": -1, "part": -1.0, "took": -1.0}


func begin(id: StringName) -> void:
	_mutex.lock()
	if _steps.has(id) and _steps[id].began < 0:
		_steps[id].began = Time.get_ticks_msec()
	_mutex.unlock()


func end(id: StringName) -> void:
	_mutex.lock()
	if _steps.has(id) and _steps[id].took < 0.0:
		_steps[id].took = 0.0 if _steps[id].began < 0 else (Time.get_ticks_msec() - _steps[id].began) / 1000.0
	_mutex.unlock()


## How much of a step is done, 0..1.
func set_part(id: StringName, part: float) -> void:
	_mutex.lock()
	if _steps.has(id):
		_steps[id].part = maxf(_steps[id].part, clampf(part, 0.0, 1.0))
	_mutex.unlock()


## Everything is ready: runs up to 100 and returns when it shows.
func complete() -> void:
	_complete = true
	_remember()
	while _shown < 100.0 or _placed[-1] < 0.3:
		await get_tree().process_frame


## What the number says, and whether it was the last.
func percent() -> int:
	return int(_shown + 0.001)


func is_complete() -> bool:
	return _complete


func fade(to: float) -> void:
	var tween := create_tween()
	tween.tween_property(self, "modulate:a", to, FADE)
	await tween.finished


func _remember() -> void:
	if _key.is_empty() or "--default-settings" in OS.get_cmdline_user_args():
		return
	var all := Storage.read_json(TIMES_PATH)
	var mine: Dictionary = all.get(_key, {})
	for id: StringName in _steps:
		if _steps[id].took >= 0.0:
			mine[str(id)] = lerpf(float(mine.get(str(id), _steps[id].took)), _steps[id].took, 0.6)
	all[_key] = mine
	Storage.write_json(TIMES_PATH, all)


## Per cent of the time it all takes that is over.
func _done() -> float:
	if _complete:
		return 100.0
	var total := 0.0
	var over := 0.0
	var now := Time.get_ticks_msec()
	_mutex.lock()
	for id: StringName in _steps:
		var step: Dictionary = _steps[id]
		total += step.seconds
		if step.took >= 0.0:
			over += step.seconds
		elif step.began >= 0:
			# By the clock: as usual up to four fifths, then ever slower, never quite there.
			var t: float = (now - step.began) / 1000.0 / step.seconds
			var guess := 0.8 * t if t < 1.0 else 1.0 - 0.2 / t
			over += step.seconds * (step.part if step.part >= 0.0 else guess)
	_mutex.unlock()
	return minf(99.0, 99.0 * over / maxf(total, 0.001))


func _text_now() -> String:
	var latest := -1
	var out := ""
	_mutex.lock()
	for id: StringName in _steps:
		var step: Dictionary = _steps[id]
		if step.began > latest and step.took < 0.0:
			latest = step.began
			out = step.text
	_mutex.unlock()
	return out


func _process(delta: float) -> void:
	var step := minf(delta, 0.05)
	_ring.rotation = Vector3(0.42 + 0.12 * sin(Time.get_ticks_msec() * 0.0009), _ring.rotation.y + step * 1.1, 0.16)
	_outer.rotation += Vector3(step * 1.7, 0.0, step * 0.6)
	_cube.rotation += Vector3(step * 0.5, -step * 2.1, 0.0)

	var target := _done()
	var next := move_toward(_shown, target, step * (CATCH_UP * (3.0 if _complete else 1.0)))
	_shown = clampf(next, _shown, floorf(_shown) + 1.0)   # never skips a number
	_number.text = "%d%%" % int(_shown + 0.001)
	if not _complete:
		_text.text = _text_now()
	elif _shown >= 100.0:
		_text.text = "Ready"

	# A block falls into place for every twentieth.
	var width := 0.205
	for i in BLOCKS:
		if _placed[i] < 0.0 and _shown >= (i + 1) * 100.0 / BLOCKS - 0.001:
			_placed[i] = 0.0
			_blocks[i].visible = true
		if _placed[i] >= 0.0:
			_placed[i] += step
			var t := clampf(_placed[i] / 0.32, 0.0, 1.0)
			var drop := (1.0 - t) * (1.0 - t)
			var bounce := sin(clampf((_placed[i] - 0.32) / 0.16, 0.0, 1.0) * PI) * 0.035
			_blocks[i].position = Vector3((i - (BLOCKS - 1) * 0.5) * width, -1.25 + drop * 0.55 + bounce, 0.0)
			_blocks[i].rotation = Vector3(0.0, (1.0 - t) * 1.2, 0.0)
			_blocks[i].scale = Vector3.ONE * minf(1.0, 0.2 + t * 1.2)
	var end_of_row := _camera.unproject_position(Vector3(BLOCKS * 0.5 * width + 0.12, -1.25, 0.0))
	var factor := size / Vector2(_viewport.size).max(Vector2.ONE)
	_number.position = end_of_row * factor - Vector2(0.0, _number.size.y * 0.5)
