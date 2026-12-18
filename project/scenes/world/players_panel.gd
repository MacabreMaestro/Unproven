class_name PlayersPanel
extends PanelContainer
## Playing together, as a page of the pause menu: open the world to others, see who is there, make
## someone else the host, stop sharing. What it does is in Net and SharedWorld.

signal back

var shared: SharedWorld

var _column: VBoxContainer
var _problem: Label


func _ready() -> void:
	theme_type_variation = &"TitleBlock"
	_column = VBoxContainer.new()
	_column.add_theme_constant_override(&"separation", 12)
	_column.custom_minimum_size = Vector2(620, 0)
	add_child(_column)
	Net.changed.connect(_refresh)
	visibility_changed.connect(_refresh)


func _refresh() -> void:
	if not is_visible_in_tree():
		return
	for child in _column.get_children():
		_column.remove_child(child)
		child.queue_free()
	_add_label("Multiplayer", &"Heading")
	match Net.role:
		Net.Role.ALONE: _build_alone()
		Net.Role.HOST: _build_host()
		Net.Role.GUEST: _build_guest()
	_add_button("Back", func() -> void: back.emit())


func _build_alone() -> void:
	_add_label("Up to %d players can play in this world together. One of them hosts it; if the host leaves, another player's computer takes over and the game goes on." % Net.MOST_PLAYERS)
	var name_edit := _add_field("Your name", str(Settings.get_value("multiplayer", "name")), 24)
	name_edit.placeholder_text = "Player"
	var port_edit := _add_field("Port", str(int(Settings.get_value("multiplayer", "port"))), 5)
	_add_button("Open to Other Players", func() -> void:
		var port := int(port_edit.text)
		if not port_edit.text.is_valid_int() or port < 1024 or port > 65535:
			_problem.text = "The port must be a number from 1024 to 65535."
			return
		Settings.set_value("multiplayer", "name", Net.clean_name(name_edit.text))
		Settings.set_value("multiplayer", "port", port)
		_problem.text = shared.open())
	_problem = _add_label("")


func _build_host() -> void:
	var port := int((Net.roster[Net.member] as Dictionary).port)
	var addresses := Net.local_addresses()
	_add_label("You are the host. Players in your network join at %s, port %d." % [
		" or ".join(addresses) if not addresses.is_empty() else "this computer's address", port])
	_add_label("From elsewhere they need your public address, and your router must forward UDP port %d to this computer. Windows may ask once whether the game may use the network." % port, &"Caption")
	_list_players(true)
	var stop := _add_button("Stop Sharing", func() -> void: Net.leave())
	stop.requires_confirmation = true
	stop.tooltip_text = "You play on alone. The others go on in their own copy of the world."


func _build_guest() -> void:
	_add_label("%s hosts this world. It is saved on the host's computer." % Net.member_name(Net.host_member)
		if Net.connected else "The host is gone. Looking for another one…")
	_list_players(false)


func _list_players(can_choose: bool) -> void:
	var members := Net.roster.keys()
	members.sort()
	for who: int in members:
		var row := PanelContainer.new()
		row.theme_type_variation = &"SettingRow"
		var box := HBoxContainer.new()
		row.add_child(box)
		var label := Label.new()
		label.text = Net.member_name(who) + (" (you)" if who == Net.member else "") + ("  ·  Host" if who == Net.host_member else "") \
			+ ("" if Net.roster[who].playing else "  ·  Joining…")
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(label)
		if can_choose and who != Net.member and Net.roster[who].playing:
			var button := UiButton.new()
			button.text = "Make Host"
			button.requires_confirmation = true
			button.custom_minimum_size = Vector2(220, 0)
			button.tooltip_text = "Their computer takes over; you stay in the game."
			button.activated.connect(func() -> void: Net.hand_over(who))
			box.add_child(button)
		_column.add_child(row)


func _add_label(text: String, variation := &"Body") -> Label:
	var label := Label.new()
	label.theme_type_variation = variation
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_column.add_child(label)
	return label


func _add_field(title: String, text: String, longest: int) -> LineEdit:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(180, 0)
	row.add_child(label)
	var edit := LineEdit.new()
	edit.text = text
	edit.max_length = longest
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(edit)
	_column.add_child(row)
	return edit


func _add_button(text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.activated.connect(action)
	_column.add_child(button)
	return button
