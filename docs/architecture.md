# Architecture

## Layers
1. **`src/core`**: pure C++17 + Jolt. Never includes `godot_cpp`. All heavy logic lives here: physics, building, world generation, simulation, serialization. Every feature gets a doctest in `tests/`.
2. **`src/gdext`**: thin Godot glue. Nodes and resources wrap the core, convert math types, bind an API for GDScript and sync transforms to rendering. No game rules.
3. **`project/`**: Godot scenes, menus, HUD and flow in typed GDScript. Data (`.tres`) lives in `project/data/`.

## Rules
* `#include <Jolt/Jolt.h>` is the first include in every .cpp that touches Jolt.
* Jolt options are set only through CMake (`CMakeLists.txt`), never with manual `#define JPH_...`.
* Positions are `JPH::RVec3` (ready for `SW_DOUBLE_PRECISION`).
* Simulation runs on a fixed tick. Rendering reads or interpolates.
* Bound classes use the `SW` prefix. Namespaces: `sw::physics`, `sw::building`, `sw::worldgen`, `sw::sim`, `sw::gdext`.
* Anything that must collide with structures (player, vehicles, projectiles) lives in our Jolt world, not Godot's.

## Roadmap → folders
| Project | Core (`src/core/…`) | Glue (`src/gdext/…`) | Godot (`project/…`) |
|---|---|---|---|
| Generative world | `worldgen/` noise, chunks, heightfields | `SWWorldStreamer`, `SWWorldChunk` | `scenes/world/world.tscn`, world-settings menu |
| Player | `physics/` CharacterVirtual wrapper | `SWPlayerBody` | input map, camera rig |
| Basic editor | `building/` placement, snapping, undo, blueprints | `SWBuildTool` | build UI, `addons/` |
| Basic physics | `building/` structure graph, constraints, stress/breakage | `SWStructure`, `SWPartDefinition` (Resource) | part catalog, `data/*.tres` |

## Scene flow
`boot.tscn` → `main_menu.tscn` → Settings / About (fade) · Performance Benchmark (fade → `loading_screen` → benchmark) → later New/Load → `loading_screen` → `world.tscn`.
All navigation goes through `Game` (`change_scene()` = fade + double-transition guard; `load_with_loading_screen()` = threaded load behind the spinner).

## UI system
* **Palette** (`scripts/ui/ui_palette.gd`): every UI colour. Presets `storm` (default), `ember`, `high_contrast`. Switch with `UI.set_palette(...)` or the Accessibility tab.
* **Theme** (`scripts/ui/ui_theme_builder.gd`): builds the whole Theme from the palette at runtime (`UI` autoload sets it on the root window). `assets/ui/generated_theme.tres` is only an editor-preview snapshot (`tools/regenerate_theme.ps1`).
* **Scaling**: base resolution 1920×1080, stretch `canvas_items` / `expand`; all sizes are authored in 1080p units. Interface scale (85–130 %) is a setting.
* **Focus**: `UI` autoload handles Tab / Shift+Tab across all visible, enabled controls of the current scene in reading order (top-left → bottom-right), never auto-focuses, and drops focus after mouse clicks so only hover highlights for mouse users. `UI.push_focus_scope(node)` restricts Tab to a dialog.
* **Components** (`scripts/ui/components/`): `UiButton` (connect `activated`; `requires_confirmation` → red "Are you sure?"), `UiTitleBlock` (auto-fitting two-tone title), `UiTextBlock`, `UiBackground`, `UiPage` (Esc → back).

## Rendering
`LightingRig` (`scripts/render/lighting_rig.gd`) is dropped into every 3D scene with a preset (MENU / LOADING / OUTDOOR): AgX tonemapping, sky and fog derived from the palette, soft PCSS sun shadows (`light_angular_distance`), 4 blended cascades, cool fill light, optional lightning. Graphics quality (Low / Medium / High / Ultra) scales shadow atlas and filter quality, SSAO / SSIL, volumetric fog, SDFGI (Ultra, outdoor), MSAA / FXAA and mesh LOD (`Settings._apply_render_quality()` + `LightingRig.apply_quality()`).

## What exists today (v0.1.1)
| Piece | File(s) | Role |
|---|---|---|
| `UI` autoload | `project/autoload/ui.gd` | Palette + generated theme, Tab focus navigation, click-focus release, minimum window size |
| `Settings` autoload | `project/autoload/settings.gd` | `user://settings.cfg` load/save/apply (display, graphics quality, audio buses, palette, UI scale, debug overlay). `--default-settings` = ephemeral |
| `Game` autoload | `project/autoload/game.gd` | State machine, fades, loading-screen flow, pause (Esc), F3 overlay, `--screenshot=` / `--goto=` dev flags |
| `GameInfo` | `project/scripts/core/game_info.gd` | Title, tagline, studio, versions (game, core, Jolt, Godot) |
| `InputActions` | `project/scripts/core/input_actions.gd` | Default bindings |
| UI template | `project/scripts/ui/` | Palette, theme builder, components (see UI system) |
| `LightingRig` | `project/scripts/render/lighting_rig.gd` | Shared quality-aware lighting / environment |
| `Spinner` | `project/scripts/components/spinner.gd` | Spin/bob component (menu cube, loading sphere) |
| Menus | `project/scenes/menus/` | Main menu, Settings (General, Audio, Graphics, Controls, Gameplay, Accessibility), About |
| Loading screen | `project/scenes/loading/` | Threaded load, spinning sphere, minimum display time |
| Performance Benchmark | `project/scenes/benchmark/` | 1000 Jolt cubes, MultiMesh rendering synced by C++ (`sync_multimesh`), HUD, `--smoke-test` |
| UI self test | `project/scenes/tests/ui_self_test.*` | Headless checks of focus order, Tab/Enter, confirm buttons, palette swap |
| `SWInfo` (C++ singleton) | `src/gdext/singletons/sw_info.*` | Core/Jolt version, build type, precision |
| `SWPhysicsWorld` (C++ node) | `src/gdext/nodes/sw_physics_world.*` | Owns a Jolt world, steps on physics tick, bulk MultiMesh sync, step timing / active bodies |
| CI | `.github/workflows/ci.yml` | Windows build + unit tests + headless benchmark + UI self test on push/PR |

See `docs/EXTENDING.md` for step-by-step recipes.

## Decisions
Record each significant decision as `docs/decisions/NNNN-title.md`.
