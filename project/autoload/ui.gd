extends Node
## UI service (autoload "UI"): colour palette + generated theme, keyboard focus navigation,
## window sizing rules. Applies to ALL current and future UI automatically.
##
##  * Tab / Shift+Tab   move focus through visible, enabled controls in reading order
##                      (top-left → bottom-right). Enter/Space activates the focused button.
##  * Mouse clicks      never leave a lingering focus highlight on buttons/tabs; hover is
##                      the only "selected" look when using the mouse.
##  * Palette           UI.set_palette(UiPalette.ember())  or  UI.set_palette_by_name("storm")

signal palette_changed(palette: UiPalette)

const _Palette := preload("res://scripts/ui/ui_palette.gd")
const _Builder := preload("res://scripts/ui/ui_theme_builder.gd")

const MIN_WINDOW_SIZE := Vector2i(960, 540)
## Controls whose tops are within this many pixels count as the same row.
const ROW_TOLERANCE := 24.0

var palette: UiPalette
var theme: Theme
var tooltips := true                 # Settings "interface", "tooltips": hover tips in menus, details in the world

var _focus_scopes: Array[Node] = []
var _mouse_was_down := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_palette(_Palette.storm())
	if DisplayServer.get_name() != "headless":
		get_window().min_size = MIN_WINDOW_SIZE


# ------------------------------------------------------------------ palette / theme

func set_palette(new_palette: UiPalette) -> void:
	palette = new_palette
	theme = _Builder.build(palette)
	_Builder.set_tooltips(theme, palette, tooltips)
	get_tree().root.theme = theme
	RenderingServer.set_default_clear_color(palette.background)
	palette_changed.emit(palette)


## Off: the tips that show over controls under the mouse are not drawn (they are see-through).
func set_tooltips(on: bool) -> void:
	tooltips = on
	if theme != null:
		_Builder.set_tooltips(theme, palette, on)


func set_palette_by_name(palette_name: String) -> void:
	var chosen := _Palette.from_name(palette_name)
	chosen.success = ColorVision.good(chosen.success)
	chosen.danger = ColorVision.bad(chosen.danger)
	set_palette(chosen)


# ------------------------------------------------------------------ focus navigation

## Restrict Tab navigation to a subtree (e.g. a modal dialog). Pop it when the dialog closes.
func push_focus_scope(scope: Node) -> void:
	_focus_scopes.append(scope)


func pop_focus_scope(scope: Node) -> void:
	_focus_scopes.erase(scope)


func clear_focus() -> void:
	var owner := get_viewport().gui_get_focus_owner()
	if owner:
		owner.release_focus()


func move_focus(direction: int) -> void:
	var candidates := focusable_controls()
	if candidates.is_empty():
		return
	var current := get_viewport().gui_get_focus_owner()
	var index := candidates.find(current)
	var next: Control
	if index == -1:
		next = candidates[0] if direction > 0 else candidates[candidates.size() - 1]
	else:
		next = candidates[wrapi(index + direction, 0, candidates.size())]
	next.grab_focus()


## Visible, enabled, keyboard-focusable controls in reading order.
func focusable_controls() -> Array[Control]:
	var out: Array[Control] = []
	var scope := _current_scope()
	if scope:
		_collect(scope, out)
	out.sort_custom(_reading_order)
	return out


func _current_scope() -> Node:
	while not _focus_scopes.is_empty() and not is_instance_valid(_focus_scopes.back()):
		_focus_scopes.pop_back()
	return _focus_scopes.back() if not _focus_scopes.is_empty() else get_tree().current_scene


func _collect(node: Node, out: Array[Control]) -> void:
	if node is Window and not (node as Window).visible:
		return
	if node is CanvasItem:
		var item := node as CanvasItem
		if not item.is_visible_in_tree():
			return
		if item is Control:
			var control := item as Control
			var enabled := not (control is BaseButton and (control as BaseButton).disabled)
			if control.focus_mode == Control.FOCUS_ALL and enabled:
				out.append(control)
	for child in node.get_children(true):   # true: include internal children (TabContainer's TabBar)
		_collect(child, out)


func _reading_order(a: Control, b: Control) -> bool:
	var row_a := roundi(a.get_global_rect().position.y / ROW_TOLERANCE)
	var row_b := roundi(b.get_global_rect().position.y / ROW_TOLERANCE)
	if row_a != row_b:
		return row_a < row_b
	return a.get_global_rect().position.x < b.get_global_rect().position.x


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return   # playing: Tab may be bound to something
	if key and key.pressed and key.keycode == KEY_TAB and not key.ctrl_pressed and not key.alt_pressed:
		if get_viewport().gui_get_focus_owner() is TextEdit:
			return   # TextEdit uses Tab for indentation
		move_focus(-1 if key.shift_pressed else 1)
		get_viewport().set_input_as_handled()


## Mouse users should only ever see the hover highlight, never a lingering focus ring.
## Focus is dropped AFTER the click completes: releasing it during the press would make
## BaseButton cancel the press, and the click would do nothing. Polled here (not in _input)
## so releases inside popup windows (OptionButton lists) count too.
func _process(_delta: float) -> void:
	var down := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	if _mouse_was_down and not down:
		_release_click_focus()
	_mouse_was_down = down


func _release_click_focus() -> void:
	var owner := get_viewport().gui_get_focus_owner()
	if owner is BaseButton or owner is TabBar or owner is Range:
		owner.release_focus()
