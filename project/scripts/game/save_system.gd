class_name SaveSystem
extends RefCounted
## Save slots: one folder per world under `root` (user://saves/<slot>/):
##   meta.json   name, mode, size, seed, created / last played, play time (Load page reads only this)
##   world.json  { format, config (WorldConfig), state (player, blocks, storm, ...) }
##   map.png     picture of the world map (Load page thumbnail)
##   map.bin     the map's raw elevation, zstd-compressed: what the 3D world is built from
## Everything is written to a temp file first and then swapped in, so a crash never leaves a
## half-written save. Bump FORMAT_VERSION when world.json changes and upgrade in _migrate().

const FORMAT_VERSION := 2
const _MAP_MAGIC := 0x50_4D_57_53   # "SWMP"
const _MAP_VERSION := 1

## Folder holding the slots. Tests point this at a scratch folder.
static var root := "user://saves"
## Deleted saves go to the system trash (recoverable). Tests turn this off.
static var use_trash := true


# ------------------------------------------------------------------ slots

static func slot_dir(slot: String) -> String:
	return root.path_join(slot)


## Every readable save, most recently played first. Each entry is its meta plus "slot".
static func list_slots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dir := DirAccess.open(root)
	if dir == null:
		return out
	for slot in dir.get_directories():
		var meta := read_meta(slot)
		if not meta.is_empty() and FileAccess.file_exists(slot_dir(slot).path_join("world.json")):
			out.append(meta)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("last_played", 0)) > int(b.get("last_played", 0)))
	return out


static func has_slots() -> bool:
	return not list_slots().is_empty()


## Slot of the most recently played world, or "" if there are none.
static func latest_slot() -> String:
	var slots := list_slots()
	return str(slots[0].slot) if not slots.is_empty() else ""


## Makes a new, empty slot folder named after the world. Returns its id, or "" on failure.
static func create_slot(world_name: String) -> String:
	var base := _slug(world_name)
	var slot := base
	var n := 2
	while DirAccess.dir_exists_absolute(slot_dir(slot)):
		slot = "%s_%d" % [base, n]
		n += 1
	if DirAccess.make_dir_recursive_absolute(slot_dir(slot)) != OK:
		return ""
	return slot


## Moves the slot to the system trash (recoverable) when use_trash is on and there is one;
## otherwise deletes it.
static func delete_slot(slot: String) -> Error:
	var dir := slot_dir(slot)
	if slot.is_empty() or not DirAccess.dir_exists_absolute(dir):
		return ERR_DOES_NOT_EXIST
	if use_trash and OS.move_to_trash(ProjectSettings.globalize_path(dir)) == OK:
		return OK
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	return DirAccess.remove_absolute(dir)


# ------------------------------------------------------------------ meta + world

static func read_meta(slot: String) -> Dictionary:
	var meta := _read_json(slot_dir(slot).path_join("meta.json"))
	if meta.is_empty():
		return {}
	meta["slot"] = slot
	return meta


static func write_meta(slot: String, meta: Dictionary) -> Error:
	var data := meta.duplicate()
	data.erase("slot")
	data["format"] = FORMAT_VERSION
	return _write_json(slot_dir(slot).path_join("meta.json"), data)


## Writes world.json ({config, state}) and refreshes meta.json from it.
static func save_world(slot: String, config: Dictionary, state: Dictionary) -> Error:
	if slot.is_empty() or not DirAccess.dir_exists_absolute(slot_dir(slot)):
		return ERR_FILE_NOT_FOUND
	var err := _write_json(slot_dir(slot).path_join("world.json"),
		{"format": FORMAT_VERSION, "config": config, "state": state})
	if err != OK:
		return err
	var meta := read_meta(slot)
	var now := int(Time.get_unix_time_from_system())
	meta.merge({
		"name": str(config.get("name", "")),
		"preset": str(config.get("preset", "default")),
		"size_km": float(config.get("size_km", 0.0)),
		"seed": int(config.get("seed", 0)),
		"day_minutes": float(config.get("day_minutes", 0.0)),
		"play_time": float(state.get("play_time", 0.0)),
		"last_played": now,
	}, true)
	if not meta.has("created"):
		meta["created"] = now
	return write_meta(slot, meta)


## { config, state }, or {} if the slot is missing or unreadable.
static func load_world(slot: String) -> Dictionary:
	var data := _read_json(slot_dir(slot).path_join("world.json"))
	if data.is_empty() or not data.get("config") is Dictionary:
		return {}
	data = _migrate(data)
	if not data.get("state") is Dictionary:
		data["state"] = {}
	return data


## Marks the slot as just played (Continue picks the most recent).
static func touch(slot: String) -> void:
	var meta := read_meta(slot)
	if not meta.is_empty():
		meta["last_played"] = int(Time.get_unix_time_from_system())
		write_meta(slot, meta)


static func _migrate(data: Dictionary) -> Dictionary:
	# Format 2 is current (format 1 was the single-slot test world, which isn't loadable).
	return data


# ------------------------------------------------------------------ map

static func save_map(slot: String, map: SWWorldMap) -> Error:
	if map == null or not map.is_generated():
		return ERR_INVALID_PARAMETER
	var dir := slot_dir(slot)
	var image := map.to_image()
	var err := image.save_png(dir.path_join("map.png.tmp"))
	if err == OK:
		err = _swap_in(dir.path_join("map.png"))
	if err != OK:
		return err
	var temp := dir.path_join("map.bin.tmp")
	var file := FileAccess.open_compressed(temp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return FileAccess.get_open_error()
	file.store_32(_MAP_MAGIC)
	file.store_32(_MAP_VERSION)
	file.store_32(map.get_resolution())
	file.store_float(map.get_size_km())
	file.store_64(map.get_seed())
	file.store_float(map.get_water_fraction())
	file.store_buffer(map.get_elevation_data().to_byte_array())
	file.close()
	return _swap_in(dir.path_join("map.bin"))


## The world map of a slot, or null if it's missing or damaged.
static func load_map(slot: String) -> SWWorldMap:
	var path := slot_dir(slot).path_join("map.bin")
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if file == null or file.get_32() != _MAP_MAGIC or file.get_32() != _MAP_VERSION:
		return null
	var resolution := file.get_32()
	var size_km := file.get_float()
	var seed_value := file.get_64()
	var water := file.get_float()
	if resolution < 2 or resolution > 8192:
		return null
	var bytes := file.get_buffer(resolution * resolution * 4)
	if bytes.size() != resolution * resolution * 4:
		return null
	var map := SWWorldMap.new()
	if not map.set_elevation_data(seed_value, size_km, water, resolution, bytes.to_float32_array()):
		return null
	return map


## The map picture of a slot (for thumbnails), or null.
static func load_map_image(slot: String) -> Image:
	var path := slot_dir(slot).path_join("map.png")
	if not FileAccess.file_exists(path):
		return null
	return Image.load_from_file(path)


# ------------------------------------------------------------------ helpers

static func _write_json(path: String, data: Dictionary) -> Error:
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return _swap_in(path)


## Replaces `path` with `path.tmp`.
static func _swap_in(path: String) -> Error:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)   # Windows rename won't overwrite
	return DirAccess.rename_absolute(path + ".tmp", path)


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		push_warning("Save file %s is unreadable." % path)
		return {}
	return parsed


## Folder-safe id from a world name: "My World!" -> "my_world".
static func _slug(text: String) -> String:
	var out := ""
	for c in text.to_lower().strip_edges():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			out += c
		elif not out.is_empty() and not out.ends_with("_"):
			out += "_"
	out = out.trim_suffix("_").left(32)
	return out if not out.is_empty() else "world"


# JSON has no vectors: helpers for the common types.
static func vec3_to_array(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func array_to_vec3(a: Variant, fallback := Vector3.ZERO) -> Vector3:
	if a is Array and a.size() == 3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return fallback


static func quat_to_array(q: Quaternion) -> Array:
	return [q.x, q.y, q.z, q.w]


static func array_to_quat(a: Variant) -> Quaternion:
	if a is Array and a.size() == 4:
		var q := Quaternion(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
		return q.normalized() if q.length_squared() > 0.0001 else Quaternion.IDENTITY
	return Quaternion.IDENTITY
