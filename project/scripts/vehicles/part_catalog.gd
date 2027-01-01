class_name PartCatalog
extends RefCounted
## Everything vehicles can be built from, as the inventory lists it. The geometry is in C++
## (src/core/building/parts.cpp) under the same id.
##
## Add a part: its shape there, one line here (and in FAMILIES if it is a size of another). A
## description is one or two short sentences with the words somebody would look for it by, and no
## words that belong to other parts: search() goes by them.

const ALL := "All"
## Tabs of the inventory, in this order.
const SECTIONS: Array[String] = [ALL, "Blocks", "Decoration", "Mechanical", "Drivetrain", "Controls", "Fluid"]

## id -> [name, section, description]
const PARTS := {
	&"block": ["Block", "Blocks", "A solid cube, 0.2 m wide. The basis of every hull."],
	&"wedge": ["Wedge 1x1", "Blocks", "A slope of 45 degrees. Smooths edges and noses."],
	&"wedge_1x2": ["Wedge 1x2", "Blocks", "A slope two cubes long. Ramps and noses."],
	&"wedge_1x4": ["Wedge 1x4", "Blocks", "A gentle slope four cubes long. Ramps and wings."],
	&"wedge_1x8": ["Wedge 1x8", "Blocks", "A very gentle slope eight cubes long. Long ramps and hulls."],
	&"corner": ["Corner 1x1", "Blocks", "Joins two slopes around the outside of a corner."],
	&"corner_2x2": ["Corner 2x2", "Blocks", "Joins two slopes two cubes long around the outside of a corner."],
	&"corner_4x4": ["Corner 4x4", "Blocks", "Joins two slopes four cubes long around the outside of a corner."],
	&"corner_8x8": ["Corner 8x8", "Blocks", "Joins two slopes eight cubes long around the outside of a corner."],
	&"corner_1x2": ["Corner 1x2", "Blocks", "Joins a steep slope and one two cubes long around the outside of a corner."],
	&"corner_2x4": ["Corner 2x4", "Blocks", "Joins slopes two and four cubes long around the outside of a corner."],
	&"corner_4x8": ["Corner 4x8", "Blocks", "Joins slopes four and eight cubes long around the outside of a corner."],
	&"inner_corner": ["Inner Corner 1x1", "Blocks", "Joins two slopes on the inside of a corner."],
	&"inner_corner_2x2": ["Inner Corner 2x2", "Blocks", "Joins two slopes two cubes long on the inside of a corner."],
	&"inner_corner_4x4": ["Inner Corner 4x4", "Blocks", "Joins two slopes four cubes long on the inside of a corner."],
	&"inner_corner_8x8": ["Inner Corner 8x8", "Blocks", "Joins two slopes eight cubes long on the inside of a corner."],
	&"inner_corner_1x2": ["Inner Corner 1x2", "Blocks", "Joins a steep slope and one two cubes long on the inside of a corner."],
	&"inner_corner_2x4": ["Inner Corner 2x4", "Blocks", "Joins slopes two and four cubes long on the inside of a corner."],
	&"inner_corner_4x8": ["Inner Corner 4x8", "Blocks", "Joins slopes four and eight cubes long on the inside of a corner."],
	&"pyramid": ["Pyramid 1x1", "Blocks", "A tip where three slopes meet. Rounds off corners of a hull."],
	&"pyramid_1x2": ["Pyramid 1x2", "Blocks", "A tip where three slopes meet, two cubes long."],
	&"pyramid_1x4": ["Pyramid 1x4", "Blocks", "A tip where three slopes meet, four cubes long."],
	&"pyramid_1x8": ["Pyramid 1x8", "Blocks", "A tip where three slopes meet, eight cubes long."],
	&"pyramid_2x2": ["Pyramid 2x2", "Blocks", "A tip where three slopes meet, two cubes wide each way."],
	&"inverse_pyramid": ["Inverse Pyramid 1x1", "Blocks", "A block with a pyramid's tip cut off. Fills the gaps between pyramids on a slanted face."],
	&"inverse_pyramid_1x2": ["Inverse Pyramid 1x2", "Blocks", "A block two cubes long with a pyramid's tip cut off."],
	&"inverse_pyramid_1x4": ["Inverse Pyramid 1x4", "Blocks", "A block four cubes long with a pyramid's tip cut off."],
	&"inverse_pyramid_1x8": ["Inverse Pyramid 1x8", "Blocks", "A block eight cubes long with a pyramid's tip cut off."],
	&"inverse_pyramid_2x2": ["Inverse Pyramid 2x2", "Blocks", "A block two cubes wide each way with a pyramid's tip cut off."],
	&"panel": ["Panel", "Blocks", "A thin wall, half a cube thick. Stretch it along its face for walls, floors and partitions."],
	&"panel_triangle": ["Triangle Panel", "Blocks", "A thin wall in the shape of a right triangle, half a cube thick. Gable ends and sloped walls."],
	&"panel_mitre": ["Mitred Panel", "Blocks", "A thin wall cut at 45 degrees at one end. Two in one cube make the square corner of two walls."],
	&"panel_slope": ["Sloped Panel", "Blocks", "A thin wall at 45 degrees across a cube, flush with the slope of a wedge. Its ends meet straight panels."],
	&"panel_tip": ["Panel Corner", "Blocks", "A small triangle, a cube long, that fills the inside corner where two thin walls meet."],
	&"panel_thin": ["Thin Panel", "Blocks", "A wall a quarter of a cube thick (5 cm). Stretch it along its face for skins, wings and light walls."],
	&"panel_thin_triangle": ["Thin Triangle Panel", "Blocks", "A thin wall in the shape of a right triangle, a quarter of a cube thick."],
	&"panel_thin_mitre": ["Thin Mitred Panel", "Blocks", "A thin wall cut at 45 degrees at one end. Two in one cube make the square corner of two thin walls."],
	&"stairs": ["Stairs", "Blocks", "One step between slanted side plates. Stack them a cube up and back for a smooth flight; stretch them wider or deeper."],
	&"stairs_top": ["Stairs, Top", "Blocks", "The last step of a flight, one cube deep, up to a floor or deck at the top of its cube."],
	&"stairs_wide": ["Wide Stairs", "Blocks", "Stairs three cubes wide: one step between slanted side plates."],
	&"stairs_wide_top": ["Wide Stairs, Top", "Blocks", "The last step of a wide flight, one cube deep."],
	&"handle": ["Grab Handle", "Blocks", "A round rung to climb by, on a wall or free. Three in a column, or two a cube apart, make a ladder."],
	&"handle_wide": ["Wide Grab Handle", "Blocks", "A grab handle three cubes wide, climbed hand over hand. Stack them for a ladder."],
	&"ladder": ["Ladder", "Blocks", "Two rails and a rung, three cubes wide. Stack them for a ladder of any height."],
	&"glass": ["Glass", "Blocks", "A clear pane flush with the side of its cube. Stretch it for large windows; panes side by side join with no seam."],
	&"glass_triangle": ["Triangle Glass", "Blocks", "A clear pane in the shape of a right triangle, flush with the side of its cube."],
	&"glass_slope": ["Sloped Glass 1x1", "Blocks", "A clear pane in the place of a wedge's slope. Stretch it to any length or height; its ends stay a quarter of a cube thick."],
	&"glass_slope_1x2": ["Sloped Glass 1x2", "Blocks", "A clear pane in the place of the slope of a wedge two cubes long."],
	&"glass_slope_1x4": ["Sloped Glass 1x4", "Blocks", "A clear pane in the place of the slope of a wedge four cubes long."],
	&"glass_slope_1x8": ["Sloped Glass 1x8", "Blocks", "A clear pane in the place of the slope of a wedge eight cubes long."],
	&"glass_corner": ["Corner Glass", "Blocks", "Clear panes in the place of the two slopes of a corner block. Stretch it to fit larger corners."],
	&"glass_pyramid": ["Pyramid Glass", "Blocks", "A clear pane in the place of the slope of a pyramid. Stretch it to fit larger pyramids."],
	&"frame": ["Frame", "Blocks", "A window frame for an edge of glass, or across a pane between cubes. Where two frames meet, the corner can be painted alone."],
	&"servo": ["Servo 1x1", "Mechanical", "Turns its round head to an angle, or spins it. Full strength holds about 550 blocks 5 cubes from its axis."],
	&"servo_3x3": ["Servo 3x3", "Mechanical", "A servo with a head two cubes across, twice as strong: about 1,100 blocks 5 cubes out. Turntables, wheels, turrets."],
	&"hinge": ["Hinge 1x1", "Mechanical", "Swings what is on its top up to 90 degrees either way: about 550 blocks 5 cubes out at full strength. Doors, hatches."],
	&"hinge_bent": ["Bent Hinge 1x1", "Mechanical", "A hinge folded at a right angle that opens up to 180 degrees one way. Lids and tailgates."],
	&"hinge_3x3": ["Hinge 3x3", "Mechanical", "A strip of three that swings up to 90 degrees either way, twice as strong as a small hinge: about 1,100 blocks 5 cubes out."],
	&"hinge_half": ["One-Way Hinge 1x1", "Mechanical", "A hinge that swings up to 90 degrees to one side only, closed flush on the other. Paint the cover."],
	&"hinge_heavy": ["Heavy Duty Hinge 1x3", "Mechanical", "A piston folds its end cube up to 90 degrees over its flat top, which stays sealed. About 900 blocks 5 cubes out."],
	&"hinge_heavy_large": ["Heavy Duty Hinge 3x4", "Mechanical", "Three wide, two high: two pistons fold its end up to 90 degrees over its flat top. About 4,400 blocks 5 cubes out."],
	&"servo_heavy": ["Heavy Duty Servo 3x3", "Mechanical", "Four hydraulic cylinders turn its round head up to 90 degrees either way. About 2,200 blocks 5 cubes out."],
	&"servo_heavy_turned": ["Heavy Duty Servo 3x3, Turned", "Mechanical", "A heavy duty servo built turned left: it turns up to 180 degrees right. Mirror it for the other way."],
	&"servo_heavy_large": ["Heavy Duty Servo 5x5", "Mechanical", "Four hydraulic cylinders turn the round head of a 5x5 base up to 90 degrees either way. About 7,300 blocks 5 cubes out."],
	&"servo_heavy_large_turned": ["Heavy Duty Servo 5x5, Turned", "Mechanical", "The large heavy duty servo built turned left: it turns up to 180 degrees right. Mirror it for the other way."],
	&"track": ["Track", "Mechanical", "A rail that carriages slide along, as long as it is stretched. Put it in line with a carriage."],
	&"track_heavy": ["Heavy Duty Track", "Mechanical", "Three wide: two hydraulic cylinders side by side, as long as stretched, that heavy duty carriages slide along."],
	&"carriage": ["Carriage", "Mechanical", "A track and a block that slides along it and the tracks in line with it; build on the block. Pushes about 360 blocks."],
	&"carriage_heavy": ["Heavy Duty Carriage", "Mechanical", "Three wide: a heavy duty track and a block that slides along it and the tracks in line. Pushes about 1,800 blocks."],
	&"hinge_bent_half": ["One-Way Bent Hinge 1x1", "Mechanical", "A hinge folded at a right angle that opens flat and no further, closed flush on its back."],
	&"crankshaft_small": ["Small Crankshaft", "Drivetrain", "One section of an engine, for 0.75 L cylinders. Join them end to end; the Tune tool gives them cylinders."],
	&"crankshaft_medium": ["Medium Crankshaft", "Drivetrain", "For cylinders of 6 L: heavy trucks, boats and generators. Three cubes across, and slower than a small one."],
	&"crankshaft_large": ["Large Crankshaft", "Drivetrain", "For cylinders of 20 L: ships and large generators. Five cubes across."],
	&"crankshaft_huge": ["Huge Crankshaft", "Drivetrain", "For cylinders of 95 L: the slow, strong engines of massive ships. Seven cubes across."],
	&"radial_small": ["Small Radial Crankshaft", "Drivetrain", "A section with cylinders of 0.75 L all around it: 3 to 9, chosen with the Tune tool. Put sections end to end for more rows."],
	&"radial_medium": ["Medium Radial Crankshaft", "Drivetrain", "A section with cylinders of 6 L all around it: 3 to 11, chosen with the Tune tool."],
	&"radial_large": ["Large Radial Crankshaft", "Drivetrain", "A section with cylinders of 20 L all around it: 3 to 13, chosen with the Tune tool."],
	&"manifold_air": ["Air Manifold", "Drivetrain", "Goes on the intake side of a bank of cylinders. 10% more power with it on every cylinder."],
	&"manifold_fuel": ["Fuel Manifold", "Drivetrain", "Goes on the intake side, under the air manifold. 8% more power with it on every cylinder."],
	&"manifold_coolant": ["Coolant Manifold", "Drivetrain", "Goes on liquid-cooled cylinders, which have 15% more power with it and 20% less without it."],
	&"manifold_exhaust": ["Exhaust Manifold", "Drivetrain", "Goes on the exhaust side of a bank of cylinders. 7% more power and a quieter engine with it on every cylinder."],
	&"gearbox_small": ["Gearbox", "Drivetrain", "Shifts by itself or as told, and reverses. Longer has more gears, thicker takes more torque. Goes between engine and wheels."],
	&"shaft": ["Shaft", "Drivetrain", "Carries an engine's power along a line. Stretch it as long as it is needed."],
	&"shaft_corner": ["Shaft Corner", "Drivetrain", "Bevel gears that lead a shaft round by 90 degrees."],
	&"shaft_tee": ["Shaft Tee", "Drivetrain", "Bevel gears that branch a second shaft off a straight one."],
	&"differential": ["Differential", "Drivetrain", "Splits a shaft's power between two sides, so that the wheels can turn at different speeds. For wheels on hubs."],
	&"transfer_case": ["Transfer Case", "Drivetrain", "Splits a gearbox's power between a front and a back axle, for driving on all wheels. It has a low range for steep ground."],
	&"leaf_axle": ["Leaf Spring Axle", "Drivetrain", "A differential in a beam with a hub at each end, on leaf springs. Stretch it wider; a wheel goes on each hub."],
	&"wishbone": ["Suspension Arm", "Drivetrain", "Lets one wheel go up and down by itself, on a coil spring. A shaft into its back drives the wheel."],
	&"hub": ["Wheel Hub", "Drivetrain", "Holds one wheel without springs. It can steer, and a shaft into its back drives it."],
	&"wheel": ["Wheel", "Drivetrain", "A tire on a rim, for a hub or an axle. Stretch it from 0.6 to 3 m across and up to 1 m wide."],
	&"driver_seat": ["Driver's Seat", "Controls", "Sit in it to drive: throttle, brakes and steering reach the engine and wheels by themselves. Forward is where it faces."],
	&"dial": ["Dial", "Controls", "A round control with a pointer: turned by the player or by logic, it gives a value."],
	&"knob": ["Knob", "Controls", "A small knob turned with the vehicle controls. Gives a value between its lowest and highest."],
	&"switch": ["Switch", "Controls", "Flipped with Use; a rocker, toggle or lever (tune tool). Gives 0 or 1, or with three positions 0, 1 or 2."],
	&"button": ["Button", "Controls", "Pressed with Use; round, square or mushroom (tune tool). Gives 1 while held, or as a toggle until pressed again."],
	&"slider": ["Slider Panel", "Controls", "Up to three sliders moved with the vehicle controls. Each gives a value between its lowest and highest."],
	&"light": ["Light", "Controls", "A round lamp sunk into a block. It shines all round, or as a spotlight (tune tool). On/Off lights it in the color it is painted: tint its glass with the paint tool. Color (RGB) takes one number instead, RRRGGGBBB: red, green and blue, three digits each, from 000 to 255. 255000000 is red, 000255000 green, 000000255 blue, 255255000 yellow, 255255255 white and 0 dark. While something is linked to it, it takes the place of On/Off and of the paint."],
	&"indicator": ["Indicator", "Controls", "A small round, square or triangular lens that glows but lights nothing. Dashboards and warnings. On/Off lights it in the color it is painted: tint its lens with the paint tool. Color (RGB) takes one number instead, RRRGGGBBB: red, green and blue, three digits each, from 000 to 255. 255000000 is red, 000255000 green, 000000255 blue, 255255000 yellow, 255255255 white and 0 dark. While something is linked to it, it takes the place of On/Off and of the paint."],
	&"bulb": ["Bulb", "Controls", "An exposed bulb on a small socket, bare or in a cage. It lights what is around it. On/Off lights it in the color it is painted: tint its glass with the paint tool. Color (RGB) takes one number instead, RRRGGGBBB: red, green and blue, three digits each, from 000 to 255. 255000000 is red, 000255000 green, 000000255 blue, 255255000 yellow, 255255255 white and 0 dark. While something is linked to it, it takes the place of On/Off and of the paint."],
	&"processor": ["Processor", "Controls", "A small computer: a program of your own works out what it gives from what it takes."],
	&"processor_1x2": ["Processor 1x2", "Controls", "A larger processor, one cube by two, with room for a longer name."],
	&"processor_2x2": ["Processor 2x2", "Controls", "A large processor, two cubes by two, with room for many pins."],
	&"pipe_small": ["Small Pipe", "Fluid", "A thin round tube, 0.1 m across. Rails, handles, masts."],
	&"pipe_small_bend": ["Small Pipe Bend", "Fluid", "Turns a thin round tube by 90 degrees. An elbow."],
	&"pipe_large": ["Large Pipe", "Fluid", "A thick round tube, 0.2 m across. Axles, barrels, chimneys."],
	&"pipe_large_bend": ["Large Pipe Bend", "Fluid", "Turns a thick round tube by 90 degrees. An elbow."],
	&"pipe_small_end": ["Small Pipe End", "Fluid", "A thin pipe junction: closes a pipe with a round knot."],
	&"pipe_small_tee": ["Small Pipe Tee", "Fluid", "A thin pipe junction: a straight run with one branch to the side."],
	&"pipe_small_corner": ["Small Pipe Corner", "Fluid", "A thin pipe junction: three ways at right angles to each other."],
	&"pipe_small_cross": ["Small Pipe Cross", "Fluid", "A thin pipe junction: four ways in one flat cross."],
	&"pipe_small_tee_corner": ["Small Pipe Tee Corner", "Fluid", "A thin pipe junction: a straight run with two branches at right angles to each other."],
	&"pipe_small_five": ["Small Pipe 5-Way", "Fluid", "A thin pipe junction: five ways: all but one side."],
	&"pipe_small_six": ["Small Pipe 6-Way", "Fluid", "A thin pipe junction: all six ways."],
	&"pipe_large_end": ["Large Pipe End", "Fluid", "A thick pipe junction: closes a pipe with a round knot."],
	&"pipe_large_tee": ["Large Pipe Tee", "Fluid", "A thick pipe junction: a straight run with one branch to the side."],
	&"pipe_large_corner": ["Large Pipe Corner", "Fluid", "A thick pipe junction: three ways at right angles to each other."],
	&"pipe_large_cross": ["Large Pipe Cross", "Fluid", "A thick pipe junction: four ways in one flat cross."],
	&"pipe_large_tee_corner": ["Large Pipe Tee Corner", "Fluid", "A thick pipe junction: a straight run with two branches at right angles to each other."],
	&"pipe_large_five": ["Large Pipe 5-Way", "Fluid", "A thick pipe junction: five ways: all but one side."],
	&"pipe_large_six": ["Large Pipe 6-Way", "Fluid", "A thick pipe junction: all six ways."],
}

## Parts that are sizes of one another, the one shown in the inventory first.
const FAMILIES := {
	&"wedge": [&"wedge", &"wedge_1x2", &"wedge_1x4", &"wedge_1x8"],
	&"corner": [&"corner", &"corner_2x2", &"corner_4x4", &"corner_8x8", &"corner_1x2", &"corner_2x4", &"corner_4x8"],
	&"inner_corner": [&"inner_corner", &"inner_corner_2x2", &"inner_corner_4x4", &"inner_corner_8x8", &"inner_corner_1x2",
		&"inner_corner_2x4", &"inner_corner_4x8"],
	&"pyramid": [&"pyramid", &"pyramid_1x2", &"pyramid_1x4", &"pyramid_1x8", &"pyramid_2x2"],
	&"inverse_pyramid": [&"inverse_pyramid", &"inverse_pyramid_1x2", &"inverse_pyramid_1x4", &"inverse_pyramid_1x8", &"inverse_pyramid_2x2"],
	&"servo": [&"servo", &"servo_3x3"],
	&"panel": [&"panel", &"panel_triangle", &"panel_mitre", &"panel_slope", &"panel_tip"],
	&"panel_thin": [&"panel_thin", &"panel_thin_triangle", &"panel_thin_mitre"],
	&"stairs": [&"stairs", &"stairs_top", &"stairs_wide", &"stairs_wide_top"],
	&"handle": [&"handle", &"handle_wide", &"ladder"],
	&"glass": [&"glass", &"glass_triangle", &"glass_slope", &"glass_slope_1x2", &"glass_slope_1x4", &"glass_slope_1x8", &"glass_corner", &"glass_pyramid"],
	&"processor": [&"processor", &"processor_1x2", &"processor_2x2"],
	&"hinge": [&"hinge", &"hinge_bent", &"hinge_3x3", &"hinge_half", &"hinge_bent_half"],
	&"hinge_heavy": [&"hinge_heavy", &"hinge_heavy_large"],
	&"servo_heavy": [&"servo_heavy", &"servo_heavy_turned", &"servo_heavy_large", &"servo_heavy_large_turned"],
	&"track": [&"track", &"track_heavy"],
	&"carriage": [&"carriage", &"carriage_heavy"],
	&"crankshaft_small": [&"crankshaft_small", &"crankshaft_medium", &"crankshaft_large", &"crankshaft_huge"],
	&"radial_small": [&"radial_small", &"radial_medium", &"radial_large"],
	&"shaft": [&"shaft", &"shaft_corner", &"shaft_tee"],
	&"pipe_small": [&"pipe_small", &"pipe_small_bend", &"pipe_small_end", &"pipe_small_tee", &"pipe_small_corner", &"pipe_small_cross",
		&"pipe_small_tee_corner", &"pipe_small_five", &"pipe_small_six"],
	&"pipe_large": [&"pipe_large", &"pipe_large_bend", &"pipe_large_end", &"pipe_large_tee", &"pipe_large_corner", &"pipe_large_cross",
		&"pipe_large_tee_corner", &"pipe_large_five", &"pipe_large_six"],
}

const BLOCK_MASS := 2.24   # kg of a block in the world: a cube of 0.2 m at Vehicles.DENSITY (280 kg/m^3, light alloy)
## What parts are made of, by number (UnpBuild.set_material(); how heavy: UnpBuild.get_material_density()):
## [name, what it is, its color in the Material tool].
const MATERIALS: Array = [
	["Light Alloy", "A thin skin on a frame. Light, and what new parts are made of.", Color(0.8, 0.82, 0.86)],
	["Wood", "Solid wood: about twice as heavy as light alloy. It floats.", Color(0.78, 0.52, 0.26)],
	["Aluminum", "Solid aluminum: nearly ten times as heavy as light alloy. It sinks.", Color(0.45, 0.78, 1.0)],
	["Steel", "Solid steel: 28 times as heavy as light alloy. Ballast and keels.", Color(0.95, 0.3, 0.35)],
]
static var _numbers := {}   # id -> its number in C++


## The part's number for UnpBuild, -1 if there is no such part.
static func number_of(id: StringName) -> int:
	if _numbers.is_empty():
		var shapes := UnpBuild.get_shapes()
		for i in shapes.size():
			_numbers[StringName(shapes[i])] = i
	return _numbers.get(id, -1)


## The id the inventory knows a part by: every frame (frame_*, one for each edge of each glass in C++)
## is the frame, and a part there no longer is (UnpBuild.get_retired()) what it is now.
static func catalog_id(id: StringName) -> StringName:
	if String(id).begins_with("frame_"):
		return &"frame"
	if not PARTS.has(id):
		var now := UnpBuild.get_retired(id)
		return StringName(now[0]) if not now.is_empty() else id
	return id


## N m a servo or hinge turns with at strength 100 (Shape::torque in C++), 0 for other parts.
static func torque_of(id: StringName) -> float:
	var number := number_of(id)
	return float(UnpBuild.get_shape_info(number).get("torque", 0.0)) if number >= 0 else 0.0


## How strong a servo or hinge is at `strength` (0 to 100), as the tune tool tells it: its torque and
## roughly how many blocks (BLOCK_MASS each) it holds level 5 cubes (1 m) from its axis; a carriage
## its force, and how many it pushes up.
static func strength_text(id: StringName, strength: float) -> String:
	var torque := torque_of(id) * clampf(strength, 0.0, 100.0) * 0.01
	if id in [&"carriage", &"carriage_heavy"]:   # a force, in N: what it pushes straight up
		return "%s N: pushes about %s blocks straight up." % [grouped(roundi(torque)), grouped(roundi(torque / (BLOCK_MASS * 9.81)))]
	var blocks := roundi(torque / (BLOCK_MASS * 9.81))
	return "%s N m: holds about %s blocks 5 cubes from its axis." % [grouped(roundi(torque)), grouped(blocks)]


## A mass for people to read: "2,240 kg".
static func mass_text(kg: float) -> String:
	return "%s kg" % grouped(roundi(kg))


static func grouped(number: int) -> String:
	var text := str(absi(number))
	var out := ""
	while text.length() > 3:
		out = "," + text.right(3) + out
		text = text.left(text.length() - 3)
	return ("-" if number < 0 else "") + text + out


static func title_of(id: StringName) -> String:
	id = catalog_id(id)
	return PARTS[id][0] if PARTS.has(id) else ""


static func description_of(id: StringName) -> String:
	id = catalog_id(id)
	return PARTS[id][2] if PARTS.has(id) else ""


## The id of a part's number, &"" if there is none.
static func id_of(number: int) -> StringName:
	var shapes := UnpBuild.get_shapes()
	return StringName(shapes[number]) if number >= 0 and number < shapes.size() else &""


## The family a part is of (the id of its first), or the part itself.
static func family_of(id: StringName) -> StringName:
	id = catalog_id(id)
	for family: StringName in FAMILIES:
		if id in FAMILIES[family]:
			return family
	return id


## All sizes of the family a part is of: only itself if it has none.
static func variants_of(id: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	out.assign(FAMILIES.get(family_of(id), [id]))
	return out


## What the inventory shows: one of each family.
static func is_shown(id: StringName) -> bool:
	return PARTS.has(id) and family_of(id) == id


## "1x1 wedge", for the slot readouts.
static func short_title(id: StringName) -> String:
	var title := title_of(id)
	var words := title.split(" ")
	if words.size() > 1 and words[-1].contains("x"):
		return "%s %s" % [words[-1], " ".join(words.slice(0, -1)).to_lower()]
	return title


## "0.2 × 0.2 × 0.4 m"
static func size_text(id: StringName) -> String:
	var size := Vector3(UnpBuild.get_shape_size(number_of(id), 0)) * UnpBuild.get_grid()
	return "%.1f × %.1f × %.1f m" % [size.x, size.y, size.z]


## The parts of a section that fit all words of `query`, the best first: those with it in the name
## before those with it in the description. Words fit from their beginning: "pip" finds pipes.
static func search(query: String, section := ALL) -> Array[StringName]:
	var words := _words(query)
	var found: Array = []   # [worth, place in the list, id]
	var place := 0
	for id: StringName in PARTS:
		place += 1
		if section != ALL and PARTS[id][1] != section:
			continue
		var worth := _worth(" ".join(words), words, id)
		if worth > 0:
			found.append([-worth, place, id])
	found.sort()
	var out: Array[StringName] = []
	for entry: Array in found:
		if not out.has(entry[2]):
			out.append(entry[2])
	return out


## As search(), but each family once, as the inventory shows it.
static func search_families(query: String, section := ALL) -> Array[StringName]:
	var out: Array[StringName] = []
	for id in search(query, section):
		if not out.has(family_of(id)):
			out.append(family_of(id))
	return out


static func _worth(query: String, words: PackedStringArray, id: StringName) -> int:
	if words.is_empty():
		return 1
	var title_words := _words(PARTS[id][0])
	var text_words := _words(PARTS[id][2])
	var title := " ".join(title_words)
	var out := 0
	for word in words:
		var best := 0
		for i in title_words.size():
			if title_words[i] == word:
				best = maxi(best, 40 if i == 0 else 30)
			elif title_words[i].begins_with(word):
				best = maxi(best, 25 if i == 0 else 20)
		for other in text_words:
			if other == word:
				best = maxi(best, 6)
			elif other.begins_with(word):
				best = maxi(best, 4)
		if best == 0:
			return 0
		out += best
	if title == query:
		out += 1000
	elif title.begins_with(query):
		out += 200
	return out


static func _words(text: String) -> PackedStringArray:
	var clean := ""
	for letter in text.to_lower():
		clean += letter if letter.is_valid_identifier() or letter.is_valid_int() or letter == "." else " "
	var out: PackedStringArray = []
	for word in clean.split(" ", false):
		if not word.trim_suffix(".").is_empty():
			out.append(word.trim_suffix("."))
	return out
