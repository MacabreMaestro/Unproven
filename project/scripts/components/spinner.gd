class_name Spinner
extends Node3D
## Reusable component: spins (and optionally bobs) whatever Node3D it's attached to.
## Used on the main-menu cube. Works on any Node3D subclass (MeshInstance3D, etc.).

@export var axis: Vector3 = Vector3(0.25, 1.0, 0.1)
@export_range(0.0, 720.0, 1.0, "suffix:°/s") var degrees_per_second: float = 28.0
@export_range(0.0, 2.0, 0.01, "suffix:m") var bob_height: float = 0.12
@export_range(0.0, 5.0, 0.01, "suffix:Hz") var bob_frequency: float = 0.35

var _base_y: float = 0.0
var _time: float = 0.0


func _ready() -> void:
	_base_y = position.y


func _process(delta: float) -> void:
	_time += delta
	if axis.length_squared() > 0.0:
		rotate(axis.normalized(), deg_to_rad(degrees_per_second) * delta)
	if bob_height > 0.0:
		position.y = _base_y + sin(_time * TAU * bob_frequency) * bob_height
