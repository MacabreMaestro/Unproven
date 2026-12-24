class_name EditorLogicView
extends Control
## The logic tool's picture over the vehicle (VehicleEditor): a small tag on every part that takes
## or gives a value, its input on the left and its output on the right, and the links between them
## as curves from an output to an input. A port with a link is filled in the colour of its kind,
## one without is a grey ring. Drawn flat on the screen, smaller further away, so a vehicle with
## many of them stays readable.

const ACCENTS := {&"knob": Color(0.98, 0.72, 0.25), &"dial": Color(0.3, 0.8, 0.75), &"servo": Color(0.4, 0.62, 1.0),
	&"servo_3x3": Color(0.4, 0.62, 1.0), &"hinge": Color(0.72, 0.52, 1.0), &"hinge_bent": Color(0.72, 0.52, 1.0), &"hinge_3x3": Color(0.72, 0.52, 1.0),
	&"hinge_half": Color(0.72, 0.52, 1.0), &"hinge_bent_half": Color(0.72, 0.52, 1.0)}
const OFF := Color(0.62, 0.65, 0.7)
const WIDTH := 104.0               # pixels of a tag up close
const HEIGHT := 30.0
const PORT := 7.0

var design: VehicleDesign
var to_screen: Callable            # metres in the vehicle's frame -> [pixels, seen]
var hovered := ""                  # "in|x,y,z", "out|x,y,z" or ""

var _nodes: Array[Dictionary] = [] # {cell, id, at (metres)}
var _shown := {}                   # "x,y,z" -> {centre, scale}
var _from := ""                    # the output a link is being dragged from
var _mouse := Vector2.ZERO


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


## Finds the parts with ports again (the vehicle changed).
func refresh() -> void:
	_nodes.clear()
	if design == null or design.build.get_count() == 0:
		return
	for cell: Vector3i in design.build.get_parts_in(design.build.get_low(), design.build.get_high()):
		var part := design.build.get_part(cell)
		if part.is_empty() or part.at != cell:
			continue
		var id := PartCatalog.id_of(part.shape)
		if VehicleDesign.PORTS.has(id):
			var size := Vector3(UnpBuild.get_shape_size(part.shape, part.turn))
			_nodes.append({"cell": cell, "id": id, "at": (Vector3(cell) + size * 0.5) * VehicleDesign.GRID})


func count() -> int:
	return _nodes.size()


func _takes(id: StringName) -> bool:
	return not (VehicleDesign.PORTS[id][0] as String).is_empty()


## Every frame while it is shown: where the tags are now.
func step(mouse: Vector2) -> void:
	_mouse = mouse
	_shown.clear()
	for node in _nodes:
		var seen: Array = to_screen.call(node.at)
		if seen[1]:
			_shown[VehicleDesign.key_of(node.cell)] = {"centre": seen[0], "scale": float(seen[2]), "id": node.id}
	hovered = _port_at(mouse)
	queue_redraw()


func _ports(key: String) -> Array[Vector2]:
	var shown: Dictionary = _shown[key]
	var half := WIDTH * 0.5 * float(shown.scale)
	return [shown.centre - Vector2(half, 0), shown.centre + Vector2(half, 0)]


func _port_at(point: Vector2) -> String:
	var best := ""
	var nearest := 16.0
	for key: String in _shown:
		var ports := _ports(key)
		if _takes(_shown[key].id) and ports[0].distance_to(point) < nearest:
			nearest = ports[0].distance_to(point)
			best = "in|" + key
		if ports[1].distance_to(point) < nearest:
			nearest = ports[1].distance_to(point)
			best = "out|" + key
	return best


## The mouse went down: true if it was on a port. On a linked input it takes the link to move it.
func press(point: Vector2) -> bool:
	var port := _port_at(point)
	if port.is_empty():
		return false
	var key := port.get_slice("|", 1)
	if port.begins_with("out|"):
		_from = key
	elif design.links.has(key):
		_from = design.links[key]
		design.link(VehicleDesign.cell_of(key), null)
	return true


func is_dragging() -> bool:
	return not _from.is_empty()


## The mouse came up: links what was dragged to the input under it, if any.
func release(point: Vector2) -> void:
	if _from.is_empty():
		return
	var port := _port_at(point)
	if port.begins_with("in|") and port.get_slice("|", 1) != _from:
		design.link(VehicleDesign.cell_of(port.get_slice("|", 1)), VehicleDesign.cell_of(_from))
	_from = ""
	queue_redraw()


func cancel() -> void:
	_from = ""


func _draw() -> void:
	if design == null:
		return
	var font := get_theme_default_font()
	var linked_out := {}
	for to: String in design.links:
		linked_out[design.links[to]] = true
	# The links under the tags.
	for to: String in design.links:
		var from: String = design.links[to]
		if _shown.has(to) and _shown.has(from):
			_curve(_ports(from)[1], _ports(to)[0], ACCENTS.get(_shown[from].id, OFF), ACCENTS.get(_shown[to].id, OFF), 3.0)
	if not _from.is_empty() and _shown.has(_from):
		_curve(_ports(_from)[1], _mouse, ACCENTS.get(_shown[_from].id, OFF), Color.WHITE, 2.5)
	for key: String in _shown:
		var shown: Dictionary = _shown[key]
		var s: float = shown.scale
		var accent: Color = ACCENTS.get(shown.id, OFF)
		var box := Rect2(shown.centre - Vector2(WIDTH, HEIGHT) * 0.5 * s, Vector2(WIDTH, HEIGHT) * s)
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.07, 0.09, 0.12, 0.86)
		style.border_color = Color(accent, 0.9)
		style.set_border_width_all(maxi(1, roundi(2 * s)))
		style.border_width_left = maxi(3, roundi(6 * s))
		style.set_corner_radius_all(roundi(HEIGHT * 0.5 * s))
		draw_style_box(style, box)
		var size := maxi(9, roundi(15 * s))
		var title := PartCatalog.title_of(shown.id).trim_suffix(" 1x1")
		var text_size := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
		draw_string(font, shown.centre + Vector2(-text_size.x * 0.5, text_size.y * 0.32), title, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(0.92, 0.94, 0.97))
		var ports := _ports(key)
		var radius := PORT * maxf(s, 0.7)
		if _takes(shown.id):
			_port(ports[0], radius, accent, design.links.has(key), hovered == "in|" + key)
		_port(ports[1], radius, accent, linked_out.has(key), hovered == "out|" + key)


func _port(at: Vector2, radius: float, accent: Color, linked: bool, lit: bool) -> void:
	if lit:
		draw_circle(at, radius + 4.0, Color(1, 1, 1, 0.25))
	draw_circle(at, radius, Color(0.07, 0.09, 0.12))
	if linked:
		draw_circle(at, radius - 1.5, accent)
	else:
		draw_arc(at, radius - 1.5, 0.0, TAU, 20, OFF, 2.0, true)


func _curve(a: Vector2, b: Vector2, from: Color, to: Color, width: float) -> void:
	var pull := maxf(absf(b.x - a.x) * 0.5, 40.0)
	var curve := Curve2D.new()
	curve.add_point(a, Vector2.ZERO, Vector2(pull, 0))
	curve.add_point(b, Vector2(-pull, 0), Vector2.ZERO)
	var points := curve.tessellate(4, 3.0)
	var colors := PackedColorArray()
	for i in points.size():
		colors.append(from.lerp(to, i / maxf(points.size() - 1.0, 1.0)))
	draw_polyline_colors(points, colors, width, true)
