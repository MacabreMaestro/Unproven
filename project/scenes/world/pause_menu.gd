class_name PauseMenu
extends CanvasLayer
## Pause overlay (Esc, or the Pause control). Runs while the tree is paused. Settings open on top
## as an overlay page, so changes (FOV, sensitivity, quality...) apply to the running game.
## Everything that leaves the world asks whether to save it first.

signal save_requested
## The player chose to leave. If `save` is on and saving fails, the world stays open.
signal leave_requested(destination: Destination, save: bool)

enum Destination { LOAD_PAGE, MAIN_MENU, DESKTOP, NEXT }   # NEXT: see Game.next

const SettingsScene := preload("res://scenes/menus/settings_menu.tscn")
const MultiplayerScene := preload("res://scenes/menus/multiplayer_page.tscn")

var _root: Control
var _dialog: UiDialog
var _page: UiPage            # Settings or Multiplayer, over the buttons
var _title: Label
var _save: UiButton
var _shared: SharedWorld
## A still world is drawn once, as this picture behind the menu, and not again until the game goes
## on (or Settings opens, whose changes should show). A shared world goes on behind it.
var _still: TextureRect
var _still_for := 0   # which opening the picture is being taken for


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_refresh()
	Net.changed.connect(_refresh)
	visible = false
	Game.state_changed.connect(func(_old: int, new_state: int) -> void:
		_set_open(new_state == Game.State.PAUSED))


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	_still = TextureRect.new()
	_still.set_anchors_preset(Control.PRESET_FULL_RECT)
	_still.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_still.stretch_mode = TextureRect.STRETCH_SCALE
	_still.visible = false
	add_child(_still)
	move_child(_still, 0)

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(UI.palette.background, 0.72)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TitleBlock"
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	column.custom_minimum_size = Vector2(440, 0)
	panel.add_child(column)

	_title = Label.new()
	_title.theme_type_variation = &"Heading"
	column.add_child(_title)

	_add_button(column, "Resume", Game.toggle_pause)
	_save = _add_button(column, "Save World", func() -> void: save_requested.emit())
	_add_button(column, "Load World", ask_to_leave.bind(Destination.LOAD_PAGE))
	_add_button(column, "Multiplayer", open_multiplayer)
	_add_button(column, "Settings", open_settings)
	_add_button(column, "Quit to Main Menu", ask_to_leave.bind(Destination.MAIN_MENU))
	_add_button(column, "Quit to Desktop", ask_to_leave.bind(Destination.DESKTOP))
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "Press Esc to resume."
	column.add_child(hint)


## Yes saves and leaves, No leaves without saving, Esc stays.
func ask_to_leave(destination: Destination) -> UiDialog:
	var where: String = ["open the Load World page", "quit to the main menu", "quit to the desktop",
		"join another session" if Game.next.has("lobby") else "host another world"][destination]
	var over: Control = _page if _page else _root
	var next := Game.next   # only counts if they do leave
	Game.next = {}
	var go := func(save: bool) -> void:
		Game.next = next
		leave_requested.emit(destination, save)
	if Net.is_online():   # always saved as it is, on every computer
		var then := "It goes on with the others; join again to carry on where you were."
		if _shared.share.owner == Net.own_key() and not _shared.share.persistent and not Net.beside_server:
			then = "Your server closes%s. The world is saved and stays with you." % (", and the others go back to their menu" if Net.has_company() else "")
		elif not Net.has_company():
			then = "The server closes. The world is saved and stays with you."
		_dialog = UiDialog.ask(over, "Leave This World?", "You are about to %s. %s" % [where, then], {"Leave": go.bind(Net.is_authority())})
		return _dialog
	_dialog = UiDialog.ask(over, "Save Before Leaving?",
		"You are about to %s. Any progress since the last save will be lost unless you save now." % where, {
		"Save and Leave": go.bind(true),
		"Leave without Saving": go.bind(false),
	})
	return _dialog


func _add_button(parent: Control, text: String, action: Callable) -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.activated.connect(action)
	parent.add_child(button)
	return button


## The world the "Multiplayer" page is about.
func set_shared(shared: SharedWorld) -> void:
	_shared = shared


## A shared world goes on behind the menu, and only its host saves it.
func _refresh() -> void:
	_title.text = "Menu" if Net.has_company() else "Paused"
	_save.disabled = not Net.is_authority()
	_save.tooltip_text = "The host saves this world. You have a local copy." if _save.disabled else ""


func is_open() -> bool:
	return visible


func _set_open(open: bool) -> void:
	visible = open
	if not open and _page:
		_page.queue_free()
		_page = null
	if not open and is_instance_valid(_dialog):
		_dialog.close()
	_root.visible = open and _page == null
	if open:
		UI.push_focus_scope(_root)
	else:
		UI.pop_focus_scope(_root)
		UI.clear_focus()
	_hold_world(open and _page == null)


## Stops drawing the world (after one last picture of it) while it stands still behind the menu.
func _hold_world(hold: bool) -> void:
	_still_for += 1
	var opening := _still_for
	_still.visible = false
	_still.texture = null
	_root.modulate.a = 1.0
	get_viewport().disable_3d = false
	if not hold:
		return
	await get_tree().process_frame   # Game pauses the tree after the menu opens
	if opening != _still_for or Net.has_company() or not get_tree().paused:
		return
	_root.modulate.a = 0.0   # one frame of the world as it is, without this menu
	await RenderingServer.frame_post_draw
	_root.modulate.a = 1.0
	if opening != _still_for or not is_inside_tree():
		return
	var picture := get_viewport().get_texture().get_image()
	if picture == null or picture.is_empty():
		return
	_still.texture = ImageTexture.create_from_image(picture)
	_still.visible = true
	get_viewport().disable_3d = true


func _exit_tree() -> void:
	_still_for += 1
	get_viewport().disable_3d = false


## Opens Settings on top of the paused game. Returns the page (closes itself via go_back()).
func open_settings() -> UiPage:
	return _open_page(SettingsScene.instantiate())


func open_multiplayer() -> UiPage:
	var page := MultiplayerScene.instantiate() as MultiplayerPage
	page.shared = _shared
	page.leave_first = ask_to_leave
	return _open_page(page)


func _open_page(page: UiPage) -> UiPage:
	close_page()
	_page = page
	page.overlay = true
	page.closed.connect(func() -> void:
		if _page == page:
			_page = null
		_root.visible = visible
		_hold_world(visible and _page == null))
	_root.visible = false
	_hold_world(false)   # Settings: its changes show on the world itself
	add_child(page)
	return page


func close_page() -> void:
	if _page:
		_page.queue_free()
		_page = null
		_root.visible = visible
		_hold_world(visible)


func is_showing_buttons() -> bool:
	return visible and _root.visible
