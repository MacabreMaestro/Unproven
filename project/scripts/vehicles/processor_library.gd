class_name ProcessorLibrary
extends RefCounted
## Processors saved apart from vehicles, to use again in any processor (ProcessorPage, the
## Processors tab of the parts), and the presets that come with the game:
##
##   <root>/<name>.json   {format, name, code, size, inputs, saved}
##
## `size` is the part it was saved from (LogicKeys.PROCESSORS), `inputs` its own inputs
## ([[name, description], …], LogicKeys). Files of format 1 have neither: any size, inputs named
## after what is linked.

const FORMAT := 2

static var root := "user://processors"
static var _seen := {}             # file -> [modified time, read()]


## [read()] of all saved ones, the newest first.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(root):
		return out
	for file in DirAccess.get_files_at(root):
		if file.get_extension() != "json":
			continue
		var one := _read_kept(file.get_basename())
		if not one.is_empty():
			out.append(one)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.saved > b.saved)
	return out


## A saved one as it was last read, read again only when its file changed.
static func _read_kept(file: String) -> Dictionary:
	var path := root.path_join(file + ".json")
	var time := FileAccess.get_modified_time(path)
	if _seen.has(file) and _seen[file][0] == time:
		return _seen[file][1]
	var one := read(file)
	if _seen.size() > 4000:
		_seen.clear()
	_seen[file] = [time, one]
	return one


## The file of the saved one with this name, or "".
static func find(title: String) -> String:
	for one in list():
		if Storage.same_name(one.name, title):
			return one.file
	return ""


## Saves a processor under its name (over one of the same name). The file, or "" if it failed.
static func save(title: String, code: String, size: StringName, inputs: Array) -> String:
	title = LogicKeys.clean_name(title)
	var own: Variant = LogicKeys.clean_inputs(inputs)
	if title.is_empty() or code.length() > LogicKeys.MOST_CODE or own == null:
		return ""
	DirAccess.make_dir_recursive_absolute(root)
	var file := find(title)
	if file.is_empty():
		file = Storage.free_file(root, title, "processor", "json")
	var data := {"format": FORMAT, "name": title, "code": code, "size": String(size if LogicKeys.is_processor(size) else &"processor"),
		"inputs": own, "saved": Storage.now()}
	_seen.erase(file)
	return file if Storage.write_json(root.path_join(file + ".json"), data) == OK else ""


## {name, code, size, inputs, saved, file, outputs} of a saved one, {} if it can't be read. `size`
## is &"" and `inputs` [] for one of format 1.
static func read(file: String) -> Dictionary:
	return _fitted(Storage.read_json(root.path_join(file + ".json")), file)


static func _fitted(data: Dictionary, file: String) -> Dictionary:
	if not (data.get("name") is String and data.get("code") is String) or (data.code as String).length() > LogicKeys.MOST_CODE:
		return {}
	var size := StringName(str(data.get("size", "")))
	var inputs: Variant = LogicKeys.clean_inputs(data.get("inputs", []))
	var program := UnpProgram.new()
	program.compile(data.code, PackedStringArray())
	return {"name": LogicKeys.clean_name(data.name), "code": data.code, "size": size if LogicKeys.is_processor(size) else &"",
		"inputs": inputs if inputs != null else [], "saved": float(data.get("saved", 0.0)), "file": file, "outputs": program.get_outputs()}


static func delete(file: String) -> Error:
	_seen.erase(file)
	return Storage.delete_file(root.path_join(file + ".json"))


## How large a processor is, to compare: 1, 2 or 4 cells; 0 for none.
static func cells_of(size: StringName) -> int:
	return {&"processor": 1, &"processor_1x2": 2, &"processor_2x2": 4}.get(size, 0)


## "1x1", "1x2", "2x2", or "Any size" for one of format 1.
static func size_text(size: StringName) -> String:
	return {&"processor": "1x1", &"processor_1x2": "1x2", &"processor_2x2": "2x2"}.get(size, "Any size")


# ------------------------------------------------------------------ presets

## Processors that come with the game, as read() gives them (no file): simple ones to start from.
static func presets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for one: Array in PRESETS:
		out.append(_fitted({"name": one[0], "size": String(one[1]), "inputs": one[2], "code": one[3]}, ""))
	return out


## [name (as many letters as its size shows), size, inputs, code]
const PRESETS := [
	["Add", &"processor", [["A", ""], ["B", ""]], "# Gives the sum of its two inputs.\noutput(\"Sum\", input(\"A\") + input(\"B\"))\n"],
	["Sub", &"processor", [["A", ""], ["B", "Taken away from A"]], "# Gives A less B.\noutput(\"Difference\", input(\"A\") - input(\"B\"))\n"],
	["Mult", &"processor", [["A", ""], ["B", ""]], "# Gives its two inputs multiplied.\noutput(\"Product\", input(\"A\") * input(\"B\"))\n"],
	["Pick", &"processor", [["Switch", "Gives A while on, B while off"], ["A", ""], ["B", ""]],
		"# Gives A while the switch is on (above 0.5), else B.\nif input(\"Switch\") > 0.5 {\n\toutput(\"Out\", input(\"A\"))\n} else {\n\toutput(\"Out\", input(\"B\"))\n}\n"],
	["Scale", &"processor_1x2", [["Value", "0 to 100, as a knob gives"]],
		"# Turns 0 to 100 into 0 to 180, for a servo. Change the numbers to suit.\nlet low = 0\nlet high = 180\noutput(\"Angle\", low + (high - low) * input(\"Value\") / 100)\n"],
	["Smooth", &"processor_1x2", [["Value", "Followed smoothly"]],
		"# Follows its input smoothly: a larger speed follows faster.\nlet speed = 3\nkeep now = 0\nnow += (input(\"Value\") - now) * min(1, dt() * speed)\noutput(\"Smooth\", now)\n"],
	["Blinker", &"processor_1x2", [["On", "Blinks while this is on"]],
		"# On for half a second, off for half a second, while its input is on.\nif input(\"On\") > 0.5 {\n\toutput(\"Blink\", floor(time() * 2) % 2)\n} else {\n\toutput(\"Blink\", 0)\n}\n"],
	["Light Test", &"processor_2x2", [["Red", "0 to 255: a knob or slider set from 0 to 255"], ["Green", "0 to 255"], ["Blue", "0 to 255"]],
		"# A colour for lights and dial backlights, from three knobs or sliders of 0 to 255.\n# Link its Colour output to a light's Colour or a dial's Backlight.\noutput(\"Colour\", rgb(input(\"Red\"), input(\"Green\"), input(\"Blue\")))\n"],
	["Colour", &"processor_1x2", [],
		"# One colour for lights and dial backlights: change the three numbers (0 to 255).\noutput(\"Colour\", rgb(255, 180, 90))\n"],
]
