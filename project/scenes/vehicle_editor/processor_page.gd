class_name ProcessorPage
extends Control
## A processor's own page over the vehicle editor (the tune tool: double click, or Edit Processor).
## Three tabs: Overview (its name, its size, its inputs, its outputs), Logic (the program as tiles on a grid,
## LogicBoard) and Code (a small code editor with help). Both show the same program: a change in one
## is in the other when it is opened (Ctrl+E switches between them). Save and Load open
## ProcessorLibraryPage.
##
## The page works on a copy; `finished` hands back what it became when it closes, and the editor puts
## that on the part. When the code is opened, every linked input it doesn't use yet is added as a line
## `let name = input("Name")`.
##
## Inputs (LogicKeys): while they are named after what is linked, those the code doesn't use are
## unlinked when it closes; once the code was changed here, the inputs it uses become its own. Its
## own inputs are added, named, described, moved and deleted on the Overview; renaming one renames it
## in the code too.

## {name, code, inputs (its own, [] for none), slots (for each of its own: the input it was, from 1,
## or 0 for a new one), unlink (inputs to unlink, while it has none of its own), layout (where the
## tiles of the Logic tab are, LogicGraph.layout())}
signal finished(result: Dictionary)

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
## (cell, size) -> whether the processor at the cell could be made that size (VehicleEditor).
var resize: Callable
## (cell, size) -> how many other parts making it that size would delete, -1 if it can't be.
var resize_cost: Callable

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
var _saved_inputs := []
var _opened_code := ""
var _had_own := false              # it had inputs of its own when it was opened
var _inputs := []                  # its own: [[name, description], …]; [] while named after what is linked
var _slots: Array[int] = []        # for each of its own, the input it was (from 1), 0 for a new one
var _input_rows := VBoxContainer.new()
var _input_notes: Array[Label] = []
var _input_mode := Label.new()
var _own_button: Button
var _add_button: Button
var _size_buttons: Array[Button] = []   # in the order of LogicKeys.PROCESSORS
var _size_note := Label.new()
var _dialog: Control
var _board := LogicBoard.new()
var _layout := {}                  # where the tiles are (LogicGraph.layout()), kept with the part
var _tab := 0


## Shows the processor at `at`: its name and code as they are now.
func setup(of: VehicleDesign, at: Vector3i, only_look: bool) -> void:
	design = of
	cell = at
	locked = only_look
	_inputs = design.own_inputs(cell).duplicate(true)
	_had_own = not _inputs.is_empty()
	for i in _inputs.size():
		_slots.append(i + 1)
	_build()
	_name.text = str(design.get_setting(cell, &"name"))   # "": not named yet
	_name.placeholder_text = PartCatalog.title_of(_size())
	_code.text = str(design.get_setting(cell, &"code"))
	var layout: Variant = design.get_setting(cell, &"layout")
	_layout = layout if layout is Dictionary else {}
	_board.locked = locked
	_saved_code = _code.text
	_import_inputs()
	_opened_code = _code.text   # changes from here make its inputs its own
	_code.clear_undo_history()
	_saved_name = _name.text
	_saved_inputs = _inputs.duplicate(true)
	_name.editable = not locked
	_code.editable = not locked
	_show_inputs()
	_compile()
	_show_tab(0)


## The names of its inputs as the code takes them: its own, or after what is linked.
func _names() -> PackedStringArray:
	if _inputs.is_empty():
		return design.input_names(cell)
	var out := PackedStringArray()
	for entry: Array in _inputs:
		out.append(entry[0])
	return out


func _size() -> StringName:
	return design.id_at(cell)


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
	_button(top, "Save", _save, "Save this processor to your saved processors, to use again in others (Ctrl+S).")
	_button(top, "Load", _show_saved, "Load a saved processor into this one.").disabled = locked
	_button(top, "Close", ask_close, "Back to the vehicle editor (Esc).")
	# The tabs.
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override(&"separation", 6)
	column.add_child(tabs)
	var group := ButtonGroup.new()
	for i in 3:
		var tab := _button(tabs, ["Overview", "Logic", "Code"][i], _show_tab.bind(i), ["", "The program as tiles. Ctrl+E switches between Logic and Code.", "The program as code. Ctrl+E switches between Logic and Code."][i])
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
	_name.max_length = VehicleDesign.most_name(_size())
	_name.custom_minimum_size.x = 360
	_name.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_name.tooltip_text = "Shown on its top: as many letters as its size has room for (%d)." % VehicleDesign.most_name(_size())
	_name.text_changed.connect(func(_text: String) -> void: _show_overview())
	column.add_child(_name)
	column.add_child(_help_heading("Size"))
	var sizes := HBoxContainer.new()
	sizes.add_theme_constant_override(&"separation", 8)
	column.add_child(sizes)
	for id in LogicKeys.PROCESSORS:
		var choice := _button(sizes, ProcessorLibrary.size_text(id), _ask_size.bind(id),
			"A Processor %s: room for %d inputs and %d letters on its top." % [ProcessorLibrary.size_text(id), LogicKeys.input_room(id), VehicleDesign.most_name(id)])
		choice.toggle_mode = true
		_size_buttons.append(choice)
	_size_note.theme_type_variation = &"Caption"
	_size_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_size_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sizes.add_child(_size_note)
	column.add_child(_help_heading("Inputs"))
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override(&"separation", 8)
	column.add_child(bar)
	_input_mode.theme_type_variation = &"Caption"
	_input_mode.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_input_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_input_mode)
	_add_button = _button(bar, "Add Input", _add_input, "A new input of its own, to link something to with the logic tool.")
	_own_button = _button(bar, "", _toggle_own, "")
	_input_rows.add_theme_constant_override(&"separation", 6)
	column.add_child(_input_rows)
	_overview.add_theme_constant_override(&"separation", 6)
	column.add_child(_overview)
	return scroll


func _build_logic() -> Control:
	_board.changed.connect(_take_tiles)
	_board.moved.connect(func() -> void: _layout = _board.layout())
	return _board


## The tiles were changed: their code becomes the code (one step of the Code tab's undo).
func _take_tiles(code: String) -> void:
	_code.begin_complex_operation()
	_code.select_all()
	_code.insert_text_at_caret(code)
	_code.end_complex_operation()
	_code.deselect()
	_layout = _board.layout()
	_compile()


## Shows the code as it is now as tiles.
func _show_tiles() -> void:
	_compile()
	var problem := ""
	if not _program.is_compiled():
		problem = "Line %d of the code has a mistake: %s\nFix it in the Code tab to see the tiles." % [_program.get_error_line(), _program.get_error()]
	_board.show_code(_code.text, _names(), _layout, problem)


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
	_take_fields()
	if _tab == 1 and which != 1 and not _board.has_problem():
		_layout = _board.layout()
	_tab = which
	if which == 1:
		_show_tiles()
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
	var ok := _program.compile(_code.text, _names(), LogicKeys.input_room(_size()))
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
	_show_input_notes()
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
	var names := _names()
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
	_program.compile(_code.text, _names(), LogicKeys.input_room(_size()))
	if not _program.is_compiled():
		return
	var used := _used_inputs()
	var lines := PackedStringArray()
	var taken := {}
	for name in _names():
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


# ------------------------------------------------------------------ its inputs

## Its inputs as rows: names and descriptions to change while they are its own, what is linked to each.
func _show_inputs() -> void:
	for old in _input_rows.get_children():
		_input_rows.remove_child(old)
		old.queue_free()
	_input_notes.clear()
	var own := not _inputs.is_empty()
	_input_mode.text = ("Its own inputs: link to them with the logic tool. Renaming one renames it in the code." if own
		else "Named after what is linked to them, until the code is changed here. Link outputs to it with the logic tool.")
	_own_button.text = "Name After Linked Parts" if own else "Set Inputs Here"
	_own_button.tooltip_text = ("Name its inputs after what is linked to them again: unlinked ones are dropped." if own
		else "Make its inputs its own, to name, describe, add and delete here.")
	_own_button.disabled = locked or (not own and design.input_names(cell).is_empty())
	_add_button.disabled = locked or _names().size() >= LogicKeys.input_room(_size())
	_show_size()
	var names := _names()
	if names.is_empty():
		var none := Label.new()
		none.theme_type_variation = &"Caption"
		none.text = "None yet."
		_input_rows.add_child(none)
	for i in names.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 8)
		_input_rows.add_child(row)
		var number := Label.new()
		number.theme_type_variation = &"Body"
		number.text = "%d." % (i + 1)
		number.custom_minimum_size.x = 34
		row.add_child(number)
		if own:
			var name := LineEdit.new()
			name.text = names[i]
			name.max_length = LogicKeys.MOST_NAME
			name.custom_minimum_size.x = 190
			name.editable = not locked
			name.tooltip_text = "Its name: input(\"%s\") in the code." % names[i]
			var entry: Array = _inputs[i]   # (the row's own input, wherever it has moved to when its field lets go)
			var rename := func() -> void: _rename_input(_index_of(entry), name.text)
			name.text_submitted.connect(func(_text: String) -> void:
				rename.call()
				name.release_focus())
			name.focus_exited.connect(rename)
			row.add_child(name)
			var about := LineEdit.new()
			about.text = str(_inputs[i][1])
			about.max_length = LogicKeys.MOST_ABOUT
			about.placeholder_text = "Description (shown in the logic tool)"
			about.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			about.editable = not locked
			var describe := func() -> void: entry[1] = LogicKeys.clean_about(about.text)
			about.text_submitted.connect(func(_text: String) -> void:
				describe.call()
				about.release_focus())
			about.focus_exited.connect(describe)
			row.add_child(about)
		else:
			var name := Label.new()
			name.theme_type_variation = &"Body"
			name.text = names[i]
			name.custom_minimum_size.x = 190
			row.add_child(name)
		var note := Label.new()
		note.theme_type_variation = &"Caption"
		note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		note.custom_minimum_size.x = 300
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL if not own else Control.SIZE_FILL
		row.add_child(note)
		_input_notes.append(note)
		if own and not locked:
			_button(row, "Up", _move_input.bind(i, -1), "Move it up: it becomes input %d." % i).disabled = i == 0
			_button(row, "Down", _move_input.bind(i, 1), "Move it down: it becomes input %d." % (i + 2)).disabled = i == names.size() - 1
			_button(row, "Delete", _delete_input.bind(i), "Delete this input; what is linked to it is unlinked.")
	_show_input_notes()


## What is linked to each input, and whether the code uses it.
func _show_input_notes() -> void:
	var used := _used_inputs()
	var names := _names()
	var linked := design.processor_inputs(cell)
	for i in mini(_input_notes.size(), names.size()):
		var from := ""
		if _inputs.is_empty():
			from = linked[i] if i < linked.size() else ""
		elif _slots[i] >= 1 and _slots[i] <= linked.size():
			from = linked[_slots[i] - 1]
		var text := "not linked"
		if not from.is_empty():
			var at := LogicKeys.cell(from)
			text = "from %s %s" % [design.source_name(from), LogicPorts.describe(design.id_at(at), LogicKeys.suffix(from), design.setting_of(at))]
		if not names[i] in used:
			text += "  ·  not used by the code"
		_input_notes[i].text = text
		_input_notes[i].tooltip_text = text


func _toggle_own() -> void:
	if locked:
		return
	if _inputs.is_empty():
		_make_own()
	else:
		_inputs = []
		_slots.clear()
	_show_inputs()
	_compile()


## Its inputs as they are named now become its own.
func _make_own() -> void:
	var names := design.input_names(cell)
	_inputs = []
	_slots.clear()
	for i in names.size():
		_inputs.append([names[i], ""])
		_slots.append(i + 1)


func _add_input() -> void:
	if locked:
		return
	if _inputs.is_empty():
		_make_own()
	if _inputs.size() >= LogicKeys.input_room(_size()):
		return
	var names := _names()
	var number := _inputs.size() + 1
	while ("Input %d" % number) in names:
		number += 1
	_inputs.append(["Input %d" % number, ""])
	_slots.append(0)
	_show_inputs()
	_compile()


## Where an input of its own is in the list now, -1 if it was deleted.
func _index_of(entry: Array) -> int:
	for i in _inputs.size():
		if is_same(_inputs[i], entry):
			return i
	return -1


## A name or description still being typed is taken (as when its field lets go), before the page
## does anything with them.
func _take_fields() -> void:
	var typing := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if typing is LineEdit and is_ancestor_of(typing):
		typing.release_focus()


## Renames an input of its own, in the code too (where it is taken by that name).
func _rename_input(i: int, text: String) -> void:
	if i < 0 or i >= _inputs.size():
		return
	var old: String = _inputs[i][0]
	var wanted := LogicKeys.clean_name(text)
	if wanted.is_empty() or wanted == old:
		_show_inputs.call_deferred()
		return
	var names := _names()
	names[i] = wanted
	names = LogicKeys.unique(names)   # not the name of another
	var new: String = names[i]
	_inputs[i][0] = new
	var from := "input(\"%s\")" % old
	if _code.text.contains(from):
		_code.begin_complex_operation()
		var caret := Vector2i(_code.get_caret_column(), _code.get_caret_line())
		_code.text = _code.text.replace(from, "input(\"%s\")" % new)
		_code.set_caret_line(caret.y)
		_code.set_caret_column(caret.x)
		_code.end_complex_operation()
	_show_inputs.call_deferred()   # not while its field still has the keyboard
	_compile()


func _move_input(i: int, by: int) -> void:
	var j := i + by
	if j < 0 or j >= _inputs.size():
		return
	var entry: Array = _inputs[i]
	_inputs[i] = _inputs[j]
	_inputs[j] = entry
	var slot := _slots[i]
	_slots[i] = _slots[j]
	_slots[j] = slot
	_show_inputs()
	_compile()


func _delete_input(i: int) -> void:
	if i >= _inputs.size():
		return
	_inputs.remove_at(i)   # with none left, they are named after what is linked again
	_slots.remove_at(i)
	_show_inputs()
	_compile()


# ------------------------------------------------------------------ its size

## The size buttons as it is now.
func _show_size() -> void:
	var now := _size()
	for i in _size_buttons.size():
		_size_buttons[i].set_pressed_no_signal(LogicKeys.PROCESSORS[i] == now)
		_size_buttons[i].disabled = locked
	_size_note.text = "Room for %d inputs (%d used) and %d letters on its top." % [LogicKeys.input_room(now), _names().size(), VehicleDesign.most_name(now)]


## A size button: larger asks first if parts where it grows would be deleted; smaller asks first if
## inputs past its room would be deleted, or its name shortened.
func _ask_size(to: StringName) -> void:
	_take_fields()
	_show_size()   # (pressed again only once it is that size)
	var now := _size()
	if locked or to == now or (is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion()):
		return
	var text := ProcessorLibrary.size_text(to)
	var cost: int = resize_cost.call(cell, to) if resize_cost.is_valid() else -1
	if cost < 0:
		_dialog = UiDialog.tell(self, "Not resized", "This processor can't be a Processor %s here." % text)
		return
	var warnings := PackedStringArray()
	var names := _names()
	var room := LogicKeys.input_room(to)
	if names.size() > room:
		var lost := names.slice(room)
		warnings.append("A Processor %s has room for %d inputs: %s %s deleted, with %s linked to %s." % [text, room,
			", ".join(lost), "is" if lost.size() == 1 else "are", "what is" if lost.size() == 1 else "what is", "it" if lost.size() == 1 else "them"])
	var outputs := _all_outputs()
	if outputs > room:
		warnings.append("Its code has %d outputs, and a Processor %s has room for %d: the code has a mistake until there are fewer." % [outputs, text, room])
	var letters := VehicleDesign.most_name(to)
	if _name.text.strip_edges().length() > letters:
		warnings.append("Its name is shortened to \"%s\"." % _name.text.substr(0, letters).strip_edges())
	if cost > 0:
		warnings.append("%d %s where it grows will be deleted." % [cost, "part" if cost == 1 else "parts"])
	if warnings.is_empty():
		_resize_to(to)
		return
	var larger := LogicKeys.PROCESSORS.find(to) > LogicKeys.PROCESSORS.find(now)
	_dialog = UiDialog.ask(self, "Make this processor %s?" % ("larger" if larger else "smaller"), " ".join(warnings),
		{"Make Larger" if larger else "Make Smaller": _resize_to.bind(to)})


## How many outputs the code names, whatever room this processor has.
func _all_outputs() -> int:
	var probe := UnpProgram.new()
	probe.compile(_code.text, _names())
	return probe.get_outputs().size()


func _resize_to(to: StringName) -> void:
	if not resize.is_valid() or not resize.call(cell, to):
		_dialog = UiDialog.tell(self, "Not resized", "This processor can't be a Processor %s here." % ProcessorLibrary.size_text(to))
		_show_size()
		return
	var room := LogicKeys.input_room(to)
	if _inputs.size() > room:   # its own past its room go; what is linked to them is unlinked when it closes
		_inputs.resize(room)
		_slots.resize(room)
	elif _inputs.is_empty():   # named after what is linked: links past its room go now
		for slot in range(room + 1, LogicKeys.MOST_INPUTS + 1):
			if design.links.has(LogicKeys.input(cell, slot)):
				design.apply_extra(["link", LogicKeys.input(cell, slot), ""])
	_fit_size()
	_show_inputs()
	_compile()
	_status.text = "Now a Processor %s. " % ProcessorLibrary.size_text(to) + _status.text


## The name field and the size buttons after its size changed.
func _fit_size() -> void:
	var letters := VehicleDesign.most_name(_size())
	_name.max_length = letters
	_name.text = _name.text.substr(0, letters).strip_edges()
	_name.tooltip_text = "Shown on its top: as many letters as its size has room for (%d)." % letters
	_name.placeholder_text = PartCatalog.title_of(_size())
	_show_size()


# ------------------------------------------------------------------ saving and closing

func _is_changed() -> bool:
	return _name.text != _saved_name or _code.text != _saved_code or _inputs != _saved_inputs


## Its own inputs, or as they are named now.
func _inputs_now() -> Array:
	if not _inputs.is_empty():
		return _inputs.duplicate(true)
	var out := []
	for name in design.input_names(cell):
		out.append([name, ""])
	return out


func _save(then := Callable()) -> void:
	if is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion():
		return
	_take_fields()
	var page := ProcessorLibraryPage.new()
	page.saving = true
	page.current = {"name": LogicKeys.clean_name(_name.text), "code": _code.text, "inputs": _inputs_now()}
	page.saved.connect(func(title: String) -> void:
		_name.text = title.substr(0, VehicleDesign.most_name(_size())).strip_edges()
		if _inputs.is_empty() and not design.input_names(cell).is_empty():
			_make_own()   # as it was saved
			_show_inputs()
		_saved_name = _name.text
		_saved_code = _code.text
		_saved_inputs = _inputs.duplicate(true)
		_status.text = "Saved as \"%s\". " % title + _status.text
		if then.is_valid():
			then.call())
	add_child(page)
	_dialog = page


func _show_saved() -> void:
	if locked or (is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion()):
		return
	var page := ProcessorLibraryPage.new()
	page.loaded.connect(_load_asked)
	add_child(page)
	_dialog = page


## Loads a saved processor (ProcessorLibrary.read() or a preset). Neither its size nor its layout was
## saved: this processor stays as large as it is if the program's inputs fit, else it grows to the
## smallest size they fit in (asking first if parts where it grows would be deleted).
func _load_asked(data: Dictionary) -> void:
	var probe := UnpProgram.new()   # (room for its inputs and for its outputs)
	probe.compile(str(data.get("code", "")), PackedStringArray())
	var count := maxi((data.get("inputs", []) as Array).size(), probe.get_outputs().size())
	var needed := LogicKeys.smallest_for(count)
	if LogicKeys.PROCESSORS.find(needed) <= LogicKeys.PROCESSORS.find(_size()):
		load_data(data)
		return
	var cost: int = resize_cost.call(cell, needed) if resize_cost.is_valid() else -1
	var why := "\"%s\" has %d inputs and %d outputs: it needs a Processor %s." % [data.name, (data.get("inputs", []) as Array).size(), probe.get_outputs().size(), ProcessorLibrary.size_text(needed)]
	if cost < 0:
		_dialog = UiDialog.tell(self, "Not loaded", why + " This processor can't grow here.")
		return
	var grow := func() -> void:
		if not resize.is_valid() or not resize.call(cell, needed):
			_dialog = UiDialog.tell(self, "Not loaded", why + " This processor can't grow here.")
			return
		_fit_size()
		load_data(data)
	if cost > 0:
		_dialog = UiDialog.ask(self, "Make this processor larger?", why + " %d %s where it grows will be deleted." % [cost, "part" if cost == 1 else "parts"],
			{"Make Larger": grow})
	else:
		grow.call()


## Takes the name, code and inputs of a saved processor: its own inputs keep what is linked to them in
## order.
func load_data(data: Dictionary) -> void:
	_name.max_length = VehicleDesign.most_name(_size())
	_name.text = str(data.name).substr(0, _name.max_length).strip_edges()
	_code.text = data.code
	_inputs = (data.get("inputs", []) as Array).duplicate(true)
	_slots.clear()
	for i in _inputs.size():
		_slots.append(i + 1)
	if _inputs.is_empty():
		_import_inputs()
	_saved_name = _name.text
	_saved_code = _code.text
	_saved_inputs = _inputs.duplicate(true)
	_show_inputs()
	_compile()
	_layout = {}   # another program: its tiles are laid out anew
	if _tab == 1:
		_show_tiles()


## Closes, asking first about changes that aren't saved to the saved processors.
func ask_close() -> void:
	if is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion():
		return
	_take_fields()
	if locked or not _is_changed():
		_close()
		return
	_dialog = UiDialog.ask(self, "Save this processor?", "It isn't saved to your saved processors. Its changes stay on this part either way.",
		{"Save": func() -> void: _save(_close), "Exit Without Saving": _close})


func _close() -> void:
	if not locked:
		finished.emit(result())
	queue_free()


## What it became (`finished`). Once the code was changed here, the inputs it uses become its own.
func result() -> Dictionary:
	_take_fields()
	if _tab == 1 and not _board.has_problem():
		_layout = _board.layout()
	var out := {"name": LogicKeys.clean_name(_name.text), "code": _code.text, "inputs": [], "slots": [], "unlink": PackedStringArray(), "layout": _layout}
	if not _inputs.is_empty() or _had_own:
		out.inputs = _inputs.duplicate(true)
		out.slots = _slots.duplicate()
		return out
	var unused := unused_inputs()
	if _code.text == _opened_code:
		out.unlink = unused
		return out
	var names := design.input_names(cell)
	for i in names.size():
		if not LogicKeys.input(cell, i + 1) in unused:
			out.inputs.append([names[i], ""])
			out.slots.append(i + 1)
	return out


## The inputs the code doesn't use, while they are named after what is linked.
func unused_inputs() -> PackedStringArray:
	if not _inputs.is_empty():
		return PackedStringArray()
	_program.compile(_code.text, design.input_names(cell), LogicKeys.input_room(_size()))
	var used := _used_inputs()
	var out := PackedStringArray()
	var names := design.input_names(cell)
	for i in names.size():
		if not names[i] in used:
			out.append(LogicKeys.input(cell, i + 1))
	return out


## Ctrl+S saves even while the code has the keyboard.
func _input(event: InputEvent) -> void:
	if is_instance_valid(_dialog) or not is_visible_in_tree():
		return
	if event is InputEventKey and InputActions.triggered(event, &"editor_save"):
		get_viewport().set_input_as_handled()
		_save()
	elif event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).ctrl_pressed and (event as InputEventKey).keycode == KEY_E and _tab != 0:
		get_viewport().set_input_as_handled()   # between the tiles and the code
		_show_tab(2 if _tab == 1 else 1)


func _unhandled_input(event: InputEvent) -> void:
	if InputActions.is_escape(event):
		get_viewport().set_input_as_handled()
		ask_close()
