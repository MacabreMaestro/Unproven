class_name SaveSystem
extends RefCounted
## World saves: one folder per world under `root` (user://saves/<slot>/):
##   meta.json   name, mode, size, seed, created / last played, play time (Load page reads only this)
##   world.json  { format, config (WorldConfig), state (player, blocks, storm, time, ...; positions in world metres) }
##   map.bin/png the world map the 3D world is built from (MapFile)
##   photo.json  photo mode's panel settings, kept whether or not the world is saved
##   autosaves/<id>/  meta.json { saved, reason, play_time } + world.json, newest few only
## Autosaves never touch the world's own save; loading one continues the same world from there.
## World names are unique: saving a new world under a taken name replaces that world, so the
## New World page asks first. Bump FORMAT_VERSION when a save can't be read by older code.

const FORMAT_VERSION := 5
## Older formats the world scene can still open (World.upgrade_state).
const _READABLE: Array[int] = [3, 4, 5]

## Folder holding the slots. Tests point this at a scratch folder.
static var root := "user://saves"


static func slot_dir(slot: String) -> String:
	return root.path_join(slot)


## Every save, most recently played first. Each entry is its meta plus "slot".
static func list_slots() -> Array[Dictionary]:
	return Storage.list_folders(root, "slot", "last_played")


## False for worlds saved by an incompatible version (listed, so they can be deleted).
static func is_playable(meta: Dictionary) -> bool:
	return int(meta.get("format", 0)) in _READABLE


## Slot of the most recently played world that can be played, or "".
static func latest_slot() -> String:
	for meta in list_slots():
		if is_playable(meta):
			return meta.slot
	return ""


## The slot of the world with this name, or "".
static func find_slot(world_name: String) -> String:
	for meta in list_slots():
		if Storage.same_name(str(meta.get("name", "")), world_name):
			return meta.slot
	return ""


## "World 1", or the first number no world uses yet.
static func unused_name() -> String:
	var n := 1
	while not find_slot("World %d" % n).is_empty():
		n += 1
	return "World %d" % n


## Saves a new world. A world that already has this name is replaced, but only once the new one
## is safely written. Returns the new slot, or "" on failure.
static func create_world(config: Dictionary, map: UnpWorldMap) -> String:
	var replaced := find_slot(str(config.name))
	var slot := create_slot(str(config.name))
	if slot.is_empty():
		return ""
	var err := MapFile.save(slot_dir(slot), map)
	if err == OK:
		err = save_world(slot, config, {})
	if err != OK:
		push_error("Creating world '%s' failed: %s" % [config.name, error_string(err)])
		delete_slot(slot)
		return ""
	if not replaced.is_empty():
		delete_slot(replaced)
	return slot


## Makes a new, empty slot folder named after the world. Returns its id, or "" on failure.
static func create_slot(world_name: String) -> String:
	return Storage.create_folder(root, world_name, "world")


static func delete_slot(slot: String) -> Error:
	return Storage.delete_folder(slot_dir(slot)) if not slot.is_empty() else ERR_DOES_NOT_EXIST


## Fails if the name is empty or another world has it.
static func rename_slot(slot: String, new_name: String) -> Error:
	var title := Storage.clean_name(new_name)
	if title.is_empty():
		return ERR_INVALID_PARAMETER
	var owner := find_slot(title)
	if not owner.is_empty() and owner != slot:
		return ERR_ALREADY_EXISTS
	var meta := read_meta(slot)
	if meta.is_empty():
		return ERR_DOES_NOT_EXIST
	# The world carries its name too, or the next save would bring the old one back.
	var path := slot_dir(slot).path_join("world.json")
	var data := Storage.read_json(path)
	if data.get("config") is Dictionary:
		data.config["name"] = title
		var err := Storage.write_json(path, data)
		if err != OK:
			return err
	meta["name"] = title
	return Storage.write_json(slot_dir(slot).path_join("meta.json"), meta)


static func read_meta(slot: String) -> Dictionary:
	return Storage.read_json(slot_dir(slot).path_join("meta.json"))


## Writes world.json ({config, state}) and refreshes meta.json from it.
static func save_world(slot: String, config: Dictionary, state: Dictionary) -> Error:
	if slot.is_empty() or not DirAccess.dir_exists_absolute(slot_dir(slot)):
		return ERR_FILE_NOT_FOUND
	var err := Storage.write_json(slot_dir(slot).path_join("world.json"),
		{"format": FORMAT_VERSION, "config": config, "state": state})
	if err != OK:
		return err
	var meta := read_meta(slot)
	meta.merge({
		"format": FORMAT_VERSION,
		"name": str(config.get("name", "")),
		"preset": str(config.get("preset", "default")),
		"size_km": float(config.get("size_km", 0.0)),
		"seed": int(config.get("seed", 0)),
		"cycle_minutes": float(config.get("cycle_minutes", 0.0)),
		"play_time": float(state.get("play_time", 0.0)),
		"last_played": Storage.now(),
	}, true)
	if not meta.has("created"):
		meta["created"] = meta.last_played
	return Storage.write_json(slot_dir(slot).path_join("meta.json"), meta)


## { format, config, state }, or {} if the slot is missing, unreadable or from an incompatible version.
## With `autosave`, the state comes from that autosave instead of the save itself.
static func load_world(slot: String, autosave := "") -> Dictionary:
	var folder := slot_dir(slot) if autosave.is_empty() else autosave_dir(slot).path_join(autosave)
	var data := Storage.read_json(folder.path_join("world.json"))
	if not int(data.get("format", 0)) in _READABLE or not data.get("config") is Dictionary:
		return {}
	if not data.get("state") is Dictionary:
		data["state"] = {}
	return data


# ------------------------------------------------------------------ autosaves

static func autosave_dir(slot: String) -> String:
	return slot_dir(slot).path_join("autosaves")


## Every autosave of a world, newest first: { id, saved, reason, play_time }.
static func list_autosaves(slot: String) -> Array[Dictionary]:
	return Storage.list_folders(autosave_dir(slot), "id", "saved")


## Adds an autosave and deletes the oldest ones beyond `keep`.
static func write_autosave(slot: String, config: Dictionary, state: Dictionary, reason: String, keep: int) -> Error:
	if slot.is_empty() or not DirAccess.dir_exists_absolute(slot_dir(slot)):
		return ERR_FILE_NOT_FOUND
	var id := Storage.create_folder(autosave_dir(slot), "autosave", "autosave")
	if id.is_empty():
		return ERR_CANT_CREATE
	var folder := autosave_dir(slot).path_join(id)
	var err := Storage.write_json(folder.path_join("world.json"), {"format": FORMAT_VERSION, "config": config, "state": state})
	if err == OK:   # last, so an unfinished autosave is never listed
		err = Storage.write_json(folder.path_join("meta.json"),
			{"saved": Storage.now(), "reason": reason, "play_time": float(state.get("play_time", 0.0))})
	if err != OK:
		Storage.delete_folder(folder, true)
		return err
	for old in list_autosaves(slot).slice(maxi(1, keep)):
		Storage.delete_folder(autosave_dir(slot).path_join(old.id), true)
	return OK


static func read_photo_options(slot: String) -> Dictionary:
	return Storage.read_json(slot_dir(slot).path_join("photo.json"))


static func write_photo_options(slot: String, options: Dictionary) -> void:
	if not slot.is_empty() and DirAccess.dir_exists_absolute(slot_dir(slot)):
		Storage.write_json(slot_dir(slot).path_join("photo.json"), options)


static func delete_autosave(slot: String, id: String) -> Error:
	return Storage.delete_folder(autosave_dir(slot).path_join(id)) if not id.is_empty() else ERR_DOES_NOT_EXIST


## Marks the slot as just played (Continue picks the most recent).
static func touch(slot: String) -> void:
	var meta := read_meta(slot)
	if not meta.is_empty():
		meta["last_played"] = Storage.now()
		Storage.write_json(slot_dir(slot).path_join("meta.json"), meta)


# JSON has no rotations. (Positions are saved as arrays of world metres, see UnpPhysicsWorld.)
static func quat_to_array(q: Quaternion) -> Array:
	return [q.x, q.y, q.z, q.w]


static func array_to_quat(a: Variant) -> Quaternion:
	if a is Array and a.size() == 4:
		var q := Quaternion(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
		return q.normalized() if q.length_squared() > 0.0001 else Quaternion.IDENTITY
	return Quaternion.IDENTITY
