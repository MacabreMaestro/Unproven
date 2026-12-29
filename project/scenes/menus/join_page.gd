class_name JoinPage
extends UiPage
## Join: every world one could join, in one list, with a panel about the one selected.
##   Friends          servers that Steam friends are in
##   On this computer the dedicated server running here (DedicatedServer)
##   Public servers   servers anyone can join, nearest first
## A search box and a filter narrow the list; servers that can't be joined (full, another version)
## are hidden unless asked for. With Game.next = {"lobby": id} (an invitation, Continue, or
## leaving a world to join another) it joins that one at once.

enum Show { ALL, FRIENDS, PUBLIC, LOCAL }

const LOOK_EVERY := 2.0          # seconds between looks at what friends do
const SEARCH_EVERY := 30.0       # seconds between automatic looks for public servers
const SHOW_LABELS := ["All Servers", "Friends", "Public Servers", "On This Computer"]

var _status: Label
var _retry: UiButton
var _progress: ProgressBar
var _cancel: UiButton
var _search: LineEdit
var _show: OptionButton
var _unjoinable: CheckBox
var _refresh_button: UiButton
var _list: VBoxContainer
var _empty: Label
var _detail_title: Label
var _detail_facts: GridContainer
var _detail_note: Label
var _join_button: UiButton
var _body: Control

var _servers: Array[Dictionary] = []   # {key, source, title, lobby, details, ping, friend, joinable, why}
var _shown_hash := 0
var _selected := ""                    # key of the selected server
var _rows := {}                        # key -> row button
var _problem := ""
var _busy := false
var _looking := false
var _beside := false
var _look_in := 0.0
var _search_in := SEARCH_EVERY


func _ready() -> void:
	super()
	_build()
	SteamService.start()
	SteamService.changed.connect(_refresh)
	Net.join_progress.connect(_on_join_progress)
	Net.join_ended.connect(_on_join_ended)
	_refresh()
	look_for_servers()
	if int(Game.next.get("lobby", 0)) != 0:
		var next := Game.next
		Game.next = {}
		if next.get("beside", false):
			join_beside.call_deferred()
		else:
			join.call_deferred(int(next.lobby))


func go_back() -> void:
	if Net.is_joining():
		Net.cancel_join()
	elif not _busy:
		Game.open_play()


func _process(delta: float) -> void:
	_look_in -= delta
	_search_in -= delta
	if _look_in <= 0.0:
		_refresh()
	if _search_in <= 0.0 and not _busy:
		look_for_servers()


# ------------------------------------------------------------------ public (also used by tests)

## The servers in the list as it is shown, after search and filter.
func shown_servers() -> Array[Dictionary]:
	return _servers.filter(_passes)


func select(key: String) -> void:
	_selected = key
	_show_details()
	for k: String in _rows:
		(_rows[k] as Button).set_pressed_no_signal(k == key)


func set_search(text: String) -> void:
	_search.text = text
	_rebuild_list(true)


func set_show(which: Show) -> void:
	_show.select(which)
	_rebuild_list(true)


func look_for_servers() -> void:
	_search_in = SEARCH_EVERY
	if _looking or not SteamService.is_on():
		return
	_looking = true
	_refresh()
	await SteamService.look_for_servers()
	_looking = false
	if is_inside_tree():
		_refresh()


## Joins the session of a lobby, asking for its password if it has one.
func join(lobby: int, password := "", beside := false) -> void:
	if _busy:
		return
	if password.is_empty() and not beside and str(SteamService.lobby_details(lobby).get("locked", "0")) == "1":
		_ask_password(func(text: String) -> void: join(lobby, text))
		return
	_problem = ""
	_set_busy(true, "Joining…")
	_cancel.visible = true
	_beside = beside
	Net.join(lobby, password, beside)


## Joins the server that runs on this computer. Whoever sits here may know its password or not.
func join_beside(password := "") -> void:
	SteamService.local_port = DedicatedServer.LOCAL_PORT
	join(1, password, true)


func join_selected() -> void:
	for server in _servers:
		if server.key == _selected and server.joinable:
			if server.source == "local":
				join_beside()
			else:
				join(int(server.lobby))
			return


# ------------------------------------------------------------------ joining

func _ask_password(then: Callable) -> void:
	var dialog := UiDialog.ask_text(self, "Password", "This server has a password.", "", "Join", func(text: String) -> String:
		if text.is_empty():
			return "Enter the password."
		then.call_deferred(text)
		return "")
	dialog.field.secret = true


func _on_join_progress(text: String, part: float) -> void:
	_status.text = text
	_progress.visible = part > 0.0
	_progress.value = part


func _on_join_ended(problem: String) -> void:
	_cancel.visible = false
	_progress.visible = false
	_problem = problem
	_set_busy(false)
	if problem.is_empty():
		Game.play_shared()
	elif problem == Net.WRONG_PASSWORD and _beside:
		_ask_password(join_beside)


func _set_busy(on: bool, text := "") -> void:
	_busy = on
	_body.modulate.a = 0.4 if on else 1.0
	_body.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if on else Control.MOUSE_BEHAVIOR_INHERITED
	_body.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if on else Control.FOCUS_BEHAVIOR_INHERITED
	if on:
		_status.text = text
	else:
		_show_status()


func _show_status() -> void:
	if _busy:
		return
	_retry.visible = not SteamService.is_on()
	if not _problem.is_empty():
		_status.text = _problem
	elif not SteamService.is_on():
		_status.text = SteamService.problem
	elif Net.is_online():
		_status.text = "You are already in a server. Leave it to join another."
	elif _looking:
		_status.text = "Looking for servers…"
	else:
		_status.text = "Signed in to Steam as %s." % SteamService.own_name()


# ------------------------------------------------------------------ the list

func _refresh() -> void:
	_look_in = LOOK_EVERY
	_show_status()
	_servers = _gather()
	_rebuild_list(false)


## Everything one could join, as list entries.
func _gather() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not SteamService.is_on():
		return out
	var beside := DedicatedServer.status()
	if not beside.is_empty():
		var ready: bool = beside.state == "running"
		var players: int = beside.get("players", []).size()
		var most := int(beside.get("most", 0))
		out.append({"key": "local", "source": "local", "title": str(beside.name), "lobby": 1, "ping": 0, "friend": "",
			"details": {"name": str(beside.name), "world": str(beside.get("world", "")), "players": str(players), "most": str(most),
				"version": Net.version(), "locked": "0"},
			"joinable": ready and not Net.is_online(), "why": "" if ready else "The server is starting or closing."})
	var seen := {}
	for friend: Dictionary in SteamService.friends_playing():
		seen[int(friend.lobby)] = true
		out.append(_entry("friend", int(friend.lobby), friend.details, -1, str(friend.name)))
	for server: Dictionary in SteamService.public_servers:
		if not seen.has(int(server.lobby)):
			out.append(_entry("public", int(server.lobby), server.details, int(server.ping), ""))
	return out


func _entry(source: String, lobby: int, details: Dictionary, ping: int, friend: String) -> Dictionary:
	var same: bool = details.get("version") == Net.version()
	var full: bool = int(details.get("players", 0)) >= int(details.get("most", 0))
	var why := ""
	if Net.is_online():
		why = "You are already in a server."
	elif not same:
		why = "This server plays version %s; you have %s. You both need the same version." % [details.get("version", "?"), Net.version()]
	elif full:
		why = "This server is full."
	var title := str(details.get("name", ""))
	if title.is_empty():
		title = str(details.get("world", "Server"))
	return {"key": "%s:%d" % [source, lobby], "source": source, "title": title, "lobby": lobby, "details": details,
		"ping": ping, "friend": friend, "joinable": why.is_empty(), "why": why}


func _passes(server: Dictionary) -> bool:
	match _show.selected:
		Show.FRIENDS:
			if server.source != "friend":
				return false
		Show.PUBLIC:
			if server.source != "public":
				return false
		Show.LOCAL:
			if server.source != "local":
				return false
	if not _unjoinable.button_pressed and not server.joinable and server.source != "local":
		return false
	var words := _search.text.strip_edges().to_lower()
	if words.is_empty():
		return true
	var text := " ".join([server.title, server.friend, str(server.details.get("world", ""))]).to_lower()
	return words in text


func _rebuild_list(force: bool) -> void:
	var shown := shown_servers()
	var now := [shown, _looking, SteamService.is_on()].hash()
	if now == _shown_hash and not force:
		_show_details()
		return
	_shown_hash = now
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.clear()
	for server in shown:
		_add_row(server)
	_empty.visible = shown.is_empty()
	if not SteamService.is_on():
		_empty.text = "Servers appear here once Steam is connected."
	elif _looking and _servers.is_empty():
		_empty.text = "Looking for servers…"
	elif _servers.is_empty():
		_empty.text = "No servers right now. Friends' servers appear here as soon as they open one; Refresh looks for public servers again."
	else:
		_empty.text = "No servers match. Change the search or the filter, or tick Show Unjoinable."
	if not shown.any(func(s: Dictionary) -> bool: return s.key == _selected):
		_selected = str(shown[0].key) if not shown.is_empty() else ""
	select(_selected)


func _add_row(server: Dictionary) -> void:
	var row := Button.new()
	row.toggle_mode = true
	row.custom_minimum_size = Vector2(0, 76)
	row.focus_mode = Control.FOCUS_ALL
	row.pressed.connect(select.bind(str(server.key)))
	row.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.double_click and event.button_index == MOUSE_BUTTON_LEFT:
			select(str(server.key))
			join_selected())
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override(&"margin_left", 16)
	margin.add_theme_constant_override(&"margin_right", 16)
	row.add_child(margin)
	var box := HBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override(&"separation", 18)
	margin.add_child(box)
	var text := VBoxContainer.new()
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(text)
	var title := Label.new()
	title.text = str(server.title)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(title)
	var about := Label.new()
	about.theme_type_variation = &"Caption"
	about.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	about.text = "  ·  ".join(_summary(server))
	text.add_child(about)
	for value: String in [_players_text(server), _ping_text(server)]:
		var label := Label.new()
		label.theme_type_variation = &"Body"
		label.text = value
		label.custom_minimum_size = Vector2(130, 0)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(label)
	for node in [text, title, about]:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for node in box.get_children():
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not server.joinable:
		row.modulate.a = 0.6
	_list.add_child(row)
	_rows[str(server.key)] = row


func _summary(server: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	match str(server.source):
		"friend": out.append("Friend: %s" % server.friend)
		"public": out.append("Public")
		"local": out.append("On this computer")
	var world := str(server.details.get("world", ""))
	if not world.is_empty() and world != server.title:
		out.append(world)
	if str(server.details.get("locked", "0")) == "1":
		out.append("Password")
	if not server.why.is_empty():
		out.append("Full" if "full" in str(server.why) else "Can't join")
	return out


func _players_text(server: Dictionary) -> String:
	return "%s / %s" % [server.details.get("players", "?"), server.details.get("most", "?")]


func _ping_text(server: Dictionary) -> String:
	if server.source == "local":
		return "Local"
	return "%d ms" % server.ping if int(server.ping) >= 0 else "–"


func _show_details() -> void:
	for child in _detail_facts.get_children():
		_detail_facts.remove_child(child)
		child.queue_free()
	var server := {}
	for s in _servers:
		if s.key == _selected:
			server = s
	_join_button.disabled = server.is_empty() or not server.joinable or _busy
	if server.is_empty():
		_detail_title.text = "No Server Selected"
		_detail_note.text = "Select a server in the list to see more about it. Double-click a server to join it at once."
		return
	_detail_title.text = str(server.title)
	var d: Dictionary = server.details
	var facts := [
		["Source", {"friend": "Hosted by your friend %s" % server.friend, "public": "Public server", "local": "Dedicated server on this computer"}[server.source]],
		["World", str(d.get("world", "")) if not str(d.get("world", "")).is_empty() else "–"],
		["Players", _players_text(server)],
		["Ping", "About %d ms" % server.ping if int(server.ping) > 0 else ("This computer" if server.source == "local" else "Not known")],
		["Password", "Yes" if str(d.get("locked", "0")) == "1" else "No"],
		["Version", str(d.get("version", "?")) + ("" if d.get("version") == Net.version() else " (yours: %s)" % Net.version())],
	]
	for fact: Array in facts:
		var label := Label.new()
		label.theme_type_variation = &"Caption"
		label.text = fact[0]
		_detail_facts.add_child(label)
		var value := Label.new()
		value.theme_type_variation = &"Body"
		value.text = fact[1]
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_detail_facts.add_child(value)
	if not server.joinable:
		_detail_note.text = str(server.why)
	elif str(d.get("locked", "0")) == "1":
		_detail_note.text = "You will be asked for the password. The world is copied to this computer while you join; with a large world this takes a moment."
	else:
		_detail_note.text = "The world is copied to this computer while you join; with a large world this takes a moment."


# ------------------------------------------------------------------ building

func _build() -> void:
	var column: VBoxContainer = %Column
	var title := Label.new()
	title.theme_type_variation = &"Heading"
	title.text = "Join a World"
	column.add_child(title)
	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 24)
	column.add_child(top)
	_status = Label.new()
	_status.theme_type_variation = &"Body"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(_status)
	_progress = ProgressBar.new()
	_progress.max_value = 1.0
	_progress.step = 0.001
	_progress.custom_minimum_size = Vector2(320, 0)
	_progress.visible = false
	top.add_child(_progress)
	_cancel = _button(top, "Cancel", Net.cancel_join)
	_cancel.visible = false
	_retry = _button(top, "Try Again", func() -> void:
		_problem = ""
		SteamService.start()
		_refresh()
		look_for_servers())

	_body = VBoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	(_body as VBoxContainer).add_theme_constant_override(&"separation", 16)
	column.add_child(_body)
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override(&"separation", 16)
	_body.add_child(tools)
	_search = LineEdit.new()
	_search.placeholder_text = "Search by server, friend or world"
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t: String) -> void: _rebuild_list(true))
	tools.add_child(_search)
	_show = OptionButton.new()
	for label: String in SHOW_LABELS:
		_show.add_item(label)
	_show.custom_minimum_size = Vector2(300, 0)
	_show.item_selected.connect(func(_i: int) -> void: _rebuild_list(true))
	tools.add_child(_show)
	_unjoinable = CheckBox.new()
	_unjoinable.text = "Show Unjoinable"
	_unjoinable.tooltip_text = "Also list servers that are full or play another version of the game."
	_unjoinable.toggled.connect(func(_on: bool) -> void: _rebuild_list(true))
	tools.add_child(_unjoinable)
	_refresh_button = _button(tools, "Refresh", look_for_servers)
	_refresh_button.tooltip_text = "Looks for public servers again. Friends' servers are kept up to date by themselves."

	var columns := HBoxContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override(&"separation", 32)
	_body.add_child(columns)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override(&"separation", 8)
	columns.add_child(left)
	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 18)
	left.add_child(header)
	for pair: Array in [["Server", 0], ["Players", 130], ["Ping", 130]]:
		var label := Label.new()
		label.theme_type_variation = &"Caption"
		label.text = pair[0]
		if pair[1] > 0:
			label.custom_minimum_size = Vector2(pair[1], 0)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		else:
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_child(label)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(16, 0)
	header.add_child(spacer)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(scroll)
	var stack := VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(stack)
	_empty = Label.new()
	_empty.theme_type_variation = &"Body"
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(_empty)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override(&"separation", 6)
	stack.add_child(_list)

	var side := PanelContainer.new()
	side.theme_type_variation = &"TextBlock"
	side.custom_minimum_size = Vector2(480, 0)
	columns.add_child(side)
	var details := VBoxContainer.new()
	details.add_theme_constant_override(&"separation", 14)
	side.add_child(details)
	_detail_title = Label.new()
	_detail_title.theme_type_variation = &"Heading"
	_detail_title.add_theme_font_size_override(&"font_size", UI.palette.font(30))
	_detail_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(_detail_title)
	_detail_facts = GridContainer.new()
	_detail_facts.columns = 2
	_detail_facts.add_theme_constant_override(&"h_separation", 24)
	_detail_facts.add_theme_constant_override(&"v_separation", 8)
	details.add_child(_detail_facts)
	_detail_note = Label.new()
	_detail_note.theme_type_variation = &"Caption"
	_detail_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(_detail_note)
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	details.add_child(gap)
	_join_button = _button(details, "Join", join_selected)
	_join_button.custom_minimum_size = Vector2(0, 64)

	var back := _button(column, "Back", go_back)
	back.custom_minimum_size = Vector2(280, 0)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


func _button(parent: Control, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.activated.connect(action)
	parent.add_child(button)
	return button
