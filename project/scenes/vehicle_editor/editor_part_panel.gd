class_name EditorPartPanel
extends PanelContainer
## The panel on the left of the vehicle editor: the options of one part (the tune tool), one body
## (the bodies tool), or the vehicle report. It shows what it is given and tells the editor what
## was changed.

signal setting_changed(cell: Vector3i, setting: StringName, value: Variant)
signal primary_changed(body: Dictionary, on: bool)
signal processor_wanted(cell: Vector3i)

var _title := Label.new()
var _text := Label.new()
var _rows := VBoxContainer.new()


func _init() -> void:
	theme_type_variation = &"TextBlock"
	visible = false
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(340, 0)
	column.add_theme_constant_override(&"separation", 10)
	add_child(column)
	_title.theme_type_variation = &"Heading"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_title)
	_text.theme_type_variation = &"Caption"
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_text)
	_rows.add_theme_constant_override(&"separation", 8)
	column.add_child(_rows)


var report_shown := false          # the vehicle report is what it shows
var _values := {}                  # setting -> [its control, its label or null, its entry in PART_SETTINGS]


## The values of the part's options as they are now (others build along), unless one is being
## changed here this moment.
func show_values(design: VehicleDesign, cell: Vector3i) -> void:
	for setting: StringName in _values:
		var shown: Array = _values[setting]
		var value: Variant = design.get_setting(cell, setting)
		var control: Control = shown[0]
		if not is_instance_valid(control) or value == null:
			continue
		if control is LineEdit:
			if not (control as LineEdit).has_focus():
				(control as LineEdit).text = str(value)
		elif control is CheckButton:
			(control as CheckButton).set_pressed_no_signal(bool(value))
		elif control is HSlider:
			var dragged := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and control.get_global_rect().has_point(control.get_global_mouse_position())
			if not dragged:
				(control as HSlider).set_value_no_signal(float(value))
				(shown[1] as Label).text = "%s: %d" % [shown[2][1], roundi(float(value))]
		elif control is SpinBox and not (control as SpinBox).get_line_edit().has_focus():
			(control as SpinBox).set_value_no_signal(float(value))


## A title and lines of text, nothing to change (the vehicle report).
func show_text(title: String, lines: PackedStringArray) -> void:
	_clear()
	visible = true
	report_shown = true
	_title.text = title
	_text.text = "\n".join(lines)


func _clear() -> void:
	report_shown = false
	_values = {}
	for row in _rows.get_children():
		_rows.remove_child(row)
		row.queue_free()


## The options of the part that begins at `cell`.
func show_part(design: VehicleDesign, cell: Vector3i) -> void:
	_clear()
	var id := design.id_at(cell)
	visible = not id.is_empty()
	if not visible:
		return
	_title.text = PartCatalog.title_of(id)
	var ports: Array = VehicleDesign.PORTS.get(id, ["", ""])
	var lines: PackedStringArray = []
	if not (ports[0] as String).is_empty():
		lines.append("Takes: %s" % ports[0])
	if not (ports[1] as String).is_empty():
		lines.append("Gives: %s" % ports[1])
	var named := id in LogicKeys.NAMED
	if not VehicleDesign.PART_SETTINGS.has(id) and not named:
		lines.append("This part has no options.")
	if id == LogicKeys.PROCESSOR:
		_add_processor(design, cell, lines)
	_text.text = "\n".join(lines)
	if named:   # its name, as the logic tool, other processors and the tips in the world show it
		var label := Label.new()
		label.theme_type_variation = &"Body"
		label.text = "Name"
		_rows.add_child(label)
		var field := LineEdit.new()
		field.text = design.name_of(cell)
		field.max_length = LogicKeys.MOST_NAME
		field.editable = not design.locked
		var give := func() -> void:
			var name := LogicKeys.clean_name(field.text)
			if name.is_empty() or name == design.name_of(cell):
				field.text = design.name_of(cell)
			else:
				setting_changed.emit(cell, &"name", name)
		field.text_submitted.connect(func(_text: String) -> void:
			give.call()
			field.release_focus())
		field.focus_exited.connect(give)
		_rows.add_child(field)
		_values[&"name"] = [field, null, []]
	if id == LogicKeys.PROCESSOR:
		var open := Button.new()
		open.text = "Edit Processor"
		open.theme_type_variation = &"SmallButton"
		open.focus_mode = Control.FOCUS_NONE
		open.tooltip_text = "Its own page: overview, code, saving and loading (or double click the processor)."
		open.pressed.connect(func() -> void: processor_wanted.emit(cell))
		_rows.add_child(open)
	for entry: Array in VehicleDesign.PART_SETTINGS.get(id, []):
		var setting: StringName = entry[0]
		var value: Variant = design.get_setting(cell, setting)
		if entry.size() == 3:   # a switch
			var check := CheckButton.new()
			check.text = entry[1]
			check.focus_mode = Control.FOCUS_NONE
			check.button_pressed = bool(value)
			check.disabled = design.locked
			check.toggled.connect(func(on: bool) -> void: setting_changed.emit(cell, setting, on))
			_rows.add_child(check)
			_values[setting] = [check, null, entry]
			continue
		var label := Label.new()
		label.theme_type_variation = &"Body"
		_rows.add_child(label)
		if float(entry[3]) == 0.0 and float(entry[4]) == 100.0:   # a share: a slider
			var slider := HSlider.new()
			slider.min_value = entry[3]
			slider.max_value = entry[4]
			slider.step = entry[5]
			slider.value = float(value)
			slider.focus_mode = Control.FOCUS_NONE
			slider.custom_minimum_size.y = 28
			slider.editable = not design.locked
			label.text = "%s: %d" % [entry[1], roundi(float(value))]
			slider.value_changed.connect(func(to: float) -> void:
				label.text = "%s: %d" % [entry[1], roundi(to)]
				setting_changed.emit(cell, setting, to))
			_rows.add_child(slider)
			_values[setting] = [slider, label, entry]
		else:
			label.text = entry[1]
			var number := SpinBox.new()
			number.min_value = entry[3]
			number.max_value = entry[4]
			number.step = entry[5]
			number.value = float(value)
			number.editable = not design.locked
			number.select_all_on_focus = true
			number.value_changed.connect(func(to: float) -> void: setting_changed.emit(cell, setting, to))
			_rows.add_child(number)
			_values[setting] = [number, label, entry]


## What a processor takes, gives and whether its code works, as lines of the panel.
func _add_processor(design: VehicleDesign, cell: Vector3i, lines: PackedStringArray) -> void:
	var names := design.input_names(cell)
	lines.append("Inputs: %s" % (", ".join(names) if not names.is_empty() else "none linked"))
	var outputs := design.outputs_of(cell)
	lines.append("Outputs: %s" % (", ".join(outputs) if not outputs.is_empty() else "none"))
	var program := UnpProgram.new()
	if not program.compile(str(design.get_setting(cell, &"code")), names):
		lines.append("Its code has a mistake on line %d: it gives nothing until that is fixed." % program.get_error_line())


## A body (UnpBuild.get_bodies()), with its number among them and its colour.
func show_body(body: Dictionary, number: int, color: Color, locked: bool) -> void:
	_clear()
	visible = true
	var main := StringName(body.kind) == &"main"
	_title.text = "Main Body" if main else "Body %d" % number
	_title.add_theme_color_override(&"font_color", color.lightened(0.25))
	var lines: PackedStringArray = []
	var loose := StringName(body.kind) == &"loose"
	if main:
		lines.append("Everything that isn't on a servo or hinge. It is always primary.")
	elif loose:
		lines.append("Not joined to the vehicle: merge it into another body to join it. Until then it is free, and always primary.")
	else:
		lines.append("On the %s at %s." % ["servo" if StringName(body.kind) == &"servo" else "hinge", str(body.joint)])
		if not (body.get("also", []) as Array).is_empty():
			lines.append("Also held by %d more on the same line, which turn freely." % (body.also as Array).size())
	lines.append("%d %s, %.2f m³." % [int(body.parts), "part" if int(body.parts) == 1 else "parts", float(body.volume)])
	lines.append("Primary bodies collide with everything and show in the collider view (%s). Secondary bodies collide only with the ground." % InputActions.text(&"toggle_collider_view"))
	if not locked:
		lines.append("Click another body to merge the two.")
	_text.text = "\n".join(lines)
	if main:
		return
	var primary := CheckButton.new()
	primary.visible = not loose
	primary.text = "Primary"
	primary.focus_mode = Control.FOCUS_NONE
	primary.button_pressed = bool(body.primary)
	primary.disabled = locked
	primary.toggled.connect(func(on: bool) -> void: primary_changed.emit(body, on))
	_rows.add_child(primary)


func close() -> void:
	_clear()
	visible = false
	_title.remove_theme_color_override(&"font_color")
