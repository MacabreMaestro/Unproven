class_name MultiplayerPage
extends UiPage
## Everything about playing together, from the main menu or over a running world:
##   Friends        who is online, who plays, whose server can be joined; in a session: inviting them
##   Host a Server  opens this world or a saved one to others (from the main menu: Host on the Load page)
##   Public Servers servers anyone can join, and one that runs on this computer (DedicatedServer)
##   Information    the server one is in: who is there and how they are doing, who hosts, the turns
##                  of the world so far (WorldShare) and what an admin can do. Without a server: the
##                  shared worlds this computer has a copy of
##
## Whatever leaves a running world goes through `leave_first`, which asks about saving.

enum Tab { FRIENDS, HOST, PUBLIC, INFO }

const LOOK_EVERY := 2.0   # seconds between looks at what friends do

## Over a running world: that world (SharedWorld), else null.
var shared: SharedWorld
## Over a running world: Callable(PauseMenu.Destination), asks and leaves. Game.next says what for.
var leave_first := Callable()

var _status: Label
var _retry: UiButton
var _progress: ProgressBar
var _cancel: UiButton
var _tabs: TabContainer
var _problem := ""
var _busy := false
var _look_in := 0.0

# Friends
var _friends: VBoxContainer
var _shown := []          # what the list was built from
var _invited := {}        # friend -> true

# Host a server
var _host_page: VBoxContainer
var _world: OptionButton
var _worlds: Array[Dictionary] = []   # as in the list: {slot ("": the running one), share}
var _name: LineEdit
var _access: OptionButton
var _most: SpinBox
var _password: LineEdit
var _persistent: CheckBox
var _moves: CheckBox
var _create: UiButton

# Public servers
var _public: VBoxContainer
var _public_status: Label
var _public_shown := []
var _looking := false
var _beside := false      # joining the server on this computer

# Information
var _info_page: VBoxContainer
var _measured := {}       # member -> label with their numbers
var _facts := {}          # title -> label


func _ready() -> void:
	super()
	_build()
	SteamService.start()
	SteamService.changed.connect(_refresh)
	Net.changed.connect(_on_net_changed)
	Net.measured.connect(_show_measured)
	Net.join_progress.connect(_on_join_progress)
	Net.join_ended.connect(_on_join_ended)
	_rebuild()
	_tabs.current_tab = Tab.INFO if Net.is_online() else Tab.FRIENDS
	if not Game.host_slot.is_empty():   # Host on the Load page
		_choose_world(Game.host_slot)
		Game.host_slot = ""


## Opens the Host tab with this saved world chosen.
func _choose_world(slot: String) -> void:
	if Net.is_online() or _world == null:
		return
	_tabs.current_tab = Tab.HOST
	for i in _worlds.size():
		if str(_worlds[i].slot) == slot:
			_world.select(i)
			_world.item_selected.emit(i)


func go_back() -> void:
	if Net.is_joining():
		Net.cancel_join()
	elif not _busy:
		super()


func _process(delta: float) -> void:
	_look_in -= delta
	if _look_in <= 0.0:
		_refresh()


# ------------------------------------------------------------------ hosting

func chosen_options() -> Dictionary:
	var open := _access.selected == 0
	return {"friends": open, "most": int(_most.value), "password": _password.text if open else "",
		"name": Net.clean_name(_name.text), "persistent": _persistent.button_pressed, "moves": _moves.button_pressed}


## Asks once more, then opens the chosen world to others.
func create_server() -> void:
	if _busy or _worlds.is_empty():
		return
	var chosen := _worlds[_world.selected]
	var how := chosen_options()
	var text := "%s can join “%s”, up to %d players%s. %s" % ["Your friends, and players you invite," if how.friends else "Only players you invite",
		how.name if not how.name.is_empty() else _name.placeholder_text, how.most, ", with the password" if not how.password.is_empty() else "",
		"When you leave, it goes on with another player." if how.persistent else "When you leave, it closes."]
	if chosen.share.get("unsure", false):
		text += "\n\nYou lost contact with the others while this world was last open. If they went on with it, join them instead: otherwise there are two versions of it, and only the later one counts."
	var dialog := UiDialog.ask(self, "Create This Server?", text, {"Create Server": _open_server.bind(str(chosen.slot), how)})
	dialog.name = "CreateDialog"


func _open_server(slot: String, how: Dictionary) -> void:
	for pair: Array in [["friends_can_join", how.friends], ["most_players", how.most], ["persistent", how.persistent], ["moves", how.moves]]:
		Settings.set_value("multiplayer", pair[0], pair[1])
	if not slot.is_empty():   # a saved world: opened first, then shared. A running one asks about saving
		Game.next = {"slot": slot, "host": how}
		if overlay:
			leave_first.call(PauseMenu.Destination.NEXT)
		else:
			Game.go_next()
		return
	_set_busy(true, "Opening the server…")
	var problem: String = await Net.host(how)
	if not is_inside_tree():
		return
	_problem = problem
	_set_busy(false)
	_rebuild()
	if problem.is_empty():
		_tabs.current_tab = Tab.INFO


# ------------------------------------------------------------------ joining

## Joins the session of a lobby. From a running world only after asking about saving that.
func join(lobby: int, password := "", beside := false) -> void:
	if _busy:
		return
	if overlay:
		Game.next = {"lobby": lobby, "beside": beside}
		leave_first.call(PauseMenu.Destination.NEXT)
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


# ------------------------------------------------------------------ what is shown

func _set_busy(on: bool, text := "") -> void:
	_busy = on
	_tabs.modulate.a = 0.4 if on else 1.0
	_tabs.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if on else Control.MOUSE_BEHAVIOR_INHERITED
	_tabs.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if on else Control.FOCUS_BEHAVIOR_INHERITED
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
	elif Net.role == Net.Role.HOST:
		_status.text = "You are hosting. %s" % ("Friends can join from New World → Join, or from their Steam friends list." if Net.options.friends
			else "Only players you invite can join.")
	elif Net.role == Net.Role.GUEST:
		_status.text = ("%s hosts this world. " % Net.member_name(Net.host_member) + ("It is on this computer." if Net.beside_server else "You have a copy of it.")) if Net.connected \
			else "The host is gone. Looking for another one…"
	else:
		_status.text = "Signed in to Steam as %s." % SteamService.own_name()


func _on_net_changed() -> void:
	if not _busy:
		_rebuild()


func _refresh() -> void:
	_look_in = LOOK_EVERY
	_show_status()
	_list_friends()
	_list_public()
	if _create:
		_create.disabled = not SteamService.is_on() or _worlds.is_empty()


func _rebuild() -> void:
	_shown = [null]   # anew, even if there is nobody
	_build_host()
	_build_info()
	_refresh()


func _build() -> void:
	var column: VBoxContainer = %Column
	var title := _add_label(column, "Multiplayer", &"Heading")
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 24)
	column.add_child(top)
	_status = _add_label(top, "", &"Body")
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress = ProgressBar.new()
	_progress.max_value = 1.0
	_progress.step = 0.001
	_progress.custom_minimum_size = Vector2(320, 0)
	_progress.visible = false
	top.add_child(_progress)
	_cancel = _add_button(top, "Cancel", Net.cancel_join)
	_cancel.visible = false
	_retry = _add_button(top, "Try Again", func() -> void:
		_problem = ""
		SteamService.start()
		_rebuild())
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_tabs)
	_friends = _add_scroll(_add_tab("Friends"))
	_host_page = _add_tab("Host a Server")
	_build_public(_add_tab("Public Servers"))
	_info_page = _add_tab("Information")
	_tabs.tab_changed.connect(func(tab: int) -> void:
		if tab == Tab.PUBLIC:
			look_for_servers())
	var back := _add_button(column, "Back", go_back)
	back.custom_minimum_size = Vector2(280, 0)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


func _add_tab(title: String) -> VBoxContainer:
	var page := VBoxContainer.new()
	page.name = title
	page.add_theme_constant_override(&"separation", 14)
	_tabs.add_child(page)
	return page


static func _clear(page: Control) -> void:
	for child in page.get_children():
		page.remove_child(child)
		child.queue_free()


# ------------------------------------------------------------------ friends

func _list_friends() -> void:
	var now: Array = SteamService.friends_online()
	if _friends.get_child_count() > 0 and now.hash() == _shown.hash():
		return
	_shown = now
	_clear(_friends)
	if not SteamService.is_on():
		_add_label(_friends, "Friends appear here once Steam is connected.", &"Body")
	elif now.is_empty():
		_add_label(_friends, "No friends online.", &"Body")
	for friend: Dictionary in now:
		var about: Dictionary = friend.details
		var entry: Dictionary
		if not about.is_empty():
			entry = _add_server(_friends, friend.name, about, int(friend.lobby))
		elif Net.is_online():
			entry = _add_entry(_friends, friend.name, "" if friend.playing else "Online", "Invited" if _invited.has(friend.id) else "Invite", Callable())
			var button: UiButton = entry.button
			button.disabled = _invited.has(friend.id)
			button.activated.connect(func() -> void:
				if SteamService.invite(friend.id):
					_invited[friend.id] = true
					button.text = "Invited"
					button.disabled = true)
		else:
			entry = _add_entry(_friends, friend.name, "" if friend.playing else "Online", "", Callable())
		if friend.playing:
			var mark := Label.new()
			mark.text = "In game"
			mark.add_theme_color_override(&"font_color", UI.palette.success)
			entry.title.add_sibling(mark)


## A line for a server one could join, from what its lobby says.
func _add_server(list: Control, title: String, about: Dictionary, lobby: int) -> Dictionary:
	var same: bool = about.version == Net.version()
	var full: bool = int(about.players) >= int(about.most)
	var text := "%s  ·  %s of %s players%s" % [about.name if not str(about.name).is_empty() else about.world, about.players, about.most,
		"  ·  Password" if about.locked == "1" else ""]
	if not same:
		text += "  ·  Plays version %s" % about.version
	var entry := _add_entry(list, title, text, "Full" if full else "Join", join.bind(lobby))
	entry.button.disabled = full or not same
	entry.button.tooltip_text = "" if same else "You both need the same version of the game."
	return entry


# ------------------------------------------------------------------ hosting a server

func _build_host() -> void:
	var typed := [_name.text, _password.text, _world.selected] if is_instance_valid(_name) else ["", "", 0]
	_clear(_host_page)
	_create = null
	if Net.is_online():
		_add_label(_host_page, "You are already connected to a server.", &"Body")
		return
	var page := _add_scroll(_host_page)
	_world = OptionButton.new()
	_worlds.clear()
	if shared:
		_worlds.append({"slot": "", "share": shared.share})
		_world.add_item("This world")
	var locked := PackedStringArray()
	var served := DedicatedServer.running_slot()
	for meta: Dictionary in SaveSystem.list_slots():
		if not SaveSystem.is_playable(meta) or str(meta.slot) == served or (shared and str(meta.slot) == shared.world.slot):
			continue
		var share := SaveSystem.share_of(meta)
		if not WorldShare.why_not(share).is_empty():
			locked.append("%s (with %s)" % [meta.get("name", "World"), share.holder])
			continue
		_worlds.append({"slot": str(meta.slot), "share": share})
		_world.add_item(str(meta.get("name", "World")))
	if _worlds.is_empty():
		_world.add_item("No saved worlds. Create one with New World.")
		_world.disabled = true
	_world.selected = clampi(typed[2], 0, _world.item_count - 1)
	_add_row(page, "World", _world, "Unavailable (last hosted by another player): " + ", ".join(locked) if not locked.is_empty() else "")
	_name = LineEdit.new()
	_name.max_length = 32
	_name.placeholder_text = "%s's server" % (SteamService.own_name() if SteamService.is_on() else "Player")
	_add_row(page, "Server name", _name)
	_access = OptionButton.new()
	_access.add_item("Friends, and players you invite")
	_access.add_item("Only players you invite")
	_access.selected = 0 if bool(Settings.get_value("multiplayer", "friends_can_join")) else 1
	_add_row(page, "Access", _access)
	_most = SpinBox.new()
	_most.min_value = 2
	_most.max_value = Net.MOST_PLAYERS
	_most.value = int(Settings.get_value("multiplayer", "most_players"))
	_add_row(page, "Maximum players", _most)
	_password = LineEdit.new()
	_password.max_length = 32
	_password.secret = true
	_password.placeholder_text = "None"
	_password.text = typed[1]
	_password.editable = _access.selected == 0
	_access.item_selected.connect(func(index: int) -> void: _password.editable = index == 0)
	_add_row(page, "Password", _password)
	_persistent = CheckBox.new()
	_persistent.text = "Keep running after you leave"
	_add_row(page, "Persistent", _persistent, "On: when you leave, the server continues on another player's computer. Off: the server closes when you leave. In both cases, if the host's game stops unexpectedly, another player takes over without anyone reloading.")
	_moves = CheckBox.new()
	_moves.text = "Migrate host to the fastest computer"
	_add_row(page, "Performance", _moves, "If another player's computer runs the world significantly better for one minute, it becomes the host. This happens at most once every five minutes.")
	var choose := func(index: int) -> void:
		var share: Dictionary = _worlds[index].share if index < _worlds.size() else {}
		_name.text = str(share.get("name", ""))
		_persistent.button_pressed = bool(share.get("persistent", Settings.get_value("multiplayer", "persistent")))
		_moves.button_pressed = bool(share.get("moves", Settings.get_value("multiplayer", "moves")))
	_world.item_selected.connect(choose)
	choose.call(_world.selected)
	if not str(typed[0]).is_empty():
		_name.text = typed[0]
	_add_label(page, "There is only one of each shared world. Everyone who plays in it keeps a copy, but only the player who hosted it last can open it again; the other copies are brought up to date when their players join. If that player doesn't come back, whoever opened the world first can go on from their own copy (Information).", &"Caption")
	_create = _add_button(page, "Create Server", create_server)
	_create.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_create.custom_minimum_size = Vector2(320, 0)


# ------------------------------------------------------------------ public servers

func _build_public(page: VBoxContainer) -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 16)
	page.add_child(top)
	_public_status = _add_label(top, "", &"Body")
	_public_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_add_button(top, "Refresh", look_for_servers)
	var setup := _add_button(top, "Dedicated Server", DedicatedServer.open_setup)
	setup.tooltip_text = "Opens a separate window to set up a server that runs on this computer without the game."
	_public = _add_scroll(page)


func look_for_servers() -> void:
	if _looking or not SteamService.is_on():
		return
	_looking = true
	_list_public()
	await SteamService.look_for_servers()
	_looking = false
	if is_inside_tree():
		_list_public()


func _list_public() -> void:
	var servers := SteamService.public_servers
	_public_status.text = "Public servers appear here once Steam is connected." if not SteamService.is_on() \
			else ("Looking for servers…" if _looking else ("No public servers right now." if servers.is_empty() else "%d public servers" % servers.size() if servers.size() > 1 else "1 public server"))
	var beside := DedicatedServer.status() if SteamService.is_on() else {}
	var now := [servers, beside.get("state"), beside.get("players", []).size(), Net.is_online()]
	if now.hash() == _public_shown.hash():
		return
	_public_shown = now
	_clear(_public)
	if not beside.is_empty():
		var ready: bool = beside.state == "running"
		var entry := _add_entry(_public, "On this computer: %s" % beside.name, "%d of %d players" % [beside.get("players", []).size(), int(beside.get("most", 0))] if ready else "Starting or closing…", "Join", join_beside)
		entry.button.disabled = not ready or Net.is_online()
	for server: Dictionary in servers:
		var entry := _add_server(_public, str(server.details.name), server.details, int(server.lobby))
		if server.ping >= 0:
			var ping := Label.new()
			ping.theme_type_variation = &"Caption"
			ping.text = "%d ms" % server.ping
			ping.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			entry.button.add_sibling(ping)
			entry.box.move_child(ping, entry.button.get_index())
		if Net.is_online():
			entry.button.disabled = true


# ------------------------------------------------------------------ information

func _build_info() -> void:
	_clear(_info_page)
	_measured.clear()
	_facts.clear()
	if not Net.is_online() or Net.world == null:
		_list_shared_worlds()
		return
	var columns := HBoxContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override(&"separation", 48)
	_info_page.add_child(columns)
	var left := _add_column(columns)
	_add_label(left, "Players (%d of %d)" % [Net.players().size(), Net.options.most], &"Tagline")
	var list := _add_scroll(left)
	var members := Net.roster.keys()
	members.sort()
	for who: int in members:
		_add_player(list, who)
	var right := _add_column(columns)
	var share: Dictionary = Net.world.share
	_add_label(right, str(share.get("name", "Server")), &"Tagline")
	var general := _add_scroll(right)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 28)
	grid.add_theme_constant_override(&"v_separation", 8)
	general.add_child(grid)
	_add_fact(grid, "World", Net.world.title())
	_add_fact(grid, "Connection", "")
	_add_fact(grid, "Ping", "")
	_add_fact(grid, "This computer", "")
	_add_fact(grid, "Access", "Everyone" if Net.options.public else ("Friends and invited players" if Net.options.friends else "Invited players"))
	_add_fact(grid, "Persistent", "Dedicated server (runs until stopped)" if Net.options.dedicated else "Yes (continues when the host leaves)" if share.get("persistent", false) else "No (closes when the host leaves)")
	_add_fact(grid, "Hosted by", Net.member_name(Net.host_member) + (" (you)" if Net.host_member == Net.member else ""))
	var can := Net.can_manage()
	_add_history(general, share, Net.recoverable, can, Net.recover)
	if can:
		var close := _add_button(right, "Close Server", func() -> void:
			_set_busy(true, "Closing the server…")
			await Net.close()
			if is_inside_tree():
				_set_busy(false)
				_rebuild())
		close.requires_confirmation = true
		close.tooltip_text = "Returns all players to the main menu and stops the server." if Net.options.dedicated else "Returns all other players to the main menu. You continue in the world alone."
	_show_measured()


func _add_column(parent: Control) -> VBoxContainer:
	var out := VBoxContainer.new()
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.add_theme_constant_override(&"separation", 14)
	parent.add_child(out)
	return out


func _add_player(list: Control, who: int) -> void:
	var about := PackedStringArray()
	if Net.is_server(who):
		about.append("Server")
	if who == Net.member:
		about.append("You")
	if who == Net.host_member:
		about.append("Host")
	if Net.is_admin(who):
		about.append("Admin")
	if not Net.roster[who].playing:
		about.append("Joining…")
	var entry := _add_entry(list, Net.member_name(who), "  ·  ".join(about), "", Callable())
	(entry.title as Label).add_theme_color_override(&"font_color", Net.color_of(who))
	var numbers := Label.new()
	numbers.theme_type_variation = &"Caption"
	entry.text.add_child(numbers)
	_measured[who] = numbers
	if not Net.can_manage():
		return
	if who != Net.host_member and not Net.is_local(who):
		var make_host := _add_row_button(entry.box, "Make Host", func() -> void: Net.hand_over(who))
		make_host.disabled = not Net.roster[who].playing
		make_host.tooltip_text = "Moves the host to this player's computer. All players stay connected."
	if who != Net.member and not Net.is_server(who):
		_add_row_button(entry.box, "Remove", func() -> void: Net.remove_player(who)).tooltip_text = "The player cannot rejoin for the rest of this session."


func _add_row_button(box: Control, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.requires_confirmation = true
	button.custom_minimum_size = Vector2(190, 0)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.activated.connect(action)
	box.add_child(button)
	return button


func _add_fact(grid: Control, title: String, text: String) -> void:
	var label := Label.new()
	label.theme_type_variation = &"Caption"
	label.text = title
	grid.add_child(label)
	var value := Label.new()
	value.theme_type_variation = &"Body"
	value.text = text
	grid.add_child(value)
	_facts[title] = value


## Who hosted before, with the state each of them left the world in. `kept` are the turns somebody
## has the state of; `go_back` gets the token of one.
func _add_history(parent: Control, share: Dictionary, kept: Array, can: bool, go_back_to: Callable) -> void:
	var history: Array = share.get("history", [])
	var section := UiCollapsible.create("Hosted before (%d)" % history.size())
	parent.add_child(section)
	if history.is_empty():
		_add_label(section.body, "Nobody else so far. Each time the world moves to another computer, its state is kept here.", &"Caption")
	for entry: Dictionary in history:
		var there := kept.has(entry.token)
		var row := _add_entry(section.body, entry.name, "Until %s  ·  %s played%s" % [Storage.format_date(entry.until), _hours(entry.play_time),
			"" if there else "  ·  Nobody here has it"], "Recover" if can and there else "", go_back_to.bind(entry.token))
		if row.button:
			row.button.requires_confirmation = true
			row.button.tooltip_text = "The world goes on from how it was then. How it is now is kept in this list."


static func _hours(seconds: float) -> String:
	return "%d h %02d min" % [int(seconds) / 3600, int(seconds) / 60 % 60]


## The numbers, without building everything anew.
func _show_measured() -> void:
	for who: int in _measured:
		var of: Dictionary = Net.stats.get(who, {})
		(_measured[who] as Label).text = "" if of.is_empty() else "%d fps  ·  %.1f ms of work per frame%s" % [of.fps, of.work,
			"" if who == Net.host_member else "  ·  %d ms ping" % of.ping]
	if _facts.is_empty():
		return
	var own: Dictionary = Net.stats.get(Net.member, {})
	_facts["Connection"].text = "Connected" if Net.connected else "Migrating to a new host…"
	_facts["Connection"].add_theme_color_override(&"font_color", UI.palette.success if Net.connected else UI.palette.highlight)
	_facts["Ping"].text = "You are the host" if Net.role == Net.Role.HOST else ("…" if own.is_empty() else "%d ms" % own.ping)
	_facts["This computer"].text = "…" if own.is_empty() else "%d fps, %.1f ms of work per frame" % [own.fps, own.work]


## Without a server: what this computer has copies of.
func _list_shared_worlds() -> void:
	_add_label(_info_page, "You are not in a server.", &"Body")
	_add_label(_info_page, "Shared worlds on this computer", &"Tagline")
	var list := _add_scroll(_info_page)
	var any := false
	for meta: Dictionary in SaveSystem.list_slots():
		var share := SaveSystem.share_of(meta)
		if share.is_empty() or not SaveSystem.is_playable(meta):
			continue
		any = true
		var about := "%s  ·  as of %s  ·  " % [share.name, Storage.format_date(float(meta.get("last_played", 0)))]
		if share.ball:
			about += "The world is on this computer" + (", but others may have gone on with it" if share.unsure else "")
		else:
			about += "Goes on from %s's computer" % share.holder
		if shared and shared.world.slot == str(meta.slot):
			_add_entry(list, str(meta.name), about + "  ·  Open now", "", Callable())
			_add_history(list, shared.share, shared.kept_turns(), shared.share.ball and shared.share.admin, _go_back_alone)
			continue
		var can: bool = share.admin and not share.ball
		_add_entry(list, str(meta.name), about, "Go On from Here" if can else "", ask_to_recover.bind(str(meta.slot), share))
	if not any:
		_add_label(list, "None. A world is listed here once you have hosted or joined it.", &"Body")


func _go_back_alone(token: String) -> void:
	var state := shared.load_turn(token)
	if not state.is_empty():
		shared.begin_turn_from(state)
		_rebuild()


## An admin whose world is with somebody else who may not come back.
func ask_to_recover(slot: String, share: Dictionary) -> void:
	var running := SteamService.session_of(share.id)
	if not running.is_empty():
		UiDialog.ask(self, "It Is Running Now", "“%s” is open right now, with %s players. Join it, and your copy is brought up to date." % [share.name, running.players],
			{"Join": join.bind(int(running.get("lobby", 0)))})
		return
	UiDialog.ask(self, "Go On from Your Copy?", "%s was the last to host this world. If you go on from your copy, whatever happened after it was saved here is no longer part of the world. It isn't lost: should %s join you later, their version appears under Information and can be brought back." % [share.holder, share.holder],
		{"Go On from Here": func() -> void:
			if SaveSystem.recover(slot, Net.own_name()) != OK:
				_problem = "That copy could not be read."
			_rebuild()})


# ------------------------------------------------------------------ pieces

func _add_scroll(parent: Control) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)
	var out := VBoxContainer.new()
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.add_theme_constant_override(&"separation", 8)
	scroll.add_child(out)
	return out


func _add_label(parent: Control, text: String, variation: StringName) -> Label:
	var label := Label.new()
	label.theme_type_variation = variation
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _add_row(parent: Control, title: String, field: Control, note := "") -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(220, 0)
	label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(label)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(field)
	if not note.is_empty():
		_add_label(right, note, &"Caption")
	row.add_child(right)
	parent.add_child(row)


func _add_button(parent: Control, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.activated.connect(action)
	parent.add_child(button)
	return button


## A line in a list, with a button if `action_text` says something.
## Returns {box, text, title, button (or null)}.
func _add_entry(list: Control, title: String, about: String, action_text: String, action: Callable) -> Dictionary:
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 16)
	row.add_child(box)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(text)
	var name_label := Label.new()
	name_label.text = title
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(name_label)
	if not about.is_empty():
		var details := Label.new()
		details.theme_type_variation = &"Caption"
		details.text = about
		details.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		text.add_child(details)
	list.add_child(row)
	var button: UiButton = null
	if not action_text.is_empty():
		button = UiButton.new()
		button.text = action_text
		button.custom_minimum_size = Vector2(200, 0)
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if action.is_valid():
			button.activated.connect(action)
		box.add_child(button)
	return {"box": box, "text": text, "title": name_label, "button": button}
