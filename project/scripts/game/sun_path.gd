class_name SunPath
extends RefCounted
## Where the sun is in the sky, by time of day, time of year and place: high in summer, low in
## winter, with longer and shorter days, and the seasons of north and south opposite to each other.
## And the moon: it goes round once a month, exactly. New on the first day of every month, full
## halfway through; each day it rises a little later than the day before.
## Simplified: the clock shows the same time everywhere, and far north and south count as a little
## milder than they are, so nowhere goes without a sunrise for weeks.
##
## Multiplayer: follows from the world's clock and the place alone.

const AXIS_TILT := deg_to_rad(23.4)
const MILDER := 0.7             # share of the real latitude
const SEASONS: Array[String] = ["Spring", "Summer", "Autumn", "Winter"]
const PHASES: Array[String] = ["New moon", "Waxing crescent", "First quarter", "Waxing gibbous",
	"Full moon", "Waning gibbous", "Last quarter", "Waning crescent"]


## Share of the year that has passed, 0..1. A world begins with the first day of (northern) spring.
static func year_fraction(day: int, time_of_day: float, days_per_year: int) -> float:
	return fposmod((day - 1 + time_of_day) / maxf(days_per_year, 1.0), 1.0)


## Direction to the sun at a place. `up`: the place on the planet (UnpWorldMap.direction_at),
## `right`: which way the map's +x points there (right_at). Result: +x right, +y up, +z down the map.
static func direction(up: Vector3, right: Vector3, time_of_day: float, year: float) -> Vector3:
	var down := right.cross(up)
	var north := Vector3(Vector3.UP.dot(right), 0.0, Vector3.UP.dot(down))
	north = north.normalized() if north.length_squared() > 1e-8 else Vector3.FORWARD
	var east := north.cross(Vector3.UP)
	var latitude := asin(clampf(up.y, -1.0, 1.0)) * MILDER
	var tilt := AXIS_TILT * sin(year * TAU)
	var hour := (time_of_day - 0.5) * TAU
	return Vector3.UP * (sin(latitude) * sin(tilt) + cos(latitude) * cos(tilt) * cos(hour)) \
		+ north * (cos(latitude) * sin(tilt) - sin(latitude) * cos(tilt) * cos(hour)) \
		- east * (cos(tilt) * sin(hour))


## How far the moon is through its month, 0..1: 0 new, 0.5 full.
static func moon_phase(day: int, time_of_day: float, days_per_month: int) -> float:
	return fposmod((day - 1 + time_of_day) / maxf(days_per_month, 1.0), 1.0)


## Share of the moon's face that is lit, 0..1.
static func moon_lit(phase: float) -> float:
	return 0.5 - 0.5 * cos(phase * TAU)


## Direction to the moon: where the sun would be `phase` of a day earlier. New, it stands by the
## sun; full, opposite it.
static func moon_direction(up: Vector3, right: Vector3, time_of_day: float, year: float, phase: float) -> Vector3:
	return direction(up, right, time_of_day - phase, year)


static func phase_name(phase: float) -> String:
	return PHASES[int(roundf(phase * 8.0)) % 8]


static func season(up: Vector3, year: float) -> String:
	return SEASONS[(int(year * 4.0) + (2 if up.y < 0.0 else 0)) % 4]
