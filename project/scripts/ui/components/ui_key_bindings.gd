class_name UiKeyBindings
extends VBoxContainer
## The binding boxes of one control. Click an empty box and press the key, key combination or
## mouse button to use. A box that is in use asks first (in red) and is changed on the second
## click. A binding something else already uses is only kept after another confirmation.
## Esc cancels at any point.

signal changed(bindings: Array)

enum Step { IDLE, CONFIRM_REPLACE, LISTENING, CONFIRM_SHARED }

const BOX_WIDTH := 190.0

var action: StringName
## Current bindings of any action, for the warning: Callable(StringName) -> Array.
var bindings_of: Callable
var boxes: Array[Button] = []

var _bindings: Array = []
var _step := Step.IDLE
var _slot := -1
var _pending := ""          # waiting for CONFIRM_SHARED
var _lone_modifier := ""    # a modifier held down, bound by itself if nothing else is pressed
var _row: HBoxContainer
var _message_row: HBoxContainer
var _message: Label
var _clear: Button

static var _active: UiKeyBindings   # only one row listens at a time


func _init(for_action: StringName, get_bindings: Callable) -> void:
	action = for_action
	bindings_of = get_bindings
	add_theme_constant_override(&"separation", 4)
	_row = HBoxContainer.new()
	var row := _row
	row.add_theme_constant_override(&"separation", 8)
	add_child(row)
	for slot in InputActions.SLOTS:
		var box := Button.new()
		box.theme_type_variation = &"SmallButton"
		box.custom_minimum_size = Vector2(BOX_WIDTH, 0)
		box.clip_text = true
		box.mouse_filter = Control.MOUSE_FILTER_PASS
		box.pressed.connect(_on_box_pressed.bind(slot))
		row.add_child(box)
		boxes.append(box)
	_message_row = HBoxContainer.new()
	_message_row.add_theme_constant_override(&"separation", 12)
	_message_row.visible = false
	add_child(_message_row)
	_message = Label.new()
	_message.theme_type_variation = &"Caption"
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message.add_theme_color_override(&"font_color", UI.palette.danger)
	_message_row.add_child(_message)
	_clear = Button.new()
	_clear.theme_type_variation = &"SmallButton"
	_clear.text = "Clear"
	_clear.pressed.connect(func() -> void: _store(""))
	_message_row.add_child(_clear)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			cancel())


## Puts something at the end of the row of boxes.
func add_beside(control: Control) -> void:
	_row.add_child(control)


func _exit_tree() -> void:
	cancel()


func show_bindings(bindings: Array) -> void:
	_bindings = bindings.duplicate()
	_bindings.resize(InputActions.SLOTS)
	_refresh()


func is_busy() -> bool:
	return _step != Step.IDLE


func cancel() -> void:
	if _step != Step.IDLE:
		_go(Step.IDLE)


func _on_box_pressed(slot: int) -> void:
	if slot != _slot:
		cancel()
		_slot = slot
	match _step:
		Step.IDLE: _go(Step.LISTENING if str(_bindings[slot]).is_empty() else Step.CONFIRM_REPLACE)
		Step.CONFIRM_REPLACE: _go(Step.LISTENING)
		Step.CONFIRM_SHARED: _store(_pending)


func _go(step: Step) -> void:
	if step != Step.IDLE:
		if _active and _active != self:
			_active.cancel()
		_active = self
	elif _active == self:
		_active = null
	_step = step
	_lone_modifier = ""
	if step == Step.IDLE:
		_slot = -1
	_refresh()


func _refresh() -> void:
	for slot in boxes.size():
		var box := boxes[slot]
		var binding := str(_bindings[slot]) if _bindings[slot] != null else ""
		box.text = InputActions.binding_text(binding) if not binding.is_empty() else "-"
		box.tooltip_text = box.text if not binding.is_empty() else "Click to add a binding"
		var hot := slot == _slot and _step != Step.IDLE
		for color: StringName in [&"font_color", &"font_hover_color", &"font_focus_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			if hot:
				box.add_theme_color_override(color, UI.palette.danger if _step != Step.LISTENING else UI.palette.highlight)
			else:
				box.remove_theme_color_override(color)
		if hot:
			match _step:
				Step.CONFIRM_REPLACE: box.text = "Replace?"
				Step.LISTENING: box.text = "Press a key…"
				Step.CONFIRM_SHARED: box.text = "Use anyway?"
	_message_row.visible = _step != Step.IDLE
	_clear.visible = _step == Step.CONFIRM_REPLACE
	match _step:
		Step.CONFIRM_REPLACE: _message.text = "Click the box again to replace %s. Esc cancels." % InputActions.binding_text(str(_bindings[_slot]))
		Step.LISTENING: _message.text = "Press a key, a combination or a mouse button. Esc cancels."
		Step.CONFIRM_SHARED:
			var others := InputActions.conflicts(action, _pending, bindings_of)
			var names := ", ".join(others.map(func(id: StringName) -> String: return "\"%s\"" % InputActions.label_of(id)))
			_message.text = "%s is already used by %s. Click the box again to use it for both. Esc cancels." % [
				InputActions.binding_text(_pending), names]


## Runs before any button or page sees the input, so every key can be bound.
func _input(event: InputEvent) -> void:
	if _step == Step.IDLE:
		return
	if InputActions.is_escape(event):
		cancel()
		get_viewport().set_input_as_handled()
		return
	if _step != Step.LISTENING:
		return
	if event is InputEventKey:
		get_viewport().set_input_as_handled()
		if InputActions.is_modifier_key(event):
			if event.pressed:
				_lone_modifier = InputActions.from_event(event)
			elif not _lone_modifier.is_empty():
				_capture(_lone_modifier)
		elif event.pressed and not event.echo:
			_capture(InputActions.from_event(event))
	elif event is InputEventMouseButton and event.pressed:
		get_viewport().set_input_as_handled()
		_capture(InputActions.from_event(event))


func _capture(binding: String) -> void:
	if binding.is_empty():
		return   # nothing that can be bound; keep waiting
	if binding in _bindings and _bindings[_slot] != binding:
		cancel()   # this control already has it
	elif InputActions.conflicts(action, binding, bindings_of).is_empty():
		_store(binding)
	else:
		_pending = binding
		_go(Step.CONFIRM_SHARED)


func _store(binding: String) -> void:
	_bindings[_slot] = binding
	_go(Step.IDLE)
	changed.emit(_bindings.duplicate())
