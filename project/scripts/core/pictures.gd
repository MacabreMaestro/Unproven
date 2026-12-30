class_name Pictures
extends RefCounted
## Pictures the player takes (F12 and photo mode): each is a PNG in FOLDER, named by the time, and
## goes to the clipboard too, ready to be pasted elsewhere. Windows' clipboard is filled by the game
## itself (UnpInfo), macOS' by its own scripting, Linux' by wl-copy or xclip if one is installed.

const FOLDER := "user://pictures"
const TOOLS := {"wl-copy": "wl-copy --type image/png < \"$0\"", "xclip": "xclip -selection clipboard -t image/png -i \"$0\""}


## Where the next one goes: a file that isn't there yet.
static func next_path() -> String:
	DirAccess.make_dir_recursive_absolute(FOLDER)
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-")
	var path := FOLDER.path_join("%s.png" % stamp)
	var n := 2
	while FileAccess.file_exists(path):
		path = FOLDER.path_join("%s (%d).png" % [stamp, n])
		n += 1
	return path


## Compresses and writes it. Takes a moment: for a worker thread.
static func save(image: Image, path: String) -> Error:
	image.convert(Image.FORMAT_RGB8)
	return image.save_png(path)


## Puts a saved picture on the clipboard, on the main thread. False if that can't be done here.
static func copy(image: Image, path: String) -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	match OS.get_name():
		"Windows":
			return Engine.get_singleton(&"UnpInfo").copy_picture(image, FileAccess.get_file_as_bytes(path),
					DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE))
		"macOS":
			return OS.create_process("osascript", ["-e", "on run argv", "-e", "set the clipboard to (read (POSIX file (item 1 of argv)) as «class PNGf»)",
					"-e", "end run", ProjectSettings.globalize_path(path)]) > 0
		"Linux":
			var tools: Array[String] = ["wl-copy", "xclip"]
			if not OS.has_environment("WAYLAND_DISPLAY"):
				tools.reverse()
			for tool in tools:
				if OS.execute("sh", ["-c", "command -v " + tool]) == 0:
					return OS.create_process("sh", ["-c", TOOLS[tool], ProjectSettings.globalize_path(path)]) > 0
	return false
