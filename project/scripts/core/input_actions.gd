class_name InputActions
extends RefCounted
## Every control in the game: what it's called, its default bindings and where it applies.
## Settings registers them as input actions at startup, stores what the player changes
## ("controls" section) and Settings → Controls lists them, so no key is ever hidden.
##
## Add a control: one line in GROUPS. It can then be rebound and is saved automatically. Read it
## with InputActions.triggered() for one-off presses, Input.is_action_pressed() for held keys
## (held() for those in CAN_TOGGLE).
##
## A binding is text, so it can be saved: "ctrl+shift+key:90", "mouse:2", or "" for an empty box.
## Keys are physical positions: the WASD cluster stays in place on every keyboard layout.
## Esc is fixed: it always goes back or opens the pause menu, and can't be bound.

const SLOTS := 3   # bindings per control
## Controls that are held down, which the player can make switch on with one press and off with the
## next (Settings "toggles"). Whoever reads them with held() hands feed() the events.
const CAN_TOGGLE: Array[StringName] = [&"move_forward", &"sprint", &"crouch", &"zoom", &"fly_forward", &"fly_fast", &"fly_faster", &"photo_look"]

static var toggles := {}      # action -> true: pressed on and off (Settings)
static var _on := {}          # of those: which are on

## Group id -> title, note (optional, shown under it) and controls: id -> [label, bindings...]
const GROUPS := {
	"general": {"title": "General", "note": "Esc (Pause / Back) cannot be changed. Menus also use Tab, Enter and the arrow keys.", "actions": {
		&"pause": ["Pause"],
		&"quick_save": ["Quick save", "key:F5"],
		&"photo_mode": ["Photo mode", "key:P"],
		&"game_settings": ["Game settings", "key:N"],
		&"world_map": ["Map", "key:M"],
		&"toggle_performance": ["Performance numbers", "key:F1"],
		&"toggle_performance_graphs": ["Performance graphs and breakdown", "key:F2"],
		&"toggle_collider_view": ["Collider view (physics shapes only)", "key:F3"],
		&"toggle_controls_hint": ["Toggle controls overlay", "key:F4"],
	}},
	"editing": {"title": "Undo and redo", "note": "Available in the vehicle and map editors.", "actions": {
		&"undo": ["Undo", "ctrl+key:Z"],
		&"redo": ["Redo", "ctrl+key:Y", "ctrl+shift+key:Z"],
	}},
	"movement": {"title": "Movement", "actions": {
		&"move_forward": ["Forward", "key:W"],
		&"move_back": ["Back", "key:S"],
		&"move_left": ["Left", "key:A"],
		&"move_right": ["Right", "key:D"],
		&"jump": ["Jump / swim up", "key:Space"],
		&"sprint": ["Sprint", "key:Shift@left"],
		&"walk": ["Walk", "key:Shift@right"],
		&"crouch": ["Crouch / swim down (look down)", "key:Ctrl"],
	}},
	"camera": {"title": "Camera", "actions": {
		&"zoom": ["Zoom (hold; also stops zooming with the wheel)", "key:Z", "mouse:3"],
		&"zoom_in": ["Zoom in a step (stays zoomed)", "mouse:4"],
		&"zoom_out": ["Zoom out a step", "mouse:5"],
		&"camera_view": ["First / third person", "key:Tab"],
	}},
	"interaction": {"title": "Interaction", "note": "Works on things within arm's reach.", "actions": {
		&"use": ["Use what you look at", "mouse:1"],
	}},
	"vehicle_editor": {"title": "Vehicle editor", "note": "Open it at a workbench in the world. Quick save (F5) saves the vehicle. Drag to place, delete or paint many; Shift while dragging fills a box.", "actions": {
		&"editor_place": ["Place / delete / paint", "mouse:1"],
		&"editor_pick_color": ["Take the part under the mouse (with Paint: its color)", "ctrl+mouse:1"],
		&"editor_look": ["Turn the camera (hold)", "mouse:2"],
		&"editor_orbit": ["Orbit around a point (hold)", "mouse:3", "ctrl+mouse:2"],
		&"editor_pan": ["Move the view sideways (hold)", "ctrl+mouse:3"],
		&"editor_zoom_in": ["Move quickly forward", "mouse:4"],
		&"editor_zoom_out": ["Move quickly back", "mouse:5"],
		&"editor_forward": ["Fly forward", "key:W"],
		&"editor_back": ["Fly back", "key:S"],
		&"editor_left": ["Fly left", "key:A"],
		&"editor_right": ["Fly right", "key:D"],
		&"editor_up": ["Fly up", "key:E"],
		&"editor_down": ["Fly down", "key:Q"],
		&"editor_slow": ["Fly slowly (hold)", "key:Shift"],
		&"editor_centre": ["Focus on the build", "key:F"],
		&"editor_rotate_x": ["Rotate part about x (Shift: other way)", "key:J"],
		&"editor_rotate_y": ["Rotate part about y (Shift: other way)", "key:K"],
		&"editor_rotate_z": ["Rotate part about z (Shift: other way)", "key:L"],
		&"editor_flip_x": ["Mirror part along x", "key:U"],
		&"editor_flip_y": ["Mirror part along y", "key:I"],
		&"editor_flip_z": ["Mirror part along z", "key:O"],
		&"editor_delete": ["Delete tool", "key:X"],
		&"editor_paint": ["Paint tool", "key:C"],
		&"editor_logic": ["Logic tool", "key:G"],
		&"editor_tune": ["Tune tool (part settings)", "key:T"],
		&"editor_bodies": ["Bodies tool", "key:B"],
		&"editor_select": ["Select tool (copy and paste)", "key:V"],
		&"editor_move_tool": ["Move tool", "key:R"],
		&"editor_stretch": ["Stretch tool (stretch a part's flat sides)", "key:Z"],
		&"editor_volumes": ["Volume tool (closed spaces)", "key:Y"],
		&"editor_material": ["Material tool (what parts are made of)", "key:Period"],
		&"editor_mirror": ["Mirror tool", "key:H"],
		&"editor_next_size": ["Next size or kind of the part (wedge 1x1, 1x2, 1x4...)", "key:Right"],
		&"editor_previous_size": ["Previous size or kind of the part", "key:Left"],
		&"editor_copy": ["Copy the selection", "ctrl+key:C"],
		&"editor_cut": ["Cut the selection", "ctrl+key:X"],
		&"editor_paste": ["Paste", "ctrl+key:V"],
		&"editor_clear_selection": ["Delete the selection", "key:Backspace"],
		&"editor_inventory": ["Parts inventory", "key:Tab"],
		&"editor_spawn": ["Spawn vehicle", "key:Enter"],
		&"editor_save": ["Save (vehicle, or the program on a processor's page)", "ctrl+key:S"],
		&"editor_chat": ["Type in the editor chat (when building with others)", "key:Slash"],
		&"editor_talk": ["Talk to those building with you (hold)", "key:QuoteLeft"],
		&"editor_slot_1": ["Hotbar slot 1", "key:1"],
		&"editor_slot_2": ["Hotbar slot 2", "key:2"],
		&"editor_slot_3": ["Hotbar slot 3", "key:3"],
		&"editor_slot_4": ["Hotbar slot 4", "key:4"],
		&"editor_slot_5": ["Hotbar slot 5", "key:5"],
		&"editor_slot_6": ["Hotbar slot 6", "key:6"],
		&"editor_slot_7": ["Hotbar slot 7", "key:7"],
		&"editor_slot_8": ["Hotbar slot 8", "key:8"],
		&"editor_slot_9": ["Hotbar slot 9", "key:9"],
		&"editor_slot_10": ["Hotbar slot 10", "key:0"],
	}},
	"photo": {"title": "Photo mode", "note": "Hold both speed controls for maximum speed.", "actions": {
		&"fly_forward": ["Fly forward", "key:W"],
		&"fly_back": ["Fly back", "key:S"],
		&"fly_left": ["Fly left", "key:A"],
		&"fly_right": ["Fly right", "key:D"],
		&"fly_up": ["Fly up", "key:E"],
		&"fly_down": ["Fly down", "key:Q"],
		&"fly_fast": ["Fly faster", "key:Shift@left"],
		&"fly_slow": ["Fly slower (for careful framing)", "key:Shift@right"],
		&"fly_faster": ["Fly much faster", "key:Ctrl"],
		&"photo_look": ["Look around with panel open", "mouse:2"],
		&"photo_panel": ["Toggle photo panel", "key:H"],
		&"photo_capture": ["Take picture / screenshot", "key:F12"],
		&"photo_freeze": ["Pause / resume world", "key:Space"],
		&"photo_detach": ["Follow character / fly free", "key:X"],
		&"photo_teleport": ["Teleport to current location", "key:T"],
		&"photo_reset": ["Reset view", "key:R"],
	}},
	"map_editor": {"title": "Map editor", "actions": {
		&"map_paint": ["Paint", "mouse:1"],
		&"map_pan": ["Rotate / move map (hold)", "mouse:2", "mouse:3"],
		&"map_zoom_in": ["Zoom in", "mouse:4"],
		&"map_zoom_out": ["Zoom out", "mouse:5"],
		&"brush_smaller": ["Smaller brush", "key:BracketLeft"],
		&"brush_larger": ["Larger brush", "key:BracketRight"],
	}},
	"world_map": {"title": "Map", "actions": {
		&"map_drag": ["Pan map (hold)", "mouse:1", "mouse:3"],
		&"map_menu": ["Waypoint menu", "mouse:2"],
	}},
	"vehicles": {"title": "Vehicles", "note": "Servos and hinges that no logic drives are used like anything else within reach.", "actions": {
		&"return_vehicle": ["Return the vehicle you look at to the workbench", "key:R"],
		&"clear_vehicle": ["Clear the vehicle you look at", "key:Backspace"],
	}},
	"chat": {"title": "Chat", "note": "While typing: Enter sends, Tab goes to the next tab, Esc closes.", "actions": {
		&"chat_open": ["Type in chat", "key:Enter"],
		&"voice_talk": ["Talk to players nearby (hold)", "key:T"],
	}},
	"vehicle_controls": {"title": "Vehicle controls", "note": "In a driver's seat, the movement keys drive: Forward is the throttle, Back brakes and then reverses, Left and Right steer. Knobs and sliders turn while you look at them.", "actions": {
		&"handbrake": ["Handbrake (hold)", "key:Space"],
		&"shift_up": ["Shift up (where the seat's gear is linked)", "key:Shift@left"],
		&"shift_down": ["Shift down (where the seat's gear is linked)", "key:Ctrl@left"],
		&"leave_seat": ["Leave the seat", "key:F"],
		&"vehicle_increase": ["Increase (hold to keep turning)", "mouse:1"],
		&"vehicle_decrease": ["Decrease (hold to keep turning)", "mouse:2"],
	}},
}

## Groups that are in use at the same time. "general" and "editing" apply everywhere.
const _EVERYWHERE: Array[String] = ["general", "editing"]
const _TOGETHER: Array[Array] = [["movement", "camera", "interaction", "vehicles", "chat"]]

const _MODIFIERS: Array[String] = ["ctrl", "shift", "alt", "meta"]
const _MODIFIER_KEYS: Array[int] = [KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META]
const _MOUSE_NAMES: Array[String] = ["", "LMB", "RMB", "MMB", "Wheel up", "Wheel down",
	"Wheel left", "Wheel right", "Mouse 4", "Mouse 5"]


static func action_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for group: String in GROUPS:
		out.append_array(GROUPS[group].actions.keys())
	return out


static func group_of(action: StringName) -> String:
	for group: String in GROUPS:
		if GROUPS[group].actions.has(action):
			return group
	return ""


static func label_of(action: StringName) -> String:
	var group := group_of(action)
	return "" if group.is_empty() else str(GROUPS[group].actions[action][0])


## SLOTS bindings, empty boxes included.
static func defaults_for(action: StringName) -> Array:
	var entry: Array = GROUPS[group_of(action)].actions[action]
	var out: Array = []
	for i in SLOTS:
		out.append(_normalized(entry[i + 1]) if i + 1 < entry.size() else "")
	return out


## Makes `bindings` (text) the action's input events. Unreadable ones are skipped.
static func apply(action: StringName, bindings: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	InputMap.action_erase_events(action)
	for binding: Variant in bindings:
		var event := to_event(str(binding))
		if event:
			InputMap.action_add_event(action, event)


# ------------------------------------------------------------------ reading input

## True if `event` presses this action. When several bindings fit, only the one with the most
## modifiers counts: Ctrl+Shift+Z redoes without also undoing, yet holding Shift to sprint
## doesn't block other keys.
static func triggered(event: InputEvent, action: StringName, allow_echo := false) -> bool:
	if not event.is_action_pressed(action, allow_echo):
		return false
	var own := _modifiers_matched(event, action)
	for other in action_ids():
		if other != action and _overlap(group_of(action), group_of(other)) and _modifiers_matched(event, other) > own:
			return false
	return true


## Takes a key press for those of `actions` that the player pressed on and off.
static func feed(event: InputEvent, actions: Array[StringName]) -> void:
	for action in actions:
		if toggles.get(action, false) and event.is_action_pressed(action):
			_on[action] = not _on.get(action, false)


## Whether a control that is held down counts as held.
static func held(action: StringName) -> bool:
	return _on.get(action, false) if toggles.get(action, false) else Input.is_action_pressed(action)


static func let_go(actions: Array[StringName]) -> void:
	for action in actions:
		_on.erase(action)


static func is_escape(event: InputEvent) -> bool:
	return event.is_action_pressed(&"ui_cancel")


## Most modifiers among the action's bindings that fit the event, or -1 if none does.
static func _modifiers_matched(event: InputEvent, action: StringName) -> int:
	var best := -1
	for bound in InputMap.action_get_events(action):
		if bound.is_match(event, false) and _has_modifiers(event, bound):   # (the binding first: it says by which code it matches)
			best = maxi(best, _modifier_count(bound))
	return best


static func _has_modifiers(event: InputEvent, bound: InputEvent) -> bool:
	var e := event as InputEventWithModifiers
	var b := bound as InputEventWithModifiers
	return e != null and b != null and (e.get_modifiers_mask() & b.get_modifiers_mask()) == b.get_modifiers_mask()


static func _modifier_count(event: InputEvent) -> int:
	var e := event as InputEventWithModifiers
	return int(e.ctrl_pressed) + int(e.shift_pressed) + int(e.alt_pressed) + int(e.meta_pressed)


# ------------------------------------------------------------------ bindings as text

static func to_event(binding: String) -> InputEvent:
	var parts := binding.split("+")
	var last := parts[parts.size() - 1]
	var event: InputEventWithModifiers
	if last.begins_with("key:"):
		var key := InputEventKey.new()
		var name := last.trim_prefix("key:")
		# "@left" / "@right": only that one of the two (Shift, Ctrl, Alt); without: either.
		if name.ends_with("@left") or name.ends_with("@right"):
			key.location = KEY_LOCATION_LEFT if name.ends_with("@left") else KEY_LOCATION_RIGHT
			name = name.get_slice("@", 0)
		key.physical_keycode = _key_code(name)
		if key.physical_keycode == KEY_NONE:
			return null
		event = key
	elif last.begins_with("mouse:"):
		var button := InputEventMouseButton.new()
		button.button_index = last.trim_prefix("mouse:").to_int() as MouseButton
		if button.button_index <= 0:
			return null
		event = button
	else:
		return null
	event.ctrl_pressed = parts.has("ctrl")
	event.shift_pressed = parts.has("shift")
	event.alt_pressed = parts.has("alt")
	event.meta_pressed = parts.has("meta")
	return event


## The binding for a pressed key or mouse button, or "" if the event can't be bound.
static func from_event(event: InputEvent) -> String:
	var code := ""
	var held := event as InputEventWithModifiers
	if event is InputEventKey:
		var physical: int = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
		if physical in [KEY_NONE, KEY_ESCAPE]:
			return ""
		code = "key:%d" % physical
		if physical in _MODIFIER_KEYS:   # a modifier by itself, the left or right one if it says
			var location: KeyLocation = (event as InputEventKey).location
			return code + ("@left" if location == KEY_LOCATION_LEFT else "@right" if location == KEY_LOCATION_RIGHT else "")
	elif event is InputEventMouseButton:
		code = "mouse:%d" % event.button_index
	else:
		return ""
	var pressed := [held.ctrl_pressed, held.shift_pressed, held.alt_pressed, held.meta_pressed]
	var out := ""
	for i in _MODIFIERS.size():
		if pressed[i]:
			out += _MODIFIERS[i] + "+"
	return out + code


static func is_modifier_key(event: InputEvent) -> bool:
	return event is InputEventKey and (event.physical_keycode in _MODIFIER_KEYS or event.keycode in _MODIFIER_KEYS)


## How a binding reads on screen, e.g. "Ctrl+Shift+Z".
static func binding_text(binding: String) -> String:
	var event := to_event(binding)
	if event == null:
		return ""
	var out := ""
	for modifier in _MODIFIERS:
		if binding.split("+").has(modifier):
			out += ("Win" if modifier == "meta" else modifier.capitalize()) + "+"
	if event is InputEventMouseButton:
		var index := int(event.button_index)
		return out + (_MOUSE_NAMES[index] if index < _MOUSE_NAMES.size() else "Mouse %d" % index)
	var code: Key = (event as InputEventKey).physical_keycode
	var side: String = {KEY_LOCATION_LEFT: "Left ", KEY_LOCATION_RIGHT: "Right "}.get((event as InputEventKey).location, "")
	if DisplayServer.get_name() != "headless":   # what is printed on this keyboard
		var label := DisplayServer.keyboard_get_label_from_physical(code)
		if label != KEY_NONE:
			code = label
	return out + side + {KEY_BRACKETLEFT: "[", KEY_BRACKETRIGHT: "]"}.get(code, OS.get_keycode_string(code))


## The action's first binding (or all of them) as text, for hints. "Unbound" if it has none.
static func text(action: StringName, all := false) -> String:
	var names: PackedStringArray = []
	for event in InputMap.action_get_events(action):
		names.append(binding_text(from_event(event)))
	if names.is_empty():
		return "Unbound"
	return " / ".join(names) if all else names[0]


## Other actions that would react to the same binding at the same time.
## `bindings_of` gives an action's current bindings: Callable(StringName) -> Array.
static func conflicts(action: StringName, binding: String, bindings_of: Callable) -> Array[StringName]:
	var out: Array[StringName] = []
	for other in action_ids():
		if other == action or not _overlap(group_of(action), group_of(other)):
			continue
		if binding in bindings_of.call(other):
			out.append(other)
	return out


static func _overlap(a: String, b: String) -> bool:
	if a == b or a in _EVERYWHERE or b in _EVERYWHERE:
		return true
	for together in _TOGETHER:
		if a in together and b in together:
			return true
	return false


## "key:Z" (readable, for the table above) -> "key:90" (as saved).
static func _normalized(binding: String) -> String:
	var event := to_event(binding)
	return from_event(event) if event else ""


static func _key_code(name: String) -> Key:
	return name.to_int() as Key if name.is_valid_int() and name.length() > 1 else OS.find_keycode_from_string(name)
