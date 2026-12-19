# Unproven

*Build against the coming storm.* A physics-based building game by Nitty Gritty.

Godot 4.8 front end, C++ GDExtension back end with its own Jolt Physics world.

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
powershell -File tools\run_tests.ps1        # build + C++ unit tests + headless benchmark, UI, world and multiplayer tests
powershell -File tools\regenerate_theme.ps1 # after editing UiPalette / UiThemeBuilder (editor preview only)
& $env:GODOT4 --path project --editor       # open the Godot editor
```
In VS Code: pick the **Dev** configure preset, `Ctrl+Shift+B` to build, F5 to launch Godot under the C++ debugger.

## Playing
**New Game** opens the New World page: pick a game mode (Default, Creative, Missions, Warfare), the day length (one full day/night cycle, which, while *Link* is ticked, also sets the days per month and the world size: 1 min → 5-day months, 200 km world; 16 min (default) → 15-day months, 400 km world; 24 h → 30-day months, 1,000 km world). Untick *Link* for worlds up to 40,000 km around, the size of the Earth; above 1,000 km a red warning says what that costs. Then choose the world seed and where to start. Open the (spoiler) map panel to see the world before you create it, and click it to open the map editor. Your settings stay as you left them until you close the game. Every world is a globe of continents and islands (arcs and archipelagos off the coasts, mountainous chains far out at sea, and countless islets too small for the map): ice at both poles (arctic coasts end in great ice shelves, mostly sheer craggy ice cliffs, cut by winding fjords and crossed by crevasses, with mountains standing up through them; open polar seas fill with icebergs in winter that melt away through summer), rare smoking volcanoes on mountain ranges (mostly in the cold and on islands) whose craters glow at night, deserts mostly on either side of the equator, green in between, with forests around the mountains (spruce and snow in the cold; oak, birch, maple and pine further south, turning colour in autumn and bare in winter; cacti and gnarled trees in the desert) and bushes, with climate also depending on height and distance from the sea. World size is the distance around it. The same seed and settings always give the same map. There are no borders: keep going and you come back to where you started. You can walk, swim and fly over all of it: plains, dunes, snow, beaches that slope down to 100 m under the sea, and mountains that end in sheer cliffs at the coast. How far you see is up to you (below). Day and night follow the day length you chose. The sun follows the seasons: high in summer, low in winter, and the other way round in the other half of the world. Weather is local: clouds, rain and storms form, move and fade across the world, so you can see a storm coming, with its rain hanging below it. Storms bring gusting wind that slows you down or pushes you on, higher waves, and lightning that branches toward the highest point near where it strikes and leaves a scorch mark for a few minutes. Strong wind blows sand and snow along the ground. Walking leaves prints in sand and snow (faint ones in grass) that slide a little on slopes and that the wind fills in, and sprinting kicks up dust behind your feet. The moon goes through its phases once a month. Walking into the wind is slower, with it faster. Creative worlds start calm.

**Vehicles** are built at a workbench: a green cube, for now. One stands in front of you when a new world begins. Go up to it, look at it and press **LMB**. The editor builds from 0.2 m blocks and runs only on your computer, so the same vehicle is on every workbench, in any world and on any server. Vehicles can be built, saved and loaded; driving them comes later.

| Keys (defaults) | |
|---|---|
| **WASD** / **Space** / **Shift** | move / jump, swim up / sprint |
| **Ctrl** | crouch (lower, a little slower); in water, hold it and look down to dive (you float at the surface otherwise) |
| **Tab** | first or third person (the third-person camera follows smoothly and doesn't bob) |
| **Mouse** | look (sensitivity, invert Y and FOV in Settings → Gameplay) |
| **RMB** / **Z** | zoom (hold) |
| **LMB** | use what you look at, within arm's reach (a workbench) |
| *In the vehicle editor* | **LMB** place, **X** delete (tap, or hold and click), **RMB** / **MMB** / **wheel** turn / move / zoom, **WASD** **E** **Q** move, **F** show all, **Ctrl+Z** / **Ctrl+Y** undo / redo, **F5** save, **Esc** exit |
| **N** | game settings: environment (weather, time of day) and facts about this world |
| **P** | photo mode (pauses the world): **Space** resume / pause, **WASD** fly, **Q** / **E** down / up, **Shift**, **Ctrl** or both to go faster, **H** panel, hold **RMB** to look while the panel is open, **X** follow the character or fly free, **T** teleport to current location, **F12** picture |
| **F5** | quick save |
| **Esc** | pause (also goes back everywhere); a key of your own can be added |
| **Tab / Shift+Tab**, **Enter** | move through / activate any UI; the mouse works everywhere too |
| **F1** | performance: frame rate and frame time at the top of the screen |
| **F2** | performance graphs: frame time, FPS, memory, draw calls over time and what each part of the game costs |
| **F3** | collider view: only what the physics sees (ground, trees, workbenches, the character as a cylinder) in plain colours; no plants, sea, clouds, particles or effects. Also a quick way to a higher frame rate |
| **F4** | show / hide the controls help |

Everything except Esc and the menu keys can be changed in Settings → Controls, up to three bindings each, modifiers included.

**How far you see** (Settings → Graphics): *View distance* (10 to 500 km, 120 by default) is for ground and sea as real shapes; past it the planet is a picture on a sphere. *Ground detail* sets how many triangles ground and sea are made of (what you stand on never changes). *Object distance* (100 to 2,000 m, 250 by default) is for grass, stones and other small things, and for waves. *Tree distance* (0.5 to 6 km, 3 by default) is how far you see single trees. *Shadows* (Off, Low, High, Ultra) sets how far they reach. What each *Graphics quality* and *Shadows* level leaves out is in [docs/graphics_settings.md](docs/graphics_settings.md). Every world curves exactly like the Earth, whatever its size, so things sink behind the horizon and mountains stay in sight for as long as they stand above it. Zooming in shows everything in more detail; if that takes a moment, the view blinks black instead of showing things pop in. From space a small world is stretched to fit the planet once.

The night sky is the same on every world: the real stars seen from the Earth, with their colours and brightness, turning once a day. Stare at it for a while.

**Multiplayer** (up to 8): open your world from the pause menu (*Multiplayer*), and others join from the main menu (*Join World*) with your address and port. It works in one network, or over the internet if your router forwards the port. The host can hand the world to another player while everyone keeps playing, and if the host leaves or crashes, someone else's computer takes over. The world is saved by whoever hosts. How it works and what it doesn't do: [docs/multiplayer.md](docs/multiplayer.md).

**Photo mode** leaves your character where it stands. Its panel changes the time of day, weather, filter, brightness and field of view, or hides the character. It only applies while photo mode is on, and is remembered until you close the game. Pictures go to `user://pictures/`; their size is Settings → Graphics → Photo resolution.

Saves: one folder per world in `user://saves/` (`meta.json`, `world.json`, `map.png`, `map.bin`). Autosaves (after storms, every few minutes, after 50 changed blocks, when the window closes) are kept beside the save without touching it; the Load page lists them by world in their own tab, 10 per world unless you change it in Settings → General. Leaving a world asks whether to save it. **Continue** plays the most recently played world; **Load Save** lists every world (play, rename or delete; deleting moves it to the Recycle Bin). Creating a world under a name that is already taken asks before replacing that save. Saves since 0.1.14 are upgraded when you open them; older ones are listed but can only be deleted.

**Game settings** (N) belong to the world and are saved with it. While *Natural weather* is ticked the weather takes its course: long calm spells, showers, times of heavy storms. Clear the box to set how often storms come, how strong they are, how cloudy it is and how windy; tick it again and the weather finds its way back by itself (the sliders then show the natural weather where you are). The same tab sets the time of day.

## Map editor
Click the map on the New World page. **Generate** sets the seed, water, biome shares, continents and islands. **Paint** has brushes for land, ocean, plains, hills, mountains, smoothing and each biome, for rivers, lakes and volcanoes (they take shape on the real ground a moment after you draw them; *Remove* takes them away), plus the start point (`[` `]` brush size, Ctrl+Z / Ctrl+Y undo / redo, wheel zooms, which also brings out smaller rivers and lakes, right or middle drag turns the globe, which stands still while you work on it). The tabs above the map switch between the globe and a flat map; both can be painted. *Blank Map* gives you an empty ocean. **Saved maps** loads, renames and deletes maps you saved with *Save Map*. Maps live in `user://maps/`, one folder each, with all their settings.

## Dev flags
After `--`: `--screenshot=C:/temp/shot.png` saves the screen after a few seconds and quits; add `--goto=settings|about|benchmark|new_world|map_editor|load|play` (`play` starts a throwaway default world) to navigate first. `--default-settings` ignores and never writes your `user://settings.cfg`. In the world: `--storm-now` starts mid-storm, `--pause-now` opens the pause menu, `--smoke-test` runs the automated world check. Example:
```powershell
& $env:GODOT4_CONSOLE --path project --resolution 1600x900 -- --default-settings --goto=about --screenshot=C:/temp/about.png
```

## Docs
* `docs/SETUP_GUIDE.md`: full toolchain setup and troubleshooting
* `docs/architecture.md`: layering rules, what exists, roadmap
* `docs/graphics_settings.md`: what each quality and shadow level leaves out, with measured frame times
* `docs/EXTENDING.md`: recipes (new C++ node, singleton, scene, input action, setting, rename, version bump)
* `docs/decisions/`: decision records

The player-facing name lives in Project Settings → Application → Config → Name; code identifiers use `unproven`, C++ classes the `Unp` prefix, and the namespace is `unp::`.
