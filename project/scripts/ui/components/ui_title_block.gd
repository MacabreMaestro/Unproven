class_name UiTitleBlock
extends PanelContainer
## Big game title with colour accents: accent bar, two-tone title, gradient underline, tagline.
## The title font auto-fits the available width (never wraps or overflows), so the block can be
## sized freely by its container (e.g. "top-left half of the screen").
##
##   title_text   — empty = the game's name (Project Settings → Application → Config → Name)
##   accent_word  — the part of the title drawn in the highlight colour ("wright" → Storm|wright)
##   tagline      — empty = GameInfo.TAGLINE

@export var title_text := ""
@export var accent_word := "wright"
@export var tagline := ""
## Upper bound for the auto-fitted title size (base 1080p units).
@export var max_title_size := 220
@export var min_title_size := 48

var _accent_bar: ColorRect
var _title_main: Label
var _title_accent: Label
var _title_row: HBoxContainer
var _underline: TextureRect
var _tagline: Label
var _fitting := false


func _ready() -> void:
	theme_type_variation = &"TitleBlock"
	_build()
	_refresh_text()
	_apply_palette(UI.palette)
	UI.palette_changed.connect(_apply_palette)
	resized.connect(_fit_title)
	_fit_title.call_deferred()


func set_title(value: String) -> void:
	title_text = value
	if is_node_ready():
		_refresh_text()
		_fit_title()


func _build() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 36)
	add_child(row)

	_accent_bar = ColorRect.new()
	_accent_bar.custom_minimum_size = Vector2(12, 0)
	row.add_child(_accent_bar)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override(&"separation", 10)
	row.add_child(column)

	_title_row = HBoxContainer.new()
	_title_row.add_theme_constant_override(&"separation", 0)
	column.add_child(_title_row)
	_title_main = _make_title_label()
	_title_accent = _make_title_label()
	_title_row.add_child(_title_main)
	_title_row.add_child(_title_accent)

	_underline = TextureRect.new()
	_underline.custom_minimum_size = Vector2(0, 5)
	_underline.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_underline.stretch_mode = TextureRect.STRETCH_SCALE
	column.add_child(_underline)

	_tagline = Label.new()
	_tagline.theme_type_variation = &"Tagline"
	_tagline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_tagline)


func _make_title_label() -> Label:
	var label := Label.new()
	label.theme_type_variation = &"TitleLabel"
	label.clip_text = true   # min width comes from custom_minimum_size set by _fit_title()
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


func _refresh_text() -> void:
	var full := title_text if not title_text.is_empty() else GameInfo.title()
	var split := full.to_lower().rfind(accent_word.to_lower()) if not accent_word.is_empty() else -1
	if split <= 0:
		_title_main.text = full
		_title_accent.text = ""
	else:
		_title_main.text = full.substr(0, split)
		_title_accent.text = full.substr(split)
	_tagline.text = tagline if not tagline.is_empty() else GameInfo.TAGLINE


func _apply_palette(p: UiPalette) -> void:
	_accent_bar.color = p.highlight
	_title_accent.add_theme_color_override(&"font_color", p.highlight)
	var gradient := Gradient.new()
	gradient.set_color(0, p.accent)
	gradient.set_color(1, Color(p.accent, 0.0))
	gradient.add_point(0.35, Color(p.highlight, 0.9))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 256
	texture.height = 1
	_underline.texture = texture
	_fit_title.call_deferred()


## Pick the largest font size (≤ max_title_size) at which the whole title fits on one line.
func _fit_title() -> void:
	if _fitting or not is_inside_tree():
		return
	_fitting = true
	var available := _title_row.get_parent_control().size.x
	var font: Font = _title_main.get_theme_font(&"font")
	var full := _title_main.text + _title_accent.text
	if available > 0.0 and font and not full.is_empty():
		var base := float(max_title_size) * UI.palette.font_scale
		var width_at_base := font.get_string_size(full, HORIZONTAL_ALIGNMENT_LEFT, -1, int(base)).x
		var fitted := int(clampf(base * (available * 0.97) / maxf(width_at_base, 1.0), min_title_size, base))
		for label: Label in [_title_main, _title_accent]:
			label.add_theme_font_size_override(&"font_size", fitted)
			var w := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fitted).x
			label.custom_minimum_size = Vector2(ceilf(w) + 2.0, 0)
	_fitting = false
