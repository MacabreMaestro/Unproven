class_name EnginePage
extends Control
## An engine's own page over the vehicle editor (the tune tool: Edit Engine, or double click). The engine
## stands alone on a plain background, without the rest of the vehicle; on the right is chosen which
## cylinders its sections have and of what kind, and what that comes to.
##
## The page works on setups of its own (UnpBuild.read_setup()) until Apply: then all sections change in one
## step to undo. What would be deleted for it is shown in red and said before.

signal closed

enum Ports {TOP, BOTTOM, CLOCKWISE, BACK}   # which side of their cylinders the intakes are on

const PORT_NAMES: Array[String] = ["Toward the Top", "Toward the Bottom", "Clockwise", "Counterclockwise"]
const PANEL := 500.0
const TURN := 0.006                # radians per pixel
const CLICK := 5.0                 # pixels the mouse may move in a click
const FOV := 40.0

var design: VehicleDesign
var cell := Vector3i.ZERO          # the key of one of its sections
var locked := false

var _sections: Array = []          # UnpBuild.get_part()s, as they are in the vehicle
var _before: Array[int] = []       # their setups there
var _layouts: Array[Dictionary] = []   # UnpBuild.read_setup() of each, as chosen here
var _radial := false
var _selected := 0                 # the section that changes alone with `_alone`
var _alone := false
var _cost: Array = []              # parts that go if this is applied
var _model := UnpBuild.new()       # the engine as chosen here, where it stands in the vehicle
var _spots: Array[Vector4i] = []   # of each section in `_model`

var _view := SubViewport.new()
var _camera := Camera3D.new()
var _shown := Node3D.new()
var _mark := MeshInstance3D.new()
var _paint := ShaderMaterial.new()
var _frame := Basis.IDENTITY       # right, up and along its shaft
var _look := Vector2(-0.42, 0.72)  # up and down, around
var _reach := 2.0
var _middle := Vector3.ZERO
var _fitted := true                # the whole engine is in the picture: also as it changes
var _pressed: Variant = null       # where the mouse went down on the picture
var _dragging := false

var _title := Label.new()
var _rows := VBoxContainer.new()
var _arrange: Array[Button] = []
var _faces: Faces
var _scope: Array[Button] = []
var _scope_note := Label.new()
var _heads: Array[Button] = []
var _head_note := Label.new()
var _cooling: Array[Button] = []
var _cooling_note := Label.new()
var _ports := OptionButton.new()
var _figures := GridContainer.new()
var _power := Plot.new()
var _torque := Plot.new()
var _warning := Label.new()
var _apply: Button
var _dialog: Control


func setup(of: VehicleDesign, at: Vector3i, only_look: bool) -> void:
	design = of
	cell = at
	locked = only_look
	_read()
	_radial = not _layouts.is_empty() and bool(_layouts[0].radial)
	for i in _sections.size():
		_selected = i if _sections[i].key == cell else _selected
	_frame = UnpBuild.get_engine_frame(int(_sections[0].turn))
	_build()
	_show_all()


func _ready() -> void:
	UI.push_focus_scope(self)


func _exit_tree() -> void:
	UI.pop_focus_scope(self)


## The engine as it is in the vehicle.
func _read() -> void:
	_sections = design.engine_at(cell)
	_before.clear()
	_layouts.clear()
	for section: Dictionary in _sections:
		_before.append(int(section.setup))
		_layouts.append(UnpBuild.read_setup(int(section.shape), int(section.turn), int(section.setup)))
	_selected = clampi(_selected, 0, maxi(_sections.size() - 1, 0))


func _setups() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in _sections.size():
		out.append(UnpBuild.make_setup(int(_sections[i].shape), int(_sections[i].turn), _layouts[i]))
	return out


func is_changed() -> bool:
	return Array(_setups()) != Array(_before)


# ------------------------------------------------------------------ changing it

## `change`: (layout) -> void, for every section, or with `may_be_alone` only the one chosen if the page is set so.
func _change(change: Callable, may_be_alone := false) -> void:
	if locked:
		return
	for i in _layouts.size():
		if not (may_be_alone and _alone) or i == _selected:
			change.call(_layouts[i])
	_show_all()


func choose_arrangement(which: int) -> void:
	set_places(EngineText.bits_of(EngineText.ARRANGEMENTS[which][1]))


## Cylinders at these places (bits), with their intakes as chosen.
func set_places(places: int) -> void:
	_change(func(layout: Dictionary) -> void:
		layout.places = places
		layout.cylinders = _bits_in(places)
		layout.edge = bool(layout.edge) if places == 0 else places & 0b010101010101 == 0
		layout.intakes = intakes_for(places, _ports.selected as Ports), true)


func toggle_place(place: int) -> void:
	set_places(int(_layouts[_selected].places) ^ (1 << place))


## All cylinders on round the shaft: by 30 degrees, a radial's by 90.
func rotate_by(way: int) -> void:
	_change(func(layout: Dictionary) -> void:
		var steps := (3 if _radial else 1) * way
		layout.places = _turned_bits(int(layout.places), steps)
		if not _radial:
			layout.edge = not bool(layout.edge)
			layout.intakes = intakes_for(int(layout.places), _ports.selected as Ports), true)


static func _bits_in(bits: int) -> int:
	var out := 0
	for place in 12:
		out += bits >> place & 1
	return out


static func _turned_bits(bits: int, steps: int) -> int:
	var out := 0
	for place in 12:
		if bits >> place & 1:
			out |= 1 << posmod(place + steps, 12)
	return out


func choose_count(count: int) -> void:
	_change(func(layout: Dictionary) -> void: layout.cylinders = count, true)


func choose_head(which: int) -> void:
	_change(func(layout: Dictionary) -> void: layout.head = which)


func choose_cooling(liquid: bool) -> void:
	_change(func(layout: Dictionary) -> void: layout.liquid = liquid)


func choose_ports(which: int) -> void:
	_ports.select(_ports.get_item_index(which))
	_change(func(layout: Dictionary) -> void:
		layout.intakes = (1 if which == Ports.CLOCKWISE else 0) if _radial else intakes_for(int(layout.places), which as Ports))


## Which of these places have their intake on the side of the next one (UnpBuild.read_setup()).
static func intakes_for(places: int, ports: Ports) -> int:
	var out := 0
	for place in 12:
		if places >> place & 1:
			var left := place > 6   # clockwise goes up there
			var on := left if ports == Ports.TOP else not left if ports == Ports.BOTTOM else ports == Ports.CLOCKWISE
			out |= int(on) << place
	return out


func _ports_now() -> Ports:
	if _radial:
		return Ports.CLOCKWISE if int(_layouts[0].intakes) != 0 else Ports.BACK
	for ports: Ports in [Ports.TOP, Ports.BOTTOM, Ports.CLOCKWISE, Ports.BACK]:
		if _layouts.all(func(layout: Dictionary) -> bool: return int(layout.intakes) == intakes_for(int(layout.places), ports)):
			return ports
	return Ports.TOP


## Changes the vehicle. False if that can't be (any more).
func apply() -> bool:
	if locked or not is_changed():
		return false
	if not _is_there():
		_dialog = UiDialog.tell(self, "Not applied", "This engine was changed by somebody else meanwhile. Close this page and open it again.")
		return false
	var setups := _setups()
	var why := design.build.why_not_refit(_sections, setups)
	if not why.is_empty():
		_dialog = UiDialog.tell(self, "Not applied", why)
		return false
	design.edit(func(build: UnpBuild) -> void: build.refit(_sections, setups))
	_read()
	_show_all()
	return true


func _is_there() -> bool:
	var now := design.engine_at(cell)
	if now.size() != _sections.size():
		return false
	for i in now.size():
		if now[i].at != _sections[i].at or now[i].turn != _sections[i].turn or now[i].shape != _sections[i].shape or int(now[i].setup) != _before[i]:
			return false
	return true


func ask_close() -> void:
	if is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion():
		return
	if locked or not is_changed():
		_close()
		return
	_dialog = UiDialog.ask(self, "Apply the changes to this engine?", _warning.text if not _cost.is_empty() else "They aren't on the vehicle yet.",
		{"Apply": func() -> void:
			if apply():
				_close(), "Exit Without Applying": _close})


func _close() -> void:
	closed.emit()
	queue_free()


# ------------------------------------------------------------------ showing it

func _show_all() -> void:
	var setups := _setups()
	_cost = design.build.get_refit_cost(_sections, setups) if is_changed() else []
	_show_engine(setups)
	_show_choices()
	_show_figures(setups)
	var gone := _cost.filter(func(one: Dictionary) -> bool: return int(UnpBuild.get_shape_info(int(one.shape)).manifold) >= 0).size()
	var others := _cost.size() - gone
	var lost := PackedStringArray()
	if others > 0:
		lost.append("%d %s in the way" % [others, "part that is" if others == 1 else "parts that are"])
	if gone > 0:
		lost.append("%d %s of this engine" % [gone, "manifold" if gone == 1 else "manifolds"])
	_warning.text = "Applying this deletes %s, shown in red." % " and ".join(lost) if not lost.is_empty() else ""
	_warning.visible = not lost.is_empty()
	_apply.disabled = locked or not is_changed()
	_apply.tooltip_text = "Somebody else's vehicle can only be looked at." if locked else "Nothing is changed yet." if _apply.disabled else "Change the engine on the vehicle. Undo brings back all of it."


func _show_engine(setups: PackedInt32Array) -> void:
	for old in _shown.get_children():
		_shown.remove_child(old)
		old.queue_free()
	_model.clear()
	_spots.clear()
	for i in _sections.size():
		var section: Dictionary = _sections[i]
		# The crankcase's own cell stays where it is, whatever is on it.
		var at: Vector3i = section.key - UnpBuild.get_shape_key(section.shape, section.turn, Vector3i.ZERO, setups[i])
		_model.place(at, section.shape, section.turn, 0, 0, 0xFFFFFF, Vector3i.ZERO, setups[i])
		_repaint(at, section)
		_spots.append(Vector4i(at.x, at.y, at.z, int(section.turn)))
	var lost := {}
	for one: Dictionary in _cost:
		lost[VehicleDesign.spot_of(one)] = true
	for one: Dictionary in design.build.get_manifolds_on(_sections):
		if not lost.has(VehicleDesign.spot_of(one)):
			_model.place(one.at, one.shape, one.turn, 0, 0, 0xFFFFFF, Vector3i.ZERO, int(one.setup))
			_repaint(one.at, one)
	for one: Dictionary in _model.get_parts_in(_model.get_low(), _model.get_high()):
		_add(_model.get_part_mesh(one.at, int(one.turn)), one.at, _paint)
	var red := StandardMaterial3D.new()
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	red.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	red.albedo_color = Color(ColorVision.bad(EditorStage.DELETE), 0.55)
	for one: Dictionary in _cost:
		_add(design.build.get_part_mesh(one.at, int(one.turn)), one.at, red)
	_mark.visible = _alone
	if _alone:
		var spot := _spots[_selected]
		_mark.mesh = EditorStage.rim(UnpBuild.get_shape_mesh(int(_sections[_selected].shape), spot.w, Vector3i.ZERO, setups[_selected]))
		_mark.position = Vector3(spot.x, spot.y, spot.z) * VehicleDesign.GRID
	if _fitted:
		_look_at_all()
	_draw_view()


func _repaint(at: Vector3i, like: Dictionary) -> void:
	var paints: PackedInt32Array = like.paint
	for i in paints.size():
		_model.set_paint(at, i, paints[i], int(like.turn))


func _add(arrays: Array, at: Vector3i, material: Material) -> void:
	if arrays.is_empty():
		return
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = Vector3(at) * VehicleDesign.GRID
	_shown.add_child(node)


func _show_choices() -> void:
	var layout := _layouts[_selected]
	_title.text = EngineText.name_of(_layouts)
	if _radial:
		for button in _arrange:
			button.set_pressed_no_signal(int(button.get_meta(&"count")) == int(layout.cylinders))
	else:
		var which := EngineText.arrangement_of(int(layout.places))
		for i in _arrange.size():
			_arrange[i].set_pressed_no_signal(i == which)
		_faces.show_places(int(layout.places), bool(layout.edge))
	_scope[0].set_pressed_no_signal(not _alone)
	_scope[1].set_pressed_no_signal(_alone)
	_scope_note.text = "Section %d of %d. Click another in the picture." % [_selected + 1, _sections.size()] if _alone else ""
	_scope_note.visible = _alone
	for i in _heads.size():
		_heads[i].set_pressed_no_signal(i == int(layout.head))
	_head_note.text = EngineText.HEADS[int(layout.head)][1]
	_cooling[0].set_pressed_no_signal(not bool(layout.liquid))
	_cooling[1].set_pressed_no_signal(bool(layout.liquid))
	_cooling_note.text = "Heavier. 15% more power with coolant manifolds on all cylinders, 20% less without them." if bool(layout.liquid) else "Light and simple. It needs no coolant."


func _show_figures(setups: PackedInt32Array) -> void:
	var sections: Array = []
	for i in _sections.size():
		var one: Dictionary = _sections[i].duplicate()
		one.setup = setups[i]
		sections.append(one)
	var figures := design.build.get_engine_figures(sections, design.settings)
	for old in _figures.get_children():
		_figures.remove_child(old)
		old.queue_free()
	for row: Array in EngineText.rows(figures, _sections.size()) + EngineText.manifolds(figures).map(func(one: Array) -> Array: return ["%s Manifolds" % one[0], "%d of %d cylinders" % [one[1], one[2]]]):
		for k in 2:
			var label := Label.new()
			label.theme_type_variation = &"Body" if k == 1 else &"Caption"
			label.text = row[k]
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if k == 1 else HORIZONTAL_ALIGNMENT_LEFT
			_figures.add_child(label)
	var curve: PackedVector3Array = figures.get("curve", PackedVector3Array())
	var power := PackedVector2Array()
	var torque := PackedVector2Array()
	for point in curve:
		power.append(Vector2(point.x, point.z / DriveText.HORSEPOWER))
		torque.append(Vector2(point.x, point.y))
	_power.show_points(power)
	_torque.show_points(torque)
	_power.visible = not power.is_empty()
	_torque.visible = not torque.is_empty()


# ------------------------------------------------------------------ the picture

func _look_at_all() -> void:
	_fitted = true
	var low := Vector3(_model.get_low()) * VehicleDesign.GRID
	var high := Vector3(_model.get_high() + Vector3i.ONE) * VehicleDesign.GRID
	_middle = (low + high) * 0.5
	_reach = maxf((high - low).length() * 0.5 / sin(deg_to_rad(FOV * 0.5)) * 1.05, 0.9)
	_draw_view()


func _draw_view() -> void:
	var turn := _frame * Basis.from_euler(Vector3(_look.x, _look.y, 0.0))
	_camera.transform = Transform3D(turn, _middle + turn.z * _reach)
	_camera.near = maxf(_reach * 0.01, 0.01)
	_camera.far = _reach * 12.0
	_view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _on_picture(event: InputEvent, picture: Control) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and button.pressed:
			_reach = clampf(_reach * (0.9 if button.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.9), 0.3, 400.0)
			_fitted = false
			_draw_view()
		elif button.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if button.pressed:
				_pressed = button.position
				_dragging = false
			else:
				if not _dragging and button.button_index == MOUSE_BUTTON_LEFT and _pressed != null:
					select_at(button.position, picture.size)
				_pressed = null
		picture.accept_event()
	elif event is InputEventMouseMotion and _pressed != null:
		var motion := event as InputEventMouseMotion
		_dragging = _dragging or motion.position.distance_to(_pressed) > CLICK
		if _dragging:
			_look = Vector2(clampf(_look.x - motion.relative.y * TURN, -1.5, 1.5), wrapf(_look.y - motion.relative.x * TURN, -PI, PI))
			_draw_view()
		picture.accept_event()


## The section at a point of the picture becomes the one that is changed alone.
func select_at(point: Vector2, size_of: Vector2) -> void:
	var at := point / size_of * Vector2(_view.size)
	var hit := _model.cast(_camera.project_ray_origin(at), _camera.project_ray_normal(at))
	if hit.is_empty() or _sections.size() < 2:
		return
	var which := _spots.find(Vector4i(hit.part.x, hit.part.y, hit.part.z, int(hit.turn)))
	if which >= 0:
		_selected = which
		set_alone(true)


func set_alone(on: bool) -> void:
	_alone = on and _sections.size() > 1
	_show_all()


# ------------------------------------------------------------------ making it

func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var back := ColorRect.new()
	back.color = Color(UI.palette.background, 1.0)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: StringName in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 28)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 14)
	margin.add_child(column)
	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 10)
	column.add_child(top)
	_title.theme_type_variation = &"Heading"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_title)
	_button(top, "Show All", _look_at_all, "The whole engine in the picture.")
	_button(top, "Close", ask_close, "Back to the vehicle editor (Esc).")
	var body := HBoxContainer.new()
	body.add_theme_constant_override(&"separation", 18)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override(&"separation", 14)
	body.add_child(left)
	left.add_child(_build_picture())
	left.add_child(_build_figures())
	var side := PanelContainer.new()
	side.theme_type_variation = &"TextBlock"
	side.custom_minimum_size.x = PANEL
	body.add_child(side)
	var right := VBoxContainer.new()
	right.add_theme_constant_override(&"separation", 12)
	side.add_child(right)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(scroll)
	var room := MarginContainer.new()   # for the scroll bar
	room.add_theme_constant_override(&"margin_right", 14)
	room.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(room)
	_rows.add_theme_constant_override(&"separation", 8)
	room.add_child(_rows)
	_build_choices()
	_warning.theme_type_variation = &"Body"
	_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning.add_theme_color_override(&"font_color", UI.palette.danger)
	right.add_child(_warning)
	_apply = _button(right, "Apply", apply, "")
	_apply.custom_minimum_size.y = 46


func _build_picture() -> Control:
	var holder := SubViewportContainer.new()
	holder.stretch = true
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	holder.mouse_filter = Control.MOUSE_FILTER_STOP
	holder.tooltip_text = ""
	holder.gui_input.connect(_on_picture.bind(holder))
	holder.resized.connect(_draw_view)
	_view.own_world_3d = true
	_view.msaa_3d = Viewport.MSAA_4X
	_view.handle_input_locally = false
	_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	holder.add_child(_view)
	var surroundings := WorldEnvironment.new()
	surroundings.environment = Environment.new()
	surroundings.environment.background_mode = Environment.BG_COLOR
	surroundings.environment.background_color = UI.palette.background.lightened(0.1)
	_view.add_child(surroundings)
	_camera.fov = FOV
	_camera.current = true
	_view.add_child(_camera)
	_view.add_child(_shown)
	_paint.shader = preload("res://assets/shaders/vehicle_block.gdshader")
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.albedo_color = EditorStage.SELECTION
	look.cull_mode = BaseMaterial3D.CULL_FRONT
	look.grow = true
	look.grow_amount = EditorStage.RIM
	_mark.material_override = look
	_view.add_child(_mark)
	return holder


## Under the picture: what the engine comes to.
func _build_figures() -> Control:
	var strip := PanelContainer.new()
	strip.theme_type_variation = &"TextBlock"
	strip.custom_minimum_size.y = 250
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 32)
	strip.add_child(row)
	_figures.columns = 4
	_figures.add_theme_constant_override(&"h_separation", 18)
	_figures.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_figures.size_flags_stretch_ratio = 1.5
	_figures.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_figures)
	_power.title = "Power (hp)"
	_torque.title = "Torque (N m)"
	for plot: Plot in [_power, _torque]:
		plot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(plot)
	return strip


func _build_choices() -> void:
	_section("Cylinders")
	var choices := GridContainer.new()
	choices.columns = 6 if _radial else 3
	choices.add_theme_constant_override(&"h_separation", 6)
	choices.add_theme_constant_override(&"v_separation", 6)
	_rows.add_child(choices)
	if _radial:
		for count: int in UnpBuild.get_engine_size(int(UnpBuild.get_shape_info(int(_sections[0].shape)).engine)).counts:
			var one := _choice(choices, str(count), choose_count.bind(count), "%d cylinders all around the crankcase." % count, _arrange)
			one.set_meta(&"count", count)
	else:
		for i in EngineText.ARRANGEMENTS.size():
			_choice(choices, EngineText.ARRANGEMENTS[i][0], choose_arrangement.bind(i), EngineText.ARRANGEMENTS[i][2], _arrange)
		_faces = Faces.new()
		_faces.locked = locked
		_faces.pressed.connect(toggle_place)
		_rows.add_child(_note("Or click the sides of the crankcase, seen along its shaft:"))
		_rows.add_child(_faces)
	var turns := HBoxContainer.new()
	turns.add_theme_constant_override(&"separation", 6)
	_rows.add_child(turns)
	for way: int in [-1, 1]:
		var button := _button(turns, "Rotate Left" if way < 0 else "Rotate Right", rotate_by.bind(way), "All cylinders around the shaft by %d degrees." % (90 if _radial else 30))
		button.add_theme_font_size_override(&"font_size", 15)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.disabled = locked
	_rows.add_child(_note("Applies to"))
	var scope := HBoxContainer.new()
	scope.add_theme_constant_override(&"separation", 6)
	_rows.add_child(scope)
	_choice(scope, "Whole Engine", set_alone.bind(false), "Every section gets the same cylinders.", _scope)
	_choice(scope, "One Section", set_alone.bind(true), "Only the section chosen in the picture.", _scope).disabled = _sections.size() < 2
	_scope_note.theme_type_variation = &"Caption"
	_rows.add_child(_scope_note)

	_section("Heads")
	var heads := GridContainer.new()
	heads.columns = 2
	heads.add_theme_constant_override(&"h_separation", 6)
	heads.add_theme_constant_override(&"v_separation", 6)
	_rows.add_child(heads)
	for i in EngineText.HEADS.size():
		_choice(heads, EngineText.HEADS[i][0], choose_head.bind(i), EngineText.HEADS[i][1], _heads)
	_prepare_note(_head_note)

	_section("Cooling")
	var cooling := HBoxContainer.new()
	cooling.add_theme_constant_override(&"separation", 6)
	_rows.add_child(cooling)
	_choice(cooling, "Air", choose_cooling.bind(false), "Finned cylinders.", _cooling)
	_choice(cooling, "Liquid", choose_cooling.bind(true), "Smooth cylinders in a jacket, with a connection for a coolant manifold.", _cooling)
	_prepare_note(_cooling_note)

	_section("Connections")
	for i in PORT_NAMES.size():
		if not _radial or i >= Ports.CLOCKWISE:
			_ports.add_item(PORT_NAMES[i], i)
	_ports.select(_ports.get_item_index(_ports_now()))
	_ports.focus_mode = Control.FOCUS_NONE
	_ports.disabled = locked
	_ports.item_selected.connect(func(index: int) -> void: choose_ports(_ports.get_item_id(index)))
	var row := HBoxContainer.new()
	var what := Label.new()
	what.theme_type_variation = &"Body"
	what.text = "Intake Side"
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(what)
	_ports.custom_minimum_size.x = 210
	row.add_child(_ports)
	_rows.add_child(row)
	_rows.add_child(_note("Air and fuel manifolds go on the intake side of the cylinders, exhaust and coolant manifolds on the other."))


func _prepare_note(label: Label) -> void:
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rows.add_child(label)


func _note(text: String) -> Label:
	var label := Label.new()
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = text
	return label


func _section(title: String) -> void:
	if _rows.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size.y = 6
		_rows.add_child(gap)
	var label := Label.new()
	label.theme_type_variation = &"Heading"
	label.add_theme_font_size_override(&"font_size", 17)
	label.text = title
	_rows.add_child(label)
	_rows.add_child(HSeparator.new())


func _button(row: Container, text: String, action: Callable, tip: String) -> Button:
	var button := Button.new()
	button.text = text
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tip
	button.pressed.connect(action)
	row.add_child(button)
	return button


func _choice(row: Container, text: String, action: Callable, tip: String, into: Array[Button]) -> Button:
	var button := _button(row, text, action, tip)
	button.add_theme_font_size_override(&"font_size", 15)
	button.toggle_mode = true
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.disabled = locked
	into.append(button)
	return button


func _input(event: InputEvent) -> void:
	if _pressed != null and event is InputEventMouseButton and not event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and _dragging:
		_pressed = null   # let go outside the picture


func _unhandled_input(event: InputEvent) -> void:
	if InputActions.is_escape(event):
		get_viewport().set_input_as_handled()
		ask_close()


## The crankcase seen along its shaft, its top up: a click on a side puts a cylinder there or takes it away.
class Faces extends Control:
	signal pressed(place: int)

	var locked := false
	var _places := 0
	var _edge := false
	var _over := -1

	func _init() -> void:
		custom_minimum_size = Vector2(0, 210)
		mouse_exited.connect(func() -> void:
			_over = -1
			queue_redraw())

	func show_places(places: int, edge: bool) -> void:
		_places = places
		_edge = edge
		queue_redraw()

	func _place(i: int) -> int:
		return 2 * i + int(_edge)

	static func _out(place: float) -> Vector2:
		return Vector2(sin(place * PI / 6.0), -cos(place * PI / 6.0))

	func _at(point: Vector2) -> int:
		var from := point - size * 0.5
		if from.length() < 14.0 or from.length() > 104.0:
			return -1
		for i in 6:
			if absf(from.angle_to(_out(_place(i)))) <= PI / 6.0:
				return _place(i)
		return -1

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			var now := _at((event as InputEventMouseMotion).position)
			if now != _over:
				_over = now
				queue_redraw()
		elif event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			var place := _at((event as InputEventMouseButton).position)
			if place >= 0 and not locked:
				pressed.emit(place)
				accept_event()

	func _draw() -> void:
		var middle := size * 0.5
		var flat := 34.0
		for i in 6:
			var place := _place(i)
			var out := _out(place)
			var across := out.orthogonal()
			var on := _places >> place & 1 == 1
			var corners := PackedVector2Array([middle + out * (flat + 4.0) + across * 15.0, middle + out * 98.0 + across * 15.0,
				middle + out * 98.0 - across * 15.0, middle + out * (flat + 4.0) - across * 15.0])
			if on:
				draw_colored_polygon(corners, UI.palette.accent)
			elif place == _over and not locked:
				draw_colored_polygon(corners, Color(UI.palette.accent, 0.25))
			corners.append(corners[0])
			draw_polyline(corners, Color(UI.palette.accent if on or place == _over else UI.palette.border, 1.0 if on else 0.6), 1.5, true)
		var case := PackedVector2Array()
		for i in 6:
			case.append(middle + _out(_place(i) + 1.0) * flat / cos(PI / 6.0))
		draw_colored_polygon(case, UI.palette.surface_hover)
		case.append(case[0])
		draw_polyline(case, UI.palette.border, 2.0, true)
		draw_circle(middle, 8.0, UI.palette.text_muted)


## One line over the engine's speed: its value at the mouse, and its highest.
class Plot extends Control:
	const LEFT := 4.0
	const FOOT := 20.0
	const HEAD := 26.0

	var title := ""
	var _points := PackedVector2Array()
	var _mouse := -1.0

	func _init() -> void:
		custom_minimum_size = Vector2(0, 128)
		mouse_exited.connect(func() -> void:
			_mouse = -1.0
			queue_redraw())

	func show_points(points: PackedVector2Array) -> void:
		_points = points
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			_mouse = (event as InputEventMouseMotion).position.x
			queue_redraw()

	func _draw() -> void:
		if _points.size() < 2:
			return
		var font := get_theme_font(&"font", &"Caption")
		var small := get_theme_font_size(&"font_size", &"Caption")
		var most := 0.0
		for point in _points:
			most = maxf(most, point.y)
		var box := Rect2(LEFT, HEAD, size.x - 2.0 * LEFT, size.y - HEAD - FOOT)
		var from := _points[0].x
		var to := _points[-1].x
		var line := PackedVector2Array()
		for point in _points:
			line.append(Vector2(box.position.x + (point.x - from) / (to - from) * box.size.x, box.end.y - point.y / (most * 1.08) * box.size.y))
		for share: float in [0.0, 0.5, 1.0]:
			var y := box.end.y - share * box.size.y
			draw_line(Vector2(box.position.x, y), Vector2(box.end.x, y), Color(UI.palette.border, 0.45 if share == 0.0 else 0.18), 1.0)
		draw_polyline(line, UI.palette.accent, 2.0, true)
		var which := -1
		if _mouse >= 0.0:
			which = clampi(roundi((_mouse - box.position.x) / box.size.x * (_points.size() - 1)), 0, _points.size() - 1)
			draw_line(Vector2(line[which].x, box.position.y), Vector2(line[which].x, box.end.y), Color(UI.palette.text_muted, 0.5), 1.0)
			draw_circle(line[which], 6.0, UI.palette.background)
			draw_circle(line[which], 4.0, UI.palette.accent)
		var said := "%s at %s rpm" % [PartCatalog.grouped(roundi(_points[which].y)), PartCatalog.grouped(roundi(_points[which].x))] if which >= 0 else "Highest %s" % PartCatalog.grouped(roundi(most))
		draw_string(font, Vector2(LEFT, 16), title, HORIZONTAL_ALIGNMENT_LEFT, -1, small, UI.palette.text_muted)
		draw_string(font, Vector2(LEFT, 16), said, HORIZONTAL_ALIGNMENT_RIGHT, size.x - 2.0 * LEFT, small, UI.palette.text)
		draw_string(font, Vector2(LEFT, size.y - 3), "%s rpm" % PartCatalog.grouped(roundi(from)), HORIZONTAL_ALIGNMENT_LEFT, -1, small, UI.palette.text_muted)
		draw_string(font, Vector2(LEFT, size.y - 3), "%s rpm" % PartCatalog.grouped(roundi(to)), HORIZONTAL_ALIGNMENT_RIGHT, size.x - 2.0 * LEFT, small, UI.palette.text_muted)
