class_name UiBackground
extends ColorRect
## Full-screen background in the palette's background colour. Follows palette changes.


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	color = UI.palette.background
	UI.palette_changed.connect(func(p: UiPalette) -> void: color = p.background)
