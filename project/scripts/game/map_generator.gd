class_name MapGenerator
extends Node
## Keeps a WorldDraft's map up to date on a worker thread. Call update() whenever settings may
## have changed; `map_changed` fires once the draft has its new map. Add it as a child node.

signal started
signal map_changed

var draft: WorldDraft

var _task := -1
var _result: UnpWorldMap


func _init(world_draft: WorldDraft) -> void:
	draft = world_draft


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func is_running() -> bool:
	return _task >= 0


## Generates the draft's map unless it is already right. One at a time: if settings change
## while it runs, it goes again afterwards.
func update() -> void:
	if is_running() or draft.map_is_current():
		return
	if draft.has_painted_map():   # painted maps are only stretched to the new size
		draft.map.set_size_km(draft.config.size_km)
		map_changed.emit()
		return
	_result = UnpWorldMap.new()
	_task = WorkerThreadPool.add_task(_make.bind(_result, WorldConfig.map_settings(draft.config)), false, "Generate world map")
	started.emit()


## Makes sure the draft's map is right before returning (waits if it has to).
func finish() -> void:
	_collect()
	update()
	_collect()


func _process(_delta: float) -> void:
	if is_running() and WorkerThreadPool.is_task_completed(_task):
		_collect()
		if draft.map_is_current():
			map_changed.emit()
		else:
			update()


func _make(map: UnpWorldMap, settings: Dictionary) -> void:
	map.generate(settings)
	map.update_picture()
	map.update_politics_picture()
	map.prepare_painting()


func _collect() -> void:
	if not is_running():
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	draft.replace_map(_result)
	_result = null


func _exit_tree() -> void:
	_collect()   # never leave a worker writing into a map nobody owns
