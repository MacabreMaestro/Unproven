class_name BlockCatalog
extends RefCounted
## Every placeable block type, in hotbar order. Add a type: append a dictionary here and (if
## it needs a new look) a material in MaterialLibrary. Saves store the `id`, so never rename ids.
##
## Densities are gameplay values for 1 m building blocks (framed/hollow, not solid lumps), so
## storms can actually threaten builds: timber is light and catches the wind, stone is heavy.

const SIZE := 1.0
const HALF_EXTENTS := Vector3(0.5, 0.5, 0.5)

const TYPES: Array[Dictionary] = [
	{"id": &"timber", "name": "Timber", "density": 220.0, "friction": 0.65, "restitution": 0.05,
		"color": Color(0.72, 0.52, 0.32), "description": "Light and inexpensive. Easy to build with, but vulnerable to wind."},
	{"id": &"stone", "name": "Stone", "density": 1500.0, "friction": 0.8, "restitution": 0.02,
		"color": Color(0.6, 0.6, 0.58), "description": "Heavy with a firm grip. Holds its ground in a gale."},
	{"id": &"steel", "name": "Steel", "density": 2400.0, "friction": 0.45, "restitution": 0.08,
		"color": Color(0.62, 0.68, 0.76), "description": "The heaviest material, but smooth: stacks can slide."},
	{"id": &"glass", "name": "Glass", "density": 900.0, "friction": 0.35, "restitution": 0.1,
		"color": Color(0.7, 0.88, 0.95), "description": "Transparent, with true refraction. Offers little grip."},
]


static func count() -> int:
	return TYPES.size()


static func get_type(index: int) -> Dictionary:
	return TYPES[clampi(index, 0, TYPES.size() - 1)]


static func index_of(id: StringName) -> int:
	for i in TYPES.size():
		if TYPES[i].id == id:
			return i
	return -1
