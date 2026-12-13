extends Node
## Persistent user settings (user://settings.cfg) and default input actions.
## Add a setting: put its default in DEFAULTS and handle it in _apply().

signal changed(section: String, key: String, value: Variant)

# Autoloads preload helpers instead of relying on class_name (robust before the editor's class cache exists).
const _InputActions := preload("res://scripts/core/input_actions.gd")

const PATH := "user://settings.cfg"
const DEFAULTS := {
	"display": {"fullscreen": false, "vsync": true, "max_fps": 0},
	"audio": {"Master": 1.0, "Music": 0.8, "SFX": 1.0, "UI": 1.0},   # keys = audio bus names
}

var _cfg := ConfigFile.new()


func _ready() -> void:
	_InputActions.register_defaults()
	load_settings()
	apply_all()


func load_settings() -> void:
	var err := _cfg.load(PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning("Couldn't read %s (error %d); using defaults." % [PATH, err])


func save() -> void:
	var err := _cfg.save(PATH)
	if err != OK:
		push_warning("Couldn't save %s (error %d)." % [PATH, err])


func get_value(section: String, key: String) -> Variant:
	var defaults: Dictionary = DEFAULTS.get(section, {})
	return _cfg.get_value(section, key, defaults.get(key))


func set_value(section: String, key: String, value: Variant, apply_now: bool = true) -> void:
	_cfg.set_value(section, key, value)
	if apply_now:
		_apply(section, key)
	changed.emit(section, key, value)


func apply_all() -> void:
	for section: String in DEFAULTS:
		var keys: Dictionary = DEFAULTS[section]
		for key: String in keys:
			_apply(section, key)


func _apply(section: String, key: String) -> void:
	var value: Variant = get_value(section, key)
	match section:
		"display":
			if DisplayServer.get_name() == "headless":
				return
			match key:
				"fullscreen":
					DisplayServer.window_set_mode(
						DisplayServer.WINDOW_MODE_FULLSCREEN if value else DisplayServer.WINDOW_MODE_WINDOWED)
				"vsync":
					DisplayServer.window_set_vsync_mode(
						DisplayServer.VSYNC_ENABLED if value else DisplayServer.VSYNC_DISABLED)
				"max_fps":
					Engine.max_fps = int(value)
		"audio":
			var bus := AudioServer.get_bus_index(key)
			if bus >= 0:
				AudioServer.set_bus_volume_db(bus, linear_to_db(clampf(float(value), 0.0, 1.0)))
