class_name AutosavePolicy
extends RefCounted
## Decides when a world is due an autosave: by the clock.

var _seconds := 0.0


## Call every frame. Returns why an autosave is due, or "".
func advance(delta: float) -> String:
	_seconds += delta
	var minutes := int(Settings.get_value("gameplay", "autosave_minutes"))
	return "Timed" if minutes > 0 and _seconds >= minutes * 60.0 else ""


## Call after any save, also a failed one, so it isn't tried again every frame.
func saved() -> void:
	_seconds = 0.0
