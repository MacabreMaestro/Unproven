class_name ProcessorPicture
extends Control
## A saved processor seen from above, as the part looks: its foot, its dark chip with its name across
## the top (in rows as ControlLook writes it), and a pin for each of its inputs. For the save and
## load page and the Processors tab of the parts.

const FOOT := Color(0.36, 0.38, 0.42)
const CHIP := Color(0.13, 0.14, 0.16)
const PIN := Color(0.02, 0.02, 0.025)
const LETTERS := Color(0.93, 0.94, 0.96)

var size_id := &"processor"
var title := ""
var pins := 0


func _init(side := 84.0) -> void:
	custom_minimum_size = Vector2.ONE * side
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func show_processor(id: StringName, text: String, inputs: int) -> void:
	size_id = id if LogicKeys.is_processor(id) else &"processor"
	title = text
	pins = inputs
	queue_redraw()


func _draw() -> void:
	var cells := Vector2(2, 2) if size_id == &"processor_2x2" else (Vector2(2, 1) if size_id == &"processor_1x2" else Vector2(1, 1))
	var unit := minf(size.x / 2.0, size.y / 2.0) * 0.96
	var foot := Rect2((size - cells * unit) * 0.5, cells * unit)
	draw_rect(foot, FOOT)
	var chip := foot.grow(-unit * 0.1)
	draw_rect(chip, CHIP)
	# The pins, shared out round the sides from the front (the bottom here) as on the part.
	var room := [int(cells.x) * PartVisuals.PINS_EACH, int(cells.y) * PartVisuals.PINS_EACH]
	var counts := [0, 0, 0, 0]   # bottom, top, right, left
	var left := mini(pins, (room[0] + room[1]) * 2)
	var turn := 0
	while left > 0:
		var side: int = turn % 4
		if counts[side] < room[side / 2]:
			counts[side] += 1
			left -= 1
		turn += 1
	var pin := unit * 0.07
	for side in 4:
		var along := chip.size.x if side < 2 else chip.size.y
		for i in counts[side]:
			var t: float = (i + 0.5) / counts[side]
			var at: Vector2
			match side:
				0: at = Vector2(chip.position.x + along * t, chip.end.y)
				1: at = Vector2(chip.position.x + along * t, chip.position.y)
				2: at = Vector2(chip.end.x, chip.position.y + along * t)
				_: at = Vector2(chip.position.x, chip.position.y + along * t)
			draw_rect(Rect2(at - Vector2.ONE * pin * 0.5, Vector2.ONE * pin), PIN)
	# The name, in letters of one size for its size.
	var room_of := ControlLook.name_room(Vector3i(int(cells.x), 1, int(cells.y)))
	var text := title.strip_edges().substr(0, room_of.x * room_of.y)
	if text.is_empty():
		return
	var rows := ControlLook.two_rows(text, room_of.x).split("\n") if text.length() > room_of.x else PackedStringArray([text])
	var font := get_theme_default_font()
	var wide := font.get_string_size("W".repeat(room_of.x), HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x
	var font_size := maxi(6, int(32.0 * chip.size.x * 0.82 / maxf(wide, 1.0)))
	var height := font.get_height(font_size)
	var top := chip.get_center().y - height * rows.size() * 0.5 + font.get_ascent(font_size)
	for i in rows.size():
		draw_string(font, Vector2(chip.position.x, top + height * i), rows[i], HORIZONTAL_ALIGNMENT_CENTER, chip.size.x, font_size, LETTERS)
