class_name LoadingSquare
extends Control
## A small square outline that turns while something loads. It shows only while visible.

const TURN := 2.4   # radians per second

var _angle := 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(44, 44)


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_angle = fmod(_angle + TURN * delta, TAU)
		queue_redraw()


func _draw() -> void:
	var half := minf(size.x, size.y) * 0.32
	var points := PackedVector2Array()
	for i in 5:
		points.append(size * 0.5 + Vector2(half, half).rotated(_angle + i * TAU / 4.0))
	draw_polyline(points, UI.palette.text, 3.0, true)
