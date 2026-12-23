class_name VehicleLibrary
extends RefCounted
## The vehicles saved on this computer ("builds"), one file each:
##   <root>/<name>.build               the vehicle
##   <root>/thumbnails/<name>.webp     its picture
##   <root>/backups/<name>/<when>.build   how it was before, the newest MOST_BACKUPS
##   <root>/editor                 what is in the editor now, with which saved vehicle it is (if any)
## They belong to the player, not to a world or a server: every editor everywhere shows the same.
## A vehicle's file is only written when the player saves it; the editor keeps its own copy.
##
## A file: MAGIC, a line of JSON about it (name, saved, parts, size, shift, settings, links of its
## parts) that lists can read by itself, then the parts, packed (UnpBuild.to_bytes()).

const MAGIC := 0x42504E55          # "UNPB"
const MOST_BACKUPS := 10
const BACKUP_EVERY := 600.0        # seconds of building between two backups
const MOST_BYTES := 64 * 1024 * 1024

## Tests point this at a scratch folder.
static var root := "user://builds"
static var _current: VehicleDesign
## Vehicles of versions up to 0.1.46 are here: converted once.
static var old_root := "user://vehicles"


## Every saved vehicle, newest first. Each entry: name, saved, parts, size, file.
static func list() -> Array[Dictionary]:
	_convert_old()
	return _list_in(root)


static func _list_in(folder: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(folder):
		return out
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() == "build":
			var meta := read_meta(folder.path_join(file))
			if not meta.is_empty():
				meta["file"] = file.get_basename()
				out.append(meta)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("saved", 0)) > float(b.get("saved", 0)))
	return out


## The file of the vehicle with this name, or "".
static func find(vehicle_name: String) -> String:
	for meta in list():
		if Storage.same_name(str(meta.get("name", "")), vehicle_name):
			return meta.file
	return ""


static func path_of(file: String) -> String:
	return root.path_join(file + ".build")


static func thumbnail_path(file: String) -> String:
	return root.path_join("thumbnails").path_join(file + ".webp")


static func _backup_folder(file: String) -> String:
	return root.path_join("backups").path_join(file)


## Saves it under its name; a new one gets a file of its own.
static func save(design: VehicleDesign) -> Error:
	design.name = Storage.clean_name(design.name)
	if design.name.is_empty():
		return ERR_INVALID_PARAMETER
	if design.file.is_empty():
		design.file = find(design.name)
	if design.file.is_empty():
		design.file = Storage.free_file(root, design.name, "vehicle", "build")
	var err := write_file(path_of(design.file), design)
	if err == OK:
		design.unsaved = false
	return err


static func load_into(design: VehicleDesign, file: String) -> bool:
	return _read_into(design, path_of(file), file)


static func delete(file: String) -> Error:
	if file.is_empty() or not FileAccess.file_exists(path_of(file)):
		return ERR_DOES_NOT_EXIST
	for extra in [thumbnail_path(file)]:
		if FileAccess.file_exists(extra):
			DirAccess.remove_absolute(extra)
	Storage.delete_folder(_backup_folder(file), true)
	return Storage.delete_file(path_of(file))


# ------------------------------------------------------------------ files

static func write_file(path: String, design: VehicleDesign, extra_meta := {}) -> Error:
	var err := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if err != OK:
		return err
	var parts := design.build.to_bytes()
	var size := design.bounds().size
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_32(MAGIC)
	design.prune_extras()
	var meta := {"name": design.name, "saved": Storage.now(), "parts": design.build.get_count(),
		"size": [size.x, size.y, size.z], "shift": [design.shift.x, design.shift.y, design.shift.z], "unsaved": design.unsaved,
		"settings": design.settings, "links": design.links}
	meta.merge(extra_meta)
	file.store_pascal_string(JSON.stringify(meta))
	file.store_32(parts.size())
	file.store_buffer(parts.compress(FileAccess.COMPRESSION_ZSTD))
	err = file.get_error()
	file.close()
	return err if err != OK else Storage.swap_in(path)


## What is written about a vehicle at the beginning of its file, or {}.
static func read_meta(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 16 or file.get_32() != MAGIC:
		return {}
	var said: Variant = JSON.parse_string(file.get_pascal_string())
	return said if said is Dictionary else {}


static func _read_into(design: VehicleDesign, path: String, name_of_file: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 16 or file.get_32() != MAGIC:
		return false
	var meta: Variant = JSON.parse_string(file.get_pascal_string())
	var size := file.get_32()
	if not meta is Dictionary or size > MOST_BYTES:
		return false
	var parts := file.get_buffer(file.get_length() - file.get_position()).decompress(size, FileAccess.COMPRESSION_ZSTD)
	var shift: Variant = meta.get("shift")
	var before := [design.name, design.file, design.shift, design.settings, design.links]
	design.name = str(meta.get("name", ""))
	design.file = name_of_file
	design.shift = Vector3i(int(shift[0]), int(shift[1]), int(shift[2])) if shift is Array and shift.size() == 3 else Vector3i.ZERO
	design.settings = Vehicles._clean_settings(meta.get("settings"))
	design.links = Vehicles._clean_links(meta.get("links"))
	if not design.take_parts(parts):
		design.name = before[0]
		design.file = before[1]
		design.shift = before[2]
		design.settings = before[3]
		design.links = before[4]
		return false
	return true


# ------------------------------------------------------------------ backups

## Keeps the saved file as it is now, before it is written again. Not if it is the newest backup already.
static func back_up(file: String) -> void:
	var path := path_of(file)
	if file.is_empty() or not FileAccess.file_exists(path):
		return
	var folder := _backup_folder(file)
	var known := list_backups(file)
	if not known.is_empty() and float(known[0].get("saved", 0.0)) == float(read_meta(path).get("saved", -1.0)):
		return
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return
	DirAccess.copy_absolute(path, folder.path_join(Storage.free_file(folder, "%d" % int(Storage.now()), "backup", "build") + ".build"))
	for old in list_backups(file).slice(MOST_BACKUPS):
		DirAccess.remove_absolute(folder.path_join(old.file + ".build"))


## The backups of a vehicle, newest first, as list() has them.
static func list_backups(file: String) -> Array[Dictionary]:
	return _list_in(_backup_folder(file))


## Brings a backup back; what is saved now becomes one itself.
static func load_backup(design: VehicleDesign, file: String, backup: String) -> bool:
	back_up(file)
	var name_now := str(read_meta(path_of(file)).get("name", ""))
	if not _read_into(design, _backup_folder(file).path_join(backup + ".build"), file):
		return false
	if not name_now.is_empty():
		design.name = name_now
	return save(design) == OK


# ------------------------------------------------------------------ the one being worked on

static func _current_path() -> String:
	return root.path_join("editor")


static func current() -> VehicleDesign:
	if _current == null:
		_convert_old()
		_current = VehicleDesign.new()
		var path := _current_path()
		if not FileAccess.file_exists(path) and FileAccess.file_exists(root.path_join("workbench")):
			path = root.path_join("workbench")   # as versions up to 0.1.53 called it
		var said := read_meta(path)
		var of_file := str(said.get("of", ""))
		if said.has("parts") and _read_into(_current, path, ""):   # its own copy, saved or not
			_current.file = of_file if FileAccess.file_exists(path_of(of_file)) else ""
			_current.unsaved = bool(said.get("unsaved", false)) or (_current.file.is_empty() and _current.build.get_count() > 0)
		elif not of_file.is_empty():   # up to 0.1.53: only which saved one it is
			load_into(_current, of_file)
	return _current


## Keeps what is in the editor, saved as a vehicle or not, without writing the vehicle's own file.
static func keep_current() -> void:
	if _current == null:
		return
	var err := write_file(_current_path(), _current, {"of": _current.file})
	if err != OK:
		push_error("Keeping the vehicle in the editor failed: %s" % error_string(err))
	elif FileAccess.file_exists(root.path_join("workbench")):
		DirAccess.remove_absolute(root.path_join("workbench"))


## Tests: forgets it, here and on disk.
static func forget_current() -> void:
	_current = null
	if FileAccess.file_exists(_current_path()):
		DirAccess.remove_absolute(_current_path())


# ------------------------------------------------------------------ vehicles of older versions

static func _convert_old() -> void:
	if root != "user://builds" or not DirAccess.dir_exists_absolute(old_root):
		return
	var all_there := true
	for meta in Storage.list_folders(old_root, "folder", "saved"):
		var design := VehicleDesign.new()
		if _take_old(design, Storage.read_json(old_root.path_join(meta.folder).path_join("vehicle.json"))):
			design.name = Storage.clean_name(str(meta.get("name", "Vehicle")))
			design.file = Storage.free_file(root, design.name, "vehicle", "build")
			all_there = write_file(path_of(design.file), design) == OK and all_there
		else:
			all_there = false
	var bench := old_root + "_workbench.json"   # as versions up to 0.1.46 called it
	if FileAccess.file_exists(bench):
		var design := VehicleDesign.new()
		if not FileAccess.file_exists(_current_path()) and _take_old(design, Storage.read_json(bench)):
			design.name = ""
			write_file(_current_path(), design)
	if all_there:   # into the system's trash, in case somebody misses them
		Storage.delete_folder(old_root)
		Storage.delete_file(bench)


static func _take_old(design: VehicleDesign, data: Dictionary) -> bool:
	var parts: Variant = data.get("parts")
	if not parts is Dictionary or not (parts as Dictionary).get("block") is Array:
		return false
	var cells: Array = parts.block
	design.build.clear()
	design.build.begin()
	for i in range(0, cells.size() - 2, 3):
		design.build.place(Vector3i(int(cells[i]), int(cells[i + 1]), int(cells[i + 2])), PartCatalog.number_of(&"block"), 0, false, Vector3i.ZERO, 0xFFFFFF)
	design.build.end(1)
	design.build.forget_steps()
	return design.build.get_count() > 0
