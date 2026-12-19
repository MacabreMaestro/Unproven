class_name VehicleLibrary
extends RefCounted
## The vehicles saved on this computer, one folder each under `root`: meta.json {name, saved,
## blocks, size} and vehicle.json (VehicleDesign.to_data()). They belong to the player, not to a
## world or a server. So does the vehicle on the workbench (`current()`): every workbench
## everywhere shows the same one, also after the game was closed.

## Tests point this at a scratch folder.
static var root := "user://vehicles"
static var _current: VehicleDesign


## Every saved vehicle, newest first. Each entry is its meta plus "folder".
static func list() -> Array[Dictionary]:
	return Storage.list_folders(root, "folder", "saved")


## The folder of the vehicle with this name, or "".
static func find(vehicle_name: String) -> String:
	for meta in list():
		if Storage.same_name(str(meta.get("name", "")), vehicle_name):
			return meta.folder
	return ""


## Saves it under its name. A vehicle that already has this name is replaced.
static func save(design: VehicleDesign) -> Error:
	design.name = Storage.clean_name(design.name)
	if design.name.is_empty():
		return ERR_INVALID_PARAMETER
	var folder := find(design.name)
	if folder.is_empty():
		folder = Storage.create_folder(root, design.name, "vehicle")
	if folder.is_empty():
		return ERR_CANT_CREATE
	var size := design.bounds().size
	var err := Storage.write_json(root.path_join(folder).path_join("vehicle.json"), design.to_data())
	if err == OK:
		err = Storage.write_json(root.path_join(folder).path_join("meta.json"),
			{"name": design.name, "saved": Storage.now(), "blocks": design.blocks.size(), "size": [size.x, size.y, size.z]})
	if err == OK:
		design.unsaved = false
	return err


static func load_into(design: VehicleDesign, folder: String) -> bool:
	return design.take_data(Storage.read_json(root.path_join(folder).path_join("vehicle.json")))


static func delete(folder: String) -> Error:
	return Storage.delete_folder(root.path_join(folder)) if not folder.is_empty() else ERR_DOES_NOT_EXIST


# ------------------------------------------------------------------ the one being worked on

static func _current_path() -> String:
	return root + "_workbench.json"


static func current() -> VehicleDesign:
	if _current == null:
		_current = VehicleDesign.new()
		var data := Storage.read_json(_current_path())
		if not data.is_empty() and _current.take_data(data):
			_current.unsaved = bool(data.get("unsaved", false))
	return _current


## Keeps it as it is, saved as a vehicle or not.
static func keep_current() -> void:
	if _current == null:
		return
	var data := _current.to_data()
	data["unsaved"] = _current.unsaved
	DirAccess.make_dir_recursive_absolute(root.get_base_dir())
	var err := Storage.write_json(_current_path(), data)
	if err != OK:
		push_error("Keeping the vehicle on the workbench failed: %s" % error_string(err))


## Tests: forgets it, here and on disk.
static func forget_current() -> void:
	_current = null
	DirAccess.remove_absolute(_current_path())
