class_name GameInfo
extends RefCounted
## Single source for the game's identity. To rename the game, change
## Project Settings → Application → Config → Name (and Version). Nothing else.

const TAGLINE := "Build against the coming storm."
const STUDIO := "Proving Grounds"
## The people the About page thanks, as [name, role]. An empty role shows the name alone.
const THANKS := [["bubbleheadBlake", "Name Design Specialist and Quality Assurance Tester"]]
const CONTRIBUTORS := [
	["VividYoung", ""],
	["Forge_Builder", ""],
	["PoketMarty04", ""],
	["Minespeaker", ""],
	["Daddoozled", ""],
	["Firedude5348", "3D Modeler"],
]


static func title() -> String:
	return str(ProjectSettings.get_setting("application/config/name", "Untitled"))


static func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))


## Info from the C++ extension (empty dictionary if it isn't loaded).
static func native_info() -> Dictionary:
	if not Engine.has_singleton("UnpInfo"):
		return {}
	var info: Object = Engine.get_singleton("UnpInfo")
	return {
		"core_version": info.call("get_version"),
		"jolt_version": info.call("get_jolt_version"),
		"build": info.call("get_build_type"),
		"double_precision": info.call("is_double_precision"),
	}


static func version_string() -> String:
	var native := native_info()
	if native.is_empty():
		return "v%s  ·  Native: NOT LOADED" % version()
	return "v%s  ·  Core %s (%s)  ·  Jolt %s" % [version(), native.core_version, native.build, native.jolt_version]


## Short form for the main menu corner: "v0.1.1  ·  core 0.1.1 (dev)".
static func short_version_string() -> String:
	var native := native_info()
	if native.is_empty():
		return "v%s" % version()
	return "v%s  ·  Core %s (%s)" % [version(), native.core_version, native.build]


## "4.8.0" style engine version (plus status if not stable).
static func godot_version() -> String:
	var info := Engine.get_version_info()
	var text := "%d.%d.%d" % [info.major, info.minor, info.patch]
	if str(info.status) != "stable":
		text += "-%s" % info.status
	return text
