# Extending the project: recipes

Short, repeatable steps for the most common additions. Follow `docs/architecture.md` for the layering rules.

## Add C++ simulation code (no Godot)
1. Create `src/core/<area>/<thing>.h/.cpp` (namespace `unp::<area>`). If it uses Jolt, `#include <Jolt/Jolt.h>` goes **first** in the .cpp.
2. Add `tests/test_<thing>.cpp` with doctest `TEST_CASE`s.
3. Build. CMake globs pick up new files (`CONFIGURE_DEPENDS`); if a new file isn't seen, run **CMake: Configure**.

## Expose C++ to Godot as a node
1. `src/gdext/nodes/unp_<thing>.h/.cpp`: `class Unp<Thing> : public Node3D { GDCLASS(Unp<Thing>, Node3D) ... }`.
   Keep Jolt out of the header (forward-declare and use `std::unique_ptr`, like `UnpPhysicsWorld`).
2. Bind methods, properties and signals in `_bind_methods()`.
3. Register it in `src/gdext/register_types.cpp`: `GDREGISTER_CLASS(unp::gdext::Unp<Thing>);`
4. Build. It appears in Godot's **Add Node** dialog after the editor reloads the extension (or restart the editor).

## Add an engine-wide C++ service (singleton)
Copy the `UnpInfo` pattern: an `Object` subclass, `GDREGISTER_CLASS`, then
`Engine::get_singleton()->register_singleton("UnpName", memnew(...))` at init and unregister/`memdelete` at uninit.
GDScript access: `Engine.get_singleton("UnpName")`.

## Add a data type designers tune in the inspector
Make a C++ `Resource` subclass with bound properties (as `UnpWorldMap` or `UnpProgram` are), then create `.tres` files in `project/data/` (the folder doesn't exist yet: none are needed so far).

## Add a screen / scene
1. Create `project/scenes/<area>/<name>.tscn` (+ `.gd`).
2. Add a path constant and a navigation function to `autoload/game.gd`. Always navigate via `Game.change_scene()` (fades, guards double-transitions), or `Game.load_with_loading_screen()` for heavy scenes.
3. Set `Game.set_state(...)` in the scene's `_ready()` if it changes the game state.

## Add an input action
One line in `InputActions.GROUPS` (`scripts/core/input_actions.gd`): label and default bindings. It shows up in Settings → Controls, can be rebound and is saved. Read it with `InputActions.triggered(event, &"name")`, or `Input.is_action_pressed(&"name")` for held keys. Never read a key directly.

## Add a user setting
Add a default to `Settings.DEFAULTS[section][key]` and handle it in `Settings._apply()` (or listen to `Settings.changed` where it's used, as the player does for FOV). Read it with `Settings.get_value()` and change it with `Settings.set_value()` (applies and saves). Add a control for it in `scenes/menus/settings_menu.gd` with `_add_toggle` / `_add_slider` / `_add_choice`, giving a short title + description (shown in the side panel on hover/focus). The page stages changes until Apply; Reset uses `DEFAULTS`, so the default *is* the recommended value.

## Build UI
* Buttons: attach `scripts/ui/components/ui_button.gd` (or `UiButton.new()`), connect **`activated`** (not `pressed`). Set `requires_confirmation = true` for anything destructive: first press shows a red "Are you sure?" (or `confirm_text`), the second confirms, it reverts after 3 s.
* Titles / text: `UiTitleBlock` (big two-tone title, auto-fits its width), `UiTextBlock` (heading + body), labels with `theme_type_variation` `Heading`, `Body`, `Caption`, `Tagline`.
* Full-screen pages: extend `UiPage` (Esc → back), add a `UiBackground`. To show a page over the running game, instance it with `overlay = true` and listen to `closed`.
* Keyboard: nothing to do. Every visible, enabled control with `focus_mode = ALL` joins Tab order automatically, sorted top-left → bottom-right. Never call `grab_focus()` on open. For a modal, `UI.push_focus_scope(dialog)` / `UI.pop_focus_scope(dialog)`.
* Sizes are in 1920×1080 units; the window scales them.

## Change the colour scheme
Edit the defaults in `scripts/ui/ui_palette.gd` (that is the `storm` scheme), or add a preset: a `static func my_scheme() -> UiPalette`, plus an entry in `PRESETS`, `from_name()` and `settings_menu.gd` → `PALETTE_INFO`. At runtime: `UI.set_palette(UiPalette.ember())`. Widget styling (borders, margins, sizes) lives in `scripts/ui/ui_theme_builder.gd`. Afterwards run `tools\regenerate_theme.ps1` so the editor preview matches.

## Make something in the world usable
Give it a body in `UnpPhysicsWorld` and call `reach.add(body, "What it does", callable)`; `reach.forget(body)` when it goes. The HUD names it when the character looks at it from close by.

## Add a world system
Add a node to `scenes/world/world.tscn` with exported references to what it needs (`physics_world`, `blocks`, `player`...). If it has state worth keeping, add a `serialize()` / `deserialize()` pair and call them from `world.gd` `collect_state()` / `restore()`. Save positions with `UnpPhysicsWorld.to_world()`. Heights and "up" also come from there, never from `position.y`. If it remembers scene positions, give it a `shift(move: Transform3D)` and call it from `world.gd` `_on_origin_shifted()`. New fields should get a default when they are missing, so older saves keep loading. Bump `SaveSystem.FORMAT_VERSION` only when older saves can't be read at all: they are then still listed (so they can be deleted) but can't be played, as there is no upgrade step. Extend the `--smoke-test` in `world.gd` with a check.

## Tune the weather
`src/core/worldgen/weather.cpp` decides where it is cloudy, wet, windy and foggy, by climate and time of day, and puts in the weather players set around themselves (`LocalWeather`); the waves are in `src/core/common/waves.h` (shaders get them from there). `scenes/world/weather.gd` applies it to the world and keeps what the player has set. Fog, rain haze and cloud shadows are laid over the view by `clouds_on_screen.gdshader`. What it looks like: `CloudLayer` with `clouds.gdshader` (far), `WeatherEffects` (near), `Lightning` (strikes), `Tracks` (prints), `LightingRig._apply_outdoor()` (light).

## Add a game setting
Settings of one world (not of the player) go in `scenes/world/game_settings.gd`: add a row or a tab, keep the value in the system it belongs to, and save it there.

## Show what something costs (F1 / F2)
`PerfStats.begin()` / `PerfStats.end(&"Name", started)` around the work, `PerfStats.count(&"Name", &"what", n)` for numbers. The F2 panel lists any new name by itself; nothing is measured while it is closed. The stages of the graphics card are marked by `GpuMarks`; a new pass that should show on its own gets a mark there.

## Make something follow the quality setting
Shaders read `world_quality` (0 low .. 3 ultra, from `world_common.gdshaderinc`) and leave out what is expensive on low; scripts read `Settings.QUALITY_TIERS.find(Settings.get_value("graphics", "quality"))` and listen to `Settings.changed`. Note what it leaves out in `docs/graphics_settings.md` and `QUALITY_INFO` in `settings_menu.gd`.

## Show it in the collider view (F3)
`ColliderView` (`scenes/world/collider_view.gd`) calls `set_collider_view(on)` on the systems that draw something with a collider, and hides its `decorations`. A new body type: give it a plain `collider.gdshader` material in its colour while it is on. Something purely visual: add it to `decorations`.

## Light a 3D scene
Add a `Node3D` with `scripts/render/lighting_rig.gd`, pick a preset (MENU / OUTDOOR), set the sun angle. Don't add your own WorldEnvironment or sun: the rig follows the quality setting and palette.

## Bump the version
Change **both** `project(Unproven VERSION x.y.z)` in `CMakeLists.txt` and Project Settings → Application → Config → **Version**. `boot.gd` warns if they differ.

The game is in 0.1: raise the last number (0.1.13 → 0.1.14) with each batch of changes, and the middle one only for a milestone.

## Rename the game
Project Settings → Application → Config → **Name** (and `accent_word` on `UiTitleBlock` for the two-tone split). The title block, window title, About page and version line all read from there.

## Add a game mode or world setting
Game modes are `WorldConfig.PRESETS` (`scripts/game/world_config.gd`): label, description, the world parameters they set and the gameplay switches they imply (read in the world with `WorldConfig.preset_flag(config, "storms")`). A new world setting goes into `WorldConfig.create()` and `sanitize()` (so old saves get a default), a row in `scenes/menus/new_world_page.gd` (`_add_row` with a title, control and description), and is read from `config` in `world.gd`. The config is saved in each world's `world.json`.

## Change world generation
A map is five layers: `shape` (signed distance to the coast), `arctic`, `desert` and `rainforest` weights (grassland is the rest) and `rugged` (0 plains, about 0.4 hills, 1 tall mountains). Rainforest was added last and is saved after the others, so maps saved before it still load (with none). Elevation is always derived from them plus the seed, so generated and painted maps follow the same rules.

* `world_generator.cpp` fills the layers from a seed: continents, islands, coastline and sea level, biomes, ruggedness.
* `relief.cpp` shapes the ground (`shape_ground`: one formula for map and 3D world), derives elevation (mountain ridges, cliffs, beaches, sea floor) and fills enclosed seas.
* `map_painter.cpp` edits the layers with brushes, with undo. `world_map.cpp` holds the data, the map colours and queries.

Keep it deterministic: only `unp::worldgen::Rng` and the hash noise, no `std::rand` or unordered iteration, and no results that depend on thread order. `tests/test_worldgen.cpp` checks land and biome shares, continent counts, seams, enclosed seas, painting and packing. Saves store the layers, so tuning the generator never changes existing worlds. Changing `relief.cpp` or `world_surface.cpp` does: it moves the ground under what people have built there. Changing the layers themselves needs a new `_VERSION` in `map_file.gd`.

## Add a map setting or brush
* **Setting:** field in `WorldMapSettings` (and `sanitized()`), key in `UnpWorldMap::generate` / `get_settings`, default in `WorldConfig.MAP_DEFAULTS` and range in `sanitize()`, control in `map_editor_page.gd` `_build_generate()` / `_show_settings()`.
* **Brush:** value in `unp::worldgen::Brush`, its blend in `map_painter.cpp`, the enum constant in `unp_world_map.*`, an entry in `TOOLS` in `map_editor_page.gd`. Things rather than terrain (rivers, lakes) go into `WorldMap::features` and take shape in `waters.cpp`, `basins.cpp` or `world_surface.cpp`.
