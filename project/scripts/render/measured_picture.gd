class_name MeasuredPicture
extends RefCounted
## A picture of the ground around the camera for shaders to read (how deep the sea is, how far it is
## to the shore), square, `size` pixels of `step` metres. It is measured on a worker thread, and anew
## as the camera moves on; until the new one is there the last one stays.

const MOVED := 0.12   # share of its width the camera may be off its middle

var _measure: Callable   # (x, z, step, size) -> Image, always of the same size and format
var _step: float
var _size: int
var _materials: Array[ShaderMaterial]
var _picture: StringName     # the shaders' uniform for it
var _where: StringName       # and for its place: middle on the flat plane, width
var _texture: ImageTexture
var _at := Vector2(INF, INF)   # its middle, world metres
var _next := Vector2.ZERO
var _job := -1                 # WorkerThreadPool task
var _image: Image              # written by that task


func _init(measure: Callable, step: float, size: int, materials: Array[ShaderMaterial], picture: StringName, where: StringName) -> void:
	_measure = measure
	_step = step
	_size = size
	_materials = materials
	_picture = picture
	_where = where


## Call every frame. `place` in world metres, `origin`: where the scene's origin is. Nothing new is
## measured while it isn't `wanted`.
func follow(place: Vector2, origin: Vector2, wanted: bool) -> void:
	if _job >= 0 and WorkerThreadPool.is_task_completed(_job):
		WorkerThreadPool.wait_for_task_completion(_job)
		_job = -1
		_at = _next
		if _texture == null:
			_texture = ImageTexture.create_from_image(_image)
			for material in _materials:
				material.set_shader_parameter(_picture, _texture)
		else:
			_texture.update(_image)
	var at := place.snappedf(_step)
	if _job < 0 and wanted and (_at.x == INF or at.distance_to(_at) > _size * _step * MOVED):
		_next = at
		_job = WorkerThreadPool.add_task(func() -> void: _image = _measure.call(at.x, at.y, _step, _size), false, "Measure the sea")
	if _at.x != INF:
		for material in _materials:
			material.set_shader_parameter(_where, Vector3(_at.x - origin.x, _at.y - origin.y, _size * _step))


## Waits for the thread: before the world it measures goes.
func finish() -> void:
	if _job >= 0:
		WorkerThreadPool.wait_for_task_completion(_job)
	_job = -1
