class_name EditorPartPanel
extends PanelContainer
## The panel on the left of the vehicle editor: the options of one part (the tune tool), one body
## (the bodies tool), or the vehicle report. It shows what it is given and tells the editor what
## was changed.

signal setting_changed(cell: Vector3i, setting: StringName, value: Variant)
signal primary_changed(body: Dictionary, on: bool)
signal processor_wanted(cell: Vector3i)
signal engine_wanted(cell: Vector3i)
## A space was made another kind (VehicleDesign.VOLUME_KINDS): the space by its first cell.
signal volume_kind_chosen(first: Vector3i, kind: int)

## More about some options, shown when the mouse is on them: setting -> text.
const TIPS := {&"reach": "How far its light reaches.", &"angle": "How wide a spotlight's beam is, edge to edge.",
	&"brightness": "How bright it is at full color (255255255); darker colors give less light.",
	&"toggle": "Off: a push button, down only while held. On: each press turns it on or off.",
	&"style": "How it looks. What it does stays the same.",
	&"diameter": "Smaller leaves more room around the tire inside its box.",
	&"steering": "Automatic: the front wheels steer. Reversed: turns the other way, for rear wheels that steer too.",
	&"steer_most": "How far it turns when the vehicle stands or goes slowly. Fast, it turns less.",
	&"powered": "Off: the shaft on its hub doesn't turn it. Set both wheels of an axle the same.",
	&"travel": "How far the wheel can go up and down.",
	&"height": "Above 0 the vehicle stands higher than it was built, below 0 lower.",
	&"damping": "50 suits most vehicles. Lower keeps swinging longer, higher feels harder.",
	&"anti_roll": "How much the springs of the two wheels across from each other hold against leaning in bends. 0: not at all. Lower keeps all wheels on rough ground.",
	&"gear_kind": "Automatic: never stops pulling. Manual: loses the least power, but pauses while it shifts. Variable: keeps the engine at its best speed, but takes half the torque.",
	&"gears": "As many as it has room for: 3, 5 or 8 when it is two, three or four cubes long.",
	&"low_range": "How much slower, and stronger, the wheels turn in the low range.",
	&"range": "The range it begins in. A linked Low Range input takes its place.",
	&"stiffness": "Worked out from the weight on the wheel: 50 suits most vehicles, 0 is half as stiff and 100 twice.",
	&"tire": "All-Terrain: good on most ground. Road: best on rock and hard ground, slips on the rest. Mud, Snow and Sand: best on theirs. Solid: hard rubber, holds least.",
	&"pressure": "50 suits most vehicles. Lower sinks in less on sand, snow and mud, but rolls harder on hard ground.",
	&"brakes": "100 is as hard as a loaded tire can hold.",
	&"low": "Higher pulls harder from a standstill.", &"high": "Lower goes faster, with less pull.",
	&"power": "How much of its power it gives at full throttle.",
	&"revs": "The speed it goes up to. Lower is calmer, with less power.",
	&"idle": "How fast it turns with no throttle.",
	&"flywheel": "Heavier runs more evenly and pulls away more easily; lighter speeds up faster.",
	&"ratio": "Higher pulls harder but goes slower."}

var _title := Label.new()
var _text := Label.new()
var _rows := VBoxContainer.new()
var _scroll := ScrollContainer.new()   # the rows, when they are taller than the room there is
## What the panel stays above (the key hints): the rows scroll when they would reach it.
var above: Control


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
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var room := MarginContainer.new()   # for the scroll bar
	room.add_theme_constant_override(&"margin_right", 14)
	room.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	room.add_child(_rows)
	_scroll.add_child(room)
	column.add_child(_scroll)


func _process(_delta: float) -> void:
	if not visible:
		return
	var bottom := get_viewport_rect().size.y - 16.0
	if above != null and above.is_visible_in_tree() and above.size.y > 1.0:
		bottom = minf(bottom, above.global_position.y - 12.0)
	var room := maxf(bottom - _scroll.global_position.y - 14.0, 80.0)
	var wanted := minf(_rows.get_combined_minimum_size().y, room)
	if absf(_scroll.custom_minimum_size.y - wanted) > 0.5:
		_scroll.custom_minimum_size.y = wanted
		reset_size()


var report_shown := false          # the vehicle report is what it shows
var _values := {}                  # setting -> [its control, the label of its value or null, its entry in PART_SETTINGS, (strength) its note]
var _shown_count := -1             # sliders shown, for a slider panel
var _shown_three := -1             # 1 if a switch shown has three positions, 0 if two
var _drive_note: Label = null       # what the drivetrain adds up to, under a part of it
var _engine_rows: GridContainer = null   # what an engine adds up to
var _shown_gears := -1             # gears shown, for a gearbox (0: it has no steps)
var _shown_room := -1              # and how many it has room for
var _shown_toggle := -1            # 1 if a button shown is a toggle, 0 if a push button


## The values of the part's options as they are now (others build along), unless one is being
## changed here this moment.
func show_values(design: VehicleDesign, cell: Vector3i) -> void:
	if _drive_note != null:
		_show_drive(design, cell)
	if _engine_rows != null:
		_show_engine(design, cell)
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
		elif control is OptionButton:
			(control as OptionButton).select(int(value))
		elif control is HSlider:
			var dragged := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and control.get_global_rect().has_point(control.get_global_mouse_position())
			if not dragged:
				(control as HSlider).set_value_no_signal(float(value))
				(shown[1] as Label).text = str(roundi(float(value)))
				if shown.size() > 3:   # how strong a servo or hinge is at that
					(shown[3] as Label).text = PartCatalog.strength_text(design.id_at(cell), float(value))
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
	_shown_count = -1
	_shown_three = -1
	_shown_toggle = -1
	_shown_gears = -1
	_shown_room = -1
	_drive_note = null
	_engine_rows = null
	for row in _rows.get_children():
		_rows.remove_child(row)
		row.queue_free()


## The options of the part that begins at `cell`, laid out the same for every part: what it is, its
## name, what it takes and gives, and its options (a slider panel's for each slider in turn).
func show_part(design: VehicleDesign, cell: Vector3i) -> void:
	_clear()
	var id := design.id_at(cell)
	visible = not id.is_empty()
	if not visible:
		return
	_title.text = PartCatalog.title_of(id)
	_text.text = PartCatalog.description_of(id)
	var locked := design.locked
	if LogicPorts.is_engine(id):
		_add_engine(design, cell)
	if id in LogicKeys.NAMED:   # as the logic tool, other processors and the tips in the world show it
		_section("Name")
		_rows.add_child(_name_field(design, cell, &"name", VehicleDesign.most_name(id), locked))
	if LogicPorts.has_ports(id):
		_section("Inputs and Outputs")
		_add_ports(design, cell, id)
	if LogicKeys.is_processor(id):
		_section("Program")
		_add_processor(design, cell, locked)
	var entries: Array = VehicleDesign.PART_SETTINGS.get(id, [])
	if id == &"slider":
		_add_sliders(design, cell, entries, locked)
	elif id == &"gearbox_small":
		_add_gears(design, cell, entries, locked)
	elif not entries.is_empty():
		_section("Options")
		for entry: Array in entries:
			_add_setting(design, cell, entry, locked)
	elif not id in LogicKeys.NAMED and not LogicKeys.is_processor(id):
		_rows.add_child(_note("This part has no options."))
	if DriveText.is_machine(id):
		_section("Drivetrain")
		_drive_note = _note("")
		_rows.add_child(_drive_note)
		_show_drive(design, cell)


## What the drivetrain of the vehicle adds up to, and what is wrong with it, or with the room of a wheel.
func _show_drive(design: VehicleDesign, cell: Vector3i) -> void:
	var state := [design.build.get_fingerprint(), design.settings.hash()]
	if _drive_note.has_meta(&"of") and _drive_note.get_meta(&"of") == state:
		return
	_drive_note.set_meta(&"of", state)
	var room := DriveText.room(design.build.get_wheel_room(design.settings, cell))
	_drive_note.text = "\n".join(DriveText.lines(design.build.get_drive(design.settings)) + PackedStringArray([room] if not room.is_empty() else []))


## Whether what is shown no longer fits the part (a slider panel's count changed, a button became a
## toggle): then show it again.
func needs_again(design: VehicleDesign, cell: Vector3i) -> bool:
	if _shown_toggle >= 0 and design.id_at(cell) == &"button":
		return int(design.get_setting(cell, &"toggle") == true) != _shown_toggle
	if _shown_gears >= 0 and design.id_at(cell) == &"gearbox_small":
		var box := _gearbox_of(design, cell)
		return _gears_of(box) != _shown_gears or int(box.get("room", 0)) != _shown_room
	if _shown_three >= 0 and design.id_at(cell) == &"switch":
		return int(design.get_setting(cell, &"three") == true) != _shown_three
	return _shown_count >= 0 and design.id_at(cell) == &"slider" and LogicPorts.slider_count(design.setting_of(cell)) != _shown_count


func _section(title: String) -> void:
	var label := Label.new()
	label.theme_type_variation = &"Heading"
	label.text = title
	label.add_theme_font_size_override(&"font_size", 17)
	if _rows.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size.y = 4
		_rows.add_child(gap)
	_rows.add_child(label)
	_rows.add_child(HSeparator.new())


func _note(text: String) -> Label:
	var label := Label.new()
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = text
	return label


## A row: what it is on the left, `control` on the right.
func _row(text: String, control: Control, tip := "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 10)
	var label := Label.new()
	label.theme_type_variation = &"Body"
	label.text = text
	label.tooltip_text = tip
	label.mouse_filter = Control.MOUSE_FILTER_PASS if not tip.is_empty() else Control.MOUSE_FILTER_IGNORE
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)
	control.custom_minimum_size.x = maxf(control.custom_minimum_size.x, 150)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)
	_rows.add_child(row)
	return row


## A name (or a slider's name) to type: given when Enter is pressed or the field is left.
func _name_field(design: VehicleDesign, cell: Vector3i, setting: StringName, longest: int, locked: bool) -> LineEdit:
	var field := LineEdit.new()
	field.text = str(design.get_setting(cell, setting))
	field.max_length = longest
	field.placeholder_text = PartCatalog.title_of(design.id_at(cell))   # a processor not named yet
	field.editable = not locked
	var give := func() -> void:
		var name := LogicKeys.clean_name(field.text)
		if name.is_empty() or name == str(design.get_setting(cell, setting)):
			field.text = str(design.get_setting(cell, setting))
		else:
			setting_changed.emit(cell, setting, name)
	field.text_submitted.connect(func(_text: String) -> void:
		give.call()
		field.release_focus())
	field.focus_exited.connect(give)
	_values[setting] = [field, null, []]
	return field


## What it takes and gives: a mark of each kind (as the logic tool draws it), its name and kind; a
## processor's linked inputs and the outputs its code names.
func _add_ports(design: VehicleDesign, cell: Vector3i, id: StringName) -> void:
	var ports: Array = []
	if LogicKeys.is_processor(id):
		var own := design.own_inputs(cell)
		var names := design.input_names(cell)
		for i in names.size():
			var about: String = str(own[i][1]) if i < own.size() else ""
			ports.append({"way": "in", "name": names[i], "kind": LogicPorts.Kind.NUMBER, "tip": about if not about.is_empty() else "Linked to its input."})
		for name in design.outputs_of(cell):
			ports.append({"way": "out", "name": name, "kind": LogicPorts.Kind.NUMBER, "tip": "Set by its code with output(\"%s\", …)." % name})
		if ports.is_empty():
			_rows.add_child(_note("Nothing linked yet, and no outputs in its code."))
	else:
		ports.assign(LogicPorts.of(id, design.setting_of(cell)))
	for port: Dictionary in ports:
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 8)
		row.tooltip_text = port.tip
		var mark := PortMark.new()
		mark.type = port.kind
		mark.way = port.way
		row.add_child(mark)
		var title := Label.new()
		title.theme_type_variation = &"Body"
		title.text = port.name
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(title)
		var kind := Label.new()
		kind.theme_type_variation = &"Caption"
		kind.text = "%s %s" % [LogicPorts.KIND_NAMES[port.kind], "input" if port.way == "in" else "output"]
		kind.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(kind)
		_rows.add_child(row)


## A whole engine: what it adds up to, and the button to its own page.
func _add_engine(design: VehicleDesign, cell: Vector3i) -> void:
	_text.text = "Every crankshaft in this line is one engine. These options are for all of it."
	var open := Button.new()
	open.text = "Edit Engine"
	open.theme_type_variation = &"SmallButton"
	open.focus_mode = Control.FOCUS_NONE
	open.custom_minimum_size.y = 46
	open.tooltip_text = "Its own page: how many cylinders it has, where they point, their heads and cooling (or double click the engine)."
	open.pressed.connect(func() -> void: engine_wanted.emit(cell))
	_rows.add_child(open)
	_section("Engine")
	_engine_rows = GridContainer.new()
	_engine_rows.columns = 2
	_rows.add_child(_engine_rows)
	_show_engine(design, cell)


func _show_engine(design: VehicleDesign, cell: Vector3i) -> void:
	var state := [design.build.get_fingerprint(), design.settings.hash()]
	if _engine_rows.has_meta(&"of") and _engine_rows.get_meta(&"of") == state:
		return
	_engine_rows.set_meta(&"of", state)
	var sections := design.engine_at(cell)
	if sections.is_empty():
		return
	_title.text = EngineText.name_of(sections.map(func(one: Dictionary) -> Dictionary: return UnpBuild.read_setup(int(one.shape), int(one.turn), int(one.setup))))
	for old in _engine_rows.get_children():
		_engine_rows.remove_child(old)
		old.queue_free()
	var figures := design.build.get_engine_figures(sections, design.settings)
	var manifolds := EngineText.manifolds(figures).map(func(one: Array) -> Array: return ["%s Manifolds" % one[0], "%d of %d cylinders" % [one[1], one[2]]])
	for row: Array in EngineText.rows(figures, sections.size()) + manifolds:
		for k in 2:
			var label := Label.new()
			label.theme_type_variation = &"Caption" if k == 0 else &"Body"
			label.text = row[k]
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if k == 1 else HORIZONTAL_ALIGNMENT_LEFT
			_engine_rows.add_child(label)


## A processor's button to its own page, and whether its code works.
func _add_processor(design: VehicleDesign, cell: Vector3i, _locked: bool) -> void:
	var program := UnpProgram.new()
	if not program.compile(str(design.get_setting(cell, &"code")), design.input_names(cell), LogicKeys.input_room(design.id_at(cell))):
		_rows.add_child(_note("Its code has a mistake on line %d: it gives nothing until that is fixed." % program.get_error_line()))
	var open := Button.new()
	open.text = "Edit Processor"
	open.theme_type_variation = &"SmallButton"
	open.focus_mode = Control.FOCUS_NONE
	open.tooltip_text = "Its own page: overview, code, saving and loading (or double click the processor)."
	open.pressed.connect(func() -> void: processor_wanted.emit(cell))
	_rows.add_child(open)


## A slider panel: how many and how fast, then each slider's name, lowest, highest and start.
func _add_sliders(design: VehicleDesign, cell: Vector3i, entries: Array, locked: bool) -> void:
	_shown_count = LogicPorts.slider_count(design.setting_of(cell))
	_section("Options")
	for entry: Array in entries:
		if entry[0] in [&"count", &"sensitivity"]:
			_add_setting(design, cell, entry, locked)
	for i in _shown_count:
		_section("Slider %d" % (i + 1))
		_row("Name", _name_field(design, cell, VehicleDesign.SLIDER_NAMES[i], LogicKeys.MOST_NAME, locked))
		for entry: Array in entries:
			if entry[0] in [LogicPorts.slider_setting(&"min", i), LogicPorts.slider_setting(&"max", i), LogicPorts.slider_setting(&"start", i)]:
				_add_setting(design, cell, entry, locked)


## A gearbox: what it is, and under Advanced each of its gears.
func _add_gears(design: VehicleDesign, cell: Vector3i, entries: Array, locked: bool) -> void:
	var box := _gearbox_of(design, cell)
	_shown_gears = _gears_of(box)
	_shown_room = int(box.get("room", 0))
	var single := func(entry: Array) -> int: return int(str(entry[0]).trim_prefix("gear_")) if str(entry[0]).trim_prefix("gear_").is_valid_int() else 0
	_section("Options")
	for entry: Array in entries:
		if entry[0] == &"gears":
			if _shown_gears > 0:   # no more than it has room for
				var most := entry.duplicate()
				most[4] = float(_shown_room)
				_add_setting(design, cell, most, locked)
		elif single.call(entry) == 0:
			_add_setting(design, cell, entry, locked)
	if _shown_gears > 0:
		_section("Advanced")
		_rows.add_child(_note("Turns in for one out, for a gear of its own ratio."))
	for entry: Array in entries:
		if single.call(entry) > 0 and single.call(entry) <= _shown_gears:
			_add_setting(design, cell, entry, locked)


## What a gearbox is (UnpBuild.get_drive()), {} for none.
static func _gearbox_of(design: VehicleDesign, cell: Vector3i) -> Dictionary:
	for box: Dictionary in design.build.get_drive(design.settings).gearboxes:
		if box.at == cell:
			return box
	return {}


## The gears it has, 0 without steps.
static func _gears_of(box: Dictionary) -> int:
	return 0 if box.is_empty() or box.stepless else int(box.gears)


## One of PART_SETTINGS: a check for a switch, a list for a choice, a slider with its value for a
## share (0 to 100), else a number to type or step.
func _add_setting(design: VehicleDesign, cell: Vector3i, entry: Array, locked: bool) -> void:
	var setting: StringName = entry[0]
	var value: Variant = design.get_setting(cell, setting)
	var tip: String = TIPS.get(setting, "")
	if setting == &"sensitivity" and design.id_at(cell) == &"slider":
		tip = "How much of its travel a slider moves in a second while its key is held."
	if entry.size() == 3:
		if setting == &"toggle":
			_shown_toggle = int(value == true)
		var check := CheckButton.new()
		check.text = entry[1]
		check.focus_mode = Control.FOCUS_NONE
		check.button_pressed = bool(value)
		check.disabled = locked
		check.toggled.connect(func(on: bool) -> void: setting_changed.emit(cell, setting, on))
		_rows.add_child(check)
		_values[setting] = [check, null, entry]
		return
	if entry.size() == 7:   # a choice among names
		var choice := OptionButton.new()
		for name: String in entry[6]:
			choice.add_item(name)
		choice.select(clampi(int(value), 0, (entry[6] as Array).size() - 1))
		choice.focus_mode = Control.FOCUS_NONE
		choice.disabled = locked
		choice.item_selected.connect(func(index: int) -> void: setting_changed.emit(cell, setting, float(index)))
		_row(entry[1], choice, tip)
		_values[setting] = [choice, null, entry]
		return
	var position := design.id_at(cell) == &"switch" and setting == &"start"   # 0 to 1, or 2 with three positions
	if position:
		_shown_three = int(design.get_setting(cell, &"three") == true)
	if (float(entry[3]) == 0.0 and float(entry[4]) == 100.0) or position or LogicPorts.is_engine(design.id_at(cell)):   # a share, or a switch's position
		var box := HBoxContainer.new()
		var slider := HSlider.new()
		slider.min_value = entry[3]
		slider.max_value = (2.0 if _shown_three == 1 else 1.0) if position else entry[4]
		slider.step = entry[5]
		if position:
			slider.tick_count = int(slider.max_value) + 1
			slider.ticks_on_borders = true
		slider.value = float(value)
		slider.focus_mode = Control.FOCUS_NONE
		slider.custom_minimum_size = Vector2(110, 28)
		slider.editable = not locked
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var shown := Label.new()
		shown.theme_type_variation = &"Body"
		shown.custom_minimum_size.x = 34
		shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		shown.text = str(roundi(float(value)))
		slider.value_changed.connect(func(to: float) -> void:
			shown.text = str(roundi(to))
			setting_changed.emit(cell, setting, to))
		box.add_child(slider)
		box.add_child(shown)
		_row(entry[1], box, tip)
		_values[setting] = [slider, shown, entry]
		var id := design.id_at(cell)
		if setting == &"strength" and PartCatalog.torque_of(id) > 0.0:   # what that strength is
			var strong := _note(PartCatalog.strength_text(id, float(value)))
			slider.value_changed.connect(func(to: float) -> void: strong.text = PartCatalog.strength_text(id, to))
			_rows.add_child(strong)
			_values[setting].append(strong)
		return
	var number := SpinBox.new()
	number.min_value = entry[3]
	number.max_value = entry[4]
	number.step = entry[5]
	number.value = float(value)
	number.editable = not locked
	number.select_all_on_focus = true
	number.value_changed.connect(func(to: float) -> void: setting_changed.emit(cell, setting, to))
	_row(entry[1], number, tip)
	_values[setting] = [number, null, entry]


## The mark of a kind of value, as the logic tool draws it: a ring for an input, the shape for an output.
class PortMark extends Control:
	var type: LogicPorts.Kind
	var way := "in"

	func _init() -> void:
		custom_minimum_size = Vector2(22, 22)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var at := size * 0.5
		var color := LogicPorts.KIND_COLORS[type]
		draw_circle(at, 10.0, EditorLogicView.BACK)
		if way == "out":
			EditorLogicView.draw_shape(self, at, 6.5, type, color)
		else:
			EditorLogicView.draw_shape(self, at, 8.5, type, color)
			EditorLogicView.draw_shape(self, at, 4.5, type, EditorLogicView.BACK)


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
	lines.append("%d %s, %.2f m³, %s." % [int(body.parts), "part" if int(body.parts) == 1 else "parts", float(body.volume), PartCatalog.mass_text(float(body.get("mass", 0.0)))])
	lines.append("Primary bodies collide with everything and show in the collider view (%s). Secondary bodies collide with nothing and have no collision shape." % InputActions.text(&"toggle_collider_view"))
	if not locked:
		lines.append("Click another body to merge the two. The merged body is primary or secondary as this one is.")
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


## A closed space (UnpBuild.get_volumes()), its number among them, its colour and kind.
func show_volume(space: Dictionary, number: int, color: Color, kind: int, locked: bool) -> void:
	_clear()
	visible = true
	_title.text = "Space %d" % number
	_title.add_theme_color_override(&"font_color", color.lightened(0.25))
	var parts := int(space.parts)
	var size := Vector3i(space.high) - Vector3i(space.low) + Vector3i.ONE
	var lines: PackedStringArray = []
	lines.append("%.2f m³ of room, %d %s inside it." % [float(space.space), parts, "part" if parts == 1 else "parts"])
	lines.append("%s by %s by %s m at most." % [_metres(size.x), _metres(size.y), _metres(size.z)])
	_text.text = "\n".join(lines)
	_section("Kind")
	var kinds := HBoxContainer.new()
	kinds.add_theme_constant_override(&"separation", 4)
	_rows.add_child(kinds)
	var about := _note(VehicleDesign.VOLUME_KINDS[kind][2])
	var group := ButtonGroup.new()
	for i in VehicleDesign.VOLUME_KINDS.size():
		var entry: Array = VehicleDesign.VOLUME_KINDS[i]
		var choice := Button.new()
		choice.text = entry[1]
		choice.theme_type_variation = &"SmallButton"
		choice.toggle_mode = true
		choice.button_group = group
		choice.focus_mode = Control.FOCUS_NONE
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.button_pressed = i == kind
		choice.disabled = locked
		choice.tooltip_text = entry[2]
		choice.pressed.connect(func() -> void:
			about.text = entry[2]
			volume_kind_chosen.emit(Vector3i(space.first), i))
		kinds.add_child(choice)
	_rows.add_child(about)


static func _metres(cells: int) -> String:
	return String.num(cells * VehicleDesign.GRID, 1)


func close() -> void:
	_clear()
	visible = false
	_title.remove_theme_color_override(&"font_color")
