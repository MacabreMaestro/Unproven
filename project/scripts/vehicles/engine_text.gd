class_name EngineText
extends RefCounted
## Engines in words, for the Tune panel and the engine's own page (EnginePage): what arrangements of
## cylinders are called, and what an engine adds up to (UnpBuild.get_engine_figures()).
##
## Places are where a cylinder can point, every 30 degrees from the top to the right (UnpBuild.read_setup()).

## [name, places, what it is good for, what an engine of them is called]
const ARRANGEMENTS: Array = [
	["No Cylinders", [], "A bare crankshaft, which only passes on what turns it."],
	["Inline", [0], "One cylinder on top of each section. Narrow and tall.", "Inline %d"],
	["Inverted Inline", [6], "One cylinder under each section.", "Inverted Inline %d"],
	["V 60°", [11, 1], "Two cylinders in a narrow V.", "V%d, 60°"],
	["V 120°", [10, 2], "Two cylinders in a wide, low V.", "V%d, 120°"],
	["Inverted V 60°", [7, 5], "Two cylinders in a narrow V, pointing down.", "Inverted V%d, 60°"],
	["Inverted V 120°", [8, 4], "Two cylinders in a wide V, pointing down.", "Inverted V%d, 120°"],
	["Flat, Upright", [0, 6], "Two cylinders opposite each other, above and below.", "Flat %d, Upright"],
	["Flat", [9, 3], "Two cylinders opposite each other, lying. Fits under a floor.", "Flat %d"],
	["W", [10, 0, 2], "Three cylinders in a fan.", "W%d"],
	["Y", [0, 4, 8], "Three cylinders all around.", "Y%d"],
	["X", [10, 2, 4, 8], "Four cylinders in a cross.", "X%d"],
	["Star", [0, 2, 4, 6, 8, 10], "A cylinder on every side.", "Star %d"],
]
## [name, what it is good for], in the order of Head (C++).
const HEADS: Array = [
	["Overhead Valve", "Push rods up to the valves. Good pull at low speed."],
	["Side Valve", "Light and low. The least power, but the most even pull."],
	["Single Cam", "A camshaft on top. Turns faster, with more power."],
	["Twin Cam", "Two camshafts on top. The most power, at high speed; the weakest when slow."],
]
const SERVICES: Array[String] = ["Air", "Fuel", "Coolant", "Exhaust"]


static func bits_of(places: Array) -> int:
	var out := 0
	for place: int in places:
		out |= 1 << place
	return out


## Which of ARRANGEMENTS these places (bits) are, -1 for none of them.
static func arrangement_of(places: int) -> int:
	for i in ARRANGEMENTS.size():
		if bits_of(ARRANGEMENTS[i][1]) == places:
			return i
	return -1


## What an engine is called by its sections ([UnpBuild.read_setup()]): "V12, 60°", "Radial 9, 2 Rows".
static func name_of(layouts: Array) -> String:
	var cylinders := 0
	var same := true
	for layout: Dictionary in layouts:
		cylinders += int(layout.cylinders)
		same = same and int(layout.places) == int(layouts[0].places) and int(layout.cylinders) == int(layouts[0].cylinders)
	if cylinders == 0:
		return "Crankshaft Without Cylinders"
	if same and bool(layouts[0].radial):
		return "Radial %d" % int(layouts[0].cylinders) + (", %d Rows" % layouts.size() if layouts.size() > 1 else "")
	var which := arrangement_of(int(layouts[0].places)) if same and not bool(layouts[0].radial) else -1
	return String(ARRANGEMENTS[which][3]) % cylinders if which > 0 else "Engine of %d" % cylinders


## [[what, value]] of what an engine adds up to.
static func rows(figures: Dictionary, sections: int) -> Array:
	var out: Array = [["Sections", str(sections)], ["Cylinders", str(int(figures.cylinders))]]
	if int(figures.cylinders) > 0:
		out.append_array([
			["Displacement", "%s L" % _short(float(figures.litres))],
			["Max Power", "%s hp (%s kW)" % [PartCatalog.grouped(roundi(float(figures.power) / DriveText.HORSEPOWER)), PartCatalog.grouped(roundi(float(figures.power) / 1000.0))]],
			["Max Torque", "%s N m" % PartCatalog.grouped(roundi(float(figures.torque)))],
			["Speed", "%s to %s rpm" % [PartCatalog.grouped(roundi(float(figures.idle))), PartCatalog.grouped(roundi(float(figures.limit)))]],
		])
	out.append(["Weight", PartCatalog.mass_text(float(figures.weight))])
	return out


## [[which, how many cylinders have it, of how many that can]] of an engine's manifolds.
static func manifolds(figures: Dictionary) -> Array:
	var out: Array = []
	if int(figures.cylinders) > 0:
		for i in SERVICES.size():
			var of := int(figures.liquid) if i == 2 else int(figures.cylinders)
			if of > 0:
				out.append([SERVICES[i], int(figures.served[i]), of])
	return out


static func _short(value: float) -> String:
	return ("%.2f" % value).trim_suffix("0") if value < 10.0 else PartCatalog.grouped(roundi(value))
