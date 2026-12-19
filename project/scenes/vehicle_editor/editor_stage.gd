class_name EditorStage
extends SubViewport
## What the vehicle editor draws: the vehicle, where the next part goes, what is about to be
## deleted, the arrows of the move tool, the planes of the mirror. It has a camera of its own.
##
## Everything is in the vehicle's own frame (metres, cell 0 at the origin) under `frame`. With the
## real world behind it the stage shares the world's scene, and `frame` is where the vehicle will
## stand at the workbench; otherwise it has a scene of its own with a plain colour.
## Nothing in the world follows this camera: it sees the land that is there around the character.

const COLORS := {"light": Color(0.62, 0.78, 0.91), "dark": Color(0.16, 0.25, 0.42)}
const SMALL_THINGS := 2            # render layer of grass and stones (UnpTerrainView): left out
const SEEN_IN_WORLD := 1500.0      # metres: only the surroundings
const GHOST := Color(1.0, 1.0, 1.0)
const REFUSED := Color(1.0, 0.45, 0.1)
const DELETE := Color(1.0, 0.1, 0.08)
const AXIS_COLORS: Array[Color] = [Color(0.95, 0.25, 0.25), Color(0.35, 0.85, 0.3), Color(0.3, 0.5, 1.0)]
const NAMES_FROM := 1.2           # metres between two cameras: closer, the other one isn't shown
const NAMES_ALL := 2.6            # ... and from here on clearly
const MOST_MARKED := 400           # parts outlined one by one, above that only the box

static var camera_turn := Basis(Vector3.RIGHT, PI / 2) * Basis(Vector3.UP, PI / 4)   # a cone that opens forward, flat side up

var camera := Camera3D.new()
var frame := Node3D.new()
var block_material: Material

var _chunks := {}                  # Vector3i -> MeshInstance3D
var _environment := Environment.new()
var _ghosts: Array[MeshInstance3D] = []
var _ghost_meshes := {}            # "shape|turn" -> [ArrayMesh, ArrayMesh]: faces, edges
var _box := MeshInstance3D.new()
var _planes: Array[MeshInstance3D] = []
var _arrows := Node3D.new()
var _area := Node3D.new()          # the area one can build in, with the workbench: moves against the vehicle
var _others := {}                  # member -> Node3D: the cameras of those who build along
var _plain_material := ShaderMaterial.new()
var _world_material: Material = MaterialLibrary.get_material(&"vehicle")
var _own_world := World3D.new()    # held on to, also while the world is shown
var _in_world := false


func _init() -> void:
	world_3d = _own_world
	msaa_3d = Viewport.MSAA_4X
	handle_input_locally = false
	_environment.background_mode = Environment.BG_COLOR
	_plain_material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
	block_material = _plain_material
	add_child(frame)
	camera.fov = EditorCamera.FOV
	camera.near = 0.02
	camera.cull_mask = 0xFFFFF & ~SMALL_THINGS
	frame.add_child(camera)
	var cube := BoxMesh.new()
	_box.mesh = cube
	_box.material_override = _see_through(DELETE, 0.16)
	frame.add_child(_box)
	_box.visible = false
	for axis in 3:
		var plane := MeshInstance3D.new()
		plane.mesh = QuadMesh.new()
		plane.basis = [Basis(Vector3.UP, PI / 2), Basis(Vector3.RIGHT, PI / 2), Basis.IDENTITY][axis]
		plane.material_override = _see_through(AXIS_COLORS[axis], 0.13)
		(plane.material_override as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
		plane.visible = false
		frame.add_child(plane)
		_planes.append(plane)
		_arrows.add_child(_make_arrow(axis))
	_arrows.visible = false
	frame.add_child(_arrows)
	_make_area()


# ------------------------------------------------------------------ background

## "light", "dark" or "world" (`view`: the camera the world is usually seen with).
func set_background(kind: String, view: Camera3D) -> void:
	_in_world = kind == "world" and view != null
	var wanted: World3D = null if _in_world else _own_world   # null: that of the window
	if world_3d != wanted:
		world_3d = wanted
	camera.far = SEEN_IN_WORLD if _in_world else 1000.0
	_environment.background_color = COLORS.get(kind, COLORS.light)
	camera.environment = null if _in_world else _environment
	camera.attributes = view.attributes if _in_world else null
	block_material = _world_material if _in_world else _plain_material
	for chunk: MeshInstance3D in _chunks.values():
		chunk.material_override = block_material
	if not _in_world:
		frame.transform = Transform3D.IDENTITY


func is_in_world() -> bool:
	return _in_world


## Where cell 0 of the vehicle is in the area (metres), and where the area is in the world.
func place(in_area: Vector3, area: Transform3D) -> void:
	_area.position = -in_area
	if _in_world:
		frame.global_transform = area * Transform3D(Basis.IDENTITY, in_area)


# ------------------------------------------------------------------ the others

## Where others look from, with their names (SharedBuild.looks).
func show_others(looks: Dictionary, delta: float) -> void:
	for who: int in _others.keys():
		if not looks.has(who):
			_others[who].queue_free()
			_others.erase(who)
	for who: int in looks:
		var wanted: Transform3D = looks[who].at
		if not _others.has(who):
			_others[who] = _make_other(who)
			frame.add_child(_others[who])
			_others[who].position = wanted.origin
		var other: Node3D = _others[who]
		other.position = other.position.lerp(wanted.origin, 1.0 - exp(-delta * 14.0))
		var body: MeshInstance3D = other.get_child(0)
		body.basis = body.basis.orthonormalized().slerp((wanted.basis * camera_turn).orthonormalized(), 1.0 - exp(-delta * 14.0))
		var seen := smoothstep(NAMES_FROM, NAMES_ALL, other.position.distance_to(camera.position))
		other.visible = seen > 0.0
		var label: Label3D = other.get_child(1)
		label.modulate.a = seen
		label.outline_modulate.a = seen
		body.transparency = 1.0 - seen


func _make_other(who: int) -> Node3D:
	var out := Node3D.new()
	var cone := CylinderMesh.new()   # a camera: wide where it looks
	cone.top_radius = 0.03
	cone.bottom_radius = 0.13
	cone.height = 0.22
	cone.radial_segments = 4
	cone.rings = 1
	var body := MeshInstance3D.new()
	body.mesh = cone
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.albedo_color = Net.color_of(who)
	body.material_override = look
	out.add_child(body)
	var label := Label3D.new()
	label.text = Net.member_name(who)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.fixed_size = true
	label.pixel_size = 0.0007
	label.font_size = 40
	label.outline_size = 10
	label.position.y = 0.2
	label.offset.y = 24
	label.modulate = Net.color_of(who).lightened(0.5)
	out.add_child(label)
	return out


# ------------------------------------------------------------------ the vehicle

func show_all(build: UnpBuild) -> void:
	for chunk: MeshInstance3D in _chunks.values():
		chunk.queue_free()
	_chunks.clear()
	show_chunks(build, build.get_chunks())


func show_chunks(build: UnpBuild, chunks: Array) -> void:
	for at: Vector3i in chunks:
		var arrays := build.get_chunk_mesh(at)
		if arrays.is_empty():
			if _chunks.has(at):
				_chunks[at].queue_free()
				_chunks.erase(at)
			continue
		if not _chunks.has(at):
			var node := MeshInstance3D.new()
			node.material_override = block_material
			frame.add_child(node)
			_chunks[at] = node
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		(_chunks[at] as MeshInstance3D).mesh = mesh


func get_meshes() -> Array[Mesh]:
	var out: Array[Mesh] = []
	for chunk: MeshInstance3D in _chunks.values():
		out.append(chunk.mesh)
	return out


# ------------------------------------------------------------------ what the tools show

## Outlines parts: [{shape, turn, at: Vector3i}].
func show_parts(parts: Array, color: Color, fill: float) -> void:
	while _ghosts.size() < mini(parts.size(), MOST_MARKED):
		var node := MeshInstance3D.new()
		var lines := MeshInstance3D.new()
		node.add_child(lines)
		node.material_override = _see_through(Color.WHITE, 0.2)
		lines.material_override = _see_through(Color.WHITE, 1.0)
		frame.add_child(node)
		_ghosts.append(node)
	for i in _ghosts.size():
		var node := _ghosts[i]
		node.visible = i < parts.size()
		if not node.visible:
			continue
		var meshes := _meshes_of(parts[i].shape, parts[i].turn)
		var lines: MeshInstance3D = node.get_child(0)
		node.mesh = meshes[0]
		lines.mesh = meshes[1]
		node.position = Vector3(parts[i].at) * VehicleDesign.GRID
		(node.material_override as StandardMaterial3D).albedo_color = Color(color, fill)
		(lines.material_override as StandardMaterial3D).albedo_color = color


## The box that parts are being deleted in, between two cells. Size 0 hides it.
func show_box(low: Vector3i, high: Vector3i) -> void:
	var box := AABB(Vector3(low) * VehicleDesign.GRID, Vector3(high - low) * VehicleDesign.GRID)
	_box.visible = box.has_volume()
	if _box.visible:
		(_box.mesh as BoxMesh).size = box.size + Vector3.ONE * 0.02
		_box.position = box.get_center()


## `planes`: for x, y, z where the mirror stands (metres), or null.
func show_mirror(planes: Array, bounds: AABB) -> void:
	for axis in 3:
		var plane := _planes[axis]
		plane.visible = planes[axis] != null
		if plane.visible:
			var across := bounds.size
			(plane.mesh as QuadMesh).size = [Vector2(across.z, across.y), Vector2(across.x, across.z), Vector2(across.x, across.y)][axis] + Vector2.ONE * 1.6
			plane.position = bounds.get_center()
			plane.position[axis] = planes[axis]


## The arrows of the move tool; `lit`: the axis under the mouse, or -1.
func show_arrows(shown: bool, at := Vector3.ZERO, lit := -1) -> void:
	_arrows.visible = shown
	_area.visible = shown and not _in_world
	if shown:
		_arrows.position = at
		_arrows.scale = Vector3.ONE * arrow_length(at)
		for axis in 3:
			for part: MeshInstance3D in _arrows.get_child(axis).get_children():
				(part.material_override as StandardMaterial3D).albedo_color = AXIS_COLORS[axis].lightened(0.55) if axis == lit else AXIS_COLORS[axis]


func arrow_length(at: Vector3) -> float:
	return maxf(camera.position.distance_to(at) * 0.17, 0.05)


# ------------------------------------------------------------------ making it

func _see_through(color: Color, alpha: float) -> StandardMaterial3D:
	var out := StandardMaterial3D.new()
	out.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	out.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	out.albedo_color = Color(color, alpha)
	out.disable_fog = true
	out.disable_receive_shadows = true
	out.grow = true
	out.grow_amount = 0.002
	return out


func _meshes_of(shape: int, turn: int) -> Array:
	var key := "%d|%d" % [shape, turn]
	if not _ghost_meshes.has(key):
		var arrays := UnpBuild.get_shape_mesh(shape, turn)
		var faces := ArrayMesh.new()
		faces.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_ghost_meshes[key] = [faces, _edges(arrays)]
	return _ghost_meshes[key]


## The edges between faces that look different ways, as thin bars: lines would be one pixel wide.
static func _edges(arrays: Array) -> ArrayMesh:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var seen := {}   # [from, to] -> normals of the faces on it
	for i in indices.size():
		var a := points[indices[i]].snappedf(0.001)
		var b := points[indices[i - 2 if i % 3 == 2 else i + 1]].snappedf(0.001)
		var key := [a, b] if a < b else [b, a]
		if not seen.has(key):
			seen[key] = []
		seen[key].append(normals[indices[i]])
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for key: Array in seen:
		var ways: Array = seen[key]
		if ways.size() == 2 and (ways[0] as Vector3).dot(ways[1]) > 0.999:
			continue
		var along: Vector3 = key[1] - key[0]
		var side := along.cross(Vector3.UP if absf(along.normalized().y) < 0.9 else Vector3.RIGHT).normalized() * 0.006
		var other := along.normalized().cross(side)
		var ring: Array[Vector3] = [side, other, -side, -other]
		for i in 4:
			var p := ring[i]
			var q := ring[(i + 1) % 4]
			for corner: Vector3 in [key[0] + p, key[0] + q, key[1] + q, key[0] + p, key[1] + q, key[1] + p]:
				tool.set_normal((p + q).normalized())
				tool.add_vertex(corner)
	return tool.commit()


func _make_arrow(axis: int) -> Node3D:
	var out := Node3D.new()
	var shaft := CylinderMesh.new()
	shaft.top_radius = 0.016
	shaft.bottom_radius = 0.016
	shaft.height = 0.8
	var tip := CylinderMesh.new()
	tip.top_radius = 0.0
	tip.bottom_radius = 0.065
	tip.height = 0.2
	for piece: Array in [[shaft, 0.4], [tip, 0.9]]:
		var node := MeshInstance3D.new()
		node.mesh = piece[0]
		node.position.y = piece[1]
		var material := _see_through(AXIS_COLORS[axis], 1.0)
		material.grow = false
		material.no_depth_test = true
		material.render_priority = 10
		node.material_override = material
		out.add_child(node)
	out.basis = [Basis(Vector3.BACK, -PI / 2), Basis.IDENTITY, Basis(Vector3.RIGHT, PI / 2)][axis]
	return out


func _make_area() -> void:
	var side := VehicleDesign.AREA * VehicleDesign.GRID
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_LINES)
	for i in 101:   # a line every metre
		var at := -side * 0.5 + i * side / 100.0
		tool.set_color(Color(0.1, 0.15, 0.25, 0.55 if i % 10 == 0 else 0.16))
		for corner: Vector3 in [Vector3(at, 0, 0), Vector3(at, 0, -side), Vector3(-side * 0.5, 0, at - side * 0.5), Vector3(side * 0.5, 0, at - side * 0.5)]:
			tool.add_vertex(corner)
	var lines := MeshInstance3D.new()
	lines.mesh = tool.commit()
	var material := _see_through(Color.WHITE, 1.0)
	material.vertex_color_use_as_albedo = true
	material.grow = false
	lines.material_override = material
	_area.add_child(lines)
	var bench := MeshInstance3D.new()
	var cube := BoxMesh.new()
	cube.size = Vector3.ONE * Workbenches.SIZE
	bench.mesh = cube
	bench.position = Vector3(0.0, Workbenches.SIZE * 0.5, VehicleDesign.FRONT + Workbenches.SIZE * 0.5)
	var green := StandardMaterial3D.new()
	green.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	green.albedo_color = Workbenches.COLOR
	bench.material_override = green
	_area.add_child(bench)
	_area.visible = false
	frame.add_child(_area)


## A picture of some meshes, seen from above one corner. Waits for the next frame.
static func take_picture(host: Node, meshes: Array[Mesh], bounds: AABB, material: Material) -> Image:
	if DisplayServer.get_name() == "headless" or meshes.is_empty():
		return null
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(512, 384)
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var eye := Camera3D.new()
	eye.projection = Camera3D.PROJECTION_ORTHOGONAL
	eye.environment = Environment.new()
	eye.environment.background_mode = Environment.BG_COLOR
	eye.environment.background_color = COLORS.light
	eye.basis = Basis.from_euler(Vector3(deg_to_rad(-30.0), deg_to_rad(145.0), 0.0))
	var high := 0.1
	for i in 8:
		var corner := eye.basis.inverse() * (bounds.get_endpoint(i) - bounds.get_center())
		high = maxf(high, maxf(absf(corner.y), absf(corner.x) * 0.75))
	eye.size = high * 2.3
	var away := bounds.size.length() + 1.0
	eye.position = bounds.get_center() + eye.basis.z * away
	eye.near = 0.05
	eye.far = away * 2.0 + 1.0
	view.add_child(eye)
	for mesh in meshes:
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = material
		view.add_child(node)
	host.add_child(view)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var out := view.get_texture().get_image()
	view.queue_free()
	return out


func get_plain_material() -> Material:
	return _plain_material
