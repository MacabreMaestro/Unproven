class_name UiPalette
extends Resource
## The UI color scheme. Every UI color in the game comes from here.
##
## Change the look in code:  UI.set_palette(UiPalette.ember())
## Or by name (saved in settings):  UI.set_palette_by_name("high_contrast")
## Add a scheme: write a static func below and add it to PRESETS.

## Order = order shown in Settings. The first entry is the recommended default.
const PRESETS := ["storm", "ember", "high_contrast"]

## Screen / page background (also the 3D clear color and menu fog tint).
@export var background := Color("1b2232")
## Panels, buttons (normal).
@export var surface := Color(0.07, 0.09, 0.13, 0.86)
## Buttons hovered / focused, selected tabs.
@export var surface_hover := Color(0.12, 0.16, 0.24, 0.94)
## Title block and other "strong" panels.
@export var surface_strong := Color(0.035, 0.045, 0.07, 0.84)
## Default borders.
@export var border := Color(0.35, 0.45, 0.62, 0.9)

@export var text := Color(0.88, 0.92, 0.98)
@export var text_muted := Color(0.62, 0.72, 0.88)
@export var text_disabled := Color(0.42, 0.47, 0.55)

## Primary accent: focus rings, hover bars, underlines.
@export var accent := Color(0.62, 0.78, 1.0)
## Secondary "lightning" accent: title highlight, accent bars.
@export var highlight := Color(1.0, 0.78, 0.33)
## Destructive / confirmation state ("Are you sure?").
@export var danger := Color(0.95, 0.27, 0.27)
@export var success := Color(0.45, 0.85, 0.55)

## Multiplies every font size (accessibility / UI scale).
@export_range(0.75, 1.5, 0.05) var font_scale := 1.0


static func storm() -> UiPalette:
	return UiPalette.new()   # defaults above


static func ember() -> UiPalette:
	var p := UiPalette.new()
	p.background = Color("221a17")
	p.surface = Color(0.12, 0.08, 0.06, 0.86)
	p.surface_hover = Color(0.22, 0.13, 0.08, 0.94)
	p.surface_strong = Color(0.07, 0.045, 0.035, 0.86)
	p.border = Color(0.62, 0.42, 0.3, 0.9)
	p.text = Color(0.98, 0.93, 0.88)
	p.text_muted = Color(0.86, 0.72, 0.6)
	p.accent = Color(1.0, 0.62, 0.35)
	p.highlight = Color(1.0, 0.86, 0.45)
	return p


static func high_contrast() -> UiPalette:
	var p := UiPalette.new()
	p.background = Color(0.02, 0.02, 0.02)
	p.surface = Color(0, 0, 0, 0.95)
	p.surface_hover = Color(0.15, 0.15, 0.15, 1)
	p.surface_strong = Color(0, 0, 0, 0.95)
	p.border = Color(1, 1, 1)
	p.text = Color(1, 1, 1)
	p.text_muted = Color(0.9, 0.9, 0.9)
	p.text_disabled = Color(0.55, 0.55, 0.55)
	p.accent = Color(1, 1, 0)
	p.highlight = Color(0.3, 1, 1)
	return p


static func from_name(palette_name: String) -> UiPalette:
	match palette_name:
		"ember":
			return ember()
		"high_contrast":
			return high_contrast()
		_:
			return storm()


func font(size: int) -> int:
	return roundi(size * font_scale)
