class_name ControlLook
extends Node3D
## What a knob, dial, switch, button, slider panel, light or processor shows besides its shape, the same in
## the vehicle editor (EditorStage, as at spawn), its part pictures (PartIcons) and the world
## (Vehicle, as it is): what moves on it, its marks, a dial's face that lights up, a light's bulb and
## the light it gives, a processor's pins (one for each input linked) and name. PartVisuals has the
## meshes. It stands at the part's frame on what carries it.
##
## Its pieces are drawn as the parts themselves are: the vehicle's material in the world (lit, with
## shadows) and the editor's (vehicle_block.gdshader) in the editor, in the colours of their corners,
## which are the part's own colours (show_colors()) baked into each mesh. What a lamp shines through
## (a light's dome, an indicator's lens, a bulb's glass) and a dial's face are see-through glass of
## its own (lamp_glass.gdshader, lamp_glass_flat.gdshader), in its colour while off.
##
## `flat` (the editor and its pictures): drawn without lights, as the editor draws parts, and a light
## gives none.
##
## In the world what moves goes smoothly to where it is put (show_share(), about a tenth of a
## second), so a switch flips and a button sinks instead of jumping; what the part gives changes at
## once all the same. Flat ones, and the first place shown, are put there at once.

const KINDS: Array[StringName] = [&"knob", &"dial", &"switch", &"button", &"slider", &"light", &"indicator", &"bulb", &"processor", &"processor_1x2", &"processor_2x2"]
const LIGHT_ENERGY := 6.0          # at brightness 100, white
const SPOT_ENERGY := 14.0          # the same of a spotlight, all of it ahead
const LIGHT_THINS := 0.6           # how quickly the light gets weaker on its way (1: as one over the distance)
const LIGHT_FADES_FROM := 270.0    # metres: a light's light fades out beyond this
const LABEL_SEEN_UP_TO := 25.0     # metres
const LABEL_COLOR := Color(0.93, 0.94, 0.96)
const NAME_ACROSS := 0.82          # of a processor's top across (less its edges) its name may take
const NAME_EDGES := 0.28           # cells of the top that aren't flat (parts.cpp)
const EASING := 25.0               # how fast what moves follows: 1 - e^(-EASING t) of the way after t seconds
const FLARE_SEEN_UP_TO := 3000.0   # metres: a lit lamp's far glow (lamp_flare.gdshader)
const BEAM_SEEN_UP_TO := 400.0     # and its light in fog or rain (lamp_beam.gdshader)
const BEAM_ENERGY := 3.0            # its strength next to the light on what the lamp shines at
const BEAM_SHADER := preload("res://assets/shaders/lamp_beam.gdshader")
const FLARE_SHADER := preload("res://assets/shaders/lamp_flare.gdshader")

static var _materials := {}        # name -> Material

var kind: StringName
var _flat := false
var _moving: Array[MeshInstance3D] = []
var _still: MeshInstance3D
var _moving_base: Mesh             # the meshes as made, white where they take the part's colours
var _still_base: Mesh
var _face: MeshInstance3D          # a dial's, which lights up
var _lamp: Light3D
var _beam: MeshInstance3D          # its light in the air, in fog and rain
var _flare: MeshInstance3D         # a light's or a bulb's glow seen from far off
var _style := 0                    # how it looks (VehicleDesign.PART_SETTINGS)
var _name: Label3D
var _size := Vector3i.ONE          # cells, of the part as it is built (not turned)
var _count := 1                    # sliders shown
var _shares: Array[float] = []     # where each of _moving is shown ...
var _goals: Array[float] = []      # ... and where it is going
var _placed: Array[bool] = []      # shown somewhere by show_share() yet: the first place isn't eased into
var _seen_up_to := 400.0
var _colors: Array[Color] = []     # the part's own colours its pieces take (show_colors())


static func is_dressed(id: StringName) -> bool:
	return id in KINDS


## The look of a part of kind `id` that begins at `at`, turned by `turn`. `setting`: (setting,
## otherwise) -> its value, as LogicPorts asks for them.
static func make(id: StringName, at: Vector3i, turn: int, setting: Callable, seen_up_to := 400.0, flat := false) -> ControlLook:
	var look := ControlLook.new()
	look.kind = id
	look._flat = flat
	look._seen_up_to = seen_up_to
	look.transform = PartVisuals.frame_of(at, turn)
	look._size = UnpBuild.get_shape_size(PartCatalog.number_of(id), 0)
	look._dress(setting)
	return look


## The material of what parts show besides their shape (PistonLook too): that of the parts
## themselves, `flat` as the editor draws them.
static func material_of(flat: bool) -> Material:
	if not flat:
		return MaterialLibrary.get_material(&"vehicle")
	if not _materials.has(&"flat"):
		var material := ShaderMaterial.new()
		material.shader = preload("res://assets/shaders/vehicle_block.gdshader")
		_materials[&"flat"] = material
	return _materials[&"flat"]


## The glass a lamp shines through, and a dial's face (`flat`: in the editor).
static func glass_of(flat: bool) -> ShaderMaterial:
	var name := &"glass_flat" if flat else &"glass"
	if not _materials.has(name):
		var material := ShaderMaterial.new()
		material.shader = preload("res://assets/shaders/lamp_glass_flat.gdshader") if flat else preload("res://assets/shaders/lamp_glass.gdshader")
		_materials[name] = material
	return _materials[name]


func _dress(setting: Callable) -> void:
	set_process(false)   # only while something moves (show_share())
	var own := material_of(_flat)
	if LogicKeys.is_processor(kind):
		_still = _mesh(ArrayMesh.new(), own)   # its pins: show_pins()
		_name = _label()
		return
	if kind == &"slider":
		_count = LogicPorts.slider_count(setting)
	_style = int(setting.call(&"style", 0.0))
	var glass: bool = kind in LogicKeys.LAMPS
	_moving_base = PartVisuals.moving_mesh(kind, _style)
	for i in _count:
		_moving.append(_mesh(_moving_base, glass_of(_flat) if glass else own, not glass))
	var still := PartVisuals.still_mesh(kind, _count, _style)
	if still.get_surface_count() > 0:
		var marks := PartVisuals.has_marks(kind)
		_still_base = null if marks else still
		_still = _mesh(still, PartVisuals.marks_material(kind, _flat) if marks else own, not marks)
	if kind == &"dial":
		_face = _mesh(PartVisuals.face_mesh(), glass_of(_flat))
	if (kind == &"light" or kind == &"bulb") and not _flat:   # an indicator only glows
		var spot: bool = kind == &"light" and setting.call(&"spot", false) == true
		_lamp = SpotLight3D.new() if spot else OmniLight3D.new()
		_lamp.position = PartVisuals.lamp_at(kind) * UnpBuild.get_grid()
		var reach := clampf(float(setting.call(&"reach", 30.0)), 1.0, 120.0)
		if spot:
			var lamp := _lamp as SpotLight3D
			lamp.rotation = Vector3(PI * 0.5, 0.0, 0.0)   # from -z to up, out of the hollow
			lamp.spot_range = reach
			lamp.spot_attenuation = LIGHT_THINS
			lamp.spot_angle = clampf(float(setting.call(&"angle", 40.0)), 5.0, 80.0) * 0.5
		else:
			(_lamp as OmniLight3D).omni_range = reach
			(_lamp as OmniLight3D).omni_attenuation = LIGHT_THINS
		var share := clampf(float(setting.call(&"brightness", 50.0)), 0.0, 100.0) * 0.01
		_lamp.light_energy = (SPOT_ENERGY if spot else LIGHT_ENERGY) * share
		_lamp.shadow_enabled = false
		_lamp.distance_fade_enabled = true
		_lamp.distance_fade_begin = LIGHT_FADES_FROM
		_lamp.distance_fade_length = 60.0
		_lamp.visible = false
		add_child(_lamp)
		_flare = _make_flare(_lamp.position, share)
		_beam = _make_beam(_lamp.position, reach, (_lamp as SpotLight3D).spot_angle if spot else 0.0)
	for i in _moving.size():
		_shares.append(0.0)
		_goals.append(0.0)
		_placed.append(false)
		_put(i, 0.0)
	var info := UnpBuild.get_shape_info(PartCatalog.number_of(kind))
	var placed: Array[Color] = []
	for color: int in info.get("decor_colors", PackedInt32Array()):
		placed.append(Color.hex((color << 8) | 0xFF) if color >= 0 and color <= 0xFFFFFF else Color.WHITE)
	show_colors(placed)


## The colours of the part's own that its pieces take (parts.cpp: Shape::decor, as its last
## paints): what one holds, or a lamp's lens, glass or dome (its colour while off), then what that
## stands in. Baked into the corners of its meshes (PartVisuals.colored()).
func show_colors(colors: Array[Color]) -> void:
	if colors == _colors:
		return
	_colors = colors.duplicate()
	var alpha := PartVisuals.GLASS_ALPHA if kind in LogicKeys.LAMPS else 1.0
	for node in _moving:
		node.mesh = PartVisuals.colored(_moving_base, _colors, alpha)
	if _still_base != null:
		_still.mesh = PartVisuals.colored(_still_base, _colors)


## The colours of the part's own from all its paints (UnpBuild.get_part()'s "paint"), as placed if
## it has fewer.
func show_paints(paints: PackedInt32Array) -> void:
	var info := UnpBuild.get_shape_info(PartCatalog.number_of(kind))
	var from := int(info.get("decor_from", 0))
	var colors := _colors.duplicate()
	for slot in colors.size():
		if from + slot < paints.size():
			colors[slot] = Color.hex((paints[from + slot] << 8) | 0xFF)
	show_colors(colors)


## The nearest of its pieces that take a colour of the part (show_colors()) along the ray from
## `from` going `way` (unit long), in the frame of what carries it: {distance, slot (1, 2)}, or
## empty.
func colored_hit(from: Vector3, way: Vector3) -> Dictionary:
	var best := {}
	for node: MeshInstance3D in _moving + ([_still] if _still_base != null else []):
		var into := (transform * node.transform).affine_inverse()
		var start := into * from
		var along := into.basis * way   # the frames don't scale: as long
		if not node.mesh.get_aabb().grow(0.01).intersects_ray(start, along):
			continue
		var faces: Array = PartVisuals.slot_faces(_still_base if node == _still else _moving_base)
		var corners: PackedVector3Array = faces[0]
		var slots: PackedByteArray = faces[1]
		for t in slots.size():
			var hit: Variant = Geometry3D.ray_intersects_triangle(start, along, corners[t * 3], corners[t * 3 + 1], corners[t * 3 + 2])
			if hit != null:
				var distance := start.distance_to(hit)
				if best.is_empty() or distance < best.distance:
					best = {"distance": distance, "slot": int(slots[t])}
	return best




## The glow of a lit lamp from far off, at `at`, as strong as `strength` (its brightness, 0 to 1).
## Its light only reaches `reach` and fades out past LIGHT_FADES_FROM, but this is seen as far as
## FLARE_SEEN_UP_TO, as a point; a wall in the way hides it.
func _make_flare(at: Vector3, strength: float) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var material := ShaderMaterial.new()
	material.shader = FLARE_SHADER
	material.render_priority = 101   # after the fog (CloudLayer), which covers the sky behind it: it dims itself
	quad.material = material
	var node := MeshInstance3D.new()
	node.mesh = quad
	node.position = at
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.visibility_range_end = FLARE_SEEN_UP_TO
	node.custom_aabb = AABB(Vector3.ONE * -2.0, Vector3.ONE * 4.0)   # (drawn bigger than the quad, far off)
	node.visible = false
	node.set_meta(&"strength", clampf(strength, 0.05, 1.0))
	add_child(node)
	return node


## `angle`: degrees between the middle and the edge of what it lights; 0: it shines all round.
func _make_beam(at: Vector3, reach: float, angle: float) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = Vector3.ONE * reach * 2.0
	var material := ShaderMaterial.new()
	material.shader = BEAM_SHADER
	material.render_priority = 101   # after the fog, as the flare
	material.set_shader_parameter(&"reach", reach)
	material.set_shader_parameter(&"spread_cos", cos(deg_to_rad(angle)) if angle > 0.0 else -2.0)
	box.material = material
	var node := MeshInstance3D.new()
	node.mesh = box
	node.position = at
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.visibility_range_end = BEAM_SEEN_UP_TO
	node.visible = false
	add_child(node)
	return node


func _mesh(mesh: Mesh, material: Material, shadow := false) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	# What is solid casts shadows as the parts do (not in the editor, which has none); glass doesn't.
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow and not _flat else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.visibility_range_end = _seen_up_to
	add_child(node)
	return node


func _label() -> Label3D:
	var label := Label3D.new()
	label.font_size = 48
	label.outline_size = 10
	label.modulate = LABEL_COLOR
	label.outline_modulate = Color(0.04, 0.045, 0.05)
	label.shaded = not _flat
	label.double_sided = false
	# Drawn as see-through, outline first: opaque, the outline and the letters lie in one plane and
	# hide each other by chance (short names lost their outline).
	label.alpha_cut = Label3D.ALPHA_CUT_DISABLED
	label.render_priority = 1
	label.outline_render_priority = 0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.visibility_range_end = minf(LABEL_SEEN_UP_TO, _seen_up_to)
	label.visible = false
	add_child(label)
	return label


## Where what moves is: `share` of the way from its lowest (0) to its highest (1). `i`: which
## slider of a panel.
func show_share(share: float, i := 0) -> void:
	if i < 0 or i >= _moving.size() or not is_finite(share):
		return
	_goals[i] = share
	if _flat or not _placed[i] or not is_inside_tree():
		_placed[i] = true
		_put(i, share)
	elif _shares[i] != share:
		set_process(true)


func _process(delta: float) -> void:
	var moving := false
	var step := 1.0 - exp(-EASING * delta)
	for i in _moving.size():
		if _shares[i] == _goals[i]:
			continue
		var next := lerpf(_shares[i], _goals[i], step)
		if absf(next - _goals[i]) < 0.002:
			next = _goals[i]
		else:
			moving = true
		_put(i, next)
	if not moving:
		set_process(false)


func _put(i: int, share: float) -> void:
	_shares[i] = share
	var turned := PartVisuals.turned_by(kind, share, _style)
	if kind == &"slider":
		turned.origin.x += (PartVisuals.slider_x(i, _count) - 0.5) * UnpBuild.get_grid()
	if _moving[i].transform != turned:
		_moving[i].transform = turned


static func _set_parameter(node: GeometryInstance3D, name: StringName, value: Variant) -> void:
	if node != null and node.get_instance_shader_parameter(name) != value:   # null until it is set
		node.set_instance_shader_parameter(name, value)


static func _glow(node: GeometryInstance3D, color: Color) -> bool:
	var lit := color.get_luminance() > 0.001
	var linear := color.srgb_to_linear()
	_set_parameter(node, &"glow", 1.0 if lit else 0.0)
	_set_parameter(node, &"glow_color", Vector3(linear.r, linear.g, linear.b))
	return lit


## A dial's face lit in `color`, or not lit (black).
func show_backlight(color: Color) -> void:
	if _face != null:
		_glow(_face, color)


## The colour a lamp's lens is painted: how it looks while off, and what it shines in when it is
## only switched on.
func tint() -> Color:
	return _colors[0] if not _colors.is_empty() else Color.WHITE


## A light, indicator or bulb lit in `color`, or dark (black).
func show_lit(color: Color) -> void:
	if not kind in LogicKeys.LAMPS or _moving.is_empty():
		return
	var lit := _glow(_moving[0], color)
	if _lamp != null:
		_lamp.visible = lit
		if lit and _lamp.light_color != color:
			_lamp.light_color = color
	if _flare != null:
		_flare.visible = lit
		if lit:
			var linear := color.srgb_to_linear()
			_set_parameter(_flare, &"flare_color", Vector3(linear.r, linear.g, linear.b) * float(_flare.get_meta(&"strength")) * 1.5)
	if _beam != null:
		_beam.visible = lit
		if lit:
			var linear := color.srgb_to_linear()
			_set_parameter(_beam, &"flare_color", Vector3(linear.r, linear.g, linear.b) * float(_flare.get_meta(&"strength")) * BEAM_ENERGY)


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


## How many letters a processor's top has room for in a row, and how many rows.
static func name_room(size: Vector3i) -> Vector2i:
	var longer := maxi(size.x, size.z)
	return Vector2i(4 * longer, 2 if mini(size.x, size.z) >= 2 else 1)


## A processor's name across its top, all names in letters of one size for its size: as long as a
## row has room for, centred; on a 2x2 a longer one in two rows, split between words if it can.
func show_name(text: String) -> void:
	if _name == null:
		return
	var room := name_room(_size)
	text = text.strip_edges().substr(0, room.x * room.y)
	_name.visible = not text.is_empty()
	if not _name.visible:
		return
	if text.length() > room.x:
		text = two_rows(text, room.x)
	_name.text = text
	var grid := UnpBuild.get_grid()
	var top := 0.5 + 0.004   # cells: just over its top (parts.cpp)
	var across := float(maxi(_size.x, _size.z))   # the name goes along the longer side
	var turned := Basis(Vector3.UP, PI * 0.5) if _size.z > _size.x else Basis()
	_name.basis = turned * Basis(Vector3.RIGHT, -PI * 0.5)   # lying on the top, read from +z (or +x)
	var font := _name.font if _name.font != null else ThemeDB.fallback_font
	var widest := font.get_string_size("W".repeat(room.x), HORIZONTAL_ALIGNMENT_LEFT, -1, _name.font_size).x
	_name.pixel_size = (across - NAME_EDGES) * NAME_ACROSS * grid / maxf(widest, 1.0)
	_name.position = Vector3(_size.x * 0.5, top, _size.z * 0.5) * grid


## `text` in two rows of at most `most` letters: at the space nearest the middle that lets both fit,
## else cut.
static func two_rows(text: String, most: int) -> String:
	var best := -1
	var middle := text.length() >> 1
	for i in text.length():
		if text[i] == " " and i <= most and text.length() - i - 1 <= most:
			if best < 0 or absi(i - middle) < absi(best - middle):
				best = i
	if best >= 0:
		return text.substr(0, best) + "\n" + text.substr(best + 1)
	return text.substr(0, most) + "\n" + text.substr(most)
