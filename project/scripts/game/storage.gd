class_name Storage
extends RefCounted
## File helpers shared by world saves and the map library: one folder per item, JSON metadata,
## and writes that go to a temp file first, so a crash never leaves a half-written file.

## Deleted items go to the system trash (recoverable). Tests turn this off.
static var use_trash := true
## When something was last moved to the trash (Time.get_ticks_msec()): on Windows that briefly takes
## the focus from the game's window, which isn't the player leaving (World doesn't pause for it).
static var trashed_at := -100000


static func write_json(path: String, data: Dictionary) -> Error:
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return swap_in(path)


## {} if the file is missing or unreadable.
static func read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		push_warning("%s is unreadable." % path)
		return {}
	return parsed


## Replaces `path` with the finished `path`.tmp.
static func swap_in(path: String) -> Error:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)   # Windows rename won't overwrite
	return DirAccess.rename_absolute(path + ".tmp", path)


## Clears up after a crash: half-written files (*.tmp) under `root` that nobody has touched for an
## hour are deleted, or put in place if they are complete and the file they were to replace is gone.
static func tidy(root: String) -> void:
	if not DirAccess.dir_exists_absolute(root):
		return
	for folder in DirAccess.get_directories_at(root):
		tidy(root.path_join(folder))
	for file in DirAccess.get_files_at(root):
		var path := root.path_join(file)
		if file.get_extension() != "tmp" or now() - FileAccess.get_modified_time(path) < 3600.0:
			continue
		var target := path.get_basename()
		if target.get_extension() == "json" and not FileAccess.file_exists(target) and not read_json(path).is_empty():
			DirAccess.rename_absolute(path, target)
		else:
			DirAccess.remove_absolute(path)


## Makes a new folder in `root` named after `title` and returns its name, or "" on failure.
static func create_folder(root: String, title: String, fallback: String) -> String:
	var base := _folder_name(title, fallback)
	var folder := base
	var n := 2
	while DirAccess.dir_exists_absolute(root.path_join(folder)):
		folder = "%s_%d" % [base, n]
		n += 1
	if DirAccess.make_dir_recursive_absolute(root.path_join(folder)) != OK:
		return ""
	return folder


## Moves a folder to the trash, or deletes it if there is none or `for_good` is set.
static func delete_folder(path: String, for_good := false) -> Error:
	if not DirAccess.dir_exists_absolute(path):
		return ERR_DOES_NOT_EXIST
	if use_trash and not for_good and _to_trash(path):
		return OK
	for folder in DirAccess.get_directories_at(path):
		delete_folder(path.path_join(folder), true)
	for file in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	return DirAccess.remove_absolute(path)


## The same for one file.
static func delete_file(path: String) -> Error:
	if not FileAccess.file_exists(path):
		return ERR_DOES_NOT_EXIST
	if use_trash and _to_trash(path):
		return OK
	return DirAccess.remove_absolute(path)


static func _to_trash(path: String) -> bool:
	trashed_at = Time.get_ticks_msec()
	var moved := OS.move_to_trash(ProjectSettings.globalize_path(path)) == OK
	trashed_at = Time.get_ticks_msec()
	return moved


## A name for a file in `root` that isn't taken, made from `title`, without the extension.
static func free_file(root: String, title: String, fallback: String, extension: String) -> String:
	var base := _folder_name(title, fallback)
	var out := base
	var n := 2
	while FileAccess.file_exists(root.path_join(out + "." + extension)):
		out = "%s_%d" % [base, n]
		n += 1
	return out


## The metadata of every item in `root` that has any, newest `sort_key` first, with the folder
## name added under `id_key`.
static func list_folders(root: String, id_key: String, sort_key: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(root):
		return out
	for folder in DirAccess.get_directories_at(root):
		var meta := read_json(root.path_join(folder).path_join("meta.json"))
		if not meta.is_empty():
			meta[id_key] = folder
			out.append(meta)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get(sort_key, 0)) > float(b.get(sort_key, 0)))
	return out


## Trimmed display name, at most 48 characters.
static func clean_name(text: String) -> String:
	return text.strip_edges().left(48).strip_edges()


## True if two display names count as the same.
static func same_name(a: String, b: String) -> bool:
	return clean_name(a).to_lower() == clean_name(b).to_lower()


static func now() -> float:
	return Time.get_unix_time_from_system()


## "2026-12-14 09:30" in local time.
static func format_date(unix: float) -> String:
	if unix <= 0.0:
		return "Never"
	var local := int(unix) + int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var d := Time.get_datetime_dict_from_unix_time(local)
	return "%04d-%02d-%02d %02d:%02d" % [d.year, d.month, d.day, d.hour, d.minute]


## "My World!" -> "my_world".
static func _folder_name(text: String, fallback: String) -> String:
	var out := ""
	for c in text.to_lower():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			out += c
		elif not out.is_empty() and not out.ends_with("_"):
			out += "_"
	out = out.left(32).trim_suffix("_")
	return out if not out.is_empty() else fallback
