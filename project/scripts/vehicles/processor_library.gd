class_name ProcessorLibrary
extends RefCounted
## Processor programs saved apart from vehicles, to use again in any processor (ProcessorPage):
##
##   <root>/<name>.json   {format, name, code, saved}

const FORMAT := 1

static var root := "user://processors"


## [{name, file, saved}], the newest first.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(root):
		return out
	for file in DirAccess.get_files_at(root):
		if file.get_extension() != "json":
			continue
		var data := Storage.read_json(root.path_join(file))
		if data.get("name") is String and data.get("code") is String:
			out.append({"name": data.name, "file": file.get_basename(), "saved": float(data.get("saved", 0.0))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.saved > b.saved)
	return out


## The file of the program with this name, or "".
static func find(title: String) -> String:
	for one in list():
		if Storage.same_name(one.name, title):
			return one.file
	return ""


## Saves a program under its name (over one of the same name). The file, or "" if it failed.
static func save(title: String, code: String) -> String:
	title = LogicKeys.clean_name(title)
	if title.is_empty() or code.length() > LogicKeys.MOST_CODE:
		return ""
	DirAccess.make_dir_recursive_absolute(root)
	var file := find(title)
	if file.is_empty():
		file = Storage.free_file(root, title, "processor", "json")
	var data := {"format": FORMAT, "name": title, "code": code, "saved": Storage.now()}
	return file if Storage.write_json(root.path_join(file + ".json"), data) == OK else ""


## {name, code} of a saved program, {} if it can't be read.
static func read(file: String) -> Dictionary:
	var data := Storage.read_json(root.path_join(file + ".json"))
	if not (data.get("name") is String and data.get("code") is String) or (data.code as String).length() > LogicKeys.MOST_CODE:
		return {}
	return {"name": LogicKeys.clean_name(data.name), "code": data.code}


static func delete(file: String) -> Error:
	return Storage.delete_file(root.path_join(file + ".json"))
