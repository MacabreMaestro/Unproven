class_name EditorStage
extends SubViewport
## What the vehicle editor draws. Two pictures, one over the other:
##
##   this      the vehicle and what is behind it (the real world, or a plain colour). Drawn only when
##             something in it changes or the camera moves, so an editor that is only looked at
##             costs next to nothing, also with the world behind it.
##   overlay   what the tools show: where the next part goes, what is about to be deleted, the box
##             of the selection, the planes of the mirror, the arrows of the move tool, which way
##             servos and hinges turn, the edge of the area, the cameras of those who build along.
##             Drawn every frame, but it is little. The vehicle is in it too, only as depth, so
##             that all this is hidden behind parts.
##
## Both are as large as the window (SubViewportContainer.stretch, VehicleEditorUi).
##
## Everything is in the vehicle's own frame (metres, cell 0 at the origin) under `frame`. With the
## real world behind it the stage shares the world's scene, and `frame` is where the vehicle will
## stand at the editor; otherwise it has a scene of its own with a plain colour.

const COLORS := {"light": Color(0.62, 0.78, 0.91), "dark": Color(0.16, 0.25, 0.42)}
const SMALL_THINGS := 2            # render layer of grass and stones (UnpTerrainView): left out
const SEEN_IN_WORLD := 1500.0      # metres: only the surroundings
const REFUSED := Color(1.0, 0.45, 0.1)
const DELETE := Color(1.0, 0.1, 0.08)
const ROOM := Color(0.35, 0.8, 1.0)   # where a tire needs room, with nothing in its way
const CLASH := Color(1.0, 0.12, 0.1)  # parts in the ground or in the way, with the world behind
const SELECTION := Color(0.3, 0.7, 1.0)
const NAMES_FROM := 1.2            # metres between two cameras: closer, the other one isn't shown
const NAMES_ALL := 2.6             # ... and from here on clearly
const RIM := 0.012             # metres: the line around an engine
const MOST_MARKED := 600           # parts shown one by one, above that only the box
const EDGE_HEIGHT := 0.6           # metres: the band around the area
const VOLUME_SHADER := preload("res://assets/shaders/volume_shape.gdshader")
const EDGE_OUTSIDE := 0.015        # metres the drawn edges lie outside the area (no flicker with what is at the edge)
const FRONT := Color(1.0, 0.82, 0.25)   # the marks of the two ends
const BACK := Color(0.86, 0.9, 0.96)
const HANDLE := 0.012              # half the side of a handle of the selection, per metre away

static var camera_turn := Basis(Vector3.RIGHT, PI / 2) * Basis(Vector3.UP, PI / 4)   # a cone that opens forward, flat side up

var camera := Camera3D.new()
var frame := Node3D.new()
var overlay := SubViewport.new()
var block_material: Material

var _chunks := {}                  # Vector3i -> MeshInstance3D
var _depths := {}                  # the same in the overlay
var _glasses := {}                 # the same for glass (see-through, drawn apart)
var _glass_material := ShaderMaterial.new()
var _glass_lines := {}             # the same for the outlines of glass parts (set_glass_lines())
var _glass_line_material := ShaderMaterial.new()
var _glass_lines_shown := true
var _environment := Environment.new()
var _eye := Camera3D.new()         # of the overlay
var _over := Node3D.new()          # the vehicle's frame in the overlay
var _ghosts: Array[MeshInstance3D] = []
var _ghost_fills: Array[StandardMaterial3D] = []   # of each of them
var _face_lines: MeshInstance3D      # what the paint tool would paint
var _face_lines_key := ""
var _ghost_meshes := {}            # "shape|turn" -> [ArrayMesh, ArrayMesh]: faces, edges
var _box := MeshInstance3D.new()
var _selection := Node3D.new()     # the box and its handles
var _planes: Array[MeshInstance3D] = []
var _arrows := Node3D.new()
var _area := Node3D.new()          # the area one can build in, with its edge: moves against the vehicle
var _area_lines := MeshInstance3D.new()
var _area_edge := MeshInstance3D.new()
var _area_cells := Vector3i.ZERO     # what they are made for (set_area())
var _ends: Array[Node3D] = []        # FRONT and BACK: of the vehicle, then of the area (_make_end())
var _ends_shown := true
var _turns := Node3D.new()         # which way servos and hinges turn
var _ghost_turns := Node3D.new()   # the same for the part about to be placed
var _ghost_turns_key := ""
var _clashes: Array[MeshInstance3D] = []   # outlines of parts in the ground or in the way
var _room := Node3D.new()                 # where a tire is as it steers and its springs give
var _room_parts: Array[MeshInstance3D] = []   # outlines of what is in its way
var _solid := Node3D.new()                # parts drawn whole while the rest is see-through
var _controls := Node3D.new()             # what logic parts show besides their shape (ControlLook)
var _controls_key := ""
var _pistons := Node3D.new()              # of heavy duty joints, as built (PistonLook)
var _pistons_key := ""
var _volumes := Node3D.new()              # closed spaces (the volume tool)
var _materials := Node3D.new()            # parts of each material but light alloy (the material tool), and the middle of the weight
var _volume_looks: Array[ShaderMaterial] = []
var _volume_alphas: PackedFloat32Array = []
var _volume_lit := -1
var _edge_look: StandardMaterial3D        # their edges
var _others := {}                  # member -> Node3D: the cameras of those who build along
var _plain_material := ShaderMaterial.new()
var _see_through_material := ShaderMaterial.new()
var _depth_material := ShaderMaterial.new()
var _own_world := World3D.new()    # held on to, also while the world is shown
var _in_world := false
var _seeing_through := false
var _grid_shown := true
var _dirty := true
var _drawn_from := Transform3D()
var _drawn_size := Vector2i.ZERO
var _still_for := 0.0              # seconds the camera hasn't moved
var _sharp := true                 # the last picture was drawn at full size


func _init() -> void:
	world_3d = _own_world
	msaa_3d = Viewport.MSAA_4X
	handle_input_locally = false
	render_target_update_mode = SubViewport.UPDATE_ONCE
	_environment.background_mode = Environment.BG_COLOR
	_plain_material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
	_glass_material.shader = preload("res://assets/shaders/editor_glass.gdshader")
	_glass_line_material.shader = preload("res://assets/shaders/editor_glass_lines.gdshader")
	_see_through_material.shader = preload("res://assets/shaders/vehicle_block_see_through.gdshader")
	_depth_material.shader = preload("res://assets/shaders/editor_depth.gdshader")
	_depth_material.render_priority = -100   # before everything else of the overlay
	block_material = _plain_material
	add_child(frame)
	frame.add_child(_solid)
	frame.add_child(_controls)
	frame.add_child(_pistons)
	frame.add_child(_volumes)
	_over.add_child(_materials)
	camera.fov = EditorCamera.FOV
	camera.near = 0.02
	camera.cull_mask = 0xFFFFF & ~SMALL_THINGS
	frame.add_child(camera)

	overlay.own_world_3d = true
	overlay.transparent_bg = true
	overlay.msaa_3d = Viewport.MSAA_4X
	overlay.handle_input_locally = false
	overlay.add_child(_over)
	_eye.fov = EditorCamera.FOV
	_eye.near = camera.near
	_over.add_child(_eye)
	_box.mesh = BoxMesh.new()
	_box.material_override = _overlay_material(DELETE, 0.16)
	_box.visible = false
	_over.add_child(_box)
	_make_selection()
	for axis in 3:
		var plane := MeshInstance3D.new()
		plane.mesh = QuadMesh.new()
		plane.basis = [Basis(Vector3.UP, PI / 2), Basis(Vector3.RIGHT, PI / 2), Basis.IDENTITY][axis]
		var look := ShaderMaterial.new()
		look.shader = preload("res://assets/shaders/mirror_plane.gdshader")
		look.set_shader_parameter(&"cell", VehicleDesign.GRID)
		plane.material_override = look
		plane.visible = false
		_over.add_child(plane)
		_planes.append(plane)
		_arrows.add_child(_make_arrow(axis))
	_arrows.visible = false
	_over.add_child(_arrows)
	_over.add_child(_turns)
	_over.add_child(_ghost_turns)
	_make_area()


## The vehicle and its background are drawn again in the next frame.
func request_draw() -> void:
	_dirty = true


## With the real world behind it, a moving camera would draw the whole world every frame (about 10 ms
## of the graphics card on Ultra). While it moves the picture is drawn smaller and scaled up (FSR,
## a third of the cost), and once it has stood still for a moment once more at full size.
const MOVING_SCALE := 0.6
const SHARP_AFTER := 0.15          # seconds

func _process(delta: float) -> void:
	_eye.transform = camera.transform
	_eye.far = camera.far
	_show_ends_near()
	var moved := camera.global_transform != _drawn_from
	_still_for = 0.0 if moved else _still_for + delta
	var draw := _dirty or moved or size != _drawn_size
	var sharp := not _in_world or _still_for >= SHARP_AFTER
	if not _sharp and sharp:
		draw = true
	if draw:
		_dirty = false
		_drawn_from = camera.global_transform
		_drawn_size = size
		_sharp = sharp
		scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if sharp else Viewport.SCALING_3D_MODE_FSR
		scaling_3d_scale = 1.0 if sharp else MOVING_SCALE
		render_target_update_mode = SubViewport.UPDATE_ONCE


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
	_set_materials()
	if not _in_world:
		frame.transform = Transform3D.IDENTITY
	request_draw()


func is_in_world() -> bool:
	return _in_world


func _set_materials() -> void:
	# The same look with the world behind it as without: its own light, not the world's.
	block_material = _see_through_material if _seeing_through else _plain_material
	for chunk: MeshInstance3D in _chunks.values():
		chunk.material_override = block_material
	for depth: MeshInstance3D in _depths.values():
		depth.visible = not _seeing_through
	request_draw()


## Thin lines on the borders of parts (Settings "editor", "grid").
func set_grid(on: bool) -> void:
	_grid_shown = on
	for material: ShaderMaterial in [_plain_material, _see_through_material]:
		material.set_shader_parameter(&"grid", 1.0 if on else 0.0)
	request_draw()


## Light blue lines on the edges of every glass part (Settings "editor", "placement_indicators"), to help
## put panes where they should go, whatever their shape.
func set_glass_lines(on: bool) -> void:
	_glass_lines_shown = on
	for lines: MeshInstance3D in _glass_lines.values():
		lines.visible = on
	request_draw()


## Fades the bodies other than this one (UnpBuild.get_body_key()); -1: none.
func set_active_body(key: float) -> void:
	if _plain_material.get_shader_parameter(&"active_body") == key:
		return
	for material: ShaderMaterial in [_plain_material, _see_through_material]:
		material.set_shader_parameter(&"active_body", key)
	request_draw()


## The vehicle can be seen through (the logic, tune and stretch tools), apart from `parts` (those
## that can be linked or tuned, the one being stretched: UnpBuild.get_part()), which are drawn whole.
## `faint`: the rest has no lines on it (the tune tool, which goes through it to those parts).
func set_see_through(on: bool, build: UnpBuild = null, parts: Array[Dictionary] = [], faint := false) -> void:
	_see_through_material.set_shader_parameter(&"grid", 1.0 if _grid_shown and not faint else 0.0)
	for lines: MeshInstance3D in _glass_lines.values():
		lines.visible = _glass_lines_shown and not faint
	if on != _seeing_through:
		_seeing_through = on
		_set_materials()
	for old in _solid.get_children():
		old.queue_free()
	if not on or build == null:
		return
	for part in parts:
		var at: Vector3i = part.at
		var arrays := build.get_part_mesh(at, int(part.turn))
		if arrays.is_empty():
			continue
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = _plain_material
		var size := Vector3(VehicleDesign.box_of(part)) * VehicleDesign.GRID
		node.scale = Vector3.ONE * 1.004   # just over the see-through faces in the same place
		node.position = Vector3(at) * VehicleDesign.GRID - size * 0.002
		_solid.add_child(node)
	request_draw()


## Closed spaces (the volume tool): [arrays for ArrayMesh, Color, how strongly it is shown (0..1)]
## each, or [] for none.
## The material tool: [[parts ({at, shape, turn, size}), color]] each drawn over in its color, one
## mesh for each; `centre` (metres, or null for none) the middle of the weight, seen through all.
func show_materials(groups: Array, centre: Variant) -> void:
	for old in _materials.get_children():
		_materials.remove_child(old)
		old.queue_free()
	for group: Array in groups:
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		var any := false
		for part: Dictionary in group[0]:
			var meshes := _meshes_of(part)
			if (meshes[0] as ArrayMesh).get_surface_count() > 0:
				tool.append_from(meshes[0], 0, Transform3D(Basis.IDENTITY, Vector3(part.at) * VehicleDesign.GRID))
				any = true
		if not any:
			continue
		var node := MeshInstance3D.new()
		node.mesh = tool.commit()
		node.material_override = _overlay_material((group[1] as Color).lerp(Color.WHITE, 0.35), 0.32)   # washed out: the paint shows through
		_materials.add_child(node)
	if centre != null:
		var mark := MeshInstance3D.new()
		var ball := SphereMesh.new()
		ball.radius = 0.06
		ball.height = 0.12
		ball.radial_segments = 16
		ball.rings = 8
		mark.mesh = ball
		var look := _overlay_material(Color(1.0, 0.85, 0.2), 0.95)
		look.no_depth_test = true
		look.render_priority = 3
		mark.material_override = look
		mark.position = centre
		_materials.add_child(mark)
		var cross := MeshInstance3D.new()   # and lines through it along the three axes
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		for axis: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
			_bar(tool, -axis * 0.25, axis * 0.25, 0.008)
		cross.mesh = tool.commit()
		cross.material_override = look
		cross.position = centre
		_materials.add_child(cross)


func show_volumes(volumes: Array) -> void:
	for old in _volumes.get_children():
		_volumes.remove_child(old)
		old.queue_free()
	_volume_looks.clear()
	_volume_alphas.clear()
	_volume_lit = -1
	for one: Array in volumes:
		var look := ShaderMaterial.new()
		look.shader = VOLUME_SHADER
		look.render_priority = 10   # after the see-through vehicle
		look.set_shader_parameter(&"color", Color(one[1], float(one[2])))
		_volume_looks.append(look)
		_volume_alphas.append(float(one[2]))
		var arrays: Array = one[0]
		if arrays.is_empty():
			continue
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = look
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_volumes.add_child(node)
		var edges: PackedVector3Array = one[3]   # black lines where its walls fold, seen through all
		if edges.is_empty():
			continue
		var lines := []
		lines.resize(Mesh.ARRAY_MAX)
		lines[Mesh.ARRAY_VERTEX] = edges
		var line_mesh := ArrayMesh.new()
		line_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, lines)
		var outline := MeshInstance3D.new()
		outline.mesh = line_mesh
		outline.material_override = _volume_edge_look()
		outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_volumes.add_child(outline)
	request_draw()


func _volume_edge_look() -> StandardMaterial3D:
	if _edge_look == null:
		_edge_look = StandardMaterial3D.new()
		_edge_look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_edge_look.albedo_color = Color(0, 0, 0, 0.85)
		_edge_look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_edge_look.no_depth_test = true
		_edge_look.render_priority = 11   # over the spaces
	return _edge_look


## Makes one of the spaces shown stand out (-1: none).
func light_volume(index: int) -> void:
	if index == _volume_lit:
		return
	_volume_lit = index
	for i in _volume_looks.size():
		var alpha := _volume_alphas[i]
		var color: Color = _volume_looks[i].get_shader_parameter(&"color")
		color.a = minf(alpha + 0.3, 0.95) if i == index else alpha
		_volume_looks[i].set_shader_parameter(&"color", color)
	request_draw()


## Where cell 0 of the vehicle is in the area (metres), and where the area is in the world.
func place(in_area: Vector3, area: Transform3D) -> void:
	_area.position = -in_area
	if _in_world:
		var wanted := area * Transform3D(Basis.IDENTITY, in_area)
		if not frame.global_transform.is_equal_approx(wanted):
			frame.global_transform = wanted
			request_draw()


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
			_over.add_child(_others[who])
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

## `colors`: body key -> Color, to draw each body in a colour of its own (the bodies tool).
func show_all(build: UnpBuild, colors := {}) -> void:
	for chunk: MeshInstance3D in _chunks.values():
		chunk.queue_free()
	for depth: MeshInstance3D in _depths.values():
		depth.queue_free()
	for glass: MeshInstance3D in _glasses.values():
		glass.queue_free()
	for lines: MeshInstance3D in _glass_lines.values():
		lines.queue_free()
	_chunks.clear()
	_depths.clear()
	_glasses.clear()
	_glass_lines.clear()
	show_chunks(build, build.get_chunks(), colors)


func show_chunks(build: UnpBuild, chunks: Array, colors := {}) -> void:
	for at: Vector3i in chunks:
		var both := build.get_chunk_meshes(at)
		var arrays: Array = both[0]
		_show_glass(at, both[1], colors)
		_show_glass_lines(at, both[2])
		if arrays.is_empty():
			for nodes: Dictionary in [_chunks, _depths]:
				if nodes.has(at):
					nodes[at].queue_free()
					nodes.erase(at)
			continue
		if not colors.is_empty():
			arrays = _colored_by_body(arrays, colors)
		if not _chunks.has(at):
			var node := MeshInstance3D.new()
			node.material_override = block_material
			frame.add_child(node)
			_chunks[at] = node
			var depth := MeshInstance3D.new()
			depth.material_override = _depth_material
			depth.visible = not _seeing_through
			_over.add_child(depth)
			_depths[at] = depth
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		(_chunks[at] as MeshInstance3D).mesh = mesh
		(_depths[at] as MeshInstance3D).mesh = mesh
	request_draw()


func _show_glass(at: Vector3i, arrays: Array, colors: Dictionary) -> void:
	if arrays.is_empty():
		if _glasses.has(at):
			_glasses[at].queue_free()
			_glasses.erase(at)
		return
	if not colors.is_empty():
		arrays = _colored_by_body(arrays, colors)
	if not _glasses.has(at):
		var node := MeshInstance3D.new()
		node.material_override = _glass_material
		frame.add_child(node)
		_glasses[at] = node
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	(_glasses[at] as MeshInstance3D).mesh = mesh


func _show_glass_lines(at: Vector3i, points: PackedVector3Array) -> void:
	if points.is_empty():
		if _glass_lines.has(at):
			_glass_lines[at].queue_free()
			_glass_lines.erase(at)
		return
	if not _glass_lines.has(at):
		var node := MeshInstance3D.new()
		node.material_override = _glass_line_material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visible = _glass_lines_shown
		frame.add_child(node)
		_glass_lines[at] = node
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	(_glass_lines[at] as MeshInstance3D).mesh = mesh


static func _colored_by_body(arrays: Array, colors: Dictionary) -> Array:
	var bodies: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var painted := PackedColorArray()
	painted.resize(bodies.size())
	for i in bodies.size():
		painted[i] = colors.get(bodies[i].x, Color.GRAY)
	arrays[Mesh.ARRAY_COLOR] = painted
	return arrays


func get_meshes() -> Array[Mesh]:
	var out: Array[Mesh] = []
	for chunk: MeshInstance3D in _chunks.values():
		out.append(chunk.mesh)
	return out


# ------------------------------------------------------------------ what the tools show

## Parts as they would be ([{shape, turn, at: Vector3i}]): `edges` outlines them as well. Those
## with "refused" can't go there and are shown so.
func show_parts(parts: Array, color: Color, fill: float, edges := false) -> void:
	while _ghosts.size() < mini(parts.size(), MOST_MARKED):
		var node := MeshInstance3D.new()
		var lines := MeshInstance3D.new()
		node.add_child(lines)
		_ghost_fills.append(_overlay_material(Color.WHITE, 0.2))
		lines.material_override = _overlay_material(Color.WHITE, 1.0)
		_over.add_child(node)
		_ghosts.append(node)
	for i in _ghosts.size():
		var node := _ghosts[i]
		node.visible = i < parts.size()
		if not node.visible:
			continue
		var meshes := _meshes_of(parts[i])
		var lines: MeshInstance3D = node.get_child(0)
		node.mesh = meshes[0]
		var rim: ArrayMesh = _rim_of(parts[i]) if fill == 0.0 and not parts[i].get("refused", false) else null
		lines.mesh = meshes[1] if rim == null else rim
		(lines.material_override as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED if rim == null else BaseMaterial3D.CULL_FRONT
		node.material_override = _ghost_fills[i] if rim == null else _depth_material   # in front of its rim, also where the vehicle is see-through
		(lines.material_override as StandardMaterial3D).grow_amount = 0.002 if rim == null else RIM
		node.position = Vector3(parts[i].at) * VehicleDesign.GRID
		var shown: Color = REFUSED if parts[i].get("refused", false) else color
		_ghost_fills[i].albedo_color = Color(shown, maxf(fill, 0.25) if parts[i].get("refused", false) else fill)
		(lines.material_override as StandardMaterial3D).albedo_color = shown
		lines.visible = edges or parts[i].get("refused", false)


## The outline of the faces the paint tool would paint (UnpBuild.get_face_lines()), in its colour,
## or the side the stretch tool would drag. `key` says what they are: the mesh is made again only
## when it changes. `width`: of the lines, metres.
func show_face_lines(lines: PackedVector3Array, color: Color, key: String, width := 0.006) -> void:
	if _face_lines == null:
		_face_lines = MeshInstance3D.new()
		_face_lines.material_override = _overlay_material(Color.WHITE, 1.0)
		_over.add_child(_face_lines)
	_face_lines.visible = not lines.is_empty()
	if not _face_lines.visible:
		_face_lines_key = ""
		return
	(_face_lines.material_override as StandardMaterial3D).albedo_color = Color(color.lerp(Color.WHITE, 0.25) if color.get_luminance() < 0.2 else color, 1.0)
	if key == _face_lines_key:
		return
	_face_lines_key = key
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, lines.size() - 1, 2):
		_bar(tool, lines[i], lines[i + 1], width)
	_face_lines.mesh = tool.commit()


## Red outlines on parts that would be in the ground or in something else ([{at, shape, turn}]).
func show_clashes(parts: Array) -> void:
	_outline(parts, _clashes)


## The room a wheel needs (UnpBuild.get_wheel_room()), with red outlines on what is in its way; {} for none.
func show_room(room: Dictionary) -> void:
	for tire in _room.get_children():
		_room.remove_child(tire)
		tire.queue_free()
	_outline(room.get("parts", []), _room_parts)
	if room.is_empty():
		return
	if _room.get_parent() == null:
		_over.add_child(_room)
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.5
	mesh.bottom_radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 32
	mesh.rings = 0
	var look := _overlay_material(CLASH if not (room.parts as Array).is_empty() else ROOM, 0.12)
	for place: Transform3D in room.tires:
		var tire := MeshInstance3D.new()
		tire.mesh = mesh
		tire.material_override = look
		tire.transform = place
		_room.add_child(tire)


func _outline(parts: Array, marks: Array[MeshInstance3D]) -> void:
	while marks.size() < mini(parts.size(), MOST_MARKED):
		var lines := MeshInstance3D.new()
		var look := _overlay_material(CLASH, 1.0)
		look.no_depth_test = true   # also where they are in the ground
		lines.material_override = look
		_over.add_child(lines)
		marks.append(lines)
	for i in marks.size():
		var lines := marks[i]
		lines.visible = i < parts.size()
		if lines.visible:
			lines.mesh = _meshes_of(parts[i])[1]
			lines.position = Vector3(parts[i].at) * VehicleDesign.GRID


## A box between two cells (the first one outside): what is being deleted, or dragged out. Size 0
## hides it.
func show_box(low: Vector3i, high: Vector3i, color := DELETE) -> void:
	var box := AABB(Vector3(low) * VehicleDesign.GRID, Vector3(high - low) * VehicleDesign.GRID)
	_box.visible = box.has_volume()
	if _box.visible:
		(_box.mesh as BoxMesh).size = box.size + Vector3.ONE * 0.02
		_box.position = box.get_center()
		(_box.material_override as StandardMaterial3D).albedo_color = Color(color, 0.16)


## The selection of the select tool between two cells (the first one outside), with its handles;
## `lit`: the handle under the mouse (BuildSelection.HANDLES), or -1. `arrows_only`: without the
## handles of its sides (what is being pasted).
func show_selection(low: Vector3i, high: Vector3i, lit := -1, arrows_only := false) -> void:
	var box := AABB(Vector3(low) * VehicleDesign.GRID, Vector3(high - low) * VehicleDesign.GRID)
	_selection.visible = box.has_volume()
	if not _selection.visible:
		return
	var cube: MeshInstance3D = _selection.get_child(0)
	cube.scale = box.size + Vector3.ONE * 0.01
	cube.position = box.get_center()
	for i in BuildSelection.HANDLES.size():
		var handle: Node3D = _selection.get_child(i + 1)
		handle.position = BuildSelection.handle_point(box, i)
		handle.visible = i >= BuildSelection.ARROWS or not arrows_only
		if i >= BuildSelection.ARROWS:
			var axis := i - BuildSelection.ARROWS
			handle.scale = Vector3.ONE * selection_arrow_length(handle.position)
			for piece: MeshInstance3D in handle.get_children():
				(piece.material_override as StandardMaterial3D).albedo_color = ColorVision.axis(axis).lightened(0.55) if i == lit else ColorVision.axis(axis)
			continue
		handle.scale = Vector3.ONE * handle_size(handle.position) * (1.35 if i == lit else 1.0)
		((handle as MeshInstance3D).material_override as StandardMaterial3D).albedo_color = Color.WHITE if i == lit else SELECTION.lightened(0.2)


## Half the side of a handle at a point, in metres: the same on the screen however far it is.
func handle_size(at: Vector3) -> float:
	return maxf(camera.position.distance_to(at) * HANDLE, 0.004)


## How long the arrows that move the selection are, in metres: the same on the screen however far.
func selection_arrow_length(at: Vector3) -> float:
	return maxf(camera.position.distance_to(at) * 0.3, 0.12)


## `planes`: for x, y, z where the mirror stands (metres), or null; `lit`: one being moved, or -1.
func show_mirror(planes: Array, bounds: AABB, lit := -1) -> void:
	for axis in 3:
		var plane := _planes[axis]
		plane.visible = planes[axis] != null
		if plane.visible:
			var across := bounds.size
			(plane.mesh as QuadMesh).size = [Vector2(across.z, across.y), Vector2(across.x, across.z), Vector2(across.x, across.y)][axis] + Vector2.ONE * 1.6
			plane.position = bounds.get_center()
			plane.position[axis] = planes[axis]
			var look := plane.material_override as ShaderMaterial
			look.set_shader_parameter(&"color", Color(ColorVision.axis(axis), 0.26 if axis == lit else 0.1))
			look.set_shader_parameter(&"shift", Vector2(plane.position.dot(plane.basis.x), plane.position.dot(plane.basis.y)))


## The arrows of the move tool, or of a mirror plane being moved (only along `only`); `lit`: the
## axis under the mouse, or -1.
func show_arrows(shown: bool, at := Vector3.ZERO, lit := -1, only := -1) -> void:
	_arrows.visible = shown
	_area_lines.visible = shown and only < 0 and not _in_world
	if shown:
		_arrows.position = at
		_arrows.scale = Vector3.ONE * arrow_length(at)
		for axis in 3:
			_arrows.get_child(axis).visible = only < 0 or only == axis
			for part: MeshInstance3D in _arrows.get_child(axis).get_children():
				(part.material_override as StandardMaterial3D).albedo_color = ColorVision.axis(axis).lightened(0.55) if axis == lit else ColorVision.axis(axis)


func arrow_length(at: Vector3) -> float:
	return maxf(camera.position.distance_to(at) * 0.17, 0.05)


## Logic parts as they will look at spawn (ControlLook): [{kind, at, turn, settings (of the part),
## shares (where what moves is, 0..1), pins, name}].
func show_controls(controls: Array) -> void:
	var key := str(controls)
	if key == _controls_key:
		return
	_controls_key = key
	for old in _controls.get_children():
		old.queue_free()
	for control: Dictionary in controls:
		var own: Dictionary = control.settings
		var id: StringName = control.kind
		var setting := func(name: StringName, otherwise: Variant) -> Variant:
			var given: Variant = VehicleDesign.default_of(id, name)
			return own.get(name, otherwise if given == null else given)
		var look := ControlLook.make(id, control.at, control.turn, setting, 400.0, true)
		look.show_paints(control.get("paint", PackedInt32Array()))
		look.set_meta(&"at", control.at)
		var shares: Array = control.get("shares", [])
		for i in shares.size():
			look.show_share(float(shares[i]), i)
		look.show_pins(int(control.get("pins", 0)))
		look.show_name(str(control.get("name", "")))
		_controls.add_child(look)
	request_draw()


## The nearest piece of a control's look that takes one of its colours along a ray in the frame
## of the build (metres): {at (its part's cell), slot (1, 2), distance}, or empty.
func control_hit(from: Vector3, way: Vector3) -> Dictionary:
	var best := {}
	for look: ControlLook in _controls.get_children():
		if look.is_queued_for_deletion():
			continue
		var hit := look.colored_hit(from, way)
		if not hit.is_empty() and (best.is_empty() or hit.distance < best.distance):
			best = hit
			best.at = look.get_meta(&"at")
	return best


## The pistons of heavy duty joints, as built. `joints`: [{shape, at, turn, paint}].
func show_pistons(joints: Array) -> void:
	var key := str(joints)
	if key == _pistons_key:
		return
	_pistons_key = key
	for old in _pistons.get_children():
		old.queue_free()
	for joint: Dictionary in joints:
		for look in PistonLook.make_all(int(joint.shape), joint.at, int(joint.turn), joint.get("paint", PackedInt32Array()), true):
			_pistons.add_child(look)
	request_draw()


## Which way servos, hinges and carriages move (Settings "editor", "placement_indicators"): green for a positive
## angle, red for a negative one. `joints`: [{point, axis, up, radius, low, high}]: metres, and the
## angles it can turn to (Vehicle.angle_of: degrees, clockwise looking at the head).
func show_turns(joints: Array) -> void:
	_fill_turns(_turns, joints)


## The same for the part about to be placed (a servo or hinge under the mouse). Only made again when
## they change.
func show_ghost_turns(joints: Array) -> void:
	var key := str(joints)
	if key != _ghost_turns_key:
		_ghost_turns_key = key
		_fill_turns(_ghost_turns, joints)


## {point, axis, up, radius, low, high}: an arrow each way a joint turns, on top of everything; with
## `slides` (a carriage), straight arrows both ways along `axis` from `point`, green ahead; with `ring` (the
## coupling at the end of an engine) a green circle around `axis`.
func _fill_turns(holder: Node3D, joints: Array) -> void:
	for old in holder.get_children():
		old.queue_free()
	for joint: Dictionary in joints:
		if joint.get("ring", false):
			var ring := MeshInstance3D.new()
			var round := TorusMesh.new()
			round.outer_radius = float(joint.radius)
			round.inner_radius = float(joint.radius) - clampf(float(joint.radius) * 0.2, 0.014, 0.05)
			round.rings = 40
			round.ring_segments = 8
			ring.mesh = round
			var look := _overlay_material(ColorVision.positive(), 0.95)
			look.grow = false
			look.render_priority = 2
			ring.material_override = look
			ring.transform = Transform3D(Basis(Quaternion(Vector3.UP, joint.axis)) if absf((joint.axis as Vector3).y) < 0.9 else Basis.IDENTITY, joint.point)
			holder.add_child(ring)
			continue
		if joint.get("slides", false):
			for way: int in [1, -1]:
				var line := MeshInstance3D.new()
				line.mesh = _line_mesh(joint.axis * float(way), float(joint.radius))
				var look := _overlay_material(ColorVision.positive() if way > 0 else ColorVision.negative(), 0.95)
				look.grow = false
				look.render_priority = 2
				line.material_override = look
				line.position = joint.point
				holder.add_child(line)
			continue
		var both := float(joint.low) < -0.1 and float(joint.high) > 0.1
		var ways: Array = [1, -1] if both else ([1] if float(joint.high) > 0.1 else [-1])
		for way: int in ways:   # a positive angle turns the other way round the axis (clockwise)
			var arc := MeshInstance3D.new()
			arc.mesh = _arc_mesh(joint.axis, joint.up, float(joint.radius), -way)
			var look := _overlay_material(ColorVision.positive() if way > 0 else ColorVision.negative(), 0.95)
			look.grow = false
			look.render_priority = 2   # hidden behind what stands in front, like the parts
			arc.material_override = look
			arc.position = joint.point
			holder.add_child(arc)


## An arrow along a circle around `axis` that begins near `up`, turning `way` (1: by the right hand):
## a round tube with a cone at its end.
static func _arc_mesh(axis: Vector3, up: Vector3, radius: float, way: int) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := axis.normalized()
	var u := up.normalized()
	var v := a.cross(u)
	var thick := clampf(radius * 0.045, 0.006, 0.016)
	const SIDES := 8
	var rings: Array = []
	for i in 25:
		var angle := deg_to_rad(12.0 + i * 3.0) * way
		var out := u * cos(angle) + v * sin(angle)
		var ring: Array[Vector3] = []
		for k in SIDES:
			var turn := TAU * k / SIDES
			ring.append(out * radius + (a * cos(turn) + out * sin(turn)) * thick)
		rings.append(ring)
	for i in rings.size() - 1:
		for k in SIDES:
			var p: Vector3 = rings[i][k]
			var q: Vector3 = rings[i][(k + 1) % SIDES]
			var r: Vector3 = rings[i + 1][(k + 1) % SIDES]
			var t: Vector3 = rings[i + 1][k]
			for corner: Vector3 in [p, q, r, p, r, t]:
				tool.add_vertex(corner)
	var end_angle := deg_to_rad(12.0 + 24 * 3.0) * way
	var end_out := u * cos(end_angle) + v * sin(end_angle)
	var base := end_out * radius
	var along := a.cross(end_out) * float(way)   # the way round the circle at its end
	var tip := base + along * thick * 6.0
	for k in SIDES:   # the cone and its base
		var t0 := TAU * k / SIDES
		var t1 := TAU * (k + 1) / SIDES
		var p := base + (a * cos(t0) + end_out * sin(t0)) * thick * 2.6
		var q := base + (a * cos(t1) + end_out * sin(t1)) * thick * 2.6
		for corner: Vector3 in [p, q, tip, q, p, base]:
			tool.add_vertex(corner)
	return tool.commit()


## A straight arrow along `way` from near 0 to `length`: a round tube with a cone at its end.
static func _line_mesh(way: Vector3, length: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := way.normalized()
	var u := a.cross(Vector3.UP if absf(a.y) < 0.9 else Vector3.RIGHT).normalized()
	var v := a.cross(u)
	var thick := clampf(length * 0.06, 0.006, 0.016)
	const SIDES := 8
	var start := length * 0.15
	var end := length - thick * 6.0
	for k in SIDES:
		var t0 := TAU * k / SIDES
		var t1 := TAU * (k + 1) / SIDES
		var p := (u * cos(t0) + v * sin(t0)) * thick
		var q := (u * cos(t1) + v * sin(t1)) * thick
		for corner: Vector3 in [a * start + p, a * start + q, a * end + q, a * start + p, a * end + q, a * end + p]:
			tool.add_vertex(corner)
		for corner: Vector3 in [a * end + p * 2.6, a * end + q * 2.6, a * length, a * end + q * 2.6, a * end + p * 2.6, a * end]:
			tool.add_vertex(corner)
	return tool.commit()


## A square bar from `a` to `b`, `thick` from its middle (the area's frame, selection lines).
static func _bar(tool: SurfaceTool, a: Vector3, b: Vector3, thick: float) -> void:
	var along := b - a
	if along.length_squared() < 1e-12:
		return
	var side := along.cross(Vector3.UP if absf(along.normalized().y) < 0.9 else Vector3.RIGHT).normalized() * thick
	var other := along.normalized().cross(side)
	var ring: Array[Vector3] = [side, other, -side, -other]
	for i in 4:
		var p := ring[i]
		var q := ring[(i + 1) % 4]
		for corner: Vector3 in [a + p, a + q, b + q, a + p, b + q, b + p]:
			tool.add_vertex(corner)


# ------------------------------------------------------------------ making it

func _overlay_material(color: Color, alpha: float) -> StandardMaterial3D:
	var out := StandardMaterial3D.new()
	out.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	out.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	out.albedo_color = Color(color, alpha)
	out.disable_fog = true
	out.disable_receive_shadows = true
	out.cull_mode = BaseMaterial3D.CULL_DISABLED
	out.grow = true
	out.grow_amount = 0.002
	return out


## A part ({shape, turn, size?, setup?}) as ghosts are drawn: [its faces, its edges].
func _meshes_of(part: Dictionary) -> Array:
	var shape := int(part.shape)
	var turn := int(part.turn)
	var setup := int(part.get("setup", 0))
	var size := VehicleDesign.box_of(part)
	var key := "%d|%d|%s|%d" % [shape, turn, size, setup]
	if not _ghost_meshes.has(key):
		var arrays := UnpBuild.get_shape_mesh(shape, turn, size, setup)
		var faces := ArrayMesh.new()
		faces.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var info := UnpBuild.get_shape_info(shape)
		# Of an engine and its manifolds, which have thousands of edges: of what they take up.
		var outlined := int(info.engine) >= 0 or int(info.manifold) >= 0
		_ghost_meshes[key] = [faces, _bars(UnpBuild.get_shape_outline(shape, turn, setup)) if outlined else _edges(arrays)]
	return _ghost_meshes[key]


## The mesh that gives an engine or manifold that is there a line around all of it, null for other parts:
## itself with round normals, drawn a little larger and only from behind.
func _rim_of(part: Dictionary) -> ArrayMesh:
	var info := UnpBuild.get_shape_info(int(part.shape))
	if int(info.engine) < 0 and int(info.manifold) < 0:
		return null
	var key := "rim|%d|%d|%d" % [part.shape, part.turn, int(part.get("setup", 0))]
	if not _ghost_meshes.has(key):
		_ghost_meshes[key] = rim(UnpBuild.get_shape_mesh(part.shape, part.turn, Vector3i.ZERO, int(part.get("setup", 0))))
	return _ghost_meshes[key]


static func rim(arrays: Array) -> ArrayMesh:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var sums := {}
	for i in points.size():
		var at := points[i].snappedf(0.001)
		sums[at] = sums.get(at, Vector3.ZERO) + normals[i]
	for i in points.size():
		var round: Vector3 = (sums[points[i].snappedf(0.001)] as Vector3).normalized()
		normals[i] = round if round != Vector3.ZERO else normals[i]
	var own := []
	own.resize(Mesh.ARRAY_MAX)
	own[Mesh.ARRAY_VERTEX] = points
	own[Mesh.ARRAY_NORMAL] = normals
	own[Mesh.ARRAY_INDEX] = arrays[Mesh.ARRAY_INDEX]
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, own)
	return out


## Lines (two points each) as thin bars.
static func _bars(lines: PackedVector3Array) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, lines.size() - 1, 2):
		_bar(tool, lines[i], lines[i + 1], 0.006)
	return tool.commit()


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
		_bar(tool, key[0], key[1], 0.006)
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
		var material := _overlay_material(ColorVision.axis(axis), 1.0)
		material.grow = false
		material.no_depth_test = true
		material.render_priority = 10
		node.material_override = material
		out.add_child(node)
	out.basis = [Basis(Vector3.BACK, -PI / 2), Basis.IDENTITY, Basis(Vector3.RIGHT, PI / 2)][axis]
	return out


func _make_selection() -> void:
	var cube := MeshInstance3D.new()
	cube.mesh = BoxMesh.new()
	(cube.mesh as BoxMesh).size = Vector3.ONE
	cube.material_override = _overlay_material(SELECTION, 0.14)
	_selection.add_child(cube)
	for i in BuildSelection.HANDLES.size():
		if i >= BuildSelection.ARROWS:   # small arrows along x, y and z that move the whole box
			_selection.add_child(_make_arrow(i - BuildSelection.ARROWS))
			continue
		var handle := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3.ONE * 2.0
		handle.mesh = box
		var look := _overlay_material(SELECTION, 1.0)
		look.grow = false
		look.no_depth_test = true
		look.render_priority = 5
		handle.material_override = look
		_selection.add_child(handle)
	_selection.visible = false
	_over.add_child(_selection)


func _make_area() -> void:
	var material := _overlay_material(Color.WHITE, 1.0)
	material.vertex_color_use_as_albedo = true
	material.grow = false
	_area_lines.material_override = material
	_area_lines.visible = false
	_area.add_child(_area_lines)
	_area_edge.material_override = material
	_area.add_child(_area_edge)
	_over.add_child(_area)
	for i in 4:
		var end := _make_end(i % 2 == 0)
		_ends.append(end)
		(_over if i < 2 else _area).add_child(end)
	set_area(Vector3i.ONE * VehicleDesign.AREA)


## The area one can build in is this large (cells): its ground with a line every metre (shown with the
## move tool), a band all round its edge (always), which shows how far one can build, and which of its
## ends is the front.
func set_area(cells: Vector3i) -> void:
	if cells == _area_cells:
		return
	_area_cells = cells
	var side := Vector3(cells) * VehicleDesign.GRID
	var left := -(cells.x / 2) * VehicleDesign.GRID
	var right := left + side.x
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_LINES)
	for axis: int in [0, 2]:   # a line every metre, stronger every ten
		for i in floori(side[axis] + 0.01) + 1:
			tool.set_color(Color(0.1, 0.15, 0.25, 0.55 if i % 10 == 0 else 0.16))
			tool.add_vertex(Vector3(left + i, 0, 0) if axis == 0 else Vector3(left, 0, -i))
			tool.add_vertex(Vector3(left + i, 0, -side.z) if axis == 0 else Vector3(right, 0, -i))
	_area_lines.mesh = tool.commit()
	# The edges: a band that fades upward from the floor, one that fades downward from the ceiling
	# (the highest one can build), posts at the corners and thin lines between them.
	# Drawn a little outside the area itself, so that it never lies in one plane with a part or the
	# ground at the area's edge (they would flicker through each other).
	var band := SurfaceTool.new()
	band.begin(Mesh.PRIMITIVE_TRIANGLES)
	var out := EDGE_OUTSIDE
	var corners: Array[Vector3] = [Vector3(left - out, -out, out), Vector3(right + out, -out, out),
		Vector3(right + out, -out, -side.z - out), Vector3(left - out, -out, -side.z - out)]
	var up := Vector3.UP * minf(EDGE_HEIGHT, side.y * 0.1)
	var post := Vector3.UP * minf(4.0, side.y * 0.3)
	var top := Vector3.UP * (side.y + 2.0 * out)
	for i in 4:
		var a := corners[i]
		var b := corners[(i + 1) % 4]
		for point: Array in [[a, 0.55], [b, 0.55], [b + up, 0.0], [a, 0.55], [b + up, 0.0], [a + up, 0.0]]:
			band.set_color(Color(1.0, 0.78, 0.2, point[1]))
			band.add_vertex(point[0])
		for point: Array in [[a + top, 0.45], [b + top - up, 0.0], [b + top, 0.45], [a + top, 0.45], [a + top - up, 0.0], [b + top - up, 0.0]]:
			band.set_color(Color(1.0, 0.78, 0.2, point[1]))
			band.add_vertex(point[0])
		band.set_color(Color(1.0, 0.78, 0.2, 0.8))
		_bar(band, a, a + post, 0.05)
		_bar(band, a + top, a + top - post, 0.05)
		band.set_color(Color(1.0, 0.78, 0.2, 0.3))
		_bar(band, a, a + top, 0.02)
		_bar(band, a + top, b + top, 0.02)
	_area_edge.mesh = band.commit()
	var large := clampf(minf(side.x, side.z) * 0.035, 0.35, 3.0)   # just outside its edges, in the middle
	_place_end(_ends[2], Vector3((left + right) * 0.5, 0.0, -side.z), large)
	_place_end(_ends[3], Vector3((left + right) * 0.5, 0.0, 0.0), large)
	request_draw()


## Which end of the vehicle is its front, on the ground before and behind it: as large as it needs.
func show_ends(bounds: AABB, on: bool) -> void:
	_ends_shown = on
	var large := clampf(maxf(bounds.size.x, bounds.size.z) * 0.1, 0.2, 3.5)
	var middle := bounds.get_center().x
	_place_end(_ends[0], Vector3(middle, bounds.position.y, bounds.position.z), large)
	_place_end(_ends[1], Vector3(middle, bounds.position.y, bounds.end.z), large)
	_show_ends_near()


## Those of the area only from far enough away to be read as marks (the vehicle has its own).
func _show_ends_near() -> void:
	for i in _ends.size():
		var end := _ends[i]
		end.visible = _ends_shown and (i < 2 or _eye.global_position.distance_to(end.global_position) > end.scale.x * 14.0)


static func _place_end(end: Node3D, edge: Vector3, large: float) -> void:
	end.position = edge
	end.scale = Vector3.ONE * large


## The mark of a front or a back, one unit large, to be put at the middle of an edge, flat on the
## ground: an arrow that points ahead (-z), or a bar.
func _make_end(front: bool) -> Node3D:
	var end := Node3D.new()
	var color := FRONT if front else BACK
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var outline := PackedVector2Array([Vector2(0.0, -1.0), Vector2(0.8, 0.0), Vector2(0.32, 0.0), Vector2(0.32, 0.8), Vector2(-0.32, 0.8), Vector2(-0.32, 0.0), Vector2(-0.8, 0.0)]) if front \
		else PackedVector2Array([Vector2(-0.8, -0.16), Vector2(0.8, -0.16), Vector2(0.8, 0.16), Vector2(-0.8, 0.16)])
	var corners := Geometry2D.triangulate_polygon(outline)
	for i in corners:
		tool.add_vertex(Vector3(outline[i].x, 0.0, outline[i].y))
	var mark := MeshInstance3D.new()
	mark.mesh = tool.commit()
	var look := _overlay_material(color, 0.9)
	look.grow = false
	look.cull_mode = BaseMaterial3D.CULL_DISABLED
	mark.material_override = look
	mark.position.z = -1.5 if front else 0.75
	end.add_child(mark)
	return end


## A picture of some meshes, seen from above one corner. Waits for the next frame.
static func take_picture(host: Node, meshes: Array[Mesh], bounds: AABB) -> Image:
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
	var material := ShaderMaterial.new()   # without the grid and faded bodies of the editor
	material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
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
