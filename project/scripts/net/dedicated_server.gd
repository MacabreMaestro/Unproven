class_name DedicatedServer
extends RefCounted
## A server: the game without a window, hosting a saved world for everyone (ServerRunner). It is set
## up and watched from a window of its own (scenes/server/server_setup) and runs on without it.
## Server, window and game are separate programs on one computer and talk through small files:
##   config.json  from the window: {slot, how (Net options, with the password), saves (folder)}; the
##                server deletes it
##   status.json  from the server every second: {pid, at, state, problem, slot, name, world, players, ...}
##   stop         from the window: the server saves, closes and goes
##
##   unproven.exe -- --server-setup         the window
##   unproven.exe --headless -- --server    the server, with a config.json waiting
##
## It runs under the Steam account that is signed in on the computer. Whoever sits there can play on
## it too: their game connects to LOCAL_PORT, which only this computer can reach.

const FOLDER := "user://server"
const LOCAL_PORT := 27115
const SILENT_FOR := 20.0   # seconds without a word: it has crashed


static var _last := {}      # what was read from status.json ...
static var _read_at := 0    # ... and when (ticks)


static func is_one() -> bool:
	return "--server" in OS.get_cmdline_user_args()


static func is_setup() -> bool:
	return "--server-setup" in OS.get_cmdline_user_args()


static func _file(name: String) -> String:
	return FOLDER.path_join(name)


## What the server said last, {} if none is running.
static func status() -> Dictionary:
	var said := last_words()
	return said if said.get("state") in ["starting", "running", "stopping"] and Storage.now() - float(said.get("at", 0.0)) < SILENT_FOR else {}


## The same of one that may have ended: then `state` and `problem` say how.
static func last_words() -> Dictionary:
	if Time.get_ticks_msec() - _read_at < 300 and _read_at > 0:
		return _last
	_read_at = Time.get_ticks_msec()
	if not FileAccess.file_exists(_file("status.json")):
		# Between two of its words there is no file for a moment.
		if not _last.is_empty() and Storage.now() - float(_last.get("at", 0.0)) > 3.0:
			_last = {}
		return _last
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(_file("status.json"))) == OK and json.data is Dictionary:
		_last = json.data
	return _last


static func say(words: Dictionary) -> void:
	words["at"] = Storage.now()
	words["pid"] = OS.get_process_id()
	Storage.write_json(_file("status.json"), words)
	_read_at = 0


## The saved world a server on this computer has open; the server itself isn't kept from it.
static func running_slot() -> String:
	return "" if is_one() else str(status().get("slot", ""))


## Starts one. Returns "" or what went wrong; how it gets on is in status().
static func start(slot: String, how: Dictionary) -> String:
	if not status().is_empty():
		return "A server is running on this computer already."
	DirAccess.make_dir_recursive_absolute(FOLDER)
	DirAccess.remove_absolute(_file("stop"))
	if Storage.write_json(_file("config.json"), {"slot": slot, "how": how, "saves": SaveSystem.root}) != OK:
		return "The server's settings could not be written."
	say({"state": "starting", "slot": slot, "name": how.name})
	if _launch(["--headless"], "--server") > 0:
		return ""
	DirAccess.remove_absolute(_file("status.json"))
	return "The server could not be started."


static func open_setup() -> void:
	_launch([], "--server-setup")


## Another copy of this program.
static func _launch(engine: Array, user: String) -> int:
	var args := PackedStringArray(engine)
	if OS.has_feature("editor"):
		args.append_array(["--path", ProjectSettings.globalize_path("res://")])
	args.append_array(["--", user])
	if "--default-settings" in OS.get_cmdline_user_args():
		args.append("--default-settings")
	return OS.create_process(OS.get_executable_path(), args)


## When the game starts: files of a server that is gone. One holds a password if it never started.
static func tidy() -> void:
	if is_one() or is_setup() or not status().is_empty() or not DirAccess.dir_exists_absolute(FOLDER):
		return
	for file in ["config.json", "stop", "config.json.tmp", "status.json.tmp"]:
		if FileAccess.file_exists(_file(file)):
			DirAccess.remove_absolute(_file(file))


## The server: what it is to do, once. The password doesn't stay on the disk.
static func take_config() -> Dictionary:
	var config := Storage.read_json(_file("config.json"))
	DirAccess.remove_absolute(_file("config.json"))
	return config


static func ask_to_stop() -> void:
	var file := FileAccess.open(_file("stop"), FileAccess.WRITE)
	if file:
		file.close()


static func is_asked_to_stop() -> bool:
	return FileAccess.file_exists(_file("stop"))
