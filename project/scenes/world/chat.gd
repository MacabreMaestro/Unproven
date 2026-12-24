class_name Chat
extends Control
## Chat, in the bottom-left corner above the keys: three tabs, Local (players within LOCAL_RADIUS,
## also shown over their heads: NameTags), Global (everyone in the world; the world can switch it
## off: WorldShare "global_chat") and System (what the game tells you).
##
## Closed, it shows only the last lines for a few seconds after they come. "chat_open" (Enter)
## opens it for typing: Enter sends, Esc closes, Tab goes to the next tab. While typing the
## character stands still. The HUD it is on is hidden in the vehicle editor, photo mode and menus,
## and so is the chat.
##
## On the way: SharedWorld Kind.CHAT, [u32 number, u8 channel, text]; the host checks and passes it on.

signal typing_changed

enum Channel { LOCAL, GLOBAL, SYSTEM }

const LOCAL_RADIUS := 50.0         # metres
const MOST_LENGTH := 200           # characters in one message
const KEPT := 100                  # lines kept in each tab
const SHOWN_FOR := 8.0             # seconds new lines show while it is closed
const FADES_FOR := 1.5
const SHOWN_CLOSED := 5            # lines
const BURST := 5                   # messages one player may send ...
const BURST_SECONDS := 5.0         # ... in this many seconds
const TAB_NAMES: Array[String] = ["Local", "Global", "System"]

var player: Player
var shared: SharedWorld
## Called with (member, text) when someone nearby says something in Local (NameTags).
var said_nearby := Callable()

var _lines: Array[Array] = [[], [], []]   # per channel: [time, bbcode]
var _unread := [0, 0, 0]
var _tab := Channel.LOCAL
var _typing := false
var _box := VBoxContainer.new()    # in the corner, growing up
var _panel := PanelContainer.new()
var _tabs := HBoxContainer.new()
var _tab_buttons: Array[Button] = []
var _history := RichTextLabel.new()
var _input := LineEdit.new()
var _recent := RichTextLabel.new()  # the last lines while closed
var _heard := {}                    # [member, number] -> true: a message that came twice (a new host sends again)
var _sent_at: Array[float] = []     # own messages, for BURST
var _bursts := {}                   # host: member -> [times]


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box.custom_minimum_size = Vector2(480, 0)
	_box.offset_left = 20
	add_child(_box)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.05, 0.62)
	style.set_corner_radius_all(9)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override(&"panel", style)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.visible = false
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 6)
	_panel.add_child(column)
	_tabs.add_theme_constant_override(&"separation", 4)
	column.add_child(_tabs)
	for i in 3:
		var button := Button.new()
		button.theme_type_variation = &"SmallButton"
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_choose.bind(i))
		_tabs.add_child(button)
		_tab_buttons.append(button)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.add_child(gap)
	var hint := Label.new()
	hint.text = "Tab: next   Esc: close"
	hint.add_theme_font_size_override(&"font_size", 12)
	hint.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.5))
	_tabs.add_child(hint)
	for text: RichTextLabel in [_history, _recent]:
		text.bbcode_enabled = true
		text.scroll_following = true
		text.fit_content = text == _recent
		text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.add_theme_font_size_override(&"normal_font_size", 16)
		text.add_theme_color_override(&"default_color", Color(1, 1, 1, 0.95))
		text.add_theme_constant_override(&"shadow_offset_y", 1)
		text.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_history.custom_minimum_size = Vector2(460, 200)
	column.add_child(_history)
	_input.max_length = MOST_LENGTH
	_input.context_menu_enabled = false
	_input.text_submitted.connect(_send)
	_input.gui_input.connect(_on_input_key)
	_input.focus_exited.connect(func() -> void:
		if _typing:
			close.call_deferred())
	column.add_child(_input)
	_recent.custom_minimum_size.x = 460
	_box.add_child(_recent)
	_box.add_child(_panel)
	_show_tabs()


## Pixels between its bottom and the bottom of the screen.
func set_bottom(pixels: float) -> void:
	_box.offset_bottom = -pixels
	_box.offset_top = -pixels


func is_typing() -> bool:
	return _typing


## Typing in Local, which others see over the character's head.
func is_typing_nearby() -> bool:
	return _typing and _tab == Channel.LOCAL and not _input.text.is_empty()


# ------------------------------------------------------------------ opening and closing

func _unhandled_input(event: InputEvent) -> void:
	if _typing or player == null or not player.active or Game.state != Game.State.IN_GAME or Game.is_transitioning() \
			or not is_visible_in_tree():
		return
	if InputActions.triggered(event, &"chat_open"):
		get_viewport().set_input_as_handled()
		open()


func open() -> void:
	if _typing:
		return
	_typing = true
	player.active = false
	_panel.visible = true
	_recent.visible = false
	_unread[_tab] = 0
	_show_tabs()
	_show_history()
	_input.grab_focus()
	typing_changed.emit()


func close() -> void:
	if not _typing:
		return
	_typing = false
	_input.text = ""
	_panel.visible = false
	_recent.visible = true
	if _input.has_focus():
		_input.release_focus()
	if is_instance_valid(player) and Game.state == Game.State.IN_GAME:
		player.active = true
		player.update_mouse_mode()
	_show_recent()
	typing_changed.emit()


func _on_input_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	if key.keycode == KEY_ESCAPE:
		close()
		_input.accept_event()
	elif key.keycode == KEY_TAB:
		_choose((_tab + (2 if key.shift_pressed else 1)) % 3)
		_input.accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		close()


func _choose(tab: int) -> void:
	_tab = tab as Channel
	_unread[_tab] = 0
	_show_tabs()
	_show_history()


# ------------------------------------------------------------------ what it shows

func _show_tabs() -> void:
	for i in 3:
		_tab_buttons[i].text = TAB_NAMES[i] + (" (%d)" % _unread[i] if _unread[i] > 0 else "")
		_tab_buttons[i].set_pressed_no_signal(i == _tab)
	var global_off := _tab == Channel.GLOBAL and not global_allowed()
	_input.editable = _tab != Channel.SYSTEM and not global_off
	_input.placeholder_text = "Only the game writes here" if _tab == Channel.SYSTEM else "Global chat is off in this world" if global_off \
		else "Say something to everyone in this world" if _tab == Channel.GLOBAL else "Say something to players within %d m" % roundi(LOCAL_RADIUS)


func _show_history() -> void:
	_history.clear()
	var lines: Array = _lines[_tab]
	if lines.is_empty():
		_history.append_text("[color=#ffffff80]%s[/color]" % ["No one nearby has said anything yet.", "No one has said anything yet.", "Nothing yet."][_tab])
	for i in lines.size():
		_history.append_text(("\n" if i > 0 else "") + str(lines[i][1]))


## The last lines of every tab, for a few seconds.
func _show_recent() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var all: Array = []
	for channel in 3:
		for line: Array in _lines[channel]:
			if now - float(line[0]) < SHOWN_FOR + FADES_FOR:
				all.append([line[0], line[1], channel])
	all.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	all = all.slice(maxi(0, all.size() - SHOWN_CLOSED))
	_recent.clear()
	for i in all.size():
		var tag: String = ["", "[color=#9fd0ff][G][/color] ", "[color=#ffd27f][S][/color] "][all[i][2]]
		_recent.append_text(("\n" if i > 0 else "") + tag + str(all[i][1]))
	var newest := float(all[-1][0]) if not all.is_empty() else -INF
	_recent.modulate.a = clampf((SHOWN_FOR + FADES_FOR - (now - newest)) / FADES_FOR, 0.0, 1.0)
	_recent.visible = not _typing and not all.is_empty()


func _process(_delta: float) -> void:
	if not _typing and _recent.visible:
		_show_recent()
	if _typing and Game.state != Game.State.IN_GAME:
		close()


func _add(channel: int, bbcode: String) -> void:
	var lines: Array = _lines[channel]
	lines.append([Time.get_ticks_msec() / 1000.0, bbcode])
	if lines.size() > KEPT:
		lines.pop_front()
	if _typing and channel == _tab:
		_history.append_text("\n" + bbcode if lines.size() > 1 else bbcode)
		if lines.size() == 1:
			_show_history()
	else:
		_unread[channel] += 1
	_show_tabs()
	if not _typing:
		_show_recent()


## Something the game says (System tab).
func system(text: String) -> void:
	_add(Channel.SYSTEM, "[color=#ffd27f]%s[/color]" % escape(text))


static func escape(text: String) -> String:
	return text.replace("[", "[lb]")


static func clean(text: String) -> String:
	var out := ""
	for c in text.strip_edges().left(MOST_LENGTH):
		var code := c.unicode_at(0)
		if code >= 32 and code != 127 and not (code >= 0x202A and code <= 0x202E) and not (code >= 0x2066 and code <= 0x2069):
			out += c
	return out.strip_edges()


func _line_of(who: int, text: String) -> String:
	var name := Net.own_name() if who == Net.member else Net.member_name(who)
	return "[color=#%s]%s[/color]: %s" % [Net.color_of(who).to_html(false), escape(name), escape(text)]


# ------------------------------------------------------------------ sending and taking in

static func global_allowed() -> bool:
	var world: Variant = Net.world
	return world == null or bool((world.share as Dictionary).get("global_chat", true))


func _send(typed: String) -> void:
	var text := clean(typed)
	_input.text = ""
	if text.is_empty() or _tab == Channel.SYSTEM or (_tab == Channel.GLOBAL and not global_allowed()):
		close()
		return
	var now := Time.get_ticks_msec() / 1000.0
	_sent_at = _sent_at.filter(func(at: float) -> bool: return now - at < BURST_SECONDS)
	if _sent_at.size() >= BURST:
		system("Wait a moment before sending more.")
		return
	_sent_at.append(now)
	var number := randi()
	_add(_tab, _line_of(Net.member, text))
	if _tab == Channel.LOCAL and said_nearby.is_valid():
		said_nearby.call(Net.member, text)
	Net.send(SharedWorld.Kind.CHAT, write(number, _tab, text))
	close()


static func write(number: int, channel: int, text: String) -> PackedByteArray:
	var buffer := StreamPeerBuffer.new()
	buffer.put_u32(number)
	buffer.put_u8(channel)
	buffer.put_data(text.to_utf8_buffer())
	return buffer.data_array


## A message from `from`. On the host, true if the others should have it.
func take(from: int, data: PackedByteArray) -> bool:
	if data.size() < 6 or data.size() > 5 + MOST_LENGTH * 4:
		return false
	var number := data.decode_u32(0)
	var channel := data[4]
	var text := clean(data.slice(5).get_string_from_utf8())
	if text.is_empty() or channel > Channel.GLOBAL or _heard.has([from, number]):
		return false
	if channel == Channel.GLOBAL and not global_allowed():
		return false
	if Net.role == Net.Role.HOST and not _may_send(from):
		return false
	_heard[[from, number]] = true
	if _heard.size() > 2000:
		_heard.clear()
	var other: OtherPlayer = shared.get_other(from) if shared else null
	var near := other != null and other.is_known() and player != null and other.feet.distance_to(player.feet_position()) <= LOCAL_RADIUS
	if channel == Channel.GLOBAL or near:
		_add(channel, _line_of(from, text))
		if channel == Channel.LOCAL and said_nearby.is_valid():
			said_nearby.call(from, text)
	return true


## Host: no more than BURST messages from one player in BURST_SECONDS.
func _may_send(who: int) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	var times: Array = (_bursts.get_or_add(who, []) as Array).filter(func(at: float) -> bool: return now - at < BURST_SECONDS)
	if times.size() >= BURST:
		_bursts[who] = times
		return false
	times.append(now)
	_bursts[who] = times
	return true


func player_left(who: int) -> void:
	_bursts.erase(who)
