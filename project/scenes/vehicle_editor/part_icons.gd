class_name PartIcons
extends SubViewport
## Pictures of all parts, taken once in one go: get_icon() gives a piece of that picture.

const SIDE := 256      # pixels of one picture
const COLUMNS := 8

var _places := {}      # part id -> number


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
	var material := ShaderMaterial.new()
	material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
	var turn := Basis.from_euler(Vector3(deg_to_rad(28.0), 0.0, 0.0)) * Basis.from_euler(Vector3(0.0, deg_to_rad(-122.0), 0.0))
	for id: StringName in PartCatalog.PARTS:
		var number := _places.size()
		_places[id] = number
		var shape := PartCatalog.number_of(id)
		var picture := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, UnpBuild.get_shape_mesh(shape, 0))
		picture.mesh = mesh
		picture.material_override = material
		# The shader goes by the part's own directions, so a part keeps its light however it is turned.
		var middle := Vector3(UnpBuild.get_shape_size(shape, 0)) * VehicleDesign.GRID * 0.5
		var scaled := turn * (0.66 / (middle.length() * 2.0 * 0.82))
		picture.transform = Transform3D(scaled, Vector3(number % COLUMNS + 0.5, -(number / COLUMNS) - 0.5, 0.0) - scaled * middle)
		add_child(picture)


func get_icon(id: StringName) -> Texture2D:
	if not _places.has(id):
		return null
	var out := AtlasTexture.new()
	out.atlas = get_texture()
	out.region = Rect2(Vector2(_places[id] % COLUMNS, _places[id] / COLUMNS) * SIDE, Vector2.ONE * SIDE)
	return out
