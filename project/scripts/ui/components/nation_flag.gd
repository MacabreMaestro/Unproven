class_name NationFlag
extends Control
## Draws a nation's flag (NationBook), three wide and two high, as large as fits.
##
## `flag`: { pattern, colors [first, second, third], emblem, ink (its color) }
##   bands    three lying stripes, the middle one wider    pales   three standing ones
##   halves   first over second                            hoist   a stripe of the second at the pole
##   chevron  a triangle of the first at the pole          bend    a slanting stripe of the second
##   border   first, framed in the second                  field   all of it the first

var flag := {}:
	set(value):
		flag = value
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	if flag.is_empty():
		return
	var height := minf(size.y, size.x / 1.5)
	var all := Rect2((size - Vector2(height * 1.5, height)) * 0.5, Vector2(height * 1.5, height))
	var a: Color = flag.colors[0]
	var b: Color = flag.colors[1]
	var c: Color = flag.colors[2]
	var middle := all.get_center()
	var reach := height * 0.24   # of the emblem
	draw_rect(all, a)
	match str(flag.pattern):
		"bands":
			draw_rect(_part(all, 0.0, 0.25, 1.0, 0.5), b)
			draw_rect(_part(all, 0.0, 0.75, 1.0, 0.25), c)
			reach = height * 0.2
		"pales":
			draw_rect(_part(all, 0.28, 0.0, 0.44, 1.0), b)
			draw_rect(_part(all, 0.72, 0.0, 0.28, 1.0), c)
		"halves":
			draw_rect(_part(all, 0.0, 0.5, 1.0, 0.5), c if c != a else b)
		"hoist":
			draw_rect(_part(all, 0.0, 0.0, 0.2, 1.0), b)
			middle.x += all.size.x * 0.1
		"chevron":
			draw_rect(_part(all, 0.0, 0.0, 1.0, 0.5), b)
			draw_rect(_part(all, 0.0, 0.5, 1.0, 0.5), c)
			draw_colored_polygon(PackedVector2Array([all.position, all.position + Vector2(all.size.x * 0.58, height * 0.5), all.position + Vector2(0.0, height)]), a)
			middle.x = all.position.x + all.size.x * 0.19
			reach = height * 0.17
		"bend":
			draw_colored_polygon(PackedVector2Array([all.position + Vector2(0.0, height), all.position + Vector2(0.0, height * 0.72),
				all.position + Vector2(all.size.x * 0.81, 0.0), all.position + Vector2(all.size.x, 0.0), all.position + Vector2(all.size.x, height * 0.28), all.position + Vector2(all.size.x * 0.19, height)]), b)
			middle = all.position + Vector2(all.size.x * 0.2, height * 0.28)
			reach = height * 0.17
		"border":
			draw_rect(all, b)
			draw_rect(all.grow(-height * 0.09), a)
	_draw_emblem(str(flag.emblem), middle, reach, flag.ink)
	draw_rect(all, Color(0, 0, 0, 0.45), false, 1.0)


static func _part(of: Rect2, x: float, y: float, w: float, h: float) -> Rect2:
	return Rect2(of.position + of.size * Vector2(x, y), of.size * Vector2(w, h))


## Points given as shares of `r` around `at`.
func _shape(at: Vector2, r: float, points: Array[Vector2], color: Color) -> void:
	var out := PackedVector2Array()
	for point in points:
		out.append(at + point * r)
	draw_colored_polygon(out, color)


func _star(at: Vector2, r: float, tips: int, inner: float, color: Color) -> void:
	var points: Array[Vector2] = []
	for i in tips * 2:
		points.append(Vector2.UP.rotated(PI * i / tips) * (1.0 if i % 2 == 0 else inner))
	_shape(at, r, points, color)


func _draw_emblem(emblem: String, at: Vector2, r: float, ink: Color) -> void:
	match emblem:
		"star":
			_star(at, r, 6, 0.5, ink)
		"compass":
			_star(at, r * 0.72, 4, 0.3, Color(ink, 0.75))
			_star(at, r * 1.05, 4, 0.22, ink)
			draw_arc(at, r * 0.98, 0.0, TAU, 48, ink, r * 0.09, true)
		"gear":
			for i in 8:
				var way := Vector2.RIGHT.rotated(TAU * i / 8.0)
				draw_line(at + way * r * 0.6, at + way * r, ink, r * 0.3)
			draw_arc(at, r * 0.58, 0.0, TAU, 48, ink, r * 0.34, true)
		"mountain":
			_shape(at, r, [Vector2(-1.15, 0.75), Vector2(-0.25, -0.85), Vector2(0.18, -0.1), Vector2(0.45, -0.5), Vector2(1.15, 0.75)], ink)
		"tree":
			_shape(at, r, [Vector2(0.0, -1.0), Vector2(0.45, -0.3), Vector2(0.22, -0.3), Vector2(0.65, 0.3), Vector2(0.14, 0.3), Vector2(0.14, 1.0),
				Vector2(-0.14, 1.0), Vector2(-0.14, 0.3), Vector2(-0.65, 0.3), Vector2(-0.22, -0.3), Vector2(-0.45, -0.3)], ink)
		"tower":
			_shape(at, r, [Vector2(-0.7, -1.0), Vector2(-0.35, -1.0), Vector2(-0.35, -0.7), Vector2(-0.17, -0.7), Vector2(-0.17, -1.0), Vector2(0.17, -1.0), Vector2(0.17, -0.7),
				Vector2(0.35, -0.7), Vector2(0.35, -1.0), Vector2(0.7, -1.0), Vector2(0.7, -0.35), Vector2(0.48, -0.2), Vector2(0.48, 0.7), Vector2(0.75, 1.0),
				Vector2(-0.75, 1.0), Vector2(-0.48, 0.7), Vector2(-0.48, -0.2), Vector2(-0.7, -0.35)], ink)
		"waves":
			for row in 3:
				var line := PackedVector2Array()
				for i in 25:
					var x := lerpf(-1.2, 1.2, i / 24.0)
					line.append(at + Vector2(x, (row - 1) * 0.6 + 0.17 * sin(x * PI * 1.67)) * r)
				draw_polyline(line, ink, r * 0.2, true)
		"anchor":
			draw_arc(at + Vector2(0.0, -0.78) * r, r * 0.2, 0.0, TAU, 24, ink, r * 0.14, true)
			draw_line(at + Vector2(0.0, -0.6) * r, at + Vector2(0.0, 0.95) * r, ink, r * 0.18)
			draw_line(at + Vector2(-0.45, -0.3) * r, at + Vector2(0.45, -0.3) * r, ink, r * 0.18)
			draw_arc(at + Vector2(0.0, 0.15) * r, r * 0.76, 0.12 * PI, 0.88 * PI, 32, ink, r * 0.2, true)
		"diamond":
			_shape(at, r, [Vector2(0.0, -1.0), Vector2(0.75, 0.0), Vector2(0.0, 1.0), Vector2(-0.75, 0.0)], ink)
		"ring":
			draw_arc(at, r * 0.78, 0.0, TAU, 48, ink, r * 0.22, true)
			_star(at, r * 0.5, 4, 0.4, ink)
