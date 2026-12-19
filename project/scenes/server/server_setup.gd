extends Control
## The window that sets up a public server on this computer and shows how it is doing. The server is
## a program of its own (DedicatedServer) and runs on when this window is closed.

const LOOK_EVERY := 1.0
const NEW_WORLD := "A new world"

var _form: VBoxContainer
var _world: OptionButton
var _slots: Array[String] = []      # as in the list; "" = a new world
var _name: LineEdit
var _access: OptionButton
var _most: SpinBox
var _password: LineEdit
var _moves: CheckBox
var _start: UiButton
var _stop: UiButton
var _state: Label
var _facts: Label
var _players: Label
var _look_in := 0.0
var _problem := ""
var _was_running := false
var _busy := false


func _ready() -> void:
	get_window().title = "Unproven Server"
	_build()
	_list_worlds()
	_look()


func _process(delta: float) -> void:
	_look_in -= delta
	if _look_in <= 0.0:
		_look()


func chosen_options() -> Dictionary:
	return {"name": Net.clean_name(_name.text), "public": _access.selected == 0, "friends": _access.selected != 2, "most": int(_most.value),
		"password": _password.text, "moves": _moves.button_pressed}


func start() -> void:
	if _busy:
		return
	_busy = true
	_problem = ""
	var slot := _slots[_world.selected]
	var how := chosen_options()
	if how.name.is_empty():
		how.name = _name.placeholder_text
	if slot.is_empty():
		_state.text = "Creating the world…"
		slot = await _create_world(how.name)
	if slot.is_empty():
		_problem = "The world could not be created."
	else:
		_problem = DedicatedServer.start(slot, how)
	_busy = false
	_look()


func _create_world(title: String) -> String:
	var config := WorldConfig.create("default")
	config.name = SaveSystem.free_name(title)
	var map := UnpWorldMap.new()
	var task := WorkerThreadPool.add_task(func() -> void: map.generate(WorldConfig.map_settings(config)), true, "Make the server's map")
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	config.spawn_km = WorldConfig.start_to_array(WorldConfig.default_start(map))
	return SaveSystem.create_world(config, map)


func _look() -> void:
	_look_in = LOOK_EVERY
	var now := DedicatedServer.status()
	var running := not now.is_empty()
	if _was_running and not running:
		_list_worlds()
	_was_running = running
	_form.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if running or _busy else Control.MOUSE_BEHAVIOR_INHERITED
	_form.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if running or _busy else Control.FOCUS_BEHAVIOR_INHERITED
	_form.modulate.a = 0.4 if running or _busy else 1.0
	_start.disabled = running or _busy
	_stop.disabled = not running or now.get("state") == "stopping"
	_facts.text = ""
	_players.text = ""
	if _busy:
		return
	if not running:
		var last := DedicatedServer.last_words()
		var why := _problem
		if why.is_empty() and last.get("state") == "stopped":
			why = str(last.get("problem", ""))
		elif why.is_empty() and last.get("state") in ["running", "starting", "stopping"]:
			why = "The server ended without a word. The world is as it was last saved, a few minutes ago at most."
		_state.text = "The server is off. " + why
		return
	_state.text = {"starting": "Starting. This takes some seconds…", "stopping": "Saving and closing…"}.get(now.state, "“%s” is open." % now.name)
	if now.state != "running":
		return
	var seconds := int(Storage.now() - float(now.get("since", 0.0)))
	_facts.text = "World: %s\nOpen for %d h %02d min\nSpeed: %d steps a second, %.1f ms of work each%s" % [now.get("world", ""), seconds / 3600, seconds / 60 % 60,
		int(now.get("fps", 0)), float(now.get("work", 0.0)), "" if now.get("hosting", true) else "\nThe world is on a player's computer at the moment."]
	var names := PackedStringArray()
	for player: Dictionary in now.get("players", []):
		names.append("%s   %s" % [player.name, "%d ms" % int(player.ping) if player.playing else "joining…"])
	_players.text = "Players (%d of %d)\n%s" % [names.size(), int(now.most), "\n".join(names)]


func _list_worlds() -> void:
	_world.clear()
	_slots.assign([""])
	_world.add_item(NEW_WORLD)
	for meta in SaveSystem.list_slots():
		if SaveSystem.is_playable(meta) and WorldShare.why_not(SaveSystem.share_of(meta)).is_empty():
			_slots.append(str(meta.slot))
			_world.add_item(str(meta.name))
	_on_world_chosen(0)


func _on_world_chosen(index: int) -> void:
	if index > 0:
		var share := SaveSystem.share_of(SaveSystem.read_meta(_slots[index]))
		_name.text = str(share.get("name", ""))


# ------------------------------------------------------------------ construction

func _build() -> void:
	var background := ColorRect.new()
	background.color = UI.palette.background
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 56)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 18)
	margin.add_child(column)
	_add_label(column, "Public Server", &"Heading")
	_add_label(column, "Opens a world on this computer that anyone can find and join. The server is a program of its own: it runs without a window, and goes on when you close this one. It needs Steam, and runs under the account signed in here. You can play on it yourself: Multiplayer → Public Servers → On this computer.", &"Body")
	var columns := HBoxContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override(&"separation", 56)
	column.add_child(columns)
	_form = _add_column(columns)
	_world = OptionButton.new()
	_world.item_selected.connect(_on_world_chosen)
	_add_row("World", _world)
	_name = LineEdit.new()
	_name.max_length = 32
	_name.placeholder_text = "Unproven server"
	_add_row("Server name", _name)
	_access = OptionButton.new()
	for who: String in ["Everyone: it is in the public list", "Your friends", "Only players you invite"]:
		_access.add_item(who)
	_add_row("Who can join", _access)
	_most = SpinBox.new()
	_most.min_value = 2
	_most.max_value = Net.MOST_PLAYERS
	_most.value = 16
	_add_row("Most players", _most)
	_password = LineEdit.new()
	_password.max_length = 32
	_password.secret = true
	_password.placeholder_text = "None"
	_add_row("Password", _password)
	_moves = CheckBox.new()
	_moves.text = "The world may move to a player's computer"
	_add_row("Performance", _moves)
	_add_label(_form, "Off: the world stays here, and when the server is gone, so is the game until you start it again. On: if a player's computer runs it clearly better, or this one fails, the world goes on there. That computer then decides what happens in the world, so only allow it among people you trust.", &"Caption")
	var right := _add_column(columns)
	_state = _add_label(right, "", &"Tagline")
	_facts = _add_label(right, "", &"Body")
	_players = _add_label(right, "", &"Body")
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	column.add_child(row)
	_start = _add_button(row, "Start Server", start)
	_stop = _add_button(row, "Stop Server", DedicatedServer.ask_to_stop)
	_stop.requires_confirmation = true
	_add_button(row, "Close Window", get_tree().quit)


func _add_column(parent: Control) -> VBoxContainer:
	var out := VBoxContainer.new()
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.add_theme_constant_override(&"separation", 14)
	parent.add_child(out)
	return out


func _add_label(parent: Control, text: String, variation: StringName) -> Label:
	var label := Label.new()
	label.theme_type_variation = variation
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _add_row(title: String, field: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size = Vector2(200, 0)
	row.add_child(label)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	_form.add_child(row)


func _add_button(parent: Control, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.custom_minimum_size = Vector2(260, 0)
	button.activated.connect(action)
	parent.add_child(button)
	return button
