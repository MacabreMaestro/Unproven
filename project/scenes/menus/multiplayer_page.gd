class_name MultiplayerPage
extends UiPage
## Everything about playing together. From the main menu: host a saved world or join a friend. Over
## a running world (pause menu, game settings): also host that world, and see who is in the session,
## invite friends, make someone else the host, remove a player, stop.
##
## Whatever leaves a running world goes through `leave_first`, which asks about saving.

const LOOK_EVERY := 2.0   # seconds between looks at what friends do

## Over a running world: that world (SharedWorld), else null.
var shared: SharedWorld
## Over a running world: Callable(PauseMenu.Destination), asks and leaves. Game.next says what for.
var leave_first := Callable()

var _status: Label
var _retry: UiButton
var _columns: HBoxContainer
var _left: VBoxContainer
var _right: VBoxContainer
var _friends_title: Label
var _friends: VBoxContainer
var _access: OptionButton
var _most: SpinBox
var _password: LineEdit
var _host_current: UiButton
var _progress: ProgressBar
var _cancel: UiButton
var _problem := ""
var _busy := false
var _in_session := false
var _shown := []          # what the list of friends was built from
var _look_in := 0.0
var _invited := {}        # friend -> true


func _ready() -> void:
	super()
	_build()
	SteamService.start()
	SteamService.changed.connect(_refresh)
	Net.changed.connect(_on_net_changed)
	Net.join_progress.connect(_on_join_progress)
	Net.join_ended.connect(_on_join_ended)
	_rebuild()
	if not overlay and int(Game.next.get("lobby", 0)) != 0:
		var lobby := int(Game.next.lobby)
		Game.next = {}
		join.call_deferred(lobby)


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
	return {"friends": _access.selected == 0, "most": int(_most.value), "password": _password.text if _access.selected == 0 else ""}


## Opens the running world to others.
func host_current() -> void:
	if shared == null or _busy:
		return
	_set_busy(true, "Opening the session…")
	var problem: String = await Net.host(_remember_options())
	if not is_inside_tree():
		return
	_problem = problem
	_set_busy(false)
	_rebuild()


## Hosts a saved world: from a running one only after asking about saving that.
func host_save(slot: String) -> void:
	if _busy:
		return
	Game.next = {"slot": slot, "host": _remember_options()}
	if overlay:
		leave_first.call(PauseMenu.Destination.NEXT)
	else:
		Game.go_next()


func _remember_options() -> Dictionary:
	var how := chosen_options()
	Settings.set_value("multiplayer", "friends_can_join", how.friends)
	Settings.set_value("multiplayer", "most_players", how.most)
	return how


# ------------------------------------------------------------------ joining

## Joins the session of a lobby. From a running world only after asking about saving that.
func join(lobby: int, password := "") -> void:
	if _busy:
		return
	if overlay:
		Game.next = {"lobby": lobby}
		leave_first.call(PauseMenu.Destination.NEXT)
		return
	if password.is_empty() and str(SteamService.lobby_details(lobby).get("locked", "0")) == "1":
		var dialog := UiDialog.ask_text(self, "Password", "The host has set a password for this session.", "", "Join", func(text: String) -> String:
			if text.is_empty():
				return "Enter the password."
			join.call_deferred(lobby, text)
			return "")
		dialog.field.secret = true
		return
	_problem = ""
	_set_busy(true, "Joining…")
	_cancel.visible = true
	Net.join(lobby, password)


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


# ------------------------------------------------------------------ what is shown

func _set_busy(on: bool, text := "") -> void:
	_busy = on
	_columns.modulate.a = 0.4 if on else 1.0
	_columns.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if on else Control.MOUSE_BEHAVIOR_INHERITED
	_columns.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if on else Control.FOCUS_BEHAVIOR_INHERITED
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
		_status.text = "You are hosting. %s" % ("Friends can join from their Multiplayer page or their Steam friends list." if Net.options.friends
			else "Only players you invite can join.")
	elif Net.role == Net.Role.GUEST:
		_status.text = "%s hosts this world. It is saved on the host's computer." % Net.member_name(Net.host_member) if Net.connected \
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
	if _host_current:
		_host_current.disabled = shared == null or not SteamService.is_on()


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
	_columns = HBoxContainer.new()
	_columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_columns.add_theme_constant_override(&"separation", 64)
	column.add_child(_columns)
	_left = _add_column(1.0)
	_right = _add_column(1.0)
	_friends_title = _add_label(_right, "", &"Tagline")
	_friends = _add_scroll(_right)
	var back := _add_button(column, "Back", go_back)
	back.custom_minimum_size = Vector2(280, 0)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


## Anew for what there is to do now: a session, or none.
func _rebuild() -> void:
	for child in _left.get_children():
		_left.remove_child(child)
		child.queue_free()
	_host_current = null
	_shown = [null]   # anew, even if there is nobody
	_in_session = Net.is_online()
	if _in_session:
		_build_session()
	else:
		_build_hosting()
	_refresh()


func _build_hosting() -> void:
	_add_label(_left, "Host a World", &"Tagline")
	_access = OptionButton.new()
	_access.add_item("Friends, and players you invite")
	_access.add_item("Only players you invite")
	_access.selected = 0 if bool(Settings.get_value("multiplayer", "friends_can_join")) else 1
	_add_row(_left, "Who can join", _access)
	_most = SpinBox.new()
	_most.min_value = 2
	_most.max_value = Net.MOST_PLAYERS
	_most.value = int(Settings.get_value("multiplayer", "most_players"))
	_add_row(_left, "Most players", _most)
	_password = LineEdit.new()
	_password.max_length = 32
	_password.secret = true
	_password.placeholder_text = "None"
	_add_row(_left, "Password", _password)
	_password.editable = _access.selected == 0
	_access.item_selected.connect(func(index: int) -> void: _password.editable = index == 0)
	_host_current = _add_button(_left, "Host This World", host_current)
	_host_current.tooltip_text = "Opens the world you are in. It goes on as it is." if shared else "You are not in a world. Choose a saved one below."
	_add_label(_left, "Or host a saved world:", &"Caption")
	var list := _add_scroll(_left)
	var any := false
	for meta: Dictionary in SaveSystem.list_slots():
		if not SaveSystem.is_playable(meta) or (shared and str(meta.slot) == shared.world.slot):
			continue
		any = true
		var button := _add_entry(list, str(meta.get("name", "World")), "Played %s" % Storage.format_date(float(meta.get("last_played", 0))), "Host", host_save.bind(str(meta.slot)))
		button.disabled = not SteamService.is_on()
	if not any:
		_add_label(list, "No other saved worlds." if shared else "No saved worlds yet. Create one with New Game.", &"Body")


func _build_session() -> void:
	var hosting := Net.role == Net.Role.HOST
	_add_label(_left, "Players (%d of %d)" % [Net.roster.size(), Net.options.most], &"Tagline")
	var list := _add_scroll(_left)
	var members := Net.roster.keys()
	members.sort()
	for who: int in members:
		var about := PackedStringArray()
		if who == Net.member:
			about.append("You")
		if who == Net.host_member:
			about.append("Host")
		if not Net.roster[who].playing:
			about.append("Joining…")
		if not hosting or who == Net.member:
			_add_entry(list, Net.member_name(who), "  ·  ".join(about), "", Callable())
			continue
		var make_host := _add_entry(list, Net.member_name(who), "  ·  ".join(about), "Make Host", func() -> void: Net.hand_over(who))
		make_host.requires_confirmation = true
		make_host.disabled = not Net.roster[who].playing
		make_host.tooltip_text = "Their computer takes over and saves the world from then on. You stay in the game."
		var remove := UiButton.new()
		remove.text = "Remove"
		remove.requires_confirmation = true
		remove.custom_minimum_size = Vector2(200, 0)
		remove.tooltip_text = "They can't come back while this session lasts."
		remove.activated.connect(func() -> void: Net.remove_player(who))
		make_host.get_parent().add_child(remove)
	if hosting:
		var stop := _add_button(_left, "Stop Hosting", func() -> void:
			_set_busy(true, "Closing the session…")
			await Net.leave()
			if is_inside_tree():
				_set_busy(false)
				_rebuild())
		stop.requires_confirmation = true
		stop.tooltip_text = "You play on alone in this world. The others go on in a copy of their own."


## Friends to join, or, in a session, to invite.
func _list_friends() -> void:
	var now: Array = []
	if SteamService.is_on():
		now = SteamService.friends_to_invite() if _in_session else SteamService.friends_playing()
	_friends_title.text = "Invite Friends" if _in_session else "Join a Friend"
	if _friends.get_child_count() > 0 and now.hash() == _shown.hash():
		return
	_shown = now
	for child in _friends.get_children():
		_friends.remove_child(child)
		child.queue_free()
	if not SteamService.is_on():
		_add_label(_friends, "Friends appear here once Steam is connected.", &"Body")
	elif now.is_empty():
		_add_label(_friends, "No friends are online." if _in_session else "No friends are in a session you can join right now. When one is, it appears here. Invitations you accept in Steam work too.", &"Body")
	for friend: Dictionary in now:
		if _in_session:
			var button := _add_entry(_friends, friend.name, "In this game" if friend.playing else "Online", "Invited" if _invited.has(friend.id) else "Invite", Callable())
			button.disabled = _invited.has(friend.id)
			button.activated.connect(func() -> void:
				if SteamService.invite(friend.id):
					_invited[friend.id] = true
					button.text = "Invited"
					button.disabled = true)
		else:
			var about: Dictionary = friend.details
			var same: bool = about.version == Net.version()
			var full: bool = int(about.players) >= int(about.most)
			var text := "%s  ·  %s of %s players%s" % [about.world, about.players, about.most, "  ·  Password" if about.locked == "1" else ""]
			if not same:
				text += "  ·  Plays version %s" % about.version
			var button := _add_entry(_friends, friend.name, text, "Full" if full else "Join", join.bind(int(friend.lobby)))
			button.disabled = full or not same
			button.tooltip_text = "" if same else "You both need the same version of the game."


# ------------------------------------------------------------------ pieces

func _add_column(share: float) -> VBoxContainer:
	var out := VBoxContainer.new()
	out.add_theme_constant_override(&"separation", 14)
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.size_flags_stretch_ratio = share
	_columns.add_child(out)
	return out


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


func _add_row(parent: Control, title: String, field: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(220, 0)
	row.add_child(label)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	parent.add_child(row)


func _add_button(parent: Control, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.activated.connect(action)
	parent.add_child(button)
	return button


## A line in a list, with a button if `action_text` says something. Returns the button, or null.
func _add_entry(list: Control, title: String, about: String, action_text: String, action: Callable) -> UiButton:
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
	if action_text.is_empty():
		return null
	var button := UiButton.new()
	button.text = action_text
	button.custom_minimum_size = Vector2(200, 0)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if action.is_valid():
		button.activated.connect(action)
	box.add_child(button)
	return button
