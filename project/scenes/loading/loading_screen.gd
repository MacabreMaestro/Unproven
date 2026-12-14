extends Node3D
## Loading screen: small spinning sphere on the UI background colour while Game.loading_target
## loads on a background thread. Shows for at least MIN_SECONDS so it never just flickers.

const MIN_SECONDS := 0.8

var _target := ""
var _elapsed := 0.0
var _done := false

@onready var _status: Label = %Status


func _ready() -> void:
	_target = Game.loading_target
	if _target.is_empty():
		push_error("Loading screen opened without Game.loading_target.")
		Game.goto_main_menu()
		return
	var err := ResourceLoader.load_threaded_request(_target, "PackedScene", true)
	if err != OK:
		push_error("Couldn't start loading %s (error %d)" % [_target, err])
		Game.goto_main_menu()
		_done = true


func _process(delta: float) -> void:
	if _done or _target.is_empty():
		return
	_elapsed += delta
	var progress: Array = []
	var status := ResourceLoader.load_threaded_get_status(_target, progress)
	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_status.text = "Loading  %d%%" % roundi(float(progress[0]) * 100.0)
		ResourceLoader.THREAD_LOAD_LOADED:
			_status.text = "Loading  100%"
			if _elapsed >= MIN_SECONDS and not Game.is_transitioning():
				_done = true
				Game.finish_loading(ResourceLoader.load_threaded_get(_target) as PackedScene)
		_:
			_done = true
			push_error("Loading %s failed (status %d)" % [_target, status])
			Game.goto_main_menu()
