class_name UiIcons
extends RefCounted
## Small vector icons for buttons and labels, drawn from SVG at runtime (the UI font has no
## arrow or warning glyphs). Cached per name, colour and size.

const _SVG := {
	"gear": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><g fill='none' stroke='{c}'><circle cx='12' cy='12' r='5.4' stroke-width='3'/><path d='M12 1.8v4M12 18.2v4M1.8 12h4M18.2 12h4M4.8 4.8l2.8 2.8M16.4 16.4l2.8 2.8M19.2 4.8l-2.8 2.8M7.6 16.4l-2.8 2.8' stroke-width='3.4'/></g></svg>",
	"people": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><g fill='{c}'><circle cx='8.5' cy='8' r='4'/><path d='M1 20c0-4.600 3.200-7 7.500-7s7.500 2.400 7.500 7z'/><circle cx='17' cy='8.500' r='3'/><path d='M17.800 20H23c0-4-2.400-6-6-6 -.6 0-1.200.1-1.700.2 1.600 1.300 2.500 3.200 2.500 5.800z'/></g></svg>",
	"play": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M6 3.500v17L20.500 12z' fill='{c}'/></svg>",
	"cube": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 2.500l8.500 4.700v9.600L12 21.500l-8.500-4.700V7.200zM3.500 7.200L12 12l8.500-4.800M12 12v9.500' fill='none' stroke='{c}' stroke-width='2' stroke-linejoin='round'/></svg>",
	"delete": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M4 6.500h16M9.500 6V3.500h5V6M6 6.500l1 14h10l1-14M10 10.500v6M14 10.500v6' fill='none' stroke='{c}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>",
	"paint": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M20.500 3.500c-4 1.500-8 5-10.500 9l2.500 2.500c4-2.500 7.500-7.500 8-11.500z' fill='{c}'/><path d='M9 13.500c-3 0-4 2-4 4 0 1.500-1 2.500-2 3 4 .8 8.500 0 8.500-4.500z' fill='{c}'/></svg>",
	"move": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 2.500v19M2.500 12h19M9 5.500l3-3 3 3M9 18.500l3 3 3-3M5.500 9l-3 3 3 3M18.500 9l3 3-3 3' fill='none' stroke='{c}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>",
	"logic": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><g fill='none' stroke='{c}' stroke-width='2'><rect x='2' y='3.5' width='7' height='5' rx='1.5'/><rect x='15' y='15.5' width='7' height='5' rx='1.5'/><path d='M9 6c6 0 0 12 6 12'/></g><circle cx='9' cy='6' r='1.6' fill='{c}'/><circle cx='15' cy='18' r='1.6' fill='{c}'/></svg>",
	"tune": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><g stroke='{c}' stroke-width='2' stroke-linecap='round'><path d='M4 6h16M4 12h16M4 18h16'/></g><g fill='{c}'><circle cx='9' cy='6' r='2.6'/><circle cx='16' cy='12' r='2.6'/><circle cx='7' cy='18' r='2.6'/></g></svg>",
	"bodies": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><rect x='2.5' y='12' width='10' height='9' rx='1' fill='{c}'/><rect x='11.5' y='3' width='10' height='9' rx='1' fill='none' stroke='{c}' stroke-width='2'/><circle cx='12' cy='12' r='2.2' fill='{c}'/></svg>",
	"select": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M3 7V3h4M17 3h4v4M21 17v4h-4M7 21H3v-4' fill='none' stroke='{c}' stroke-width='2' stroke-linecap='round'/><rect x='7.5' y='7.5' width='9' height='9' rx='1' fill='{c}' fill-opacity='0.55'/></svg>",
	"stretch": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><rect x='2.500' y='6.500' width='9' height='11' rx='1' fill='{c}' fill-opacity='0.55' stroke='{c}' stroke-width='2'/><path d='M14 12h7M18 8.500l3.500 3.500-3.500 3.500' fill='none' stroke='{c}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>",
	"material": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M3 19.500l2.500-5h13l2.500 5z' fill='{c}' fill-opacity='0.55' stroke='{c}' stroke-width='2' stroke-linejoin='round'/><path d='M7 11.500l2.500-5h5l2.500 5z' fill='{c}' fill-opacity='0.85' stroke='{c}' stroke-width='2' stroke-linejoin='round'/></svg>",
	"volumes": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 2.500l8.500 4.700v9.600L12 21.500l-8.500-4.700V7.200z' fill='none' stroke='{c}' stroke-width='2' stroke-linejoin='round'/><path d='M12 7.500l4.500 2.500v5L12 17.500l-4.500-2.500v-5z' fill='{c}' fill-opacity='0.7'/></svg>",
	"exit": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M10 4H4v16h6M14 8l4 4-4 4M18 12H9' fill='none' stroke='{c}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>",
	"mirror": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 2v3M12 8v3M12 14v3M12 20v2' stroke='{c}' stroke-width='2' stroke-linecap='round'/><path d='M9 6v12H2.500z' fill='{c}'/><path d='M15 6v12h6.500z' fill='none' stroke='{c}' stroke-width='2' stroke-linejoin='round'/></svg>",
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
