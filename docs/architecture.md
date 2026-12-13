# Architecture

## Layers
1. **`src/core`**: pure C++17 + Jolt. Never includes `godot_cpp`. All heavy logic lives here: physics, building, world generation, simulation, serialization. Every feature gets a doctest in `tests/`.
2. **`src/gdext`**: thin Godot glue. Nodes and resources wrap the core, convert math types, bind an API for GDScript and sync transforms to rendering. No game rules.
3. **`project/`**: Godot scenes, menus, HUD and flow in typed GDScript. Data (`.tres`) lives in `project/data/`.

## Rules
* `#include <Jolt/Jolt.h>` is the first include in every .cpp that touches Jolt.
* Jolt options are set only through CMake (`CMakeLists.txt`), never with manual `#define JPH_...`.
* Positions are `JPH::RVec3` (ready for `BG_DOUBLE_PRECISION`).
* Simulation runs on a fixed tick. Rendering reads or interpolates.
* Bound classes use the `BG` prefix. Namespaces: `bg::physics`, `bg::building`, `bg::worldgen`, `bg::sim`, `bg::gdext`.
* Anything that must collide with structures (player, vehicles, projectiles) lives in our Jolt world, not Godot's.

## Roadmap → folders
| Project | Core (`src/core/…`) | Glue (`src/gdext/…`) | Godot (`project/…`) |
|---|---|---|---|
| Generative world | `worldgen/` noise, chunks, heightfields | `BGWorldStreamer`, `BGWorldChunk` | `scenes/world/world.tscn`, world-settings menu |
| Player | `physics/` CharacterVirtual wrapper | `BGPlayerBody` | input map, camera rig |
| Basic editor | `building/` placement, snapping, undo, blueprints | `BGBuildTool` | build UI, `addons/` |
| Basic physics | `building/` structure graph, constraints, stress/breakage | `BGStructure`, `BGPartDefinition` (Resource) | part catalog, `data/*.tres` |

## Scene flow
`boot.tscn` → `main_menu.tscn` → (New/Load) → `loading` → `world.tscn`, with pause and settings as overlays.
All navigation goes through `Game.change_scene()` (fade + double-transition guard).

## What exists today (v0.1.0)
| Piece | File(s) | Role |
|---|---|---|
| `Settings` autoload | `project/autoload/settings.gd` | `user://settings.cfg` load/save/apply (display, audio buses). Registers default input actions |
| `Game` autoload | `project/autoload/game.gd` | State machine (BOOT/MAIN_MENU/LOADING/IN_GAME/PAUSED), fades, pause toggle (Esc), F3 debug overlay, `--screenshot=` dev flag |
| `GameInfo` | `project/scripts/core/game_info.gd` | Title/version from Project Settings + native info from C++ |
| `InputActions` | `project/scripts/core/input_actions.gd` | Default bindings (WASD, Space, Shift, Ctrl, E, B, R, LMB/RMB, Esc, F3) |
| `Spinner` | `project/scripts/components/spinner.gd` | Reusable spin/bob component (menu cube) |
| Theme | `project/assets/ui/main_theme.tres` | Project-wide UI theme; variations `TitleBlock`, `TitleLabel`, `SubtitleLabel`, `VersionLabel` |
| Audio buses | `project/default_bus_layout.tres` | Master → Music, SFX, UI |
| `BGInfo` (C++ singleton) | `src/gdext/singletons/bg_info.*` | Core/Jolt version, build type, precision |
| `BGPhysicsWorld` (C++ node) | `src/gdext/nodes/bg_physics_world.*` | Owns a Jolt world, steps on physics tick |
| CI | `.github/workflows/ci.yml` | Windows build + unit tests + Godot headless smoke test on push/PR |

See `docs/EXTENDING.md` for step-by-step recipes.

## Decisions
Record each significant decision as `docs/decisions/NNNN-title.md`.
