class_name NameTags
extends Control
## The names of the other players over their heads, drawn flat over the view so they read the same
## in sun, night, fog and under water: white on a dark rounded plate, smaller further away, hidden
## behind the ground and vehicles. Over the name: what they said last in Local chat for a while, or
## three bouncing dots while they type there; next to it a speaker while they talk.
##
## The world can hide all of that (WorldShare "overhead": false). The name of the player under the
## crosshair then still shows below it, like a tip.

const NAME_WITHIN := 120.0         # metres
const SAID_FOR := 8.0              # seconds what they said shows
const LOOK_EVERY := 0.2            # seconds between checks whether something is in the way
const AIM_PIXELS := 60.0           # from the crosshair: the player looked at
const PLATE := Color(0.02, 0.03, 0.05, 0.62)
const SAID_WIDTH := 300.0

var shared: SharedWorld
var physics_world: UnpPhysicsWorld

var _said := {}                    # member -> [text, until (s)]
var _hidden := {}                  # member -> something is in the way
var _look_in := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Someone nearby said something in Local chat.
func say(who: int, text: String) -> void:
	_said[who] = [text, Time.get_ticks_msec() / 1000.0 + SAID_FOR]


static func overhead_allowed() -> bool:
	var world: Variant = Net.world
	return world == null or bool((world.share as Dictionary).get("overhead", true))


func _process(delta: float) -> void:
	_look_in -= delta
	if _look_in <= 0.0:
		_look_in = LOOK_EVERY
		_look()
	queue_redraw()


## Which players something stands in front of.
func _look() -> void:
	_hidden.clear()
	var camera := get_viewport().get_camera_3d()
	if shared == null or physics_world == null or camera == null:
		return
	var eye := camera.global_position
	for who in Net.others():
		var other := shared.get_other(who)
		if other == null or not other.visible:
			continue
		var head := other.head_position()
		if eye.distance_to(head) > NAME_WITHIN:
			continue
		var hit := physics_world.raycast(eye, head)
		_hidden[who] = hit.hit and eye.distance_to(hit.position) < eye.distance_to(head) - 0.6


func _draw() -> void:
	var camera := get_viewport().get_camera_3d()
	if shared == null or camera == null:
		return
	var now := Time.get_ticks_msec() / 1000.0
	var font := get_theme_default_font()
	var overhead := overhead_allowed()
	var centre := size * 0.5
	var aimed := -1
	var aimed_by := AIM_PIXELS
	for who in Net.others():
		var other := shared.get_other(who)
		if other == null or not other.visible or _hidden.get(who, true):
			continue
		var head := other.head_position()
		var distance := camera.global_position.distance_to(head)
		if distance > NAME_WITHIN or camera.is_position_behind(head):
			continue
		var point := camera.unproject_position(head)
		if point.distance_to(centre) < aimed_by:
			aimed = who
			aimed_by = point.distance_to(centre)
		if not overhead:
			continue
		var scale := clampf(remap(distance, 4.0, NAME_WITHIN, 1.0, 0.6), 0.6, 1.0)
		var top := _plate(font, point, other.title, roundi(18 * scale), scale, Color.WHITE, other.talking)
		if other.typing:
			_dots(point - Vector2(0, top + 8 * scale), scale, now)
		elif _said.has(who) and now < float(_said[who][1]):
			var left := float(_said[who][1]) - now
			_said_plate(font, point - Vector2(0, top + 6 * scale), str(_said[who][0]), roundi(16 * scale), clampf(left / 1.0, 0.0, 1.0))
		elif _said.has(who):
			_said.erase(who)
	if shared.voice.is_talking():   # this player: a small sign at the bottom
		_plate(font, Vector2(centre.x, size.y - 70.0), "Talking", 16, 1.0, Color.WHITE, true)
	if not overhead and aimed >= 0:   # the name of who is looked at, below the crosshair, like a tip
		_plate(font, centre + Vector2(0, 64), shared.get_other(aimed).title, 17, 1.0, Color.WHITE, shared.get_other(aimed).talking)


## A name on its plate, its bottom at `point`; returns its height.
func _plate(font: Font, point: Vector2, text: String, font_size: int, scale: float, color: Color, talking: bool) -> float:
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var icon := (font_size * 1.0 + 6.0) if talking else 0.0
	var pad := Vector2(9, 4) * scale
	var box := Rect2(point - Vector2((text_size.x + icon) * 0.5 + pad.x, text_size.y + pad.y * 2.0), Vector2(text_size.x + icon + pad.x * 2.0, text_size.y + pad.y * 2.0))
	draw_style_box(_style(scale), box)
	var base := Vector2(box.position.x + pad.x, box.position.y + pad.y + font.get_ascent(font_size))
	draw_string(font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
	if talking:
		_speaker(Vector2(box.end.x - pad.x - icon * 0.5 + 2.0, box.get_center().y), font_size * 0.5)
	return box.size.y


## What they said, wrapped, over their name.
func _said_plate(font: Font, point: Vector2, text: String, font_size: int, alpha: float) -> void:
	var width := minf(SAID_WIDTH, font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + 1.0)
	var text_size := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, width, font_size, 4)
	var pad := Vector2(10, 5)
	var box := Rect2(point - Vector2(text_size.x * 0.5 + pad.x, text_size.y + pad.y * 2.0), text_size + pad * 2.0)
	var style := _style(1.0)
	style.bg_color.a *= alpha
	draw_style_box(style, box)
	draw_multiline_string(font, box.position + pad + Vector2(0, font.get_ascent(font_size)), text, HORIZONTAL_ALIGNMENT_CENTER, text_size.x, font_size, 4,
		Color(1, 1, 1, alpha))


## Three dots that bounce one after another.
func _dots(point: Vector2, scale: float, now: float) -> void:
	var box := Rect2(point - Vector2(26, 22) * scale, Vector2(52, 22) * scale)
	draw_style_box(_style(scale), box)
	for i in 3:
		var lift := maxf(0.0, sin((now * 2.2 - i * 0.18) * TAU)) * 4.0 * scale
		draw_circle(Vector2(box.position.x + (14 + i * 12) * scale, box.get_center().y + 1.0 * scale - lift), 3.2 * scale, Color.WHITE, true, -1.0, true)


## A small speaker with two waves.
func _speaker(at: Vector2, half: float) -> void:
	var s := half / 7.0
	draw_colored_polygon(PackedVector2Array([at + Vector2(-7, -2.5) * s, at + Vector2(-4, -2.5) * s, at + Vector2(0, -6) * s,
		at + Vector2(0, 6) * s, at + Vector2(-4, 2.5) * s, at + Vector2(-7, 2.5) * s]), Color.WHITE)
	for r: float in [3.5, 6.5]:
		draw_arc(at + Vector2(1.0, 0) * s, r * s, -0.9, 0.9, 8, Color(0.55, 0.85, 1.0), 1.6 * s, true)


func _style(scale: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PLATE
	style.set_corner_radius_all(roundi(8 * scale))
	style.anti_aliasing = true
	return style
