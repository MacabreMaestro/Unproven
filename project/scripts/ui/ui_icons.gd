class_name UiIcons
extends RefCounted
## Small vector icons for buttons and labels, drawn from SVG at runtime (the UI font has no
## arrow or warning glyphs). Cached per name, colour and size.

const _SVG := {
	# Circular arrow ("new / regenerate").
	"refresh": "<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24' viewBox='3 2.5 18.5 18.5'><path d='M19 12a7 7 0 1 1-2.05-4.95' fill='none' stroke='{c}' stroke-width='2.6' stroke-linecap='round'/><path d='M20.5 3.5v6h-6z' fill='{c}'/></svg>",
	"warning": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 2.5 23 21.5H1z' fill='{c}'/><path d='M12 9v6' stroke='#000' stroke-opacity='0.75' stroke-width='2.4' stroke-linecap='round'/><circle cx='12' cy='18.2' r='1.4' fill='#000' fill-opacity='0.75'/></svg>",
	"dot": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><circle cx='12' cy='12' r='10' fill='{c}'/></svg>",
	"chevron_right": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M9 5l7 7-7 7' fill='none' stroke='{c}' stroke-width='2.8' stroke-linecap='round' stroke-linejoin='round'/></svg>",
	"chevron_down": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M5 9l7 7 7-7' fill='none' stroke='{c}' stroke-width='2.8' stroke-linecap='round' stroke-linejoin='round'/></svg>",
}

static var _cache := {}


## Icon `name` in `color`, `size` pixels square (null if the name is unknown).
static func get_icon(icon_name: String, color: Color, size := 24) -> Texture2D:
	var key := "%s|%s|%d" % [icon_name, color.to_html(), size]
	if _cache.has(key):
		return _cache[key]
	if not _SVG.has(icon_name):
		push_error("UiIcons: no icon called '%s'." % icon_name)
		return null
	var svg := str(_SVG[icon_name]).replace("{c}", "#" + color.to_html(false))
	var image := Image.new()
	if image.load_svg_from_string(svg, size / 24.0) != OK:
		return null
	var texture := ImageTexture.create_from_image(image)
	_cache[key] = texture
	return texture
