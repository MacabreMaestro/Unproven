class_name SoundBook
extends RefCounted
## How each sound of the game is heard: on which volume, how loud, and from how far. The sounds
## themselves are computed (UnpSounds, src/core/audio).
##
## Volumes (audio buses, Settings "audio"): Music, Environment (weather, water, animals), Vehicles,
## SFX (what people do), UI and Voice. "Outside" is the part of Environment that walls shut out: it
## goes through Environment, so it has no slider of its own.

enum { BUS, DB, NEAR, REACH, BEHIND }

## name: [bus, dB, metres up to which it is that loud (twice as far: 6 dB less), metres beyond
## which it isn't heard, dB less with one's back to it]
const HOW := {
	# Bare feet (scenes/world/body_sounds.gd)
	"step_grass": [&"SFX", -14.5, 2.5, 45.0, -3.0],
	"step_soil": [&"SFX", -14.5, 2.5, 45.0, -3.0],
	"step_rock": [&"SFX", -14.5, 2.5, 50.0, -3.0],
	"step_sand": [&"SFX", -14.5, 2.5, 40.0, -3.0],
	"step_snow": [&"SFX", -12.5, 2.5, 55.0, -3.0],
	"step_metal": [&"SFX", -13.5, 2.5, 60.0, -3.0],
	"step_wood": [&"SFX", -13.5, 2.5, 55.0, -3.0],
	"step_wet": [&"SFX", -14.5, 2.5, 45.0, -3.0],
	"land": [&"SFX", -12.5, 2.5, 60.0, -3.0],
	"jump": [&"SFX", -17.5, 2.5, 30.0, -3.0],
	"slide": [&"SFX", -12.0, 2.5, 45.0, -3.0],
	"splash_small": [&"SFX", -11.0, 2.5, 60.0, -3.0],
	"splash_big": [&"SFX", -8.0, 5.0, 200.0, -4.0],
	"wade": [&"SFX", -13.0, 2.5, 60.0, -3.0],
	"swim": [&"SFX", -12.0, 2.5, 60.0, -3.0],
	"swim_under": [&"SFX", -12.0, 2.5, 30.0, -3.0],
	"rung": [&"SFX", -12.0, 2.5, 40.0, -3.0],
	"mantle": [&"SFX", -11.0, 2.5, 35.0, -3.0],
	# Bushes that something goes through (scenes/world/bush_sounds.gd)
	"bush": [&"SFX", -9.0, 2.5, 70.0, -3.0],
	"twig": [&"SFX", -16.0, 2.5, 60.0, -3.0],
	# Buildings that fall or are put together (scenes/world/structure_effects.gd)
	"collapse": [&"SFX", 1.0, 12.0, 1400.0, -4.0],
	"timber": [&"SFX", -6.0, 4.0, 220.0, -4.0],
	"zap": [&"SFX", -8.0, 4.0, 160.0, -4.0],
	"knock_home": [&"SFX", -11.0, 4.0, 180.0, -4.0],
	# The air (scenes/world/nature_sounds.gd). With one's back to the wind it is about 40 % quieter (-7.4 dB).
	"wind_low": [&"Outside", -6.0, 10.0, 0.0, -8.0],
	"wind_high": [&"Outside", -13.0, 10.0, 0.0, -7.0],
	"wind_rush": [&"Outside", -6.0, 10.0, 0.0, -5.5],
	"leaves": [&"Outside", -8.0, 9.0, 110.0, -6.0],
	"drift": [&"Outside", -14.0, 8.0, 60.0, -3.0],
	"rain_ground": [&"Outside", -11.0, 8.0, 0.0, -2.0],
	"rain_heavy": [&"Outside", -8.0, 10.0, 0.0, -1.0],
	"rain_water": [&"Outside", -12.0, 8.0, 0.0, -2.0],
	"rain_leaves": [&"Outside", -11.0, 10.0, 0.0, -2.0],
	"rain_roof": [&"Environment", -9.0, 3.0, 40.0, -1.0],
	"thunder_near": [&"Outside", 4.0, 220.0, 0.0, -3.0],
	"thunder_far": [&"Outside", 0.0, 1300.0, 24000.0, -3.0],
	# Water
	"wave_small": [&"Outside", -5.0, 9.0, 220.0, -26.0],
	"wave_big": [&"Outside", -1.0, 16.0, 700.0, -20.0],
	"lap": [&"Outside", -13.0, 5.0, 70.0, -24.0],
	"surf": [&"Outside", -5.0, 45.0, 2200.0, -20.0],
	"open_water": [&"Outside", -10.0, 12.0, 0.0, -4.0],
	"stream": [&"Outside", -11.0, 6.0, 130.0, -12.0],
	"rapids": [&"Outside", -6.0, 10.0, 420.0, -12.0],
	"underwater": [&"Environment", -9.0, 10.0, 0.0, 0.0],
	# Fire and ice
	"volcano": [&"Outside", 0.0, 450.0, 9000.0, -5.0],
	"lava": [&"Outside", -2.0, 60.0, 900.0, -6.0],
	"ice": [&"Outside", -3.0, 45.0, 1800.0, -5.0],
	# Animals
	"bird": [&"Outside", -8.0, 9.0, 170.0, -7.0],
	"chirp": [&"Outside", -10.0, 8.0, 140.0, -7.0],
	"jungle_bird": [&"Outside", -5.0, 14.0, 320.0, -6.0],
	"owl": [&"Outside", -7.0, 14.0, 260.0, -6.0],
	"gull": [&"Outside", -8.0, 14.0, 300.0, -7.0],
	"frog": [&"Outside", -11.0, 6.0, 110.0, -8.0],
	"crickets": [&"Outside", -12.0, 4.0, 60.0, -7.0],
	# Vehicles (scenes/world/vehicle_sounds.gd)
	"servo": [&"Vehicles", -14.0, 2.0, 60.0, -5.0],
	"servo_heavy": [&"Vehicles", -9.0, 3.5, 170.0, -5.0],
	"hinge": [&"Vehicles", -14.0, 2.0, 60.0, -5.0],
	"hydraulic": [&"Vehicles", -11.0, 3.5, 160.0, -5.0],
	"gears": [&"Vehicles", -12.0, 3.0, 120.0, -5.0],
	"carriage": [&"Vehicles", -15.0, 2.5, 90.0, -5.0],
	"piston": [&"Vehicles", -8.0, 3.5, 150.0, -5.0],
	"piston_end": [&"Vehicles", -7.0, 3.5, 190.0, -5.0],
	"joint_start": [&"Vehicles", -13.0, 2.0, 45.0, -5.0],
	"joint_stop": [&"Vehicles", -11.0, 2.0, 55.0, -5.0],
	"switch": [&"Vehicles", -9.0, 1.5, 25.0, -4.0],
	"button_down": [&"Vehicles", -9.0, 1.5, 22.0, -4.0],
	"button_up": [&"Vehicles", -10.0, 1.5, 20.0, -4.0],
	"knob": [&"Vehicles", -10.0, 1.5, 15.0, -4.0],
	"slider": [&"Vehicles", -10.0, 1.5, 15.0, -4.0],
	"hit_small": [&"Vehicles", -6.0, 4.0, 220.0, -4.0],
	"hit_big": [&"Vehicles", 0.0, 7.0, 700.0, -4.0],
	"scrape": [&"Vehicles", -8.0, 4.0, 220.0, -4.0],
	"engine_low": [&"Vehicles", -5.0, 5.0, 420.0, -4.0],
	"engine_high": [&"Vehicles", -5.0, 5.0, 520.0, -4.0],
	"engine_roar": [&"Vehicles", -7.0, 5.0, 480.0, -4.0],
	"engine_start": [&"Vehicles", -5.0, 4.0, 220.0, -4.0],
	"engine_stop": [&"Vehicles", -7.0, 4.0, 160.0, -4.0],
	"driveline": [&"Vehicles", -15.0, 3.0, 110.0, -5.0],
	"wheels_roll": [&"Vehicles", -8.0, 4.0, 220.0, -4.0],
	"wheels_slip": [&"Vehicles", -7.0, 4.0, 240.0, -4.0],
	"wheels_rock": [&"Vehicles", -9.0, 4.0, 220.0, -4.0],
	"wheels_loose": [&"Vehicles", -9.0, 4.0, 180.0, -4.0],
	"wheels_squeal": [&"Vehicles", -8.0, 4.0, 300.0, -4.0],
	"gear_change": [&"Vehicles", -10.0, 3.0, 110.0, -4.0],
	"placed": [&"Vehicles", -8.0, 8.0, 150.0, -3.0],
	"cleared": [&"Vehicles", -10.0, 8.0, 120.0, -3.0],
	# The interface (autoload/sounds.gd): flat, from the screen
	"ui_click": [&"UI", -9.0, 0.0, 0.0, 0.0],
	"ui_on": [&"UI", -9.0, 0.0, 0.0, 0.0],
	"ui_off": [&"UI", -9.0, 0.0, 0.0, 0.0],
	"ui_tick": [&"UI", -10.0, 0.0, 0.0, 0.0],
	"ui_warn": [&"UI", -8.0, 0.0, 0.0, 0.0],
	"ui_notice": [&"UI", -12.0, 0.0, 0.0, 0.0],
	"ui_chat": [&"UI", -11.0, 0.0, 0.0, 0.0],
	"ui_shutter": [&"UI", -6.0, 0.0, 0.0, 0.0],
}


## Its line above: "step_grass_soft" has that of "step_grass".
static func of(name: String) -> Array:
	return HOW.get(name.trim_suffix("_soft").trim_suffix("_hard"), [])
