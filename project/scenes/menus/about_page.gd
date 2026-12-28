extends UiPage
## About: credits + versions (all read live, nothing hard-coded except the studio name).


func _ready() -> void:
	super()
	(%Back as UiButton).activated.connect(go_back)
	var native := GameInfo.native_info()
	var jolt := str(native.get("jolt_version", "not loaded"))
	var core := str(native.get("core_version", "not loaded"))

	(%Credits as UiTextBlock).set_text("Made by %s" % GameInfo.STUDIO, GameInfo.TAGLINE)
	var thanks := PackedStringArray()
	for person: Array in GameInfo.THANKS:
		thanks.append("%s  ·  %s" % [person[0], person[1]])
	(%Thanks as UiTextBlock).set_text("Special Thanks", "\n".join(thanks))
	(%Engine as UiTextBlock).set_text("Made with Godot", "Godot Engine %s  ·  godotengine.org" % GameInfo.godot_version())
	(%Physics as UiTextBlock).set_text("With Jolt Physics", "Jolt Physics %s  ·  Simulated in the native C++ core" % jolt)
	(%Build as Label).text = "%s v%s  ·  Core %s (%s)" % [
		GameInfo.title(), GameInfo.version(), core, native.get("build", "?")]
