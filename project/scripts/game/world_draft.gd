class_name WorldDraft
extends RefCounted
## The world being set up: shared by the New World page and the map editor.
##
## `map` is what the world will be built from. While it isn't painted it simply follows the
## config: change the seed or any map setting and it is regenerated. Once painted, it is kept
## until the player chooses to discard it, and a new world size only stretches it.

var config := WorldConfig.create()
## Null until generated (the New World page only needs it once the map is opened).
var map: UnpWorldMap
## Name in the map library, if the map was saved or loaded there.
var map_name := ""
## True once painted work is stored in the map library.
var map_saved := false
## The map editor shows the map unrolled instead of as a globe.
var map_flat := false
## True while the New World page shows Advanced, with the map (it stays open across the map editor).
var map_shown := false
## The maps show who owns the land (Political Overlay), on the New World page and in the map editor.
var politics_shown := false


func _init() -> void:
	config.name = WorldConfig.random_name()


func has_painted_map() -> bool:
	return map != null and map.is_painted()


func has_unsaved_painting() -> bool:
	return has_painted_map() and not map_saved


## True if `map` is the map this world would get right now.
func map_is_current() -> bool:
	if map == null or not map.is_generated():
		return false
	if map.is_painted():
		return is_equal_approx(map.get_size_km(), config.size_km)
	return WorldConfig.describes_map(config, map)


## Takes over a map and its settings.
func use_map(new_map: UnpWorldMap, library_name := "") -> void:
	map = new_map
	map_name = library_name
	map_saved = not library_name.is_empty()
	WorldConfig.adopt_map(config, map)


## Puts a freshly generated map in place of the old one.
func replace_map(new_map: UnpWorldMap) -> void:
	map = new_map
	map_name = ""
	map_saved = false


## Drops a painted map, so the next one is generated from the config.
func discard_map() -> void:
	map = null
	map_name = ""
	map_saved = false


## After a world was created: keeps the settings, but the next world gets its own name and map.
func start_next_world() -> void:
	config = config.duplicate(true)
	config.name = WorldConfig.random_name()
	config.seed = WorldConfig.random_seed()
	config.blank = false
	discard_map()
