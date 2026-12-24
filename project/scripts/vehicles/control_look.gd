class_name ControlLook
extends Node3D
## What a knob, dial, switch, slider panel, light or processor shows besides its shape, the same in
## the vehicle editor (EditorStage, as at spawn) and in the world (Vehicle, as it is): what moves on
## it, its marks, the backlight of a dial or knob, a light's bulb and the light it gives, a
## processor's pins (one for each input linked), name and tag. PartVisuals has the meshes. It stands
## at the part's frame on what carries it.

const KINDS: Array[StringName] = [&"knob", &"dial", &"switch", &"slider", &"light", &"processor", &"processor_1x2", &"processor_2x2"]
const LIGHT_ENERGY := 3.0          # at brightness 100
const LIGHT_FADES_FROM := 90.0     # metres: a light's light fades out beyond this
const LABEL_SEEN_UP_TO := 25.0     # metres
const LABEL_COLOR := Color(0.93, 0.94, 0.96)
const NAME_FILL := 0.86            # of a processor's top the longest name may take, across
const NAME_HIGH := 0.3             # and of it along, the most

static var _glow_material: ShaderMaterial

var kind: StringName
var _moving: Array[MeshInstance3D] = []
var _still: MeshInstance3D
var _lamp: Light3D
var _name: Label3D
var _tag: Label3D
var _size := Vector3i.ONE          # cells, of the part as it is built (not turned)
var _count := 1                    # sliders shown
var _seen_up_to := 400.0


static func is_dressed(id: StringName) -> bool:
	return id in KINDS


## The look of a part of kind `id` that begins at `at`, turned by `turn`. `setting`: (setting,
## otherwise) -> its value, as LogicPorts asks for them.
static func make(id: StringName, at: Vector3i, turn: int, setting: Callable, seen_up_to := 400.0) -> ControlLook:
	var look := ControlLook.new()
	look.kind = id
	look._seen_up_to = seen_up_to
	look.transform = PartVisuals.frame_of(at, turn)
	look._size = UnpBuild.get_shape_size(PartCatalog.number_of(id), 0)
	look._dress(setting)
	return look


func _dress(setting: Callable) -> void:
	if _glow_material == null:
		_glow_material = ShaderMaterial.new()
		_glow_material.shader = preload("res://assets/shaders/control_glow.gdshader")
	if LogicKeys.is_processor(kind):
		_still = _mesh(ArrayMesh.new(), null)   # its pins: show_pins()
		_name = _label(48)
		_tag = _label(32)
		return
	if kind == &"slider":
		_count = LogicPorts.slider_count(setting)
	for i in _count:
		_moving.append(_mesh(PartVisuals.moving_mesh(kind), _glow_material))
	var still := PartVisuals.still_mesh(kind, _count)
	if still.get_surface_count() > 0:
		_still = _mesh(still, null)
	if kind == &"light":
		var spot: bool = setting.call(&"spot", false) == true
		_lamp = SpotLight3D.new() if spot else OmniLight3D.new()
		_lamp.position = PartVisuals.BULB_AT * UnpBuild.get_grid()
		var reach := clampf(float(setting.call(&"reach", 10.0)), 1.0, 40.0)
		if spot:
			var lamp := _lamp as SpotLight3D
			lamp.rotation = Vector3(PI * 0.5, 0.0, 0.0)   # from -z to up, out of the hollow
			lamp.spot_range = reach
			lamp.spot_angle = clampf(float(setting.call(&"angle", 40.0)), 5.0, 80.0) * 0.5
		else:
			(_lamp as OmniLight3D).omni_range = reach
		_lamp.light_energy = LIGHT_ENERGY * clampf(float(setting.call(&"brightness", 50.0)), 0.0, 100.0) * 0.01
		_lamp.shadow_enabled = false
		_lamp.distance_fade_enabled = true
		_lamp.distance_fade_begin = LIGHT_FADES_FROM
		_lamp.distance_fade_length = 20.0
		_lamp.visible = false
		add_child(_lamp)
	for i in _moving.size():
		show_share(0.0, i)


func _mesh(mesh: Mesh, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material   # null: those of the mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if material == null else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.visibility_range_end = _seen_up_to
	add_child(node)
	return node


func _label(size: int) -> Label3D:
	var label := Label3D.new()
	label.font_size = size
	label.outline_size = maxi(4, roundi(size / 6.0))
	label.modulate = LABEL_COLOR
	label.outline_modulate = Color(0.04, 0.045, 0.05)
	label.shaded = true
	label.double_sided = false
	label.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	label.visibility_range_end = minf(LABEL_SEEN_UP_TO, _seen_up_to)
	label.visible = false
	add_child(label)
	return label


## Where what moves is: `share` of the way from its lowest (0) to its highest (1). `i`: which
## slider of a panel.
func show_share(share: float, i := 0) -> void:
	if i < 0 or i >= _moving.size():
		return
	var turned := PartVisuals.turned_by(kind, share)
	if kind == &"slider":
		turned.origin.x += (PartVisuals.slider_x(i, _count) - 0.5) * UnpBuild.get_grid()
	if _moving[i].transform != turned:
		_moving[i].transform = turned


## A dial's or knob's backlight, 0 (dark) to 1.
func show_glow(amount: float) -> void:
	if kind != &"dial" and kind != &"knob":
		return
	amount = clampf(amount, 0.0, 1.0) if is_finite(amount) else 0.0
	_set_parameter(_moving[0], &"glow", amount)
	_set_parameter(_still, &"glow", amount)


static func _set_parameter(node: GeometryInstance3D, name: StringName, value: Variant) -> void:
	if node != null and node.get_instance_shader_parameter(name) != value:   # null until it is set
		node.set_instance_shader_parameter(name, value)


## A light lit in `color`, or dark (black).
func show_lit(color: Color) -> void:
	if _lamp == null:
		return
	var lit := color.get_luminance() > 0.001
	var linear := color.srgb_to_linear()
	_set_parameter(_moving[0], &"glow", 1.0 if lit else 0.0)
	_set_parameter(_moving[0], &"glow_color", Vector3(linear.r, linear.g, linear.b))
	_lamp.visible = lit
	if lit and _lamp.light_color != color:
		_lamp.light_color = color


## A processor's pins: one for each of `count` inputs, shared out round its sides from the front.
func show_pins(count: int) -> void:
	if _still == null or not LogicKeys.is_processor(kind):
		return
	var room := [_size.x * PartVisuals.PINS_EACH, _size.z * PartVisuals.PINS_EACH, _size.x * PartVisuals.PINS_EACH, _size.z * PartVisuals.PINS_EACH]
	var pins := [0, 0, 0, 0]
	var left := mini(count, room[0] + room[1] + room[2] + room[3])
	var turn := 0
	while left > 0:
		var side: int = [0, 2, 1, 3][turn % 4]   # front, back, right, left, front ...
		if pins[side] < room[side]:
			pins[side] += 1
			left -= 1
		turn += 1
	_still.mesh = PartVisuals.pins_mesh(Vector2i(_size.x, _size.z), PackedInt32Array([pins[0], pins[1], pins[2], pins[3]]))


## A processor's name across its top, and its tag in a corner ("" for none).
func show_name(text: String, tag: String) -> void:
	if _name == null:
		return
	var grid := UnpBuild.get_grid()
	var top := 0.5 + 0.004   # cells: just over its top (parts.cpp)
	var across := float(maxi(_size.x, _size.z))   # the name goes along the longer side
	var along := float(mini(_size.x, _size.z))
	var turned := Basis(Vector3.UP, PI * 0.5) if _size.z > _size.x else Basis()
	var flat := turned * Basis(Vector3.RIGHT, -PI * 0.5)   # lying on the top, read from +z (or +x)
	for label: Label3D in [_name, _tag]:
		label.basis = flat
	_name.text = text
	_name.visible = not text.is_empty()
	if _name.visible:   # as large as fits
		var font := _name.font if _name.font != null else ThemeDB.fallback_font
		var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _name.font_size)
		var fits := minf((across - 0.28) * NAME_FILL * grid / maxf(size.x, 1.0), along * NAME_HIGH * grid / maxf(size.y, 1.0))
		_name.pixel_size = fits
		_name.position = Vector3(_size.x * 0.5, top, _size.z * 0.5) * grid
	_tag.text = tag
	_tag.visible = not tag.is_empty()
	if _tag.visible:   # small, in the corner to the right of the name and below it
		_tag.pixel_size = along * 0.11 * grid / float(_tag.font_size)
		_tag.position = Vector3(_size.x - 0.2, top, 0.2 if _size.z > _size.x else _size.z - 0.2) * grid
		_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_tag.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
