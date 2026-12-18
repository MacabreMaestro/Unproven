class_name PerfStats
extends RefCounted
## What each part of the game costs, for the performance overlay (F1, F2). Any system can report:
##
##   PerfStats.count(&"Grass and stones", &"instances", n)      # a number worth seeing
##   var t := PerfStats.begin()  ...  PerfStats.end(&"Weather", t)   # CPU time this frame
##
## Nothing is measured unless the overlay is open (`enabled`), so reports cost next to nothing.
## A new system needs no other change: its name shows up in the breakdown by itself.

static var enabled := false

## Section name -> {"ms": CPU milliseconds this frame, counts by name...}
static var _now := {}
static var _last := {}
static var _frame := -1


## Start of a timed piece of work (0 when the overlay is closed).
static func begin() -> int:
	return Time.get_ticks_usec() if enabled else 0


static func end(section: StringName, started: int) -> void:
	if not enabled or started == 0:
		return
	_roll()
	var values: Dictionary = _now.get_or_add(section, {})
	values[&"ms"] = float(values.get(&"ms", 0.0)) + float(Time.get_ticks_usec() - started) / 1000.0


static func count(section: StringName, what: StringName, value: float) -> void:
	if not enabled:
		return
	_roll()
	var values: Dictionary = _now.get_or_add(section, {})
	values[what] = value


## Everything reported during the last whole frame.
static func last_frame() -> Dictionary:
	_roll()
	return _last


static func _roll() -> void:
	var frame := Engine.get_process_frames()
	if frame != _frame:
		_frame = frame
		_last = _now
		_now = {}
