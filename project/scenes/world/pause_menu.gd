class_name PauseMenu
extends CanvasLayer
## Pause overlay (Esc in game). Runs while the tree is paused. Settings open on top as an
## overlay page, so changes (FOV, sensitivity, quality...) apply to the running game.

signal save_requested
signal quit_to_menu_requested
signal quit_to_desktop_requested

const SettingsScene := preload("res://scenes/menus/settings_menu.tscn")

var _root: Control
var _save_button: UiButton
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

	_add_button(column, "Resume", false, Game.toggle_pause)
	_save_button = _add_button(column, "Save game", false, func() -> void: save_requested.emit())
	_add_button(column, "Settings", false, open_settings)
	_add_button(column, "Save & quit to menu", false, func() -> void: quit_to_menu_requested.emit())
	_add_button(column, "Save & quit to desktop", false, func() -> void: quit_to_desktop_requested.emit())
	_add_button(column, "Quit without saving", true, Game.quit_game, "Lose unsaved progress?")


func _add_button(parent: Control, text: String, confirm: bool, action: Callable, confirm_text := "") -> UiButton:
	var button := UiButton.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.requires_confirmation = confirm
	if not confirm_text.is_empty():
		button.confirm_text = confirm_text
	button.activated.connect(action)
	parent.add_child(button)
	return button


func is_open() -> bool:
	return visible


func _set_open(open: bool) -> void:
	visible = open
	if not open and _settings_page:
		_settings_page.queue_free()
		_settings_page = null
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
	_settings_page.closed.connect(func() -> void:
		_settings_page = null
		_root.visible = visible)
	_root.visible = false
	add_child(_settings_page)
	return _settings_page


func is_showing_buttons() -> bool:
	return visible and _root.visible
