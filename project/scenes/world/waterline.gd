class_name Waterline
extends MeshInstance3D
## The camera right at the water's surface: the picture is split where the surface crosses a small
## lens in front of it (waterline.gdshader), so going in and out of the water is a line that sweeps
## across the view, not the whole view changing at once. WorldView counts the camera as under water
## only once all of the lens is (under_whole()); until then this draws the water over the part below.

const LENS := 0.2   # m in front of the camera

var _material := ShaderMaterial.new()


func _init() -> void:
	_material.shader = preload("res://assets/shaders/waterline.gdshader")
	_material.render_priority = 120   # after the sea and the clouds' screen
	_material.set_shader_parameter(&"lens", LENS)
	mesh = QuadMesh.new()
	material_override = _material
	custom_aabb = AABB(Vector3.ONE * -1e8, Vector3.ONE * 2e8)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	visible = false


## How far the lens reaches up and down from the camera (m), along `up`.
static func reach(camera: Camera3D, up: Vector3) -> Vector2:
	var aspect := camera.get_viewport().get_visible_rect().size.aspect() if camera.is_inside_tree() else 16.0 / 9.0
	var half := tan(deg_to_rad(camera.fov) * 0.5)
	var highest := -1.0
	var lowest := 1.0
	for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(0, 1), Vector2(0, -1)]:
		var ray := camera.global_basis * Vector3(corner.x * half * aspect, corner.y * half, -1.0)   # to the flat lens
		highest = maxf(highest, ray.dot(up))
		lowest = minf(lowest, ray.dot(up))
	return Vector2(maxf(highest, 0.0), maxf(-lowest, 0.0)) * LENS


## Shows the split while the surface crosses the lens. `below`: m the camera is under the surface
## (< 0 above it); `normal`: the surface's (world space); `underwater`: WorldView's say.
func show_for(camera: Camera3D, below: float, normal: Vector3, up: Vector3, underwater: bool, density: float, water: Vector3) -> void:
	var lens := reach(camera, up)
	visible = not underwater and below > -(lens.y + 0.05) and below < lens.x + 0.3
	if not visible:
		return
	global_position = camera.global_position
	var view := camera.global_basis.inverse()
	var n := (view * normal).normalized()
	var point := view * (up * below)   # a place on the surface, from the camera
	_material.set_shader_parameter(&"plane", Vector4(n.x, n.y, n.z, -n.dot(point)))
	_material.set_shader_parameter(&"density", density)
	_material.set_shader_parameter(&"water_color", water)
