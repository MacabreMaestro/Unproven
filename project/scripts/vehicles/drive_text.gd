class_name DriveText
extends RefCounted
## What a vehicle's drivetrain adds up to, in words: for the editor, from what UnpBuild.get_drive()
## says of its engines, gears and wheels.

const HORSEPOWER := 745.7   # W
const PROBLEMS := {
	&"loose_engine": "An engine's shaft is joined to nothing.",
	&"no_power": "No engine's shaft reaches a gearbox, a differential or an axle. Its wheels only roll.",
	&"turned_round": "The power comes into a differential at one of its sides. Turn it so that the engine's shaft meets its front or back.",
	&"flat_wheel": "A wheel lies on its side. It can't roll.",
	&"tilted_axle": "An axle's springs aren't above it. It is held without springs.",
	&"no_wheels": "An engine's shaft reaches no wheel.",
	&"no_gearbox": "There is no gearbox between an engine and its wheels: it can't reverse, and pulls away slowly.",
	&"uneven_gears": "An engine turns some wheels through a gearbox and others without it, so they work against each other. Leave a gap between the engine and that axle, or put it behind the gearbox.",
	&"no_seat": "There is no driver's seat, so nobody can drive it.",
}


## Whether a part is of a drivetrain.
static func is_machine(id: StringName) -> bool:
	return LogicPorts.MACHINES.has(id) or id in [&"shaft", &"shaft_corner", &"shaft_tee", &"hub"]


static func has_drive(info: Dictionary) -> bool:
	return not (info.engines as Array).is_empty() or not (info.wheels as Array).is_empty()


static func lines(info: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = []
	var engines := (info.engines as Array).size()
	if engines > 0:
		out.append("%s%s, %.1f L, %d hp" % ["%d engines: " % engines if engines > 1 else "Engine: ", _count(int(info.cylinders), "cylinder"), float(info.litres), roundi(float(info.power) / HORSEPOWER)])
	var wheels := (info.wheels as Array).size()
	if wheels > 0:
		out.append("%s: %d driven, %d steered" % [_count(wheels, "wheel"), int(info.driven), int(info.steered)])
	if int(info.gears) > 0:
		out.append(_count(int(info.gears), "forward gear"))
	if float(info.top_speed) > 0.0:
		out.append("Top speed by its gears: %d km/h" % roundi(float(info.top_speed) * 3.6))
	var said := {}
	for problem: Dictionary in info.problems:   # each kind once
		if not said.has(problem.what):
			said[problem.what] = true
			out.append("• " + str(PROBLEMS.get(problem.what, "")))
	return out


static func _count(number: int, what: String) -> String:
	return "%d %s%s" % [number, what, "" if number == 1 else "s"]
