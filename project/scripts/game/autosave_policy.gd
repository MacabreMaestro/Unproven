class_name AutosavePolicy
extends RefCounted
## Decides when a world is due an autosave: by the clock, and after enough building.

const BLOCK_CHANGES := 50   # blocks placed or removed

var _seconds := 0.0
var _changes := 0


func block_changed() -> void:
	_changes += 1


## Call every frame. Returns why an autosave is due, or "".
func advance(delta: float) -> String:
	_seconds += delta
	var minutes := int(Settings.get_value("gameplay", "autosave_minutes"))
	if _changes >= BLOCK_CHANGES:
		return "Building"
	if minutes > 0 and _seconds >= minutes * 60.0:
		return "Timed"
	return ""


## Call after any save, also a failed one, so it isn't tried again every frame.
func saved() -> void:
	_seconds = 0.0
	_changes = 0
