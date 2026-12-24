class_name PartIcons
extends SubViewport
## Pictures of all parts, taken in one go: get_icon() gives a piece of that picture. They are in the
## paint chosen (set_tint(), taken again), with what logic parts show besides their shape
## (ControlLook) in its own colours, as they will be once placed.

const SIDE := 256      # pixels of one picture
const COLUMNS := 8

var _places := {}      # part id -> number
var _material := ShaderMaterial.new()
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
	var turn := Basis.from_euler(Vector3(deg_to_rad(28.0), 0.0, 0.0)) * Basis.from_euler(Vector3(0.0, deg_to_rad(-122.0), 0.0))
	for id: StringName in PartCatalog.PARTS:
		var number := _places.size()
		_places[id] = number
		var shape := PartCatalog.number_of(id)
		var picture := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, UnpBuild.get_shape_mesh(shape, 0))
		picture.mesh = mesh
		picture.material_override = _material
		# The shader goes by the part's own directions, so a part keeps its light however it is turned.
		var middle := Vector3(UnpBuild.get_shape_size(shape, 0)) * VehicleDesign.GRID * 0.5
		var scaled := turn * (0.66 / (middle.length() * 2.0 * 0.82))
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
	render_target_update_mode = SubViewport.UPDATE_ONCE


func get_icon(id: StringName) -> Texture2D:
	if not _places.has(id):
		return null
	var out := AtlasTexture.new()
	out.atlas = get_texture()
	out.region = Rect2(Vector2(_places[id] % COLUMNS, _places[id] / COLUMNS) * SIDE, Vector2.ONE * SIDE)
	return out
