class_name SaveSystem
extends RefCounted
## One save slot (user://saves/world.json) as plain JSON, so saves are readable and diffable.
## The world scene builds the dictionary (World.collect_save_data) and restores it.
## Bump FORMAT_VERSION when the layout changes and migrate in _migrate().

const DEFAULT_PATH := "user://saves/world.json"
const FORMAT_VERSION := 1


static func has_save(path := DEFAULT_PATH) -> bool:
	return FileAccess.file_exists(path)


static func save_game(data: Dictionary, path := DEFAULT_PATH) -> Error:
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var mk := DirAccess.make_dir_recursive_absolute(dir)
		if mk != OK:
			return mk
	var payload := data.duplicate(true)
	payload["format"] = FORMAT_VERSION
	payload["saved_at"] = Time.get_datetime_string_from_system()
	# Write to a temp file first so a crash mid-write never corrupts the existing save.
	var temp_path := path + ".tmp"
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(payload, "\t"))
	file.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)   # Windows rename won't overwrite
	return DirAccess.rename_absolute(temp_path, path)


## Returns {} if there is no readable save.
static func load_game(path := DEFAULT_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		push_warning("Save file %s is unreadable." % path)
		return {}
	return _migrate(parsed)


static func delete_save(path := DEFAULT_PATH) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _migrate(data: Dictionary) -> Dictionary:
	# Format 1 is current. Future: if int(data.get("format", 1)) < 2: ... convert ...
	return data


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
