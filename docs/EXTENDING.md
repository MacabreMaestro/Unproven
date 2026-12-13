# Extending the project: recipes

Short, repeatable steps for the most common additions. Follow `docs/architecture.md` for the layering rules.

## Add C++ simulation code (no Godot)
1. Create `src/core/<area>/<thing>.h/.cpp` (namespace `bg::<area>`). If it uses Jolt, `#include <Jolt/Jolt.h>` goes **first** in the .cpp.
2. Add `tests/test_<thing>.cpp` with doctest `TEST_CASE`s.
3. Build. CMake globs pick up new files (`CONFIGURE_DEPENDS`); if a new file isn't seen, run **CMake: Configure**.

## Expose C++ to Godot as a node
1. `src/gdext/nodes/bg_<thing>.h/.cpp`: `class BG<Thing> : public Node3D { GDCLASS(BG<Thing>, Node3D) ... }`.
   Keep Jolt out of the header (forward-declare and use `std::unique_ptr`, like `BGPhysicsWorld`).
2. Bind methods, properties and signals in `_bind_methods()`.
3. Register it in `src/gdext/register_types.cpp`: `GDREGISTER_CLASS(bg::gdext::BG<Thing>);`
4. Build. It appears in Godot's **Add Node** dialog after the editor reloads the extension (or restart the editor).

## Add an engine-wide C++ service (singleton)
Copy the `BGInfo` pattern: an `Object` subclass, `GDREGISTER_CLASS`, then
`Engine::get_singleton()->register_singleton("BGName", memnew(...))` at init and unregister/`memdelete` at uninit.
GDScript access: `Engine.get_singleton("BGName")`.

## Add a data type designers tune in the inspector
Make a C++ `Resource` subclass (`BGPartDefinition`, for example) with bound properties, then create `.tres` files in `project/data/`.

## Add a screen / scene
1. Create `project/scenes/<area>/<name>.tscn` (+ `.gd`).
2. Add a path constant and a navigation function to `autoload/game.gd`. Always navigate via `Game.change_scene()` (fades, guards double-transitions).
3. Set `Game.set_state(...)` in the scene's `_ready()` if it changes the game state.

## Add an input action
Add it to `scripts/core/input_actions.gd` (`KEYS` or `MOUSE_BUTTONS`). Use `event.is_action_pressed(&"name")`. Defaults are registered at startup, and a future rebinding screen can save overrides through `Settings`.

## Add a user setting
Add a default to `Settings.DEFAULTS[section][key]` and handle it in `Settings._apply()`. Read it with `Settings.get_value()` and change it with `Settings.set_value()`. Saved to `user://settings.cfg` on quit.

## Style UI
Everything uses `project/assets/ui/main_theme.tres` (set as the project theme). Add *type variations* there (for example `TitleLabel`, `TitleBlock`) and set `theme_type_variation` on controls instead of per-node overrides.

## Bump the version
Change **both** `project(BuildGame VERSION x.y.z)` in `CMakeLists.txt` and Project Settings → Application → Config → **Version**. `boot.gd` warns if they differ.

## Rename the game
Project Settings → Application → Config → **Name**. The title block, window title and version line all read from there. The internal codename (`BuildGame`, `buildgame.dll`, `BG` prefixes, repo name) can stay as is.
