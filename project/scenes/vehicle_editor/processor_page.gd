class_name ProcessorPage
extends Control
## A processor's own page over the vehicle editor (the tune tool: double click, or Edit Processor).
## Three tabs: Overview (its name, its inputs as they are linked, its outputs), Logic (still to
## come) and Code (a small code editor with help). Save and Load keep programs in ProcessorLibrary.
##
## The page works on a copy; `finished` hands back the name and code when it closes, and the editor
## puts them on the part. When the code is opened, every linked input it doesn't use yet is added as
## a line `let name = input("Name")`; inputs the code no longer uses are unlinked when it closes.

signal finished(title: String, code: String)

const COMPILE_AFTER := 0.3         # seconds after the last key
const WORDS := ["let", "keep", "if", "else", "elif", "while", "break", "and", "or", "not", "true", "false", "pi", "input", "output"]
const EXAMPLES := [
	["A knob of 0 to 100 turns a servo 0 to 180 degrees", "output(\"Angle\", input(1) * 1.8)\n"],
	["Steering for two wheels, at most 40 degrees", "let steer = clamp(input(\"Steering\"), -40, 40)\noutput(\"Left\", steer)\noutput(\"Right\", -steer)\n"],
	["Follows its input smoothly", "keep now = 0\nnow += (input(1) - now) * min(1, dt() * 3)\noutput(\"Smooth\", now)\n"],
	["On for one second, off for one", "output(\"Blink\", floor(time()) % 2)\n"],
	["Switches on above 50 and off below 20", "keep on = 0\nlet value = input(1)\nif value > 50 {\n\ton = 1\n} else if value < 20 {\n\ton = 0\n}\noutput(\"Switch\", on)\n"],
	["Swings back and forth", "output(\"Swing\", sin(time() * 90) * 45)\n"],
]
const COMMANDS := [
	["let name = value", "A variable, worked out again on every run."],
	["keep name = value", "A variable kept from one run to the next; value is only its start."],
	["name = value   name += value", "Changes a variable (also -=, *=, /=)."],
	["if a { } else if b { } else { }", "Runs a block when a is true (not 0). elif is the same as else if."],
	["while a { }", "Runs a block again and again while a is true. break leaves it."],
	["input(\"Name\")   input(1)", "An input by the name of what is linked to it, or by its number. 0 if there is none."],
	["output(\"Name\", value)", "Sets an output; the name in quotes is the name of the output ring. Outputs keep their value."],
	["+  -  *  /  %  ^", "Add, subtract, multiply, divide (by 0 gives 0), remainder, power."],
	["==  !=  <  <=  >  >=", "Compare: 1 if true, 0 if not."],
	["and  or  not   &&  ||  !", "True (not 0) or false (0) combined."],
	["true  false  pi", "1, 0 and 3.14159…"],
	["# words   // words", "A comment, to the end of the line."],
]

var design: VehicleDesign
var cell := Vector3i.ZERO
var locked := false

var _name := LineEdit.new()
var _code := CodeEdit.new()
var _status := Label.new()
var _overview := VBoxContainer.new()
var _pages: Array[Control] = []
var _tabs: Array[Button] = []
var _help := PanelContainer.new()
var _help_list := VBoxContainer.new()
var _search := LineEdit.new()
var _compile_in := -1.0
var _program := UnpProgram.new()
var _saved_name := ""              # as it was opened or last saved or loaded: unsaved changes are asked about
var _saved_code := ""
var _dialog: Control


## Shows the processor at `at`: its name and code as they are now.
func setup(of: VehicleDesign, at: Vector3i, only_look: bool) -> void:
	design = of
	cell = at
	locked = only_look
	_build()
	_name.text = design.name_of(cell)
	_code.text = str(design.get_setting(cell, &"code"))
	_import_inputs()
	_code.clear_undo_history()
	_saved_name = _name.text
	_saved_code = str(design.get_setting(cell, &"code"))
	_name.editable = not locked
	_code.editable = not locked
	_compile()
	_show_tab(0)


func _ready() -> void:
	UI.push_focus_scope(self)


func _exit_tree() -> void:
	UI.pop_focus_scope(self)


# ------------------------------------------------------------------ making it

func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var back := ColorRect.new()
	back.color = Color(UI.palette.background, 0.97)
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
	# The title and the buttons of the whole page.
	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 10)
	column.add_child(top)
	var heading := Label.new()
	heading.theme_type_variation = &"Heading"
	heading.text = "Processor"
	top.add_child(heading)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(gap)
	_button(top, "Save", _save, "Save this program to your processors, to use again in other processors.")
	_button(top, "Load", _show_saved, "Load a program saved before into this processor.").disabled = locked
	_button(top, "Close", ask_close, "Back to the vehicle editor (Esc).")
	# The tabs.
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override(&"separation", 6)
	column.add_child(tabs)
	var group := ButtonGroup.new()
	for i in 3:
		var tab := _button(tabs, ["Overview", "Logic", "Code"][i], _show_tab.bind(i), "")
		tab.toggle_mode = true
		tab.button_group = group
		_tabs.append(tab)
	var body := PanelContainer.new()
	body.theme_type_variation = &"TextBlock"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)
	var stack := Control.new()
	body.add_child(stack)
	for page: Control in [_build_overview(), _build_logic(), _build_code()]:
		page.set_anchors_preset(Control.PRESET_FULL_RECT)
		stack.add_child(page)
		_pages.append(page)


func _button(row: Container, text: String, action: Callable, tip: String) -> Button:
	var button := Button.new()
	button.text = text
	button.theme_type_variation = &"SmallButton"
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tip
	button.pressed.connect(action)
	row.add_child(button)
	return button


func _build_overview() -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", 10)
	scroll.add_child(column)
	var caption := Label.new()
	caption.theme_type_variation = &"Body"
	caption.text = "Name"
	column.add_child(caption)
	_name.max_length = LogicKeys.MOST_NAME
	_name.custom_minimum_size.x = 360
	_name.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_name.text_changed.connect(func(_text: String) -> void: _show_overview())
	column.add_child(_name)
	_overview.add_theme_constant_override(&"separation", 6)
	column.add_child(_overview)
	return scroll


func _build_logic() -> Control:
	var center := CenterContainer.new()
	var text := Label.new()
	text.theme_type_variation = &"Body"
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.text = "Logic bricks, an easier way to put a program together, will come in a later version.\nFor now, write the program in the Code tab."
	center.add_child(text)
	return center


func _build_code() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override(&"separation", 6)
	column.add_child(bar)
	_button(bar, "Undo", func() -> void: _code.undo(), "Undo a change of the code (Ctrl+Z).")
	_button(bar, "Redo", func() -> void: _code.redo(), "Redo it (Ctrl+Y).")
	_button(bar, "Add Inputs", _import_inputs, "Add a line for every linked input the code doesn't use yet.").disabled = locked
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(gap)
	var help := _button(bar, "Help", func() -> void: _help.visible = not _help.visible, "Examples, and everything the code can use.")
	help.toggle_mode = true
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(split)
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code.gutters_draw_line_numbers = true
	_code.indent_automatic = true
	_code.auto_brace_completion_enabled = true
	_code.indent_use_spaces = false
	_code.caret_blink = true
	_code.minimap_draw = false
	_code.add_theme_font_size_override(&"font_size", 17)
	_code.syntax_highlighter = _highlighter()
	_code.text_changed.connect(func() -> void: _compile_in = COMPILE_AFTER)
	split.add_child(_code)
	_build_help()
	split.add_child(_help)
	_status.theme_type_variation = &"Body"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	return column


func _highlighter() -> CodeHighlighter:
	var colors := CodeHighlighter.new()
	colors.number_color = Color(0.72, 0.9, 0.6)
	colors.symbol_color = Color(0.75, 0.8, 0.9)
	colors.function_color = Color(0.5, 0.8, 1.0)
	colors.member_variable_color = Color(0.88, 0.92, 0.98)
	for word in WORDS:
		colors.add_keyword_color(word, Color(1.0, 0.62, 0.45) if not word in ["input", "output"] else Color(0.4, 0.85, 0.75))
	colors.add_color_region("#", "", Color(0.5, 0.56, 0.64), true)
	colors.add_color_region("//", "", Color(0.5, 0.56, 0.64), true)
	colors.add_color_region("\"", "\"", Color(0.95, 0.8, 0.45))
	return colors


func _build_help() -> void:
	_help.visible = false
	_help.custom_minimum_size.x = 430
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_help.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", 8)
	scroll.add_child(column)
	column.add_child(_help_heading("Examples"))
	for example: Array in EXAMPLES:
		var row := HBoxContainer.new()
		var text := Label.new()
		text.theme_type_variation = &"Caption"
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.text = example[0]
		text.tooltip_text = example[1]
		row.add_child(text)
		_button(row, "Insert", func() -> void:
			if not locked:
				_code.insert_text_at_caret(example[1])
				_code.grab_focus(), "Put this at the cursor:\n\n" + example[1]).disabled = locked
		column.add_child(row)
	column.add_child(_help_heading("Everything the code can use"))
	_search.placeholder_text = "Search"
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_text: String) -> void: _show_commands())
	column.add_child(_search)
	column.add_child(_help_list)
	_show_commands()


func _help_heading(text: String) -> Label:
	var label := Label.new()
	label.theme_type_variation = &"Body"
	label.text = text
	label.add_theme_color_override(&"font_color", UI.palette.highlight)
	return label


func _show_commands() -> void:
	for old in _help_list.get_children():
		old.queue_free()
	var wanted := _search.text.strip_edges().to_lower()
	var entries: Array = COMMANDS.duplicate()
	for function: Dictionary in UnpProgram.get_functions():
		entries.append([function.usage, function.does])
	for entry: Array in entries:
		if not wanted.is_empty() and not (entry[0] as String).to_lower().contains(wanted) and not (entry[1] as String).to_lower().contains(wanted):
			continue
		var usage := Label.new()
		usage.text = entry[0]
		usage.add_theme_color_override(&"font_color", Color(0.5, 0.8, 1.0))
		usage.add_theme_font_size_override(&"font_size", 15)
		_help_list.add_child(usage)
		var does := Label.new()
		does.theme_type_variation = &"Caption"
		does.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		does.text = entry[1]
		_help_list.add_child(does)


# ------------------------------------------------------------------ what it shows

func _show_tab(which: int) -> void:
	for i in _pages.size():
		_pages[i].visible = i == which
		_tabs[i].set_pressed_no_signal(i == which)
	if which == 2:
		_code.grab_focus()
	else:
		UI.clear_focus()


func _process(delta: float) -> void:
	if _compile_in >= 0.0:
		_compile_in -= delta
		if _compile_in < 0.0:
			_compile()


## Checks the code as it is now: the status line, the line of a mistake, the overview.
func _compile() -> void:
	_compile_in = -1.0
	var ok := _program.compile(_code.text, design.input_names(cell))
	for line in _code.get_line_count():
		_code.set_line_background_color(line, Color(0, 0, 0, 0))
	if ok:
		var outputs := _program.get_outputs()
		_status.text = "No mistakes. Outputs: %s." % (", ".join(outputs) if not outputs.is_empty() else "none (use output(\"Name\", value) to give one)")
		_status.add_theme_color_override(&"font_color", UI.palette.success)
	else:
		var line := _program.get_error_line()
		_status.text = "Line %d: %s" % [line, _program.get_error()]
		_status.add_theme_color_override(&"font_color", UI.palette.danger)
		if line >= 1 and line <= _code.get_line_count():
			_code.set_line_background_color(line - 1, Color(UI.palette.danger, 0.22))
	_show_overview()


func _show_overview() -> void:
	for old in _overview.get_children():
		old.queue_free()
	var names := design.input_names(cell)
	var used := _used_inputs()
	_overview_heading("Inputs")
	if names.is_empty():
		_overview_line("None linked. Link outputs of knobs, dials, servos, hinges or other processors to it with the logic tool.", true)
	for i in names.size():
		var from := design.processor_inputs(cell)[i]
		var at := LogicKeys.cell(from)
		var what := LogicPorts.describe(design.id_at(at), LogicKeys.suffix(from), design.setting_of(at))
		_overview_line("%d.  %s %s%s" % [i + 1, names[i], what, "" if names[i] in used else "   not used by the code"], not names[i] in used)
	_overview_heading("Outputs")
	var outputs := _program.get_outputs() if _program.is_compiled() else design.outputs_of(cell)
	if outputs.is_empty():
		_overview_line("None: the code names its outputs with output(\"Name\", value).", true)
	for name in outputs:
		var takers := PackedStringArray()
		for input: String in design.links:
			if design.links[input] == LogicKeys.output(cell, name):
				takers.append(design.name_of(LogicKeys.cell(input)))
		_overview_line("%s   %s" % [name, ("to " + ", ".join(takers)) if not takers.is_empty() else "(not linked)"], takers.is_empty())
	_overview_heading("Code")
	_overview_line(_status.text, false)


func _overview_heading(text: String) -> void:
	var label := _help_heading(text)
	_overview.add_child(label)


func _overview_line(text: String, muted: bool) -> void:
	var label := Label.new()
	label.theme_type_variation = &"Caption" if muted else &"Body"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = text
	_overview.add_child(label)


## The names of the inputs the code takes, by name or by number (with its program as last compiled).
func _used_inputs() -> PackedStringArray:
	var names := design.input_names(cell)
	var out := PackedStringArray()
	if not _program.is_compiled():
		return names   # nothing is unlinked while the code has a mistake
	for name in _program.get_named_inputs():
		out.append(name)
	for number in _program.get_numbered_inputs():
		if number >= 1 and number <= names.size():
			out.append(names[number - 1])
	return out


## A line `let name = input("Name")` at the top for every linked input the code doesn't use yet.
func _import_inputs() -> void:
	if locked:
		return
	_program.compile(_code.text, design.input_names(cell))
	if not _program.is_compiled():
		return
	var used := _used_inputs()
	var lines := PackedStringArray()
	var taken := {}
	for name in design.input_names(cell):
		if name in used:
			continue
		var word := _word_for(name, taken)
		lines.append("let %s = input(\"%s\")" % [word, name])
	if lines.is_empty():
		return
	var at := 0   # after the comments at the top
	while at < _code.get_line_count() and _code.get_line(at).strip_edges().begins_with("#"):
		at += 1
	_code.begin_complex_operation()
	if at < _code.get_line_count():
		_code.insert_line_at(at, "\n".join(lines))
	else:
		_code.insert_text("\n".join(lines) + "\n", _code.get_line_count() - 1, _code.get_line(_code.get_line_count() - 1).length())
	_code.end_complex_operation()
	_compile()


## A name for a variable made from an input's name, not used in the code yet.
func _word_for(name: String, taken: Dictionary) -> String:
	var word := ""
	for character in name.to_lower():
		word += character if (character >= "a" and character <= "z") or (character >= "0" and character <= "9") else "_"
	word = word.strip_edges().trim_prefix("_").trim_suffix("_")
	if word.is_empty() or (word[0] >= "0" and word[0] <= "9") or word in WORDS:
		word = "in_" + word
	var out := word
	var n := 2
	var code := _code.text
	while taken.has(out) or RegEx.create_from_string("\\b%s\\b" % out).search(code) != null:
		out = "%s_%d" % [word, n]
		n += 1
	taken[out] = true
	return out


# ------------------------------------------------------------------ saving and closing

func _is_changed() -> bool:
	return _name.text != _saved_name or _code.text != _saved_code


func _save() -> void:
	var title := LogicKeys.clean_name(_name.text)
	if title.is_empty():   # a name first: the program is saved under the processor's name
		_dialog = UiDialog.ask_text(self, "Save Program", "What is this processor called?", "", "Save", func(entered: String) -> String:
			if LogicKeys.clean_name(entered).is_empty():
				return "Enter a name."
			_name.text = LogicKeys.clean_name(entered)
			_save.call_deferred()
			return "")
		return
	if ProcessorLibrary.save(title, _code.text).is_empty():
		_dialog = UiDialog.tell(self, "Not saved", "The program couldn't be written to your processors.")
		return
	_name.text = title
	_saved_name = title
	_saved_code = _code.text
	_status.text = "Saved to your processors as \"%s\". " % title + _status.text


func _show_saved() -> void:
	var saved := ProcessorLibrary.list()
	if saved.is_empty():
		_dialog = UiDialog.tell(self, "No processors saved yet", "Save a program with Save, and it can be loaded into any processor.")
		return
	var answers := {}
	for one in saved.slice(0, 8):
		var file: String = one.file
		answers[one.name] = func() -> void: _load(file)
	_dialog = UiDialog.ask(self, "Load a processor", "Its name and code replace this processor's. Links stay as they are.%s" % (
		"\nThe 8 saved last are shown." if saved.size() > 8 else ""), answers)


func _load(file: String) -> void:
	var data := ProcessorLibrary.read(file)
	if data.is_empty():
		_dialog = UiDialog.tell(self, "Can't be read", "That saved processor can't be read.")
		return
	_name.text = data.name
	_code.text = data.code
	_saved_name = _name.text
	_saved_code = _code.text
	_import_inputs()
	_compile()


## Closes, asking first about a program that isn't saved to the processors.
func ask_close() -> void:
	if is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion():
		return
	if locked or not _is_changed():
		_close()
		return
	_dialog = UiDialog.ask(self, "Save this processor?", "Its program isn't saved to your processors. It stays on this part either way.",
		{"Save": func() -> void:
			_save()
			_close(),
		"Don't Save": _close})


func _close() -> void:
	if not locked:
		finished.emit(LogicKeys.clean_name(_name.text), _code.text)
	queue_free()


## The inputs the code doesn't use, which closing unlinks (VehicleEditor).
func unused_inputs() -> PackedStringArray:
	_program.compile(_code.text, design.input_names(cell))
	var used := _used_inputs()
	var out := PackedStringArray()
	var keys := design.processor_inputs(cell)
	var names := design.input_names(cell)
	for i in names.size():
		if not names[i] in used:
			out.append(LogicKeys.input(cell, i + 1))
	return out if keys.size() == names.size() else PackedStringArray()


## Ctrl+S saves even while the code has the keyboard.
func _input(event: InputEvent) -> void:
	if is_instance_valid(_dialog) or not is_visible_in_tree():
		return
	if event is InputEventKey and InputActions.triggered(event, &"editor_save"):
		get_viewport().set_input_as_handled()
		_save()


func _unhandled_input(event: InputEvent) -> void:
	if InputActions.is_escape(event):
		get_viewport().set_input_as_handled()
		ask_close()
