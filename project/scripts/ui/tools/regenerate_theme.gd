extends SceneTree
## Writes the palette-generated theme to res://assets/ui/generated_theme.tres so the Godot
## EDITOR previews the same styling the game uses at runtime (the UI autoload rebuilds it
## live in-game anyway). Re-run after editing UiPalette / UiThemeBuilder:
##
##   tools\regenerate_theme.ps1
##
## Uses the default "storm" palette.

const OUTPUT := "res://assets/ui/generated_theme.tres"


func _initialize() -> void:
	var palette: Resource = load("res://scripts/ui/ui_palette.gd").new()
	var builder: GDScript = load("res://scripts/ui/ui_theme_builder.gd")
	var theme: Theme = builder.call("build", palette)
	var err := ResourceSaver.save(theme, OUTPUT)
	print("[regenerate_theme] %s -> %s" % [OUTPUT, error_string(err)])
	quit(0 if err == OK else 1)
