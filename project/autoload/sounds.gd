extends Node
## The game's sounds (autoload "Sounds"). They are computed when the game starts (UnpSounds; about a
## second of work, on other threads), so there are no sound files. Until one is ready it is silent.
##
##   Sounds.interface("ui_click")   plays one of the interface
##   Sounds.stream("step_snow_soft") one of its variants, for a player in the world (WorldSounds)
##
## Every button, switch, slider, tab and list clicks by itself, wherever it is: they are found as
## they enter the scene tree. The vehicle editor is silent (`hushed`).

const LEAST_APART := 0.045       # s between two ticks of a slider
const NOTICE_APART := 0.6        # s between two notices
const TOGETHER := 6              # interface sounds at once
const THREADS := 2               # that compute them: the rest of the computer is needed for loading

## Nothing of the interface is heard, e.g. in the vehicle editor (WorldSounds).
var hushed := false

var _streams := {}               # name -> Array[AudioStreamWAV]
var _last := {}                  # name -> the variant played last
var _names := PackedStringArray()
var _job := -1
var _leaving := false            # the game closes: the rest needn't be computed
var _lock := Mutex.new()
var _made: Array = []            # [name, streams] from the other threads, not yet taken
var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _heard_at := {}              # name -> when it was last played, s


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS   # menus click while the world is paused
	_add_effects()
	for i in TOGETHER:
		var player := AudioStreamPlayer.new()
		player.bus = &"UI"
		add_child(player)
		_players.append(player)
	get_tree().node_added.connect(_on_node_added)
	if DedicatedServer.is_one():
		set_process(false)   # nobody hears it
		return
	_names = UnpSounds.get_names()
	_names.reverse()   # the interface's first: they are needed first
	_job = WorkerThreadPool.add_group_task(_make, _names.size(), THREADS, false, "Compute sounds")


func _exit_tree() -> void:
	_leaving = true
	if _job >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_job)
		_job = -1


func _make(index: int) -> void:
	if _leaving:
		return
	var name := _names[index]
	var streams: Array[AudioStreamWAV] = []
	for variant in UnpSounds.get_variants(name):
		streams.append(UnpSounds.make(name, variant))
	_lock.lock()
	_made.append([name, streams])
	_lock.unlock()


func _process(_delta: float) -> void:
	_lock.lock()
	var made := _made
	_made = []
	_lock.unlock()
	for one: Array in made:
		_streams[one[0]] = one[1]
	if _job >= 0 and is_ready_to_play():
		WorkerThreadPool.wait_for_group_task_completion(_job)
		_job = -1
		set_process(false)


## Whether all of them have been computed.
func is_ready_to_play() -> bool:
	return not _names.is_empty() and _streams.size() == _names.size()


## One of a sound's variants, never the same twice running; null while it isn't ready.
func stream(name: String) -> AudioStreamWAV:
	var all: Array = _streams.get(name, [])
	if all.is_empty():
		return null
	var pick := 0
	if all.size() > 1:
		pick = randi() % (all.size() - 1)
		if pick >= int(_last.get(name, -1)) and _last.has(name):
			pick += 1
		_last[name] = pick
	return all[pick]


## Plays a sound of the interface.
func interface(name: String, apart := 0.02) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if hushed or now - float(_heard_at.get(name, -INF)) < apart:
		return
	var sound := stream(name)
	if sound == null:
		return
	_heard_at[name] = now
	var player := _players[_next]
	_next = (_next + 1) % _players.size()
	player.stream = sound
	player.volume_db = SoundBook.of(name)[SoundBook.DB]
	player.pitch_scale = randf_range(0.985, 1.015)
	player.play()


## Something is said on the screen (Hud.show_toast()).
func notice() -> void:
	interface("ui_notice", NOTICE_APART)


# ------------------------------------------------------------------ the volumes' effects

const MUFFLED := 0               # places of the effects on their buses
const ROOM := 1

## Effects of the buses: a filter for walls and water on those that are heard in the world
## (set_muffled()), the echo of a room (set_room()), and a limit on everything, so that thunder over
## a storm at sea never crackles.
func _add_effects() -> void:
	for bus: StringName in [&"Outside", &"Environment", &"Vehicles", &"SFX"]:
		var filter := AudioEffectLowPassFilter.new()
		filter.db = AudioEffectFilter.FILTER_12DB
		filter.resonance = 0.4
		var index := AudioServer.get_bus_index(bus)
		AudioServer.add_bus_effect(index, filter, MUFFLED)
		AudioServer.set_bus_effect_enabled(index, MUFFLED, false)
		if bus == &"Vehicles" or bus == &"SFX":
			var echo := AudioEffectReverb.new()
			echo.dry = 1.0
			echo.wet = 0.0
			echo.hipass = 0.25
			AudioServer.add_bus_effect(index, echo, ROOM)
			AudioServer.set_bus_effect_enabled(index, ROOM, false)
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -0.8
	limiter.release = 0.25
	AudioServer.add_bus_effect(0, limiter)


## Lets only what is lower than `hertz` through on a bus; 20,000 and more: everything.
func set_muffled(bus: StringName, hertz: float) -> void:
	var index := AudioServer.get_bus_index(bus)
	(AudioServer.get_bus_effect(index, MUFFLED) as AudioEffectFilter).cutoff_hz = clampf(hertz, 60.0, 20000.0)
	AudioServer.set_bus_effect_enabled(index, MUFFLED, hertz < 19000.0)


## The echo of the room one is in: `share` 0 (outdoors) to 1, `size` 0 (a cabin) to 1 (a cave).
func set_room(share: float, size: float) -> void:
	for bus: StringName in [&"Vehicles", &"SFX"]:
		var index := AudioServer.get_bus_index(bus)
		var echo := AudioServer.get_bus_effect(index, ROOM) as AudioEffectReverb
		echo.wet = 0.22 * share
		echo.room_size = lerpf(0.12, 0.85, size)
		echo.damping = lerpf(0.75, 0.4, size)
		AudioServer.set_bus_effect_enabled(index, ROOM, share > 0.02)


## Everything open again, for the menus.
func clear_effects() -> void:
	for bus: StringName in [&"Outside", &"Environment", &"Vehicles", &"SFX"]:
		set_muffled(bus, 20000.0)
	set_room(0.0, 0.0)
	hushed = false


# ------------------------------------------------------------------ what clicks

func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		var button := node as BaseButton
		button.pressed.connect(_on_pressed.bind(button))
	elif node is PopupMenu:
		(node as PopupMenu).id_pressed.connect(func(_id: int) -> void: interface("ui_click"))
	elif node is Range and not (node is ScrollBar or node is ProgressBar):
		(node as Range).value_changed.connect(_on_slid.bind(node))
	elif node is TabBar:
		(node as TabBar).tab_clicked.connect(func(_tab: int) -> void: interface("ui_click"))
	elif node is ItemList:
		(node as ItemList).item_clicked.connect(func(_i: int, _at: Vector2, _button: int) -> void: interface("ui_click"))
	elif node is Tree:
		(node as Tree).item_mouse_selected.connect(func(_at: Vector2, _button: int) -> void: interface("ui_click"))


## Said afterwards: by then a button that asks first has asked (and it may be gone).
func _on_pressed(button: BaseButton) -> void:
	var kind := "ui_click"
	if button is CheckButton or button is CheckBox:
		kind = "ui_on" if button.button_pressed else "ui_off"
	_click.call_deferred(button.get_instance_id(), kind)


func _click(button: int, kind: String) -> void:
	var asked := instance_from_id(button) as UiButton
	interface("ui_warn" if asked != null and asked.is_armed() else kind)


## Only when somebody moves it, not when the game sets it.
func _on_slid(_value: float, slider: Range) -> void:
	var held := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and slider.get_global_rect().grow(24.0).has_point(slider.get_global_mouse_position())
	if slider.is_visible_in_tree() and (held or slider.has_focus()):
		interface("ui_tick", LEAST_APART)
