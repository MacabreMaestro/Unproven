extends UiPage
## Load World: every saved world, most recently played first. Each row has Play, Host (opens it to
## others on the Multiplayer page), Rename and Delete (Delete asks first and moves the save to the
## system trash where there is one). New World opens the page that starts a world.
## Worlds from an incompatible older version are listed too, but can only be deleted.
## Hovering or focusing a row shows its map and details in the side panel.
## The Autosaves tab lists every world's autosaves, grouped under the world's name.

@onready var _list: VBoxContainer = %List
@onready var _empty: Label = %Empty
@onready var _info_title: Label = %InfoTitle
@onready var _info_map: TextureRect = %InfoMap
@onready var _info_body: Label = %InfoBody

var _rows: Array[Dictionary] = []   # { row, meta, title, play, host }
var _active_slot := ""
var _thumbnails := {}               # slot -> ImageTexture (loaded on first show)


func _ready() -> void:
	super()
	(%Back as UiButton).activated.connect(go_back)
	(%NewWorld as UiButton).activated.connect(Game.open_play)
	refresh()


## Rebuilds the list from disk.
func refresh() -> void:
	for entry in _rows:
		(entry.row as Node).queue_free()
	_rows.clear()
	var slots := SaveSystem.list_slots()
	_empty.visible = slots.is_empty()
	for meta in slots:
		_add_row(meta)
	_show_info({} if slots.is_empty() else slots[0])
	_list_autosaves(slots)


func _list_autosaves(slots: Array[Dictionary]) -> void:
	var list := %AutosaveList as VBoxContainer
	for child in list.get_children():
		list.remove_child(child)
		child.queue_free()
	for meta in slots:
		var autosaves := SaveSystem.list_autosaves(meta.slot)
		if autosaves.is_empty() or not SaveSystem.is_playable(meta):
			continue
		var group := UiCollapsible.create("%s  (%d)" % [_display_name(meta), autosaves.size()], true)
		group.header.mouse_entered.connect(_show_info.bind(meta))
		list.add_child(group)
		for autosave: Dictionary in autosaves:
			_add_autosave_row(group.body, meta, autosave)
	if list.get_child_count() == 0:
		var empty := Label.new()
		empty.theme_type_variation = &"Body"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.text = "No autosaves available. They are created at regular intervals while you play. Configure them under Settings → General."
		list.add_child(empty)


func _add_autosave_row(parent: Container, meta: Dictionary, autosave: Dictionary) -> void:
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.mouse_entered.connect(_show_info.bind(meta))
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 24)
	row.add_child(box)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(text)
	var title := Label.new()
	title.text = Storage.format_date(float(autosave.get("saved", 0.0)))
	text.add_child(title)
	var details := Label.new()
	details.theme_type_variation = &"Caption"
	details.text = "%s  ·  %s played" % [autosave.get("reason", "Autosave"), _format_play_time(float(autosave.get("play_time", 0.0)))]
	text.add_child(details)
	var play_button := UiButton.new()
	play_button.text = "Play"
	play_button.tooltip_text = "Resume from this point. Your main save is only replaced when you save."
	play_button.custom_minimum_size = Vector2(140, 0)
	play_button.activated.connect(play.bind(str(meta.slot), str(autosave.id)))
	_lock(play_button, meta)
	box.add_child(play_button)
	var delete_button := UiButton.new()
	delete_button.text = "Delete"
	delete_button.requires_confirmation = true
	delete_button.custom_minimum_size = Vector2(230, 0)
	delete_button.activated.connect(func() -> void:
		if SaveSystem.delete_autosave(meta.slot, autosave.id) != OK:
			push_error("Deleting autosave %s of '%s' failed." % [autosave.id, meta.slot])
		refresh())
	box.add_child(delete_button)
	parent.add_child(row)


## A copy of a shared world that is with somebody else can't be played (WorldShare).
func _lock(play_button: UiButton, meta: Dictionary) -> bool:
	var why := WorldShare.why_not(SaveSystem.share_of(meta))
	if DedicatedServer.running_slot() == str(meta.slot):
		why = "A server on this computer runs this world. Join it under New World → Join."
	if not why.is_empty():
		play_button.disabled = true
		play_button.tooltip_text = why
	return not why.is_empty()


## Autosaves listed, over all worlds (tests).
func autosave_count() -> int:
	return %AutosaveList.find_children("*", "PanelContainer", true, false).size()


func row_count() -> int:
	return _rows.size()


## A shared world whose others were lost sight of may have gone on elsewhere: says so first.
func play(slot: String, autosave := "") -> void:
	if SaveSystem.share_of(SaveSystem.read_meta(slot)).get("unsure", false):
		UiDialog.ask(self, "Others May Have Gone On", "You lost contact with the other players while this world was last open. If they went on with it, join them under New World → Join: there should be only one of it.",
			{"Open It Anyway": Game.play_slot.bind(slot, autosave)})
	else:
		Game.play_slot(slot, autosave)


## Returns "" or why the name wasn't accepted.
func rename(new_name: String, slot: String) -> String:
	match SaveSystem.rename_slot(slot, new_name):
		OK:
			for entry in _rows:
				if entry.meta.slot == slot:
					entry.meta["name"] = new_name
					_show_info(entry.meta)
			_list_autosaves(SaveSystem.list_slots())   # their heading has the name
			return ""
		ERR_ALREADY_EXISTS: return "Another world already has this name."
		ERR_INVALID_PARAMETER: return "Enter a name."
	return "The world could not be renamed."


func delete(slot: String) -> void:
	var err := SaveSystem.delete_slot(slot)
	if err != OK:
		push_error("Deleting save '%s' failed: %s" % [slot, error_string(err)])
	_thumbnails.erase(slot)
	refresh()
	if not _rows.is_empty():
		(_rows[0].play as Control).grab_focus()
	else:
		(%NewWorld as Control).grab_focus()


func _add_row(meta: Dictionary) -> void:
	var slot := str(meta.slot)
	var row := PanelContainer.new()
	row.theme_type_variation = &"SettingRow"
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var box := HBoxContainer.new()
	box.add_theme_constant_override(&"separation", 24)
	row.add_child(box)

	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override(&"separation", 2)
	box.add_child(text)
	var title := Label.new()
	title.text = _display_name(meta)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(title)
	var details := Label.new()
	details.theme_type_variation = &"Caption"
	var playable := SaveSystem.is_playable(meta)
	details.text = "%s  ·  %s  ·  Played %s" % [_kind_label(meta), _format_play_time(float(meta.get("play_time", 0.0))),
		Storage.format_date(float(meta.get("last_played", 0)))] if playable else "Created with an earlier, incompatible version."
	text.add_child(details)

	var play_button := UiButton.new()
	play_button.text = "Play"
	play_button.disabled = not playable
	if playable and _lock(play_button, meta):
		details.text += "  ·  Open as a server" if DedicatedServer.running_slot() == slot else "  ·  Shared, goes on from %s's computer" % SaveSystem.share_of(meta).holder
	play_button.custom_minimum_size = Vector2(140, 0)
	play_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	play_button.activated.connect(play.bind(slot))
	box.add_child(play_button)
	var host_button := UiButton.new()
	host_button.text = "Host"
	host_button.disabled = play_button.disabled
	host_button.tooltip_text = "Opens this world to friends or other players (Multiplayer → Host a Server)." if not host_button.disabled else play_button.tooltip_text
	host_button.custom_minimum_size = Vector2(140, 0)
	host_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	host_button.activated.connect(Game.open_host.bind(slot))
	box.add_child(host_button)
	var rename_button := UiButton.new()
	rename_button.text = "Rename"
	rename_button.disabled = not playable
	rename_button.custom_minimum_size = Vector2(170, 0)
	rename_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rename_button.activated.connect(func() -> void:
		UiRename.start(title, rename.bind(slot)))
	box.add_child(rename_button)
	var delete_button := UiButton.new()
	delete_button.text = "Delete"
	delete_button.requires_confirmation = true
	delete_button.confirm_text = "Confirm deletion"
	delete_button.custom_minimum_size = Vector2(200, 0)
	delete_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	delete_button.activated.connect(delete.bind(slot))
	box.add_child(delete_button)

	_list.add_child(row)
	_rows.append({"row": row, "meta": meta, "title": title, "play": play_button, "host": host_button})
	var show := func() -> void: _show_info(meta)
	for node: Control in [row, play_button, host_button, rename_button, delete_button]:
		node.mouse_entered.connect(show)
	play_button.focus_entered.connect(show)
	host_button.focus_entered.connect(show)
	rename_button.focus_entered.connect(show)
	delete_button.focus_entered.connect(show)


func _show_info(meta: Dictionary) -> void:
	_active_slot = str(meta.get("slot", ""))
	for entry in _rows:
		var on: bool = str(entry.meta.slot) == _active_slot
		(entry.row as PanelContainer).theme_type_variation = &"SettingRowActive" if on else &"SettingRow"
	if meta.is_empty():
		_info_title.text = "No Saved Worlds"
		_info_map.visible = false
		_info_body.text = "Each world is stored in its own save slot. Select New World to create one."
		return
	_info_title.text = _display_name(meta)
	_info_map.texture = _thumbnail(_active_slot)
	_info_map.visible = _info_map.texture != null
	if not SaveSystem.is_playable(meta):
		_info_body.text = "This world was created with an incompatible version of the game and can only be deleted."
		return
	_info_body.text = "\n".join([
		"Kind of world: %s" % _kind_label(meta),
		"World: %s" % WorldConfig.format_size(float(meta.get("size_km", 0.0))),
		"Day/night cycle: %s" % WorldConfig.format_duration(float(meta.get("cycle_minutes", 0.0))),
		"Seed: %d" % int(meta.get("seed", 0)),
		"Created: %s" % Storage.format_date(float(meta.get("created", 0))),
		"Played: %s" % _format_play_time(float(meta.get("play_time", 0.0))),
	])


func _thumbnail(slot: String) -> Texture2D:
	if not _thumbnails.has(slot):
		_thumbnails[slot] = MapFile.load_picture(SaveSystem.slot_dir(slot))
	return _thumbnails[slot]


static func _display_name(meta: Dictionary) -> String:
	var n := str(meta.get("name", "")).strip_edges()
	return n if not n.is_empty() else "Untitled world"


## The kind of world, also for worlds saved before there were kinds (their game mode).
static func _kind_label(meta: Dictionary) -> String:
	return WorldConfig.kind_label(WorldConfig.sanitize(meta))


static func _format_play_time(seconds: float) -> String:
	if seconds < 60.0:
		return "Under a minute"
	return WorldConfig.format_duration(seconds / 60.0)
