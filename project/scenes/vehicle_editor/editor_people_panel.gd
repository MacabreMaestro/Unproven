class_name EditorPeoplePanel
extends PanelContainer
## Building together (SharedBuild), beside the button with the people: who can be invited, who is
## there, whether they may build. At somebody else's vehicle: whose it is and the way out.

var sharing: SharedBuild

var _heading := Label.new()
var _text := Label.new()
var _unlock := CheckButton.new()
var _people := VBoxContainer.new()
var _leave := UiButton.new()


func _init() -> void:
	theme_type_variation = &"TextBlock"
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(430, 0)
	column.add_theme_constant_override(&"separation", 12)
	add_child(column)
	column.add_child(_heading)
	_text.theme_type_variation = &"Body"
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size.x = 430
	column.add_child(_text)
	_unlock.text = "Others may build"
	_unlock.tooltip_text = "On: those you invited can change this vehicle, save a copy and spawn it.\nOff: they can only watch. Another vehicle is always locked at first."
	_unlock.focus_mode = Control.FOCUS_NONE
	_unlock.toggled.connect(func(on: bool) -> void: sharing.set_unlocked(on))
	column.add_child(_unlock)
	_people.add_theme_constant_override(&"separation", 8)
	column.add_child(_people)
	_leave.theme_type_variation = &"SmallButton"
	_leave.focus_mode = Control.FOCUS_NONE
	_leave.text = "Leave for good"
	_leave.activated.connect(func() -> void: sharing.leave())
	column.add_child(_leave)


func _process(_delta: float) -> void:
	if visible and Engine.get_process_frames() % 60 == 0:   # "Said no" wears off
		refresh()


func refresh() -> void:
	var online := sharing != null and sharing.is_possible()
	var visiting := online and sharing.is_visiting()
	for row in _people.get_children():
		_people.remove_child(row)
		row.queue_free()
	_unlock.visible = online and not visiting
	_leave.visible = visiting
	_heading.text = "Build together"
	if not online:
		_text.text = "Open this world to others first (Esc → Multiplayer). Then you can invite them to this vehicle."
		return
	if visiting:
		_heading.text = sharing.visit.title
		_text.text = "%s's vehicle. %s" % [Net.member_name(sharing.visit.host),
			"You can change it, save a copy and spawn it." if sharing.visit.unlocked else "You can watch. They haven't unlocked it for building."]
		for who in sharing.companions():
			_add_row(who, "Here", "", Callable())
		return
	_unlock.set_pressed_no_signal(sharing.unlocked)
	var others := Net.others()
	_text.text = "Nobody else is in this world." if others.is_empty() else "Players at a workbench can be invited to build along."
	for who in others:
		if sharing.guests.has(who):
			var state: String = sharing.guests[who].state
			_add_row(who, {"invited": "Invited", "here": "Here", "away": "Away, can come back"}[state], "Remove", sharing.remove.bind(who))
		else:
			var problem := sharing.why_not_invite(who)
			_add_row(who, problem, "Invite" if problem.is_empty() else "", sharing.invite.bind(who))


func _add_row(who: int, state: String, button: String, action: Callable) -> void:
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 40
	row.add_theme_constant_override(&"separation", 10)
	var title := Label.new()
	title.theme_type_variation = &"Body"
	title.text = Net.member_name(who)
	title.add_theme_color_override(&"font_color", Net.color_of(who).lightened(0.35))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(title)
	var how := Label.new()
	how.theme_type_variation = &"Caption"
	how.text = state
	row.add_child(how)
	if not button.is_empty():
		var press := UiButton.new()
		press.theme_type_variation = &"SmallButton"
		press.focus_mode = Control.FOCUS_NONE
		press.text = button
		press.activated.connect(action)
		row.add_child(press)
	_people.add_child(row)
