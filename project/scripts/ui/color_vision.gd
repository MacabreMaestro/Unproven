class_name ColorVision
extends RefCounted
## The colours that mean something: green for positive (right, clockwise, up), red for negative
## (left, counter-clockwise, down), and those of the axes. Settings "interface", "color_vision":
##
##   standard   red and green
##   swapped    green and red the other way round
##   contrast   orange and blue, which also those who tell red and green apart badly can
##
## Whatever draws them asks here, so the setting holds everywhere.

const GREEN := Color(0.3, 0.85, 0.35)
const RED := Color(0.95, 0.25, 0.25)
const BLUE := Color(0.3, 0.55, 1.0)
const ORANGE := Color(1.0, 0.62, 0.12)
const SKY := Color(0.35, 0.75, 1.0)
const VIOLET := Color(0.7, 0.45, 1.0)
const CHOICES := {"standard": "Standard (red and green)", "swapped": "Red and green swapped", "contrast": "Orange and blue (higher contrast)"}


static func _mode() -> String:
	var said := str(Settings.get_value("interface", "color_vision"))
	return said if CHOICES.has(said) else "standard"


## Right, clockwise, up, more.
static func positive() -> Color:
	match _mode():
		"swapped": return RED
		"contrast": return SKY
	return GREEN


## Left, counter-clockwise, down, less.
static func negative() -> Color:
	match _mode():
		"swapped": return GREEN
		"contrast": return ORANGE
	return RED


## The menus' colour for what went well, as the palette has it (`own`) or as the setting wants it.
static func good(own: Color) -> Color:
	match _mode():
		"swapped": return RED if own.g > own.r else own
		"contrast": return SKY
	return own


## The menus' colour for warnings and what went wrong.
static func bad(own: Color) -> Color:
	match _mode():
		"swapped": return GREEN if own.r > own.g else own
		"contrast": return ORANGE
	return own


## x, y and z.
static func axis(which: int) -> Color:
	if _mode() == "contrast":
		return [ORANGE, SKY, VIOLET][which]
	return [negative(), positive(), BLUE][which] if _mode() == "swapped" else [RED, GREEN, BLUE][which]
