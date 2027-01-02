class_name Chat
extends Control
## Chat, in the bottom-left corner above the keys: three tabs, Local (players within LOCAL_RADIUS,
## also shown over their heads: NameTags), Global (everyone in the world; the world can switch it
## off: WorldShare "global_chat") and System (what the game tells you, and commands).
##
## Closed, it shows the newest lines for a few seconds after they come, each marked with where it came
## from ("(local) Ada: Hello"); those count as read. Open, a line that comes to another tab shows as a
## red number on that tab. "chat_open" (Enter) opens it for typing: Enter sends, Esc closes, Tab goes
## to the next tab. While typing the character stands still. The HUD it is on is hidden in the
## vehicle editor, photo mode and menus, and so is the chat.
##
## A line beginning with "/" is a command (ChatCommands), in any tab, never a message: the list over
## the line suggests them (/help first), Up and Down choose, Tab or Enter takes one. Up and Down
## otherwise bring back what was typed before.
##
## System lines are of three kinds: notices everyone in the world gets alike (someone joined, a
## welcome), lines for this player alone (what a command says) and announcements by an admin
## (/announce). Settings "chat" (the /settings window): always_show, hide_system, timestamps, text_size.
##
## On the way: SharedWorld Kind.CHAT, [u32 number, u8 channel, text]; the host checks and passes it on.
## Channel ANNOUNCE is an admin's announcement: taken only from an admin.

signal typing_changed

enum Channel { LOCAL, GLOBAL, SYSTEM }

const ANNOUNCE := 3                # channel on the way of an admin's announcement (shown in System)
const LOCAL_RADIUS := 50.0         # metres
const MOST_LENGTH := 200           # characters in one message
const KEPT := 100                  # lines kept in each tab
const SHOWN_FOR := 8.0             # seconds new lines show while it is closed
const FADES_FOR := 1.5
const SHOWN_CLOSED := 5            # lines
const REMEMBERED := 20             # lines typed, brought back with Up
const BURST := 5                   # messages one player may send ...
const BURST_SECONDS := 5.0         # ... in this many seconds
const TAB_NAMES: Array[String] = ["Local", "Global", "System"]
const TEXT_SIZES: Array[int] = [14, 16, 19]
const TEXT_SIZE_NAMES: PackedStringArray = ["Small", "Normal", "Large"]
## Where a line came from: its mark while the chat is closed, and its colour.
const KINDS := {
	&"local": ["(local)", "ffffff"], &"global": ["(global)", "9fd0ff"], &"own": ["(system)", "ffd27f"],
	&"notice": ["(system)", "a8e6a1"], &"admin": ["(admin)", "ff9e80"]}

var player: Player
var shared: SharedWorld
## Called with (member, text) when someone nearby says something in Local (NameTags).
var said_nearby := Callable()
## New lines show in the corner while it is closed (Settings "interface", "hud_chat").
var shows_new := true:
	set(on):
		shows_new = on
		if is_node_ready():
			_show_recent()
var commands := ChatCommands.new()

var _lines: Array[Array] = [[], [], []]   # per channel: [time, bbcode, kind, clock "hh:mm"]
var _unread := [0, 0, 0]
var _tab := Channel.LOCAL
var _typing := false
var _welcomed := false
var _box := VBoxContainer.new()    # in the corner, growing up
var _panel := PanelContainer.new()
var _tabs := HBoxContainer.new()
var _tab_buttons: Array[Button] = []
var _badges: Array[Label] = []      # the red numbers on the tabs
var _history := RichTextLabel.new()
var _suggested := VBoxContainer.new()   # commands that fit what is typed
var _suggestions: Array[Array] = []     # [text, shown] (ChatCommands.suggestions())
var _chosen := 0                        # of _suggestions
var _input := LineEdit.new()
var _recent := RichTextLabel.new()  # the last lines while closed
var _typed: Array[String] = []      # what was typed, newest last
var _typed_back := -1               # how far back Up went; -1: not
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
	_tabs.add_theme_constant_override(&"separation", 10)
	column.add_child(_tabs)
	for i in 3:
		var button := Button.new()
		button.theme_type_variation = &"SmallButton"
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.text = TAB_NAMES[i]
		button.pressed.connect(_choose.bind(i))
		_tabs.add_child(button)
		_tab_buttons.append(button)
		_badges.append(_make_badge(button))
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.add_child(gap)
	var hint := Label.new()
	hint.text = "/: commands   Tab: next   Esc: close"
	hint.add_theme_font_size_override(&"font_size", 12)
	hint.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.5))
	_tabs.add_child(hint)
	for text: RichTextLabel in [_history, _recent]:
		text.bbcode_enabled = true
		text.scroll_following = true
		text.fit_content = text == _recent
		text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.add_theme_color_override(&"default_color", Color(1, 1, 1, 0.95))
		text.add_theme_constant_override(&"shadow_offset_y", 1)
		text.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.7))
	_history.custom_minimum_size = Vector2(460, 200)
	column.add_child(_history)
	_suggested.add_theme_constant_override(&"separation", 0)
	_suggested.visible = false
	column.add_child(_suggested)
	_input.max_length = MOST_LENGTH
	_input.context_menu_enabled = false
	_input.keep_editing_on_text_submit = true   # commands keep it open: the next Enter sends again
	_input.text_submitted.connect(_send)
	_input.text_changed.connect(func(_text: String) -> void:
		_typed_back = -1
		_suggest())
	_input.gui_input.connect(_on_input_key)
	_input.focus_exited.connect(func() -> void:
		if _typing:
			close.call_deferred())
	column.add_child(_input)
	_recent.custom_minimum_size.x = 460
	_box.add_child(_recent)
	_box.add_child(_panel)
	_add_commands()
	_apply_settings()
	Settings.changed.connect(func(section: String, _key: String, _value: Variant) -> void:
		if section == "chat":
			_apply_settings())
	_show_tabs()


static func _make_badge(button: Button) -> Label:
	var badge := Label.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.86, 0.16, 0.16)
	style.set_corner_radius_all(8)
	style.content_margin_left = 5
	style.content_margin_right = 5
	badge.add_theme_stylebox_override(&"normal", style)
	badge.add_theme_font_size_override(&"font_size", 11)
	badge.add_theme_color_override(&"font_color", Color.WHITE)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge.position = Vector2(-10, -7)
	badge.grow_horizontal = Control.GROW_DIRECTION_END
	badge.visible = false
	button.add_child(badge)
	return badge


## Pixels between its bottom and the bottom of the screen.
func set_bottom(pixels: float) -> void:
	_box.offset_bottom = -pixels
	_box.offset_top = -pixels


func is_typing() -> bool:
	return _typing


## Typing in Local, which others see over the character's head.
func is_typing_nearby() -> bool:
	return _typing and _tab == Channel.LOCAL and not _input.text.is_empty() and not ChatCommands.is_command(_input.text)


func _apply_settings() -> void:
	var font_size := int(Settings.get_value("chat", "text_size"))
	for text: RichTextLabel in [_history, _recent]:
		for kind: StringName in [&"normal_font_size", &"bold_font_size"]:
			text.add_theme_font_size_override(kind, font_size)
	if _typing:
		_show_history()
	_show_recent()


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
	_suggest()
	typing_changed.emit()


func close() -> void:
	if not _typing:
		return
	_typing = false
	_input.text = ""
	_typed_back = -1
	_panel.visible = false
	_suggest()
	if _input.has_focus():
		_input.release_focus()
	_give_back_player()
	_show_recent()
	typing_changed.emit()


## The character moves again, unless a window (/settings) still wants the mouse.
func _give_back_player() -> void:
	if UiWindow.any_open() or _typing:
		return
	if is_instance_valid(player) and Game.state == Game.State.IN_GAME:
		player.active = true
		player.update_mouse_mode()


func _on_input_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	var choosing := not _suggestions.is_empty()
	match key.keycode:
		KEY_ESCAPE:
			close()
		KEY_TAB:
			if choosing:
				_take_suggestion()
			else:
				_choose((_tab + (2 if key.shift_pressed else 1)) % 3)
		KEY_UP, KEY_DOWN:
			var way := -1 if key.keycode == KEY_UP else 1
			if choosing:
				_chosen = posmod(_chosen + way, _suggestions.size())
				_show_suggestions()
			else:
				_bring_back(way)
		KEY_ENTER, KEY_KP_ENTER:
			# Enter on part of a command's name takes the suggestion; on a whole one it runs.
			if not choosing or _input.text.contains(" ") or commands.find(ChatCommands.split(_input.text)[0]) != null:
				return
			_take_suggestion()
		_:
			return
	_input.accept_event()


## Up (-1) and Down (1): what was typed before.
func _bring_back(way: int) -> void:
	if _typed.is_empty():
		return
	if _typed_back < 0:
		if way > 0:
			return
		_typed_back = _typed.size()
	_typed_back = clampi(_typed_back + way, 0, _typed.size())
	var back := _typed_back
	_input.text = _typed[back] if back < _typed.size() else ""
	_input.caret_column = _input.text.length()
	_typed_back = back if back < _typed.size() else -1
	_suggestions.clear()
	_show_suggestions()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		close()


func _choose(tab: int) -> void:
	_tab = tab as Channel
	_unread[_tab] = 0
	_show_tabs()
	_show_history()


# ------------------------------------------------------------------ suggesting commands

func _suggest() -> void:
	_suggestions = commands.suggestions(_input.text) if _typing else ([] as Array[Array])
	_chosen = 0
	_show_suggestions()


func _show_suggestions() -> void:
	for child in _suggested.get_children():
		child.queue_free()
	_suggested.visible = not _suggestions.is_empty()
	for i in _suggestions.size():
		var row := Button.new()
		row.flat = true
		row.focus_mode = Control.FOCUS_NONE
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.text = str(_suggestions[i][1])
		row.clip_text = true
		row.add_theme_font_size_override(&"font_size", 14)
		row.add_theme_color_override(&"font_color", Color(1, 1, 1, 1.0 if i == _chosen else 0.65))
		if i == _chosen:
			var lit := StyleBoxFlat.new()
			lit.bg_color = Color(1, 1, 1, 0.12)
			lit.set_corner_radius_all(5)
			lit.content_margin_left = 6
			row.add_theme_stylebox_override(&"normal", lit)
		row.pressed.connect(func() -> void:
			_chosen = i
			_take_suggestion())
		_suggested.add_child(row)


func _take_suggestion() -> void:
	if _suggestions.is_empty():
		return
	_input.text = str(_suggestions[_chosen][0])
	_input.caret_column = _input.text.length()
	_input.grab_focus()
	_suggest()


# ------------------------------------------------------------------ the commands

func _add_commands() -> void:
	var help := commands.add("help", ["h", "?"], "[command]", "Lists the commands, or tells more about one.",
		"Type a command after it (/help clear) for what it does and its short forms.",
		func(args: PackedStringArray) -> void:
			if args.is_empty():
				own("Commands (also by their short forms):")
				for line in commands.help_lines():
					own(line)
			else:
				own(commands.help_about(args[0])))
	help.completes = commands.names_beginning
	commands.add("clear", ["cl"], "", "Clears the messages of the tab you are in.", "Only here: others still see what they saw.",
		func(_args: PackedStringArray) -> void:
			_lines[_tab].clear()
			_unread[_tab] = 0
			_show_tabs()
			_show_history()
			_show_recent())
	commands.add("settings", ["s", "set"], "", "Opens the chat settings.", "Whether the chat always shows, system messages, times and the size of the text.",
		func(_args: PackedStringArray) -> void: open_settings())
	commands.add("players", ["p", "who"], "", "Lists the players in this world.", "",
		func(_args: PackedStringArray) -> void:
			var names := PackedStringArray()
			for who: int in [Net.member] + Net.others():
				var marks := PackedStringArray()
				if who == Net.member:
					marks.append("you")
				if Net.is_online() and Net.is_server(who):
					marks.append("host")
				if Net.is_admin(who):
					marks.append("admin")
				var name := Net.own_name() if who == Net.member else Net.member_name(who)
				names.append(name + ("" if marks.is_empty() else " (%s)" % ", ".join(marks)))
			own("%d in this world: %s" % [names.size(), ", ".join(names)]))
	var announce := commands.add("announce", ["a"], "<message>", "Tells everyone in this world, as an admin.",
		"It shows in everyone's System tab, marked as from an admin.",
		func(args: PackedStringArray) -> void:
			var text := clean(" ".join(args))
			if text.is_empty():
				own("Type the message after it: /announce Back in five minutes.")
			elif _may_send_now():
				var number := randi()
				_add(Channel.SYSTEM, _line_of(Net.member, text, true), &"admin")
				if Net.is_online():
					Net.send(SharedWorld.Kind.CHAT, write(number, ANNOUNCE, text)))
	for how: Array in [["demolish", "de", "Makes a building fall: the one you look at.", "fall"], ["construct", "co", "Puts a building up, or up again: the one you look at.", "raise"]]:
		var order := commands.add(how[0], [how[1]], "[meters]", how[2], "With a number: everything that far around you, 100 meters at most.",
			func(args: PackedStringArray) -> void: _order_structures(Callable(shared.structures, how[3]), how[3] == "fall", args))
		order.allowed = Net.is_authority
	announce.allowed = func() -> bool: return Net.role == Net.Role.ALONE or Net.is_admin(Net.member)


func _order_structures(order: Callable, falls: bool, args: PackedStringArray) -> void:
	var ids := PackedInt64Array()
	if args.is_empty():
		var camera := get_viewport().get_camera_3d()
		var id := shared.structures.look_at_one(camera.global_position, -camera.global_basis.z, 300.0)
		if id >= 0:
			ids.append(id)
	elif args[0].is_valid_float() and args[0].to_float() > 0.0:
		ids = shared.structures.find_around(player.feet_position(), minf(args[0].to_float(), 100.0), falls)
	else:
		own("Type a number of meters after it, or nothing for the building you look at.")
		return
	var done: PackedInt64Array = order.call(ids)
	if done.is_empty():
		own("There is nothing to %s there." % ("demolish" if falls else "construct"))


## The chat settings, a small window (UiWindow); the mouse is free while it is open.
func open_settings() -> void:
	if not is_inside_tree():
		return
	var window := UiWindow.open(self, "Chat Settings")
	if window.get_meta(&"filled", false):
		return
	window.set_meta(&"filled", true)
	var showing := window.add_section("Showing")
	window.add_toggle(showing, "Always Show Chat", bool(Settings.get_value("chat", "always_show")),
		func(on: bool) -> void: Settings.set_value("chat", "always_show", on),
		"The newest lines stay in the corner instead of fading away.")
	window.add_toggle(showing, "Hide System Messages", bool(Settings.get_value("chat", "hide_system")),
		func(on: bool) -> void: Settings.set_value("chat", "hide_system", on),
		"They show only in the System tab, not in the corner.")
	window.add_toggle(showing, "Show Times", bool(Settings.get_value("chat", "timestamps")),
		func(on: bool) -> void: Settings.set_value("chat", "timestamps", on),
		"The time each line came, before it.")
	var text := window.add_section("Text")
	window.add_choice(text, "Text Size", TEXT_SIZE_NAMES, maxi(0, TEXT_SIZES.find(int(Settings.get_value("chat", "text_size")))),
		func(index: int) -> void: Settings.set_value("chat", "text_size", TEXT_SIZES[index]))
	window.closed.connect(_give_back_player)
	if is_instance_valid(player):
		player.active = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ------------------------------------------------------------------ what it shows

func _show_tabs() -> void:
	if _tab_buttons.is_empty():   # a line came before the chat was built: shown once it is
		return
	for i in 3:
		_tab_buttons[i].set_pressed_no_signal(i == _tab)
		_badges[i].text = str(_unread[i]) if _unread[i] < 100 else "99+"
		_badges[i].visible = _unread[i] > 0
	var global_off := _tab == Channel.GLOBAL and not global_allowed()
	_input.placeholder_text = "Type / for a command" if _tab == Channel.SYSTEM else "Global chat is off in this world (/ for a command)" if global_off \
		else "Say something to everyone in this world" if _tab == Channel.GLOBAL else "Say something to players within %d m" % roundi(LOCAL_RADIUS)


func _text_of(line: Array) -> String:
	if not bool(Settings.get_value("chat", "timestamps")):
		return str(line[1])
	return "[color=#ffffff70]%s[/color] %s" % [line[3], line[1]]


func _show_history() -> void:
	_history.clear()
	var lines: Array = _lines[_tab]
	if lines.is_empty():
		_history.append_text("[color=#ffffff80]%s[/color]" % ["No one nearby has said anything yet.", "No one has said anything yet.", "Nothing yet. Type /help for the commands."][_tab])
	for i in lines.size():
		_history.append_text(("\n" if i > 0 else "") + _text_of(lines[i]))


## The newest lines of every tab, for a few seconds (always, with "always_show"), each marked with
## where it came from.
func _show_recent() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var always := bool(Settings.get_value("chat", "always_show"))
	var no_system := bool(Settings.get_value("chat", "hide_system"))
	var all: Array = []
	for channel in 3:
		if channel == Channel.SYSTEM and no_system:
			continue
		for line: Array in _lines[channel]:
			if always or now - float(line[0]) < SHOWN_FOR + FADES_FOR:
				all.append(line)
	all.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	all = all.slice(maxi(0, all.size() - SHOWN_CLOSED))
	_recent.clear()
	for i in all.size():
		var kind: Array = KINDS[all[i][2]]
		_recent.append_text(("\n" if i > 0 else "") + "[color=#%s99]%s[/color] " % [kind[1], kind[0]] + _text_of(all[i]))
	var newest := float(all[-1][0]) if not all.is_empty() else -INF
	_recent.modulate.a = 1.0 if always else clampf((SHOWN_FOR + FADES_FOR - (now - newest)) / FADES_FOR, 0.0, 1.0)
	_recent.visible = not _typing and not all.is_empty() and shows_new


func _process(_delta: float) -> void:
	if not _typing and _recent.visible:
		_show_recent()
	if _typing and Game.state != Game.State.IN_GAME:
		close()
	if not _welcomed and player != null and is_visible_in_tree() and Game.state == Game.State.IN_GAME and not Game.is_transitioning():
		_welcomed = true
		welcome(Net.own_name())


## A line to a tab. While the chat is closed it is read at once; open, another tab gets a red number.
func _add(channel: int, bbcode: String, kind: StringName) -> void:
	var lines: Array = _lines[channel]
	var line := [Time.get_ticks_msec() / 1000.0, bbcode, kind, Time.get_time_string_from_system().left(5)]
	lines.append(line)
	if lines.size() > KEPT:
		lines.pop_front()
	if _typing and channel == _tab:
		_history.append_text("\n" + _text_of(line) if lines.size() > 1 else _text_of(line))
		if lines.size() == 1:
			_show_history()
	elif _typing:
		_unread[channel] += 1
	_show_tabs()
	if not _typing:
		_show_recent()


## Something that happened in the world, which everyone in it is told alike (System tab).
func system(text: String) -> void:
	_add(Channel.SYSTEM, "[color=#%s]%s[/color]" % [KINDS[&"notice"][1], escape(text)], &"notice")


## Something for this player alone, such as what a command says (System tab).
func own(text: String) -> void:
	_add(Channel.SYSTEM, "[color=#%s]%s[/color]" % [KINDS[&"own"][1], escape(text)], &"own")


## Welcomes a player who has come into the world (this one when it has loaded).
func welcome(name: String) -> void:
	system("Welcome %s, use /help for assistance." % name)


static func escape(text: String) -> String:
	return text.replace("[", "[lb]")


static func clean(text: String) -> String:
	var out := ""
	for c in text.strip_edges().left(MOST_LENGTH):
		var code := c.unicode_at(0)
		if code >= 32 and code != 127 and not (code >= 0x202A and code <= 0x202E) and not (code >= 0x2066 and code <= 0x2069):
			out += c
	return out.strip_edges()


func _line_of(who: int, text: String, announced := false) -> String:
	var name := Net.own_name() if who == Net.member else Net.member_name(who)
	if announced:
		return "[color=#%s][Admin] %s: %s[/color]" % [KINDS[&"admin"][1], escape(name), escape(text)]
	return "[color=#%s]%s[/color]: %s" % [Net.color_of(who).to_html(false), escape(name), escape(text)]


# ------------------------------------------------------------------ sending and taking in

static func global_allowed() -> bool:
	var world: Variant = Net.world
	return world == null or bool((world.share as Dictionary).get("global_chat", true))


func _send(typed: String) -> void:
	var text := clean(typed)
	_input.text = ""
	if text.is_empty():
		close()
		return
	_typed.append(text)
	if _typed.size() > REMEMBERED:
		_typed.pop_front()
	_typed_back = -1
	if ChatCommands.is_command(text):   # what it says goes to System, which is shown
		var settings: bool = commands.find(ChatCommands.split(text)[0]) == commands.find("settings")
		if _tab != Channel.SYSTEM:
			_choose(Channel.SYSTEM)
		var problem := commands.run(text)
		if not problem.is_empty():
			own(problem)
		_suggest()
		if settings:
			close()
		return
	if _tab == Channel.SYSTEM:
		own("Only commands go here; messages go in Local or Global. Type /help for the commands.")
		return
	if _tab == Channel.GLOBAL and not global_allowed():
		close()
		return
	if not _may_send_now():
		return
	var number := randi()
	_add(_tab, _line_of(Net.member, text), &"local" if _tab == Channel.LOCAL else &"global")
	if _tab == Channel.LOCAL and said_nearby.is_valid():
		said_nearby.call(Net.member, text)
	Net.send(SharedWorld.Kind.CHAT, write(number, _tab, text))
	close()


## No more than BURST of this player's messages in BURST_SECONDS; false (and says so) if too many.
func _may_send_now() -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	_sent_at = _sent_at.filter(func(at: float) -> bool: return now - at < BURST_SECONDS)
	if _sent_at.size() >= BURST:
		own("Wait a moment before sending more.")
		return false
	_sent_at.append(now)
	return true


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
	if text.is_empty() or (channel > Channel.GLOBAL and channel != ANNOUNCE) or _heard.has([from, number]):
		return false
	if (channel == Channel.GLOBAL and not global_allowed()) or (channel == ANNOUNCE and not Net.is_admin(from)):
		return false
	if Net.role == Net.Role.HOST and not _may_send(from):
		return false
	_heard[[from, number]] = true
	if _heard.size() > 2000:
		_heard.clear()
	if channel == ANNOUNCE:
		Sounds.interface("ui_chat")
		_add(Channel.SYSTEM, _line_of(from, text, true), &"admin")
		return true
	var other: OtherPlayer = shared.get_other(from) if shared else null
	var near := other != null and other.is_known() and player != null and other.feet.distance_to(player.feet_position()) <= LOCAL_RADIUS
	if channel == Channel.GLOBAL or near:
		Sounds.interface("ui_chat")
		_add(channel, _line_of(from, text), &"local" if channel == Channel.LOCAL else &"global")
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
