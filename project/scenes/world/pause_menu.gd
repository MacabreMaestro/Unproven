class_name PauseMenu
extends CanvasLayer
## Pause overlay (Esc, or the Pause control). Runs while the tree is paused. Settings open on top
## as an overlay page, so changes (FOV, sensitivity, quality...) apply to the running game.
## Everything that leaves the world asks whether to save it first.

signal save_requested
## The player chose to leave. If `save` is on and saving fails, the world stays open.
signal leave_requested(destination: Destination, save: bool)

enum Destination { LOAD_PAGE, MAIN_MENU, DESKTOP }

const SettingsScene := preload("res://scenes/menus/settings_menu.tscn")

var _root: Control
var _dialog: UiDialog
var _settings_page: UiPage


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false
	Game.state_changed.connect(func(_old: int, new_state: int) -> void:
		_set_open(new_state == Game.State.PAUSED))


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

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

	var title := Label.new()
	title.text = "Paused"
	title.theme_type_variation = &"Heading"
	column.add_child(title)

	_add_button(column, "Resume", Game.toggle_pause)
	_add_button(column, "Save Game", func() -> void: save_requested.emit())
	_add_button(column, "Load Game", ask_to_leave.bind(Destination.LOAD_PAGE))
	_add_button(column, "Settings", open_settings)
	_add_button(column, "Quit to Main Menu", ask_to_leave.bind(Destination.MAIN_MENU))
	_add_button(column, "Quit to Desktop", ask_to_leave.bind(Destination.DESKTOP))
	var hint := Label.new()
	hint.theme_type_variation = &"Caption"
	hint.text = "Press Esc to go back to the game."
	column.add_child(hint)


## Yes saves and leaves, No leaves without saving, Esc stays.
func ask_to_leave(destination: Destination) -> UiDialog:
	var where: String = ["open the Load page", "quit to the main menu", "quit to the desktop"][destination]
	_dialog = UiDialog.ask(_root, "Save this world first?",
		"You are about to %s.\n\nYes: Save the world, then %s.\nNo: Leave without saving. Anything since your last save is lost." % [where, where], {
		"Yes": func() -> void: leave_requested.emit(destination, true),
		"No": func() -> void: leave_requested.emit(destination, false),
	})
	return _dialog


func _add_button(parent: Control, text: String, action: Callable) -> void:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.activated.connect(action)
	parent.add_child(button)


func is_open() -> bool:
	return visible


func _set_open(open: bool) -> void:
	visible = open
	if not open and _settings_page:
		_settings_page.queue_free()
		_settings_page = null
	if not open and is_instance_valid(_dialog):
		_dialog.close()
	_root.visible = open and _settings_page == null
	if open:
		UI.push_focus_scope(_root)
	else:
		UI.pop_focus_scope(_root)
		UI.clear_focus()


## Opens Settings on top of the paused game. Returns the page (closes itself via go_back()).
func open_settings() -> UiPage:
	_settings_page = SettingsScene.instantiate() as UiPage
	_settings_page.overlay = true
	var page := _settings_page
	page.closed.connect(func() -> void:
		_settings_page = null
		_root.visible = visible)
	_root.visible = false
	add_child(_settings_page)
	return _settings_page


func close_settings() -> void:
	if _settings_page:
		_settings_page.closed.emit()
		_settings_page.queue_free()


func is_showing_buttons() -> bool:
	return visible and _root.visible
