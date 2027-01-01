class_name LogicPorts
extends RefCounted
## What each part takes and gives for logic, for the editor, the files and the vehicles in the world
## alike. A port is {way ("in" or "out"), key (its end of the part, as LogicKeys has it: "" for the
## first, "/in/Light", "/out/Slider 2"), name, kind, tip}. Processors have as many inputs as are linked
## and the outputs their code names: VehicleDesign and Vehicle find those.
##
## A kind says what a value means, and how the logic tool draws its rings: an input as a ring, an
## output as a smaller shape inside where a ring would be. Any output may go to any input; a link
## between kinds that don't go together is marked (unusual()).
##
##   Number     any number                     round      light grey
##   Switch     on above 0.5, off below        square     orange
##   Fraction   0 to 1                         half full  violet
##   Colour     red, green and blue in one     triangle   teal
##
## A colour is one number, RRRGGGBBB: red, green and blue, each 0 to 255, three digits each.
## 255255255 is white, 255000000 red, 255128000 orange, 0 black (off). In a processor
## rgb(red, green, blue) makes one, red(c), green(c) and blue(c) take it apart.
##
## Colours kept for what comes later: yellow for electricity, blue for fluids, green for shafts.

enum Kind { NUMBER, SWITCH, FRACTION, COLOUR }

const KIND_NAMES: Array[String] = ["Number", "Switch", "Fraction", "Color"]
const KIND_TEXTS: Array[String] = ["any number", "on above 0.5, off below it", "a fraction from 0 to 1",
	"a color, RRRGGGBBB: red, green and blue, each 0 to 255 (255255255 is white, 0 is off)"]
const KIND_COLORS: Array[Color] = [Color(0.86, 0.88, 0.92), Color(1.0, 0.6, 0.18), Color(0.69, 0.5, 1.0), Color(0.3, 0.84, 0.78)]
const SHAFT_COLOR := Color(0.38, 0.8, 0.42)        # kept for shafts
const ELECTRIC_COLOR := Color(1.0, 0.84, 0.25)     # and for electricity
const FLUID_COLOR := Color(0.25, 0.55, 1.0)        # and for fluids
const MOST_SLIDERS := 3
const JOINTS: Array[StringName] = [&"servo", &"servo_3x3", &"hinge", &"hinge_bent", &"hinge_3x3", &"hinge_half", &"hinge_bent_half",
	&"hinge_heavy", &"hinge_heavy_large", &"servo_heavy", &"servo_heavy_turned", &"servo_heavy_large", &"servo_heavy_large_turned",
	&"carriage", &"carriage_heavy"]
const CARRIAGES: Array[StringName] = [&"carriage", &"carriage_heavy"]   # JOINTS that slide, in cells
## Parts with ports, processors too.
const PARTS: Array[StringName] = [&"servo", &"servo_3x3", &"hinge", &"hinge_bent", &"hinge_3x3", &"hinge_half", &"hinge_bent_half",
	&"hinge_heavy", &"hinge_heavy_large", &"servo_heavy", &"servo_heavy_turned", &"servo_heavy_large", &"servo_heavy_large_turned",
	&"carriage", &"carriage_heavy", &"dial", &"knob", &"switch", &"button", &"slider", &"light", &"indicator", &"bulb", &"processor", &"processor_1x2", &"processor_2x2",
	&"crankshaft_small", &"crankshaft_medium", &"crankshaft_large", &"crankshaft_huge", &"radial_small", &"radial_medium", &"radial_large",
	&"gearbox_small", &"transfer_case", &"differential", &"leaf_axle", &"wheel", &"driver_seat"]
## Parts of a drivetrain with ports: what their outputs are called after ("Engine RPM").
const MACHINES := {&"crankshaft_small": "Engine", &"crankshaft_medium": "Engine", &"crankshaft_large": "Engine", &"crankshaft_huge": "Engine",
	&"radial_small": "Engine", &"radial_medium": "Engine", &"radial_large": "Engine",
	&"gearbox_small": "Gearbox", &"transfer_case": "Transfer Case", &"differential": "Differential", &"leaf_axle": "Axle", &"wheel": "Wheel", &"driver_seat": "Seat"}


## Whether a part is a section of an engine.
static func is_engine(id: StringName) -> bool:
	return MACHINES.get(id, "") == "Engine"


static func has_ports(id: StringName) -> bool:
	return id in PARTS


## The ports of a part that isn't a processor. `setting`: (setting: StringName, otherwise) -> its value.
static func of(id: StringName, setting: Callable) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if id in CARRIAGES:
		out.append(_port("in", "", "Position", Kind.NUMBER, "Where to slide to, in blocks from where it was built (ahead: the way its green arrow points)."))
		out.append(_port("out", "", "Position", Kind.NUMBER, "Where it is now, in blocks."))
	elif id in JOINTS:
		var spins := id in [&"servo", &"servo_3x3"]
		out.append(_port("in", "", "Angle", Kind.NUMBER, "The angle to turn to, in degrees%s." % (" (with free spin: its speed, -100 to 100)" if spins else "")))
		out.append(_port("out", "", "Angle", Kind.NUMBER, "Where it is now, in degrees."))
	match id:
		&"dial":
			out.append(_port("in", "", "Value", Kind.NUMBER, "What it shows, between its lowest and highest."))
			out.append(_port("in", "/in/Light", "Backlight", Kind.COLOUR, "The color its face lights up in: RRRGGGBBB, each 0 to 255. Dark while not linked or 0."))
			out.append(_port("out", "", "Value", Kind.NUMBER, "What it shows."))
		&"knob":
			out.append(_port("in", "", "Set", Kind.FRACTION, "Turns it when this changes: 0 to its lowest, 1 to its highest. Players can still turn it."))
			out.append(_port("out", "", "Value", Kind.NUMBER, "Its value, between its lowest and highest."))
		&"switch":
			var three: bool = setting.call(&"three", false) == true
			out.append(_port("in", "", "Set", Kind.NUMBER if three else Kind.SWITCH,
				("Flips it to 0, 1 or 2 when this changes." if three else "Flips it on (above 0.5) or off when this changes.") + " Players can still flip it."))
			out.append(_port("out", "", "Position", Kind.NUMBER if three else Kind.SWITCH, "0, 1 or 2." if three else "0 (off) or 1 (on)."))
		&"button":
			# Controls take one of two kinds of input: Set moves them when what it is given changes
			# (a switch, a toggle button), Press holds them while it is on (a push button).
			if setting.call(&"toggle", false) == true:
				out.append(_port("in", "", "Set", Kind.SWITCH, "Turns it on (above 0.5) or off when this changes. Players can still press it."))
				out.append(_port("out", "", "On", Kind.SWITCH, "1 while it is on, else 0."))
			else:
				out.append(_port("in", "", "Press", Kind.SWITCH, "Holds it down while above 0.5, as if a player held it. Players can still press it."))
				out.append(_port("out", "", "Pressed", Kind.SWITCH, "1 while it is held down, by a player or this input, else 0."))
		&"light", &"indicator", &"bulb":
			# On stands first: where a link let go on its closed plate goes. (Color has the key without an
			# end because it was there first: links in saved vehicles go by it.)
			out.append(_port("in", "/in/On", "On/Off", Kind.SWITCH, "Turns it on (above 0.5) or off, in the color it is painted. While its Color is linked, that alone decides."))
			out.append(_port("in", "", "Color (RGB)", Kind.COLOUR, "Its color and brightness as one number: RRRGGGBBB, each 0 to 255 (255255255 white, 255000000 red, 0 off). Linked, it takes the place of On and of its paint."))
		&"slider":
			for i in slider_count(setting):
				var name := slider_name(setting, i)
				out.append(_port("in", slider_suffix("in", i), name, Kind.FRACTION,
					"Moves %s when this changes: 0 to its lowest, 1 to its highest. Players can still move it." % name))
			for i in slider_count(setting):
				out.append(_port("out", slider_suffix("out", i), slider_name(setting, i), Kind.NUMBER, "Its value, between its lowest and highest."))
		&"differential", &"leaf_axle":
			out.append(_port("in", "", "Lock", Kind.SWITCH, "Locked above 0.5: both sides turn as one. Linked, it takes the place of the option."))
		&"gearbox_small":
			out.append(_port("in", "", "Gear", Kind.NUMBER, "The gear to be in: 1 the lowest, 0 neutral, -1 reverse. It waits until the engine can take it. Linked, it no longer shifts by itself."))
			out.append(_port("out", "", "Gear", Kind.NUMBER, "The gear it is in: 1 the lowest, -1 reverse."))
		&"transfer_case":
			out.append(_port("in", "", "Lock", Kind.SWITCH, "Locked above 0.5: front and back turn as one. Linked, it takes the place of the option."))
			out.append(_port("in", "/in/Low Range", "Low Range", Kind.SWITCH, "In its low range above 0.5, once it is slow enough. Linked, it takes the place of the option."))
			out.append(_port("out", "", "Low Range", Kind.SWITCH, "1 while it is in its low range, else 0."))
		&"wheel":
			out.append(_port("in", "", "Steering", Kind.NUMBER, "The angle to steer to, in degrees: right above 0, left below. Linked, the driver's seat no longer steers it."))
			out.append(_port("in", "/in/Brake", "Brake", Kind.NUMBER, "How hard it brakes, 0 to 100. Linked, the driver's seat no longer brakes it."))
			out.append(_port("out", "", "Speed", Kind.NUMBER, "How fast it rolls, in km/h: below 0 backward."))
		&"driver_seat":
			out.append(_port("out", "", "Steering", Kind.NUMBER, "Where the driver steers: -100 all the way left, 100 all the way right."))
			out.append(_port("out", "/out/Throttle", "Throttle", Kind.NUMBER, "The driver's throttle, 0 to 100."))
			out.append(_port("out", "/out/Brake", "Brake", Kind.NUMBER, "The driver's brake, 0 to 100."))
			out.append(_port("out", "/out/Gear", "Gear", Kind.NUMBER, "The gear the driver picks with the Shift Up and Shift Down keys: 1 the lowest, 0 neutral, -1 reverse. Link it to a gearbox to shift by hand."))
			out.append(_port("out", "/out/Reverse", "Reverse", Kind.SWITCH, "1 while the driver has the vehicle in reverse, else 0."))
			out.append(_port("out", "/out/Handbrake", "Handbrake", Kind.SWITCH, "1 while the handbrake is on, else 0."))
			out.append(_port("out", "/out/Speed", "Speed", Kind.NUMBER, "How fast the vehicle goes, in km/h: below 0 backward."))
	if is_engine(id):
		out.append(_port("in", "", "Throttle", Kind.NUMBER, "0 to 100. Linked, the engine runs by this alone (above 0.5) and the driver's seat no longer moves it. Any part of an engine can take it."))
		out.append(_port("out", "", "RPM", Kind.NUMBER, "Turns a minute of its shaft, 0 while it is off."))
		out.append(_port("out", "/out/Load", "Load", Kind.NUMBER, "How hard it works, 0 to 100."))
	return out


static func _port(way: String, key: String, name: String, kind: Kind, tip: String) -> Dictionary:
	return {"way": way, "key": key, "name": name, "kind": kind, "tip": tip}


## The port of a part (not a processor) at the end `suffix` of its key, {} if it has no such.
static func find(id: StringName, setting: Callable, way: String, suffix: String) -> Dictionary:
	for port in of(id, setting):
		if port.way == way and port.key == suffix:
			return port
	return {}


## Whether a link from an output of `from` kind to an input of `to` kind is out of the ordinary: a
## colour taken as anything else, anything else taken as a colour, a fraction or a number as a switch.
## A number goes anywhere (processors give numbers), and a switch is a fraction too.
static func unusual(from: Kind, to: Kind) -> bool:
	if from == to or from == Kind.NUMBER or to == Kind.NUMBER:
		return false
	return not (from == Kind.SWITCH and to == Kind.FRACTION)


## What an output is called where a processor takes it: a processor's output by its name, a slider
## by its own, a part named with the tune tool by that name, a servo as "Servo angle", a hinge as
## "Hinge angle". `suffix`: the end of its key ("", "/out/Name").
static func source_name(id: StringName, suffix: String, setting: Callable) -> String:
	if LogicKeys.is_processor(id):
		return suffix.substr(5) if suffix.begins_with("/out/") and suffix.length() > 5 else "Nothing"
	if id == &"slider":
		var i := slider_of(suffix)
		return slider_name(setting, i) if i >= 0 else "Nothing"
	if id in LogicKeys.NAMED:
		var name: Variant = setting.call(&"name", "")
		return name if name is String and not name.is_empty() else PartCatalog.title_of(id)
	if id in CARRIAGES:
		return "Carriage position"
	if id in JOINTS:
		return "Servo angle" if id.begins_with("servo") else "Hinge angle"
	if MACHINES.has(id):
		var port := find(id, setting, "out", suffix)
		return "%s %s" % [MACHINES[id], port.name] if not port.is_empty() else "Nothing"
	return "Nothing"


## What an output gives, for those who take it: "(Knob, Value, 0 to 100)". `setting` as for of().
static func describe(id: StringName, suffix: String, setting: Callable) -> String:
	var title := PartCatalog.title_of(id)
	if LogicKeys.is_processor(id):
		return "(%s, %s)" % [title, suffix.substr(5) if suffix.begins_with("/out/") else "Nothing"]
	var port := find(id, setting, "out", suffix)
	if port.is_empty():
		return "(%s)" % title
	var span := ""
	match id:
		&"knob", &"dial", &"slider":
			var i := maxi(slider_of(suffix), 0) if id == &"slider" else 0
			var low := float(setting.call(slider_setting(&"min", i), 0.0))
			var high := float(setting.call(slider_setting(&"max", i), 100.0))
			span = "%s to %s" % [_short(minf(low, high)), _short(maxf(low, high))]
		&"switch":
			span = "0 to 2" if setting.call(&"three", false) == true else "0 or 1"
		&"button":
			span = "0 or 1"
		_:
			if id in CARRIAGES:
				span = "blocks"
			elif id in JOINTS:
				span = "degrees"
			elif MACHINES.has(id):
				span = {"Steering": "-100 to 100", "Throttle": "0 to 100", "Brake": "0 to 100", "Load": "0 to 100", "Speed": "km/h", "RPM": "turns a minute", "Gear": ""}.get(port.name, "0 or 1")
	return "(%s, %s%s)" % [title, port.name, ", " + span if not span.is_empty() else ""]


static func _short(value: float) -> String:
	return str(int(value)) if is_equal_approx(value, roundf(value)) else String.num(value, 2)


# ------------------------------------------------------------------ sliders

static func slider_count(setting: Callable) -> int:
	return clampi(roundi(float(setting.call(&"count", MOST_SLIDERS))), 1, MOST_SLIDERS)


## The end of a slider panel's key for slider `i` (from 0): "" for the first, "/in/Slider 2" ...
static func slider_suffix(way: String, i: int) -> String:
	return "" if i == 0 else "/%s/Slider %d" % [way, i + 1]


## Which slider (from 0) an end of a slider panel's key is, -1 if none.
static func slider_of(suffix: String) -> int:
	if suffix.is_empty():
		return 0
	for i in range(1, MOST_SLIDERS):
		if suffix == slider_suffix("in", i) or suffix == slider_suffix("out", i):
			return i
	return -1


## A slider's own setting: &"min" for the first, &"min_2" for the second ...
static func slider_setting(name: StringName, i: int) -> StringName:
	return name if i == 0 else StringName("%s_%d" % [name, i + 1])


static func slider_name(setting: Callable, i: int) -> String:
	var name: Variant = setting.call(slider_setting(&"name", i), "")
	return name if name is String and not name.is_empty() else "Slider %d" % (i + 1)


# ------------------------------------------------------------------ colours

const MOST_COLOUR := 255255255

## The colour of a number RRRGGGBBB (each 0 to 255; more counts as 255); black below 0.5.
@warning_ignore("integer_division")
static func color_of(value: float) -> Color:
	if not is_finite(value):
		return Color.BLACK
	var number := clampi(roundi(value), 0, MOST_COLOUR)
	return Color(mini(number / 1000000, 255) / 255.0, mini((number / 1000) % 1000, 255) / 255.0, mini(number % 1000, 255) / 255.0)


## The number of a colour.
static func number_of(color: Color) -> int:
	return roundi(clampf(color.r, 0, 1) * 255) * 1000000 + roundi(clampf(color.g, 0, 1) * 255) * 1000 + roundi(clampf(color.b, 0, 1) * 255)
