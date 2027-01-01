class_name PartIcons
extends SubViewport
## Pictures of all parts, taken in one go: get_icon() gives a piece of that picture. They are in the
## paint chosen (set_tint(), taken again), with what logic parts show besides their shape
## (ControlLook) in its own colours, as they will be once placed.

const SIDE := 256      # pixels of one picture
const COLUMNS := 8

var _places := {}      # part id -> number
var _material := ShaderMaterial.new()
var _glass := StandardMaterial3D.new()   # see-through, in the paint
var _tint := 0xFFFFFF


func _init() -> void:
	own_world_3d = true
	transparent_bg = true
	msaa_3d = Viewport.MSAA_4X
	render_target_update_mode = SubViewport.UPDATE_ONCE
	var rows := ceili(PartCatalog.PARTS.size() / float(COLUMNS))
	size = Vector2i(COLUMNS, rows) * SIDE
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = rows
	camera.position = Vector3(COLUMNS * 0.5, -rows * 0.5, 10.0)
	add_child(camera)
	_material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
	_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glass.cull_mode = BaseMaterial3D.CULL_DISABLED   # its far side through its near one
	_glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED   # (there are no lights here)
	_set_glass_tint(_tint)
	var turn := Basis.from_euler(Vector3(deg_to_rad(28.0), 0.0, 0.0)) * Basis.from_euler(Vector3(0.0, deg_to_rad(-122.0), 0.0))
	for id: StringName in PartCatalog.PARTS:
		var number := _places.size()
		_places[id] = number
		var shape := PartCatalog.number_of(id)
		var picture := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		var meshes := UnpBuild.get_shape_meshes(shape, 0)   # glass apart, to be seen through
		for k in 2:
			if not (meshes[k] as Array).is_empty():
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, meshes[k])
				mesh.surface_set_material(mesh.get_surface_count() - 1, _material if k == 0 else _glass)
		picture.mesh = mesh
		# The shader goes by the part's own directions, so a part keeps its light however it is turned.
		var middle := Vector3(UnpBuild.get_shape_size(shape, 0)) * VehicleDesign.GRID * 0.5
		var large := middle.length() * 2.0 * 0.82
		if LogicPorts.is_engine(id) or VehicleEditor.is_manifold(id):   # not as large as their cells
			middle = mesh.get_aabb().get_center()
			large = mesh.get_aabb().size.length() * 0.9
		var scaled := turn * (0.66 / large)
		if VehicleEditor.PLACED_FLIPPED.has(id):   # upside down, as they are placed: their pistons on top
			scaled = scaled * Basis(Vector3.BACK, PI)
			var paint := PackedInt32Array()
			paint.resize(UnpBuild.get_shape_paints(shape))
			paint.fill(0x5A6068)
			for look in PistonLook.make_all(shape, Vector3i.ZERO, 0, paint, true):
				picture.add_child(look)
		picture.transform = Transform3D(scaled, Vector3(number % COLUMNS + 0.5, -(number / COLUMNS) - 0.5, 0.0) - scaled * middle)
		add_child(picture)
		if ControlLook.is_dressed(id):   # as it is placed: at its lowest, a dial and a light dark
			var setting := func(setting: StringName, otherwise: Variant) -> Variant:
				var given: Variant = VehicleDesign.default_of(id, setting)
				return otherwise if given == null else given
			picture.add_child(ControlLook.make(id, Vector3i.ZERO, 0, setting, 400.0, true))


## The paint new parts get (0xRRGGBB): the pictures are taken again in it.
func set_tint(color: int) -> void:
	if color == _tint:
		return
	_tint = color
	_material.set_shader_parameter(&"tint", Color.hex((color << 8) | 0xFF))
	_set_glass_tint(color)
	render_target_update_mode = SubViewport.UPDATE_ONCE


func _set_glass_tint(color: int) -> void:
	_glass.albedo_color = Color(Color.hex((color << 8) | 0xFF).lerp(Color(0.85, 0.93, 1.0), 0.4), 0.4)


func get_icon(id: StringName) -> Texture2D:
	if not _places.has(id):
		return null
	var out := AtlasTexture.new()
	out.atlas = get_texture()
	out.region = Rect2(Vector2(_places[id] % COLUMNS, _places[id] / COLUMNS) * SIDE, Vector2.ONE * SIDE)
	return out
