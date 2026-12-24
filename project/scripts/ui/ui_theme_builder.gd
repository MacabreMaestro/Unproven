class_name UiThemeBuilder
extends RefCounted
## Builds the complete UI Theme from a UiPalette. Sizes are in the 1920x1080 base
## resolution; the window stretch mode (canvas_items/expand) scales everything.
##
## Type variations (set `theme_type_variation` on a control to use them):
##   Labels:  TitleLabel, Tagline, Heading, Body, Caption
##   Rich:    TitleRich (RichTextLabel for the accent-coloured title)
##   Panels:  TitleBlock, TextBlock
##   Buttons: TabButton (flat), DangerButton

# Base font sizes (before palette.font_scale).
const SIZE_BODY := 22
const SIZE_BUTTON := 28
const SIZE_TAB := 24
const SIZE_HEADING := 46
const SIZE_TITLE := 168
const SIZE_TAGLINE := 32
const SIZE_CAPTION := 15


static func build(p: UiPalette) -> Theme:
	var t := Theme.new()
	var base_font: Font = ThemeDB.fallback_font
	var bold := _variation(base_font, 0.55, 0)
	var title_font := _variation(base_font, 1.1, 3)

	t.default_font = base_font
	t.default_font_size = p.font(SIZE_BODY)

	_labels(t, p, bold)
	_title(t, p, title_font)
	_panels(t, p)
	_buttons(t, p, bold)
	_tabs(t, p, bold)
	_inputs(t, p)
	_popups(t, p)
	return t


# ------------------------------------------------------------------ helpers

static func _variation(font: Font, embolden: float, letter_spacing: int) -> FontVariation:
	var v := FontVariation.new()
	v.base_font = font
	v.variation_embolden = embolden
	v.spacing_glyph = letter_spacing
	return v


## Tips over controls: small, rounded and a little see-through; with `on` false, not drawn at all.
static func set_tooltips(t: Theme, p: UiPalette, on: bool) -> void:
	var panel: StyleBox = _box(Color(p.surface_strong.darkened(0.45), 0.92), Color(p.border, 0.8), Vector4i(1, 1, 1, 1), 8, Vector4(10, 5, 10, 6))
	if not on:
		panel = StyleBoxEmpty.new()
	t.set_stylebox(&"panel", &"TooltipPanel", panel)
	t.set_color(&"font_color", &"TooltipLabel", p.text if on else Color.TRANSPARENT)
	t.set_color(&"font_shadow_color", &"TooltipLabel", Color.TRANSPARENT)
	t.set_font_size(&"font_size", &"TooltipLabel", p.font(16))


static func _box(bg: Color, border_color := Color.TRANSPARENT, border := Vector4i.ZERO,
		radius := 4, margin := Vector4(12, 8, 12, 8)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border_color
	sb.border_width_left = border.x
	sb.border_width_top = border.y
	sb.border_width_right = border.z
	sb.border_width_bottom = border.w
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = margin.x
	sb.content_margin_top = margin.y
	sb.content_margin_right = margin.z
	sb.content_margin_bottom = margin.w
	sb.anti_aliasing = true
	return sb


static func _focus_ring(p: UiPalette, radius := 4) -> StyleBoxFlat:
	var sb := _box(Color.TRANSPARENT, p.accent, Vector4i(2, 2, 2, 2), radius, Vector4.ZERO)
	sb.draw_center = false
	sb.expand_margin_left = 3
	sb.expand_margin_right = 3
	sb.expand_margin_top = 3
	sb.expand_margin_bottom = 3
	return sb


# ------------------------------------------------------------------ sections

static func _labels(t: Theme, p: UiPalette, bold: Font) -> void:
	t.set_color(&"font_color", &"Label", p.text)
	t.set_color(&"font_shadow_color", &"Label", Color(0, 0, 0, 0.0))

	t.set_type_variation(&"Heading", &"Label")
	t.set_font(&"font", &"Heading", bold)
	t.set_font_size(&"font_size", &"Heading", p.font(SIZE_HEADING))
	t.set_color(&"font_color", &"Heading", p.text)

	t.set_type_variation(&"Body", &"Label")
	t.set_font_size(&"font_size", &"Body", p.font(SIZE_BODY))
	t.set_color(&"font_color", &"Body", p.text_muted)

	t.set_type_variation(&"Caption", &"Label")
	t.set_font_size(&"font_size", &"Caption", p.font(SIZE_CAPTION))
	t.set_color(&"font_color", &"Caption", Color(p.text_muted, 0.7))

	t.set_type_variation(&"Tagline", &"Label")
	t.set_font_size(&"font_size", &"Tagline", p.font(SIZE_TAGLINE))
	t.set_color(&"font_color", &"Tagline", p.text_muted)


static func _title(t: Theme, p: UiPalette, title_font: Font) -> void:
	# Plain-label title (fallback) ...
	t.set_type_variation(&"TitleLabel", &"Label")
	t.set_font(&"font", &"TitleLabel", title_font)
	t.set_font_size(&"font_size", &"TitleLabel", p.font(SIZE_TITLE))
	t.set_color(&"font_color", &"TitleLabel", p.text)
	t.set_color(&"font_shadow_color", &"TitleLabel", Color(0, 0, 0, 0.7))
	t.set_constant(&"shadow_offset_x", &"TitleLabel", 4)
	t.set_constant(&"shadow_offset_y", &"TitleLabel", 6)
	# ... and the rich version used by UiTitleBlock (two-tone accent).
	t.set_type_variation(&"TitleRich", &"RichTextLabel")
	t.set_font(&"normal_font", &"TitleRich", title_font)
	t.set_font_size(&"normal_font_size", &"TitleRich", p.font(SIZE_TITLE))
	t.set_color(&"default_color", &"TitleRich", p.text)
	t.set_color(&"font_shadow_color", &"TitleRich", Color(0, 0, 0, 0.7))
	t.set_constant(&"shadow_offset_x", &"TitleRich", 4)
	t.set_constant(&"shadow_offset_y", &"TitleRich", 6)
	t.set_constant(&"shadow_outline_size", &"TitleRich", 6)


static func _panels(t: Theme, p: UiPalette) -> void:
	t.set_stylebox(&"panel", &"PanelContainer", _box(p.surface, Color.TRANSPARENT, Vector4i.ZERO, 4,
			Vector4(16, 12, 16, 12)))

	t.set_type_variation(&"TitleBlock", &"PanelContainer")
	var title_box := _box(p.surface_strong, p.border, Vector4i(0, 1, 0, 3), 6, Vector4(72, 36, 72, 40))
	title_box.shadow_color = Color(0, 0, 0, 0.5)
	title_box.shadow_size = 24
	t.set_stylebox(&"panel", &"TitleBlock", title_box)

	t.set_type_variation(&"TextBlock", &"PanelContainer")
	t.set_stylebox(&"panel", &"TextBlock", _box(p.surface, p.border, Vector4i(3, 0, 0, 0), 4,
			Vector4(28, 20, 28, 22)))


static func _buttons(t: Theme, p: UiPalette, bold: Font) -> void:
	var m := Vector4(28, 12, 28, 12)
	t.set_stylebox(&"normal", &"Button", _box(p.surface, p.border, Vector4i(2, 0, 0, 0), 3, m))
	t.set_stylebox(&"hover", &"Button", _box(p.surface_hover, p.accent, Vector4i(5, 0, 0, 0), 3, m))
	t.set_stylebox(&"pressed", &"Button", _box(p.surface_hover.lightened(0.08), p.highlight, Vector4i(5, 0, 0, 0), 3, m))
	# Disabled: same solid surface (never see-through, so it can't look brighter than enabled
	# buttons over a bright backdrop), faint border, dim text.
	t.set_stylebox(&"disabled", &"Button", _box(p.surface.darkened(0.25),
			Color(p.border, 0.25), Vector4i(2, 0, 0, 0), 3, m))
	t.set_stylebox(&"focus", &"Button", _focus_ring(p, 3))
	t.set_font(&"font", &"Button", bold)
	t.set_font_size(&"font_size", &"Button", p.font(SIZE_BUTTON))
	t.set_color(&"font_color", &"Button", p.text)
	t.set_color(&"font_hover_color", &"Button", Color.WHITE)
	t.set_color(&"font_focus_color", &"Button", Color.WHITE)
	t.set_color(&"font_pressed_color", &"Button", p.highlight)
	t.set_color(&"font_hover_pressed_color", &"Button", p.highlight)
	t.set_color(&"font_disabled_color", &"Button", p.text_disabled)
	t.set_constant(&"h_separation", &"Button", 12)

	# For dense tool panels (map editor, list rows).
	t.set_type_variation(&"SmallButton", &"Button")
	var small := Vector4(16, 7, 16, 7)
	t.set_stylebox(&"normal", &"SmallButton", _box(p.surface, p.border, Vector4i(2, 0, 0, 0), 3, small))
	t.set_stylebox(&"hover", &"SmallButton", _box(p.surface_hover, p.accent, Vector4i(4, 0, 0, 0), 3, small))
	t.set_stylebox(&"pressed", &"SmallButton", _box(p.surface_hover.lightened(0.08), p.highlight, Vector4i(4, 0, 0, 0), 3, small))
	t.set_stylebox(&"disabled", &"SmallButton", _box(p.surface.darkened(0.25), Color(p.border, 0.25), Vector4i(2, 0, 0, 0), 3, small))
	t.set_font_size(&"font_size", &"SmallButton", p.font(SIZE_BODY))

	t.set_type_variation(&"DangerButton", &"Button")
	t.set_color(&"font_color", &"DangerButton", p.danger)
	t.set_color(&"font_hover_color", &"DangerButton", p.danger.lightened(0.2))


static func _tabs(t: Theme, p: UiPalette, bold: Font) -> void:
	var m := Vector4(30, 12, 30, 12)
	for type: StringName in [&"TabContainer", &"TabBar"]:
		t.set_stylebox(&"tab_selected", type, _box(p.surface_hover, p.highlight, Vector4i(0, 0, 0, 4), 3, m))
		t.set_stylebox(&"tab_hovered", type, _box(p.surface_hover, p.accent, Vector4i(0, 0, 0, 2), 3, m))
		t.set_stylebox(&"tab_unselected", type, _box(p.surface, Color.TRANSPARENT, Vector4i.ZERO, 3, m))
		t.set_stylebox(&"tab_disabled", type, _box(Color(p.surface, 0.4), Color.TRANSPARENT, Vector4i.ZERO, 3, m))
		t.set_stylebox(&"tab_focus", type, _focus_ring(p, 3))
		t.set_font(&"font", type, bold)
		t.set_font_size(&"font_size", type, p.font(SIZE_TAB))
		t.set_color(&"font_selected_color", type, Color.WHITE)
		t.set_color(&"font_hovered_color", type, Color.WHITE)
		t.set_color(&"font_unselected_color", type, p.text_muted)
		t.set_color(&"font_disabled_color", type, p.text_disabled)
		t.set_constant(&"h_separation", type, 6)
	t.set_stylebox(&"panel", &"TabContainer", _box(Color(p.surface_strong, 0.6), p.border, Vector4i(0, 1, 0, 0), 4,
			Vector4(36, 28, 36, 28)))
	t.set_stylebox(&"tabbar_background", &"TabContainer", StyleBoxEmpty.new())
	t.set_constant(&"side_margin", &"TabContainer", 0)


static func _inputs(t: Theme, p: UiPalette) -> void:
	# CheckBox / CheckButton: framed exactly like buttons, so every selectable item looks selectable.
	var m := Vector4(20, 8, 16, 8)
	for type: StringName in [&"CheckBox", &"CheckButton"]:
		t.set_stylebox(&"normal", type, _box(p.surface, p.border, Vector4i(2, 0, 0, 0), 3, m))
		t.set_stylebox(&"pressed", type, _box(p.surface, p.highlight, Vector4i(2, 0, 0, 0), 3, m))
		t.set_stylebox(&"hover", type, _box(p.surface_hover, p.accent, Vector4i(5, 0, 0, 0), 3, m))
		t.set_stylebox(&"hover_pressed", type, _box(p.surface_hover, p.highlight, Vector4i(5, 0, 0, 0), 3, m))
		t.set_stylebox(&"disabled", type, _box(p.surface.darkened(0.25), Color(p.border, 0.25), Vector4i(2, 0, 0, 0), 3, m))
		t.set_stylebox(&"focus", type, _focus_ring(p, 3))
		t.set_font_size(&"font_size", type, p.font(SIZE_BODY))
		t.set_color(&"font_color", type, p.text_muted)
		t.set_color(&"font_hover_color", type, Color.WHITE)
		t.set_color(&"font_pressed_color", type, p.text)
		t.set_color(&"font_hover_pressed_color", type, Color.WHITE)
		t.set_color(&"font_focus_color", type, Color.WHITE)
		t.set_color(&"font_disabled_color", type, p.text_disabled)

	# Framed field for controls that aren't buttons (sliders): same look as a button,
	# "Active" while hovered or focused.
	t.set_type_variation(&"FieldFrame", &"PanelContainer")
	t.set_stylebox(&"panel", &"FieldFrame", _box(p.surface, p.border, Vector4i(2, 0, 0, 0), 3, Vector4(20, 6, 16, 6)))
	t.set_type_variation(&"FieldFrameActive", &"PanelContainer")
	t.set_stylebox(&"panel", &"FieldFrameActive", _box(p.surface_hover, p.accent, Vector4i(5, 0, 0, 0), 3, Vector4(17, 6, 16, 6)))

	# A settings row (label + control): transparent, faint tint while hovered/focused.
	t.set_type_variation(&"SettingRow", &"PanelContainer")
	t.set_stylebox(&"panel", &"SettingRow", _box(Color.TRANSPARENT, Color.TRANSPARENT, Vector4i.ZERO, 4, Vector4(14, 4, 6, 4)))
	t.set_type_variation(&"SettingRowActive", &"PanelContainer")
	t.set_stylebox(&"panel", &"SettingRowActive", _box(Color(p.accent, 0.07), Color.TRANSPARENT, Vector4i.ZERO, 4, Vector4(14, 4, 6, 4)))

	t.set_stylebox(&"slider", &"HSlider", _box(Color(p.border, 0.5), Color.TRANSPARENT, Vector4i.ZERO, 3, Vector4(0, 3, 0, 3)))
	t.set_stylebox(&"grabber_area", &"HSlider", _box(p.accent, Color.TRANSPARENT, Vector4i.ZERO, 3, Vector4(0, 3, 0, 3)))
	t.set_stylebox(&"grabber_area_highlight", &"HSlider", _box(p.highlight, Color.TRANSPARENT, Vector4i.ZERO, 3, Vector4(0, 3, 0, 3)))
	t.set_stylebox(&"focus", &"HSlider", _focus_ring(p, 3))

	t.set_stylebox(&"normal", &"LineEdit", _box(p.surface, p.border, Vector4i(2, 0, 0, 0), 3, Vector4(20, 8, 16, 8)))
	t.set_stylebox(&"read_only", &"LineEdit", _box(p.surface.darkened(0.25), Color(p.border, 0.25), Vector4i(2, 0, 0, 0), 3, Vector4(20, 8, 16, 8)))
	t.set_stylebox(&"focus", &"LineEdit", _focus_ring(p, 3))
	t.set_font_size(&"font_size", &"LineEdit", p.font(SIZE_BODY))
	t.set_color(&"font_color", &"LineEdit", p.text)
	t.set_color(&"font_placeholder_color", &"LineEdit", p.text_disabled)
	t.set_color(&"caret_color", &"LineEdit", p.highlight)
	t.set_color(&"selection_color", &"LineEdit", Color(p.accent, 0.35))

	t.set_stylebox(&"background", &"ProgressBar", _box(Color(p.surface_strong, 0.9), p.border, Vector4i(1, 1, 1, 1), 3, Vector4.ZERO))
	t.set_stylebox(&"fill", &"ProgressBar", _box(p.accent, Color.TRANSPARENT, Vector4i.ZERO, 3, Vector4.ZERO))
	t.set_color(&"font_color", &"ProgressBar", p.text)

	t.set_stylebox(&"normal", &"OptionButton", _box(p.surface, p.border, Vector4i(2, 0, 0, 0), 3, Vector4(20, 8, 20, 8)))
	t.set_stylebox(&"hover", &"OptionButton", _box(p.surface_hover, p.accent, Vector4i(4, 0, 0, 0), 3, Vector4(20, 8, 20, 8)))
	t.set_stylebox(&"pressed", &"OptionButton", _box(p.surface_hover, p.highlight, Vector4i(4, 0, 0, 0), 3, Vector4(20, 8, 20, 8)))
	t.set_stylebox(&"focus", &"OptionButton", _focus_ring(p, 3))
	t.set_font_size(&"font_size", &"OptionButton", p.font(SIZE_BODY))


static func _popups(t: Theme, p: UiPalette) -> void:
	t.set_stylebox(&"panel", &"PopupMenu", _box(p.surface_strong.darkened(0.2), p.border, Vector4i(1, 1, 1, 1), 4, Vector4(6, 6, 6, 6)))
	t.set_stylebox(&"hover", &"PopupMenu", _box(p.surface_hover, p.accent, Vector4i(3, 0, 0, 0), 3, Vector4(10, 4, 10, 4)))
	t.set_color(&"font_color", &"PopupMenu", p.text)
	t.set_color(&"font_hover_color", &"PopupMenu", Color.WHITE)
	t.set_font_size(&"font_size", &"PopupMenu", p.font(SIZE_BODY))
	set_tooltips(t, p, true)
	# Context menus built from buttons (MapMenu): flat rows that light up like PopupMenu items.
	t.set_type_variation(&"MenuEntry", &"Button")
	var entry := Vector4(12, 6, 16, 6)
	t.set_stylebox(&"normal", &"MenuEntry", _box(Color.TRANSPARENT, Color.TRANSPARENT, Vector4i.ZERO, 3, entry))
	t.set_stylebox(&"hover", &"MenuEntry", _box(p.surface_hover, p.accent, Vector4i(3, 0, 0, 0), 3, entry))
	t.set_stylebox(&"pressed", &"MenuEntry", _box(p.surface_hover.lightened(0.08), p.highlight, Vector4i(3, 0, 0, 0), 3, entry))
	t.set_stylebox(&"disabled", &"MenuEntry", _box(Color.TRANSPARENT, Color.TRANSPARENT, Vector4i.ZERO, 3, entry))
	t.set_stylebox(&"focus", &"MenuEntry", StyleBoxEmpty.new())
	t.set_font_size(&"font_size", &"MenuEntry", p.font(SIZE_BODY))
	t.set_color(&"font_color", &"MenuEntry", p.text)
	t.set_color(&"font_hover_color", &"MenuEntry", Color.WHITE)
	t.set_color(&"font_disabled_color", &"MenuEntry", p.text_disabled)
