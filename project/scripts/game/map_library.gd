class_name MapLibrary
extends RefCounted
## Maps saved from the map editor: one folder per map under `root`, holding the map (MapFile)
## and meta.json { name, created, modified, painted, seed, size_km }.

## Tests point this at a scratch folder.
static var root := "user://maps"


static func map_dir(id: String) -> String:
	return root.path_join(id)


## Every saved map, most recently saved first. Each entry is its metadata plus "id".
static func list_maps() -> Array[Dictionary]:
	return Storage.list_folders(root, "id", "modified")


## The id of the map with this name, or "".
static func find(map_name: String) -> String:
	for meta in list_maps():
		if Storage.same_name(str(meta.get("name", "")), map_name):
			return meta.id
	return ""


## Saves under a name, replacing the map that already has it. Returns the id, or "" on failure.
static func save(map_name: String, map: UnpWorldMap) -> String:
	var title := Storage.clean_name(map_name)
	if title.is_empty() or map == null or not map.is_generated():
		return ""
	var id := find(title)
	var is_new := id.is_empty()
	if is_new:
		id = Storage.create_folder(root, title, "map")
		if id.is_empty():
			return ""
	var meta := Storage.read_json(map_dir(id).path_join("meta.json"))
	meta.merge({
		"name": title, "modified": Storage.now(), "painted": map.is_painted(),
		"seed": map.get_seed(), "size_km": map.get_size_km(),
	}, true)
	if not meta.has("created"):
		meta["created"] = meta.modified
	var err := MapFile.save(map_dir(id), map)
	if err == OK:
		err = Storage.write_json(map_dir(id).path_join("meta.json"), meta)
	if err != OK:
		push_error("Saving map '%s' failed: %s" % [title, error_string(err)])
		if is_new:
			Storage.delete_folder(map_dir(id))
		return ""
	return id


static func load_map(id: String) -> UnpWorldMap:
	return MapFile.load_from(map_dir(id))


## Fails if the name is empty or another map has it.
static func rename(id: String, new_name: String) -> Error:
	var title := Storage.clean_name(new_name)
	var owner := find(title)
	if title.is_empty():
		return ERR_INVALID_PARAMETER
	if not owner.is_empty() and owner != id:
		return ERR_ALREADY_EXISTS
	var path := map_dir(id).path_join("meta.json")
	var meta := Storage.read_json(path)
	if meta.is_empty():
		return ERR_DOES_NOT_EXIST
	meta["name"] = title
	return Storage.write_json(path, meta)


static func delete(id: String) -> Error:
	return Storage.delete_folder(map_dir(id)) if not id.is_empty() else ERR_DOES_NOT_EXIST
