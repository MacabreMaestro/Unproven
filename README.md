# Unproven

*Build against the coming storm.* A physics-based building game by Nitty Gritty.

Godot 4.6+ front end (developed on 4.8), C++ GDExtension back end with its own Jolt Physics world.

| Part | Where |
|---|---|
| Pure C++ simulation (Jolt, no Godot) | `src/core/` → static lib `unp_core` |
| Godot-facing C++ glue | `src/gdext/` → `project/bin/windows/unproven.*.dll` |
| Godot project (scenes, menus, GDScript flow/UI) | `project/` |
| C++ unit tests (doctest) | `tests/` |
| Pinned dependencies (git submodules) | `extern/godot-cpp` @ 10.0.0-stable, `extern/JoltPhysics` @ v5.7.0, `extern/doctest` |

## One-time setup
* Visual Studio 2026 with **Desktop development with C++**; Git, CMake ≥ 3.25, Ninja, Python 3.
* User environment variables `GODOT4` (Godot GUI exe) and `GODOT4_CONSOLE` (the `_console.exe` next to it).
* Clone with `git clone --recurse-submodules <url>`.

## Build / run / test
```powershell
powershell -File tools\build.ps1            # preset: dev (default) | debug | release
powershell -File tools\run_tests.ps1        # build + C++ unit tests + headless benchmark, UI and world tests
powershell -File tools\regenerate_theme.ps1 # after editing UiPalette / UiThemeBuilder (editor preview only)
& $env:GODOT4 --path project --editor       # open the Godot editor
```
In VS Code: pick the **Dev** configure preset, `Ctrl+Shift+B` to build, F5 to launch Godot under the C++ debugger.

## Playing
**New Game** opens the New World page: pick a game mode (Default, Creative, Missions, Warfare), the day length (one full day/night cycle, which, while *Link* is ticked, also sets the days per month and the world size: 1 min → 5-day months, 200 km world; 16 min (default) → 15-day months, 400 km world; 24 h → 30-day months, 1,000 km world), the world seed and where to start. Open the (spoiler) map panel to see the world before you create it, and click it to open the map editor. Your settings stay as you left them until you close the game. Every world is a square map of continents and islands surrounded by ocean, with arctic in the north, grassland and hills in the middle and desert in the south. The same seed and settings always give the same map; you start in a 255 m playable area at your start point, with the surrounding land visible out to a hazy horizon about 2.5 km away. A storm cycle runs (not in Creative): *Calm skies* → *Storm approaching* → *Storm* (gusting wind that pushes every block by its real aerodynamic drag, rain, lightning that prefers the tallest block). Build something that survives. Heavier materials resist wind; timber is light and cheap to stack but flies away.

| Keys | |
|---|---|
| **WASD** / **Space** / **Shift** | move / jump / sprint |
| **Mouse** | look (sensitivity, invert Y and FOV in Settings → Gameplay) |
| **LMB** / **RMB** | place / remove the block you aim at, hold to repeat (blocks snap flush to the face you look at, or to a 1 m ground grid) |
| **Ctrl+Z** | undo the last block placed or removed |
| **MMB** | choose the kind of block you look at |
| **R** | rotate ground placements a quarter turn |
| **1-4** / **wheel** | timber · stone · steel · glass |
| **B** | build mode on/off |
| **F5** | quick save (also autosaves after each storm, every 5 minutes (Settings → General) and when you close the window) |
| **Esc** | pause menu (Resume, Save, Settings, Save & quit, Quit without saving); opens by itself when you switch to another window |
| **Tab / Shift+Tab**, **Enter** | move through / activate any UI; the mouse works everywhere too |
| **F1** | show / hide the controls help |
| **F3** | FPS / debug overlay |

Saves: one folder per world in `user://saves/` (`meta.json`, `world.json`, `map.png`, `map.bin`). **Continue** plays the most recently played world; **Load Save** lists every world (play, rename or delete; deleting moves it to the Recycle Bin). Creating a world under a name that is already taken asks before replacing that save. Saves from an incompatible version are listed but can only be deleted. Storm strength is Settings → Gameplay → Storm intensity.

## Map editor
Click the map on the New World page. **Generate** sets the seed, water, biome shares, continents and islands. **Paint** has brushes for land, ocean, plains, hills, mountains, smoothing and each biome, plus the start point (`[` `]` brush size, Ctrl+Z / Ctrl+Y undo / redo, wheel zooms, right or middle drag pans); *Start from scratch* gives you an empty ocean. **Saved maps** loads, renames and deletes maps you saved with *Save map*. Maps live in `user://maps/`, one folder each, with all their settings.

## Dev flags
After `--`: `--screenshot=C:/temp/shot.png` saves the screen after a few seconds and quits; add `--goto=settings|about|benchmark|new_world|map_editor|load|play` (`play` starts a throwaway default world) to navigate first. `--default-settings` ignores and never writes your `user://settings.cfg`. In the world: `--storm-now` starts mid-storm, `--pause-now` opens the pause menu, `--smoke-test` runs the automated world check. Example:
```powershell
& $env:GODOT4_CONSOLE --path project --resolution 1600x900 -- --default-settings --goto=about --screenshot=C:/temp/about.png
```

## Docs
* `docs/SETUP_GUIDE.md`: full toolchain setup and troubleshooting
* `docs/architecture.md`: layering rules, what exists, roadmap
* `docs/EXTENDING.md`: recipes (new C++ node, singleton, scene, input action, setting, rename, version bump)
* `docs/decisions/`: decision records

The player-facing name lives in Project Settings → Application → Config → Name; code identifiers use `unproven`, C++ classes the `Unp` prefix, and the namespace is `unp::`.
