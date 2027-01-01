class_name DriveText
extends RefCounted
## What a vehicle's drivetrain adds up to, in words: for the editor, from what UnpBuild.get_drive()
## says of its engines, gears and wheels.

const HORSEPOWER := 745.7   # W
const PROBLEMS := {
	&"loose_engine": "An engine's shaft is joined to nothing.",
	&"no_cylinders": "A crankshaft has no cylinders, so it only passes on what turns it. Click it with the Tune tool and choose Edit Engine.",
	&"no_power": "No engine's shaft reaches a gearbox, a transfer case or a differential. What is behind it only rolls.",
	&"turned_round": "The power comes into a differential or a transfer case where it should go out. Turn it round: a differential takes it at its front or back, a transfer case at its upper shaft.",
	&"flat_wheel": "A wheel lies on its side. It can't roll.",
	&"tilted_axle": "An axle or a suspension arm lies on its side or upside down. It is held without springs.",
	&"no_wheels": "An engine's shaft reaches no wheel.",
	&"no_gearbox": "There is no gearbox between an engine and its wheels: it can't reverse, and pulls away slowly.",
	&"uneven_gears": "An engine turns some wheels through a gearbox and others without it, so they work against each other. Leave a gap between the engine and that axle, or put it behind the gearbox.",
	&"weak_gearbox": "A gearbox gets more torque than it can take, so its clutch slips. Stretch it thicker, or put it before what gears the engine down.",
	&"no_seat": "There is no driver's seat, so nobody can drive it.",
}


## Whether a part is of a drivetrain.
static func is_machine(id: StringName) -> bool:
	return LogicPorts.MACHINES.has(id) or id in [&"shaft", &"shaft_corner", &"shaft_tee", &"hub", &"wishbone"]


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
	if info.stepless:
		out.append("Continuously variable gears")
	elif int(info.gears) > 0:
		out.append(_count(int(info.gears), "forward gear"))
	var hardest := {}   # the gearbox closest to what it takes
	for box: Dictionary in info.gearboxes:
		if hardest.is_empty() or float(box.torque) / float(box.takes) > float(hardest.torque) / float(hardest.takes):
			hardest = box
	if not hardest.is_empty() and float(hardest.torque) > 0.0:
		out.append("Gearbox: takes %d N m, gets up to %d" % [roundi(float(hardest.takes)), roundi(float(hardest.torque))])
	if float(info.top_speed) > 0.0:
		out.append("Top speed by its gears: %d km/h" % roundi(float(info.top_speed) * 3.6))
	var said := {}
	for problem: Dictionary in info.problems:   # each kind once
		if not said.has(problem.what):
			said[problem.what] = true
			out.append("• " + str(PROBLEMS.get(problem.what, "")))
	return out


## Whether the wheels a part is or holds have room (UnpBuild.get_wheel_room()), "" for any other part.
static func room(found: Dictionary) -> String:
	if found.is_empty():
		return ""
	var parts := (found.parts as Array).size()
	return "Room for the tire: clear" if parts == 0 else "• The tire goes through %s as it steers or its springs give. They are marked red." % _count(parts, "part") if parts > 1 \
		else "• The tire goes through a part as it steers or its springs give. It is marked red."


static func _count(number: int, what: String) -> String:
	return "%d %s%s" % [number, what, "" if number == 1 else "s"]
