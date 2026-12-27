class_name EditorChat
extends PanelContainer
## The chat of those who build one vehicle together (SharedBuild), in the bottom-right corner of the
## vehicle editor: a channel of its own, apart from the chat and voice of the world. It is there only
## while at least one other player builds along. "editor_chat" (/) types in it: Enter sends, Esc
## stops. "editor_talk" (`, held) talks to them (Voice), who hear it wherever they are.

const WIDTH := 380.0
const KEPT := 40                   # lines
const SHOWN := 6                   # lines without scrolling
const BURST := 5                   # lines one may send ...
const BURST_SECONDS := 5.0         # ... in this many seconds

var sharing: SharedBuild

var _lines: Array[String] = []
var _history := RichTextLabel.new()
var _input := LineEdit.new()
var _status := Label.new()
var _sent_at: Array[float] = []


func _init() -> void:
	theme_type_variation = &"TextBlock"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, 0)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 4)
	add_child(column)
	var head := Label.new()
	head.theme_type_variation = &"Caption"
	head.text = "Editor Chat"
	column.add_child(head)
	_history.bbcode_enabled = true
	_history.scroll_following = true
	_history.fit_content = false
	_history.custom_minimum_size = Vector2(WIDTH - 24.0, 0.0)
	_history.add_theme_font_size_override(&"normal_font_size", 15)
	_history.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(_history)
	_input.max_length = Chat.MOST_LENGTH
	_input.placeholder_text = "Say something to those building with you"
	_input.visible = false
	_input.add_theme_font_size_override(&"font_size", 15)
	_input.text_submitted.connect(_send)
	_input.gui_input.connect(_on_input_key)
	_input.focus_exited.connect(func() -> void: _input.visible = false)
	column.add_child(_input)
	_status.theme_type_variation = &"Caption"
	_status.add_theme_font_size_override(&"font_size", 13)
	_status.modulate = Color(1, 1, 1, 0.7)
	column.add_child(_status)


## Bottom right, out of the way of the hotbar and the tool buttons.
func place_in_corner() -> void:
	set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_right = -20
	offset_bottom = -20
	offset_left = -20 - WIDTH
	offset_top = -20


func set_sharing(to: SharedBuild) -> void:
	if sharing == to:
		return
	if sharing:
		sharing.said.disconnect(_on_said)
		sharing.heard.disconnect(_on_heard)
		sharing.voice.building = null
	sharing = to
	_lines.clear()
	if sharing:
		sharing.said.connect(_on_said)
		sharing.heard.connect(_on_heard)
	refresh()


## Shown only while somebody else builds along; the voice channel is open just as long.
func refresh() -> void:
	var others: Array[int] = sharing.companions() if sharing and sharing.is_editing else ([] as Array[int])
	var on := not others.is_empty()
	if sharing and sharing.voice:
		sharing.voice.building = sharing if on else null
	if not on:
		stop_typing()
		visible = false
		return
	visible = true
	_show_lines()
	_show_status(others)


## Starts typing, if the chat is there. False if it isn't.
func start_typing() -> bool:
	if not visible:
		return false
	_input.visible = true
	_input.grab_focus()
	return true


func stop_typing() -> void:
	_input.text = ""
	if _input.has_focus():
		_input.release_focus()
	_input.visible = false


func is_typing() -> bool:
	return _input.visible and _input.has_focus()


func _process(_delta: float) -> void:
	if visible and sharing:
		_show_status(sharing.companions())


func _show_status(others: Array[int]) -> void:
	var talking: PackedStringArray = []
	var voice := sharing.voice if sharing else null
	if voice and voice.is_talking():
		talking.append("you")
	for who in others:
		if voice and voice.is_talking_in_editor(who):
			talking.append(Net.member_name(who))
	var text := "%s: type   %s (hold): talk" % [InputActions.text(&"editor_chat"), InputActions.text(&"editor_talk")]
	if not Voice.is_on():
		text = "%s: type   Voice chat is off in the settings" % InputActions.text(&"editor_chat")
	if not talking.is_empty():
		text = "Talking: " + ", ".join(talking)
	if _status.text != text:
		_status.text = text


func _show_lines() -> void:
	_history.clear()
	if _lines.is_empty():
		_history.append_text("[color=#ffffff80]Only those building this vehicle with you see this.[/color]")
	for i in _lines.size():
		_history.append_text(("\n" if i > 0 else "") + _lines[i])
	var font := get_theme_default_font()
	var line := (font.get_height(15) if font else 18.0) + 2.0
	_history.custom_minimum_size.y = line * clampi(maxi(_lines.size(), 1), 1, SHOWN)


func _add(who: int, text: String) -> void:
	var name := Net.own_name() if who == Net.member else Net.member_name(who)
	_lines.append("[color=#%s]%s[/color]: %s" % [Net.color_of(who).to_html(false), Chat.escape(name), Chat.escape(text)])
	if _lines.size() > KEPT:
		_lines.pop_front()
	if visible:
		_show_lines()


func _send(typed: String) -> void:
	var text := Chat.clean(typed)
	if text.is_empty() or sharing == null:
		stop_typing()
		return
	var now := Time.get_ticks_msec() / 1000.0
	_sent_at = _sent_at.filter(func(at: float) -> bool: return now - at < BURST_SECONDS)
	if _sent_at.size() >= BURST:
		_input.text = ""
		_input.placeholder_text = "Wait a moment before sending more"
		return
	_sent_at.append(now)
	_add(Net.member, text)
	sharing.say(text)
	stop_typing()


func _on_input_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and key.keycode == KEY_ESCAPE:
		stop_typing()
		_input.accept_event()


func _on_said(from: int, text: String) -> void:
	_add(from, text)


func _on_heard(from: int, sound: PackedByteArray) -> void:
	if sharing and sharing.voice and visible:
		sharing.voice.take_editor(from, sound)
